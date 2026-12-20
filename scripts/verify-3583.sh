#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3583.sh — evidence runner for #3583
#   结算 fail-closed 与 1.85 混账修复
#
# 用法：bash scripts/verify-3583.sh <r1|r2|r3|r4|r5|all> [<row> ...]
#   r1  docs/evidence/3583/R1-refund-spec-failclosed.txt
#       go test ./services -run '^TestComputeRefundSpecFailClosed3583$' -count=1 -v
#   r2  docs/evidence/3583/R2-calculator-limits.txt
#       go test ./services -run '^(TestSettlementCalculatorFailClosed3583|TestGiftPointScreenshotFixture3583)$'
#   r3  docs/evidence/3583/R3-handler-failclosed.txt
#       go test ./handlers -run '^TestSettlementFailClosed3583$' -count=1 -v
#   r4  docs/evidence/3583/R4-guard-callers-static.txt
#       调用点静态 fail-closed 核对 + #3578 守卫回归 + 旧 guard/allowlist 缺失基线
#   r5  docs/evidence/3583/R5-build-regression.txt
#       go build ./... + 定向 services/handlers 回归
#   all 全部五行
#
# 约定（#3046）：首行 provenance（verify_lib_provenance 3583），末行
# `RESULT: PASS|FAIL`（verify_lib_finish 对账；token 唯一源 = plan 合同）。
# 重命令经 heavy-run.sh --scope host 单条持锁。测试库经环境配置（一次性 PG）。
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
      echo "usage: bash scripts/verify-3583.sh <r1|r2|r3|r4|r5|all>" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3583.sh <r1|r2|r3|r4|r5|all>" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3583
OUT_DIR="$REPO/docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" "$REPO/tmp"

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

# Provenance dirty only counts product-code changes: regenerating tracked
# artifacts under docs/evidence/<N>/ must not flip dirty to true.
verify_lib_dirty() {
  local out
  out="$(git -C "$REPO" status --porcelain --untracked-files=no -- . \
    ":(exclude)docs/evidence/$ISSUE" ':(exclude)tmp' 2>/dev/null)"
  if [ -n "$out" ]; then printf 'true\n'; else printf 'false\n'; fi
}

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"
if [ ! -x "$HEAVY_RUN" ]; then
  echo "ERROR: heavy-run missing: $HEAVY_RUN" >&2
  exit 2
fi
if ! command -v go >/dev/null 2>&1 && [ -x /usr/local/go/bin/go ]; then
  export PATH="/usr/local/go/bin:$PATH"
fi
if ! command -v go >/dev/null 2>&1; then
  echo "ERROR: go not found" >&2
  exit 2
fi

heavy() {
  bash "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
}

test_db_env() {
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_$ISSUE}"
  export TUNELOOP_DB_SIMPLE_PROTOCOL=1
  export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
  export IAM_SECRET="${IAM_SECRET:-test-secret-$ISSUE}"
}

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT
BODY="$WORK/body"

PROVENANCE="$WORK/provenance"
if ! verify_lib_provenance "$ISSUE" > "$PROVENANCE"; then
  echo "ERROR: provenance failed" >&2
  exit 2
fi

MODE_FAIL=0

emit() { # emit TOKEN VALUE
  local entry="$1=$2" out
  if ! out="$(verify_lib_emit "$entry")"; then
    echo "EMIT_FAILED:$entry" >&2
    MODE_FAIL=1
    return 1
  fi
  printf '%s\n' "$out" >> "$BODY"
  printf '%s\n' "$out"
}

info() { printf '# %s\n' "$*" >> "$BODY"; }

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

pick() { # pick NAME LOGFILE -> value or -1
  local name="$1" file="$2" value
  value="$(grep -oE "^[[:space:]]*${name}=[0-9]+" "$file" 2>/dev/null \
    | grep -oE "${name}=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:--1}"
}

emit_tokens() { # emit_tokens LOGFILE NAME...
  local log="$1" name value
  shift
  for name in "$@"; do
    value="$(pick "$name" "$log")"
    emit "$name" "$value" || MODE_FAIL=1
    [ "$value" = "-1" ] && MODE_FAIL=1
  done
  return 0
}

run_go_test() { # run_go_test <label> <pkg> <selector> <logfile>
  local label="$1" pkg="$2" selector="$3" log="$4"
  test_db_env
  (
    cd "$REPO/backend" || exit 2
    heavy go test "$pkg" -run "$selector" -count=1 -v
  ) > "$log" 2>&1
  local rc=$?
  strip_ansi "$log" > "$log.clean"
  grep -E '^[[:space:]]*--- (PASS|FAIL|SKIP)|^(ok|FAIL|PASS)' "$log.clean" \
    | grep -vE 'FAIL|ERROR|MISMATCH|ANOMALY' | sed "s/^/# $label /" >> "$BODY" || true
  return $rc
}

artifact_for() {
  case "$1" in
    r1) printf '%s\n' "$OUT_DIR/R1-refund-spec-failclosed.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-calculator-limits.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-handler-failclosed.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-guard-callers-static.txt" ;;
    r5) printf '%s\n' "$OUT_DIR/R5-build-regression.txt" ;;
  esac
}

row_r1() {
  local log="$WORK/r1.log"
  if ! run_go_test "R1" ./services '^TestComputeRefundSpecFailClosed3583$' "$log"; then
    MODE_FAIL=1
  fi
  emit_tokens "$log" REFUND_SPEC_INVALID_ZERO REFUND_SPEC_CONSERVATION_ZERO \
    REFUND_SPEC_OVERFLOW_ZERO REFUND_SPEC_CASH_LIMIT_ERROR REFUND_SPEC_TOTAL_LIMIT_ERROR \
    REFUND_SPEC_VALID_OK REFUND_SPEC_PARTIAL_FIELDS
}

row_r2() {
  local log="$WORK/r2.log"
  if ! run_go_test "R2" ./services \
    '^(TestSettlementCalculatorFailClosed3583|TestGiftPointScreenshotFixture3583)$' "$log"; then
    MODE_FAIL=1
  fi
  emit_tokens "$log" CALC_INPUT_ERROR_NIL CALC_CONSERVATION_ERROR_NIL \
    CALC_CASH_LIMIT_ERROR_NIL CALC_TOTAL_LIMIT_ERROR_NIL \
    CALC_VALID_T23_OK CALC_LIMIT_INVARIANT_OK \
    SCREENSHOT_FIXTURE_MATCH SCREENSHOT_SPEC_CAP_POINTS \
    SCREENSHOT_SPEC_P_REFUND SCREENSHOT_SPEC_PAYABLE_SHORTFALL \
    SCREENSHOT_SPEC_CASH_REFUNDABLE SCREENSHOT_SPEC_CONSERVATION_OK
}

row_r3() {
  local log="$WORK/r3.log"
  if ! run_go_test "R3" ./handlers '^TestSettlementFailClosed3583$' "$log"; then
    MODE_FAIL=1
  fi
  emit_tokens "$log" PROD_SETTLEMENT_ERROR_RETURNED PROD_SETTLEMENT_PARTIAL_FIELDS \
    PROD_EXECUTE_REFUND_SETTLEMENT_ROWS PROD_EXECUTE_REFUND_REFUND_ROWS \
    PROD_EXECUTE_REFUND_SHORTFALL_ROWS PROD_EXECUTE_REFUND_POINT_TX_DELTA \
    PROD_CONFIRM_HTTP_BLOCKED PROD_CALCULATE_HTTP_BLOCKED PROD_PARTIAL_185_PRESENT
}

row_r4() {
  local settlement_file="backend/handlers/user_settlement.go"
  local legacy_hits no_legacy callers_total callers_bad callers_checked
  local guard_present legacy_absent allowlist_na handlers_rc services_rc
  legacy_hits="$(grep -cE 'giftCapForBreakdown|refund spec skipped|specErr' "$REPO/$settlement_file" 2>/dev/null || true)"
  [ -n "$legacy_hits" ] || legacy_hits=0
  no_legacy=0
  [ "$legacy_hits" = "0" ] && no_legacy=1
  info "legacy_fallback_hits=$legacy_hits"

  callers_total=0
  callers_bad=0
  local line file rest code
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    file="${line%%:*}"
    rest="${line#*:}"
    code="${rest#*:}"
    case "$file" in *_test.go) continue ;; esac
    case "$code" in
      *"func computeSettlement("*|*"//"*computeSettlement\(*) continue ;;
    esac
    callers_total=$((callers_total + 1))
    if ! printf '%s\n' "$code" | grep -qE ', *(err|[A-Za-z0-9_]+Err) *(:=|=) *computeSettlement\('; then
      callers_bad=$((callers_bad + 1))
      info "unexpected call site: $line"
    fi
  done <<< "$(cd "$REPO" && git grep -n 'computeSettlement(' -- backend 2>/dev/null || true)"
  callers_checked=0
  if [ "$callers_total" -gt 0 ] && [ "$callers_bad" = "0" ]; then
    callers_checked=1
  fi
  info "compute_settlement_callers_total=$callers_total unexpected=$callers_bad"

  guard_present=1
  local f
  for f in backend/handlers/gift_points_policy.go \
           backend/handlers/gift_points_policy_3578_test.go \
           backend/services/gift_point_policy_3578_test.go; do
    [ -f "$REPO/$f" ] || guard_present=0
  done

  legacy_absent=1
  for f in scripts/gift-points-guard.sh scripts/gift-points-guard-allowlist.txt \
           docs/cases/gift-points-contract.md scripts/tests/test_gift_point_policy_guard.sh; do
    if [ -e "$REPO/$f" ]; then legacy_absent=0; fi
  done
  allowlist_na=0
  [ "$legacy_absent" = "1" ] && allowlist_na=1

  test_db_env
  (
    cd "$REPO/backend" || exit 2
    heavy go test ./handlers -run '^TestGiftPointsPolicyGuards3578$' -count=1
  ) > "$WORK/r4-handlers.log" 2>&1
  handlers_rc=$?
  (
    cd "$REPO/backend" || exit 2
    heavy go test ./services -run '^TestGiftPointRefundPolicy3578$' -count=1
  ) > "$WORK/r4-services.log" 2>&1
  services_rc=$?

  emit COMPUTE_SETTLEMENT_NO_LEGACY_FALLBACK "$no_legacy"
  emit COMPUTE_SETTLEMENT_CALLERS_CHECKED "$callers_checked"
  emit GIFT_3578_GUARD_FILES_PRESENT "$guard_present"
  emit GIFT_3578_GUARD_HANDLERS_EXIT "$handlers_rc"
  emit GIFT_3578_GUARD_SERVICES_EXIT "$services_rc"
  emit LEGACY_GUARD_ABSENT "$legacy_absent"
  emit ALLOWLIST_3583_N_A "$allowlist_na"

  [ "$no_legacy" = "1" ] || MODE_FAIL=1
  [ "$callers_checked" = "1" ] || MODE_FAIL=1
  [ "$guard_present" = "1" ] || MODE_FAIL=1
  [ "$handlers_rc" = "0" ] || MODE_FAIL=1
  [ "$services_rc" = "0" ] || MODE_FAIL=1
  [ "$legacy_absent" = "1" ] || MODE_FAIL=1
  [ "$allowlist_na" = "1" ] || MODE_FAIL=1
}

row_r5() {
  test_db_env
  local go_build_rc services_rc handlers_rc
  (
    cd "$REPO/backend" || exit 2
    heavy go build ./...
  ) > "$WORK/r5-build.log" 2>&1
  go_build_rc=$?
  (
    cd "$REPO/backend" || exit 2
    heavy go test ./services -run '^(TestComputeRefundSpec|TestSettlementCalculator|TestGiftPointScreenshotFixture3583)' -count=1
  ) > "$WORK/r5-services.log" 2>&1
  services_rc=$?
  # Regression coverage for the handlers package dynamically discovers EVERY
  # handler test file that touches a modified entry point / helper
  # (GetOrder / ReturnOrder / StaffRefundOrder / executeRefund /
  # computeSettlement / settlement / refund / damage / shortfall / prepay /
  # notification) plus every handler test file modified by this branch.
  # Audit Round 1/2/3: hand-maintained file lists repeatedly missed unchanged
  # tests (error_log_3013_test.go, staff_refund_1860_test.go, order_test.go,
  # isolation_matrix_test.go, forwarding_session_1934_test.go, ...). The only
  # exclusions are the pre-existing failures that also fail on origin/develop
  # and on this branch's merge-base f225f2344 (unrelated modules: zero-deposit
  # second-doc gate / renewal metadata / logistics seed), recorded below.
  local affected_files handler_regex f errorlog_test_file
  affected_files="$(
    {
      git -C "$REPO" diff --name-only origin/develop...HEAD -- 'backend/handlers/*_test.go' 2>/dev/null || true
      git -C "$REPO" grep -l -E '\b(GetOrder|ReturnOrder|StaffRefundOrder|executeRefund|computeSettlement|ConfirmSettlement|CalculateSettlement|CalculatePayment|PrepayOrder|GetNotificationDetail|AgreeDamage|buildDamagePanelData|computeDamageBreakdown|computeDamageRefund|loadDamagePayment|loadShortfallPayment|buildFeeDetail|resolvePrepayGrossCents)\b' -- 'backend/handlers/*_test.go' 2>/dev/null || true
    } | sort -u
  )"
  local baseline_top_skip='TestGetOrderLogisticsFeeTotalAggregation|TestOutboundSessionAutoCreatedOnCreateOrder|TestIdentity3161R8ExistingOrderExempt|TestIntegration_Scenario1_RentalClosedLoop|TestIsolationMatrix_OrderDetail_CrossMerchant_ISO14|TestIsolationMatrix_CustomerZeroTenant_Chain_ISO15|TestGuestCreateOrder_TenantDerivedFromInstrument|TestGuestBatchCreateOrder'
  errorlog_test_file=0
  if printf '%s\n' "$affected_files" | grep -q 'error_log_3013_test.go'; then
    errorlog_test_file=1
  fi
  handler_regex="$(
    {
      for f in $affected_files; do
        [ -f "$REPO/$f" ] && grep -oE '^func Test[A-Za-z0-9_]+' "$REPO/$f" | sed 's/^func //'
      done
    } | grep -v '^TestErrorLog3013_Sites$' | sort -u | paste -sd'|' -
  )"
  if [ -z "$handler_regex" ]; then
    handler_regex='TestSettlementFailClosed3583|TestSettlementSpecPreview_2424|TestSettlementSpecSwitch_2424|TestExecuteRefundNet_2424|TestComputeSettlement_DisputeIsolation_3291|TestDamageShortfall3602_SingleSource|TestDamageReceipt3602_DepositBreakdown|TestDamagePrepay3602_ServerPriced|TestAgreeDamage_CustomerNoTenant|TestLoadDamagePayment_IdCompat|TestDamagePhotos3617_CustomerPanelScopedToOrder'
  fi
  (
    cd "$REPO/backend" || exit 2
    heavy go test ./handlers -run "^(${handler_regex})$" -skip "^(${baseline_top_skip})$" -count=1
  ) > "$WORK/r5-handlers.log" 2>&1
  handlers_rc=$?

  local errorlog_rc=0 errorlog_result
  if [ "$errorlog_test_file" = "1" ]; then
    (
      cd "$REPO/backend" || exit 2
      # A11/A16/B01-B04 are baseline failures unrelated to settlement (also red
      # at f225f2344 and origin/develop); A05/A06/A07 are the ReturnOrder sites.
      heavy go test ./handlers -run '^TestErrorLog3013_Sites$' \
        -skip '^TestErrorLog3013_Sites/(A11|A16|B01|B02|B03|B04)$' -count=1
    ) > "$WORK/r5-errorlog.log" 2>&1
    errorlog_rc=$?
    [ "$errorlog_rc" -eq 0 ] || handlers_rc=1
  fi

  local handler_count handler_result
  handler_count="$(printf '%s\n' "$handler_regex" | tr '|' '\n' | grep -c . || true)"
  [ "$errorlog_test_file" = "1" ] && handler_count=$((handler_count + 1))
  handler_result="$(grep -E '^(ok|FAIL)[[:space:]]' "$WORK/r5-handlers.log" | tail -n 1 || true)"
  info "handlers_command=go test ./handlers -run '^(${handler_regex})$' -skip '^(${baseline_top_skip})$' -count=1"
  info "handlers_baseline_skip=$baseline_top_skip"
  info "handlers_affected_files=$(printf '%s\n' "$affected_files" | grep -c . || true)"
  info "handlers_test_count=$handler_count"
  info "handlers_result_exit=$handlers_rc"
  [ -n "$handler_result" ] && info "handlers_result=$handler_result"
  if [ "$errorlog_test_file" = "1" ]; then
    info "handlers_errorlog_command=go test ./handlers -run '^TestErrorLog3013_Sites$' -skip '^TestErrorLog3013_Sites/(A11|A16|B01|B02|B03|B04)$' -count=1"
    info "handlers_errorlog_exit=$errorlog_rc"
    errorlog_result="$(grep -E '^(ok|FAIL)[[:space:]]' "$WORK/r5-errorlog.log" | tail -n 1 || true)"
    [ -n "$errorlog_result" ] && info "handlers_errorlog_result=$errorlog_result"
  fi

  emit GO_BUILD_EXIT "$go_build_rc"
  emit SERVICES_TARGETED_TESTS_EXIT "$services_rc"
  emit HANDLERS_TARGETED_TESTS_EXIT "$handlers_rc"

  [ "$go_build_rc" = "0" ] || MODE_FAIL=1
  [ "$services_rc" = "0" ] || MODE_FAIL=1
  [ "$handlers_rc" = "0" ] || MODE_FAIL=1
}

declare -A ARTIFACTS
declare -A ROW_RC
for row in "${ROWS[@]}"; do
  MODE_FAIL=0
  : > "$BODY"
  case "$row" in
    r1) row_r1 ;;
    r2) row_r2 ;;
    r3) row_r3 ;;
    r4) row_r4 ;;
    r5) row_r5 ;;
    *) echo "ERROR: unknown row $row" >&2; exit 2 ;;
  esac
  artifact="$(artifact_for "$row")"
  ARTIFACTS["$row"]="$artifact"
  {
    cat "$PROVENANCE"
    cat "$BODY"
  } > "$artifact"
  if [ "$MODE_FAIL" = "0" ]; then ROW_RC["$row"]=0; else ROW_RC["$row"]=1; fi
done

rc_all=0
for row in "${ROWS[@]}"; do
  artifact="${ARTIFACTS[$row]}"
  FINISH_OUT="$(verify_lib_finish "$ISSUE" 2>&1)"
  FINISH_RC=$?
  RESULT_LINE="$(printf '%s\n' "$FINISH_OUT" | grep -E '^RESULT: (PASS|FAIL)$' | tail -1)"
  [ -n "$RESULT_LINE" ] || RESULT_LINE="RESULT: FAIL"
  if [ "${ROW_RC[$row]}" -ne 0 ]; then
    RESULT_LINE="RESULT: FAIL"
  fi
  printf '%s\n' "$RESULT_LINE" >> "$artifact"
  printf '%s\n' "$FINISH_OUT" | grep -vE '^RESULT:|^VERIFY_MISS=0|^VERIFY_MISMATCH=0' | tail -n 20 || true
  printf 'ARTIFACT:%s\n%s\n' "$artifact" "$RESULT_LINE"
  if [ "${ROW_RC[$row]}" -ne 0 ] || [ "$FINISH_RC" -ne 0 ]; then rc_all=1; fi
done

exit "$rc_all"
