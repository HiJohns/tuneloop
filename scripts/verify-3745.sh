#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3745.sh — evidence runner for #3745
#   同步 UI 规格文档（四段式分账展示 / 文案颜色 / 状态契约）
#
# 用法：bash scripts/verify-3745.sh <r1|r2|r3|all> [row ...]
#   r1  docs/evidence/3745/R1-canonical-ui-contract.txt
#       §1.8 文案颜色语义 + §2.14a 四段式分账展示契约静态断言 + 禁词负例
#   r2  docs/evidence/3745/R2-page-sections-supersede.txt
#       六处页面章节同步 + 旧口径 supersede + 无关章节/文件范围守卫 + 负例
#   r3  docs/evidence/3745/R3-cases-en-sync.txt
#       cases 展示契约追加 + 算法 fenced 块不变 + EN mirror + 负例
#   all 顺序生成 r1..r3 并统一对账回写 RESULT 行
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 RESULT: PASS|FAIL
#     （verify_lib_finish 对账；token 唯一源 = docs/evidence/3745/plan.md）。
#   * 纯文档静态断言，无 Node / 构建 / 浏览器依赖。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r1|r2|r3) ROWS+=("$1"); shift ;;
    all) ROWS+=(r1 r2 r3); shift ;;
    *)
      echo "usage: bash scripts/verify-3745.sh <r1|r2|r3|all> [row ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3745.sh <r1|r2|r3|all> [row ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3745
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

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="HEAD"
fi
export FIX_REF

BASE_REF="${BASE_REF:-origin/develop}"
BASE_SHA="$(git merge-base HEAD "$BASE_REF" 2>/dev/null)"
if [ -z "$BASE_SHA" ]; then
  echo "ERROR: cannot resolve merge-base with $BASE_REF" >&2
  exit 2
fi

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT
[ -d "$WORK" ] || { echo "ERROR: work dir missing" >&2; exit 2; }

PROV="$(verify_lib_provenance "$ISSUE")" || { echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2; exit 2; }

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1=$2" >&2; }
info() { printf '# %s\n' "$*"; }

expect() { # expect <TOKEN> <actual> <expected>
  if [ "$2" = "$3" ]; then
    info "CHECK:$1=OK"
    return 0
  fi
  echo "CHECK:$1=MISMATCH actual=$2 expected=$3"
  return 1
}

has_all() { # has_all <file> <needle...>
  local file="$1"; shift
  local needle
  for needle in "$@"; do
    if ! grep -Fq -- "$needle" "$file"; then
      info "MISS:$file: $needle"
      return 1
    fi
  done
  return 0
}

ui_section() { # ui_section <file> <heading>
  awk -v h="$2" '
    index($0, h) == 1 { insec = 1; print; next }
    insec && /^### / { exit }
    insec && /^## / { exit }
    insec { print }
  ' "$1"
}

h2_section() { # h2_section <file> <heading>
  awk -v h="$2" '
    index($0, h) == 1 { insec = 1; print; next }
    insec && /^## / { exit }
    insec { print }
  ' "$1"
}

h3_section() { # h3_section <file> <heading>
  awk -v h="$2" '
    index($0, h) == 1 { insec = 1; print; next }
    insec && /^### / { exit }
    insec && /^## / { exit }
    insec { print }
  ' "$1"
}

# forbidden_ui_count <file> — lines containing 「乐币账户」/「现金账户」 without
# an explicit prohibition marker (不得/禁止/禁用).
forbidden_ui_count() {
  awk '
    /乐币账户|现金账户/ {
      if ($0 !~ /不得|禁止|禁用/) n++
    }
    END { print n + 0 }
  ' "$1"
}

# legacy_ui_unmarked_count <file> — legacy display terms on lines lacking a
# supersede/prohibition marker (R2 rule).
legacy_ui_unmarked_count() {
  awk '
    /退款合计|net_block|total_refund|待退租金|押金退款中|乐币账户|现金账户|应退款/ {
      if ($0 !~ /superseded|已废弃|deprecated|取代|禁止|不得|禁用/) n++
    }
    END { print n + 0 }
  ' "$1"
}

# legacy_cases_unmarked_count <file...> — lines containing 「退款合计」 without
# a supersede/prohibition marker (R3 rule).
legacy_cases_unmarked_count() {
  awk '
    /退款合计/ {
      if ($0 !~ /superseded|已废弃|deprecated|禁止|不得|取代/) n++
    }
    END { print n + 0 }
  ' "$@"
}

# fences_only <file> — print all fenced code blocks including fence delimiters.
fences_only() {
  awk '
    /^```/ { infence = !infence; print; next }
    infence { print }
  ' "$1"
}

fences_equal() { # fences_equal <base-file> <current-file>
  local b c
  b="$(fences_only "$1" | sha256sum | awk '{print $1}')"
  c="$(fences_only "$2" | sha256sum | awk '{print $1}')"
  [ "$b" = "$c" ]
}

# headings_preserved <base-file> <current-file> — every `## ` heading in base
# still exists verbatim in current.
headings_preserved() {
  local h
  while IFS= read -r h; do
    [ -n "$h" ] || continue
    grep -Fqx -- "$h" "$2" || return 1
  done < <(grep '^## ' "$1" || true)
  return 0
}

artifact_for() {
  case "$1" in
    r1) printf '%s\n' "$OUT_DIR/R1-canonical-ui-contract.txt" ;;
    r2) printf '%s\n' "$OUT_DIR/R2-page-sections-supersede.txt" ;;
    r3) printf '%s\n' "$OUT_DIR/R3-cases-en-sync.txt" ;;
  esac
}

run_r1() {
  local failed=0 ui="docs/spec/ui/ui.md"
  local s18="$WORK/r1-18.txt" s214a="$WORK/r1-214a.txt"
  ui_section "$ui" '### 1.8 结算展示文案与颜色语义（#3711）' > "$s18"
  ui_section "$ui" '### 2.14a 结算四段式分账展示契约（#3709 / #3710 / #3711）' > "$s214a"

  local canonical=0
  if [ -s "$s18" ] && [ -s "$s214a" ] && \
     grep -Fq '### 1.8 结算展示文案与颜色语义（#3711）' "$ui" && \
     grep -Fq '### 2.14a 结算四段式分账展示契约（#3709 / #3710 / #3711）' "$ui"; then
    local l17 l18 l2 l214a l214b l215
    l17="$(grep -nF '### 1.7 展示名口径（个人昵称 / 组织昵称 / 个人姓名，#3299）' "$ui" | head -n 1 | cut -d: -f1)"
    l18="$(grep -nF '### 1.8 结算展示文案与颜色语义（#3711）' "$ui" | head -n 1 | cut -d: -f1)"
    l2="$(grep -nF '## 二、用户端（微信小程序）' "$ui" | head -n 1 | cut -d: -f1)"
    l214a="$(grep -nF '### 2.14a 结算四段式分账展示契约（#3709 / #3710 / #3711）' "$ui" | head -n 1 | cut -d: -f1)"
    l214b="$(grep -nF '### 2.14b 移动端消息详情结算展示（#3711）' "$ui" | head -n 1 | cut -d: -f1)"
    l215="$(grep -nF '### 2.15 电子合同 (LeaseContract)' "$ui" | head -n 1 | cut -d: -f1)"
    if [ -n "$l17" ] && [ -n "$l18" ] && [ -n "$l2" ] && [ -n "$l214a" ] && [ -n "$l214b" ] && [ -n "$l215" ] && \
       [ "$l17" -lt "$l18" ] && [ "$l18" -lt "$l2" ] && [ "$l214a" -lt "$l214b" ] && [ "$l214b" -lt "$l215" ]; then
      canonical=1
    fi
  fi
  emit UI_CANONICAL_CONTRACT_OK "$canonical"
  expect UI_CANONICAL_CONTRACT_OK "$canonical" 1 || failed=1

  local four=0
  if has_all "$s214a" '实付部分 → 实际应付部分 → 分账结算（乐币明细 → 现金明细） → 结算状态与操作' \
        '**实付部分**' '**实际应付部分**' '**分账结算**' '**乐币明细**' '**现金明细**' '**结算状态与操作**' && \
     has_all "$s18" '「乐币明细」「现金明细」'; then
    four=1
  fi
  emit UI_FOUR_SECTIONS_OK "$four"
  expect UI_FOUR_SECTIONS_OK "$four" 1 || failed=1

  local fields=0
  if has_all "$s214a" 'fee_detail.paid_block' 'fee_detail.payable_block' 'fee_detail.points_account' 'fee_detail.cash_account' 'fee_detail.payable_account' \
        'settlement.refund_status' 'settlement.refund_method' 'settlement.payable_shortfall' 'settlement.breakdown.prepaid_points_used_cents' \
        'payment_records' 'refund_records' 'GET /api/user/settlements/:id/calculate' '/pay/api' 'ref.damage' \
        'payable_account.payable_total_cents' 'payable_block.subtotal' \
        'points_account.used_points' 'points_account.consumed_points' 'points_account.refund_points' \
        'points_account.used_cents' 'points_account.consumed_cents' 'points_account.refund_cents' \
        'cash_account.cash_paid_collected_cents' 'cash_account.cash_refundable_cents' 'cash_account.cash_shortfall_cents' 'cash_account.net_cash_cents' 'cash_account.net_cash_direction' \
        'payable_account.overdue_fee_cents' 'payable_account.shipping_fee_cents' 'payable_account.damage_fee_cents' 'payable_block.damage_fee.amount'; then
    fields=1
  fi
  emit UI_FIELD_SOURCES_OK "$fields"
  expect UI_FIELD_SOURCES_OK "$fields" 1 || failed=1

  local copy=0
  if has_all "$s18" '乐币明细' '现金明细' '不得使用「乐币账户」「现金账户」' '损坏赔偿' '不写「仅」字' \
        '消耗 1 点（面值 ¥1.00）' '退还乐币 9 点（面值 ¥9.00）' '使用乐币' '本单消耗' '退还乐币' \
        '#000000' '#71717a' '#16a34a' '#ef4444' '#2563eb' '#f59e0b' \
        '退款合计' '净额' '应退 ¥7' '应退款 ¥9' && \
     has_all "$s214a" '损坏赔偿' '支付构成' '乐币消耗 X 点（面值 ¥Y）' '现金实付 ¥Z' '现金应付 ¥Z' '无需现金退补' '其中：逾期费' '其中：物流费' '其中：损坏赔偿'; then
    copy=1
  fi
  emit UI_COPY_COLOR_OK "$copy"
  expect UI_COPY_COLOR_OK "$copy" 1 || failed=1

  local status=0
  if has_all "$s214a" 'refund_status' 'pending' 'refunding' 'completed' 'failed' \
        '退款处理中' '退款失败' '已退款' '已完成' '待补缴' '结算处理中' 'deposit_refunding' \
        'payable_shortfall > 0' '去补缴' '待顾客补缴' '员工退款按钮不得因待补缴而禁用' '顾客已补缴 ¥X' \
        '押金退款中' 'superseded'; then
    status=1
  fi
  emit UI_STATUS_OPS_OK "$status"
  expect UI_STATUS_OPS_OK "$status" 1 || failed=1

  local channel=0
  if has_all "$s214a" '现金退款' '乐币退还' '其他' 'wechat_pay' '现金退款（微信）' 'cash_withdrawal' 'gift_points' 'prepaid' '预付点' 'fail-safe' '退款 · 微信' '退款合计' '净支出' '净额'; then
    channel=1
  fi
  emit UI_CHANNEL_GROUPING_OK "$channel"
  expect UI_CHANNEL_GROUPING_OK "$channel" 1 || failed=1

  local readonly=0
  if has_all "$s214a" '前端不做任何金额合计、差额、方向推算' 'net_cash_direction' 'refund|shortfall|none' 'net_block' 'deprecated' 'superseded' 'total_refund' 'fee_items' 'discounted_due' '*_gross_cents' '不标「预估」' '互不阻塞'; then
    readonly=1
  fi
  emit UI_READONLY_FINALITY_OK "$readonly"
  expect UI_READONLY_FINALITY_OK "$readonly" 1 || failed=1

  local coverage=0
  if has_all "$s214a" 'OrderDetail.jsx' 'pages-weapp/order-detail/OrderDetail.jsx' 'Payment.jsx' 'pages-weapp/payment/Payment.jsx' 'ReturnSettlement.jsx' 'MessageDetail.jsx' 'StaffOrderDetail' 'frontend-pc/src/pages/OrderDetail.jsx' 'damage' 'payment_shortfall' 'appeal' 'refund' && \
     has_all "$ui" '### 2.14b 移动端消息详情结算展示（#3711）' '### 1.8 结算展示文案与颜色语义（#3711）'; then
    coverage=1
  fi
  emit UI_PAGE_COVERAGE_OK "$coverage"
  expect UI_PAGE_COVERAGE_OK "$coverage" 1 || failed=1

  local forbidden
  forbidden="$(forbidden_ui_count "$ui")"
  emit UI_FORBIDDEN_TERMS_FOUND "$forbidden"
  expect UI_FORBIDDEN_TERMS_FOUND "$forbidden" 0 || failed=1

  printf '乐币账户与现金账户展示\n' > "$WORK/r1-neg-forbidden.txt"
  local neg_forbidden
  neg_forbidden="$(forbidden_ui_count "$WORK/r1-neg-forbidden.txt")"
  local neg_detected=0
  [ "$neg_forbidden" -gt 0 ] && neg_detected=1
  emit UI_NEG_FORBIDDEN_DETECTED "$neg_detected"
  expect UI_NEG_FORBIDDEN_DETECTED "$neg_detected" 1 || failed=1

  return "$failed"
}

run_r2() {
  local failed=0 ui="docs/spec/ui/ui.md"
  local s211 s214 s218 s214b s312 s333
  s211="$WORK/r2-211.txt"; s214="$WORK/r2-214.txt"; s218="$WORK/r2-218.txt"
  s214b="$WORK/r2-214b.txt"; s312="$WORK/r2-312.txt"; s333="$WORK/r2-333.txt"
  ui_section "$ui" '### 2.11 用户订单详情 (Customer Order Detail)' > "$s211"
  ui_section "$ui" '### 2.14 订单支付 (OrderPayment)' > "$s214"
  ui_section "$ui" '### 2.18 移动端归还结算页 (`/return-settlement/:orderId`)' > "$s218"
  ui_section "$ui" '### 2.14b 移动端消息详情结算展示（#3711）' > "$s214b"
  ui_section "$ui" '### 3.12 库管工作台 / 员工订单管理 (Staff Order Management)' > "$s312"
  ui_section "$ui" '### 3.33 PC 订单详情（订单管理 → 详情，#3515）' > "$s333"

  local p211=0
  if [ -s "$s211" ] && has_all "$s211" '§2.14a' '四段式' '结算处理中' 'cash_account.net_cash_direction' '现金退款' '乐币退还' '其他' '退款合计' '禁止' 'deposit_refunding'; then
    p211=1
  fi
  emit PAGE_ORDER_DETAIL_OK "$p211"
  expect PAGE_ORDER_DETAIL_OK "$p211" 1 || failed=1

  local p214=0
  if [ -s "$s214" ] && has_all "$s214" '§2.14a' 'damage' 'payment_shortfall' 'appeal' 'refund' 'net_cash_direction' '乐币消耗' '退还乐币' '损坏赔偿' '应退 ¥7' '应退款 ¥9' '不得' 'Taro' '§1.8'; then
    p214=1
  fi
  emit PAGE_PAYMENT_OK "$p214"
  expect PAGE_PAYMENT_OK "$p214" 1 || failed=1

  local p218=0
  if [ -s "$s218" ] && has_all "$s218" '§2.14a' 'GET /api/user/settlements/:id/calculate' 'points_account' 'cash_account' 'payable_account' 'net_cash_direction' '损坏赔偿' '乐币' '预估' '退款合计' 'superseded'; then
    p218=1
  fi
  emit PAGE_RETURN_SETTLEMENT_OK "$p218"
  expect PAGE_RETURN_SETTLEMENT_OK "$p218" 1 || failed=1

  local p214b=0
  if [ -s "$s214b" ] && has_all "$s214b" 'MessageDetail.jsx' 'ref.damage' 'points_refund' 'points_refund_cents' 'net_cash_direction' 'payment_required' 'payment_type' 'deposit_refunding' '结算处理中' 'refunding' '退款处理中' 'failed' '退款失败' '§1.8' '§2.14a' '不写「仅」字'; then
    p214b=1
  fi
  emit PAGE_MESSAGE_DETAIL_OK "$p214b"
  expect PAGE_MESSAGE_DETAIL_OK "$p214b" 1 || failed=1

  local p312=0
  if [ -s "$s312" ] && has_all "$s312" '§2.14a' '四段式' '待顾客补缴' '顾客已补缴 ¥X' '不得因待补缴而禁用' 'deposit_refunding' '结算处理中' '退款合计' 'superseded' '现金退款' '乐币退还' '其他' '已完成'; then
    p312=1
  fi
  emit PAGE_STAFF_ORDER_DETAIL_OK "$p312"
  expect PAGE_STAFF_ORDER_DETAIL_OK "$p312" 1 || failed=1

  local p333=0
  if [ -s "$s333" ] && has_all "$s333" '§2.14a' 'paid_block' 'payable_block' 'points_account' 'cash_account' 'payable_account' 'net_cash_direction' '待顾客补缴' '顾客已补缴 ¥X' 'deposit_refunding' '结算处理中' '现金退款' '乐币退还' '其他' '退款合计' 'superseded' '#3515' '#3516'; then
    p333=1
  fi
  emit PAGE_PC_ORDER_DETAIL_OK "$p333"
  expect PAGE_PC_ORDER_DETAIL_OK "$p333" 1 || failed=1

  local unmarked ui_marked=0
  unmarked="$(legacy_ui_unmarked_count "$ui")"
  [ "$unmarked" = "0" ] && ui_marked=1
  emit LEGACY_UI_TERMS_MARKED "$ui_marked"
  expect LEGACY_UI_TERMS_MARKED "$ui_marked" 1 || failed=1

  local unchanged=1 l h b t
  git show "$BASE_SHA:docs/spec/ui/ui.md" > "$WORK/r2-ui-base.md" 2>/dev/null || { echo "ERROR: cannot read base ui.md" >&2; return 2; }
  for h in '### 1.5 路径与交互原则（员工端通用）' '### 2.15 电子合同 (LeaseContract)' '### 3.1 技术栈'; do
    ui_section "$WORK/r2-ui-base.md" "$h" > "$WORK/r2-base-sec.txt"
    ui_section "$ui" "$h" > "$WORK/r2-cur-sec.txt"
    b="$(sha256sum "$WORK/r2-base-sec.txt" | awk '{print $1}')"
    t="$(sha256sum "$WORK/r2-cur-sec.txt" | awk '{print $1}')"
    if [ ! -s "$WORK/r2-base-sec.txt" ] || [ "$b" != "$t" ]; then
      info "UNRELATED_SECTION_CHANGED:$h"
      unchanged=0
    fi
  done
  emit UNRELATED_SECTIONS_UNCHANGED "$unchanged"
  expect UNRELATED_SECTIONS_UNCHANGED "$unchanged" 1 || failed=1

  local scope_ok=1 f
  {
    git diff --name-only "$BASE_SHA" --
    git ls-files --others --exclude-standard -- docs scripts docs/evidence/3745
  } | sort -u > "$WORK/r2-changed.txt"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    case "$f" in
      docs/spec/ui/ui.md|docs/en/ui.md|docs/cases/settlement-refund-spec-v2.md|docs/cases/settlement-accounting-rules.md|scripts/verify-3745.sh) ;;
      docs/evidence/3745/*) ;;
      *) info "SCOPE_VIOLATION:$f"; scope_ok=0 ;;
    esac
  done < "$WORK/r2-changed.txt"
  emit SCOPE_FILES_ONLY "$scope_ok"
  expect SCOPE_FILES_ONLY "$scope_ok" 1 || failed=1

  printf -- '- 退款合计 ¥100 仍作为活跃展示\n' > "$WORK/r2-neg-legacy.txt"
  local neg_unmarked neg_detected=0
  neg_unmarked="$(legacy_ui_unmarked_count "$WORK/r2-neg-legacy.txt")"
  [ "$neg_unmarked" -gt 0 ] && neg_detected=1
  emit R2_NEG_LEGACY_DETECTED "$neg_detected"
  expect R2_NEG_LEGACY_DETECTED "$neg_detected" 1 || failed=1

  return "$failed"
}

run_r3() {
  local failed=0
  local refund="docs/cases/settlement-refund-spec-v2.md"
  local acct="docs/cases/settlement-accounting-rules.md"
  local en="docs/en/ui.md"

  git show "$BASE_SHA:$refund" > "$WORK/r3-refund-base.md" 2>/dev/null || { echo "ERROR: cannot read base refund spec" >&2; return 2; }
  git show "$BASE_SHA:$acct" > "$WORK/r3-acct-base.md" 2>/dev/null || { echo "ERROR: cannot read base accounting rules" >&2; return 2; }

  h2_section "$refund" '## 17. 前端展示契约（#3711 / #3745）' > "$WORK/r3-sec17.txt"
  local refund_ok=0
  if [ -s "$WORK/r3-sec17.txt" ] && has_all "$WORK/r3-sec17.txt" '不改变 §0–§16' '四段式' '实付部分' '实际应付部分' '分账结算' '乐币明细' '现金明细' '结算状态与操作' 'docs/spec/ui/ui.md' '§1.8' '§2.14a' 'net_cash_direction' 'payable_shortfall > 0' 'completed' 'refund_status' 'deposit_refunding' '结算处理中' '顾客已补缴 ¥X' '损坏赔偿' '现金退款' '乐币退还' '其他' 'wechat_pay' 'cash_withdrawal' 'gift_points' 'prepaid' '退款 · 微信' '退款合计' '预估' 'superseded'; then
    refund_ok=1
  fi
  emit DISPLAY_REFUND_SPEC_OK "$refund_ok"
  expect DISPLAY_REFUND_SPEC_OK "$refund_ok" 1 || failed=1

  h3_section "$acct" '### 10.9 前端展示契约（#3711 / #3745）' > "$WORK/r3-sec109.txt"
  local acct_ok=0
  if [ -s "$WORK/r3-sec109.txt" ] && has_all "$WORK/r3-sec109.txt" '不改变 §10.2 / §10.3' 'docs/spec/ui/ui.md' '§1.8' '§2.14a' '四段式' '实付部分' '实际应付部分' '分账结算' '乐币明细' '现金明细' '结算状态与操作' 'net_cash_direction' 'payable_shortfall > 0' 'completed' 'refund_status' 'deposit_refunding' '结算处理中' '顾客已补缴 ¥X' '损坏赔偿' '现金退款' '乐币退还' '其他' 'wechat_pay' 'cash_withdrawal' 'gift_points' 'prepaid' '退款 · 微信' '退款合计' '预估' 'superseded'; then
    acct_ok=1
  fi
  emit DISPLAY_ACCOUNTING_RULES_OK "$acct_ok"
  expect DISPLAY_ACCOUNTING_RULES_OK "$acct_ok" 1 || failed=1

  local alg_ok=1
  if ! fences_equal "$WORK/r3-refund-base.md" "$refund"; then
    info "ALGORITHM_FENCES_CHANGED:$refund"
    alg_ok=0
  fi
  if ! fences_equal "$WORK/r3-acct-base.md" "$acct"; then
    info "ALGORITHM_FENCES_CHANGED:$acct"
    alg_ok=0
  fi
  if ! headings_preserved "$WORK/r3-refund-base.md" "$refund"; then
    info "HEADINGS_LOST:$refund"
    alg_ok=0
  fi
  if ! headings_preserved "$WORK/r3-acct-base.md" "$acct"; then
    info "HEADINGS_LOST:$acct"
    alg_ok=0
  fi
  emit ALGORITHM_FENCES_UNCHANGED "$alg_ok"
  expect ALGORITHM_FENCES_UNCHANGED "$alg_ok" 1 || failed=1

  local en_ok=0
  if has_all "$en" '## Settlement display contract (#3711 / #3745)' \
        'Paid section' 'Actual payable section' 'Split settlement' 'Points details' 'Cash details' 'Settlement status and actions' \
        '#000000' '#71717a' '#16a34a' '#ef4444' '#2563eb' '#f59e0b' \
        'net_cash_direction' 'payable_shortfall > 0' 'completed' '顾客已补缴 ¥X' \
        'refund_status' 'deposit_refunding' '结算处理中' '已完成' \
        '现金退款' '乐币退还' '其他' 'wechat_pay' 'cash_withdrawal' 'gift_points' 'prepaid' \
        '退款 · 微信' '预估' 'OrderDetail.jsx' 'Payment.jsx' 'ReturnSettlement.jsx' 'MessageDetail.jsx' \
        'frontend-pc/src/pages/OrderDetail.jsx' '损坏赔偿' '仅' 'superseded' && \
     grep -Fqi 'four-section' "$en" && \
     grep -Fq 'never appear together' "$en"; then
    en_ok=1
  fi
  emit EN_MIRROR_SYNCED "$en_ok"
  expect EN_MIRROR_SYNCED "$en_ok" 1 || failed=1

  local unmarked cases_marked=0
  unmarked="$(legacy_cases_unmarked_count "$refund" "$acct")"
  [ "$unmarked" = "0" ] && cases_marked=1
  emit LEGACY_CASES_TERMS_MARKED "$cases_marked"
  expect LEGACY_CASES_TERMS_MARKED "$cases_marked" 1 || failed=1

  # Deterministically mutate one character inside a fenced block.
  awk '
    /^```/ { infence = !infence; print; next }
    infence && !done { sub(/./, "X"); done = 1 }
    { print }
  ' "$WORK/r3-refund-base.md" > "$WORK/r3-neg-mut.md"
  local mut_detected=0
  if ! fences_equal "$WORK/r3-refund-base.md" "$WORK/r3-neg-mut.md"; then
    mut_detected=1
  fi
  emit R3_NEG_ALGORITHM_MUTATION "$mut_detected"
  expect R3_NEG_ALGORITHM_MUTATION "$mut_detected" 1 || failed=1

  printf -- '- 退款合计：¥10\n' > "$WORK/r3-neg-legacy.txt"
  local neg_unmarked neg_detected=0
  neg_unmarked="$(legacy_cases_unmarked_count "$WORK/r3-neg-legacy.txt")"
  [ "$neg_unmarked" -gt 0 ] && neg_detected=1
  emit R3_NEG_LEGACY_CASES "$neg_detected"
  expect R3_NEG_LEGACY_CASES "$neg_detected" 1 || failed=1

  return "$failed"
}

run_row() { # run_row <row> ; writes body (without provenance) to stdout
  local row="$1"
  case "$row" in
    r1) run_r1 ;;
    r2) run_r2 ;;
    r3) run_r3 ;;
    *) echo "ERROR: unknown row $row" >&2; return 2 ;;
  esac
}

strip_finish_lines() {
  grep -vE '^(MISS:|VALUE_MISMATCH:|BAD_ARTIFACT:|PROVENANCE_MISSING:|NO_TOKENS:|TOKEN_DUPLICATE:|INCONSISTENT_GRANULARITY:|MANUAL_ROW:|VERIFY_HIT=|VERIFY_MISS=|VERIFY_MISMATCH=|VERIFY_MANUAL=|VERIFY: |RESULT: )' "$1" || true
}

all_artifacts_exist() {
  local m
  for m in r1 r2 r3; do
    [ -s "$(artifact_for "$m")" ] || return 1
  done
  return 0
}

finalize() {
  local m target tmp rc=0 out row_ok
  for m in r1 r2 r3; do
    target="$(artifact_for "$m")"
    [ -s "$target" ] || { echo "MISSING_ARTIFACT:$target" >&2; rc=1; continue; }
    row_ok="$(cat "$WORK/status-$m" 2>/dev/null || echo 1)"
    tmp="$WORK/fin-$m.txt"
    strip_finish_lines "$target" > "$tmp"
    if out="$(verify_lib_finish "$ISSUE" 2>&1)"; then
      printf '%s\n' "$out" | grep -v '^RESULT: ' >> "$tmp"
      if [ "$row_ok" = "0" ]; then
        printf 'RESULT: PASS\n' >> "$tmp"
      else
        printf 'RESULT: FAIL\n' >> "$tmp"
        rc=1
      fi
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
  printf '%s\n' "$row_rc" > "$WORK/status-$row"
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
