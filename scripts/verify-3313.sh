#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3313.sh — Evidence Contract 执行器（#3313）
#
# 两阶段注册提交的收货地址被丢弃：form_data 有地址、user_addresses 为空。
#
# 用法：bash scripts/verify-3313.sh <r1..r9> [r1 ...]
#
#   r1 → docs/evidence/3313/R1-address-persist.txt
#        REG_ADDR_PERSISTED / REG_ADDR_IS_DEFAULT（真实 Postgres 事务入口）
#   r2 → docs/evidence/3313/R2-replay-idempotent.txt
#        REG_ADDR_REPLAY_ROWS（回调重放 + 建户前已有同地址，两条路径均恰 1 行）
#   r3 → docs/evidence/3313/R3-skipped-when-absent.txt
#        REG_ADDR_ABSENT_ROWS（未填地址不建行，注册照常 completed）
#   r4 → docs/evidence/3313/R4-failure-isolated.txt
#        REG_ADDR_FAIL_BLOCKED / REG_ADDR_FAIL_AUDIT_ROWS（删表注入失败 + 审计留痕）
#   r5 → docs/evidence/3313/R5-default-flag.txt
#        REG_ADDR_FIRST_DEFAULT / REG_ADDR_SECOND_DEFAULT（默认标记双态）
#   r6 → docs/evidence/3313/R6-h5-alert-render.txt
#        REG_ADDR_H5_CASES_PASS（H5 /register 渲染 + fireEvent：失败必告警 / 成功不告警）
#   r7 → docs/evidence/3313/R7-api-md.txt      API_MD_3313
#   r8 → docs/evidence/3313/R8-cases-registration.txt  CASES_REG_3313
#   r9 → docs/evidence/3313/R9-h5weapp-a25.txt H5WEAPP_A25
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 按计划合同对账；token 的唯一源是 `## Evidence Contract`）。
#   * 每条重命令独立持 host 锁（heavy-run.sh），不包住整批。
#   * 测试库 = 本机一次性 PostgreSQL（15433），禁止使用 dev 共享库。
#   * `go test` 零用例守卫：scripts/go-test-guard.sh（选择器零匹配不得判绿）。
# =============================================================================
set -uo pipefail

ISSUE=3313
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$REPO_ROOT" || exit 2
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$SCRIPT_DIR/verify-lib.sh"
# shellcheck source=scripts/go-test-guard.sh
. "$SCRIPT_DIR/go-test-guard.sh"

# --- 测试库（一次性容器，非 dev 共享库） -------------------------------------
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3313}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export TMPDIR="${TMPDIR:-$REPO_ROOT/tmp/gobuild-$ISSUE}"
export GOCACHE="${GOCACHE:-$HOME/.cache/ocbuild-$ISSUE/gocache}"
mkdir -p "$TMPDIR" "$GOCACHE" || exit 2

MODES=()
while [ $# -gt 0 ]; do
  case "$1" in
    r[1-9]) MODES+=("$1"); shift ;;
    -h|--help) sed -n '2,32p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "usage: $0 <r1|..|r9> [r1 ...]" >&2; exit 2 ;;
  esac
done
[ "${#MODES[@]}" -gt 0 ] || { echo "usage: $0 <r1|..|r9> [r1 ...]" >&2; exit 2; }

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"
heavy() { # heavy <cmd...> — 单条重命令持 host 锁
  if [ "${VERIFY_3313_NO_LOCK:-0}" = "1" ] || [ ! -x "$HEAVY_RUN" ]; then
    "$@"
  else
    bash "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  fi
}

WORK="$(mktemp -d "$REPO_ROOT/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1" >&2; }

# tok <file> <TOKEN> — 取最后一次 NAME=<int>；缺失一律 `-`
tok() {
  local value
  value="$(grep -hoE "$2=[0-9]+" "$1" 2>/dev/null | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:--}"
}

# expect <TOKEN> <actual> <expected>
expect() {
  local actual="$2" expected="$3"
  if [ "$actual" = "$expected" ]; then
    printf 'EXPECT:%s=%s OK\n' "$1" "$expected"
    return 0
  fi
  printf 'EXPECT:%s=%s MISMATCH actual=%s expected=%s\n' "$1" "$expected" "$actual" "$expected"
  return 1
}

# ---------------------------------------------------------------------------
# 后端行：真实 Postgres 事务入口（applySideEffects → completeRegistrationFromSession）
# ---------------------------------------------------------------------------
run_go_row() { # <mode> <TestName> ; sets LOG
  local mode="$1" test_name="$2"
  LOG="$WORK/$mode.log"
  ( cd "$REPO_ROOT/backend" && heavy go test ./handlers/ -run "^${test_name}\$" -v -count=1 ) >"$LOG" 2>&1
  local rc=$?
  printf '# --- cd backend && go test ./handlers -run ^%s$ -v -count=1 (exit=%s) ---\n' "$test_name" "$rc"
  grep -E '^(=== RUN|--- (PASS|FAIL|SKIP)|ok |FAIL|REG_ADDR_)' "$LOG" 2>/dev/null | head -n 40
  if ! gtg_verify_log "$LOG" "$mode" >/dev/null 2>&1; then
    printf 'ZERO_CASE_GUARD:%s FAIL\n' "$mode"
    return 1
  fi
  return "$rc"
}

run_r1() {
  verify_lib_provenance "$ISSUE" || return 2
  run_go_row r1 TestRegistrationAddress3313R1Persist || return 1
  local persisted is_default failed=0
  persisted="$(tok "$LOG" REG_ADDR_PERSISTED)"
  is_default="$(tok "$LOG" REG_ADDR_IS_DEFAULT)"
  emit REG_ADDR_PERSISTED "$persisted"
  emit REG_ADDR_IS_DEFAULT "$is_default"
  expect REG_ADDR_PERSISTED "$persisted" 1 || failed=1
  expect REG_ADDR_IS_DEFAULT "$is_default" 1 || failed=1
  return "$failed"
}

run_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  run_go_row r2 TestRegistrationAddress3313R2ReplayIdempotent || return 1
  local rows failed=0
  rows="$(tok "$LOG" REG_ADDR_REPLAY_ROWS)"
  emit REG_ADDR_REPLAY_ROWS "$rows"
  expect REG_ADDR_REPLAY_ROWS "$rows" 1 || failed=1
  return "$failed"
}

run_r3() {
  verify_lib_provenance "$ISSUE" || return 2
  run_go_row r3 TestRegistrationAddress3313R3SkippedWhenAbsent || return 1
  local rows audit failed=0
  rows="$(tok "$LOG" REG_ADDR_ABSENT_ROWS)"
  audit="$(tok "$LOG" REG_ADDR_ABSENT_AUDIT_ROWS)"
  emit REG_ADDR_ABSENT_ROWS "$rows"
  emit REG_ADDR_ABSENT_AUDIT_ROWS "$audit"
  expect REG_ADDR_ABSENT_ROWS "$rows" 0 || failed=1
  expect REG_ADDR_ABSENT_AUDIT_ROWS "$audit" 0 || failed=1
  return "$failed"
}

run_r4() {
  verify_lib_provenance "$ISSUE" || return 2
  run_go_row r4 TestRegistrationAddress3313R4FailureIsolated || return 1
  local blocked audit failed=0
  blocked="$(tok "$LOG" REG_ADDR_FAIL_BLOCKED)"
  audit="$(tok "$LOG" REG_ADDR_FAIL_AUDIT_ROWS)"
  emit REG_ADDR_FAIL_BLOCKED "$blocked"
  emit REG_ADDR_FAIL_AUDIT_ROWS "$audit"
  expect REG_ADDR_FAIL_BLOCKED "$blocked" 0 || failed=1
  expect REG_ADDR_FAIL_AUDIT_ROWS "$audit" 1 || failed=1
  return "$failed"
}

run_r5() {
  verify_lib_provenance "$ISSUE" || return 2
  run_go_row r5 TestRegistrationAddress3313R5DefaultFlag || return 1
  local first second failed=0
  first="$(tok "$LOG" REG_ADDR_FIRST_DEFAULT)"
  second="$(tok "$LOG" REG_ADDR_SECOND_DEFAULT)"
  emit REG_ADDR_FIRST_DEFAULT "$first"
  emit REG_ADDR_SECOND_DEFAULT "$second"
  expect REG_ADDR_FIRST_DEFAULT "$first" 1 || failed=1
  expect REG_ADDR_SECOND_DEFAULT "$second" 0 || failed=1
  return "$failed"
}

# ---------------------------------------------------------------------------
# 前端行：H5 /register 真实渲染（jsdom）+ fireEvent
# ---------------------------------------------------------------------------
run_r6() {
  verify_lib_provenance "$ISSUE" || return 2
  local log="$WORK/r6.log" test_file="scripts/page-smoke/register-address-3313.test.jsx"
  ( cd "$REPO_ROOT/frontend-mobile" && \
      heavy node node_modules/vitest/vitest.mjs run --config vitest.config.js "$test_file" ) >"$log" 2>&1
  local rc=$?
  printf '# --- cd frontend-mobile && vitest run %s (exit=%s) ---\n' "$test_file" "$rc"
  grep -E '^(REG_ADDR_|✓|×|Tests +|Test Files +|FAIL|⎯)' "$log" 2>/dev/null | head -n 30
  local cases failed=0
  cases="$(tok "$log" REG_ADDR_H5_CASES_PASS)"
  emit REG_ADDR_H5_CASES_PASS "$cases"
  expect REG_ADDR_H5_CASES_PASS "$cases" 2 || failed=1
  [ "$rc" = "0" ] || failed=1
  return "$failed"
}

# ---------------------------------------------------------------------------
# 文档行：静态断言（行内容 = 落库语义的唯一权威）
# ---------------------------------------------------------------------------
run_r7() {
  verify_lib_provenance "$ISSUE" || return 2
  local f="docs/spec/api/api.md" ok=0 failed=0
  if grep -qE '收货地址落库（#3313）' "$f" \
     && grep -q 'registration_address_persist_failed' "$f" \
     && grep -q 'district' "$f" \
     && grep -q 'user_id + recipient_name + phone + detail' "$f" \
     && grep -q 'recipient_name' "$f"; then
    ok=1
  fi
  emit API_MD_3313 "$ok"
  expect API_MD_3313 "$ok" 1 || failed=1
  return "$failed"
}

run_r8() {
  verify_lib_provenance "$ISSUE" || return 2
  local f="docs/cases/registration-h5.md" row ok=0 failed=0
  row="$(grep -F '| 收货地址 |' "$f" 2>/dev/null | head -n 1)"
  printf '# row=%s\n' "${row:-<missing>}"
  if [ -n "$row" ] \
     && printf '%s' "$row" | grep -q 'POST /api/user/addresses' \
     && printf '%s' "$row" | grep -q '事务内落' \
     && printf '%s' "$row" | grep -q '#3313'; then
    ok=1
  fi
  emit CASES_REG_3313 "$ok"
  expect CASES_REG_3313 "$ok" 1 || failed=1
  return "$failed"
}

run_r9() {
  verify_lib_provenance "$ISSUE" || return 2
  local f="docs/cases/h5-weapp-differences.md" row ok=0 failed=0
  row="$(grep -E '^\| A[0-9]+ \| 注册时填写的收货地址落库路径（#3313）' "$f" 2>/dev/null | head -n 1)"
  printf '# row=%s\n' "${row:-<missing>}"
  # 计划按「A25」编号撰写，但 A25 已被 #3122（成员添加/邀请）占用 → 本行以 A26 登记。
  printf '# note: plan R9 写 A25；A25 已被 #3122 占用，本条以 A26 登记（内容口径不变）\n'
  if [ -n "$row" ] \
     && printf '%s' "$row" | grep -q '支付回调建户事务内' \
     && printf '%s' "$row" | grep -q 'user_id+recipient_name+phone+detail'; then
    ok=1
  fi
  emit H5WEAPP_A25 "$ok"
  expect H5WEAPP_A25 "$ok" 1 || failed=1
  return "$failed"
}

# ---------------------------------------------------------------------------
# main：先落盘 artifact 本体（含 provenance），再按合同对账追加 RESULT 行。
# ---------------------------------------------------------------------------
artifact_for() {
  case "$1" in
    r1) printf 'docs/evidence/%s/R1-address-persist.txt\n' "$ISSUE" ;;
    r2) printf 'docs/evidence/%s/R2-replay-idempotent.txt\n' "$ISSUE" ;;
    r3) printf 'docs/evidence/%s/R3-skipped-when-absent.txt\n' "$ISSUE" ;;
    r4) printf 'docs/evidence/%s/R4-failure-isolated.txt\n' "$ISSUE" ;;
    r5) printf 'docs/evidence/%s/R5-default-flag.txt\n' "$ISSUE" ;;
    r6) printf 'docs/evidence/%s/R6-h5-alert-render.txt\n' "$ISSUE" ;;
    r7) printf 'docs/evidence/%s/R7-api-md.txt\n' "$ISSUE" ;;
    r8) printf 'docs/evidence/%s/R8-cases-registration.txt\n' "$ISSUE" ;;
    r9) printf 'docs/evidence/%s/R9-h5weapp-a25.txt\n' "$ISSUE" ;;
  esac
}

FAILED=0
for mode in "${MODES[@]}"; do
  OUT="$(artifact_for "$mode")"
  BODY="$WORK/body-$mode.txt"

  case "$mode" in
    r1) run_r1 > "$BODY" 2>&1 ;;
    r2) run_r2 > "$BODY" 2>&1 ;;
    r3) run_r3 > "$BODY" 2>&1 ;;
    r4) run_r4 > "$BODY" 2>&1 ;;
    r5) run_r5 > "$BODY" 2>&1 ;;
    r6) run_r6 > "$BODY" 2>&1 ;;
    r7) run_r7 > "$BODY" 2>&1 ;;
    r8) run_r8 > "$BODY" 2>&1 ;;
    r9) run_r9 > "$BODY" 2>&1 ;;
  esac
  BODY_RC=$?
  cat "$BODY" > "$OUT"

  if [ "$BODY_RC" != "0" ]; then
    echo "MODE_FAILED=$mode rc=$BODY_RC" >&2
    verify_lib_result fail >> "$OUT"
    FAILED=1
  else
    verify_lib_finish "$ISSUE" >> "$OUT" || FAILED=1
  fi
  echo "ARTIFACT:$OUT" >&2
done

exit "$FAILED"
