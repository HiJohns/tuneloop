#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3586.sh — evidence runner for #3586
#   damage pending 支付记录到账幂等关闭 + 重复 prepay 去重
#
# 用法：bash scripts/verify-3586.sh <r1|r2|r3|r4|r5>
#   r1  docs/evidence/3586/R1-damage-callback-closes-pending.txt
#   r2  docs/evidence/3586/R2-damage-repeat-callback-idempotent.txt
#   r3  docs/evidence/3586/R3-damage-prepay-dedup.txt
#   r4  docs/evidence/3586/R4-build-regression.txt
#   r5  docs/evidence/3586/R5-docs.txt
# =============================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# #2918：零用例守卫
. "$SCRIPT_DIR/go-test-guard.sh"

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5) ;;
  *)
    sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3586
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

case "$MODE" in
  r1) OUT="$OUT_DIR/R1-damage-callback-closes-pending.txt" ;;
  r2) OUT="$OUT_DIR/R2-damage-repeat-callback-idempotent.txt" ;;
  r3) OUT="$OUT_DIR/R3-damage-prepay-dedup.txt" ;;
  r4) OUT="$OUT_DIR/R4-build-regression.txt" ;;
  r5) OUT="$OUT_DIR/R5-docs.txt" ;;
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
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3586}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-3586}"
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

run_tokens() { # <log> <prefix-list...>
  local log="$1" failed=0 pair token expected actual
  shift
  for pair in "$@"; do
    token="${pair%%:*}"
    expected="${pair#*:}"
    actual="$(token_of "$log" "$token" 0)"
    emit "$token" "$actual"
    expect "$token" "$actual" "$expected" || failed=1
  done
  return "$failed"
}

run_r1() {
  local log="$WORK/r1.log"
  run_go_test '^TestDamagePendingClosure3586_Callback$' "$log" "verify-3586 r1" || return 1
  run_tokens "$log" \
    DMG3586_CALLBACK_PENDING_LEFT:0 DMG3586_CALLBACK_CLOSED_DUP:1 \
    DMG3586_CALLBACK_PAID_DAMAGE:1 DMG3586_CALLBACK_PAID_AMOUNT_CENTS:20 \
    DMG3586_CALLBACK_ORDER_COMPLETED:1 DMG3586_CALLBACK_CASH_PAID_CENTS:120 \
    DMG3586_CALLBACK_REFUND_RECORDS:0 DMG3586_CALLBACK_REFUND_CALLS:0 \
    DMG3586_CALLBACK_OTHER_TYPE_PENDING:1 DMG3586_CALLBACK_OTHER_ORDER_PENDING:1
}

run_r2() {
  local log="$WORK/r2.log"
  run_go_test '^TestDamagePendingClosure3586_RepeatCallback$' "$log" "verify-3586 r2" || return 1
  run_tokens "$log" \
    DMG3586_REPEAT_FIRST_OK:1 DMG3586_REPEAT_SECOND_OK:1 \
    DMG3586_REPEAT_CASH_PAID_CENTS:120 DMG3586_REPEAT_PAID_DAMAGE:1 \
    DMG3586_REPEAT_PENDING_LEFT:0 DMG3586_REPEAT_CLOSED_DUP:1 \
    DMG3586_REPEAT_OTHER_TYPE_PENDING:1
}

run_r3() {
  local log="$WORK/r3.log"
  run_go_test '^TestDamagePendingDedup3586_Prepay$' "$log" "verify-3586 r3" || return 1
  run_tokens "$log" \
    DMG3586_PREPAY_PENDING_AFTER_1:1 DMG3586_PREPAY_PENDING_AFTER_2:1 \
    DMG3586_PREPAY_CLOSED_AFTER_2:2 DMG3586_PREPAY_PAID_KEPT:1 \
    DMG3586_PREPAY_OTHER_TYPE_PENDING:1 DMG3586_PREPAY_OTHER_ORDER_PENDING:1 \
    DMG3586_PREPAY_OUTTRADE_ROTATED:1
}

run_existing_test() { # <regex> <label> <token>
  local regex="$1"
  local label="$2"
  local token="$3"
  local log="$WORK/$label.log"
  local rc=0
  go_env
  ( cd "$REPO/backend" && heavy go test ./handlers -run "^${regex}$" -count=1 -v -timeout 10m ) > "$log" 2>&1
  rc=$?
  if ! gtg_verify_log "$log" "verify-3586 $label" > "$WORK/guard-$label.txt" 2>&1; then
    rc=1
  fi
  printf '# %s: exit=%s\n' "$label" "$rc"
  emit "$token" "$rc"
  expect "$token" "$rc" 0 || return 1
  return 0
}

run_r4() {
  local failed=0 build_rc=0
  go_env
  ( cd "$REPO/backend" && heavy go build ./... ) > "$WORK/r4-build.log" 2>&1
  build_rc=$?
  printf '# cd backend && go build ./...: exit=%s\n' "$build_rc"
  if [ "$build_rc" != "0" ]; then
    tail -n 20 "$WORK/r4-build.log" >&2 || true
    failed=1
  fi
  emit GO_BUILD_EXIT "$build_rc"
  expect GO_BUILD_EXIT "$build_rc" 0 || failed=1

  run_existing_test 'TestDamagePayment3551_NoAutoRefund' 'existing-damage-3551' 'EXISTING_DAMAGE_3551_EXIT' || failed=1
  run_existing_test 'TestPrepayShortfall_OREZ' 'existing-shortfall-1838' 'EXISTING_SHORTFALL_1838_EXIT' || failed=1
  run_existing_test 'TestInstrumentLoss_ShortfallPayCallback' 'existing-loss-1948' 'EXISTING_LOSS_1948_EXIT' || failed=1
  run_existing_test 'TestApplySideEffects_DamageWaive_NoRollback' 'existing-damage-1855' 'EXISTING_DAMAGE_1855_EXIT' || failed=1
  run_existing_test 'TestGiftCallbackPersist_3521' 'existing-gift-callback-3521' 'EXISTING_GIFT_CALLBACK_3521_EXIT' || failed=1
  return "$failed"
}

run_r5() {
  local settle="docs/cases/settlement-accounting-rules.md"
  local lease="docs/cases/lease.md"
  local failed=0 close_rule=0 prepay_rule=0 lease_rule=0
  local close_needle='定损到账（damage 回调）后幂等关闭同订单其余 pending damage 记录'
  local prepay_needle='重复 damage prepay 只保留最新 pending（旧 pending 置 closed）'
  if grep -qF -- "$close_needle" "$settle" 2>/dev/null; then close_rule=1; fi
  if grep -qF -- "$prepay_needle" "$settle" 2>/dev/null; then prepay_rule=1; fi
  if grep -qF -- "$close_needle" "$lease" 2>/dev/null && grep -qF -- "$prepay_needle" "$lease" 2>/dev/null; then lease_rule=1; fi

  emit DOC_DAMAGE_PENDING_CLOSE_RULE "$close_rule"
  expect DOC_DAMAGE_PENDING_CLOSE_RULE "$close_rule" 1 || failed=1
  emit DOC_DAMAGE_PREPAY_DEDUP_RULE "$prepay_rule"
  expect DOC_DAMAGE_PREPAY_DEDUP_RULE "$prepay_rule" 1 || failed=1
  emit DOC_LEASE_DAMAGE_PENDING_RULE "$lease_rule"
  expect DOC_LEASE_DAMAGE_PENDING_RULE "$lease_rule" 1 || failed=1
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
