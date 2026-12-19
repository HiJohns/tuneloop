#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3584.sh — evidence runner for #3584
#   退款展示与收支记录分账修复（settlement.total_refund / refund_records split）
#
# 用法：bash scripts/verify-3584.sh <r1|r2|r3|r4|r5> [<row> ...]
#   r1  docs/evidence/3584/R1-refund-records-split.txt
#       go test ./handlers -run '^TestGetOrder_RefundRecordsSplit_3584$' -count=1 -v
#   r2  docs/evidence/3584/R2-cancel-full-refund.txt
#       go test ./handlers -run '^TestCancelOrder_FullGiftPointsRefund_3584$' -count=1 -v
#   r3  docs/evidence/3584/R3-mobile-refund-display.txt
#       vitest jsdom real render: H5 + weapp order detail split refund display.
#   r4  docs/evidence/3584/R4-docs-source-static.txt
#       API/UI docs + mobile source static structural assertions + falsifiable negatives.
#   r5  docs/evidence/3584/R5-build-lint-regression.txt
#       go build ./... + targeted go regression + ESLint(no-undef=0) + targeted
#       vitest regression + fresh build:h5/build:weapp + weapp wxml raw-HTML probe.
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 的唯一源是 docs/evidence/3584/plan.md 合同）。
#   * 重命令经 heavy-run.sh --scope host 单条持锁；Node 22 自动探测；缺失 → exit 2。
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
    *)
      echo "usage: bash scripts/verify-3584.sh <r1|r2|r3|r4|r5> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3584.sh <r1|r2|r3|r4|r5> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3584
MOBILE_DIR="$REPO/frontend-mobile"
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# One-time PostgreSQL (#2341 口径): never jobmaster-postgres / dev DB.
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
if ! command -v go >/dev/null 2>&1 && [ -x /usr/local/go/bin/go ]; then
  export PATH="/usr/local/go/bin:$PATH"
fi

# shellcheck disable=SC1091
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

# #3434: fix commit 是不可变 pin，禁止由历史反推（值取自 docs/evidence/3584/ provenance）。
FIX_COMMIT_PIN="a52c9be3ad245482662a7812598663e06ed8141c"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || {
  echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2
  exit 2
}
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT
BODY="$WORK/body"

node22_env() {
  local cand
  for cand in "$HOME"/.nvm/versions/node/v22.*/bin; do
    if [ -x "$cand/node" ]; then export PATH="$cand:$PATH"; return 0; fi
  done
  if command -v node >/dev/null 2>&1 && node -v 2>/dev/null | grep -qE '^v22\.'; then
    return 0
  fi
  echo "MISSING_INFRA: Node 22 not found (nvm v22.* or PATH node v22)" >&2
  return 1
}

ensure_frontend_deps() {
  [ -x "$MOBILE_DIR/node_modules/.bin/vitest" ] && return 0
  local common main
  common="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  main="$(dirname "${common:-/nonexistent}")"
  if [ -d "$main/frontend-mobile/node_modules" ]; then
    ln -s "$main/frontend-mobile/node_modules" "$MOBILE_DIR/node_modules" 2>/dev/null || true
  fi
  [ -x "$MOBILE_DIR/node_modules/.bin/vitest" ]
}

emit() {
  if ! verify_lib_emit "$1=$2" >> "$BODY"; then
    echo "EMIT_FAILED:$1=$2" >&2
  fi
}
info() { printf '# %s\n' "$*" >> "$BODY"; }

tok() { # tok <file> <TOKEN>
  local value
  value="$(grep -hoE "(^|[^A-Za-z0-9_])$2=[0-9-]+" "$1" 2>/dev/null \
    | grep -oE "$2=[0-9-]+" | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:--}"
}

expect() { # expect <TOKEN> <actual> <expected>
  local actual="$2" expected="$3"
  if [ "$actual" = "$expected" ]; then
    printf 'EXPECT:%s=%s OK\n' "$1" "$expected"
    return 0
  fi
  printf 'EXPECT:%s=%s MISMATCH actual=%s expected=%s\n' "$1" "$expected" "$actual" "$expected"
  return 1
}

row_r1() {
  local log="$WORK/r1-go.log" rc failed=0 i token value
  (
    cd "$REPO/backend" || exit 2
    heavy go test ./handlers -run '^TestGetOrder_RefundRecordsSplit_3584$' -count=1 -v
  ) > "$log" 2>&1
  rc=$?
  info "r1 go_test_exit=$rc"
  local tokens=(REFUND_RECORDS_SPLIT_COUNT REFUND_RECORD_CASH_ONLY REFUND_RECORD_WECHAT_AMOUNT \
    REFUND_RECORD_GIFT_AMOUNT REFUND_RECORD_GIFT_METHOD REFUND_RECORD_NO_MIXED_WECHAT \
    REFUND_RECORD_GIFT_ONLY_NO_WECHAT SETTLEMENT_TOTAL_REFUND_CENTS \
    SETTLEMENT_CASH_REFUNDABLE_CENTS SETTLEMENT_GIFT_REFUNDED_CENTS R1_GO_TEST_EXIT)
  local expected=(2 1 500 160 1 1 1 660 500 160 0)
  for ((i = 0; i < ${#tokens[@]}; i++)); do
    token="${tokens[$i]}"
    if [ "$token" = "R1_GO_TEST_EXIT" ]; then
      value="$rc"
    else
      value="$(tok "$log" "$token")"
    fi
    emit "$token" "$value"
    expect "$token" "$value" "${expected[$i]}" || failed=1
  done
  if [ "$rc" != "0" ]; then
    info "r1 failure tail:"
    sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$log" | tail -n 30 | sed 's/^/# /' >> "$BODY" || true
    failed=1
  fi
  return "$failed"
}

row_r2() {
  local log="$WORK/r2-go.log" rc failed=0 i token value
  (
    cd "$REPO/backend" || exit 2
    heavy go test ./handlers -run '^TestCancelOrder_FullGiftPointsRefund_3584$' -count=1 -v
  ) > "$log" 2>&1
  rc=$?
  info "r2 go_test_exit=$rc"
  local tokens=(CANCEL_GIFT_USED_CENTS CANCEL_GIFT_REFUNDED_CENTS CANCEL_BATCH_RESTORED_CENTS \
    CANCEL_SETTLEMENT_ROWS CANCEL_RESPONSE_TOTAL_REFUND_CENTS R2_GO_TEST_EXIT)
  local expected=(300 300 300 0 300 0)
  for ((i = 0; i < ${#tokens[@]}; i++)); do
    token="${tokens[$i]}"
    if [ "$token" = "R2_GO_TEST_EXIT" ]; then
      value="$rc"
    else
      value="$(tok "$log" "$token")"
    fi
    emit "$token" "$value"
    expect "$token" "$value" "${expected[$i]}" || failed=1
  done
  if [ "$rc" != "0" ]; then
    info "r2 failure tail:"
    sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$log" | tail -n 30 | sed 's/^/# /' >> "$BODY" || true
    failed=1
  fi
  return "$failed"
}

row_r3() {
  local log="$WORK/r3-vitest.log" clean="$WORK/r3-vitest.clean.log" rc failed=0 i token value
  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
    return 2
  fi
  (
    cd "$MOBILE_DIR" || exit 2
    node22_env >/dev/null || exit 2
    heavy ./node_modules/.bin/vitest run --config vitest.config.js \
      scripts/page-smoke/order-refund-split-3584.test.jsx
  ) > "$log" 2>&1
  rc=$?
  info "r3 vitest_exit=$rc"
  sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$log" > "$clean"
  local tokens=(H5_CASH_ROW H5_GIFT_ROW H5_TOTAL_ROW H5_TOTAL_REFUND_CENTS H5_REFUND_RECORD_ROWS \
    H5_NO_MIXED_WECHAT WEAPP_CASH_ROW WEAPP_GIFT_ROW WEAPP_TOTAL_ROW WEAPP_TOTAL_REFUND_CENTS \
    WEAPP_REFUND_RECORD_ROWS WEAPP_NO_MIXED_WECHAT R3_VITEST_EXIT)
  local expected=(1 1 1 660 2 1 1 1 1 660 2 1 0)
  for ((i = 0; i < ${#tokens[@]}; i++)); do
    token="${tokens[$i]}"
    if [ "$token" = "R3_VITEST_EXIT" ]; then
      value="$rc"
    else
      value="$(tok "$clean" "$token")"
    fi
    emit "$token" "$value"
    expect "$token" "$value" "${expected[$i]}" || failed=1
  done
  if [ "$rc" != "0" ]; then
    info "r3 failure tail:"
    tail -n 40 "$clean" | sed 's/^/# /' >> "$BODY" || true
    failed=1
  fi
  return "$failed"
}

# --- R4 static docs/source guards -------------------------------------------
API_DOC="docs/spec/api/api.md"
UI_DOC="docs/spec/ui/ui.md"
H5_ORDER="$MOBILE_DIR/src/pages/OrderDetail.jsx"
WEAPP_ORDER="$MOBILE_DIR/src/pages-weapp/order-detail/OrderDetail.jsx"
REFUND_UTIL="$MOBILE_DIR/src/utils/refundDisplay.js"

api_refund_split_ok() {
  grep -Fq '`refund_records` 分账规则（#3584）' "$1" \
    && grep -Fq 'method = "prepaid"' "$1" \
    && grep -Fq 'method = "gift_points"' "$1" \
    && grep -Fq 'id = "<settlement_id>:prepaid"' "$1" \
    && grep -Fq 'id = "<settlement_id>:gift"' "$1" \
    && grep -Fq '零分项不生成行' "$1"
}

api_total_refund_ok() {
  grep -Fq '#3584 订单详情实际退还合计（分）= settlements.cash_refundable（实际现金净退款）+ prepaid_refunded + gift_points_refunded' "$1" \
    && grep -Fq 'settlement.breakdown.total_refund' "$1"
}

api_wechat_cash_only_ok() {
  grep -Fq '`method=wechat_pay` 仅承载实际微信现金退款，不得包含乐币或预付点' "$1" \
    && grep -Fq '仅实际微信现金退款（不得混入乐币/预付点）' "$1" \
    && grep -Fq '乐币退还单列 `method=gift_points`' "$1"
}

api_breakdown_distinction_ok() {
  grep -Fq '**口径区分（#3584）**' "$1" \
    && grep -Fq '归还结算预览/确认接口的 `cash_refundable`/`total_refund` 毛额口径' "$1" \
    && grep -Fq '`settlement.breakdown.total_refund`（v2.3 记账毛额）' "$1" \
    && grep -Fq '不得客户端相加' "$1"
}

ui_refund_split_ok() {
  local n
  n="$(grep -Fc '退款区（#3584）按行分列「现金退款」' "$1" 2>/dev/null || true)"
  [ "${n:-0}" -ge 2 ] || return 1
  grep -Fq '只读后端 `settlement.total_refund` 实际退还合计，禁止前端三项相加' "$1" || return 1
  grep -Fq '只读 `settlement.total_refund` 实际退还合计，禁止前端三项相加' "$1" || return 1
  grep -Fq 'Number(settlement.total_refund) > 0' "$1" || return 1
}

ui_method_labels_ok() {
  local n
  n="$(grep -Fc '现金退款（微信）' "$1" 2>/dev/null || true)"
  [ "${n:-0}" -ge 2 ] || return 1
  grep -Fq 'gift_points' "$1" \
    && grep -Fq 'utils/refundDisplay.js' "$1" \
    && grep -Fq 'formatRefundMethodLabel' "$1" \
    && grep -Fq '空/未知 →「退款」' "$1"
}

old_mixed_total_present() {
  grep -Eq '退款合计（分）[[:space:]]*=[[:space:]]*API cash_refundable（现金退款毛额）\+ 乐币退还面值' "$1" 2>/dev/null \
    || grep -Fq '"total_refund": 0,                  // 退款合计（分）=' "$1" 2>/dev/null
}

src_old_sum_present() {
  grep -Eq 'cash_refundable.*\+.*prepaid_refunded.*\+.*gift_points_refunded|gift_points_refunded.*\+.*prepaid_refunded.*\+.*cash_refundable' "$1" 2>/dev/null
}

src_old_fallback_present() {
  grep -Fq '赠送乐币退还' "$1" 2>/dev/null \
    || grep -Fq "rf.method === 'prepaid' ? '退回预付点' : rf.method === 'cash_withdrawal' ? '退回现金' : '退款'" "$1" 2>/dev/null \
    || grep -Fq "rf.method === 'prepaid' ? '预付点' : rf.method === 'cash_withdrawal' ? '现金' : '微信'" "$1" 2>/dev/null \
    || grep -Fq 'label={`退款 · ' "$1" 2>/dev/null \
    || grep -Fq " ? '微信'" "$1" 2>/dev/null
}

h5_reads_total_refund() {
  grep -Fq 'Number(settlement.total_refund) > 0' "$1" \
    && grep -Fq 'formatCents(Number(settlement.total_refund))' "$1" \
    && grep -Fq "? '已退款' : '无需退款'" "$1"
}

weapp_reads_total_refund() {
  grep -Fq 'Number(order.settlement.total_refund) > 0' "$1" \
    && grep -Fq 'formatCents(Number(order.settlement.total_refund))' "$1" \
    && grep -Fq "? '已退款' : '无需退款'" "$1"
}

refund_util_ok() {
  [ -f "$1" ] || return 1
  grep -Fq "wechat_pay: '现金退款（微信）'" "$1" \
    && grep -Fq "cash_withdrawal: '现金退款'" "$1" \
    && grep -Fq "prepaid: '预付点'" "$1" \
    && grep -Fq "gift_points: '乐币退还'" "$1" \
    && grep -Fq 'export function formatRefundMethodLabel' "$1" \
    && grep -Fq "if (!method) return '退款'" "$1" \
    && grep -Fq "|| '退款'" "$1" \
    && ! grep -Eq 'cash_refundable|gift_points_refunded|reduce\(' "$1"
}

row_r4() {
  local failed=0
  local doc_api_refund_split=0 doc_api_total_refund=0 doc_api_wechat_cash_only=0
  local doc_api_breakdown_distinction=0 doc_ui_refund_split=0 doc_ui_method_labels=0
  local doc_old_mixed_removed=0 src_old_sum_removed=0 src_old_fallback_removed=0
  local src_total_read=0 refund_util=0 static_exit=1 neg=0

  if api_refund_split_ok "$API_DOC"; then doc_api_refund_split=1; fi
  if api_total_refund_ok "$API_DOC"; then doc_api_total_refund=1; fi
  if api_wechat_cash_only_ok "$API_DOC"; then doc_api_wechat_cash_only=1; fi
  if api_breakdown_distinction_ok "$API_DOC"; then doc_api_breakdown_distinction=1; fi
  if ui_refund_split_ok "$UI_DOC"; then doc_ui_refund_split=1; fi
  if ui_method_labels_ok "$UI_DOC"; then doc_ui_method_labels=1; fi
  if ! old_mixed_total_present "$API_DOC" && ! old_mixed_total_present "$UI_DOC"; then doc_old_mixed_removed=1; fi
  if ! src_old_sum_present "$H5_ORDER" && ! src_old_sum_present "$WEAPP_ORDER"; then src_old_sum_removed=1; fi
  if ! src_old_fallback_present "$H5_ORDER" && ! src_old_fallback_present "$WEAPP_ORDER" \
    && grep -Fq 'formatRefundMethodLabel(rf.method)' "$H5_ORDER" \
    && grep -Fq 'formatRefundMethodLabel(rf.method)' "$WEAPP_ORDER"; then
    src_old_fallback_removed=1
  fi
  if h5_reads_total_refund "$H5_ORDER" && weapp_reads_total_refund "$WEAPP_ORDER"; then src_total_read=1; fi
  if refund_util_ok "$REFUND_UTIL"; then refund_util=1; fi

  # Falsifiable negatives: old forms injected into copies must be rejected.
  { cat "$API_DOC"; printf '\n// 退款合计（分）= API cash_refundable（现金退款毛额）+ 乐币退还面值\n'; } > "$WORK/neg-api-3584.md"
  local neg_old_total=0
  if old_mixed_total_present "$WORK/neg-api-3584.md"; then neg_old_total=1; fi

  { cat "$H5_ORDER"; printf '\n// Number(settlement.cash_refundable) + Number(settlement.prepaid_refunded) + Number(settlement.gift_points_refunded)\n'; } > "$WORK/neg-h5-3584.jsx"
  local neg_old_sum=0
  if src_old_sum_present "$WORK/neg-h5-3584.jsx"; then neg_old_sum=1; fi

  { cat "$WEAPP_ORDER"; printf '\n// 赠送乐币退还\n'; } > "$WORK/neg-weapp-3584.jsx"
  local neg_old_fallback=0
  if src_old_fallback_present "$WORK/neg-weapp-3584.jsx"; then neg_old_fallback=1; fi

  grep -v "gift_points: '乐币退还'" "$REFUND_UTIL" > "$WORK/neg-util-3584.js" 2>/dev/null || true
  local neg_util=0
  if ! refund_util_ok "$WORK/neg-util-3584.js"; then neg_util=1; fi

  if [ "$neg_old_total" = "1" ] && [ "$neg_old_sum" = "1" ] && [ "$neg_old_fallback" = "1" ] && [ "$neg_util" = "1" ]; then
    neg=1
  fi

  if [ "$doc_api_refund_split" = "1" ] && [ "$doc_api_total_refund" = "1" ] \
    && [ "$doc_api_wechat_cash_only" = "1" ] && [ "$doc_api_breakdown_distinction" = "1" ] \
    && [ "$doc_ui_refund_split" = "1" ] && [ "$doc_ui_method_labels" = "1" ] \
    && [ "$doc_old_mixed_removed" = "1" ] && [ "$src_old_sum_removed" = "1" ] \
    && [ "$src_old_fallback_removed" = "1" ] && [ "$src_total_read" = "1" ] \
    && [ "$refund_util" = "1" ] && [ "$neg" = "1" ]; then
    static_exit=0
  fi

  info "r4 static_exit=$static_exit neg_checks=$neg"
  emit DOC_API_REFUND_SPLIT "$doc_api_refund_split"
  emit DOC_API_TOTAL_REFUND "$doc_api_total_refund"
  emit DOC_API_WECHAT_CASH_ONLY "$doc_api_wechat_cash_only"
  emit DOC_API_BREAKDOWN_DISTINCTION "$doc_api_breakdown_distinction"
  emit DOC_UI_REFUND_SPLIT "$doc_ui_refund_split"
  emit DOC_UI_METHOD_LABELS "$doc_ui_method_labels"
  emit DOC_OLD_MIXED_TOTAL_REMOVED "$doc_old_mixed_removed"
  emit SRC_OLD_MIXED_SUM_REMOVED "$src_old_sum_removed"
  emit SRC_OLD_WECHAT_FALLBACK_REMOVED "$src_old_fallback_removed"
  emit SRC_SETTLEMENT_TOTAL_REFUND_READ "$src_total_read"
  emit REFUND_DISPLAY_UTIL "$refund_util"
  emit R4_STATIC_EXIT "$static_exit"

  expect DOC_API_REFUND_SPLIT "$doc_api_refund_split" 1 || failed=1
  expect DOC_API_TOTAL_REFUND "$doc_api_total_refund" 1 || failed=1
  expect DOC_API_WECHAT_CASH_ONLY "$doc_api_wechat_cash_only" 1 || failed=1
  expect DOC_API_BREAKDOWN_DISTINCTION "$doc_api_breakdown_distinction" 1 || failed=1
  expect DOC_UI_REFUND_SPLIT "$doc_ui_refund_split" 1 || failed=1
  expect DOC_UI_METHOD_LABELS "$doc_ui_method_labels" 1 || failed=1
  expect DOC_OLD_MIXED_TOTAL_REMOVED "$doc_old_mixed_removed" 1 || failed=1
  expect SRC_OLD_MIXED_SUM_REMOVED "$src_old_sum_removed" 1 || failed=1
  expect SRC_OLD_WECHAT_FALLBACK_REMOVED "$src_old_fallback_removed" 1 || failed=1
  expect SRC_SETTLEMENT_TOTAL_REFUND_READ "$src_total_read" 1 || failed=1
  expect REFUND_DISPLAY_UTIL "$refund_util" 1 || failed=1
  expect R4_STATIC_EXIT "$static_exit" 0 || failed=1
  return "$failed"
}

row_r5() {
  local failed=0 go_build_rc=0 backend_rc=0 eslint_rc=0 eslint_undef='-'
  local vitest_rc=0 h5_rc=0 weapp_rc=0 raw_count='-'
  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
    return 2
  fi

  # 1) go build ./...
  (
    cd "$REPO/backend" || exit 2
    heavy go build ./...
  ) > "$WORK/r5-go-build.log" 2>&1
  go_build_rc=$?
  info "r5 go_build_exit=$go_build_rc"

  # 2) backend targeted regression
  (
    cd "$REPO/backend" || exit 2
    heavy go test ./handlers -run '^(TestGetOrder_RefundRecords_OnlyNonZero|TestGetOrder_PaymentRecordsCentsContract|TestGetOrder_RefundRecordsSplit_3584|TestCancelOrder_FullGiftPointsRefund_3584)$' -count=1
  ) > "$WORK/r5-go-test.log" 2>&1
  backend_rc=$?
  info "r5 backend_regression_exit=$backend_rc"

  # 3) mobile changed-file ESLint (no-undef=0)
  local eslint_json="$WORK/r5-eslint.json"
  (
    cd "$MOBILE_DIR" || exit 2
    node22_env >/dev/null || exit 2
    heavy ./node_modules/.bin/eslint src/utils/refundDisplay.js src/pages/OrderDetail.jsx \
      src/pages-weapp/order-detail/OrderDetail.jsx -f json
  ) > "$eslint_json" 2> "$WORK/r5-eslint.err"
  eslint_rc=$?
  eslint_undef="$(python3 - "$eslint_json" 2>/dev/null <<'PY' || echo '-'
import json
import sys

try:
    with open(sys.argv[1], encoding='utf-8') as handle:
        data = json.load(handle)
except Exception:
    print('-')
    raise SystemExit(0)
count = sum(1 for entry in data for message in entry.get('messages', [])
            if message.get('ruleId') == 'no-undef')
print(count)
PY
)"
  info "r5 eslint_exit=$eslint_rc no_undef=$eslint_undef"

  # 4) targeted vitest regression (new + 3 existing)
  (
    cd "$MOBILE_DIR" || exit 2
    node22_env >/dev/null || exit 2
    heavy ./node_modules/.bin/vitest run --config vitest.config.js \
      scripts/page-smoke/order-refund-split-3584.test.jsx \
      scripts/page-smoke/agreement-download-3427.test.jsx \
      scripts/page-smoke/agreement-download-weapp-3427.test.jsx \
      scripts/page-smoke/verify-warning-bar-pending-3105.test.jsx
  ) > "$WORK/r5-vitest.log" 2>&1
  vitest_rc=$?
  info "r5 vitest_exit=$vitest_rc"

  # 5) fresh build:h5
  (
    cd "$MOBILE_DIR" || exit 2
    node22_env >/dev/null || exit 2
    heavy npm run build:h5
  ) > "$WORK/r5-h5-build.log" 2>&1
  h5_rc=$?
  info "r5 h5_build_exit=$h5_rc"

  # 6) fresh build:weapp + wxml native HTML probe
  (
    cd "$MOBILE_DIR" || exit 2
    node22_env >/dev/null || exit 2
    heavy npm run build:weapp
  ) > "$WORK/r5-weapp-build.log" 2>&1
  weapp_rc=$?
  if [ -d "$MOBILE_DIR/dist-weapp" ]; then
    raw_count="$(find "$MOBILE_DIR/dist-weapp" -type f -name '*.wxml' ! -name 'base.wxml' \
      -exec grep -lE '<(div|span|img|button|input|textarea|p|select|a)\b' {} + 2>/dev/null \
      | wc -l | tr -d ' ')"
    [ -n "$raw_count" ] || raw_count=0
  fi
  info "r5 weapp_build_exit=$weapp_rc raw_html_files=$raw_count"

  local r5_exit=0
  if [ "$go_build_rc" != "0" ] || [ "$backend_rc" != "0" ] \
    || [ "$eslint_rc" != "0" ] || [ "$eslint_undef" != "0" ] \
    || [ "$vitest_rc" != "0" ] || [ "$h5_rc" != "0" ] \
    || [ "$weapp_rc" != "0" ] || [ "$raw_count" != "0" ]; then
    r5_exit=1
  fi

  info "r5_exit=$r5_exit"
  emit GO_BUILD_EXIT "$go_build_rc"
  emit BACKEND_TARGETED_REGRESSION_EXIT "$backend_rc"
  emit MOBILE_ESLINT_EXIT "$eslint_rc"
  emit MOBILE_ESLINT_UNDEF "$eslint_undef"
  emit MOBILE_H5_BUILD_EXIT "$h5_rc"
  emit MOBILE_WEAPP_BUILD_EXIT "$weapp_rc"
  emit WEAPP_RAW_HTML_COUNT "$raw_count"
  emit MOBILE_REGRESSION_VITEST_EXIT "$vitest_rc"
  emit R5_EXIT "$r5_exit"

  expect GO_BUILD_EXIT "$go_build_rc" 0 || failed=1
  expect BACKEND_TARGETED_REGRESSION_EXIT "$backend_rc" 0 || failed=1
  expect MOBILE_ESLINT_EXIT "$eslint_rc" 0 || failed=1
  expect MOBILE_ESLINT_UNDEF "$eslint_undef" 0 || failed=1
  expect MOBILE_H5_BUILD_EXIT "$h5_rc" 0 || failed=1
  expect MOBILE_WEAPP_BUILD_EXIT "$weapp_rc" 0 || failed=1
  expect WEAPP_RAW_HTML_COUNT "$raw_count" 0 || failed=1
  expect MOBILE_REGRESSION_VITEST_EXIT "$vitest_rc" 0 || failed=1
  expect R5_EXIT "$r5_exit" 0 || failed=1
  return "$failed"
}

declare -A ROW_RC=()
declare -A ARTIFACTS=()

for row in "${ROWS[@]}"; do
  case "$row" in
    r1) artifact="$OUT_DIR/R1-refund-records-split.txt" ;;
    r2) artifact="$OUT_DIR/R2-cancel-full-refund.txt" ;;
    r3) artifact="$OUT_DIR/R3-mobile-refund-display.txt" ;;
    r4) artifact="$OUT_DIR/R4-docs-source-static.txt" ;;
    r5) artifact="$OUT_DIR/R5-build-lint-regression.txt" ;;
    *) echo "ERROR: unknown row $row" >&2; exit 2 ;;
  esac
  ARTIFACTS["$row"]="$artifact"
  : > "$BODY"
  case "$row" in
    r1) row_r1 ;;
    r2) row_r2 ;;
    r3) row_r3 ;;
    r4) row_r4 ;;
    r5) row_r5 ;;
  esac
  rc=$?
  ROW_RC["$row"]=$rc
  {
    verify_lib_provenance "$ISSUE"
    cat "$BODY"
  } > "$artifact"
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
  printf '%s\n' "$FINISH_OUT"
  printf 'ARTIFACT:%s\n' "$artifact"
  if [ "${ROW_RC[$row]}" -ne 0 ] || [ "$FINISH_RC" -ne 0 ]; then rc_all=1; fi
done

exit "$rc_all"
