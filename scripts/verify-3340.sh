#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3340.sh — evidence runner for #3340
#   按 worker 隔离测试库 → handlers 包内并行（分片测试进程）
#
# 用法：bash scripts/verify-3340.sh <r1|r2|r3|r4>
#   r1  docs/evidence/3340/R1-serial-and-selftest.txt
#       串行基线 + gate 离线自测（8 例）+ worker 命名（空/0/k）
#   r2  docs/evidence/3340/R2-shard-round1.txt
#       分片第 1 轮：独立 run 库、克隆无竞态、用例零丢失、并发成立
#   r3  docs/evidence/3340/R3-shard-round2.txt
#       分片第 2 轮：失败集合与第 1 轮逐字相同
#   r4  docs/evidence/3340/R4-docs-and-budget.txt
#       文档锚点（中英对等）、gate 默认值、gate-wave 预算评估 + 上游 Issue
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 只用一次性测试库（POSTGRES_PORT=15433 / TUNELOOP_TEST_DB），不碰开发库。
#   * 重命令（全量 gate）经 host 锁（heavy-run.sh）；调用方已持锁时用
#     VERIFY_3340_NO_LOCK=1。
#   * r2/r3 的内存门槛是硬约束：MemAvailable < 2 × GATE_SHARD_MIN_MEM_MB 时
#     直接 exit 2（不得降级成 1 分片充数）。
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *)
    sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//' >&2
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
  FIX_REF="$(git log --format=%H --grep="^fix(issue-$ISSUE)" -1 2>/dev/null || true)"
fi
export FIX_REF="${FIX_REF:-HEAD}"

if ! verify_lib_provenance "$ISSUE"; then
  echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2
  exit 2
fi
printf 'GENERATED_AT_HEAD=%s\n' "$(git rev-parse HEAD)"

FAILED=0
fail() { printf 'FAIL:%s\n' "$*"; FAILED=1; }
emit() { verify_lib_emit "$1=$2" || { FAILED=1; echo "EMIT_FAILED:$1=$2" >&2; }; }
want() { # TOKEN EXPECTED ACTUAL
  local token="$1" expected="$2" actual="${3:-}"
  if [ "$actual" = "$expected" ]; then
    emit "$token" "$expected"
  else
    emit "$token" 0
    fail "$token expected=$expected actual=${actual:-<empty>}"
  fi
}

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

# gate_token NAME FILE [DEFAULT] — gate stdout 里的 `NAME=value` 最后取值。
gate_token() {
  local name="$1" file="$2" fallback="${3:-}" value
  value="$(grep -E "^${name}=" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2-)"
  printf '%s\n' "${value:-$fallback}"
}

count_lines() { # FILE REGEX
  local file="$1" re="$2" n
  n="$(grep -cE "$re" "$file" 2>/dev/null || true)"
  case "$n" in ''|*[!0-9]*) n=0 ;; esac
  printf '%s\n' "$n"
}

# independent RUN count from a `-v` gate log (top-level names only).
run_count() {
  local file="$1" n
  n="$(grep -E '^=== RUN   [^/[:space:]]+$' "$file" 2>/dev/null \
    | sed -E 's/^=== RUN   //' | LC_ALL=C sort -u | wc -l | tr -d ' ' || true)"
  case "$n" in ''|*[!0-9]*) n=0 ;; esac
  printf '%s\n' "$n"
}

static_test_total() {
  local dir="$REPO/backend/handlers" f
  local -a files=("$dir"/*_test.go)
  local n
  n="$(grep -hE '^func (Test[A-Za-z0-9_]*)\(t \*testing\.T\)' "${files[@]}" 2>/dev/null | wc -l | tr -d ' ' || true)"
  case "$n" in ''|*[!0-9]*) n=0 ;; esac
  printf '%s\n' "$n"
}

require_mem_for_shards() { # MIN_MB
  local min="$1" avail
  avail="$(awk '/^MemAvailable:/ { print int($2/1024); exit }' /proc/meminfo 2>/dev/null || echo 0)"
  case "$avail" in ''|*[!0-9]*) avail=0 ;; esac
  printf 'MEM_AVAILABLE_MB=%s\n' "$avail" >&2
  if [ "$avail" -lt "$min" ]; then
    echo "ERROR:MEM_AVAILABLE_BELOW_SHARD_MIN avail=${avail}MB need=${min}MB (不得降级为 1 分片充数)" >&2
    return 2
  fi
  return 0
}

# run_gate_serial LOGFILE OUT
run_gate_serial() {
  local log="$1" out="$2"
  heavy env GATE_HANDLERS_SHARDS=1 bash scripts/gate.sh --log "$log" >"$out" 2>"$WORK/gate-serial.err"
}

run_gate_sharded() {
  local log="$1" out="$2"
  heavy env GATE_HANDLERS_SHARDS=2 bash scripts/gate.sh --log "$log" >"$out" 2>"$WORK/gate-sharded.err"
}

run_worker_test() { # WORKER LABEL -> log
  local worker="$1" label="$2"
  local log="$WORK/worker-$label.log"
  ( cd backend && TUNELOOP_TEST_WORKER="$worker" heavy go test ./handlers \
      -run '^TestDatabaseIsolation$' -count=1 -v ) >"$log" 2>&1
  printf '%s\n' "$log"
}

run_r1() {
  # --- gate selftest (offline) ------------------------------------------------
  bash scripts/gate.sh --selftest >"$WORK/selftest.out" 2>"$WORK/selftest.err"
  local selftest_rc=$?
  local cases fails
  cases="$(gate_token SELFTEST_CASES_RUN "$WORK/selftest.out" 0)"
  fails="$(gate_token SELFTEST_CASES_FAIL "$WORK/selftest.out" 0)"
  want SELFTEST_CASES_RUN 8 "$cases"
  want SELFTEST_CASES_FAIL 0 "$fails"
  if [ "$selftest_rc" != "0" ]; then fail "selftest rc=$selftest_rc"; fi

  detect_case() { # CASE_N -> 1/0
    local n="$1"
    if grep -qx "SELFTEST_CASE_${n}=PASS" "$WORK/selftest.out"; then echo 1; else echo 0; fi
  }
  want SELFTEST_DROP_DETECTED 1 "$(detect_case 2)"
  want SELFTEST_DUP_DETECTED 1 "$(detect_case 3)"
  want SELFTEST_EMPTY_DETECTED 1 "$(detect_case 4)"
  want SELFTEST_WORKER_DISTINCT 1 "$(detect_case 5)"
  want SELFTEST_FAIL_PROPAGATED 1 "$(detect_case 6)"
  want SELFTEST_MEM_CLAMPED 1 "$(detect_case 7)"
  want SELFTEST_SERIAL_CMD_UNCHANGED 1 "$(detect_case 8)"

  # --- serial FULL_GATE_CMD 逐字不变 ------------------------------------------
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

  # --- worker 命名（空 / 0 / k） ----------------------------------------------
  local log_empty log_zero log_one
  log_empty="$(run_worker_test "" empty)"
  log_zero="$(run_worker_test 0 zero)"
  log_one="$(run_worker_test 1 one)"
  local name_empty name_zero name_one
  name_empty="$(gate_token TEST_DB_NAME "$log_empty")"
  name_zero="$(gate_token TEST_DB_NAME "$log_zero")"
  name_one="$(gate_token TEST_DB_NAME "$log_one")"
  local worker_absent=1
  case "$name_empty" in "$TUNELOOP_TEST_DB") ;; *) worker_absent=0 ;; esac
  case "$name_zero" in "$TUNELOOP_TEST_DB") ;; *) worker_absent=0 ;; esac
  case "$name_one" in "${TUNELOOP_TEST_DB}_w1") ;; *) worker_absent=0 ;; esac
  want SERIAL_WORKER_SUFFIX_ABSENT 1 "$worker_absent"

  # --- 串行全量基线（before 侧） ----------------------------------------------
  local serial_log="$WORK/serial-gate.log" serial_out="$WORK/serial-gate.out"
  run_gate_serial "$serial_log" "$serial_out"
  local serial_rc=$?
  # 失败集合落盘（小而可复现），避免 WORK 清理后无法归因。
  grep -E '^(--- FAIL:|panic:|FAIL[[:space:]])' "$serial_log" 2>/dev/null \
    | LC_ALL=C sort -u > "$RAW_DIR/serial-fails.txt" || true
  if [ "$serial_rc" != "0" ]; then
    fail "serial gate rc=$serial_rc (failures: docs/evidence/$ISSUE/raw/serial-fails.txt)"
  fi
  local serial_dur handlers_sec slowest fail_count panic_count pkg57
  serial_dur="$(gate_token DURATION_SEC "$serial_out" 0)"
  slowest="$(gate_token SLOWEST_PKG "$serial_out" none)"
  handlers_sec="$(gate_token SLOWEST_PKG_SEC "$serial_out" 0)"
  fail_count="$(count_lines "$serial_log" '^--- FAIL:')"
  panic_count="$(count_lines "$serial_log" '^panic:')"
  pkg57="$(count_lines "$serial_log" '57P01')"
  case "$serial_dur" in ''|*[!0-9]*) serial_dur=0 ;; esac
  case "$handlers_sec" in ''|*[!0-9]*) handlers_sec=0 ;; esac
  [ "$serial_dur" -gt 0 ] || fail "SERIAL_GATE_DURATION_SEC=0"
  [ "$handlers_sec" -gt 0 ] || fail "SERIAL_HANDLERS_SEC=0"
  [ "$slowest" = "tuneloop-backend/handlers" ] || fail "SLOWEST_PKG=$slowest"
  want SERIAL_FAIL_COUNT 0 "$fail_count"
  want SERIAL_PANIC_COUNT 0 "$panic_count"
  want SERIAL_SQLSTATE_57P01 0 "$pkg57"
  emit SERIAL_GATE_DURATION_SEC "$serial_dur"
  emit SERIAL_HANDLERS_SEC "$handlers_sec"
}

run_shard_round() { # OUT_BASENAME
  local base="$1" log="$WORK/$base.log" out="$WORK/$base.out"
  require_mem_for_shards $(( 2 * ${GATE_SHARD_MIN_MEM_MB:-1200} )) || exit 2
  run_gate_sharded "$log" "$out"
  local rc=$?
  if [ "$rc" != "0" ]; then
    cp "$log" "$RAW_DIR/$base-raw.log" 2>/dev/null || true
    echo "ERROR:sharded gate rc=$rc (see docs/evidence/$ISSUE/raw/$base-raw.log)" >&2
  fi
  printf '%s\n' "$log"
}

run_r2() {
  local log out
  log="$(run_shard_round "r2_shard_round1")"
  out="$WORK/r2_shard_round1.out"
  [ -f "$out" ] || { echo "ERROR: missing gate output" >&2; exit 2; }

  local mode shards total run eq coverage dup dbdistinct overlap cloneerr pkg57 hfail
  local sharded_fail sharded_panic duration speedup
  mode="$(gate_token GATE_MODE "$out")"
  shards="$(gate_token HANDLERS_SHARDS "$out" 0)"
  total="$(gate_token HANDLERS_TEST_TOTAL "$out" 0)"
  run="$(gate_token HANDLERS_TESTS_RUN "$out" 0)"
  eq="$(gate_token TESTS_RUN_EQ_TOTAL "$out" 0)"
  coverage="$(gate_token SHARD_COVERAGE_OK "$out" 0)"
  dup="$(gate_token SHARD_DUP "$out" 0)"
  dbdistinct="$(gate_token SHARD_DB_DISTINCT "$out" 0)"
  overlap="$(gate_token SHARD_OVERLAP "$out" 0)"
  cloneerr="$(gate_token SHARD_CLONE_ERROR "$out" 0)"
  pkg57="$(gate_token SQLSTATE_57P01_COUNT "$out" 0)"
  hfail="$(gate_token HANDLERS_FAIL "$out" 0)"
  duration="$(gate_token DURATION_SEC "$out" 0)"
  sharded_fail="$(count_lines "$log" '^--- FAIL:')"
  sharded_panic="$(count_lines "$log" '^panic:')"

  # 独立复算：静态用例数 / 实跑用例数（不采信 gate 自报值）。
  local total_indep run_indep
  total_indep="$(static_test_total)"
  run_indep="$(run_count "$log")"

  [ "$mode" = "sharded" ] || fail "GATE_MODE=$mode"
  want HANDLERS_SHARDS 2 "$shards"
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
  want HANDLERS_FAIL 0 "$hfail"
  want SHARDED_FAIL_COUNT 0 "$sharded_fail"
  want SHARDED_PANIC_COUNT 0 "$sharded_panic"
  case "$duration" in ''|*[!0-9]*) duration=0 ;; esac
  [ "$duration" -gt 0 ] || fail "SHARDED_DURATION_SEC=0"
  emit SHARDED_DURATION_SEC "$duration"

  # SPEEDUP_PCT 需 R1 的串行墙钟（before 侧）。
  local serial_dur speedup_pct=0
  serial_dur="$(gate_token SERIAL_GATE_DURATION_SEC "$OUT_DIR/R1-serial-and-selftest.txt" 0)"
  case "$serial_dur" in ''|*[!0-9]*) serial_dur=0 ;; esac
  if [ "$serial_dur" -gt 0 ] && [ "$duration" -gt 0 ]; then
    speedup_pct="$(awk -v s="$serial_dur" -v f="$duration" 'BEGIN { printf "%d", (s - f) * 100 / s }')"
    case "$speedup_pct" in -*) speedup_pct=0 ;; esac
  fi
  emit SPEEDUP_PCT "$speedup_pct"

  # 落盘第 1 轮失败集合（供 r3 做逐字比较；不污染合同产物）。
  grep -E '^(--- FAIL:|panic:)' "$log" 2>/dev/null | LC_ALL=C sort -u > "$RAW_DIR/r2-fails.txt" || true
  cp "$out" "$RAW_DIR/r2-gate-tokens.txt" 2>/dev/null || true
}

run_r3() {
  local r2_artifact="$OUT_DIR/R2-shard-round1.txt"
  [ -f "$r2_artifact" ] || { echo "ERROR: missing $r2_artifact (run r2 first)" >&2; exit 2; }
  [ -f "$RAW_DIR/r2-fails.txt" ] || { echo "ERROR: missing $RAW_DIR/r2-fails.txt (run r2 first)" >&2; exit 2; }

  local log out
  log="$(run_shard_round "r3_shard_round2")"
  out="$WORK/r3_shard_round2.out"
  [ -f "$out" ] || { echo "ERROR: missing gate output" >&2; exit 2; }

  local duration fail_count panic_count pkg57 dbdistinct
  duration="$(gate_token DURATION_SEC "$out" 0)"
  fail_count="$(count_lines "$log" '^--- FAIL:')"
  panic_count="$(count_lines "$log" '^panic:')"
  pkg57="$(count_lines "$log" '57P01')"
  dbdistinct="$(gate_token SHARD_DB_DISTINCT "$out" 0)"
  case "$duration" in ''|*[!0-9]*) duration=0 ;; esac
  [ "$duration" -gt 0 ] || fail "ROUND2_DURATION_SEC=0"
  emit ROUND2_DURATION_SEC "$duration"
  want ROUND2_FAIL_COUNT 0 "$fail_count"
  want ROUND2_SQLSTATE_57P01 0 "$pkg57"
  want ROUND2_PANIC_COUNT 0 "$panic_count"
  want ROUND2_SHARD_DB_DISTINCT 2 "$dbdistinct"

  grep -E '^(--- FAIL:|panic:)' "$log" 2>/dev/null | LC_ALL=C sort -u > "$WORK/r3-fails.txt" || true
  local faildiff
  faildiff="$(comm -3 "$RAW_DIR/r2-fails.txt" "$WORK/r3-fails.txt" | wc -l | tr -d ' ')"
  case "$faildiff" in ''|*[!0-9]*) faildiff=99 ;; esac
  want ROUND2_FAILDIFF 0 "$faildiff"

  # STABILITY_TWO_ROUNDS：两轮均 0 失败 / 0 57P01 / 0 panic，且失败集合一致。
  local r2_fail r2_57 r2_panic r2_db
  r2_fail="$(gate_token HANDLERS_FAIL "$r2_artifact" 0)"
  r2_57="$(gate_token SQLSTATE_57P01_COUNT "$r2_artifact" 0)"
  r2_panic="$(gate_token SHARDED_PANIC_COUNT "$r2_artifact" 0)"
  r2_db="$(gate_token SHARD_DB_DISTINCT "$r2_artifact" 0)"
  local stable=0
  if [ "$fail_count" = "0" ] && [ "$panic_count" = "0" ] && [ "$pkg57" = "0" ] \
     && [ "$faildiff" = "0" ] && [ "$dbdistinct" = "2" ] \
     && [ "$r2_fail" = "0" ] && [ "$r2_57" = "0" ] && [ "$r2_panic" = "0" ] && [ "$r2_db" = "2" ]; then
    stable=1
  fi
  want STABILITY_TWO_ROUNDS 1 "$stable"
}

run_r4() {
  local r2_artifact="$OUT_DIR/R2-shard-round1.txt"
  [ -f "$r2_artifact" ] || { echo "ERROR: missing $r2_artifact (run r2 first)" >&2; exit 2; }

  anchor() { grep -cF -- "$2" "$1" 2>/dev/null || true; }
  anchor_ok() { [ "$(anchor "$1" "$2")" = "1" ] && echo 1 || echo 0; }

  want DOC_WORKER_SECTION 1 "$(anchor_ok "$DOC_ZH" '## 按 worker 隔离（#3340）')"
  want DOC_N_M_RELATION 1 "$(anchor_ok "$DOC_ZH" 'N_eff = min(N, nproc, MemAvailable / GATE_SHARD_MIN_MEM_MB)')"
  want DOC_TPL_LOCK 1 "$( [ "$(anchor "$DOC_ZH" 'PrepareRunDatabase')" -ge 1 ] && [ "$(anchor "$DOC_ZH" 'pg_advisory_lock(7341001)')" -ge 1 ] && echo 1 || echo 0)"
  want DOC_ROLLBACK 1 "$( [ "$(anchor "$DOC_ZH" 'GATE_HANDLERS_SHARDS=1')" -ge 1 ] && echo 1 || echo 0)"
  want DOC_NOT_PARALLEL_RATIONALE 1 "$( [ "$(anchor "$DOC_ZH" 't.Parallel')" -ge 2 ] && echo 1 || echo 0)"
  want DOC_WAVE_BUDGET 1 "$( [ "$(anchor "$DOC_ZH" 'gate-wave')" -ge 1 ] && [ "$(anchor "$DOC_ZH" 'HiJohns/opencode#455')" -ge 1 ] && echo 1 || echo 0)"

  # 中英对等：共享锚点在两份文档中的命中次数逐项相等。
  local parity=1 a
  for a in 'GATE_HANDLERS_SHARDS' 'PrepareRunDatabase' 'pg_advisory_lock(7341001)' 'GATE_HANDLERS_SHARDS=1' 't.Parallel'; do
    if [ "$(anchor "$DOC_ZH" "$a")" != "$(anchor "$DOC_EN" "$a")" ]; then
      parity=0
      fail "DOC_EN_PARITY anchor=$a zh=$(anchor "$DOC_ZH" "$a") en=$(anchor "$DOC_EN" "$a")"
    fi
  done
  want DOC_EN_PARITY 1 "$parity"

  want DOC_BUDGET_DECOUPLE 1 "$( [ "$(anchor "$DOC_BUDGET" '预算与运行时解耦评估（#3340）')" = "1" ] && [ "$(anchor "$DOC_BUDGET" 'HiJohns/opencode#455')" -ge 1 ] && echo 1 || echo 0)"

  # 预算快照 == R2 实测静态用例数。
  local snap r2_total
  snap="$(sed -n 's/^slowest_pkg_samples_now:[[:space:]]*\([0-9][0-9]*\).*$/\1/p' "$DOC_BUDGET" | head -1)"
  r2_total="$(gate_token HANDLERS_TEST_TOTAL "$r2_artifact" 0)"
  want DOC_BUDGET_SNAPSHOT_MATCH 1 "$( [ -n "$snap" ] && [ "$snap" = "$r2_total" ] && echo 1 || echo 0)"

  # gate 默认值 == D2 规则在 R1/R2 实测上的结论。
  local default_shards serial_dur sharded_dur r2_fail r2_57 expected_default match
  default_shards="$(GATE_HANDLERS_SHARDS= bash scripts/gate.sh --print 2>/dev/null | sed -n 's/^HANDLERS_SHARDS_DEFAULT=//p')"
  serial_dur="$(gate_token SERIAL_GATE_DURATION_SEC "$OUT_DIR/R1-serial-and-selftest.txt" 0)"
  sharded_dur="$(gate_token SHARDED_DURATION_SEC "$r2_artifact" 0)"
  r2_fail="$(gate_token HANDLERS_FAIL "$r2_artifact" 0)"
  r2_57="$(gate_token SQLSTATE_57P01_COUNT "$r2_artifact" 0)"
  case "$serial_dur" in ''|*[!0-9]*) serial_dur=0 ;; esac
  case "$sharded_dur" in ''|*[!0-9]*) sharded_dur=0 ;; esac
  expected_default=1
  if [ "$serial_dur" -gt 0 ] && [ "$sharded_dur" -gt 0 ] \
     && [ $(( sharded_dur * 100 )) -le $(( serial_dur * 85 )) ] \
     && [ "$r2_fail" = "0" ] && [ "$r2_57" = "0" ]; then
    expected_default=2
  fi
  match=0
  if [ "$default_shards" = "$expected_default" ] && { [ "$default_shards" = "1" ] || [ "$default_shards" = "2" ]; }; then
    match=1
  fi
  want GATE_DEFAULT_MATCHES_EVIDENCE 1 "$match"
  emit GATE_SHARDS_DEFAULT "${default_shards:-0}"

  # 上游 Issue 已建（只读查询；查不到 → 0 判红）。
  local up=0
  if gh issue view 455 --repo HiJohns/opencode --json number,body,state >"$WORK/upstream.json" 2>"$WORK/upstream.err"; then
    if grep -q '3340' "$WORK/upstream.json"; then up=1; fi
  fi
  want UPSTREAM_ISSUE_EXISTS 1 "$up"
}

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

verify_lib_finish "$ISSUE" --plan "$PLAN"
exit $?
