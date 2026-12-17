#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3551.sh — evidence runner for #3551
#   补缴/定损到账被自动退回（应结口径 + term_version 分单位）
#
# 用法：bash scripts/verify-3551.sh <r1|r2|r3|r4|r5|r6>
#   r1  docs/evidence/3551/R1-shortfall-no-refund.txt   （补缴到账闭环不误退款）
#   r2  docs/evidence/3551/R2-due-resolver.txt          （应结纯函数 + 真超收回归）
#   r3  docs/evidence/3551/R3-build-regression.txt      （go build + 既有回归测试）
#   r4  docs/evidence/3551/R4-docs.txt                  （记账规则文档同步）
#   r5  docs/evidence/3551/R5-damage-no-refund.txt      （定损到账闭环不误退款）
#   r6  docs/evidence/3551/R6-term-version-units.txt    （term_version 分单位与读侧兼容）
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 按计划合同对账；token 的唯一源是 `## Evidence Contract`）。
#   * 重命令（go build / go test）经 ~/.config/opencode/scripts/heavy-run.sh
#     （host 锁只覆盖命令本身）。
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# #2918：零用例守卫
. "$SCRIPT_DIR/go-test-guard.sh"

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6) ;;
  *)
    sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3551
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

case "$MODE" in
  r1) OUT="$OUT_DIR/R1-shortfall-no-refund.txt" ;;
  r2) OUT="$OUT_DIR/R2-due-resolver.txt" ;;
  r3) OUT="$OUT_DIR/R3-build-regression.txt" ;;
  r4) OUT="$OUT_DIR/R4-docs.txt" ;;
  r5) OUT="$OUT_DIR/R5-damage-no-refund.txt" ;;
  r6) OUT="$OUT_DIR/R6-term-version-units.txt" ;;
esac

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-3600}"
heavy() { # heavy <cmd...> — 单条重命令持 host 锁（不包住整批）
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1" >&2; }

token_of() {
  local log="$1" name="$2" def="${3:--}" val
  val="$(grep -hoE "(^|[^A-Za-z0-9_])$name=[0-9]+" "$log" 2>/dev/null | grep -oE "$name=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s' "${val:-$def}"
}

expect() {
  local actual="$2" expected="$3"
  if [ "$actual" = "$expected" ]; then
    printf 'EXPECT:%s=%s OK\n' "$1" "$expected"
    return 0
  fi
  printf 'EXPECT:%s=%s MISMATCH actual=%s expected=%s\n' "$1" "$expected" "$actual" "$actual" >&2
  return 1
}

go_env() {
  export PATH="/usr/local/go/bin:$PATH"
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3551}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-3551}"
  export GIN_MODE=release
  unset TUNELOOP_TEST_ALLOW_SKIP
  local build_root="${BUILD_CACHE_ROOT:-$HOME/.cache/tuneloop-build/issue-$ISSUE}"
  mkdir -p "$build_root/tmp"
  export TMPDIR="$build_root/tmp"
  export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
}

run_go_test() { # <regex> <log> <label>
  local regex="$1" log="$2" label="$3" rc
  go_env
  ( cd "$REPO/backend" && heavy go test ./handlers -run "$regex" -count=1 -v -timeout 10m ) > "$log" 2>&1
  rc=$?
  if ! gtg_verify_log "$log" "$label" > "$WORK/guard-$label.txt" 2>&1; then
    rc=1
  fi
  printf '# go test ./handlers -run %s: exit=%s\n' "$regex" "$rc"
  return "$rc"
}

run_r1() {
  local log="$WORK/r1.log" failed=0 rc token actual
  run_go_test '^TestShortfallSettlement3551_Flow$' "$log" "verify-3551 r1"
  rc=$?
  if [ "$rc" != "0" ]; then
    failed=1
  fi
  for pair in \
    SHORTFALL_REFUND_RECORDS:0 SHORTFALL_REFUND_CALLS:0 \
    SETTLEMENT_REFUND_STATUS_COMPLETED:1 ORDER_STATUS_COMPLETED:1 \
    CASH_REFUNDABLE_CENTS:0 PENDING_SHORTFALL_LEFT:0 INSTRUMENT_AVAILABLE:1; do
    token="${pair%%:*}"
    local expected="${pair#*:}"
    actual="$(token_of "$log" "$token" 0)"
    emit "$token" "$actual"
    expect "$token" "$actual" "$expected" || failed=1
  done
  return "$failed"
}

run_r2() {
  local log="$WORK/r2.log" failed=0 rc token actual
  run_go_test '^TestShortfallSettlement3551_Due$' "$log" "verify-3551 r2"
  rc=$?
  if [ "$rc" != "0" ]; then
    failed=1
  fi
  for pair in \
    DUE_ISSUE_CENTS:120 EXCESS_ISSUE_CENTS:0 \
    DUE_ADDITIONAL_SHIPPING_CENTS:120 DUE_DISCOUNTED_CENTS:100 \
    DUE_LEGACY_FALLBACK_CENTS:300000 EXCESS_TRUE_OVERPAY_CENTS:70000 \
    TRUE_OVERPAY_REFUND_CALLS:1 TRUE_OVERPAY_REFUND_RECORDS:1; do
    token="${pair%%:*}"
    local expected="${pair#*:}"
    actual="$(token_of "$log" "$token" 0)"
    emit "$token" "$actual"
    expect "$token" "$actual" "$expected" || failed=1
  done
  return "$failed"
}

run_r3() {
  local failed=0 build_rc test_rc log="$WORK/r3-tests.log"
  go_env
  ( cd "$REPO/backend" && heavy go build ./... ) > "$WORK/r3-build.log" 2>&1
  build_rc=$?
  printf '# cd backend && go build ./...: exit=%s\n' "$build_rc"
  if [ "$build_rc" != "0" ]; then
    tail -n 20 "$WORK/r3-build.log" >&2 || true
    failed=1
  fi
  emit GO_BUILD_EXIT "$build_rc"
  expect GO_BUILD_EXIT "$build_rc" 0 || failed=1

  ( cd "$REPO/backend" && heavy go test ./handlers \
      -run '^(TestMatrix_ShortfallExcessRefund_2268|TestShortfallExcess_NoRentPayment_2278|TestComputeSettlement_SupplementWaive_CancelsShortfall)$' \
      -count=1 -v -timeout 10m ) > "$log" 2>&1
  test_rc=$?
  if ! gtg_verify_log "$log" "verify-3551 r3 existing tests" > "$WORK/guard-r3.txt" 2>&1; then
    test_rc=1
  fi
  printf '# existing shortfall tests: exit=%s\n' "$test_rc"
  if [ "$test_rc" != "0" ]; then
    tail -n 20 "$log" >&2 || true
    failed=1
  fi
  emit EXISTING_SHORTFALL_TESTS_EXIT "$test_rc"
  expect EXISTING_SHORTFALL_TESTS_EXIT "$test_rc" 0 || failed=1

  local damage_log="$WORK/r3-damage.log" damage_rc
  ( cd "$REPO/backend" && heavy go test ./handlers \
      -run '^TestApplySideEffects_DamageWaive_NoRollback$' \
      -count=1 -v -timeout 10m ) > "$damage_log" 2>&1
  damage_rc=$?
  if ! gtg_verify_log "$damage_log" "verify-3551 r3 damage 1855" > "$WORK/guard-r3-damage.txt" 2>&1; then
    damage_rc=1
  fi
  printf '# existing damage 1855 test: exit=%s\n' "$damage_rc"
  if [ "$damage_rc" != "0" ]; then
    tail -n 20 "$damage_log" >&2 || true
    failed=1
  fi
  emit EXISTING_DAMAGE_1855_EXIT "$damage_rc"
  expect EXISTING_DAMAGE_1855_EXIT "$damage_rc" 0 || failed=1

  local term_log="$WORK/r3-term-version.log" term_rc
  ( cd "$REPO/backend" && heavy go test ./handlers \
      -run '^(TestOrderTermVersion_InitialSnapshot_2282|TestOrderTermVersion_RenewalAppend_2282|TestOrderTermVersion_MultiRenewalImmutable_2282)$' \
      -count=1 -v -timeout 10m ) > "$term_log" 2>&1
  term_rc=$?
  if ! gtg_verify_log "$term_log" "verify-3551 r3 term version" > "$WORK/guard-r3-term.txt" 2>&1; then
    term_rc=1
  fi
  printf '# existing term_version tests: exit=%s\n' "$term_rc"
  if [ "$term_rc" != "0" ]; then
    tail -n 20 "$term_log" >&2 || true
    failed=1
  fi
  emit EXISTING_TERM_VERSION_TESTS_EXIT "$term_rc"
  expect EXISTING_TERM_VERSION_TESTS_EXIT "$term_rc" 0 || failed=1
  return "$failed"
}

run_r4() {
  local doc="docs/cases/settlement-accounting-rules.md" failed=0 snapshot=0 noauto=0 damagepath=0
  if grep -qF -- 'cash_paid - net_cash' "$doc" 2>/dev/null; then
    snapshot=1
  fi
  if grep -qF -- '补缴仅补齐应付时不得生成补缴超收退款' "$doc" 2>/dev/null; then
    noauto=1
  fi
  if grep -qF -- '定损到账（damage）仅补齐应付时不得生成「租赁结算退款」' "$doc" 2>/dev/null; then
    damagepath=1
  fi
  emit DOC_DUE_SNAPSHOT_RULE "$snapshot"
  expect DOC_DUE_SNAPSHOT_RULE "$snapshot" 1 || failed=1
  emit DOC_NO_AUTO_REFUND_RULE "$noauto"
  expect DOC_NO_AUTO_REFUND_RULE "$noauto" 1 || failed=1
  emit DOC_DAMAGE_PATH_RULE "$damagepath"
  expect DOC_DAMAGE_PATH_RULE "$damagepath" 1 || failed=1
  return "$failed"
}

run_r5() {
  local log="$WORK/r5.log" failed=0 rc token actual
  run_go_test '^TestDamagePayment3551_NoAutoRefund$' "$log" "verify-3551 r5"
  rc=$?
  if [ "$rc" != "0" ]; then
    failed=1
  fi
  for pair in \
    DAMAGE_FRESH_NET_CASH_CENTS:0 DAMAGE_FRESH_REFUND_RECORDS:0 \
    DAMAGE_FRESH_REFUND_CALLS:0 DAMAGE_FRESH_REFUND_COMPLETED:1 \
    DAMAGE_FRESH_ORDER_COMPLETED:1 DAMAGE_FRESH_CASH_REFUNDABLE_CENTS:0 \
    DAMAGE_LEGACY_NET_CASH_CENTS:0 DAMAGE_LEGACY_REFUND_RECORDS:0 \
    DAMAGE_LEGACY_REFUND_CALLS:0; do
    token="${pair%%:*}"
    local expected="${pair#*:}"
    actual="$(token_of "$log" "$token" 0)"
    emit "$token" "$actual"
    expect "$token" "$actual" "$expected" || failed=1
  done
  return "$failed"
}

run_r6() {
  local log="$WORK/r6.log" failed=0 rc token actual
  run_go_test '^TestTermVersion3551_Units$' "$log" "verify-3551 r6"
  rc=$?
  if [ "$rc" != "0" ]; then
    failed=1
  fi
  for pair in \
    TV3551_INSERT_TOTAL_CENTS:100 TV3551_LEGACY_READ_TOTAL_CENTS:100; do
    token="${pair%%:*}"
    local expected="${pair#*:}"
    actual="$(token_of "$log" "$token" 0)"
    emit "$token" "$actual"
    expect "$token" "$actual" "$expected" || failed=1
  done
  return "$failed"
}

run_body() {
  if ! verify_lib_provenance "$ISSUE"; then
    echo "ERROR: provenance failed" >&2
    printf 'ERROR=provenance_failed\n'
    verify_lib_result fail
    return 2
  fi
  case "$MODE" in
    r1) run_r1 || return $? ;;
    r2) run_r2 || return $? ;;
    r3) run_r3 || return $? ;;
    r4) run_r4 || return $? ;;
    r5) run_r5 || return $? ;;
    r6) run_r6 || return $? ;;
  esac
}

BODY="$WORK/artifact-body.txt"
run_body > "$BODY" 2>&1
BODY_RC=$?
cat "$BODY" > "$OUT"

if [ "$BODY_RC" != "0" ]; then
  echo "MODE_FAILED=$MODE rc=$BODY_RC" >&2
  verify_lib_result fail >> "$OUT"
  echo "ARTIFACT:$OUT" >&2
  exit 1
fi

verify_lib_finish "$ISSUE" >> "$OUT"
LIB_RC=$?
echo "ARTIFACT:$OUT" >&2
sed -n '1,4p' "$OUT" >&2
tail -n 1 "$OUT" >&2
exit "$LIB_RC"
