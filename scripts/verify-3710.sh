#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3710.sh — evidence runner for #3710
#   Decouple settlement state and pending obligation gates
#
# 用法：bash scripts/verify-3710.sh <r1|r2|...|r9|all> [row ...]
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r1|r2|r3|r4|r5|r6|r7|r8|r9) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2 r3 r4 r5 r6 r7 r8 r9); shift ;;
    *)
      echo "usage: bash scripts/verify-3710.sh <r1|r2|r3|r4|r5|r6|r7|r8|r9|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3710.sh <r1|r2|r3|r4|r5|r6|r7|r8|r9|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3710
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

verify_lib_dirty() {
  local out
  out="$(git -C "$REPO" status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"
heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3710}"
export TUNELOOP_DB="${TUNELOOP_DB:-tuneloop_test_3710}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-3710}"
MAIN_ROOT="$(dirname "$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || git -C "$REPO" rev-parse --git-common-dir)")"
export TMPDIR="${TMPDIR:-$MAIN_ROOT/tmp/gobuild}"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
export PATH="/usr/local/go/bin:$HOME/bin:$PATH"
unset TUNELOOP_TEST_ALLOW_SKIP
mkdir -p "$TMPDIR" "$GOCACHE"

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-HEAD}"
fi
export FIX_REF

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT
[ -d "$WORK" ] || { echo "ERROR: work dir missing" >&2; exit 2; }

PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2; exit 2; }

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1=$2" >&2; }
info() { printf '# %s\n' "$*"; }

tok() {
  local v
  v="$(grep -oE "(^|[^A-Za-z0-9_])$2=[0-9-]+" "$1" 2>/dev/null | grep -oE "$2=[0-9-]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${v:-0}"
}

expect() {
  if [ "$2" = "$3" ]; then
    info "CHECK:$1=OK"
    return 0
  fi
  echo "CHECK:$1=MISMATCH actual=$2 expected=$3"
  return 1
}

artifact_for() {
  case "$1" in
    r1) printf '%s\n' "$OUT_DIR/R1-finalize-shortfall.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-refund-lifecycle.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-obligation-gates.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-stock-decoupling.txt" ;;
    r5) printf '%s\n' "$OUT_DIR/R5-points-failclosed.txt" ;;
    r6) printf '%s\n' "$OUT_DIR/R6-notifications.txt" ;;
    r7) printf '%s\n' "$OUT_DIR/R7-mobile-settlement-ui.txt" ;;
    r8) printf '%s\n' "$OUT_DIR/R8-docs-sync.txt" ;;
    r9) printf '%s\n' "$OUT_DIR/R9-regression-build.txt" ;;
  esac
}

node22_check() {
  if ! command -v node >/dev/null 2>&1; then
    echo "ERROR: node not found (Node 22 required)" >&2
    return 2
  fi
  local major
  major="$(node -v | sed -E 's/^v([0-9]+).*/\1/')"
  if [ "$major" != "22" ]; then
    echo "ERROR: Node 22 required (found $(node -v))" >&2
    return 2
  fi
  if [ ! -x "$REPO/frontend-mobile/node_modules/.bin/vitest" ]; then
    echo "ERROR: frontend-mobile dependencies missing (vitest)" >&2
    return 2
  fi
  return 0
}

run_go_tokens() { # run_go_tokens <row> <pkg> <regex> <exit-token> <tokens...>
  local row="$1" pkg="$2" regex="$3" exit_token="$4"; shift 4
  local log="$WORK/$row-go.log" rc=0 failed=0 token
  ( cd "$REPO/backend" && heavy go test "$pkg" -run "$regex" -count=1 -v ) > "$log" 2>&1 || rc=$?
  info "$row go_test_exit=$rc"
  for token in "$@"; do
    emit "$token" "$(tok "$log" "$token")"
    expect "$token" "$(tok "$log" "$token")" 1 || failed=1
  done
  local exit_val=0
  [ "$rc" -eq 0 ] && exit_val=0 || exit_val=1
  emit "$exit_token" "$exit_val"
  expect "$exit_token" "$exit_val" 0 || failed=1
  [ "$rc" -eq 0 ] || failed=1
  if [ "$rc" -ne 0 ]; then
    echo "# go test failure tail ($row):" >&2
    tail -n 80 "$log" >&2 || true
  fi
  return "$failed"
}

run_row() {
  local row="$1"
  case "$row" in
    r1)
      run_go_tokens r1 ./handlers '^(Test3710_FinalizeCreatesShortfallImmediately|Test3710_CompletedOrderExposesPendingShortfall|Test3710_StaleShortfallReaped|Test3710_ClosedPrepayAttemptKeepsObligation)$' \
        SETTLEMENT_FINALIZE_TEST_EXIT \
        IMMEDIATE_SHORTFALL COMPLETED_VISIBLE_SHORTFALL STALE_SHORTFALL_REAPED SHORTFALL_IDEMPOTENT CLOSED_ATTEMPT_KEEPS_OBLIGATION
      ;;
    r2)
      run_go_tokens r2 ./handlers '^(Test3710_RefundLifecycleCallback|Test3710_RefundFailureRetry|Test3710_PointsOnlyCompletes|Test3710_DepositRefundedGuarded)$' \
        REFUND_LIFECYCLE_TEST_EXIT \
        REFUND_PENDING_UNTIL_CALLBACK REFUND_CALLBACK_COMPLETES REFUND_FAILURE_RETRY POINTS_ONLY_COMPLETED DEPOSIT_REFUNDED_NOT_PREMATURE
      ;;
    r3)
      run_go_tokens r3 ./handlers '^(Test3710_ObligationPredicateOnlyTwoTypes|Test3710_ObligationJoinsOrderUser|Test3710_ObligationQueryFailClosed|Test3710_AccountCancelObligationGate|Test3710_CreateOrderAndBatchObligationGate|Test3710_RenewalPromptDoesNotBlock)$' \
        OBLIGATION_GATE_TEST_EXIT \
        OBLIGATION_ONLY_TWO_TYPES OBLIGATION_JOIN_BY_ORDER_USER OBLIGATION_FAIL_CLOSED ACCOUNT_CANCEL_BLOCKS CREATE_ORDER_BLOCKS BATCH_CREATE_BLOCKS RENEWAL_PROMPT_NO_BLOCK RENEWAL_CLEARS_EXPIRED
      ;;
    r4)
      local failed=0 hlog="$WORK/r4-handlers.log" slog="$WORK/r4-services.log" hrc=0 src=0
      ( cd "$REPO/backend" && heavy go test ./handlers -run '^(Test3710_FinancialPathsPreserveStockStatus|Test3710_DamageAcceptAppealNoAvailableWrite)$' -count=1 -v ) > "$hlog" 2>&1 || hrc=$?
      ( cd "$REPO/backend" && heavy go test ./services -run '^Test3710_DepositRefundSchedulerNoPrematureMutation$' -count=1 -v ) > "$slog" 2>&1 || src=$?
      info "r4 handlers_rc=$hrc services_rc=$src"
      local all_log="$WORK/r4-all.log"
      cat "$hlog" "$slog" > "$all_log"
      emit STOCK_UNCHANGED_ALL_PATHS "$(tok "$hlog" STOCK_UNCHANGED_ALL_PATHS)"
      emit DAMAGE_NO_STOCK_WRITE "$(tok "$hlog" DAMAGE_NO_STOCK_WRITE)"
      emit SCHEDULER_NO_PREMATURE_MUTATION "$(tok "$slog" SCHEDULER_NO_PREMATURE_MUTATION)"
      emit DEPOSIT_REFUNDED_GUARDED "$(tok "$slog" DEPOSIT_REFUNDED_GUARDED)"
      expect STOCK_UNCHANGED_ALL_PATHS "$(tok "$hlog" STOCK_UNCHANGED_ALL_PATHS)" 1 || failed=1
      expect DAMAGE_NO_STOCK_WRITE "$(tok "$hlog" DAMAGE_NO_STOCK_WRITE)" 1 || failed=1
      expect SCHEDULER_NO_PREMATURE_MUTATION "$(tok "$slog" SCHEDULER_NO_PREMATURE_MUTATION)" 1 || failed=1
      expect DEPOSIT_REFUNDED_GUARDED "$(tok "$slog" DEPOSIT_REFUNDED_GUARDED)" 1 || failed=1
      local ex=0
      if [ "$hrc" -ne 0 ] || [ "$src" -ne 0 ]; then ex=1; fi
      emit STOCK_DECOUPLING_TEST_EXIT "$ex"
      expect STOCK_DECOUPLING_TEST_EXIT "$ex" 0 || failed=1
      if [ "$hrc" -ne 0 ]; then tail -n 60 "$hlog" >&2 || true; fi
      if [ "$src" -ne 0 ]; then tail -n 60 "$slog" >&2 || true; fi
      return "$failed"
      ;;
    r5)
      run_go_tokens r5 ./handlers '^(Test3710_PointsRestoreFailClosedConfirmAndExecute|Test3710_CancelOrderPointsRestoreFailClosed|Test3710_InspectReturnPointsRestoreRollback)$' \
        POINTS_FAILCLOSED_TEST_EXIT \
        CONFIRM_POINTS_ROLLBACK EXECUTE_POINTS_ROLLBACK CANCEL_POINTS_ROLLBACK NO_PARTIAL_SETTLEMENT INSPECT_RETURN_POINTS_ROLLBACK
      ;;
    r6)
      run_go_tokens r6 ./handlers '^Test3710_NotificationsIndependent$' \
        NOTIFICATIONS_TEST_EXIT \
        SETTLEMENT_TITLE_UNIFIED ACCOUNT_LINES_PRESENT_ONLY NO_JIN_ONLY SHORTFALL_ONLY_OBLIGATION SHORTFALL_SUCCESS_INDEPENDENT REFUND_NOTIFY_INDEPENDENT
      ;;
    r7)
      node22_check || return 2
      local failed=0 log="$WORK/r7-vitest.log" rc=0
      ( cd "$REPO/frontend-mobile" && heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/order-detail-settlement-status-3710.test.jsx \
          scripts/page-smoke/order-detail-refund-staff-3619.test.jsx \
          scripts/page-smoke/order-detail-shortfall-staff-3609.test.jsx ) > "$log" 2>&1 || rc=$?
      info "r7 vitest_exit=$rc"
      local exit_val=0
      [ "$rc" -eq 0 ] || exit_val=1
      emit MOBILE_SETTLEMENT_UI_TEST_EXIT "$exit_val"
      expect MOBILE_SETTLEMENT_UI_TEST_EXIT "$exit_val" 0 || failed=1
      local status_label refund_proc refund_fail shortfall_visible cancel_label pc_label accept_no_pay
      status_label="$(tok "$log" STATUS_LABEL_SETTLING)"
      refund_proc="$(tok "$log" REFUND_STATUS_PROCESSING)"
      refund_fail="$(tok "$log" REFUND_STATUS_FAILED)"
      shortfall_visible="$(tok "$log" SHORTFALL_VISIBLE_COMPLETED)"
      cancel_label="$(tok "$log" ACCOUNT_CANCEL_OVERDUE_LABEL)"
      pc_label="$(tok "$log" PC_LABEL_SETTLING)"
      accept_no_pay="$(tok "$log" ACCEPT_COMPLETED_NO_PAY_NAV)"
      local staff_proc=0
      if [ "$(tok "$log" H5_STILL_SETTLING)" = "1" ] && [ "$(tok "$log" WEAPP_STILL_SETTLING)" = "1" ] \
        && [ "$(tok "$log" H5_PROCESSING_BTN)" = "1" ] && [ "$(tok "$log" WEAPP_PROCESSING_BTN)" = "1" ] \
        && [ "$(tok "$log" H5_TOAST)" = "1" ] && [ "$(tok "$log" WEAPP_TOAST)" = "1" ] \
        && [ "$(tok "$log" H5_NO_OLD_TOAST)" = "1" ] && [ "$(tok "$log" WEAPP_NO_OLD_TOAST)" = "1" ]; then
        staff_proc=1
      fi
      emit STATUS_LABEL_SETTLING "$status_label"
      emit REFUND_STATUS_PROCESSING "$refund_proc"
      emit REFUND_STATUS_FAILED "$refund_fail"
      emit STAFF_REFUND_PROCESSING "$staff_proc"
      emit SHORTFALL_VISIBLE_COMPLETED "$shortfall_visible"
      emit ACCOUNT_CANCEL_OVERDUE_LABEL "$cancel_label"
      emit PC_LABEL_SETTLING "$pc_label"
      emit ACCEPT_COMPLETED_NO_PAY_NAV "$accept_no_pay"
      expect STATUS_LABEL_SETTLING "$status_label" 1 || failed=1
      expect REFUND_STATUS_PROCESSING "$refund_proc" 1 || failed=1
      expect REFUND_STATUS_FAILED "$refund_fail" 1 || failed=1
      expect STAFF_REFUND_PROCESSING "$staff_proc" 1 || failed=1
      expect SHORTFALL_VISIBLE_COMPLETED "$shortfall_visible" 1 || failed=1
      expect ACCOUNT_CANCEL_OVERDUE_LABEL "$cancel_label" 1 || failed=1
      expect PC_LABEL_SETTLING "$pc_label" 1 || failed=1
      expect ACCEPT_COMPLETED_NO_PAY_NAV "$accept_no_pay" 1 || failed=1
      if [ "$rc" -ne 0 ]; then tail -n 80 "$log" >&2 || true; fi
      return "$failed"
      ;;
    r8)
      local failed=0 api_obligation=0 api_refund=0 ui_label=0 features=0 cases=0 rules=0 docs_exit=1
      if grep -Fq 'pending_obligations' docs/spec/api/api.md \
        && grep -Fq 'overdue_order' docs/spec/api/api.md \
        && grep -Fq 'POST /api/user/orders' docs/spec/api/api.md \
        && grep -Fq 'POST /api/user/orders/batch' docs/spec/api/api.md \
        && grep -Fq '40922' docs/spec/api/api.md \
        && grep -Fq 'orders.user_id' docs/spec/api/api.md; then api_obligation=1; fi
      if grep -Fq 'REFUND.SUCCESS' docs/spec/api/api.md \
        && grep -Fq 'refunding' docs/spec/api/api.md \
        && grep -Fq 'deposit_refunded' docs/spec/api/api.md \
        && grep -Fq 'renewal/calculate' docs/spec/api/api.md \
        && grep -Fq '结算通知' docs/spec/api/api.md \
        && grep -Fq '补缴成功' docs/spec/api/api.md; then api_refund=1; fi
      if grep -Fq '结算处理中' docs/spec/ui/ui.md \
        && grep -Fq '退款处理中' docs/spec/ui/ui.md \
        && grep -Fq '退款失败' docs/spec/ui/ui.md \
        && grep -Fq '去补缴' docs/spec/ui/ui.md \
        && grep -Fq '逾期未还' docs/spec/ui/ui.md \
        && grep -Fq '已逾期' docs/spec/ui/ui.md \
        && ! grep -Fq '押金退款中' docs/spec/ui/ui.md; then ui_label=1; fi
      if grep -Fq '#3710' docs/spec/features.md \
        && grep -Fq 'deposit_refunding' docs/spec/features.md \
        && grep -Fq 'REFUND.SUCCESS' docs/spec/features.md \
        && grep -Fq 'stock_status' docs/spec/features.md \
        && grep -Fq 'fail-closed' docs/spec/features.md \
        && grep -Fq '结算通知' docs/spec/features.md; then features=1; fi
      if grep -Fq '统一义务谓词' docs/cases/cases.md \
        && grep -Fq 'pending_obligations' docs/cases/cases.md \
        && grep -Fq 'overdue_order' docs/cases/cases.md \
        && grep -Fq 'reaper' docs/cases/cases.md \
        && grep -Fq '#3710' docs/cases/cases.md \
        && grep -Fq 'REFUND.SUCCESS' docs/cases/cases.md; then cases=1; fi
      if grep -Fq '#3710' docs/cases/settlement-accounting-rules.md \
        && grep -Fq 'refunding' docs/cases/settlement-accounting-rules.md \
        && grep -Fq 'deposit_refunded' docs/cases/settlement-accounting-rules.md \
        && grep -Fq 'stock_status' docs/cases/settlement-accounting-rules.md \
        && grep -Fq 'fail-closed' docs/cases/settlement-accounting-rules.md \
        && grep -Fq '#3710' docs/cases/settlement-refund-spec-v2.md \
        && grep -Fq '结算处理中' docs/cases/lease.md \
        && grep -Fq '#3710' docs/cases/instrument-loss.md \
        && grep -Fq 'deposit_refunded' docs/cases/instrument-loss.md; then rules=1; fi
      if [ "$api_obligation" = "1" ] && [ "$api_refund" = "1" ] && [ "$ui_label" = "1" ] && [ "$features" = "1" ] && [ "$cases" = "1" ] && [ "$rules" = "1" ]; then docs_exit=0; fi
      info "r8 api_obligation=$api_obligation api_refund=$api_refund ui_label=$ui_label features=$features cases=$cases rules=$rules"
      emit DOC_API_OBLIGATION "$api_obligation"
      emit DOC_API_REFUND_LIFECYCLE "$api_refund"
      emit DOC_UI_SETTLEMENT_LABEL "$ui_label"
      emit DOC_FEATURES_SETTLEMENT "$features"
      emit DOC_CASES_OBLIGATION "$cases"
      emit DOC_RULES_3710 "$rules"
      emit DOCS_CHECK_EXIT "$docs_exit"
      expect DOC_API_OBLIGATION "$api_obligation" 1 || failed=1
      expect DOC_API_REFUND_LIFECYCLE "$api_refund" 1 || failed=1
      expect DOC_UI_SETTLEMENT_LABEL "$ui_label" 1 || failed=1
      expect DOC_FEATURES_SETTLEMENT "$features" 1 || failed=1
      expect DOC_CASES_OBLIGATION "$cases" 1 || failed=1
      expect DOC_RULES_3710 "$rules" 1 || failed=1
      expect DOCS_CHECK_EXIT "$docs_exit" 0 || failed=1
      return "$failed"
      ;;
    r9)
      node22_check || return 2
      local failed=0
      local bbuild="$WORK/r9-backend-build.log" breg="$WORK/r9-backend-reg.log" mel="$WORK/r9-eslint.log" mreg="$WORK/r9-vitest.log" h5="$WORK/r9-h5.log" wa="$WORK/r9-weapp.log"
      local bbuild_rc=0 breg_rc=0 mel_rc=0 mreg_rc=0 h5_rc=0 wa_rc=0 raw_html=0
      ( cd "$REPO/backend" && heavy go build ./... ) > "$bbuild" 2>&1 || bbuild_rc=$?
      ( cd "$REPO/backend" && heavy go test ./handlers -run '^(Test3710_|TestRefundPath2_AcceptThenStaffRefund|TestSettlementFlow|TestExecuteRefund_Shortfall|TestInspectReturn_BlocksDuplicateReceiveWhenShortfallPending|TestAgreeDamage_ShortfallPositive|TestOrderDetailScope3515|TestInstrumentLoss_InLease_Settlement|TestStaffRefundOrder_SiteBridgeAllowsTenantOrgOrder)$' -count=1 ) > "$breg" 2>&1 || breg_rc=$?
      local changed_mobile=(
        frontend-mobile/src/pages/OrderDetail.jsx
        frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx
        frontend-mobile/src/pages/MessageDetail.jsx
        frontend-mobile/src/pages/Renewal.jsx
        frontend-mobile/src/pages-weapp/renewal/Renewal.jsx
        frontend-mobile/src/pages/AccountCancel.jsx
        frontend-mobile/src/pages/MyLeases.jsx
        frontend-mobile/src/pages-weapp/MyLeases.jsx
        frontend-mobile/src/components/OrderTimeline.jsx
        frontend-mobile/src/pages/StaffOrders.jsx
        frontend-mobile/src/pages/Detail.jsx
        frontend-mobile/src/pages-weapp/Detail.jsx
        frontend-mobile/scripts/page-smoke/order-detail-settlement-status-3710.test.jsx
        frontend-mobile/scripts/page-smoke/order-detail-refund-staff-3619.test.jsx
      )
      local eslint_files=()
      local f
      for f in "${changed_mobile[@]}"; do
        [ -f "$f" ] && eslint_files+=("${f#frontend-mobile/}")
      done
      ( cd "$REPO/frontend-mobile" && heavy ./node_modules/.bin/eslint "${eslint_files[@]}" ) > "$mel" 2>&1 || mel_rc=$?
      ( cd "$REPO/frontend-mobile" && heavy ./node_modules/.bin/vitest run --config vitest.config.js \
          scripts/page-smoke/order-detail-settlement-status-3710.test.jsx \
          scripts/page-smoke/order-detail-refund-staff-3619.test.jsx \
          scripts/page-smoke/order-detail-shortfall-staff-3609.test.jsx ) > "$mreg" 2>&1 || mreg_rc=$?
      ( cd "$REPO/frontend-mobile" && heavy npm run build:h5 ) > "$h5" 2>&1 || h5_rc=$?
      ( cd "$REPO/frontend-mobile" && heavy npm run build:weapp ) > "$wa" 2>&1 || wa_rc=$?
      if [ -d "$REPO/frontend-mobile/dist-weapp" ]; then
        raw_html="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$REPO/frontend-mobile/dist-weapp" --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
      else
        raw_html="1"
      fi
      local bbuild_ex=0 breg_ex=0 mel_ex=0 mreg_ex=0 h5_ex=0 wa_ex=0 reg_ex=0
      [ "$bbuild_rc" -eq 0 ] || bbuild_ex=1
      [ "$breg_rc" -eq 0 ] || breg_ex=1
      [ "$mel_rc" -eq 0 ] || mel_ex=1
      [ "$mreg_rc" -eq 0 ] || mreg_ex=1
      [ "$h5_rc" -eq 0 ] || h5_ex=1
      [ "$wa_rc" -eq 0 ] || wa_ex=1
      if [ "$bbuild_ex" = "0" ] && [ "$breg_ex" = "0" ] && [ "$mel_ex" = "0" ] && [ "$mreg_ex" = "0" ] \
        && [ "$h5_ex" = "0" ] && [ "$wa_ex" = "0" ] && [ "$raw_html" = "0" ]; then
        reg_ex=0
      else
        reg_ex=1
      fi
      info "r9 backend_build=$bbuild_ex backend_reg=$breg_ex eslint=$mel_ex mobile_reg=$mreg_ex h5=$h5_ex weapp=$wa_ex raw_html=$raw_html"
      emit BACKEND_BUILD_EXIT "$bbuild_ex"
      emit BACKEND_REGRESSION_EXIT "$breg_ex"
      emit MOBILE_ESLINT_EXIT "$mel_ex"
      emit MOBILE_REGRESSION_EXIT "$mreg_ex"
      emit MOBILE_H5_BUILD_EXIT "$h5_ex"
      emit MOBILE_WEAPP_BUILD_EXIT "$wa_ex"
      emit WEAPP_RAW_HTML_COUNT "$raw_html"
      emit REGRESSION_BUILD_EXIT "$reg_ex"
      expect BACKEND_BUILD_EXIT "$bbuild_ex" 0 || failed=1
      expect BACKEND_REGRESSION_EXIT "$breg_ex" 0 || failed=1
      expect MOBILE_ESLINT_EXIT "$mel_ex" 0 || failed=1
      expect MOBILE_REGRESSION_EXIT "$mreg_ex" 0 || failed=1
      expect MOBILE_H5_BUILD_EXIT "$h5_ex" 0 || failed=1
      expect MOBILE_WEAPP_BUILD_EXIT "$wa_ex" 0 || failed=1
      expect WEAPP_RAW_HTML_COUNT "$raw_html" 0 || failed=1
      expect REGRESSION_BUILD_EXIT "$reg_ex" 0 || failed=1
      if [ "$bbuild_rc" -ne 0 ]; then tail -n 60 "$bbuild" >&2 || true; fi
      if [ "$breg_rc" -ne 0 ]; then tail -n 80 "$breg" >&2 || true; fi
      if [ "$mel_rc" -ne 0 ]; then tail -n 80 "$mel" >&2 || true; fi
      if [ "$mreg_rc" -ne 0 ]; then tail -n 60 "$mreg" >&2 || true; fi
      if [ "$h5_rc" -ne 0 ]; then tail -n 60 "$h5" >&2 || true; fi
      if [ "$wa_rc" -ne 0 ]; then tail -n 60 "$wa" >&2 || true; fi
      return "$failed"
      ;;
    *)
      echo "ERROR: unknown row $row" >&2
      return 2
      ;;
  esac
}

strip_finish_lines() {
  grep -vE '^(MISS:|VALUE_MISMATCH:|BAD_ARTIFACT:|PROVENANCE_MISSING:|NO_TOKENS:|TOKEN_DUPLICATE:|INCONSISTENT_GRANULARITY:|MANUAL_ROW:|VERIFY_HIT=|VERIFY_MISS=|VERIFY_MISMATCH=|VERIFY_MANUAL=|VERIFY: |RESULT: )' "$1" || true
}

all_artifacts_exist() {
  local m
  for m in r1 r2 r3 r4 r5 r6 r7 r8 r9; do
    [ -s "$(artifact_for "$m")" ] || return 1
  done
  return 0
}

finalize() {
  local m target tmp rc=0 out
  for m in r1 r2 r3 r4 r5 r6 r7 r8 r9; do
    target="$(artifact_for "$m")"
    [ -s "$target" ] || { echo "MISSING_ARTIFACT:$target" >&2; rc=1; continue; }
    tmp="$WORK/fin-$m.txt"
    strip_finish_lines "$target" > "$tmp"
    if out="$(verify_lib_finish "$ISSUE" 2>&1)"; then
      printf '%s\n' "$out" >> "$tmp"
      mv "$tmp" "$target"
    else
      printf '%s\n' "$out" >> "$tmp"
      mv "$tmp" "$target"
      rc=1
    fi
  done
  return "$rc"
}

overall=0
for row in "${ROWS[@]}"; do
  body="$WORK/body-$row.txt"
  errfile="$WORK/err-$row.txt"
  {
    printf '%s\n' "$PROV"
    run_row "$row"
  } > "$body" 2> "$errfile"
  row_rc=$?
  if [ "$row_rc" -ne 0 ]; then
    echo "ROW_FAIL:$row rc=$row_rc" >&2
    cat "$errfile" >&2 || true
    grep -E '^(CHECK:.*MISMATCH)' "$body" >&2 || true
    overall=1
  fi
  target="$(artifact_for "$row")"
  strip_finish_lines "$body" > "$target"
done

if all_artifacts_exist; then
  finalize || overall=1
else
  echo "INFO: other artifacts not generated yet; rerun with 'all' to reconcile" >&2
  overall=1
fi
exit "$overall"
