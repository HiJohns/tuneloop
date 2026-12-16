#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3340.sh — evidence runner for #3340
#   按 worker 隔离测试库 → handlers 包内并行（分片测试进程）
#
# 用法：bash scripts/verify-3340.sh <r1|r2|r3|r4>
#   r1  docs/evidence/3340/R1-serial-and-selftest.txt
#       串行基线（before 侧，测温前先预热编译）+ 失败集合落盘 + gate 离线自测（9 例）
#       + worker 命名（空/0/k）+ 每 worker 峰值 RSS 测量
#   r2  docs/evidence/3340/R2-shard-round1.txt
#       分片第 1 轮：独立 run 库、克隆无竞态、用例零丢失、失败集合差分、并发成立
#   r3  docs/evidence/3340/R3-shard-round2.txt
#       分片第 2 轮：与第 1 轮失败集合逐项相同（连续稳定性）
#   r4  docs/evidence/3340/R4-docs-and-budget.txt
#       文档锚点（中英对等）、两个证据派生默认值、gate-wave 预算评估 + 上游 Issue
#
# 判据（Rev 3 / D9）：
#   * 「零失败」不是判据——本节点缺 IAM（BEACONIAM_INTERNAL_URL 空、:5561 未监听），
#     9 条 handlers 用例在串行与分片下同样恒红。判据是**同 commit 的串行 vs 分片
#     失败集合差分**（`SHARDED_FAILDIFF=0` / `ROUND2_FAILDIFF=0`），串行侧新增失败由
#     pre-ready P5（HEAD 失败集 ⊆ `--baseline` 失败集）独立兜底。
#   * 隔离/覆盖类 token（库名互异、覆盖率、克隆错误、57P01、panic）仍是**绝对**判红。
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 的唯一源是计划 `## Evidence Contract`）。
#     逐轮产出时先写 `LIB_CONTRACT=deferred`，四条产物齐备后由
#     `VERIFY_3340_FINALIZE=1 bash scripts/verify-3340.sh <rN>` 追加对账块
#     （不重跑任何重命令）。
#   * 只用一次性测试库（POSTGRES_PORT=15433 / TUNELOOP_TEST_DB），不碰开发库。
#   * 重命令（全量 gate）经 host 锁（heavy-run.sh）；调用方已持锁时用
#     VERIFY_3340_NO_LOCK=1。
#   * r2/r3 的内存准入是**有界等待 + 记录**，不降级为 1 分片充数；正确性由
#     57P01 / panic / 失败集合差分 / 克隆错误兜底。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="40263bebb05e13ebc88dbc7ba664dae9caea3ff6"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *)
    sed -n '2,34p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3340
OUT_DIR="docs/evidence/$ISSUE"
RAW_DIR="$OUT_DIR/raw"
DOC_ZH="docs/ops/test-db-lifecycle.md"
DOC_EN="docs/en/ops/test-db-lifecycle.md"
DOC_BUDGET="docs/ops/gate-wave-budget.md"
PLAN="$OUT_DIR/plan.md"
HANDLERS_DIR="backend/handlers"
mkdir -p "$OUT_DIR" "$RAW_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-2400}"

heavy() {
  if [ "${VERIFY_3340_NO_LOCK:-0}" = "1" ] || [ ! -x "$HEAVY_RUN" ]; then
    "$@"
    return $?
  fi
  "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
}

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

if ! verify_lib_provenance "$ISSUE"; then
  echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2
  exit 2
fi
printf '# generated_at_head=%s\n' "$(git rev-parse HEAD)" >&2

FAILED=0
fail() { printf 'FAIL:%s\n' "$*" >&2; FAILED=1; }
emit() { verify_lib_emit "$1=$2" || { FAILED=1; echo "EMIT_FAILED:$1=$2" >&2; }; }
want() { # TOKEN EXPECTED ACTUAL
  local token="$1" expected="$2" actual="${3:-}"
  if [ "$actual" = "$expected" ]; then
    emit "$token" "$expected"
  else
    # 失败时写出**实测值**（而不是 0）：`expected=0` 的行若也写 0，
    # 产物看起来与通过完全相同，合同对账也无法判红。
    case "$actual" in
      ''|*[!0-9]*) emit "$token" 0 ;;
      *) emit "$token" "$actual" ;;
    esac
    fail "$token expected=$expected actual=${actual:-<empty>}"
  fi
}
uint() { case "${1:-}" in ''|*[!0-9]*) printf '0\n' ;; *) printf '%s\n' "$1" ;; esac; }

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

# 一次性测试库（与 #3087/#3061 同口径的 15433 实例），绝不连开发库。
export PATH="/usr/local/go/bin:$HOME/bin:$PATH"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_$ISSUE}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-$ISSUE}"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
export TMPDIR="${TMPDIR:-$HOME/.cache/tmp}"
unset TUNELOOP_TEST_WORKER TUNELOOP_TEST_ALLOW_SKIP GATE_HANDLERS_SHARDS
mkdir -p "$GOCACHE" "$TMPDIR" 2>/dev/null || true

# --- helpers -----------------------------------------------------------------
# gate_token NAME FILE [DEFAULT] — gate stdout 里的 `NAME=value` 最后取值。
gate_token() {
  local name="$1" file="$2" fallback="${3:-}" value
  value="$(grep -E "^${name}=" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2-)"
  printf '%s\n' "${value:-$fallback}"
}

count_lines() { # FILE REGEX
  local n
  n="$(grep -cE "$2" "$1" 2>/dev/null || true)"
  uint "$n"
}

# 静态用例名集合（顶级，排除 TestMain：签名不匹配 `(t *testing.T)`）。
static_test_names() {
  local -a files=("$REPO/$HANDLERS_DIR"/*_test.go)
  grep -hE '^func (Test[A-Za-z0-9_]*)\(t \*testing\.T\)' "${files[@]}" 2>/dev/null \
    | sed -E 's/^func (Test[A-Za-z0-9_]*)\(t \*testing\.T\).*$/\1/' \
    | LC_ALL=C sort -u || true
}

static_test_total() { static_test_names | wc -l | tr -d ' '; }

# failset_of LOGFILE — 顶级失败用例名（缩进子测试不计入）。
failset_of() {
  local log="$1"
  [ -r "$log" ] || return 0
  grep -E '^--- FAIL: ' "$log" 2>/dev/null \
    | sed -E 's/^--- FAIL: ([^ ]+).*/\1/' \
    | grep -v '/' \
    | LC_ALL=C sort -u || true
}

# handler_failset_of LOGFILE — failset ∩ handlers 静态用例名（排除非 handlers 包偶发失败）。
handler_failset_of() {
  local log="$1" names="$WORK/static-names.txt"
  [ -s "$names" ] || static_test_names > "$names"
  failset_of "$log" | grep -Fx -f "$names" || true
}

# run_count — 从 `-v` 日志数顶级 `=== RUN`（子测试 `TestX/sub` 不计）。
run_count() {
  local n
  n="$(grep -E '^=== RUN   [^/[:space:]]+$' "$1" 2>/dev/null \
    | sed -E 's/^=== RUN   //' | LC_ALL=C sort -u | wc -l | tr -d ' ' || true)"
  uint "$n"
}

mem_available_mb() {
  local kb
  kb="$(awk '/^MemAvailable:/ { print $2; exit }' /proc/meminfo 2>/dev/null || echo 0)"
  kb="$(uint "$kb")"
  printf '%s\n' $(( kb / 1024 ))
}

# wait_for_memory MIN_TOTAL_MB — 有界等待，返回 0 充足 / 1 不足（仍继续跑）。
wait_for_memory() { # <min_total_mb>
  local need="$1" waited=0 avail
  avail="$(mem_available_mb)"
  if [ "$avail" -ge "$need" ]; then printf 'MEM_AVAILABLE_MB=%s\n' "$avail" >&2; return 0; fi
  printf 'WARN:MEM_WAIT need_mb=%s avail_mb=%s budget_sec=%s\n' "$need" "$avail" "${GATE_SHARD_MEM_WAIT_SEC:-900}" >&2
  while [ "$waited" -lt "${GATE_SHARD_MEM_WAIT_SEC:-900}" ]; do
    sleep 15
    waited=$((waited + 15))
    avail="$(mem_available_mb)"
    if [ "$avail" -ge "$need" ]; then printf 'MEM_AVAILABLE_MB=%s waited_sec=%s\n' "$avail" "$waited" >&2; return 0; fi
  done
  printf 'MEM_AVAILABLE_MB=%s waited_sec=%s\n' "$avail" "$waited" >&2
  return 1
}

# derive_shard_min_mem PEAK_RSS_MB -> ceil(peak*1.25/50)*50, 下限 300
derive_shard_min_mem() { # <peak_rss_mb>
  local peak="$1" v
  v="$(awk -v p="$peak" 'BEGIN { v = p * 125 / 100; s = int(v / 50); if (s * 50 < v) s++; m = s * 50; if (m < 300) m = 300; printf "%d\n", m }')"
  uint "$v"
}

# run_gate_serial LOGFILE OUT TIMEFILE
# 计时前先预热编译（`go build ./...` + `go test -run '^$' ./...`）：分片路径本身也是
# 先 build 再跑分片，若不预热，`/usr/bin/time` 的峰值会被**链接器**（冷缓存时 ~1.4GB）
# 主导，而不是 worker 测试进程（~0.45GB），派生出的每 worker 内存下限会把 2 分片
# 推到内存 clamp 边缘（实测 1800MB → R3 被 clamp 成串行）。
run_gate_serial() {
  local log="$1" out="$2" tfile="$3"
  heavy env bash -c 'cd backend && go build ./... && go test -run "^$" -count=1 ./... >/dev/null' \
    >"$WORK/warmup.log" 2>&1 || true
  heavy /usr/bin/time -v -o "$tfile" env GATE_HANDLERS_SHARDS=1 \
    bash scripts/gate.sh --log "$log" >"$out" 2>"$WORK/gate-serial.err"
}

# run_gate_sharded LOGFILE OUT [SHARD_MIN_MEM_MB]
run_gate_sharded() {
  local log="$1" out="$2" min="${3:-}"
  if [ -n "$min" ]; then
    heavy env GATE_HANDLERS_SHARDS=2 GATE_SHARD_MIN_MEM_MB="$min" \
      bash scripts/gate.sh --log "$log" >"$out" 2>"$WORK/gate-sharded.err"
  else
    heavy env GATE_HANDLERS_SHARDS=2 bash scripts/gate.sh --log "$log" >"$out" 2>"$WORK/gate-sharded.err"
  fi
}

run_worker_test() { # WORKER LABEL -> log path
  local worker="$1" label="$2"
  local log="$WORK/worker-$label.log"
  ( cd backend && TUNELOOP_TEST_WORKER="$worker" heavy go test ./handlers \
      -run '^TestDatabaseIsolation$' -count=1 -v ) >"$log" 2>&1
  printf '%s\n' "$log"
}

# --- r1 ----------------------------------------------------------------------
run_r1() {
  # 1) gate 离线自测（9 例）
  bash scripts/gate.sh --selftest >"$WORK/selftest.out" 2>"$WORK/selftest.err"
  local selftest_rc=$?
  want SELFTEST_CASES_RUN 9 "$(gate_token SELFTEST_CASES_RUN "$WORK/selftest.out" 0)"
  want SELFTEST_CASES_FAIL 0 "$(gate_token SELFTEST_CASES_FAIL "$WORK/selftest.out" 0)"
  [ "$selftest_rc" = "0" ] || fail "selftest rc=$selftest_rc"

  detect_case() { # CASE_N -> 1/0
    if grep -qx "SELFTEST_CASE_${1}=PASS" "$WORK/selftest.out"; then echo 1; else echo 0; fi
  }
  want SELFTEST_DROP_DETECTED 1 "$(detect_case 2)"
  want SELFTEST_DUP_DETECTED 1 "$(detect_case 3)"
  want SELFTEST_EMPTY_DETECTED 1 "$(detect_case 4)"
  want SELFTEST_WORKER_DISTINCT 1 "$(detect_case 5)"
  want SELFTEST_FAIL_PROPAGATED 1 "$(detect_case 6)"
  want SELFTEST_MEM_CLAMPED 1 "$(detect_case 7)"
  want SELFTEST_SERIAL_CMD_UNCHANGED 1 "$(detect_case 8)"
  want SELFTEST_FAILSET_PARSE 1 "$(gate_token SELFTEST_FAILSET_PARSE "$WORK/selftest.out" 0)"

  # 2) 串行 FULL_GATE_CMD 逐字不变（回退开关的契约）
  local expected="cd backend && go build ./... && go test ./... -count=1 -timeout 30m -p 1"
  GATE_HANDLERS_SHARDS=1 bash scripts/gate.sh --print >"$WORK/print-serial.out" 2>/dev/null
  local serial_cmd
  serial_cmd="$(gate_token FULL_GATE_CMD "$WORK/print-serial.out")"
  if [ "$serial_cmd" = "$expected" ]; then
    emit SERIAL_FULL_GATE_CMD_UNCHANGED 1
  else
    emit SERIAL_FULL_GATE_CMD_UNCHANGED 0
    fail "FULL_GATE_CMD drifted: $serial_cmd"
  fi

  # 3) worker 库名（空 / 0 → 原库名；1 → _w1）
  local name_empty name_zero name_one worker_absent=1
  name_empty="$(gate_token TEST_DB_NAME "$(run_worker_test '' empty)")"
  name_zero="$(gate_token TEST_DB_NAME "$(run_worker_test 0 zero)")"
  name_one="$(gate_token TEST_DB_NAME "$(run_worker_test 1 one)")"
  case "$name_empty" in "$TUNELOOP_TEST_DB") ;; *) worker_absent=0 ;; esac
  case "$name_zero" in "$TUNELOOP_TEST_DB") ;; *) worker_absent=0 ;; esac
  case "$name_one" in "${TUNELOOP_TEST_DB}_w1") ;; *) worker_absent=0 ;; esac
  want SERIAL_WORKER_SUFFIX_ABSENT 1 "$worker_absent"

  # 4) 串行全量基线（before 侧）+ 峰值 RSS + 失败集合落盘
  local log="$WORK/serial-gate.log" out="$WORK/serial-gate.out" tfile="$WORK/serial-gate.time"
  run_gate_serial "$log" "$out" "$tfile"
  local serial_rc=$?

  grep -E '^(--- FAIL: |panic: )' "$log" 2>/dev/null | LC_ALL=C sort -u > "$RAW_DIR/serial-fails.txt" || true
  handler_failset_of "$log" > "$RAW_DIR/serial-handlers-fails.txt" || true

  local serial_dur handlers_sec slowest fail_count handler_fails panic_count pkg57
  serial_dur="$(uint "$(gate_token DURATION_SEC "$out" 0)")"
  slowest="$(gate_token SLOWEST_PKG "$out" none)"
  handlers_sec="$(uint "$(gate_token SLOWEST_PKG_SEC "$out" 0)")"
  fail_count="$(count_lines "$log" '^--- FAIL: ')"
  handler_fails="$(handler_failset_of "$log" | wc -l | tr -d ' ')"
  panic_count="$(count_lines "$log" '^panic: ')"
  pkg57="$(count_lines "$log" '57P01')"

  [ "$serial_dur" -gt 0 ] || fail "SERIAL_GATE_DURATION_SEC=0"
  [ "$handlers_sec" -gt 0 ] || fail "SERIAL_HANDLERS_SEC=0"
  [ "$slowest" = "tuneloop-backend/handlers" ] || fail "SLOWEST_PKG=$slowest"

  emit SERIAL_GATE_DURATION_SEC "$serial_dur"
  emit SERIAL_HANDLERS_SEC "$handlers_sec"
  emit SERIAL_FAIL_COUNT "$fail_count"
  emit SERIAL_HANDLERS_FAIL_COUNT "$(uint "$handler_fails")"
  want SERIAL_PANIC_COUNT 0 "$panic_count"
  want SERIAL_SQLSTATE_57P01 0 "$pkg57"

  # 峰值 RSS（GNU time：进程树中单进程最大常驻集）。
  local peak_mb
  peak_mb="$(awk '/Maximum resident set size \(kbytes\)/ { print int($NF / 1024); exit }' "$tfile" 2>/dev/null || true)"
  peak_mb="$(uint "$peak_mb")"
  [ "$peak_mb" -gt 0 ] || fail "SERIAL_PEAK_RSS_MB=0 (missing /usr/bin/time -v output)"
  emit SERIAL_PEAK_RSS_MB "$peak_mb"

  # 非 0 退出时失败集合必须可解析（否则无法归因，判红）。
  local parse_ok=1
  if [ "$serial_rc" != "0" ] && [ "$fail_count" = "0" ]; then
    parse_ok=0
    fail "serial gate rc=$serial_rc without parsable failure names (see $RAW_DIR/serial-fails.txt)"
  fi
  want SERIAL_FAILSET_PARSE_OK 1 "$parse_ok"
  printf '# serial_rc=%s raw=%s\n' "$serial_rc" "$RAW_DIR/serial-fails.txt" >&2
}

# --- r2 ----------------------------------------------------------------------
run_r2() {
  local r1_artifact="$OUT_DIR/R1-serial-and-selftest.txt"
  [ -f "$r1_artifact" ] || { echo "ERROR: missing $r1_artifact (run r1 first)" >&2; exit 2; }
  local peak_mb
  peak_mb="$(uint "$(gate_token SERIAL_PEAK_RSS_MB "$r1_artifact" 0)")"
  [ "$peak_mb" -gt 0 ] || { echo "ERROR: SERIAL_PEAK_RSS_MB=0 in $r1_artifact" >&2; exit 2; }
  local shard_min_mem
  shard_min_mem="$(derive_shard_min_mem "$peak_mb")"
  printf 'DERIVED:peak_rss_mb=%s shard_min_mem_mb=%s\n' "$peak_mb" "$shard_min_mem" >&2

  # 有界等待：MemAvailable ≥ 2 × 每 worker 下限；不足仍继续并记录。
  local mem_ok=1 avail
  if wait_for_memory $(( 2 * shard_min_mem )); then mem_ok=1; else mem_ok=0; fi
  avail="$(mem_available_mb)"

  local log="$WORK/r2-shard-round1.log" out="$WORK/r2-shard-round1.out"
  run_gate_sharded "$log" "$out" "$shard_min_mem"
  local rc=$?
  if [ "$rc" != "0" ]; then
    echo "NOTE: sharded gate rc=$rc (failures are judged by set diff, see $RAW_DIR/r2-fails.txt)" >&2
  fi
  [ -f "$out" ] || { echo "ERROR: missing gate output" >&2; exit 2; }

  local mode shards total run eq coverage dup dbdistinct overlap cloneerr pkg57 hfail
  local duration sharded_fail sharded_panic
  mode="$(gate_token GATE_MODE "$out")"
  shards="$(gate_token HANDLERS_SHARDS "$out" 0)"
  total="$(uint "$(gate_token HANDLERS_TEST_TOTAL "$out" 0)")"
  run="$(uint "$(gate_token HANDLERS_TESTS_RUN "$out" 0)")"
  eq="$(gate_token TESTS_RUN_EQ_TOTAL "$out" 0)"
  coverage="$(gate_token SHARD_COVERAGE_OK "$out" 0)"
  dup="$(gate_token SHARD_DUP "$out" 0)"
  dbdistinct="$(gate_token SHARD_DB_DISTINCT "$out" 0)"
  overlap="$(gate_token SHARD_OVERLAP "$out" 0)"
  cloneerr="$(gate_token SHARD_CLONE_ERROR "$out" 0)"
  pkg57="$(gate_token SQLSTATE_57P01_COUNT "$out" 0)"
  hfail="$(uint "$(gate_token HANDLERS_FAIL "$out" 0)")"
  duration="$(uint "$(gate_token DURATION_SEC "$out" 0)")"
  sharded_fail="$(count_lines "$log" '^--- FAIL: ')"
  sharded_panic="$(count_lines "$log" '^panic: ')"

  [ "$mode" = "sharded" ] || fail "GATE_MODE=$mode"
  want HANDLERS_SHARDS 2 "$shards"

  # 独立复算（不采信 gate 自报值）。
  local total_indep run_indep
  total_indep="$(uint "$(static_test_total)")"
  run_indep="$(run_count "$log")"
  emit HANDLERS_TEST_TOTAL "$total"
  emit HANDLERS_TESTS_RUN "$run"
  if [ "$eq" = "1" ] && [ "$total" = "$total_indep" ] && [ "$run" = "$run_indep" ] && [ "$total" -gt 0 ]; then
    emit TESTS_RUN_EQ_TOTAL 1
  else
    emit TESTS_RUN_EQ_TOTAL 0
    fail "TESTS_RUN_EQ_TOTAL gate_eq=$eq total=$total indep=$total_indep run=$run run_indep=$run_indep"
  fi
  if [ "$total_indep" -ge 1420 ]; then
    emit HANDLERS_TEST_TOTAL_MIN 1420
  else
    emit HANDLERS_TEST_TOTAL_MIN 0
    fail "HANDLERS_TEST_TOTAL_MIN total=$total_indep < 1420"
  fi

  want SHARD_COVERAGE_OK 1 "$coverage"
  want SHARD_DUP 0 "$dup"
  want SHARD_DB_DISTINCT 2 "$dbdistinct"
  want SHARD_OVERLAP 1 "$overlap"
  want SHARD_CLONE_ERROR 0 "$cloneerr"
  want SQLSTATE_57P01_COUNT 0 "$pkg57"
  emit HANDLERS_FAIL "$hfail"
  emit SHARDED_FAIL_COUNT "$(uint "$sharded_fail")"
  want SHARDED_PANIC_COUNT 0 "$sharded_panic"

  # 失败集合差分：串行 handler failset vs 分片 handler failset（双向为空）。
  grep -E '^(--- FAIL: |panic: )' "$log" 2>/dev/null | LC_ALL=C sort -u > "$RAW_DIR/r2-fails.txt" || true
  local faildiff
  faildiff="$(comm -3 "$RAW_DIR/serial-handlers-fails.txt" <(handler_failset_of "$log") \
    | wc -l | tr -d ' ')"
  faildiff="$(uint "$faildiff")"
  want SHARDED_FAILDIFF 0 "$faildiff"
  if [ "$faildiff" != "0" ]; then
    comm -3 "$RAW_DIR/serial-handlers-fails.txt" <(handler_failset_of "$log") >&2 || true
  fi

  emit SHARD_MEM_MIN_MB "$shard_min_mem"
  emit MEM_AVAILABLE_MB "$avail"
  printf '# mem_gate_ok=%s below_min=%s wait_budget_sec=%s\n' \
    "$mem_ok" "$( [ "$mem_ok" = "1" ] && echo 0 || echo 1 )" "${GATE_SHARD_MEM_WAIT_SEC:-900}" >&2

  [ "$duration" -gt 0 ] || fail "SHARDED_DURATION_SEC=0"
  emit SHARDED_DURATION_SEC "$duration"

  local serial_dur speedup_pct=0
  serial_dur="$(uint "$(gate_token SERIAL_GATE_DURATION_SEC "$r1_artifact" 0)")"
  if [ "$serial_dur" -gt 0 ] && [ "$duration" -gt 0 ]; then
    speedup_pct="$(awk -v s="$serial_dur" -v f="$duration" 'BEGIN { printf "%d", (s - f) * 100 / s }')"
    case "$speedup_pct" in -*) speedup_pct=0 ;; esac
  fi
  emit SPEEDUP_PCT "$(uint "$speedup_pct")"
  cp "$out" "$WORK/r2-gate-tokens.txt" 2>/dev/null || true
}

# --- r3 ----------------------------------------------------------------------
run_r3() {
  local r2_artifact="$OUT_DIR/R2-shard-round1.txt"
  [ -f "$r2_artifact" ] || { echo "ERROR: missing $r2_artifact (run r2 first)" >&2; exit 2; }
  [ -f "$RAW_DIR/serial-handlers-fails.txt" ] || { echo "ERROR: missing $RAW_DIR/serial-handlers-fails.txt (run r1 first)" >&2; exit 2; }
  [ -f "$RAW_DIR/r2-fails.txt" ] || { echo "ERROR: missing $RAW_DIR/r2-fails.txt (run r2 first)" >&2; exit 2; }

  local shard_min_mem mem_ok=1
  shard_min_mem="$(uint "$(gate_token SHARD_MEM_MIN_MB "$r2_artifact" 0)")"
  [ "$shard_min_mem" -gt 0 ] || shard_min_mem="$(uint "$(gate_token SERIAL_PEAK_RSS_MB "$OUT_DIR/R1-serial-and-selftest.txt" 0)")"
  [ "$shard_min_mem" -gt 0 ] || { echo "ERROR: cannot resolve per-worker memory floor" >&2; exit 2; }
  if wait_for_memory $(( 2 * shard_min_mem )); then mem_ok=1; else mem_ok=0; fi

  local log="$WORK/r3-shard-round2.log" out="$WORK/r3-shard-round2.out"
  run_gate_sharded "$log" "$out" "$shard_min_mem"
  local rc=$?
  [ "$rc" = "0" ] || echo "NOTE: sharded gate rc=$rc (judged by set diff)" >&2
  [ -f "$out" ] || { echo "ERROR: missing gate output" >&2; exit 2; }

  local duration panic_count pkg57 dbdistinct
  duration="$(uint "$(gate_token DURATION_SEC "$out" 0)")"
  panic_count="$(count_lines "$log" '^panic: ')"
  pkg57="$(gate_token SQLSTATE_57P01_COUNT "$out" 0)"
  dbdistinct="$(gate_token SHARD_DB_DISTINCT "$out" 0)"

  grep -E '^(--- FAIL: |panic: )' "$log" 2>/dev/null | LC_ALL=C sort -u > "$RAW_DIR/r3-fails.txt" || true

  [ "$duration" -gt 0 ] || fail "ROUND2_DURATION_SEC=0"
  emit ROUND2_DURATION_SEC "$duration"

  local r2_handler_failset="$WORK/r2-handler-failset.txt" r3_handler_failset="$WORK/r3-handler-failset.txt"
  handler_failset_of "$RAW_DIR/r2-fails.txt" > "$r2_handler_failset" || true
  handler_failset_of "$log" > "$r3_handler_failset" || true
  emit ROUND2_FAIL_COUNT "$(uint "$(wc -l < "$r3_handler_failset" | tr -d ' ')")"

  want ROUND2_SQLSTATE_57P01 0 "$pkg57"
  want ROUND2_PANIC_COUNT 0 "$panic_count"
  want ROUND2_SHARD_DB_DISTINCT 2 "$dbdistinct"

  local faildiff
  faildiff="$(comm -3 "$r2_handler_failset" "$r3_handler_failset" | wc -l | tr -d ' ')"
  faildiff="$(uint "$faildiff")"
  want ROUND2_FAILDIFF 0 "$faildiff"

  # STABILITY_TWO_ROUNDS：差分 + 57P01 + panic + 两库互异，两轮同时成立。
  local stable=0 r2_diff r2_57 r2_panic r2_db
  r2_diff="$(gate_token SHARDED_FAILDIFF "$r2_artifact" 0)"
  r2_57="$(gate_token SQLSTATE_57P01_COUNT "$r2_artifact" 0)"
  r2_panic="$(gate_token SHARDED_PANIC_COUNT "$r2_artifact" 0)"
  r2_db="$(gate_token SHARD_DB_DISTINCT "$r2_artifact" 0)"
  if [ "$faildiff" = "0" ] && [ "$pkg57" = "0" ] && [ "$panic_count" = "0" ] \
     && [ "$dbdistinct" = "2" ] && [ "$r2_diff" = "0" ] && [ "$r2_57" = "0" ] \
     && [ "$r2_panic" = "0" ] && [ "$r2_db" = "2" ]; then
    stable=1
  fi
  want STABILITY_TWO_ROUNDS 1 "$stable"
  printf '# mem_gate_ok=%s shard_min_mem_mb=%s\n' "$mem_ok" "$shard_min_mem" >&2
}

# --- r4 ----------------------------------------------------------------------
run_r4() {
  local r1_artifact="$OUT_DIR/R1-serial-and-selftest.txt"
  local r2_artifact="$OUT_DIR/R2-shard-round1.txt"
  [ -f "$r1_artifact" ] || { echo "ERROR: missing $r1_artifact (run r1 first)" >&2; exit 2; }
  [ -f "$r2_artifact" ] || { echo "ERROR: missing $r2_artifact (run r2 first)" >&2; exit 2; }

  anchor() { grep -cF -- "$2" "$1" 2>/dev/null || true; }
  anchor_ok() { [ "$(anchor "$1" "$2")" = "1" ] && echo 1 || echo 0; }
  anchor_atleast() { [ "$(anchor "$1" "$2")" -ge "$3" ] && echo 1 || echo 0; }

  want DOC_WORKER_SECTION 1 "$(anchor_ok "$DOC_ZH" '## 按 worker 隔离（#3340）')"
  want DOC_N_M_RELATION 1 "$(anchor_ok "$DOC_ZH" 'N_eff = min(N, nproc, MemAvailable / GATE_SHARD_MIN_MEM_MB)')"
  want DOC_TPL_LOCK 1 "$( [ "$(anchor "$DOC_ZH" 'PrepareRunDatabase')" -ge 1 ] \
    && [ "$(anchor "$DOC_ZH" 'pg_advisory_lock(7341001)')" -ge 1 ] && echo 1 || echo 0)"
  want DOC_ROLLBACK 1 "$(anchor_atleast "$DOC_ZH" 'GATE_HANDLERS_SHARDS=1' 1)"
  want DOC_NOT_PARALLEL_RATIONALE 1 "$(anchor_atleast "$DOC_ZH" 't.Parallel' 2)"
  want DOC_WAVE_BUDGET 1 "$( [ "$(anchor "$DOC_ZH" 'gate-wave')" -ge 1 ] \
    && [ "$(anchor "$DOC_ZH" 'HiJohns/opencode#455')" -ge 1 ] && echo 1 || echo 0)"

  # 中英对等：共享锚点（拉丁/代码标识符）在两份文档中的命中次数逐项相等。
  local parity=1 a zh_n en_n
  for a in 'GATE_HANDLERS_SHARDS' 'PrepareRunDatabase' 'pg_advisory_lock(7341001)' \
           'GATE_SHARD_MIN_MEM_MB' 'SERIAL_PEAK_RSS_MB' 't.Parallel' 'IAM_GAP_ISSUE:'; do
    zh_n="$(anchor "$DOC_ZH" "$a")"
    en_n="$(anchor "$DOC_EN" "$a")"
    if [ "$zh_n" != "$en_n" ]; then
      parity=0
      fail "DOC_EN_PARITY anchor=$a zh=$zh_n en=$en_n"
    fi
  done
  want DOC_EN_PARITY 1 "$parity"

  want DOC_BUDGET_DECOUPLE 1 "$( [ "$(anchor "$DOC_BUDGET" '预算与运行时解耦评估（#3340）')" = "1" ] \
    && [ "$(anchor "$DOC_BUDGET" 'HiJohns/opencode#455')" -ge 1 ] && echo 1 || echo 0)"

  # 预算快照 == R2 实测静态用例数。
  local snap r2_total
  snap="$(sed -n 's/^slowest_pkg_samples_now:[[:space:]]*\([0-9][0-9]*\).*$/\1/p' "$DOC_BUDGET" | head -1)"
  r2_total="$(uint "$(gate_token HANDLERS_TEST_TOTAL "$r2_artifact" 0)")"
  want DOC_BUDGET_SNAPSHOT_MATCH 1 \
    "$( [ -n "$snap" ] && [ "$snap" = "$r2_total" ] && echo 1 || echo 0)"

  # 失败集合差分口径 + IAM follow-up 单号（中英各一份）。
  local iam_num
  iam_num="$(grep -oE 'IAM_GAP_ISSUE: HiJohns/tuneloop#[0-9]+' "$DOC_ZH" 2>/dev/null | head -1 | grep -oE '[0-9]+$')"
  local failset_policy=1
  [ "$(anchor "$DOC_ZH" '失败集合差分口径（#3340）')" = "1" ] || failset_policy=0
  [ "$(anchor "$DOC_EN" 'Failure-set diff criteria (#3340)')" = "1" ] || failset_policy=0
  [ -n "$iam_num" ] || failset_policy=0
  [ "$(anchor "$DOC_ZH" "IAM_GAP_ISSUE: HiJohns/tuneloop#$iam_num")" = "1" ] || failset_policy=0
  [ "$(anchor "$DOC_EN" "IAM_GAP_ISSUE: HiJohns/tuneloop#$iam_num")" = "1" ] || failset_policy=0
  want DOC_FAILSET_POLICY 1 "$failset_policy"

  # 两个证据派生默认值（--print 的确定值；不跑测试、不连库）。
  local plan_out shards_default shard_min_mem
  plan_out="$WORK/print.txt"
  GATE_HANDLERS_SHARDS= bash scripts/gate.sh --print >"$plan_out" 2>/dev/null
  shards_default="$(gate_token HANDLERS_SHARDS_DEFAULT "$plan_out" 0)"
  shard_min_mem="$(uint "$(gate_token GATE_SHARD_MIN_MEM_MB "$plan_out" 0)")"
  emit GATE_SHARDS_DEFAULT "$(uint "$shards_default")"

  # D2 规则（§1.7）：15% 墙钟 + 失败集合差分 0 + 隔离/覆盖/57P01/panic 全绿 → 2。
  local serial_dur sharded_dur r2_diff r2_clone r2_db r2_overlap r2_eq r2_57 r2_panic
  local expected_default=1
  serial_dur="$(uint "$(gate_token SERIAL_GATE_DURATION_SEC "$r1_artifact" 0)")"
  sharded_dur="$(uint "$(gate_token SHARDED_DURATION_SEC "$r2_artifact" 0)")"
  r2_diff="$(gate_token SHARDED_FAILDIFF "$r2_artifact" 0)"
  r2_clone="$(gate_token SHARD_CLONE_ERROR "$r2_artifact" 0)"
  r2_db="$(gate_token SHARD_DB_DISTINCT "$r2_artifact" 0)"
  r2_overlap="$(gate_token SHARD_OVERLAP "$r2_artifact" 0)"
  r2_eq="$(gate_token TESTS_RUN_EQ_TOTAL "$r2_artifact" 0)"
  r2_57="$(gate_token SQLSTATE_57P01_COUNT "$r2_artifact" 0)"
  r2_panic="$(gate_token SHARDED_PANIC_COUNT "$r2_artifact" 0)"
  if [ "$serial_dur" -gt 0 ] && [ "$sharded_dur" -gt 0 ] \
     && [ $(( sharded_dur * 100 )) -le $(( serial_dur * 85 )) ] \
     && [ "$r2_diff" = "0" ] && [ "$r2_clone" = "0" ] && [ "$r2_db" = "2" ] \
     && [ "$r2_overlap" = "1" ] && [ "$r2_eq" = "1" ] \
     && [ "$r2_57" = "0" ] && [ "$r2_panic" = "0" ]; then
    expected_default=2
  fi
  want GATE_DEFAULT_MATCHES_EVIDENCE 1 \
    "$( [ "$shards_default" = "$expected_default" ] \
       && { [ "$shards_default" = "1" ] || [ "$shards_default" = "2" ]; } && echo 1 || echo 0)"

  # 每 worker 内存下限 == §1.6 公式且 ≥ R2 实测值。
  local peak_mb derived r2_min
  peak_mb="$(uint "$(gate_token SERIAL_PEAK_RSS_MB "$r1_artifact" 0)")"
  r2_min="$(uint "$(gate_token SHARD_MEM_MIN_MB "$r2_artifact" 0)")"
  derived="$(derive_shard_min_mem "$peak_mb")"
  emit GATE_SHARD_MIN_MEM_MB "$shard_min_mem"
  local mem_match=0
  if [ "$shard_min_mem" = "$derived" ] && [ "$shard_min_mem" -ge "$r2_min" ]; then mem_match=1; fi
  [ "$mem_match" = "1" ] || fail "GATE_SHARD_MIN_MEM_MB=$shard_min_mem derived=$derived r2=$r2_min peak=$peak_mb"
  want GATE_MEM_DEFAULT_MATCHES_EVIDENCE 1 "$mem_match"

  # 上游预算 Issue（只读；查不到 → 0 判红）。
  local up=0
  if gh issue view 455 --repo HiJohns/opencode --json number,body,state >"$WORK/upstream.json" 2>"$WORK/upstream.err"; then
    if grep -q '3340' "$WORK/upstream.json"; then up=1; fi
  fi
  want UPSTREAM_ISSUE_EXISTS 1 "$up"

  # IAM follow-up Issue（只读；查不到 → 0 判红）。
  local iam_ok=0
  if [ -n "$iam_num" ] && gh issue view "$iam_num" --repo HiJohns/tuneloop --json number,state \
       >"$WORK/iam.json" 2>"$WORK/iam.err"; then
    iam_ok=1
  fi
  want IAM_GAP_ISSUE_EXISTS 1 "$iam_ok"
}

artifact_path() { # MODE -> contract artifact path
  case "$1" in
    r1) printf '%s\n' "$OUT_DIR/R1-serial-and-selftest.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-shard-round1.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-shard-round2.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-docs-and-budget.txt" ;;
  esac
}

all_artifacts_present() {
  local m p
  for m in r1 r2 r3 r4; do
    p="$(artifact_path "$m")"
    [ -s "$p" ] || return 1
  done
  return 0
}

# 合同对账（#3046）需要四条产物同时存在。逐轮产出时先写 `deferred` 标记，
# 全部产出后再用 `VERIFY_3340_FINALIZE=1` 逐产物追加对账块（**不重跑重命令**，
# 因此该分支必须在模式分派之前）。
if [ "${VERIFY_3340_FINALIZE:-0}" = "1" ]; then
  art="$(artifact_path "$MODE")"
  [ -s "$art" ] || { echo "ERROR: $art missing" >&2; exit 2; }
  out="$(verify_lib_finish "$ISSUE" --plan "$PLAN" 2>&1)"
  rc=$?
  printf '%s\n' "$out" >> "$art"
  printf '%s\n' "$out" >&2
  exit "$rc"
fi

case "$MODE" in
  r1) run_r1 ;;
  r2) run_r2 ;;
  r3) run_r3 ;;
  r4) run_r4 ;;
esac

if [ "$FAILED" != "0" ]; then
  printf 'RESULT: FAIL\n'
  exit 1
fi

if all_artifacts_present; then
  verify_lib_finish "$ISSUE" --plan "$PLAN"
  exit $?
fi

printf 'LIB_CONTRACT=deferred(pending_artifacts)\n'
verify_lib_result pass
exit $?
