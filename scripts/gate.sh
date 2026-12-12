#!/usr/bin/env bash
# gate.sh — 全量 gate 的唯一入口（#3315）。默认包级串行（`-p 1`），
# handlers 可按 worker（测试进程）分片并行（#3340）。
#
# 为什么曾经固定串行（不要退回）：
#   handlers 的 TestMain 会克隆模板库、并在运行期 DROP 自己的 run 库
#   （backend/handlers/main_test.go 的 resolveTestDBName / TestMain），而
#   services / database 的 scratch 用例解析同一个 run 库名
#   （backend/services/testdb_2949_test.go 的 serviceTestDBName2949：
#    TUNELOOP_TEST_DB → TUNELOOP_DB → tuneloop）。两路并行时两个包同时连
#   同一个库，DROP/CREATE 会把对方连接 FORCE 断开（SQLSTATE 57P01），或互相
#   清表 → 偶发红、无法归因。
#
# #3340 之后：`handlers` 是**唯一**支持并行的包，且并发单位是**测试进程**
#   （每个分片进程一个独立 run 库 `<base>_w<k>`，`backend/handlers/main_test.go`
#   的 TUNELOOP_TEST_WORKER）；非 handlers 包在**全部分片结束后**按
#   `GATE_GO_PARALLEL` 串行执行（services / database 的 scratch 用例与 worker 0
#   共用 base 库，而 worker 0 会 `DROP DATABASE ... WITH (FORCE)`；并发会切断
#   对方连接 → SQLSTATE 57P01）。
#   分片进程用 `-v` 纯文本（**不是** `-json`），保持 `ok|FAIL <pkg> <sec>s` /
#   `--- FAIL:` / `panic:` 这些下游解析契约（batch-gate.sh、gate-wave 分诊）。
#   `GATE_HANDLERS_SHARDS=1` 一键回退到与 #3315 逐字相同的串行命令。
#
# 不加锁：调用方负责 host 锁（heavy-run.sh / gate-run.sh / batch-gate.sh 的外层
#   timeout）。heavy-run.sh 没有重入标记，本脚本自锁会在已被锁包裹时等到超时。
#
# Usage:
#   bash scripts/gate.sh --print         # 只输出确定性计划（不跑测试、不连库）
#   bash scripts/gate.sh --selftest      # 离线自测（fake GO_BIN + fixture，9 例）
#   bash scripts/gate.sh [--stream] [--log FILE]
#                                        # 执行全量；stdout 输出机器可读 token
#   --stream  被测命令的输出同时写 stdout（tee 到 --log），供波次分诊解析
#             `--- FAIL:`；不带 --stream 时 stdout 只有 token。
#
# Budget report（每次执行结束都输出；口径见 docs/ops/gate-wave-budget.md）:
#   SLOWEST_PKG / SLOWEST_PKG_SEC / GATE_BUDGET_LIMIT_SEC / BUDGET_MARGIN_PCT
#   BUDGET_OK=1|0。BUDGET_OK=0 时 stderr 追加 WARN:GATE_BUDGET_TIGHT（只告警，
#   不改变退出码）。耗时只从被测命令的 `ok|FAIL <pkg> <秒>s` 汇总行推导。
#
# Env:
#   GATE_GO_PARALLEL      默认 1。仅用于诊断；正常路径不得改动（改动必须回 Issue）。
#   GATE_TIMEOUT          默认 30m（go test -timeout）。必须带单位 Ns/Nm/Nh；
#                         无法折算为 ≥1 整数秒 → ERROR:GATE_TIMEOUT_INVALID + exit 2。
#   GATE_BUDGET_TIGHT_PCT 默认 60。最慢包占比 ≥ 该百分比时 BUDGET_OK=0。
#   GATE_HANDLERS_SHARDS  handlers 分片数请求值；缺省用本文件默认值（见 D2 规则）。
#   GATE_HANDLERS_SHARDS_DEFAULT  覆盖内置默认值（仅自测/诊断用）。
#   GATE_SHARD_MIN_MEM_MB  每 worker 内存下限，用于 clamp 有效分片数。默认值由
#                          R1 实测峰值派生（见 docs/ops/test-db-lifecycle.md）。
#   GATE_MEM_AVAILABLE_MB / GATE_NPROC  仅覆盖容量探测（自测/诊断用）。
#   GATE_TEST_DIR         分片用例名扫描目录（相对仓库根，默认 backend/handlers）。
#   GO_BIN                go 可执行文件（默认 go；自测用 fake）。
#
# Exit: 被测命令的退出码；参数或预算非法 2。
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

PARALLEL="${GATE_GO_PARALLEL:-1}"
TIMEOUT="${GATE_TIMEOUT:-30m}"
TIGHT_PCT="${GATE_BUDGET_TIGHT_PCT:-60}"
LOG=""
PRINT_ONLY=0
STREAM=0
SELFTEST=0

# #3340 D2: 默认分片数。收益规则（15% 下限 + 失败集合差分 0 + 零 57P01）在 R1/R2
# 证据里判定；当前默认取 2（nproc 上限 2，实测见 docs/evidence/3340）。
HANDLERS_SHARDS_DEFAULT="${GATE_HANDLERS_SHARDS_DEFAULT:-2}"
# #3340 D10: 每 worker 内存下限由 R1 实测峰值派生
# （max(300, ceil(SERIAL_PEAK_RSS_MB × 1.25 / 50) × 50)；R1：453MB → 600MB）。
SHARD_MIN_MEM_MB="${GATE_SHARD_MIN_MEM_MB:-600}"
TEST_DIR="${GATE_TEST_DIR:-backend/handlers}"
GO_BIN="${GO_BIN:-go}"
HANDLERS_PKG="tuneloop-backend/handlers"

usage() {
  awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
}

while [ $# -gt 0 ]; do
  case "$1" in
    --print) PRINT_ONLY=1; shift ;;
    --selftest) SELFTEST=1; shift ;;
    --stream) STREAM=1; shift ;;
    --log) LOG="${2:-}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR:unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

# GATE_TIMEOUT must be concrete seconds: the budget report and the retry budgets
# in gate-wave.sh both compare against it, so an unparseable value fails closed
# (also for --print: callers parse the emitted GATE_TIMEOUT).
timeout_seconds() { # <duration> -> seconds on stdout; rc 1 when invalid
  local d="$1" n unit
  case "$d" in
    *s) n="${d%s}"; unit=1 ;;
    *m) n="${d%m}"; unit=60 ;;
    *h) n="${d%h}"; unit=3600 ;;
    *) return 1 ;;
  esac
  case "$n" in ''|*[!0-9]*) return 1 ;; esac
  [ "$n" -ge 1 ] || return 1
  printf '%s\n' $((n * unit))
}

is_uint() { case "${1:-}" in ''|*[!0-9]*) return 1 ;; *) return 0 ;; esac; }

LIMIT_SEC="$(timeout_seconds "$TIMEOUT")" || {
  echo "ERROR:GATE_TIMEOUT_INVALID GATE_TIMEOUT=${TIMEOUT}" >&2
  exit 2
}
case "$PARALLEL" in
  ''|*[!0-9]*) echo "ERROR:GATE_PARALLEL_NOT_INT GATE_GO_PARALLEL=${PARALLEL}" >&2; exit 2 ;;
esac
[ "$PARALLEL" -ge 1 ] || { echo "ERROR:GATE_PARALLEL_OUT_OF_RANGE GATE_GO_PARALLEL=${PARALLEL}" >&2; exit 2; }
case "$TIGHT_PCT" in
  ''|*[!0-9]*) echo "ERROR:GATE_BUDGET_TIGHT_PCT_INVALID GATE_BUDGET_TIGHT_PCT=${TIGHT_PCT}" >&2; exit 2 ;;
esac
[ "$TIGHT_PCT" -le 100 ] || { echo "ERROR:GATE_BUDGET_TIGHT_PCT_INVALID GATE_BUDGET_TIGHT_PCT=${TIGHT_PCT}" >&2; exit 2; }
[ -n "$TIMEOUT" ] || { echo "ERROR:GATE_TIMEOUT_EMPTY" >&2; exit 2; }

# --- #3340 shard capacity -----------------------------------------------------
is_uint "$SHARD_MIN_MEM_MB" && [ "$SHARD_MIN_MEM_MB" -ge 1 ] || {
  echo "ERROR:GATE_SHARD_MIN_MEM_INVALID GATE_SHARD_MIN_MEM_MB=${SHARD_MIN_MEM_MB}" >&2
  exit 2
}
is_uint "$HANDLERS_SHARDS_DEFAULT" && [ "$HANDLERS_SHARDS_DEFAULT" -ge 1 ] || {
  echo "ERROR:HANDLERS_SHARDS_DEFAULT_INVALID GATE_HANDLERS_SHARDS_DEFAULT=${HANDLERS_SHARDS_DEFAULT}" >&2
  exit 2
}

SHARDS_REQUESTED="${GATE_HANDLERS_SHARDS:-$HANDLERS_SHARDS_DEFAULT}"
is_uint "$SHARDS_REQUESTED" && [ "$SHARDS_REQUESTED" -ge 1 ] || {
  echo "ERROR:HANDLERS_SHARDS_INVALID GATE_HANDLERS_SHARDS=${GATE_HANDLERS_SHARDS:-}" >&2
  exit 2
}

detect_nproc() {
  if is_uint "${GATE_NPROC:-}" && [ "${GATE_NPROC:-0}" -ge 1 ]; then
    printf '%s\n' "$GATE_NPROC"
    return 0
  fi
  local n
  n="$( (command -v nproc >/dev/null 2>&1 && nproc) || echo 1 )"
  is_uint "$n" && [ "$n" -ge 1 ] || n=1
  printf '%s\n' "$n"
}

detect_mem_available_mb() {
  if is_uint "${GATE_MEM_AVAILABLE_MB:-}"; then
    printf '%s\n' "$GATE_MEM_AVAILABLE_MB"
    return 0
  fi
  local kb=""
  if [ -r /proc/meminfo ]; then
    kb="$(awk '/^MemAvailable:/ { print $2; exit }' /proc/meminfo 2>/dev/null || true)"
  fi
  is_uint "$kb" || kb=0
  printf '%s\n' $(( kb / 1024 ))
}

# resolve_shards REQUESTED NPROC MEM_MB MIN_MB -> "<effective> <mem_cap>"
resolve_shards() {
  local requested="$1" nproc="$2" mem_mb="$3" min_mb="$4" cap eff
  cap=$(( mem_mb / min_mb ))
  [ "$cap" -ge 1 ] || cap=1
  eff="$requested"
  [ "$nproc" -lt "$eff" ] && eff="$nproc"
  [ "$cap" -lt "$eff" ] && eff="$cap"
  [ "$eff" -ge 1 ] || eff=1
  printf '%s %s\n' "$eff" "$cap"
}

NPROC_EFF="$(detect_nproc)"
MEM_AVAILABLE_MB="$(detect_mem_available_mb)"
read -r SHARDS_EFF MEM_CAP <<<"$(resolve_shards "$SHARDS_REQUESTED" "$NPROC_EFF" "$MEM_AVAILABLE_MB" "$SHARD_MIN_MEM_MB")"

if [ "$SHARDS_EFF" -lt "$SHARDS_REQUESTED" ]; then
  echo "WARN:HANDLERS_SHARDS_CLAMPED requested=${SHARDS_REQUESTED} effective=${SHARDS_EFF} mem_available_mb=${MEM_AVAILABLE_MB} nproc=${NPROC_EFF}" >&2
fi

# --- #3340 shard planning ----------------------------------------------------
# 静态扫描顶级用例名（排除 TestMain：其签名不匹配 `(t *testing.T)`），
# LC_ALL=C sort 后按 i % N 分配，确定性可分片。
scan_test_names() {
  local dir="$ROOT/$TEST_DIR" f
  [ -d "$dir" ] || { echo "ERROR:GATE_TEST_DIR_MISSING ${TEST_DIR}" >&2; return 2; }
  local -a files=()
  for f in "$dir"/*_test.go; do
    [ -f "$f" ] && files+=("$f")
  done
  [ "${#files[@]}" -gt 0 ] || { echo "ERROR:GATE_TEST_DIR_EMPTY ${TEST_DIR}" >&2; return 2; }
  grep -hE '^func (Test[A-Za-z0-9_]*)\(t \*testing\.T\)' "${files[@]}" 2>/dev/null \
    | sed -E 's/^func (Test[A-Za-z0-9_]*)\(t \*testing\.T\).*$/\1/' \
    | LC_ALL=C sort || true
}

# plan_shards N < names  ->  "<k>\t<name>" lines
plan_shards() {
  local n="$1" i=0 name
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    printf '%s\t%s\n' $(( i % n )) "$name"
    i=$((i+1))
  done
}

# validate_plan TOTAL N PLANFILE — 校验覆盖率/重复/空分片；失败打印 reason。
validate_plan() {
  local total="$1" n="$2" file="$3" assigned dup k count
  assigned="$(wc -l < "$file" | tr -d ' ')"
  if [ "$assigned" -ne "$total" ]; then
    printf 'coverage assigned=%s total=%s\n' "$assigned" "$total"
    return 1
  fi
  dup="$(cut -f2 "$file" | LC_ALL=C sort | uniq -d | head -1)"
  if [ -n "$dup" ]; then
    printf 'duplicate name=%s\n' "$dup"
    return 1
  fi
  for k in $(seq 0 $(( n - 1 ))); do
    count="$(awk -F'\t' -v k="$k" '$1 == k' "$file" | wc -l | tr -d ' ')"
    if [ "$count" -eq 0 ]; then
      printf 'empty shard=%s\n' "$k"
      return 1
    fi
  done
  return 0
}

shard_regex() { # N K PLANFILE -> regex
  local n="$1" k="$2" file="$3"
  awk -F'\t' -v k="$k" '$1 == k { print $2 }' "$file" \
    | paste -sd'|' - \
    | sed -E 's#^#^(#; s#$#)$#'
}

# failset_of LOGFILE -> 顶级失败用例名（每行一个，LC_ALL=C 排序去重）
#   * 只认行首 `--- FAIL: `：缩进的子测试（`    --- FAIL: TestX/sub`）天然不匹配；
#     额外用 `grep -v /` 兜底，保证子测试永不进入集合。
#   * #3340 D9 的失败判据是「同 commit 串行 vs 分片失败集合差分」，集合解析必须
#     只含顶级用例名，否则子测试会让差分恒非 0。
failset_of() { # <logfile>
  local log="$1"
  [ -r "$log" ] || return 0
  grep -E '^--- FAIL: ' "$log" 2>/dev/null \
    | sed -E 's/^--- FAIL: ([^ ]+).*/\1/' \
    | grep -v '/' \
    | LC_ALL=C sort -u || true
}

# handlers_fail_count LOGFILE -> handlers 顶级失败用例数（与静态用例集求交）
#   非 handlers 包的失败（如 middleware 偶发）不计入。
handlers_fail_count() { # <logfile>
  local log="$1" name n=0
  local -A failed=()
  while IFS= read -r name; do
    [ -n "$name" ] && failed["$name"]=1
  done < <(failset_of "$log")
  for name in "${TEST_NAMES[@]:-}"; do
    [ -n "$name" ] || continue
    if [ -n "${failed[$name]:-}" ]; then n=$((n + 1)); fi
  done
  printf '%s\n' "$n"
}

GO_CMD="go build ./... && go test ./... -count=1 -timeout ${TIMEOUT} -p ${PARALLEL}"
FULL_GATE_CMD="cd backend && ${GO_CMD}"
TEST_DB_TARGET="${TUNELOOP_TEST_DB:-none}"

emit_prelude() {
  printf 'FULL_GATE_CMD=%s\n' "$FULL_GATE_CMD"
  printf 'GATE_PARALLEL=%s\n' "$PARALLEL"
  printf 'GATE_TIMEOUT=%s\n' "$TIMEOUT"
}

emit_plan() { # <total>
  local total="$1"
  if [ "$SHARDS_EFF" -gt 1 ]; then
    printf 'GATE_MODE=sharded\n'
  else
    printf 'GATE_MODE=serial\n'
  fi
  printf 'HANDLERS_SHARDS_REQUESTED=%s\n' "$SHARDS_REQUESTED"
  printf 'HANDLERS_SHARDS_DEFAULT=%s\n' "$HANDLERS_SHARDS_DEFAULT"
  printf 'HANDLERS_SHARDS=%s\n' "$SHARDS_EFF"
  printf 'HANDLERS_TEST_TOTAL=%s\n' "$total"
  printf 'GATE_SHARD_MIN_MEM_MB=%s\n' "$SHARD_MIN_MEM_MB"
}

print_plan() {
  local names total
  names="$(scan_test_names)" || return 2
  total="$(printf '%s\n' "$names" | grep -c '^Test' || true)"
  emit_prelude
  emit_plan "$total"
  printf 'TEST_DB_TARGET=%s\n' "$TEST_DB_TARGET"
  printf 'RESULT: PASS\n'
}

# --- #3340 selftest ----------------------------------------------------------
selftest() {
  local work="$ROOT/tmp/selftest-3340"
  rm -rf "$work"
  mkdir -p "$work/tests"
  local fixture="$work/tests/fixture_test.go"
  {
    echo 'package handlers'
    echo ''
    echo 'import "testing"'
    echo ''
    local i
    for i in $(seq 1 10); do
      echo "func TestSelftest${i}(t *testing.T) {}"
      echo ''
    done
    echo 'func TestMain(m *testing.M) {}'
  } > "$fixture"

  local fake="$work/fake-go"
  cat > "$fake" <<'FAKE'
#!/usr/bin/env bash
# Deterministic go stand-in for `gate.sh --selftest` (never touches a real DB).
cmd="${1:-}"
case "$cmd" in
  build) exit 0 ;;
  list)
    printf '%s\n' tuneloop-backend/services tuneloop-backend/models
    exit 0
    ;;
  test)
    shift
    run=""
    while [ $# -gt 0 ]; do
      case "$1" in
        -run) run="${2:-}"; shift 2 ;;
        *) shift ;;
      esac
    done
    worker="${TUNELOOP_TEST_WORKER:-}"
    if [ -n "$run" ]; then
      printf 'TEST_DB_NAME=fake_test_w%s\n' "${worker:-0}"
      printf 'TEST_DB_WORKER=%s\n' "${worker:-0}"
      names="$(printf '%s' "$run" | sed -E 's/^\^?\(//; s/\)\$$//' | tr '|' '\n')"
      while IFS= read -r n; do
        [ -n "$n" ] || continue
        printf '=== RUN   %s\n' "$n"
      done <<< "$names"
      if [ -n "${FAKE_GO_FAIL_WORKER:-}" ] && [ "${worker:-0}" = "$FAKE_GO_FAIL_WORKER" ]; then
        first="$(printf '%s\n' "$names" | head -1)"
        printf -- '--- FAIL: %s (0.00s)\n' "$first"
        printf 'FAIL\ttuneloop-backend/handlers\t0.01s\n'
        exit 1
      fi
      printf 'ok  \ttuneloop-backend/handlers\t0.01s\n'
      exit 0
    fi
    printf 'ok  \ttuneloop-backend/services\t0.01s\n'
    exit 0
    ;;
  *) exit 0 ;;
esac
FAKE
  chmod +x "$fake"

  local cases=0 fails=0
  local -a case_lines=()
  case_pass() { cases=$((cases + 1)); case_lines+=("SELFTEST_CASE_${cases}=PASS"); }
  case_fail() { cases=$((cases + 1)); fails=$((fails + 1)); case_lines+=("SELFTEST_CASE_${cases}=FAIL"); }

  local rel_tests="${work#"$ROOT"/}/tests"
  local names total plan plan_file saved_test_dir
  plan_file="$work/plan.tsv"
  saved_test_dir="$TEST_DIR"
  TEST_DIR="$rel_tests"
  names="$(scan_test_names)" || return 2
  TEST_DIR="$saved_test_dir"
  total="$(printf '%s\n' "$names" | grep -c '^Test' || true)"
  printf '%s\n' "$names" | plan_shards 2 > "$plan_file"

  # 1) 选择覆盖率：10 个用例 / 2 片，Σ == TOTAL 且无重复/空片。
  if validate_plan "$total" 2 "$plan_file" >/dev/null; then case_pass; else case_fail; fi

  # 2) 丢弃一个用例必须被检出。
  tail -n +2 "$plan_file" > "$work/plan-drop.tsv"
  if validate_plan "$total" 2 "$work/plan-drop.tsv" >/dev/null; then case_fail; else case_pass; fi

  # 3) 重复用例必须被检出。
  cp "$plan_file" "$work/plan-dup.tsv"
  head -1 "$plan_file" >> "$work/plan-dup.tsv"
  if validate_plan "$total" 2 "$work/plan-dup.tsv" >/dev/null; then case_fail; else case_pass; fi

  # 4) 空分片必须被检出（2 个用例 / 5 片）。
  printf 'TestSelftest1\nTestSelftest2\n' | plan_shards 5 > "$work/plan-sparse.tsv"
  if validate_plan 2 5 "$work/plan-sparse.tsv" >/dev/null; then case_fail; else case_pass; fi

  # 5) worker 环境传递：两片各自拿到独立库名。
  local out5="$work/case5.log" rc5
  GATE_HANDLERS_SHARDS=2 GATE_NPROC=2 GATE_MEM_AVAILABLE_MB=99999 \
    GATE_TEST_DIR="$rel_tests" GO_BIN="$fake" \
    bash "$0" --log "$work/case5-gate.log" >"$out5" 2>"$work/case5.err"
  rc5=$?
  if [ "$rc5" = "0" ] && grep -qx 'SHARD_DB_DISTINCT=2' "$out5"; then case_pass; else case_fail; fi

  # 6) 失败传播：任一分片失败必须整体非 0。
  local out6="$work/case6.log" rc6
  FAKE_GO_FAIL_WORKER=1 GATE_HANDLERS_SHARDS=2 GATE_NPROC=2 GATE_MEM_AVAILABLE_MB=99999 \
    GATE_TEST_DIR="$rel_tests" GO_BIN="$fake" \
    bash "$0" --log "$work/case6-gate.log" >"$out6" 2>"$work/case6.err"
  rc6=$?
  if [ "$rc6" != "0" ] && ! grep -qx 'HANDLERS_FAIL=0' "$out6"; then case_pass; else case_fail; fi

  # 7) 内存 clamp：4 请求 / 4 核 / 1500MB（显式每 worker 下限 1200MB → cap=1）→ 1 片（--print，不执行）。
  local out7="$work/case7.log" rc7
  GATE_HANDLERS_SHARDS=4 GATE_NPROC=4 GATE_MEM_AVAILABLE_MB=1500 GATE_SHARD_MIN_MEM_MB=1200 \
    GATE_TEST_DIR="$rel_tests" bash "$0" --print >"$out7" 2>"$work/case7.err"
  rc7=$?
  if [ "$rc7" = "0" ] && grep -qx 'HANDLERS_SHARDS=1' "$out7" \
     && grep -q 'WARN:HANDLERS_SHARDS_CLAMPED' "$work/case7.err"; then case_pass; else case_fail; fi

  # 8) 串行命令逐字不变。
  local out8="$work/case8.log" expected="cd backend && go build ./... && go test ./... -count=1 -timeout 30m -p 1"
  GATE_HANDLERS_SHARDS=1 GATE_TEST_DIR="$rel_tests" bash "$0" --print >"$out8" 2>/dev/null
  if grep -qxF "FULL_GATE_CMD=$expected" "$out8"; then case_pass; else case_fail; fi

  # 9) 失败集合解析：只取顶级 `--- FAIL:`，缩进子测试不计入。
  local log9="$work/case9.log" got9
  {
    printf -- '--- FAIL: TestSelftest9 (0.01s)\n'
    printf -- '    --- FAIL: TestSelftest9/sub (0.00s)\n'
    printf -- '--- FAIL: TestSelftest1 (0.02s)\n'
    printf 'FAIL\ttuneloop-backend/handlers\t0.03s\n'
  } > "$log9"
  got9="$(failset_of "$log9" | paste -sd, -)"
  printf 'SELFTEST_FAILSET_PARSE=%s\n' "$( [ "$got9" = "TestSelftest1,TestSelftest9" ] && echo 1 || echo 0)"
  if [ "$got9" = "TestSelftest1,TestSelftest9" ]; then case_pass; else case_fail; fi

  local line
  for line in "${case_lines[@]}"; do
    printf '%s\n' "$line"
  done
  printf 'SELFTEST_CASES_RUN=%s\n' "$cases"
  printf 'SELFTEST_CASES_FAIL=%s\n' "$fails"
  if [ "$fails" = "0" ]; then
    printf 'RESULT: PASS\n'
    return 0
  fi
  printf 'RESULT: FAIL\n'
  return 1
}

if [ "$SELFTEST" = "1" ]; then
  selftest
  exit $?
fi

if [ "$PRINT_ONLY" = "1" ]; then
  print_plan
  exit $?
fi

if [ -z "$LOG" ]; then
  mkdir -p "$ROOT/tmp" 2>/dev/null || true
  LOG="$ROOT/tmp/gate-$(date -u +%Y%m%dT%H%M%SZ)-$$.log"
fi
mkdir -p "$(dirname "$LOG")" 2>/dev/null || true

names="$(scan_test_names)" || exit 2
TEST_NAMES=()
while IFS= read -r _n; do [ -n "$_n" ] && TEST_NAMES+=("$_n"); done <<<"$names"
total="${#TEST_NAMES[@]}"

emit_prelude
printf 'GATE_LOG=%s\n' "$LOG"
printf 'TEST_DB_TARGET=%s\n' "$TEST_DB_TARGET"

START="$(date +%s)"
if [ "$SHARDS_EFF" -le 1 ]; then
  # 串行路径：命令与 #3315 逐字相同；显式清掉 worker 变量，避免调用方环境泄漏。
  unset TUNELOOP_TEST_WORKER
  if [ "$STREAM" = "1" ]; then
    # `--stream` keeps `--- FAIL:` visible to gate-wave.sh triage while still
    # landing the full log in --log. Tokens stay on stdout: triage only matches
    # `^(ok|FAIL)\s+<pkg>` summary lines, so they never split a package block.
    ( cd "$ROOT/backend" && bash -c "$GO_CMD" ) 2>&1 | tee "$LOG"
    RC="${PIPESTATUS[0]}"
  else
    ( cd "$ROOT/backend" && bash -c "$GO_CMD" ) >"$LOG" 2>&1
    RC=$?
  fi
  SHARDED_DB_DISTINCT=-; SHARD_OVERLAP=-; SHARD_COVERAGE_OK=-; SHARD_DUP=-
  SHARD_CLONE_ERROR=0
  SQLSTATE_57P01_COUNT="$(grep -c '57P01' "$LOG" 2>/dev/null || true)"
  is_uint "$SQLSTATE_57P01_COUNT" || SQLSTATE_57P01_COUNT=0
  HANDLERS_FAIL="$(handlers_fail_count "$LOG")"
  is_uint "$HANDLERS_FAIL" || HANDLERS_FAIL=0
  HANDLERS_TESTS_RUN=-; TESTS_RUN_EQ_TOTAL=-; HANDLERS_WALL_SEC=-
else
  WORK="$(mktemp -d "$ROOT/tmp/gate-shards-XXXXXX")" || exit 2
  trap 'rm -rf "$WORK"' EXIT
  plan_file="$WORK/plan.tsv"
  printf '%s\n' "$names" | plan_shards "$SHARDS_EFF" > "$plan_file"
  if ! plan_reason="$(validate_plan "$total" "$SHARDS_EFF" "$plan_file" 2>&1)"; then
    echo "ERROR:HANDLERS_SHARD_PLAN_INVALID total=${total} shards=${SHARDS_EFF} reason=${plan_reason}" >&2
    emit_plan "$total"
    printf 'SHARD_COVERAGE_OK=0\nSHARD_DUP=1\n'
    printf 'FULL_SUITE_EXIT=2\nRESULT: FAIL\n'
    exit 2
  fi
  SHARD_COVERAGE_OK=1
  SHARD_DUP=0

  ( cd "$ROOT/backend" && "$GO_BIN" build ./... ) >"$WORK/build.log" 2>&1
  BUILD_RC=$?
  if [ "$BUILD_RC" != "0" ]; then
    cp "$WORK/build.log" "$LOG"
    [ "$STREAM" = "1" ] && cat "$LOG"
    echo "ERROR:HANDLERS_SHARD_BUILD_FAILED rc=${BUILD_RC}" >&2
    emit_plan "$total"
    printf 'FULL_SUITE_EXIT=%s\n' "$BUILD_RC"
    printf 'RESULT: FAIL\n'
    exit "$BUILD_RC"
  fi

  # handlers 分片：每个 worker 一个独立 run 库（TUNELOOP_TEST_WORKER=k）。
  pids=()
  k=0
  while [ "$k" -lt "$SHARDS_EFF" ]; do
    regex="$(shard_regex "$SHARDS_EFF" "$k" "$plan_file")"
    (
      date +%s%N > "$WORK/shard-$k.start"
      cd "$ROOT/backend" || exit 2
      TUNELOOP_TEST_WORKER="$k" "$GO_BIN" test ./handlers \
        -count=1 -timeout "$TIMEOUT" -v -run "$regex"
      rc=$?
      date +%s%N > "$WORK/shard-$k.end"
      echo "$rc" > "$WORK/shard-$k.rc"
      exit "$rc"
    ) >"$WORK/shard-$k.log" 2>&1 &
    pids+=($!)
    k=$((k + 1))
  done

  HANDLERS_RC=0
  for pid in "${pids[@]}"; do
    if ! wait "$pid"; then
      HANDLERS_RC=1
    fi
  done

  # 非 handlers 包：**在 handlers 全部分片结束之后**串行执行，且不注入 worker /
  # 测试库变量（保持与串行路径相同解析）。
  # 为什么不能与分片并发：services / database 的 scratch 用例解析同一个 base 库名
  # （TUNELOOP_TEST_DB），而 handlers worker 0 在 TestMain 结束时
  # `DROP DATABASE <base> WITH (FORCE)`，并发时会把对方连接 FORCE 断开 →
  # SQLSTATE 57P01（D9 里 57P01 是绝对判红项）。
  ( cd "$ROOT/backend" && "$GO_BIN" list ./... ) >"$WORK/pkglist.log" 2>&1
  LIST_RC=$?
  if [ "$LIST_RC" != "0" ]; then
    REST_RC="$LIST_RC"
    cp "$WORK/pkglist.log" "$WORK/rest.log"
  else
    mapfile -t REST_PKGS < <(grep -v -x "$HANDLERS_PKG" "$WORK/pkglist.log")
    if [ "${#REST_PKGS[@]}" -eq 0 ]; then
      : > "$WORK/rest.log"
      REST_RC=0
    else
      ( cd "$ROOT/backend" && "$GO_BIN" test "${REST_PKGS[@]}" \
          -count=1 -timeout "$TIMEOUT" -p "$PARALLEL" ) >"$WORK/rest.log" 2>&1
      REST_RC=$?
    fi
  fi

  RC=0
  [ "$HANDLERS_RC" = "0" ] || RC=1
  [ "$REST_RC" = "0" ] || RC=1

  # 分片日志按 k 顺序串接，再拼非 handlers 包（下游解析契约不变）。
  : > "$LOG"
  k=0
  while [ "$k" -lt "$SHARDS_EFF" ]; do
    cat "$WORK/shard-$k.log" >> "$LOG" 2>/dev/null || true
    k=$((k + 1))
  done
  cat "$WORK/rest.log" >> "$LOG" 2>/dev/null || true
  if [ "$STREAM" = "1" ]; then
    cat "$LOG"
  fi

  HANDLERS_TESTS_RUN="$(grep -E '^=== RUN   [^/[:space:]]+$' "$LOG" 2>/dev/null \
    | sed -E 's/^=== RUN   //' | LC_ALL=C sort -u | wc -l | tr -d ' ' || true)"
  is_uint "$HANDLERS_TESTS_RUN" || HANDLERS_TESTS_RUN=0
  if [ "$HANDLERS_TESTS_RUN" = "$total" ] && [ "$total" -gt 0 ]; then
    TESTS_RUN_EQ_TOTAL=1
  else
    TESTS_RUN_EQ_TOTAL=0
    RC=1
  fi

  SHARDED_DB_DISTINCT="$(grep -E '^TEST_DB_NAME=' "$LOG" 2>/dev/null \
    | sed -E 's/^TEST_DB_NAME=//' | LC_ALL=C sort -u | wc -l | tr -d ' ' || true)"
  is_uint "$SHARDED_DB_DISTINCT" || SHARDED_DB_DISTINCT=0
  [ "$SHARDED_DB_DISTINCT" -ge "$SHARDS_EFF" ] || RC=1

  SHARD_CLONE_ERROR="$(grep -cE 'FATAL: (prepare run database|clone test db|ensure template)|is being accessed by other users' "$LOG" 2>/dev/null || true)"
  is_uint "$SHARD_CLONE_ERROR" || SHARD_CLONE_ERROR=0
  [ "$SHARD_CLONE_ERROR" = "0" ] || RC=1

  SQLSTATE_57P01_COUNT="$(grep -c '57P01' "$LOG" 2>/dev/null || true)"
  is_uint "$SQLSTATE_57P01_COUNT" || SQLSTATE_57P01_COUNT=0

  HANDLERS_FAIL="$(handlers_fail_count "$LOG")"
  is_uint "$HANDLERS_FAIL" || HANDLERS_FAIL=0
  [ "$HANDLERS_FAIL" = "0" ] || RC=1

  # 并发成立：任一分片与另一分片运行区间重叠。
  SHARD_OVERLAP=0
  if [ "$SHARDS_EFF" -gt 1 ]; then
    max_start=0
    min_end=0
    seen_end=0
    k=0
    while [ "$k" -lt "$SHARDS_EFF" ]; do
      s="$(cat "$WORK/shard-$k.start" 2>/dev/null || echo 0)"
      e="$(cat "$WORK/shard-$k.end" 2>/dev/null || echo 0)"
      is_uint "$s" || s=0
      is_uint "$e" || e=0
      [ "$s" -gt "$max_start" ] && max_start="$s"
      if [ "$e" -gt 0 ] && { [ "$seen_end" = "0" ] || [ "$e" -lt "$min_end" ]; }; then
        min_end="$e"
        seen_end=1
      fi
      k=$((k + 1))
    done
    if [ "$max_start" -gt 0 ] && [ "$seen_end" = "1" ] && [ "$min_end" -gt "$max_start" ]; then
      SHARD_OVERLAP=1
    fi
    [ "$SHARD_OVERLAP" = "1" ] || RC=1
  fi

  HANDLERS_WALL_SEC=0
  k=0
  while [ "$k" -lt "$SHARDS_EFF" ]; do
    s="$(cat "$WORK/shard-$k.start" 2>/dev/null || echo 0)"
    e="$(cat "$WORK/shard-$k.end" 2>/dev/null || echo 0)"
    is_uint "$s" || s=0
    is_uint "$e" || e=0
    d=$(( (e - s) / 1000000000 ))
    [ "$d" -gt "$HANDLERS_WALL_SEC" ] && HANDLERS_WALL_SEC="$d"
    k=$((k + 1))
  done
fi

DUR=$(( $(date +%s) - START ))

# Budget report: slowest package duration parsed from the go test summary lines
# (`ok|FAIL <pkg> <sec>s`). No matching line (e.g. build failure) means the
# budget is not the reason for this failure: report `none` and BUDGET_OK=1.
BUDGET_LINE="$(awk '
  /^(ok|FAIL)[ \t]+/ {
    sec = $3
    if (sec ~ /^[0-9]+(\.[0-9]+)?s$/) {
      sub(/s$/, "", sec)
      v = sec + 0
      if (!found || v > max) { found = 1; max = v; pkg = $2 }
    }
  }
  END { if (found) printf "%s %d\n", pkg, int(max); else print "none 0" }
' "$LOG" 2>/dev/null || true)"
[ -n "$BUDGET_LINE" ] || BUDGET_LINE="none 0"
read -r SLOWEST_PKG SLOWEST_PKG_SEC <<<"$BUDGET_LINE"
case "$SLOWEST_PKG_SEC" in ''|*[!0-9]*) SLOWEST_PKG_SEC=0 ;; esac
MARGIN_PCT=0
BUDGET_OK=1
if [ "$SLOWEST_PKG_SEC" -gt 0 ]; then
  MARGIN_PCT=$(( SLOWEST_PKG_SEC * 100 / LIMIT_SEC ))
  [ "$MARGIN_PCT" -lt "$TIGHT_PCT" ] || BUDGET_OK=0
fi

emit_plan "$total"
if [ "$SHARDS_EFF" -gt 1 ]; then
  printf 'HANDLERS_TESTS_RUN=%s\n' "$HANDLERS_TESTS_RUN"
  printf 'TESTS_RUN_EQ_TOTAL=%s\n' "$TESTS_RUN_EQ_TOTAL"
  printf 'SHARD_COVERAGE_OK=%s\n' "$SHARD_COVERAGE_OK"
  printf 'SHARD_DUP=%s\n' "$SHARD_DUP"
  printf 'SHARD_DB_DISTINCT=%s\n' "$SHARDED_DB_DISTINCT"
  printf 'SHARD_OVERLAP=%s\n' "$SHARD_OVERLAP"
  printf 'SHARD_CLONE_ERROR=%s\n' "$SHARD_CLONE_ERROR"
  printf 'SQLSTATE_57P01_COUNT=%s\n' "$SQLSTATE_57P01_COUNT"
  printf 'HANDLERS_FAIL=%s\n' "$HANDLERS_FAIL"
  printf 'HANDLERS_WALL_SEC=%s\n' "$HANDLERS_WALL_SEC"
else
  printf 'SQLSTATE_57P01_COUNT=%s\n' "$SQLSTATE_57P01_COUNT"
  printf 'HANDLERS_FAIL=%s\n' "$HANDLERS_FAIL"
fi

printf 'FULL_SUITE_EXIT=%s\n' "$RC"
printf 'DURATION_SEC=%s\n' "$DUR"
printf 'SLOWEST_PKG=%s\n' "$SLOWEST_PKG"
printf 'SLOWEST_PKG_SEC=%s\n' "$SLOWEST_PKG_SEC"
printf 'GATE_BUDGET_LIMIT_SEC=%s\n' "$LIMIT_SEC"
printf 'BUDGET_MARGIN_PCT=%s\n' "$MARGIN_PCT"
printf 'BUDGET_OK=%s\n' "$BUDGET_OK"
if [ "$BUDGET_OK" = "0" ]; then
  echo "WARN:GATE_BUDGET_TIGHT slowest=${SLOWEST_PKG} sec=${SLOWEST_PKG_SEC} limit=${LIMIT_SEC} pct=${MARGIN_PCT} threshold=${TIGHT_PCT}" >&2
fi
if [ "$RC" = "0" ]; then
  printf 'RESULT: PASS\n'
else
  printf 'RESULT: FAIL\n'
fi
exit "$RC"
