#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3578.sh — evidence runner for #3578 (gift-point policy)
#
# Usage: bash scripts/verify-3578.sh <r1|r2|r3|r4|all>
#   r1  docs/evidence/3578/R1-doc-convergence.txt   (static 8-doc policy scan)
#   r2  docs/evidence/3578/R2-handler-guards.txt    (go test ./handlers guard)
#   r3  docs/evidence/3578/R3-settlement-policy.txt (go test ./services guard)
#   r4  docs/evidence/3578/R4-build-regression.txt  (go build + targeted regression)
#   all run all four rows and finalize all artifacts
#
# Artifacts start with `verify_lib_provenance 3578`, emit contract tokens via
# `verify_lib_emit`, and end with `verify_lib_finish 3578` (contract reconcile +
# RESULT line). Heavy Go commands run through heavy-run.sh --scope host.
# =============================================================================
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$ROOT" || { echo "ERROR: cannot cd to $ROOT" >&2; exit 2; }

# shellcheck source=scripts/verify-lib.sh
. "$ROOT/scripts/verify-lib.sh"

ISSUE=3578
OUT_DIR="$ROOT/docs/evidence/$ISSUE"
SCRATCH="$ROOT/tmp/verify-$ISSUE"
GO_TMP="$HOME/.cache/tuneloop-build-$ISSUE"
HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_LOCK_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-3600}"

mkdir -p "$OUT_DIR" "$SCRATCH" "$GO_TMP" || { echo "ERROR: cannot create output dirs" >&2; exit 2; }
export TMPDIR="$GO_TMP"
export GOTMPDIR="$GO_TMP"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3578}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-3578}"
export PATH="/usr/local/go/bin:$PATH"

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|all) ;;
  *)
    echo "usage: bash scripts/verify-3578.sh r1|r2|r3|r4|all" >&2
    exit 2
    ;;
esac

DOCS=(
  docs/cases/membership.md
  docs/cases/lease.md
  docs/cases/settlement-refund-spec-v2.md
  docs/cases/settlement-accounting-rules.md
  docs/cases/cases.md
  docs/spec/features.md
  docs/spec/api/api.md
  docs/spec/ui/ui.md
)

POLICY_LINES=(
  '仅 rent/renewal 可使用乐币'
  '正常返还只退押金'
  '押金不含乐币'
  '不涉及退乐币'
)

FORBIDDEN=(
  '本单实收'
  '当前级别 pay_ratio'
  'floor(应付总额 × pay_ratio)'
  'floor(应付租金 × 当前级别 pay_ratio)'
  'floor(应付总额 × 用户当前级别 pay_ratio)'
  'floor(应付×**用户当前级别 pay_ratio**)'
  'floor(应付总额×级别pay_ratio)'
  'floor(应付金额 × max_gift_ratio)'
  'A1 = floor(R1 × pay_ratio)'
  'A1 = floor(R1 × 当前级别 pay_ratio)'
  'A1 = floor(应付租金 × 当前级别 pay_ratio)'
  '乐币可用上限=floor(应付总额×级别pay_ratio)'
  '支持赠点/优惠码'
  '仅 type=rent/repair/requote/damage'
  '退款合计 = cash_refundable + prepaid_refunded + gift_points_refunded'
  'points_policy.cap_rate'
  'floor(实际租金 × cap_rate / 100)'
  '赠点退回'
  '点数面板'
  '材料费 + 服务费 + 物流费 | ✅'
  '新总额 - 已付 = 差额 | ✅'
  '需补付（红） | ✅'
  '本次可用         ¥20.00'
  '使用乐币         [____]'
  '赠点分账'
  '赠点到账'
  '赠点/现金分账'
  '实际标价租金'
  'Q1 乐币基数=实际标价租金'
  'A0 ≤ floor(R_after_coupon_actual'
  '抵扣 ≤ floor(R_after_coupon_actual'
  'R_list − p_used'
  'R_list - p_used'
  'R_list−p_used'
  '合同标价租金 − p_used'
  '合同标价租金 - p_used'
  '合同标价租金−p_used'
  'R_after_coupon_actual − p_consumed'
  'R_after_coupon_actual - p_consumed'
  'R_after_coupon_actual−p_consumed'
  'R_after_coupon_actual − min(p_used'
  'R_after_coupon_actual − p_refund'
  'R_after_coupon_cents − p_used'
  'R_after_coupon_cents - p_used'
  'R_after_coupon − p_used'
  'R_after_coupon - p_used'
  '"total_refund": 45000'
  '"cash_refundable": 450.00'
  '"gift_points_refunded": 125.00'
  '1 点 = 1 分'
  '9900 点'
  '"amount": 100.00'
  '"balance_after": 100.00'
  'p_consumed_points * 100'
  'p_refund_points * 100'
  'p_used_points * 100'
  'rent_cash_paid_cents - rent_cash_due_cents'
  'rent_cash_due_cents - rent_cash_paid_cents'
  'R_after_coupon − PointsToCashCents'
  'R_after_coupon - PointsToCashCents'
  'R_after_coupon−PointsToCashCents'
  'R_after_coupon − p_consumed'
  'R_after_coupon - p_consumed'
  '以券后租金 `R_after_coupon` × 下单快照'
  '`cash_refundable` = 实际现金净退款'
  '`settlement.cash_refundable` = 实际现金净退款'
  '现金净退款（`cash_refundable`）'
  '实际现金净退款（租金可退'
  '// 实际现金净退款（分'
  '= 现金退款 + 乐币退还面值'
)

PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed" >&2; exit 2; }

emit() { verify_lib_emit "$1"; }

file_contains_all() { # file literal...
  local f=$1; shift
  local s
  for s in "$@"; do
    grep -qF -- "$s" "$f" 2>/dev/null || return 1
  done
  return 0
}

artifact_for() { # mode -> repo-relative artifact
  case "$1" in
    r1) printf '%s\n' "docs/evidence/$ISSUE/R1-doc-convergence.txt" ;;
    r2) printf '%s\n' "docs/evidence/$ISSUE/R2-handler-guards.txt" ;;
    r3) printf '%s\n' "docs/evidence/$ISSUE/R3-settlement-policy.txt" ;;
    r4) printf '%s\n' "docs/evidence/$ISSUE/R4-build-regression.txt" ;;
  esac
}

heavy() { # run one heavy command through heavy-run.sh --scope host
  if [ ! -x "$HEAVY_RUN" ]; then
    echo "ERROR: heavy-run missing: $HEAVY_RUN" >&2
    return 2
  fi
  bash "$HEAVY_RUN" --scope host --timeout "$HEAVY_LOCK_TIMEOUT" -- "$@"
}

tok_from_log() { # log name -> value or '-'
  local v
  v="$(grep -oE "$2=[0-9]+" "$1" 2>/dev/null | tail -1 | cut -d= -f2)"
  printf '%s\n' "${v:--}"
}

body_r1() { # artifact
  local art=$1 rc=0 files_checked=0 common_ok=1 conflicts=0 f s n c
  local t_membership=0 t_lease=0 t_settlement_spec=0 t_accounting=0
  local t_features=0 t_api=0 t_cases=0 t_ui=0

  for f in "${DOCS[@]}"; do
    if [ -r "$f" ]; then
      files_checked=$((files_checked + 1))
    else
      common_ok=0
      continue
    fi
    for s in "${POLICY_LINES[@]}"; do
      if ! grep -qF -- "$s" "$f"; then common_ok=0; fi
    done
  done

  if file_contains_all docs/cases/membership.md payment_shortfall overdue_penalty; then t_membership=1; fi
  if file_contains_all docs/cases/lease.md R_after_coupon_actual; then t_lease=1; fi
  if file_contains_all docs/cases/settlement-refund-spec-v2.md 'method=wechat_pay' '现金退款' '乐币退还'; then t_settlement_spec=1; fi
  if file_contains_all docs/cases/settlement-accounting-rules.md 'method=wechat_pay' '现金退款'; then t_accounting=1; fi
  if file_contains_all docs/spec/features.md '券后租金' 'points_policy_snapshot' '整点'; then t_features=1; fi
  if file_contains_all docs/spec/api/api.md 'method=wechat_pay' '券后租金' '整点' 'max_gift_amount = 0'; then t_api=1; fi
  if file_contains_all docs/cases/cases.md '券后租金'; then t_cases=1; fi
  if file_contains_all docs/spec/ui/ui.md '券后租金' '下单快照'; then t_ui=1; fi

  for s in "${FORBIDDEN[@]}"; do
    n=0
    for f in "${DOCS[@]}"; do
      [ -r "$f" ] || continue
      c="$(grep -oF -- "$s" "$f" 2>/dev/null | wc -l | tr -d ' ')"
      n=$((n + c))
    done
    conflicts=$((conflicts + n))
  done

  local r1_ok=0
  if [ "$files_checked" = "8" ] && [ "$common_ok" = "1" ] && \
     [ "$t_membership" = "1" ] && [ "$t_lease" = "1" ] && \
     [ "$t_settlement_spec" = "1" ] && [ "$t_accounting" = "1" ] && \
     [ "$t_features" = "1" ] && [ "$t_api" = "1" ] && \
     [ "$t_cases" = "1" ] && [ "$t_ui" = "1" ] && [ "$conflicts" = "0" ]; then
    r1_ok=1
  else
    rc=1
  fi

  {
    printf '%s\n' "$PROV"
    echo "# R1 static document convergence scan (8 policy documents)"
    echo "# common policy lines: 仅 rent/renewal 可使用乐币 / 正常返还只退押金 / 押金不含乐币 / 不涉及退乐币"
    emit "DOC_FILES_CHECKED=$files_checked"
    emit "DOC_COMMON_POLICY_ALL=$common_ok"
    emit "DOC_MEMBERSHIP_POLICY=$t_membership"
    emit "DOC_LEASE_POLICY=$t_lease"
    emit "DOC_SETTLEMENT_SPEC_POLICY=$t_settlement_spec"
    emit "DOC_ACCOUNTING_POLICY=$t_accounting"
    emit "DOC_FEATURES_POLICY=$t_features"
    emit "DOC_API_POLICY=$t_api"
    emit "DOC_CASES_POLICY=$t_cases"
    emit "DOC_UI_POLICY=$t_ui"
    emit "DOC_FORBIDDEN_CONFLICTS=$conflicts"
    emit "R1_OK=$r1_ok"
  } > "$art"
  return "$rc"
}

body_r2() { # artifact
  local art=$1 log="$SCRATCH/r2-handlers.log" rc=0
  if ! command -v go >/dev/null 2>&1; then
    echo "ERROR: go missing" >&2
    return 2
  fi
  heavy bash -c "cd '$ROOT/backend' && exec go test ./handlers -run '^TestGiftPointsPolicyGuards3578$' -count=1 -v" > "$log" 2>&1
  rc=$?

  local t_repair t_damage t_shortfall t_loss t_membership t_nonwhole t_deposit t_rentcap t_depcap t_helper r2_ok=0
  t_repair="$(tok_from_log "$log" GUARD_REPAIR_REJECTED)"
  t_damage="$(tok_from_log "$log" GUARD_DAMAGE_REJECTED)"
  t_shortfall="$(tok_from_log "$log" GUARD_PAYMENT_SHORTFALL_REJECTED)"
  t_loss="$(tok_from_log "$log" GUARD_LOSS_REJECTED)"
  t_membership="$(tok_from_log "$log" GUARD_MEMBERSHIP_REJECTED)"
  t_nonwhole="$(tok_from_log "$log" GUARD_NON_WHOLE_POINT_REJECTED)"
  t_deposit="$(tok_from_log "$log" GUARD_PREPAY_DEPOSIT_EXCLUDED)"
  t_rentcap="$(tok_from_log "$log" GUARD_RENT_PAY_MAX_GIFT_CENTS)"
  t_depcap="$(tok_from_log "$log" GUARD_DEPOSIT_REFUND_MAX_GIFT_CENTS)"
  t_helper="$(tok_from_log "$log" GUARD_HELPER_RENT_RENEWAL_ONLY)"
  if [ "$rc" = "0" ] && [ "$t_repair" = "1" ] && [ "$t_damage" = "1" ] && \
     [ "$t_shortfall" = "1" ] && [ "$t_loss" = "1" ] && [ "$t_membership" = "1" ] && \
     [ "$t_nonwhole" = "1" ] && [ "$t_deposit" = "1" ] && [ "$t_rentcap" = "50" ] && \
     [ "$t_depcap" = "0" ] && [ "$t_helper" = "1" ]; then
    r2_ok=1
  fi
  [ "$rc" = "0" ] || rc=1

  {
    printf '%s\n' "$PROV"
    echo "# R2 handler guard test: go test ./handlers -run '^TestGiftPointsPolicyGuards3578$' -count=1 -v"
    if [ -r "$log" ]; then grep -E 'GUARD_|^--- PASS|^PASS|^ok[[:space:]]' "$log" || true; fi
    emit "GUARD_REPAIR_REJECTED=$t_repair"
    emit "GUARD_DAMAGE_REJECTED=$t_damage"
    emit "GUARD_PAYMENT_SHORTFALL_REJECTED=$t_shortfall"
    emit "GUARD_LOSS_REJECTED=$t_loss"
    emit "GUARD_MEMBERSHIP_REJECTED=$t_membership"
    emit "GUARD_NON_WHOLE_POINT_REJECTED=$t_nonwhole"
    emit "GUARD_PREPAY_DEPOSIT_EXCLUDED=$t_deposit"
    emit "GUARD_RENT_PAY_MAX_GIFT_CENTS=$t_rentcap"
    emit "GUARD_DEPOSIT_REFUND_MAX_GIFT_CENTS=$t_depcap"
    emit "GUARD_HELPER_RENT_RENEWAL_ONLY=$t_helper"
    emit "GUARD_HANDLERS_EXIT=$rc"
    emit "R2_OK=$r2_ok"
  } > "$art"
  return "$rc"
}

body_r3() { # artifact
  local art=$1 log="$SCRATCH/r3-services.log" rc=0
  if ! command -v go >/dev/null 2>&1; then
    echo "ERROR: go missing" >&2
    return 2
  fi
  heavy bash -c "cd '$ROOT/backend' && exec go test ./services -run '^TestGiftPointRefundPolicy3578$' -count=1 -v" > "$log" 2>&1
  rc=$?

  local t_scap t_srej t_np t_ncash t_ndep t_ncons t_ecap t_eprf t_enet t_econs r3_ok=0
  t_scap="$(tok_from_log "$log" SETTLE_SCREENSHOT_CAP_POINTS)"
  t_srej="$(tok_from_log "$log" SETTLE_SCREENSHOT_GIFT_REJECTED)"
  t_np="$(tok_from_log "$log" SETTLE_NORMAL_P_REFUND_POINTS)"
  t_ncash="$(tok_from_log "$log" SETTLE_NORMAL_CASH_REFUNDABLE_CENTS)"
  t_ndep="$(tok_from_log "$log" SETTLE_NORMAL_DEPOSIT_REFUND_CENTS)"
  t_ncons="$(tok_from_log "$log" SETTLE_NORMAL_CONSERVATION_OK)"
  t_ecap="$(tok_from_log "$log" SETTLE_EARLY_CAP_POINTS)"
  t_eprf="$(tok_from_log "$log" SETTLE_EARLY_P_REFUND_POINTS)"
  t_enet="$(tok_from_log "$log" SETTLE_EARLY_NET_CASH_CENTS)"
  t_econs="$(tok_from_log "$log" SETTLE_EARLY_CONSERVATION_OK)"
  if [ "$rc" = "0" ] && [ "$t_scap" = "0" ] && [ "$t_srej" = "1" ] && \
     [ "$t_np" = "0" ] && [ "$t_ncash" = "50000" ] && [ "$t_ndep" = "50000" ] && \
     [ "$t_ncons" = "1" ] && [ "$t_ecap" = "840" ] && [ "$t_eprf" = "60" ] && \
     [ "$t_enet" = "64000" ] && [ "$t_econs" = "1" ]; then
    r3_ok=1
  fi
  [ "$rc" = "0" ] || rc=1

  {
    printf '%s\n' "$PROV"
    echo "# R3 settlement policy test: go test ./services -run '^TestGiftPointRefundPolicy3578$' -count=1 -v"
    if [ -r "$log" ]; then grep -E 'SETTLE_|^--- PASS|^PASS|^ok[[:space:]]' "$log" || true; fi
    emit "SETTLE_SCREENSHOT_CAP_POINTS=$t_scap"
    emit "SETTLE_SCREENSHOT_GIFT_REJECTED=$t_srej"
    emit "SETTLE_NORMAL_P_REFUND_POINTS=$t_np"
    emit "SETTLE_NORMAL_CASH_REFUNDABLE_CENTS=$t_ncash"
    emit "SETTLE_NORMAL_DEPOSIT_REFUND_CENTS=$t_ndep"
    emit "SETTLE_NORMAL_CONSERVATION_OK=$t_ncons"
    emit "SETTLE_EARLY_CAP_POINTS=$t_ecap"
    emit "SETTLE_EARLY_P_REFUND_POINTS=$t_eprf"
    emit "SETTLE_EARLY_NET_CASH_CENTS=$t_enet"
    emit "SETTLE_EARLY_CONSERVATION_OK=$t_econs"
    emit "SETTLE_SERVICES_EXIT=$rc"
    emit "R3_OK=$r3_ok"
  } > "$art"
  return "$rc"
}

body_r4() { # artifact
  local art=$1 build_log="$SCRATCH/r4-build.log" h_log="$SCRATCH/r4-handlers.log" s_log="$SCRATCH/r4-services.log"
  local build_rc=0 h_rc=0 s_rc=0 r4_ok=0
  if ! command -v go >/dev/null 2>&1; then
    echo "ERROR: go missing" >&2
    return 2
  fi

  heavy bash -c "cd '$ROOT/backend' && exec go build ./..." > "$build_log" 2>&1
  build_rc=$?
  heavy bash -c "cd '$ROOT/backend' && exec go test ./handlers -run '^(TestGiftPointsPolicyGuards3578|TestGiftCapQuoteMatchesPayment3397|TestGiftCapRatioResolution3397|TestGiftCapZeroRatio3397|TestGiftCapWholeYuanGranularity3419|TestPrepayGiftZeroCash_3521|TestGiftCallbackPersist_3521|TestPrepayGiftValidation_3521|TestWalletInfo_PromoPointsCents|TestOrderSnapshotRatio_2362|TestOrderRejectsBadPoints_2362|TestOrderAmountConsistency_2362)$' -count=1" > "$h_log" 2>&1
  h_rc=$?
  heavy bash -c "cd '$ROOT/backend' && exec go test ./services -run '^(TestGiftPointRefundPolicy3578|TestComputeRefundSpecT23_2423|TestComputeRefundSpecFixture2339_2423|TestComputeRefundSpecConservation_2423)$' -count=1" > "$s_log" 2>&1
  s_rc=$?

  if [ "$build_rc" = "0" ] && [ "$h_rc" = "0" ] && [ "$s_rc" = "0" ]; then
    r4_ok=1
  fi

  {
    printf '%s\n' "$PROV"
    echo "# R4 go build ./... + targeted handlers/services regression"
    echo "# build_rc=$build_rc handlers_rc=$h_rc services_rc=$s_rc"
    if [ "$build_rc" != "0" ] && [ -r "$build_log" ]; then tail -20 "$build_log"; fi
    if [ "$h_rc" != "0" ] && [ -r "$h_log" ]; then tail -20 "$h_log"; fi
    if [ "$s_rc" != "0" ] && [ -r "$s_log" ]; then tail -20 "$s_log"; fi
    emit "GO_BUILD_EXIT=$build_rc"
    emit "HANDLERS_REGRESSION_EXIT=$h_rc"
    emit "SERVICES_REGRESSION_EXIT=$s_rc"
    emit "R4_OK=$r4_ok"
  } > "$art"
  [ "$build_rc" = "0" ] && [ "$h_rc" = "0" ] && [ "$s_rc" = "0" ]
  return $?
}

finalize_artifact() { # art mode_rc
  local art=$1 src_rc=$2
  local out="$art.finish.tmp"
  verify_lib_finish "$ISSUE" --dir "$ROOT" > "$out" 2>/dev/null
  local fin_rc=$?
  cat "$out" >> "$art"
  rm -f "$out"
  if [ "$src_rc" != "0" ]; then
    if tail -n 1 "$art" | grep -qx 'RESULT: PASS'; then
      sed -i '$d' "$art"
      printf 'RESULT: FAIL\n' >> "$art"
    fi
    return 1
  fi
  return "$fin_rc"
}

run_one() { # mode
  local mode=$1 body node_rc
  body="$(artifact_for "$mode")"
  case "$mode" in
    r1) body_r1 "$body"; node_rc=$? ;;
    r2) body_r2 "$body"; node_rc=$? ;;
    r3) body_r3 "$body"; node_rc=$? ;;
    r4) body_r4 "$body"; node_rc=$? ;;
  esac
  if [ "$node_rc" = "2" ]; then return 2; fi
  if finalize_artifact "$body" "$node_rc"; then
    echo "ARTIFACT=$body"
    return 0
  fi
  echo "ARTIFACT=$body"
  return 1
}

if [ "$MODE" = "all" ]; then
  declare -A RCS
  modes=(r1 r2 r3 r4)
  for m in "${modes[@]}"; do
    art="$(artifact_for "$m")"
    case "$m" in
      r1) body_r1 "$art"; RCS[$m]=$? ;;
      r2) body_r2 "$art"; RCS[$m]=$? ;;
      r3) body_r3 "$art"; RCS[$m]=$? ;;
      r4) body_r4 "$art"; RCS[$m]=$? ;;
    esac
    if [ "${RCS[$m]}" = "2" ]; then exit 2; fi
  done
  any_fail=0
  for m in "${modes[@]}"; do
    art="$(artifact_for "$m")"
    if finalize_artifact "$art" "${RCS[$m]}"; then
      echo "ARTIFACT=$art"
    else
      echo "ARTIFACT=$art"
      any_fail=1
    fi
  done
  exit "$any_fail"
fi

run_one "$MODE"
exit $?
