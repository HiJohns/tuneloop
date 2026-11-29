#!/usr/bin/env bash
# =============================================================================
# scripts/inventory-2683.sh — 请求期 `database.GetDB()` 调用点清单（#2683 R5）
#
# 目的：把「448 处请求期取连接仍保留、仅 4 处异步点迁移」这一裁定（#2683 D1/D12）
# 变成**可机械复核**的产物，而不是人工声明。
#
# 输出（stdout）：
#   1. 全量调用点清单（file:line）
#   2. 12 域分组计数 + 保留理由 token（guarded-api-group）
#   3. 迁移计数（MIGRATED=4，逐单元校验）
#   4. 接线断言（GUARD_WIRED / API_ROUTES_OUTSIDE_API）
#
# 断言（任一不满足 → exit 1）：
#   FINAL_SITES=444  FINAL_FILES=96  MIGRATED=4  UNCLASSIFIED=0  DOMAIN_COUNT=12
#   GUARD_WIRED=1    API_ROUTES_OUTSIDE_API=0    TEST_FIXTURE_EXCLUDED=1
#
# 口径：只统计 `backend/handlers/*.go` 非测试文件；`handlers/testfixtures/db.go`
# 是仅被 `*_test.go` 引用的测试机件，单独计数（TEST_FIXTURE_EXCLUDED），不计入
# 生产分母（#2683 D12）。
#
# 产物首行 provenance：`# build=1.0.<短码> # commit=<40位> # dirty=false`
# =============================================================================
set -uo pipefail

ISSUE=2683
REPO="$(git rev-parse --show-toplevel)"; cd "$REPO" || exit 2

CALL='database\.GetDB()'
NILSAFE='database\.GetDBOrNil()'
HANDLERS='backend/handlers/*.go'
EXCLUDE_TESTS=':(exclude)backend/handlers/*_test.go'
TEST_FIXTURE='backend/handlers/testfixtures/db.go'

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="$(git log --format=%H --grep="^fix(issue-$ISSUE)" --reverse | head -1 2>/dev/null || true)"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" || {
  echo "FATAL: FIX_REF $FIX_SHA is not an ancestor of HEAD $HEAD_SHA" >&2; exit 3; }
FIX_SHORT="$(git rev-parse --short "$FIX_SHA")"
EVIDENCE_DIR="docs/evidence/$ISSUE"
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)${EVIDENCE_DIR}")" ] && DIRTY=true

PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"

# ---------------------------------------------------------------------------
# 固定 12 域清单（#2683 D9）。每个文件必须恰好属于一个域，否则 UNCLASSIFIED++。
# 语义分组：按 handler 模块归属，与 D9 的代表 handler 对齐。
# ---------------------------------------------------------------------------
domain_of() { # file(basename) → D01..D12
  case "$1" in
    # D01 订单与租赁（含订单生命周期后台任务）
    order.go|order_terminate.go|pending_order.go|user_rental.go|renewal.go|\
    quote.go|pricing.go|payment_calculate.go|merchant_order.go|auto_confirm.go|\
    reserved_order_scheduler.go) echo "D01" ;;
    # D02 乐器 / 媒体 / 属性（含公开浏览与媒体迁移工具）
    instrument.go|instrument_batch_import.go|instrument_media.go|instrument_photo.go|\
    instrument_promo_override.go|instrument_scrap.go|property.go|cover_migration.go|\
    migrate_banner_webp.go|migrate_display_webp.go|media_oss_backfill.go|public.go) echo "D02" ;;
    # D03 维修
    repair.go|repair_admin.go|repair_config.go|repair_request.go|repair_service.go|\
    repair_service_admin_2129.go) echo "D03" ;;
    # D04 人员与员工
    user_staff.go|staff_invite.go|staff_members.go|personnel.go|platform_staff.go|\
    technician_profile.go|member_invite_2114.go|customer_role.go) echo "D04" ;;
    # D05 角色 / 身份 / 账户
    role.go|iam_callback.go|iam_orphan.go|iam_proxy.go|ownership.go|user_change_password.go|\
    user_reset_password.go|user_management.go|wechat_bind.go|face_capture.go|face_review.go|\
    face_verify.go) echo "D05" ;;
    # D06 商户 / 网点
    merchant.go|merchant_config_anchor_2251.go|merchant_member.go|merchant_invoice.go|\
    site.go|site_member.go|setup.go) echo "D06" ;;
    # D07 内容 / 系统设置 / 通知
    banner.go|mall_image.go|settings.go|system.go|smtp_config.go|webhook_config.go|\
    client_error.go|activity_log.go|audit_log.go|notification.go) echo "D07" ;;
    # D08 预警 / 定损 / 申诉
    warning.go|instrument_loss.go|deposit_waiver.go|appeal.go|second_doc_requeue_1921.go|\
    confirmation_session.go) echo "D08" ;;
    # D09 会员 / 积分 / 优惠
    membership_level.go|membership_benefits.go|points_policy.go|user_points.go|\
    coupon_pricing.go|discount.go|gift_policies.go|referral.go|cents_jsonb_migrate.go) echo "D09" ;;
    # D10 支付 / 结算 / 发票
    wechatpay_admin.go|wechatpay_callback.go|wechatpay_prepay.go|billing.go|\
    financial_ledger_admin.go|user_settlement.go|guarantor.go|invoice.go) echo "D10" ;;
    # D11 仓储 / 物流监控
    warehouse.go|inventory.go|forwarding_session.go|logistics_monitor.go) echo "D11" ;;
    # D12 中转 / 公共与用户端杂项
    transit_order.go|transit_route.go|transit_site_admin.go|api.go|user_address.go|\
    user_onboarding.go) echo "D12" ;;
    *) echo "" ;;
  esac
}

domain_name() {
  case "$1" in
    D01) echo "订单与租赁" ;;
    D02) echo "乐器与媒体" ;;
    D03) echo "维修" ;;
    D04) echo "人员与员工" ;;
    D05) echo "角色与身份" ;;
    D06) echo "商户与网点" ;;
    D07) echo "内容与系统" ;;
    D08) echo "预警与定损" ;;
    D09) echo "会员与积分" ;;
    D10) echo "支付与结算" ;;
    D11) echo "仓储与物流" ;;
    D12) echo "中转与公共端" ;;
    *) echo "?" ;;
  esac
}

domain_rep() { # D9 的代表 handler（与 backend/main_2683_test.go 的 domainProbes2683 一致）
  case "$1" in
    D01) echo "(&handlers.UserRentalHandler{}).ListContracts" ;;
    D02) echo "handlers.GetInstrumentLevels" ;;
    D03) echo "handlers.ListMerchantRepairServices" ;;
    D04) echo "(&handlers.UserStaffHandler{}).ListStaff" ;;
    D05) echo "handlers.GetMyRoles" ;;
    D06) echo "(&handlers.MerchantHandler{}).ListMerchants" ;;
    D07) echo "(&handlers.BannerHandler{}).ListBanners" ;;
    D08) echo "handlers.ListWarnings" ;;
    D09) echo "handlers.ListMembershipLevels" ;;
    D10) echo "handlers.ListPayments" ;;
    D11) echo "(&handlers.WarehouseHandler{}).ListOrders" ;;
    D12) echo "handlers.ListTransitOrders" ;;
    *) echo "?" ;;
  esac
}

DOMAINS=(D01 D02 D03 D04 D05 D06 D07 D08 D09 D10 D11 D12)
declare -A DOMAIN_SITES DOMAIN_FILES
for d in "${DOMAINS[@]}"; do DOMAIN_SITES[$d]=0; DOMAIN_FILES[$d]=0; done

# ---------------------------------------------------------------------------
# 扫描：文件 → 域、site 计数
# ---------------------------------------------------------------------------
MAP="$(mktemp)" || exit 2
trap 'rm -f "$MAP"' EXIT

TOTAL_FILES=0 TOTAL_SITES=0
PROD_FILES=0 PROD_SITES=0
TEST_FIXTURE_EXCLUDED=0
UNCLASSIFIED=0
UNCLASSIFIED_LIST=""

while IFS= read -r line; do
  [ -n "$line" ] || continue
  file="${line%:*}"
  count="${line##*:}"
  rel="${file#backend/handlers/}"
  TOTAL_FILES=$((TOTAL_FILES + 1))
  TOTAL_SITES=$((TOTAL_SITES + count))
  if [ "$file" = "$TEST_FIXTURE" ]; then
    TEST_FIXTURE_EXCLUDED=1
    printf '%s\tTEST_FIXTURE\n' "$rel" >> "$MAP"
    continue
  fi
  PROD_FILES=$((PROD_FILES + 1))
  PROD_SITES=$((PROD_SITES + count))
  d="$(domain_of "$rel")"
  if [ -z "$d" ]; then
    UNCLASSIFIED=$((UNCLASSIFIED + 1))
    UNCLASSIFIED_LIST="$UNCLASSIFIED_LIST $rel"
    printf '%s\tUNCLASSIFIED\n' "$rel" >> "$MAP"
    continue
  fi
  DOMAIN_SITES[$d]=$(( ${DOMAIN_SITES[$d]} + count ))
  DOMAIN_FILES[$d]=$(( ${DOMAIN_FILES[$d]} + 1 ))
  printf '%s\t%s\n' "$rel" "$d" >> "$MAP"
done < <(git grep -c "$CALL" -- "$HANDLERS" "$EXCLUDE_TESTS")

DOMAIN_COUNT=0
for d in "${DOMAINS[@]}"; do
  [ "${DOMAIN_FILES[$d]}" -gt 0 ] && DOMAIN_COUNT=$((DOMAIN_COUNT + 1))
done

# ---------------------------------------------------------------------------
# 迁移单元校验（#2683 D7/D12）：3 个后台文件整文件迁移 + public.go 的 resolveTenantName 异步分支
# ---------------------------------------------------------------------------
MIGRATED=0
MIGRATION_PENDING=""
for f in reserved_order_scheduler.go logistics_monitor.go auto_confirm.go; do
  sites="$(git grep -o "$CALL" -- "backend/handlers/$f" 2>/dev/null | wc -l | tr -d ' ')"
  safe="$(git grep -o "$NILSAFE" -- "backend/handlers/$f" 2>/dev/null | wc -l | tr -d ' ')"
  if [ "$sites" = "0" ] && [ "$safe" -ge 1 ]; then
    MIGRATED=$((MIGRATED + 1))
  else
    MIGRATION_PENDING="$MIGRATION_PENDING ${f}(GetDB=$sites,GetDBOrNil=$safe)"
  fi
done

resolve_body="$(awk '/^func resolveTenantName\(/{f=1} f{print} f&&/^}/{exit}' backend/handlers/public.go)"
if ! grep -Fq 'database.GetDB()' <<<"$resolve_body" && grep -Fq 'database.GetDBOrNil()' <<<"$resolve_body"; then
  MIGRATED=$((MIGRATED + 1))
else
  MIGRATION_PENDING="$MIGRATION_PENDING public.go:resolveTenantName"
fi

# ---------------------------------------------------------------------------
# 接线断言：生产 `/api` 组由 newAPIGroup 构造（唯一挂载点 + 唯一守卫）
# ---------------------------------------------------------------------------
GUARD_WIRED=0
GRP_BODY="$(awk '/^func newAPIGroup\(/{f=1} f{print} f&&/^}/{exit}' backend/main.go)"
if [ -f backend/middleware/database_guard.go ] \
   && grep -Fq 'func RequireDatabase() gin.HandlerFunc' backend/middleware/database_guard.go \
   && grep -Fq 'database.GetDBOrNil()' backend/middleware/database_guard.go \
   && grep -Fq 'middleware.RequireDatabase()' <<<"$GRP_BODY" \
   && grep -Fq 'api := newAPIGroup(r)' backend/main.go; then
  GUARD_WIRED=1
fi

# `/api` 之外不得有 handler 直挂（setupAPIRoutes 内只允许组挂载）
API_ROUTES_OUTSIDE_API="$(awk '/^func setupAPIRoutes\(/{f=1} f{print} f&&/^}/{exit}' backend/main.go \
  | grep -cE '^[[:space:]]*r\.(GET|POST|PUT|PATCH|DELETE|HEAD|OPTIONS|Any)\(')"

# ---------------------------------------------------------------------------
# 输出
# ---------------------------------------------------------------------------
printf '%s\n' "$PROV"
printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"
printf 'SCAN_git_grep=handlers/*.go(exclude *_test.go)\n'
printf 'TOTAL_SITES=%s\n' "$TOTAL_SITES"
printf 'TOTAL_FILES=%s\n' "$TOTAL_FILES"
printf 'FINAL_SITES=%s\n' "$PROD_SITES"
printf 'FINAL_FILES=%s\n' "$PROD_FILES"
printf 'TEST_FIXTURE_EXCLUDED=%s\n' "$TEST_FIXTURE_EXCLUDED"
printf 'MIGRATED=%s\n' "$MIGRATED"
printf 'UNCLASSIFIED=%s\n' "$UNCLASSIFIED"
printf 'DOMAIN_COUNT=%s\n' "$DOMAIN_COUNT"
printf 'GUARD_WIRED=%s\n' "$GUARD_WIRED"
printf 'API_ROUTES_OUTSIDE_API=%s\n' "$API_ROUTES_OUTSIDE_API"

echo
echo "--- domain retention ---"
for d in "${DOMAINS[@]}"; do
  printf 'DOMAIN=%s name="%s" files=%s sites=%s reason=guarded-api-group rep="%s"\n' \
    "$d" "$(domain_name "$d")" "${DOMAIN_FILES[$d]}" "${DOMAIN_SITES[$d]}" "$(domain_rep "$d")"
done

echo
echo "--- file → domain ---"
sort -k1,1 "$MAP" | while IFS=$'\t' read -r rel d; do
  printf 'FILE %s %s\n' "$rel" "$d"
done

echo
echo "--- call sites (file:line) ---"
git grep -n "$CALL" -- "$HANDLERS" "$EXCLUDE_TESTS" | awk -F: '{printf "SITE %s:%s\n", $1, $2}'

echo
if [ "$UNCLASSIFIED" -gt 0 ]; then
  echo "ASSERT_FAIL: UNCLASSIFIED=$UNCLASSIFIED files:$UNCLASSIFIED_LIST" >&2
fi

RC=0
[ "$PROD_SITES" = "444" ] || { echo "ASSERT_FAIL: FINAL_SITES=$PROD_SITES (want 444)" >&2; RC=1; }
[ "$PROD_FILES" = "96" ] || { echo "ASSERT_FAIL: FINAL_FILES=$PROD_FILES (want 96)" >&2; RC=1; }
[ "$MIGRATED" = "4" ] || { echo "ASSERT_FAIL: MIGRATED=$MIGRATED (want 4) pending:$MIGRATION_PENDING" >&2; RC=1; }
[ "$UNCLASSIFIED" = "0" ] || RC=1
[ "$DOMAIN_COUNT" = "12" ] || { echo "ASSERT_FAIL: DOMAIN_COUNT=$DOMAIN_COUNT (want 12)" >&2; RC=1; }
[ "$GUARD_WIRED" = "1" ] || { echo "ASSERT_FAIL: GUARD_WIRED=$GUARD_WIRED (want 1)" >&2; RC=1; }
[ "$API_ROUTES_OUTSIDE_API" = "0" ] || { echo "ASSERT_FAIL: API_ROUTES_OUTSIDE_API=$API_ROUTES_OUTSIDE_API" >&2; RC=1; }
[ "$TEST_FIXTURE_EXCLUDED" = "1" ] || { echo "ASSERT_FAIL: TEST_FIXTURE_EXCLUDED=$TEST_FIXTURE_EXCLUDED" >&2; RC=1; }

if [ "$RC" = "0" ]; then
  echo "INVENTORY_OK"
else
  echo "INVENTORY_FAIL"
fi
exit "$RC"
