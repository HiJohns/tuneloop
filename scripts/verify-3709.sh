#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3709.sh — evidence runner for #3709
#   结算分账户字段统一 + 定损/退款/收据/通知/支付确认页单一计算源
#
# 用法：bash scripts/verify-3709.sh <r1|r2|r3|r4|r5|all> [row ...]
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r1|r2|r3|r4|r5) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2 r3 r4 r5); shift ;;
    *)
      echo "usage: bash scripts/verify-3709.sh <r1|r2|r3|r4|r5|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3709.sh <r1|r2|r3|r4|r5|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3709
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
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3709}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-3709}"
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
    r1) printf '%s\n' "$OUT_DIR/R1-accounts.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-damage-unified.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-payment-notify.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-regression.txt" ;;
    r5) printf '%s\n' "$OUT_DIR/R5-docs.txt" ;;
  esac
}

run_go_row() { # run_go_row <row> <run-regex> <tokens...>
  local row="$1" regex="$2"; shift 2
  local log="$WORK/$row-go.log" rc=0 failed=0 token
  ( cd "$REPO/backend" && heavy go test ./handlers -run "$regex" -count=1 -v ) > "$log" 2>&1 || rc=$?
  info "$row go_test_exit=$rc"
  local exps=()
  case "$row" in
    r1) exps=(10 1 1 9 100 900 0 200 0 1 300 100 1 7) ;;
    r2) exps=(200 0 9 200 200 9 1 1 300 200 1) ;;
    r3) exps=(200 1 1 1 1 1 1 1) ;;
  esac
  local i=0
  for token in "$@"; do
    emit "$token" "$(tok "$log" "$token")"
    expect "$token" "$(tok "$log" "$token")" "${exps[$i]}" || failed=1
    i=$((i + 1))
  done
  local test_exit=$rc
  emit "${row^^}_TEST_EXIT" "$test_exit"
  expect "${row^^}_TEST_EXIT" "$test_exit" 0 || failed=1
  [ "$rc" -eq 0 ] || failed=1
  if [ "$rc" -ne 0 ]; then
    echo "# go test failure tail ($row):" >&2
    tail -n 60 "$log" >&2 || true
  fi
  return "$failed"
}

run_row() {
  local row="$1"
  case "$row" in
    r1)
      run_go_row r1 '^(TestSettlementAccounts_Screenshot_3709|TestSettlementAccounts_Combinations_3709)$' \
        R1_PTS_USED R1_PTS_CAP R1_PTS_CONSUMED R1_PTS_REFUND R1_FACE_CONSUMED \
        R1_FACE_REFUND R1_CASH_COLLECTED R1_NET_SHORTFALL R1_CASH_REFUND \
        R1_DIR_IS_SHORTFALL R1_PAYABLE_SUBTOTAL R1_PAYABLE_DAMAGE \
        R1_FEE_CALC_MATCH R1_COMBO_CASES
      ;;
    r2)
      run_go_row r2 '^(TestDamageUnifiedAccounts_3709|TestResolveAppeal_Accounts_3709)$' \
        R2_PANEL_SHORTFALL R2_PANEL_REFUND R2_PANEL_PTS_REFUND R2_PAYCALC_AMOUNT \
        R2_AGREE_PAYMENT R2_AGREE_PTS_REFUND R2_AGREE_NO_STALE R2_RECEIPT_NO_MIX \
        R2_RECEIPT_PAYABLE R2_RECEIPT_SHORTFALL R2_APPEAL_NO_DEPOSIT_DIFF
      ;;
    r3)
      run_go_row r3 '^TestShortfallAndCancelAccounts_3709$' \
        R3_SF_CALC_AMOUNT R3_SF_DETAILS_OK R3_REFUND_SPLIT_OK R3_CANCEL_SPLIT_OK \
        R3_SF_SUCCESS_SENT R3_SF_SUCCESS_ONCE R3_SF_NO_REFUND_PROGRESS R3_NOTIFY_NO_JIN
      ;;
    r4)
      local build_log="$WORK/r4-build.log" reg_log="$WORK/r4-reg.log"
      local build_rc=0 reg_rc=0 failed=0
      ( cd "$REPO/backend" && heavy go build ./... ) > "$build_log" 2>&1 || build_rc=$?
      ( cd "$REPO/backend" && heavy go test ./handlers -count=1 -run '^(TestGetOrder_FeeDetail_Unsettled|TestGetOrder_FeeDetail_Settled|TestBuildRefundReceipt_NetCash_2453|TestBuildRefundActionData_NetCash_2453|TestBuildShortfallBreakdownText_NetCash_2453|TestBuildRefundReceipt_IncludesAllLines|TestResolveAppeal_Final_RefundReceiptAndStaffNotify|TestInspectReturn_Good_RefundReceiptNotification|TestDamageShortfall3602_SingleSource|TestDamageReceipt3602_DepositBreakdown|TestDamagePrepay3602_ServerPriced|TestDamagePayment3551_NoAutoRefund|TestShortfallNotification_Structured|TestCalculatePayment_Shortfall|TestRefundReceipt_ThankYouAndPayments|TestExecuteRefund_ShortfallCreatesPaymentRecord|TestExecuteRefund_ShortfallIdempotent|TestApplySideEffects_ShortfallClosesLoop|TestGetNotificationDetail_DamageRef_RefundShape|TestGetNotificationDetail_DamageRef_ShortfallShape|TestAgreeDamage_IdempotentGuard|TestSubmitAppeal_GuardPendingOnly|TestAgreeDamage_CustomerNoTenant|TestDamagePanel_DisputeIsolation_3291|TestComputeSettlement_DisputeIsolation_3291|TestComputeSettlement_NoAppealFullDeduction_3291|TestExecuteRefund_DisputePendingBlocked_3291|TestGetOrder_DamagePanel|TestGetOrder_DamagePanel_FromDamageReport|TestRefundPath2_AcceptThenStaffRefund|TestDamagePhotos3617_.*|TestSettlementSpecPreview_2424|TestSettlementSpecSwitch_2424|TestDeriveRefundSpecInput_2424|TestSettlement1836_.*)$' ) > "$reg_log" 2>&1 || reg_rc=$?
      local build_exit=0
      if [ "$build_rc" -eq 0 ]; then build_exit=0; else build_exit=1; fi
      local targeted=1 test_exit=0 legacy=0
      if [ "$reg_rc" -ne 0 ]; then targeted=0; test_exit=1; fi
      if grep -Fq 'require.Equal(t, "none", fd.NetBlock.Direction)' backend/handlers/fee_summary_1756_test.go \
        && grep -Fq '乐币退还：160 点' backend/handlers/settlement_notify_net_2453_test.go \
        && grep -Fq 'net_cash_cents' backend/handlers/damage_shortfall_3602_test.go \
        && grep -Fq '应付合计：¥3130.50' backend/handlers/refund_appeal_notify_test.go \
        && grep -Fq 'require.EqualValues(t, 40000, refundA' backend/handlers/settlement_dispute_3291_test.go \
        && grep -Fq 'require.EqualValues(t, 10000, refundB' backend/handlers/settlement_dispute_3291_test.go \
        && grep -Fq '#3709' backend/handlers/settlement_dispute_3291_test.go \
        && ! grep -Fq 'require.EqualValues(t, 50000, refundA' backend/handlers/settlement_dispute_3291_test.go \
        && ! grep -Fq 'require.EqualValues(t, 20000, refundB' backend/handlers/settlement_dispute_3291_test.go \
        && grep -Fq 'refundFlowScanTime' backend/handlers/refund_flow_test.go \
        && grep -Fq '2026-07-30T12:00:00Z' backend/handlers/refund_flow_test.go \
        && ! grep -Fq '"scan_time": time.Now().UTC()' backend/handlers/refund_flow_test.go; then
        legacy=1
      fi
      info "r4 build_rc=$build_rc regression_rc=$reg_rc legacy=$legacy"
      emit R4_BUILD_EXIT "$build_exit"
      emit R4_TARGETED_OK "$targeted"
      emit R4_LEGACY_ASSERTIONS_UPDATED "$legacy"
      emit R4_TEST_EXIT "$test_exit"
      expect R4_BUILD_EXIT "$build_exit" 0 || failed=1
      expect R4_TARGETED_OK "$targeted" 1 || failed=1
      expect R4_LEGACY_ASSERTIONS_UPDATED "$legacy" 1 || failed=1
      expect R4_TEST_EXIT "$test_exit" 0 || failed=1
      if [ "$build_rc" -ne 0 ]; then tail -n 30 "$build_log" >&2 || true; fi
      if [ "$reg_rc" -ne 0 ]; then tail -n 80 "$reg_log" >&2 || true; fi
      return "$failed"
      ;;
    r5)
      local failed=0
      local api_accounts=0 api_netblock=0 api_payable=0 ui_accounts=0 cases_accounts=0 spec_accounts=0 doc_panel=0 endpoints_ok=0
      if grep -Fq 'points_account' docs/spec/api/api.md && grep -Fq 'cash_account' docs/spec/api/api.md && grep -Fq 'payable_account' docs/spec/api/api.md \
        && grep -Fq '`details` 分账户字段（#3709' docs/spec/api/api.md \
        && grep -Fq 'shortfall_amount' docs/spec/api/api.md \
        && grep -Fq 'points_refund_cents' docs/spec/api/api.md \
        && grep -Fq 'deposit_deduction' docs/spec/api/api.md \
        && grep -Fq 'ref.damage' docs/spec/api/api.md; then
        api_accounts=1
      fi
      if grep -Fq 'net_cash_direction' docs/spec/api/api.md && grep -Fq 'net_block' docs/spec/api/api.md \
        && grep -Fq 'netCashDirection' docs/spec/api/api.md \
        && grep -Fq 'deprecated' docs/spec/api/api.md \
        && ! grep -Fq '总方向与 `total_refund`/`payable_shortfall` 判定一致' docs/spec/api/api.md; then
        api_netblock=1
      fi
      if grep -Fq 'damage_fee' docs/spec/api/api.md && grep -Fq 'payable_block' docs/spec/api/api.md \
        && grep -Fq '券后实际租金 + 逾期费 + 物流费 + 损坏赔偿' docs/spec/api/api.md; then
        api_payable=1
      fi
      if grep -Fq 'points_account' docs/spec/ui/ui.md && grep -Fq 'cash_account' docs/spec/ui/ui.md && grep -Fq '分账户' docs/spec/ui/ui.md \
        && grep -Fq '定损通知' docs/spec/ui/ui.md \
        && grep -Fq '补缴成功' docs/spec/ui/ui.md \
        && grep -Fq '应补缴现金：¥X' docs/spec/ui/ui.md \
        && grep -Fq 'payable_account.payable_total_cents' docs/spec/ui/ui.md \
        && grep -Fq '应退 ¥7' docs/spec/ui/ui.md; then
        ui_accounts=1
      fi
      if grep -Fq '分账户' docs/cases/cases.md && grep -Fq '补缴成功' docs/cases/cases.md \
        && grep -Fq '使用 10 点' docs/cases/cases.md \
        && grep -Fq '消耗 1 点' docs/cases/cases.md \
        && grep -Fq '退还 9 点' docs/cases/cases.md \
        && grep -Fq '应补缴现金 2 元' docs/cases/cases.md \
        && grep -Fq '3 元（300 分' docs/cases/cases.md \
        && grep -Fq '应退 ¥7' docs/cases/cases.md; then
        cases_accounts=1
      fi
      if grep -Fq 'points_account' docs/cases/settlement-refund-spec-v2.md && grep -Fq 'cash_account' docs/cases/settlement-refund-spec-v2.md \
        && grep -Fq 'payable_account' docs/cases/settlement-refund-spec-v2.md \
        && grep -Fq 'net_cash_direction' docs/cases/settlement-refund-spec-v2.md \
        && grep -Fq 'deprecated' docs/cases/settlement-refund-spec-v2.md \
        && grep -Fq '禁止各写第二套混合公式' docs/cases/settlement-refund-spec-v2.md; then
        spec_accounts=1
      fi
      if ! grep -Fq '面板预览沿用 #3291 D-9 不扣逾期' docs/cases/settlement-accounting-rules.md \
        && grep -Fq '#3709' docs/cases/settlement-accounting-rules.md \
        && grep -Fq 'supersede #3291 D-9 / #3602 D2' docs/cases/settlement-accounting-rules.md \
        && grep -Fq '面板口径 supersede（#3709' docs/cases/cases.md \
        && grep -Fq 'supersede #3291 D-9 / #3602 D2' docs/cases/cases.md \
        && grep -Fq 'PANEL_REFUND=40000' docs/cases/cases.md \
        && grep -Fq 'PANEL_PENDING_REFUND=10000' docs/cases/cases.md \
        && grep -Fq '面板口径 supersede（#3709' docs/cases/settlement-refund-spec-v2.md \
        && grep -Fq 'supersede #3291 D-9 / #3602 D2' docs/cases/settlement-refund-spec-v2.md \
        && grep -Fq 'PANEL_REFUND=40000' docs/cases/settlement-refund-spec-v2.md \
        && grep -Fq 'PANEL_PENDING_REFUND=10000' docs/cases/settlement-refund-spec-v2.md; then
        doc_panel=1
      fi
      local ep_out
      ep_out="$(bash scripts/api-endpoint-check.sh --extract 2>/dev/null || true)"
      if printf '%s\n' "$ep_out" | grep -Fq 'GET /api/orders/:id' \
        && printf '%s\n' "$ep_out" | grep -Fq 'GET /api/user/settlements/:id/calculate'; then
        endpoints_ok=1
      fi
      info "r5 api_accounts=$api_accounts api_netblock=$api_netblock api_payable=$api_payable ui_accounts=$ui_accounts cases_accounts=$cases_accounts spec_accounts=$spec_accounts doc_panel=$doc_panel endpoints_ok=$endpoints_ok"
      emit R5_API_ACCOUNTS "$api_accounts"
      emit R5_API_NETBLOCK "$api_netblock"
      emit R5_API_PAYABLE "$api_payable"
      emit R5_UI_ACCOUNTS "$ui_accounts"
      emit R5_CASES_ACCOUNTS "$cases_accounts"
      emit R5_SPEC_ACCOUNTS "$spec_accounts"
      emit R5_DOC_PANEL "$doc_panel"
      emit R5_ENDPOINTS_OK "$endpoints_ok"
      expect R5_API_ACCOUNTS "$api_accounts" 1 || failed=1
      expect R5_API_NETBLOCK "$api_netblock" 1 || failed=1
      expect R5_API_PAYABLE "$api_payable" 1 || failed=1
      expect R5_UI_ACCOUNTS "$ui_accounts" 1 || failed=1
      expect R5_CASES_ACCOUNTS "$cases_accounts" 1 || failed=1
      expect R5_SPEC_ACCOUNTS "$spec_accounts" 1 || failed=1
      expect R5_DOC_PANEL "$doc_panel" 1 || failed=1
      expect R5_ENDPOINTS_OK "$endpoints_ok" 1 || failed=1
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
  for m in r1 r2 r3 r4 r5; do
    [ -s "$(artifact_for "$m")" ] || return 1
  done
  return 0
}

finalize() {
  local m target tmp rc=0 out
  for m in r1 r2 r3 r4 r5; do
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
