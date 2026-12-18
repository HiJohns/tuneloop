#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3582.sh — evidence runner for #3582
#   乐币抵扣口径收口：cap 基数券后租金 + 整点 + 订单快照比例 + 统一入口
#
# Usage: bash scripts/verify-3582.sh <r1|r2|r3|r4|r5|r6|r7|all> [row ...]
#   r1  docs/evidence/3582/R1-cap-base-parity.txt
#   r2  docs/evidence/3582/R2-prepay-policy.txt
#   r3  docs/evidence/3582/R3-legacy-order-snapshot.txt
#   r4  docs/evidence/3582/R4-mobile-gift-entry.txt
#   r5  docs/evidence/3582/R5-docs-static.txt
#   r6  docs/evidence/3582/R6-build-regression.txt
#   r7  docs/evidence/3582/R7-mobile-build-lint.txt
#
# Conventions (#3046): provenance first line, contract tokens from the plan's
# Evidence Contract (verify_lib_finish reconciles + prints RESULT), heavy
# commands each via heavy-run.sh --scope host, artifacts only in docs/evidence.
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r1|r2|r3|r4|r5|r6|r7) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2 r3 r4 r5 r6 r7); shift ;;
    *)
      echo "usage: bash scripts/verify-3582.sh <r1|r2|r3|r4|r5|r6|r7|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3582.sh <r1|r2|r3|r4|r5|r6|r7|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2
ISSUE=3582
MOBILE_DIR="$REPO/frontend-mobile"
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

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
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3582}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-3582}"
unset TUNELOOP_TEST_ALLOW_SKIP
MAIN_ROOT="$(dirname "$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || git -C "$REPO" rev-parse --git-common-dir)")"
export TMPDIR="${TMPDIR:-$MAIN_ROOT/tmp/gobuild}"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
export PATH="/usr/local/go/bin:$HOME/bin:$PATH"
mkdir -p "$TMPDIR" "$GOCACHE"

export FIX_REF="${FIX_REF:-HEAD}"
PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed" >&2; exit 2; }
WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1=$2" >&2; }
info() { printf '# %s\n' "$*"; }

tok() { # tok <log> <NAME>
  local v
  v="$(grep -oE "(^|[^A-Za-z0-9_])$2=[0-9-]+" "$1" 2>/dev/null | grep -oE "$2=[0-9-]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${v:-0}"
}

node22_bin() {
  local cand
  for cand in "$HOME"/.nvm/versions/node/v22.*/bin/node; do
    if [ -x "$cand" ]; then printf '%s\n' "$cand"; return 0; fi
  done
  if command -v node >/dev/null 2>&1 && node -v 2>/dev/null | grep -qE '^v22\.'; then
    command -v node
    return 0
  fi
  return 1
}

NODE_BIN_PATH="$(node22_bin || true)"
NODE_DIR=""
[ -n "$NODE_BIN_PATH" ] && NODE_DIR="$(dirname "$NODE_BIN_PATH")"

ensure_mobile_deps() {
  [ -x "$MOBILE_DIR/node_modules/.bin/vitest" ] && return 0
  if [ -d "$MAIN_ROOT/frontend-mobile/node_modules" ]; then
    ln -s "$MAIN_ROOT/frontend-mobile/node_modules" "$MOBILE_DIR/node_modules" 2>/dev/null || true
  fi
  [ -x "$MOBILE_DIR/node_modules/.bin/vitest" ]
}

artifact_for() {
  case "$1" in
    r1) printf '%s\n' "$OUT_DIR/R1-cap-base-parity.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-prepay-policy.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-legacy-order-snapshot.txt" ;;
    r4) printf '%s\n' "$OUT_DIR/R4-mobile-gift-entry.txt" ;;
    r5) printf '%s\n' "$OUT_DIR/R5-docs-static.txt" ;;
    r6) printf '%s\n' "$OUT_DIR/R6-build-regression.txt" ;;
    r7) printf '%s\n' "$OUT_DIR/R7-mobile-build-lint.txt" ;;
  esac
}

go_row() { # go_row <row> <test-regex> <token...>
  local row="$1" regex="$2"
  shift 2
  local log="$WORK/$row-go.log" rc=0 name
  if ! command -v go >/dev/null 2>&1; then
    echo "ERROR: go missing" >&2
    return 2
  fi
  heavy bash -c "cd '$REPO/backend' && exec go test ./handlers -run '$regex' -count=1 -v" > "$log" 2>&1 || rc=$?
  info "$row go_test_exit=$rc regex=$regex"
  for name in "$@"; do
    emit "$name" "$(tok "$log" "$name")"
  done
  return "$rc"
}

run_r1() {
  verify_lib_provenance "$ISSUE" >/dev/null || return 2
  info "#3582 R1 报价/支付 cap 基数仅券后租金 + 整点"
  go_row r1 '^TestGiftPointsCapBase3582$' \
    QUOTE_CAP_YUAN PAY_MAX_GIFT_CENTS QUOTE_PAY_UNIT_PARITY QUOTE_DEPOSIT_INCLUDED \
    PAY_DEPOSIT_INCLUDED SHIPPING_EXCLUDED PAY_AMOUNT_CENTS WHOLE_POINT_CAP_CENTS NON_WHOLE_CAP_REJECTED
}

run_r2() {
  verify_lib_provenance "$ISSUE" >/dev/null || return 2
  info "#3582 R2 prepay 仅 rent/renewal + 快照比例整点 cap"
  go_row r2 '^TestGiftPointsPrepayPolicy3582$' \
    PREPAY_REPAIR_REJECTED PREPAY_DAMAGE_REJECTED PREPAY_SHORTFALL_REJECTED PREPAY_LOSS_REJECTED \
    PREPAY_MEMBERSHIP_REJECTED PREPAY_NON_WHOLE_REJECTED PREPAY_SNAPSHOT_RATIO_USED \
    PREPAY_OVER_CAP_REJECTED PREPAY_WHOLE_POINT_CAP_REJECTED PREPAY_RENT_ALLOWED PREPAY_RENEWAL_ALLOWED
}

run_r3() {
  verify_lib_provenance "$ISSUE" >/dev/null || return 2
  info "#3582 R3 legacy 下单券后基数/整点/统一快照比例/不可变"
  go_row r3 '^TestGiftPointsLegacyOrder3582$' \
    ORDER_COUPON_AFTER_BASE ORDER_DEPOSIT_EXCLUDED ORDER_OVER_CAP_REJECTED ORDER_NON_WHOLE_REJECTED \
    ORDER_SNAPSHOT_RATIO_NUM ORDER_SNAPSHOT_RATIO_DEN ORDER_GIFT_POLICY_PRIORITY ORDER_SNAPSHOT_IMMUTABLE
}

run_r4() {
  verify_lib_provenance "$ISSUE" >/dev/null || return 2
  info "#3582 R4 前端支付页乐币入口仅 rent/renewal（H5+weapp jsdom render）"
  if ! ensure_mobile_deps; then
    echo "ERROR: mobile dependencies missing" >&2
    return 2
  fi
  if [ -z "$NODE_BIN_PATH" ]; then
    echo "ERROR: Node 22 not found" >&2
    return 2
  fi
  local log="$WORK/r4-vitest.log" rc=0 name
  (
    cd "$MOBILE_DIR" || exit 2
    PATH="$NODE_DIR:$PATH" heavy "$NODE_BIN_PATH" ./node_modules/.bin/vitest run \
      --config vitest.config.js scripts/page-smoke/payment-gift-entry-3582.test.jsx
  ) > "$log" 2>&1 || rc=$?
  info "r4 vitest_exit=$rc"
  for name in \
    H5_RENT_GIFT_ENTRY H5_RENEWAL_GIFT_ENTRY H5_REPAIR_GIFT_ENTRY H5_REPAIR_SERVICE_GIFT_ENTRY \
    H5_DAMAGE_GIFT_ENTRY H5_PAYMENT_SHORTFALL_GIFT_ENTRY H5_LOSS_GIFT_ENTRY H5_MEMBERSHIP_GIFT_ENTRY \
    H5_DISALLOWED_GIFT_USED_ZERO \
    WEAPP_RENT_GIFT_ENTRY WEAPP_RENEWAL_GIFT_ENTRY WEAPP_REPAIR_GIFT_ENTRY WEAPP_REPAIR_SERVICE_GIFT_ENTRY \
    WEAPP_DAMAGE_GIFT_ENTRY WEAPP_PAYMENT_SHORTFALL_GIFT_ENTRY WEAPP_LOSS_GIFT_ENTRY WEAPP_MEMBERSHIP_GIFT_ENTRY; do
    emit "$name" "$(tok "$log" "$name")"
  done
  emit R4_VITEST_EXIT "$rc"
  return "$rc"
}

run_r5() {
  verify_lib_provenance "$ISSUE" >/dev/null || return 2
  info "#3582 R5 文档口径收敛 + 前端共享 helper 静态断言"
  local api="docs/spec/api/api.md" feat="docs/spec/features.md" member="docs/cases/membership.md"
  local h5="frontend-mobile/src/pages/Payment.jsx"
  local w="frontend-mobile/src/pages-weapp/payment/Payment.jsx"
  local helper="frontend-mobile/src/utils/giftPoints.mjs"
  local api_rent=1 api_snap=1 api_whole=1 api_old=1 feat_ok=1 member_ok=1
  local src_helper=1 h5_old=1 w_old=1 all_ok=1

  file_has() { grep -qF -- "$1" "$2" 2>/dev/null; }
  file_lacks() { ! grep -qF -- "$1" "$2" 2>/dev/null; }
  for s in '仅 rent/renewal 可使用乐币'; do file_has "$s" "$api" || api_rent=0; done
  for s in 'points_policy_snapshot' 'ratio_num' 'ratio_den'; do file_has "$s" "$api" || api_snap=0; done
  for s in '整点' 'max_gift_amount=2000'; do file_has "$s" "$api" || api_whole=0; done
  for s in 'floor(amount × max_gift_ratio' '本单实收（租金 + 押金' '支付侧不取整元' '支 付侧不取整元' 'max_gift_amount=2040' 'gift_points_max": 26' '不取整元'; do
    file_lacks "$s" "$api" || api_old=0
  done
  for s in '券后租金' 'points_policy_snapshot' '整点'; do file_has "$s" "$feat" || feat_ok=0; done
  for s in 'floor(应付总额 × pay_ratio)' 'A1 = floor(R1 × 当前级别 pay_ratio)'; do
    file_lacks "$s" "$feat" || feat_ok=0
  done
  for s in '券后租金' 'points_policy_snapshot' '整点'; do file_has "$s" "$member" || member_ok=0; done
  for s in 'A0 ≤ floor(应付租金 × 当前级别 pay_ratio)' 'A1 = floor(R1 × pay_ratio)'; do
    file_lacks "$s" "$member" || member_ok=0
  done
  if [ ! -f "$helper" ] || ! file_has 'export function isGiftPointsAllowedType' "$helper" \
    || ! file_has 'export function shouldShowGiftEntry' "$helper"; then
    src_helper=0
  fi
  for f in "$h5" "$w"; do
    file_has 'isGiftPointsAllowedType' "$f" && file_has 'shouldShowGiftEntry' "$f" || src_helper=0
  done
  file_has "shouldShowGiftEntry" "$h5" || h5_old=0
  file_lacks "pType !== 'appeal' && data.amount > 0 && maxGift > 0" "$h5" || h5_old=0
  file_lacks "appliedCoupon ? 0 : giftUsed" "$h5" || h5_old=0
  file_has "shouldShowGiftEntry" "$w" || w_old=0
  file_lacks "pType !== 'membership' && data.amount > 0 && maxGift > 0" "$w" || w_old=0
  file_lacks "appliedCoupon ? 0 : (pType === 'membership' ? 0 : giftUsed)" "$w" || w_old=0
  file_lacks "appliedCoupon ? 0 : giftUsed" "$w" || w_old=0
  local deprecated_ok=1
  [ -e scripts/gift-points-guard.sh ] && deprecated_ok=0
  [ -e scripts/gift-points-guard-allowlist.txt ] && deprecated_ok=0
  [ -e docs/cases/gift-points-contract.md ] && deprecated_ok=0
  local r5_exit=0
  if [ "$api_rent" != 1 ] || [ "$api_snap" != 1 ] || [ "$api_whole" != 1 ] || [ "$api_old" != 1 ] \
    || [ "$feat_ok" != 1 ] || [ "$member_ok" != 1 ] || [ "$src_helper" != 1 ] \
    || [ "$h5_old" != 1 ] || [ "$w_old" != 1 ] || [ "$deprecated_ok" != 1 ]; then
    r5_exit=1
    all_ok=0
  fi
  emit DOC_API_RENT_ONLY_BASE "$api_rent"
  emit DOC_API_SNAPSHOT_RATIO "$api_snap"
  emit DOC_API_WHOLE_POINT "$api_whole"
  emit DOC_API_OLD_NON_WHOLE_REMOVED "$api_old"
  emit DOC_FEATURES_ALIGNED "$feat_ok"
  emit DOC_MEMBERSHIP_ALIGNED "$member_ok"
  emit SRC_SHARED_GIFT_HELPER_USED "$src_helper"
  emit SRC_H5_OLD_GIFT_CONDITION_REMOVED "$h5_old"
  emit SRC_WEAPP_OLD_GIFT_CONDITION_REMOVED "$w_old"
  emit R5_STATIC_EXIT "$r5_exit"
  _=all_ok
  return "$r5_exit"
}

run_r6() {
  verify_lib_provenance "$ISSUE" >/dev/null || return 2
  info "#3582 R6 go build ./... + 定向 handlers 回归"
  local build_log="$WORK/r6-build.log" test_log="$WORK/r6-test.log"
  local build_rc=0 test_rc=0 r6_exit=0
  heavy bash -c "cd '$REPO/backend' && exec go build ./..." > "$build_log" 2>&1 || build_rc=$?
  local regex='^(TestGiftPointsCapBase3582|TestGiftPointsPrepayPolicy3582|TestGiftPointsLegacyOrder3582|TestGiftPointsPolicyGuards3578|TestGiftCapQuoteMatchesPayment3397|TestGiftCapRatioResolution3397|TestGiftCapZeroRatio3397|TestGiftCapWholeYuanGranularity3419|TestPrepayGiftZeroCash_3521|TestGiftCallbackPersist_3521|TestPrepayGiftValidation_3521|TestWalletInfo_PromoPointsCents|TestGiftPolicyAffectsPaymentCalculate|TestPointsRatioSnapshot_2362|TestPointsCapParity_2362|TestOrderSnapshotRatio_2362|TestOrderRejectsBadPoints_2362|TestOrderAmountConsistency_2362)$'
  heavy bash -c "cd '$REPO/backend' && exec go test ./handlers -run '$regex' -count=1" > "$test_log" 2>&1 || test_rc=$?
  if [ "$build_rc" != 0 ] || [ "$test_rc" != 0 ]; then r6_exit=1; fi
  info "r6 build_exit=$build_rc regression_exit=$test_rc"
  emit GO_BUILD_EXIT "$build_rc"
  emit BACKEND_TARGETED_REGRESSION_EXIT "$test_rc"
  emit R6_EXIT "$r6_exit"
  return "$r6_exit"
}

run_r7() {
  verify_lib_provenance "$ISSUE" >/dev/null || return 2
  info "#3582 R7 ESLint + 定向 vitest + H5/weapp 构建 + wxml 原生 HTML 探针"
  if ! ensure_mobile_deps; then
    echo "ERROR: mobile dependencies missing" >&2
    return 2
  fi
  if [ -z "$NODE_BIN_PATH" ]; then
    echo "ERROR: Node 22 not found" >&2
    return 2
  fi
  local eslint_log="$WORK/r7-eslint.log" eslint_json="$WORK/r7-eslint.json"
  local eslint_rc=0 undef=999
  (
    cd "$MOBILE_DIR" || exit 2
    PATH="$NODE_DIR:$PATH" heavy "$NODE_BIN_PATH" ./node_modules/.bin/eslint --no-ignore -f json -o "$eslint_json" \
      src/utils/giftPoints.mjs src/pages/Payment.jsx src/pages-weapp/payment/Payment.jsx
  ) > "$eslint_log" 2>&1 || eslint_rc=$?
  undef="$(PATH="$NODE_DIR:$PATH" "$NODE_BIN_PATH" -e '
    const fs = require("fs");
    let n = 0;
    try {
      const data = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
      for (const f of data) for (const m of (f.messages || [])) if (m.ruleId === "no-undef") n++;
    } catch (e) { n = 999; }
    console.log(n);
  ' "$eslint_json" 2>/dev/null || echo 999)"
  case "$undef" in ''|*[!0-9]*) undef=999 ;; esac
  local eslint_exit=0
  [ "$eslint_rc" != 0 ] && eslint_exit=1

  local vitest_log="$WORK/r7-vitest.log" vitest_rc=0
  (
    cd "$MOBILE_DIR" || exit 2
    PATH="$NODE_DIR:$PATH" heavy "$NODE_BIN_PATH" ./node_modules/.bin/vitest run --config vitest.config.js \
      scripts/page-smoke/payment-gift-entry-3582.test.jsx \
      scripts/page-smoke/payment-gift-3521.test.jsx \
      scripts/page-smoke/payment-membership-3400.test.jsx \
      scripts/page-smoke/payment-credit-hidden-3172.test.jsx
  ) > "$vitest_log" 2>&1 || vitest_rc=$?

  local h5_log="$WORK/r7-h5.log" h5_rc=0
  rm -rf "$MOBILE_DIR/dist-h5"
  (
    cd "$MOBILE_DIR" || exit 2
    PATH="$NODE_DIR:$PATH" NODE_OPTIONS="--max-old-space-size=2048" heavy npm run build:h5
  ) > "$h5_log" 2>&1 || h5_rc=$?

  local w_log="$WORK/r7-weapp.log" w_rc=0
  rm -rf "$MOBILE_DIR/dist-weapp"
  (
    cd "$MOBILE_DIR" || exit 2
    PATH="$NODE_DIR:$PATH" NODE_OPTIONS="--max-old-space-size=2048" heavy npm run build:weapp
  ) > "$w_log" 2>&1 || w_rc=$?

  local raw_count=0
  if [ -d "$MOBILE_DIR/dist-weapp" ]; then
    raw_count="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$MOBILE_DIR/dist-weapp" --include='*.wxml' 2>/dev/null \
      | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
  else
    raw_count=999
  fi
  local r7_exit=0
  if [ "$eslint_exit" != 0 ] || [ "$undef" != 0 ] || [ "$vitest_rc" != 0 ] \
    || [ "$h5_rc" != 0 ] || [ "$w_rc" != 0 ] || [ "$raw_count" != 0 ]; then
    r7_exit=1
  fi
  info "r7 eslint=\"$eslint_exit\" undef=\"$undef\" vitest=\"$vitest_rc\" h5=\"$h5_rc\" weapp=\"$w_rc\" raw_html=\"$raw_count\""
  emit MOBILE_ESLINT_EXIT "$eslint_exit"
  emit MOBILE_ESLINT_UNDEF "$undef"
  emit MOBILE_REGRESSION_VITEST_EXIT "$vitest_rc"
  emit MOBILE_H5_BUILD_EXIT "$h5_rc"
  emit MOBILE_WEAPP_BUILD_EXIT "$w_rc"
  emit WEAPP_RAW_HTML_COUNT "$raw_count"
  emit R7_EXIT "$r7_exit"
  return "$r7_exit"
}

run_row() {
  case "$1" in
    r1) run_r1 ;;
    r2) run_r2 ;;
    r3) run_r3 ;;
    r4) run_r4 ;;
    r5) run_r5 ;;
    r6) run_r6 ;;
    r7) run_r7 ;;
    *) echo "ERROR: unknown row $1" >&2; return 2 ;;
  esac
}

strip_finish_lines() {
  grep -vE '^(MISS:|VALUE_MISMATCH:|BAD_ARTIFACT:|PROVENANCE_MISSING:|NO_TOKENS:|TOKEN_DUPLICATE:|INCONSISTENT_GRANULARITY:|MANUAL_ROW:|VERIFY_HIT=|VERIFY_MISS=|VERIFY_MISMATCH=|VERIFY_MANUAL=|VERIFY: |RESULT: )' "$1" || true
}

all_artifacts_exist() {
  local m
  for m in r1 r2 r3 r4 r5 r6 r7; do
    [ -s "$(artifact_for "$m")" ] || return 1
  done
  return 0
}

finalize() {
  local m target tmp out rc=0
  for m in r1 r2 r3 r4 r5 r6 r7; do
    target="$(artifact_for "$m")"
    [ -s "$target" ] || { echo "MISSING_ARTIFACT:$target" >&2; rc=1; continue; }
    tmp="$WORK/fin-$m.txt"
    strip_finish_lines "$target" > "$tmp"
    if out="$(verify_lib_finish "$ISSUE" --dir "$REPO" 2>&1)"; then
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
  {
    printf '%s\n' "$PROV"
    run_row "$row"
  } > "$body" 2>/dev/null
  row_rc=$?
  if [ "$row_rc" = "2" ]; then
    cat "$body" >&2
    overall=1
  elif [ "$row_rc" -ne 0 ]; then
    cat "$body" >&2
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
