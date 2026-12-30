package handlers

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"strings"
	"time"
	"unicode/utf8"

	"tuneloop-backend/bindmsg"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/services/wechatpay"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"gorm.io/gorm"
)

// #1942 维修服务（单项服务商品，type='service'）后端：
//
//	用户创建（pending_quote，尚无网点/租户）→ 选维修师（回填 site/tenant）
//	→ 师傅报价（pending_payment）→ 用户接受并支付（paid，微信回调置位）
//	→ 用户寄出（shipping）→ 分段物流实填 → 师傅完工（complete → done_repair）
//	→ 网点员工发回并结算（closed，多退少补）→ 用户评价
//
// 加价（docs/cases/repair-service.md RS-06，#3622/#3681/#3720）：repairing → adjust_pending
//   - `new_quote_cents` = 新修理费**总价**（全量含原价，= 新工时费 + 新物料费，不含物流）；`adjust_type` = mandatory（必选加价）| optional（可选增项）
//   - `adjust_note` = 费用依据/说明；`incurred_cents` = 已产生检测/前置工时费（必选必填 >0）
//   - #3720：`adjust_logistics_cents` = 加价后新物流费（全量绝对值，含原预估）；未传/历史 NULL 回落 `quote_logistics_cents`，旧 payload 显式传入时同样落库
//   - 全量新总价 = `new_quote_cents + effectiveLogistics`；原报价全量合计 = 工时费 + 物料费 + 物流费预估
//   - #3681：全量新总价不得低于原报价全量合计；已接受过加价后禁止再次 adjust
//   - accept → 补差 = 全量新总价 − 原报价全量合计（虚拟商品支付，回调 → repairing）
//   - decline：optional → 继续按原报价维修（repairing）；mandatory → done_repair，结算基准 = incurred
//
// 结算（RS-08）：actual = 修理费基准（accept→新总价 / optional decline→原报价 /
// mandatory decline→incurred / 无加价→原报价）+ Σ各段实填物流费；prepaid = Σ已付（含加价补差里的物流差额）；
// 调整后物流费仅通过补差进入 prepaid，发回仍按实际分段物流对账，多退少补。
type RepairServiceHandler struct{}

func NewRepairServiceHandler() *RepairServiceHandler { return &RepairServiceHandler{} }

const repairServiceTypeVal = "service"

// repairPaymentTotals 是维修服务单支付汇总的统一口径（#3677）。
type repairPaymentTotals struct {
	PaidCents           int64
	CashPaidCents       int64
	CouponDiscountCents int64
	ShortfallCents      int64
}

// loadRepairPaymentTotals 按 order_id 批量聚合维修服务支付口径（#3677）。
// paid = Σ(amount + coupon_discount) WHERE order_type='repair' AND type='payment' AND status='paid'
// shortfall = Σ(amount) WHERE order_type='repair' AND type='payment' AND status='pending' AND method='shortfall'
func loadRepairPaymentTotals(db *gorm.DB, orderIDs []string) (map[string]repairPaymentTotals, error) {
	totals := make(map[string]repairPaymentTotals, len(orderIDs))
	if len(orderIDs) == 0 {
		return totals, nil
	}
	type paidRow struct {
		OrderID        string
		CashPaid       int64
		CouponDiscount int64
	}
	var paidRows []paidRow
	if err := db.Model(&models.OrderPaymentRecord{}).
		Select("order_id, COALESCE(SUM(amount),0) AS cash_paid, COALESCE(SUM(coupon_discount),0) AS coupon_discount").
		Where("order_id IN ? AND order_type = ? AND type = ? AND status = ?", orderIDs, "repair", "payment", "paid").
		Group("order_id").Scan(&paidRows).Error; err != nil {
		return nil, err
	}
	for _, row := range paidRows {
		t := totals[row.OrderID]
		t.CashPaidCents = row.CashPaid
		t.CouponDiscountCents = row.CouponDiscount
		t.PaidCents = row.CashPaid + row.CouponDiscount
		totals[row.OrderID] = t
	}
	type shortfallRow struct {
		OrderID   string
		Shortfall int64
	}
	var shortfallRows []shortfallRow
	if err := db.Model(&models.OrderPaymentRecord{}).
		Select("order_id, COALESCE(SUM(amount),0) AS shortfall").
		Where("order_id IN ? AND order_type = ? AND type = ? AND status = ? AND method = ?", orderIDs, "repair", "payment", "pending", "shortfall").
		Group("order_id").Scan(&shortfallRows).Error; err != nil {
		return nil, err
	}
	for _, row := range shortfallRows {
		t := totals[row.OrderID]
		t.ShortfallCents = row.Shortfall
		totals[row.OrderID] = t
	}
	return totals, nil
}

// genRepairCode 生成 6 位唯一维修编码（大写字母+数字），warranty 类为 NULL。
func genRepairCode(db *gorm.DB) string {
	for i := 0; i < 10; i++ {
		code := strings.ToUpper(strings.ReplaceAll(uuid.New().String(), "-", ""))[:6]
		var n int64
		db.Model(&models.RepairRequest{}).Where("repair_code = ?", code).Count(&n)
		if n == 0 {
			return code
		}
	}
	return strings.ToUpper(strings.ReplaceAll(uuid.New().String(), "-", ""))[:8]
}

// repairServicePaymentAmount 支付阶段权威应付金额（分，服务端重算，客户端金额不可信）。
//
//   - 初付（pending_payment）：报价修理费 + 物流费预估
//   - 加价补差（adjust_pending）：#3720 统一为 `全量新总价 − 原报价全量合计`
//     （含有效物流费）—— **补差价**，不是新总价全额（RS-06；审计 F2）
//
// 优惠码/折扣导致的已付与报价差额由结算「多退少补」兜底。
func repairServicePaymentAmount(rr *models.RepairRequest) (models.Cents, string) {
	if rr.QuoteRepairCents == nil {
		return 0, "缺少报价金额，请让维修师傅重新报价"
	}
	if rr.Status == models.RepairReqStatusAdjustPending {
		if rr.AdjustedQuoteCents == nil {
			return 0, "缺少调整后的金额，请让维修师傅重新提交费用调整"
		}
		// #3720：统一按「全量新总价 − 原报价全量合计」（含有效物流费）补差；
		// 未传/历史无 adjust_logistics_cents 时回落 quote_logistics_cents，等价于旧公式。
		diff := repairServiceAdjustedFullTotal(rr) - repairServiceOriginalFullTotal(rr)
		if diff < 0 {
			diff = 0
		}
		return models.Cents(diff), ""
	}
	amount := *rr.QuoteRepairCents
	if rr.QuoteLogisticsCents != nil {
		amount += *rr.QuoteLogisticsCents
	}
	amount += repairServiceMaterialCents(rr) // #2085：料钱
	return amount, ""
}

// repairServiceMaterialCents 报价料钱（nil → 0，#2085）
func repairServiceMaterialCents(rr *models.RepairRequest) models.Cents {
	if rr.QuoteMaterialCents == nil {
		return 0
	}
	return *rr.QuoteMaterialCents
}

// #3681：原报价合计（当前有效基准 = 工时费 + 物料费）
func repairServiceOriginalTotal(rr *models.RepairRequest) int64 {
	if rr.QuoteRepairCents == nil {
		return 0
	}
	return int64(*rr.QuoteRepairCents) + int64(repairServiceMaterialCents(rr))
}

// #3720：原报价物流费预估（nil → 0）
func repairServiceQuoteLogisticsCents(rr *models.RepairRequest) models.Cents {
	if rr.QuoteLogisticsCents == nil {
		return 0
	}
	return *rr.QuoteLogisticsCents
}

// #3720：有效加价后物流费（未记录 adjust_logistics_cents 时沿用原 quote_logistics_cents）
func repairServiceAdjustLogisticsCents(rr *models.RepairRequest) models.Cents {
	if rr.AdjustLogisticsCents != nil {
		return *rr.AdjustLogisticsCents
	}
	return repairServiceQuoteLogisticsCents(rr)
}

// #3720：原报价全量合计（工时费 + 物料费 + 物流费预估）
func repairServiceOriginalFullTotal(rr *models.RepairRequest) int64 {
	return repairServiceOriginalTotal(rr) + int64(repairServiceQuoteLogisticsCents(rr))
}

// #3720：加价后全量总价（拆分：adjusted_quote_cents + 有效物流费；旧 payload/历史：+ 原物料费 + 有效物流费）
func repairServiceAdjustedFullTotal(rr *models.RepairRequest) int64 {
	if rr.AdjustedQuoteCents == nil {
		return repairServiceOriginalFullTotal(rr)
	}
	total := int64(*rr.AdjustedQuoteCents) + int64(repairServiceAdjustLogisticsCents(rr))
	if rr.AdjustLaborCents == nil || rr.AdjustMaterialCents == nil {
		total += int64(repairServiceMaterialCents(rr))
	}
	return total
}

// #3681：是否已接受过加价（初始报价 accept 也会置 quote_status=accepted，但 adjusted_quote_cents 为空）
func repairServiceHasAcceptedAdjust(rr *models.RepairRequest) bool {
	return rr.QuoteStatus == "accepted" && rr.AdjustedQuoteCents != nil
}

// repairServiceActualCents 结算实际应付 = 修理费基准 + 料钱 + Σ物流段实填（#2085）
// #3662：拆分加价（新工时费/新物料费非空且未被拒绝）的新总价已含新物料费，
// 直接按 新工时费 + 新物料费 + 物流段结算，避免重复加原 quote_material_cents。
func repairServiceActualCents(rr *models.RepairRequest, legsTotal models.Cents) models.Cents {
	if rr.QuoteStatus != "declined" && rr.AdjustLaborCents != nil && rr.AdjustMaterialCents != nil {
		return *rr.AdjustLaborCents + *rr.AdjustMaterialCents + legsTotal
	}
	return repairServiceRepairOnly(rr) + repairServiceMaterialCents(rr) + legsTotal
}

// repairServiceRepairOnly 结算用修理费基准（RS-08）：
//  1. quote_status=declined 且 adjust_type=optional（可选增项被拒）→ 原报价修理费
//     （不得用 adjusted_quote_cents / incurred_repair_cents）；
//  2. quote_status=declined 且（mandatory 或历史空串）→ incurred（到此为止工时费）；
//  3. 其他（含已接受加价后 quote_status=accepted）→ 新总价；
//  4. 否则原报价修理费（兜底 0）。
//
// #3622：可选拒绝继续维修时，若不先短路 optional，历史逻辑会把可选增项误按
// 加价/已发生工时费结算。
func repairServiceRepairOnly(rr *models.RepairRequest) models.Cents {
	if rr.QuoteStatus == "declined" {
		if rr.AdjustType == models.RepairAdjustTypeOptional {
			if rr.QuoteRepairCents != nil {
				return *rr.QuoteRepairCents
			}
			return 0
		}
		if rr.IncurredRepairCents != nil {
			return *rr.IncurredRepairCents
		}
	}
	if rr.AdjustedQuoteCents != nil {
		return *rr.AdjustedQuoteCents
	}
	if rr.QuoteRepairCents != nil {
		return *rr.QuoteRepairCents
	}
	return 0
}

func loadRepairService(db *gorm.DB, id string) (*models.RepairRequest, bool) {
	var rr models.RepairRequest
	q := db
	// #2134：staff 上下文免除自动租户范围，显式按商户范围 {tid, oid} 过滤
	// （写入链可能存叶组织 id，见 repairServiceTenantScope 注释）。
	if db.Statement != nil {
		if scopes := repairServiceTenantScope(db.Statement.Context); len(scopes) > 0 {
			q = db.WithContext(database.IdentityCtx(db.Statement.Context)).Where("tenant_id IN ?", scopes)
		}
	}
	if err := q.Where("id = ? AND type = ?", id, repairServiceTypeVal).First(&rr).Error; err != nil {
		return nil, false
	}
	return &rr, true
}

// isRepairStaffRole 网点员工/师傅/管理员（可执行报价/完工/发回）。
func isRepairStaffRole(role string) bool {
	switch role {
	case "site_admin", "site_member", "worker", "repair_technician", "merchant_admin", "namespace_admin", "OWNER", "ADMIN", "STAFF":
		return true
	}
	return false
}

// resolveTechnicianTenant（#2122）：维修师直属商户——解析其**商户租户**（不再解析站点）。
// users（双键）→ tenant_id；回退 site_members.tenant_id / technician_profiles.tenant_id（存量兼容）。
func resolveTechnicianTenant(db *gorm.DB, technicianID string) (string, bool) {
	var u models.User
	if err := db.Where("id = ? OR iam_sub = ?", technicianID, technicianID).First(&u).Error; err == nil && u.TenantID != "" && u.TenantID != "00000000-0000-0000-0000-000000000000" {
		return u.TenantID, true
	}
	var tp models.TechnicianProfile
	if err := db.Where("user_id = ?", technicianID).First(&tp).Error; err == nil && tp.TenantID != "" {
		return tp.TenantID, true
	}
	var sm models.SiteMember
	if err := db.Where("user_id = ? AND status = ?", technicianID, "active").First(&sm).Error; err == nil && sm.TenantID != "" {
		return sm.TenantID, true
	}
	return "", false
}

func localUserIDBySub(db *gorm.DB, sub string) string {
	var u models.User
	// #2090（#2078/#2079 同族）：身份键（iam_sub）查询必须免租户作用域——
	// 自注册用户本地行 tenant_id=零UUID，员工上下文中会被 addTenantScope 过滤；
	// 过滤后回落 IAM sub 会与消息列表（按本地 users.id 查询）口径不一致。
	ctx := db.Statement.Context
	if ctx == nil {
		ctx = context.Background()
	}
	if err := db.WithContext(database.IdentityCtx(ctx)).Select("id").Where("iam_sub = ?", sub).First(&u).Error; err == nil {
		return u.ID
	}
	return ""
}

// repairServiceTenantScope（#2134）：维修服务单的 staff 商户范围口径。
//
// 实测拓扑（预生产）：组织均为**顶级组织**（parent_id=NULL），beaconiam 对所选组织
// 签发 tid = ResolveRootOrg(org) = 组织自身 → staff 的 tid=oid=本组织（如卡丹萨
// bd6bfa4b）。而服务单 tenant 有两种历史/现行形态：
//
//	① 叶组织 id（写入链旧行为：technician_profiles.tenant_id=bd6bfa4b）
//	② 本商户所属租户（merchants.org_id=bd6bfa4b → tenant_id=3cfa99da，规范化后）
//
// 因此可见集合 = {tid, oid} ∪ {merchants(org_id=oid).tenant_id}——涵盖两种形态，
// 且不引入跨商户泄漏（都是「本组织/本商户」维度）。
// 返回空集表示无组织信息（顾客上下文）——不追加显式过滤。
func repairServiceTenantScope(ctx context.Context) []string {
	tid := middleware.GetTenantID(ctx)
	oid := middleware.GetOrgID(ctx)
	scopes := make([]string, 0, 6)
	// #2248：多商户共享的 tenant 不得进入范围（否则跨商户命中）。
	sharedTenant := func(v string) bool {
		if v == "" {
			return false
		}
		var cnt int64
		database.GetDB().WithContext(database.IdentityCtx(ctx)).Model(&models.Merchant{}).
			Where("tenant_id = ?", v).Count(&cnt)
		return cnt > 1
	}
	add := func(v string) {
		if v == "" || sharedTenant(v) {
			return
		}
		for _, x := range scopes {
			if x == v {
				return
			}
		}
		scopes = append(scopes, v)
	}
	add(tid)
	add(oid)
	// #2338 D8：读路径随写入锚（商户 org）迁移。写入侧 normalizeRepairTenant 把
	// 归属统一成 merchants.org_id，而 JWT 的 tid/oid 可能是根 tenant 或网点 id，
	// 因此必须把「操作者所属商户的 org」也纳入可见集合：
	//   - v 是网点 id  → 取 sites.org_id（商户 org 锚）
	//   - v 是商户 org → 直接可见
	//   - v 是 tenant   → 仅当该 tenant 唯一归属一个商户时补其 org
	// 共享 tenant 不展开（防止跨商户泄漏，#2248/#2338 R3）。
	db := database.GetDB().WithContext(database.IdentityCtx(ctx))
	// 只有「登记在本租户下的商户 org」才是合法锚：同一 org 被其它租户的网点
	// 复用时（#2338 隔离负例）不得据此扩大可见范围。
	tryAnchor := func(tenant, org string) {
		if tenant == "" || org == "" || sharedTenant(tenant) {
			return
		}
		var cnt int64
		db.Model(&models.Merchant{}).Where("tenant_id = ? AND org_id = ?", tenant, org).Count(&cnt)
		if cnt != 1 {
			return
		}
		add(org)
		add(tenant)
	}
	merchantOrgAnchor := func(v string) {
		if v == "" {
			return
		}
		var site models.Site
		if err := db.Select("tenant_id", "org_id").Where("id = ?", v).First(&site).Error; err == nil {
			tryAnchor(site.TenantID, site.OrgID)
			return
		}
		var byOrg models.Merchant
		if err := db.Select("tenant_id", "org_id").Where("org_id = ?", v).First(&byOrg).Error; err == nil {
			tryAnchor(byOrg.TenantID, byOrg.OrgID)
			return
		}
		var merchants []models.Merchant
		if err := db.Select("tenant_id", "org_id").Where("tenant_id = ?", v).Limit(2).Find(&merchants).Error; err == nil && len(merchants) == 1 {
			tryAnchor(merchants[0].TenantID, merchants[0].OrgID)
		}
	}
	merchantOrgAnchor(tid)
	merchantOrgAnchor(oid)
	return scopes
}

// normalizeRepairTenant（#2248 返工）：维修服务单归属统一解析为**商户 org**。
//
// 历史实现把叶组织 id 规范化为 merchants.tenant_id（根/共享 tenant）——多商户共享
// 同一 tenant 时，写入落到共享值，而读取按商户 org 过滤 → 商户看不到自己的新单。
// 现行规则：
//   - 输入已是某商户 org → 原样返回（新写入的规范锚）；
//   - 输入是**唯一**商户的 tenant → 返回该商户 org（兼容单租户历史数据）；
//   - 输入是多商户共享 tenant → 返回 ""（歧义，调用方必须显式拒绝，不得回落共享值）；
//   - 其它值（如网点组织）→ 原样返回（由调用方语义决定）。
func normalizeRepairTenant(db *gorm.DB, tenantOrOrg string) string {
	if tenantOrOrg == "" {
		return ""
	}
	ctx := context.Background()
	if db.Statement != nil && db.Statement.Context != nil {
		ctx = db.Statement.Context
	}
	scoped := db.WithContext(database.IdentityCtx(ctx))

	// 已是商户 org → 保持
	var byOrg models.Merchant
	if err := scoped.Select("org_id").Where("org_id = ?", tenantOrOrg).First(&byOrg).Error; err == nil && byOrg.OrgID != "" {
		return byOrg.OrgID
	}

	// 仅当 tenant 唯一归属一个商户时才映射；共享 tenant → 歧义
	var merchants []models.Merchant
	if err := scoped.Where("tenant_id = ?", tenantOrOrg).Limit(2).Find(&merchants).Error; err == nil {
		if len(merchants) == 1 && merchants[0].OrgID != "" {
			return merchants[0].OrgID
		}
		if len(merchants) > 1 {
			return "" // 共享 tenant：不得作为商户锚
		}
	}
	return tenantOrOrg
}

// appendRepairServiceTimeline 写入维修服务单时间线（RS-API-4，#1961）。
// 复用 v3 `repair_request_records` 表（已注册 modelsToValidate/testfixtures，无迁移）：
// `record_type` 承载迁移类型（created/quoted/paid/leg_fee/settled...），
// `worker_id` 存操作者（IAM sub 或 "system"）。写失败仅记日志不阻断主流程。
func appendRepairServiceTimeline(db *gorm.DB, repairID, operatorID, recordType, comment string) {
	if err := appendRepairServiceTimelineWithPhotos(db, repairID, operatorID, recordType, comment, nil); err != nil {
		log.Printf("[RepairService.Timeline] write failed for %s (%s): %v", repairID, recordType, err)
	}
}

// appendRepairServiceTimelineWithPhotos writes a timeline record carrying a
// photos JSON array (used by completion evidence, #3673). The caller owns
// error handling (Complete wraps it in a transaction so status and record are
// atomic). A nil slice is persisted as "[]" so jsonb stays valid.
func appendRepairServiceTimelineWithPhotos(db *gorm.DB, repairID, operatorID, recordType, comment string, photos []string) error {
	if photos == nil {
		photos = []string{}
	}
	photosJSON, err := json.Marshal(photos)
	if err != nil {
		return err
	}
	return db.Create(&models.RepairRequestRecord{
		ID:              uuid.New().String(),
		RepairRequestID: repairID,
		WorkerID:        operatorID,
		RecordType:      recordType,
		Comment:         comment,
		Photos:          string(photosJSON),
		CreatedAt:       time.Now(),
	}).Error
}

// repairServiceStaffAllowed 员工/师傅操作目标服务单的归属校验（审计 F1，#688 清单）：
// 目标单的 tenant 必须落在操作者的归属集合内；未选定网点（tenant 为空）的服务单
// 不允许任何 staff 操作。namespace/merchant 级（oid 空）只校验租户。
//
// #2513：服务单**无 site 维度**（师傅直属商户，`docs/cases/repair-service.md:65`），
// 历史实现用 `rr.SiteID != oid` 比较，把 `repair_requests.site_id`（`sites.id` 域）
// 与 JWT `oid`（`sites.org_id` 域）混用 → 任何带 site_id 的行对所有人恒拒。
// 该维度按规格不存在，故彻底移除；跨商户隔离由 repairServiceTenantScope 承担。
func repairServiceStaffAllowed(rr *models.RepairRequest, ctx context.Context) bool {
	if rr.TenantID == "" {
		return false
	}
	// #2134：接受根租户(tid) 或 用户自身组织(oid) 两种历史口径
	scopes := repairServiceTenantScope(ctx)
	if len(scopes) == 0 {
		return false
	}
	for _, s := range scopes {
		if rr.TenantID == s {
			return true
		}
	}
	return false
}

// repairServiceMerchantLevel（#2513）：维修服务仅商户层级参与（RS-API-2 / #2122）。
//
// 唯一判定，供 ListTasks 与 ListPendingDispatch 复用（禁止各写一份内联闸门）：
//   - 平台级业务角色（system_admin / platform_staff / merchant_admin）→ true；
//   - 其它角色：JWT oid 命中 `merchants.org_id`（即 oid 是商户组织锚）→ true；
//   - 纯网点账号（oid 是网点 id / 空）→ false。
func repairServiceMerchantLevel(db *gorm.DB, ctx context.Context) bool {
	switch middleware.GetBusinessRole(ctx) {
	case middleware.BusinessRoleSystemAdmin, middleware.BusinessRolePlatformStaff, middleware.BusinessRoleMerchantAdmin:
		return true
	}
	oid := middleware.GetOrgID(ctx)
	if oid == "" {
		return false
	}
	var merchantOrgCount int64
	db.WithContext(database.IdentityCtx(ctx)).Model(&models.Merchant{}).
		Where("org_id = ?", oid).Count(&merchantOrgCount)
	return merchantOrgCount > 0
}

// isAssignedTechnician（#2118 修订）：technician_id 可能存本地 users.id 或 IAM sub
// （#2090 双形态，66771F 实测）——双键匹配，与 ListTasks scope=mine 口径一致。
// resolveLocalUserIDAny（#2124）：任意身份键（本地 id / IAM sub）→ **本地 users.id**。
// 消息列表（GetNotifications）按本地 id 查询（#1742 口径）——通知 user_id 必须落本地 id，
// 否则顾客永远看不到（#2090 双形态实测：rr.UserID 存 IAM sub）。
// parseTimeParam（#2128）：解析 ISO8601 时间参数（兼容带/不带毫秒与 Z/偏移）。
func parseTimeParam(v string) (time.Time, bool) {
	for _, layout := range []string{time.RFC3339Nano, time.RFC3339, "2006-01-02", "2006-01-02 15:04:05"} {
		if t, err := time.Parse(layout, v); err == nil {
			return t, true
		}
	}
	return time.Time{}, false
}

func resolveLocalUserIDAny(db *gorm.DB, anyID string) string {
	if anyID == "" || anyID == "system" {
		return anyID
	}
	var u models.User
	if err := db.WithContext(database.IdentityCtx(context.Background())).
		Where("id = ? OR iam_sub = ?", anyID, anyID).
		Select("id").First(&u).Error; err == nil && u.ID != "" {
		return u.ID
	}
	return anyID
}

// yuanCents 分→元字符串（保留两位，时间线展示用；#2122）
func yuanCents(cents int64) string {
	return fmt.Sprintf("%.2f", float64(cents)/100)
}

func isAssignedTechnician(rr *models.RepairRequest, uid string, db *gorm.DB) bool {
	if rr.TechnicianID == nil || *rr.TechnicianID == "" {
		return false
	}
	if *rr.TechnicianID == uid {
		return true
	}
	var u models.User
	if err := db.Select("id").Where("iam_sub = ?", uid).First(&u).Error; err == nil {
		return *rr.TechnicianID == u.ID
	}
	return false
}

// resolveUserNamesByAnyID（#2120）：按 id/iam_sub 双键批量解析用户名
// （ListTasks 行与详情时间线操作者共用；豁免租户作用域——零租户顾客行 #2078 同族）。
func resolveUserNamesByAnyID(db *gorm.DB, ids []string) map[string]string {
	nameByUser := map[string]string{}
	clean := make([]string, 0, len(ids))
	seen := map[string]bool{}
	for _, id := range ids {
		if id == "" || id == "system" || seen[id] {
			continue
		}
		seen[id] = true
		clean = append(clean, id)
	}
	if len(clean) == 0 {
		return nameByUser
	}
	var us []models.User
	if err := db.WithContext(database.IdentityCtx(context.Background())).
		Where("id IN ? OR iam_sub IN ?", clean, clean).
		Select("id, iam_sub, name, nickname, username").Find(&us).Error; err == nil {
		for _, u := range us {
			n := u.Name
			if n == "" {
				n = u.Nickname
			}
			if n == "" {
				n = u.Username
			}
			nameByUser[u.ID] = n
			if u.IAMSub != "" {
				nameByUser[u.IAMSub] = n
			}
		}
	}
	return nameByUser
}

// resolveCustomerPhonesByAnyID（#3728）：按 id/iam_sub 双键批量解析顾客手机号
// （与详情 Get 的 customer.phone 同源：users.phone，默认 user_addresses.phone 非空时覆盖）。
func resolveCustomerPhonesByAnyID(db *gorm.DB, ids []string) map[string]string {
	phoneByUser := map[string]string{}
	clean := make([]string, 0, len(ids))
	seen := map[string]bool{}
	for _, id := range ids {
		if id == "" || id == "system" || seen[id] {
			continue
		}
		seen[id] = true
		clean = append(clean, id)
	}
	if len(clean) == 0 {
		return phoneByUser
	}
	var us []models.User
	if err := db.WithContext(database.IdentityCtx(context.Background())).
		Where("id IN ? OR iam_sub IN ?", clean, clean).
		Select("id, iam_sub, phone").Find(&us).Error; err != nil {
		for _, k := range clean {
			phoneByUser[k] = ""
		}
		return phoneByUser
	}
	keysByLocal := map[string][]string{}
	phoneByLocal := map[string]string{}
	localIDs := make([]string, 0, len(us))
	localSeen := map[string]bool{}
	for _, u := range us {
		if u.ID == "" {
			continue
		}
		keysByLocal[u.ID] = append(keysByLocal[u.ID], u.ID)
		if u.IAMSub != "" {
			keysByLocal[u.ID] = append(keysByLocal[u.ID], u.IAMSub)
		}
		phoneByLocal[u.ID] = u.Phone
		if !localSeen[u.ID] {
			localSeen[u.ID] = true
			localIDs = append(localIDs, u.ID)
		}
	}
	if len(localIDs) > 0 {
		var addrs []models.UserAddress
		if err := db.WithContext(database.IdentityCtx(context.Background())).
			Where("user_id IN ?", localIDs).
			Order("is_default DESC, created_at DESC").
			Find(&addrs).Error; err == nil {
			seenAddr := map[string]bool{}
			for _, a := range addrs {
				if seenAddr[a.UserID] {
					continue
				}
				seenAddr[a.UserID] = true
				if a.Phone != "" {
					phoneByLocal[a.UserID] = a.Phone
				}
			}
		}
	}
	for localID, keys := range keysByLocal {
		for _, k := range keys {
			if k != "" {
				phoneByUser[k] = phoneByLocal[localID]
			}
		}
	}
	for _, k := range clean {
		if _, ok := phoneByUser[k]; !ok {
			phoneByUser[k] = ""
		}
	}
	return phoneByUser
}

// Create POST /api/user/repair-services
func (h *RepairServiceHandler) Create(c *gin.Context) {
	var body struct {
		Description      string   `json:"description"`
		Photos           []string `json:"photos"`
		Video            string   `json:"video"` // #2060: 试奏视频 file_key（可选，≤1 段）
		UserInstrumentID string   `json:"user_instrument_id"`
		TechnicianID     string   `json:"technician_id"`
		ReturnAddress    string   `json:"return_address"` // #3727: 返程地址快照（创建必填）
	}
	if err := c.ShouldBindJSON(&body); err != nil {
		// #2881：绑定失败统一走 bindmsg（中文点名，不回传 Go/JSON 内部措辞）
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	userID := middleware.GetUserID(ctx)
	if userID == "" {
		c.JSON(http.StatusUnauthorized, gin.H{"code": 40100, "message": "请先登录"})
		return
	}
	if strings.TrimSpace(body.Description) == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请填写问题描述"})
		return
	}
	// #2060: 试奏视频可选；仅做长度校验（与 photos 的宽松口径一致，不做存在性强校验）
	if len(strings.TrimSpace(body.Video)) > 500 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "video 链接过长（≤500）"})
		return
	}
	// #3727: 返程地址快照（创建必填）；trim 后为空拒绝，>500 字符拒绝
	returnAddress := strings.TrimSpace(body.ReturnAddress)
	if returnAddress == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请选择返程地址"})
		return
	}
	if utf8.RuneCountInString(returnAddress) > 500 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "返程地址过长（≤500）"})
		return
	}
	if body.UserInstrumentID != "" {
		var ui models.UserInstrument
		if err := db.Where("id = ? AND user_id = ?", body.UserInstrumentID, userID).First(&ui).Error; err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "乐器不存在或不属于当前用户"})
			return
		}
	}

	code := genRepairCode(db)
	now := time.Now()
	createdBy := userID
	rr := models.RepairRequest{
		ID:               uuid.New().String(),
		UserID:           userID,
		CreatedBy:        &createdBy,
		UserInstrumentID: body.UserInstrumentID,
		Status:           models.RepairReqStatusPendingQuote,
		Type:             repairServiceTypeVal,
		RepairCode:       &code,
		Description:      body.Description,
		VideoURL:         strings.TrimSpace(body.Video), // #2060: 可选试奏视频
		ReturnAddress:    returnAddress,                 // #3727: 返程地址快照
		CreatedAt:        now,
		UpdatedAt:        now,
	}
	if body.Photos != nil {
		if b, err := json.Marshal(body.Photos); err == nil {
			rr.Photos = string(b)
		}
	}
	// 创建时可选指定维修师 → 回填其网点/租户（不指定则保持 NULL，选师时回填）
	// #1974 T1（2026-09-18 设计变更）：创建即**锁定师傅**（必填），师傅**直属商户**
	// → 回填 technician_id + tenant_id（**不再有 site 维度**）
	if strings.TrimSpace(body.TechnicianID) == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请选择维修师傅"})
		return
	}
	var profile models.TechnicianProfile
	if err := db.Where("user_id = ? AND status = ?", body.TechnicianID, "active").First(&profile).Error; err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "维修师傅不存在或已停用"})
		return
	}
	// #2248：归属锚 = 商户 org（不得回落共享 tenant）
	rr.TenantID = normalizeRepairTenant(db, profile.TenantID)
	if rr.TenantID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "无法确定维修师所属商户（共享租户无法归属），请联系管理员"})
		return
	}
	tid := body.TechnicianID
	rr.TechnicianID = &tid
	// 未选维修师时无网点/租户归属：uuid 列不可写空串，必须 Omit 以存 NULL
	// （迁移 20260917003 已放开 site_id/tenant_id NOT NULL）。
	create := db
	var omit []string
	// 分别判空：师傅直属商户（#1974 T1）下 tenant_id 有值而 site_id 为空 → 只 Omit site_id
	if rr.SiteID == "" {
		omit = append(omit, "site_id")
	}
	if rr.TenantID == "" {
		omit = append(omit, "tenant_id")
	}
	if rr.UserInstrumentID == "" {
		omit = append(omit, "user_instrument_id")
	}
	if len(omit) > 0 {
		create = db.Omit(omit...)
	}
	if err := create.Create(&rr).Error; err != nil {
		log.Printf("[RepairService.Create] create failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "创建维修服务失败"})
		return
	}
	appendRepairServiceTimeline(db, rr.ID, userID, "created", "创建维修服务单")
	// #2090：通知锁定的维修师（有新单待报价）；tenant_id 为 not null uuid，空值不发
	if rr.TenantID != "" && rr.TechnicianID != nil && *rr.TechnicianID != "" {
		services.NotifyStaff(db, rr.TenantID, rr.TenantID, *rr.TechnicianID, "repair", "有新维修单待报价",
			fmt.Sprintf("顾客提交了维修服务单（%s），请及时报价。", code), rr.ID, "repair_service", "repair_svc_quote")
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{
		"id":          rr.ID,
		"repair_code": code,
		"status":      rr.Status,
	}})
}

// ListMine GET /api/user/repair-services
func (h *RepairServiceHandler) ListMine(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	userID := middleware.GetUserID(ctx)
	if userID == "" {
		c.JSON(http.StatusUnauthorized, gin.H{"code": 40100, "message": "请先登录"})
		return
	}
	var list []models.RepairRequest
	query := db.Model(&models.RepairRequest{}).Where("user_id = ? AND type = ?", userID, repairServiceTypeVal)
	// RS-API-6：状态过滤（逗号分隔），供分状态列表/分组
	if statusParam := c.Query("status"); statusParam != "" {
		query = query.Where("status IN ?", strings.Split(statusParam, ","))
	}
	// 排序：提交时间/最后更新时间 × 正/逆序（默认提交时间逆序）
	orderClause := "created_at DESC"
	switch c.DefaultQuery("sort", "-created_at") {
	case "created_at":
		orderClause = "created_at ASC"
	case "updated_at":
		orderClause = "updated_at ASC"
	case "-updated_at":
		orderClause = "updated_at DESC"
	}
	// #2170: 服务端分页 + total
	var total int64
	query.Count(&total)
	page := parseInt(c.DefaultQuery("page", "1"), 1)
	pageSize := clampPageSize(parseInt(c.DefaultQuery("page_size", "20"), 20), 20, maxPageSize)
	if err := query.Order(orderClause).Offset((page - 1) * pageSize).Limit(pageSize).Find(&list).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询维修服务失败"})
		return
	}
	// RS-12 列表待办提示数据源：每单已评价标记 + 待补缴额（#1955 分状态列表）
	ids := make([]string, 0, len(list))
	for _, rr := range list {
		ids = append(ids, rr.ID)
	}
	reviewedSet := map[string]bool{}
	shortfallMap := map[string]int64{}
	if len(ids) > 0 {
		var reviews []models.RepairReview
		db.Where("repair_id IN ?", ids).Find(&reviews)
		for _, rv := range reviews {
			reviewedSet[rv.RepairID] = true
		}
		type shortfallRow struct {
			OrderID string
			Total   int64
		}
		var shorts []shortfallRow
		db.Model(&models.OrderPaymentRecord{}).
			Where("order_id IN ? AND order_type = ? AND status = ? AND method = ?", ids, "repair", "pending", "shortfall").
			Select("order_id, COALESCE(SUM(amount), 0) AS total").Group("order_id").Scan(&shorts)
		for _, s := range shorts {
			shortfallMap[s.OrderID] = s.Total
		}
	}
	out := make([]gin.H, 0, len(list))
	for _, rr := range list {
		b, err := json.Marshal(rr)
		if err != nil {
			continue
		}
		var m map[string]interface{}
		if err := json.Unmarshal(b, &m); err != nil {
			continue
		}
		m["reviewed"] = reviewedSet[rr.ID]
		m["pending_shortfall_cents"] = shortfallMap[rr.ID]
		out = append(out, m)
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"list": out, "total": total, "page": page, "page_size": pageSize}})
}

// Get GET /api/user/repair-services/:id （顾客本人或员工）
func (h *RepairServiceHandler) Get(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	var rr models.RepairRequest
	if err := db.WithContext(database.IdentityCtx(ctx)).
		Where("id = ? AND type = ?", c.Param("id"), repairServiceTypeVal).First(&rr).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "维修服务不存在"})
		return
	}
	userID := middleware.GetUserID(ctx)
	// 双上下文可见性（RS-API-3 / #3656 Rev3）：顾客按本人归属；
	// 商户员工/组合按本商户范围（all）；纯维修师仅可读指派给本人的服务单；
	// 网点/平台/未知 → 403。
	if rr.UserID != userID {
		scope := resolveRepairCallerScope(ctx, database.GetDB().WithContext(ctx))
		if !allowsServiceOrder(&rr, scope) {
			c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "没有操作权限"})
			return
		}
	}
	var fees []models.RepairLogisticsFee
	db.Where("repair_id = ?", rr.ID).Order("leg ASC").Find(&fees)
	var review models.RepairReview
	db.Where("repair_id = ?", rr.ID).First(&review)
	data := gin.H{"repair": rr, "logistics_fees": fees}
	if review.ID != "" {
		data["review"] = review
	}
	// RS-API-3：寄件地址
	// - 历史/异常单带 site → 网点地址（兼容）
	// - #1974 T1（师傅直属商户，2026-09-18）：新单无 site → **商户地址**（用户寄件地址来源）
	if rr.SiteID != "" {
		var site models.Site
		if err := db.Where("id = ?", rr.SiteID).First(&site).Error; err == nil {
			data["site"] = gin.H{
				"id":           site.ID,
				"name":         site.Name,
				"address":      site.Address,
				"contact_name": site.ContactName,
				"phone":        site.Phone,
			}
		}
	}
	// #2122：商户始终返回（新模型：维修师直属商户 → 寄件主地址=商户，不再依赖 site）
	if rr.TenantID != "" {
		var m models.Merchant
		// #2125：容错——部分商户/技师数据的 tenant 值实为其 org_id（06A3E5 实测）
		if err := db.Where("tenant_id = ? OR org_id = ?", rr.TenantID, rr.TenantID).Order("created_at ASC").First(&m).Error; err == nil {
			data["merchant"] = gin.H{
				"id":           m.ID,
				"name":         m.Name,
				"address":      m.Address,
				"contact_name": m.ContactName,
				"phone":        m.ContactPhone,
			}
		}
	}
	// #2122：指派维修师名（寄件面板「收件人」）+ 顾客收件信息（寄回面板目的地）
	if rr.TechnicianID != nil && *rr.TechnicianID != "" {
		names := resolveUserNamesByAnyID(db, []string{*rr.TechnicianID})
		if n := names[*rr.TechnicianID]; n != "" {
			data["technician"] = gin.H{"id": *rr.TechnicianID, "name": n}
		}
	}
	if rr.UserID != "" {
		custName := ""
		custPhone := ""
		if names := resolveUserNamesByAnyID(db, []string{rr.UserID}); names[rr.UserID] != "" {
			custName = names[rr.UserID]
		}
		var cu models.User
		cdb := db.WithContext(database.IdentityCtx(context.Background()))
		if err := cdb.Where("id = ? OR iam_sub = ?", rr.UserID, rr.UserID).First(&cu).Error; err == nil {
			if custName == "" {
				custName = cu.Name
			}
			custPhone = cu.Phone
		}
		custAddr := ""
		if cu.ID != "" {
			var addr models.UserAddress
			if err := cdb.Where("user_id = ?", cu.ID).Order("is_default DESC, created_at DESC").First(&addr).Error; err == nil {
				parts := []string{addr.Province, addr.City, addr.District, addr.Detail}
				nonEmpty := make([]string, 0, len(parts))
				for _, pp := range parts {
					if pp != "" {
						nonEmpty = append(nonEmpty, pp)
					}
				}
				custAddr = strings.Join(nonEmpty, "")
				if addr.RecipientName != "" && custName == "" {
					custName = addr.RecipientName
				}
				if addr.Phone != "" {
					custPhone = addr.Phone
				}
			}
		}
		data["customer"] = gin.H{"name": custName, "phone": custPhone, "address": custAddr}
	}
	// RS-API-4：状态时间线（RS-12 详情规格）
	var timeline []models.RepairRequestRecord
	db.Where("repair_request_id = ?", rr.ID).Order("created_at ASC, id ASC").Find(&timeline)
	// #2120：时间线操作者名（worker_id 双键解析；system 直显）
	workerIDs := make([]string, 0, len(timeline))
	for _, t := range timeline {
		workerIDs = append(workerIDs, t.WorkerID)
	}
	opNames := resolveUserNamesByAnyID(db, workerIDs)
	tl := make([]map[string]interface{}, 0, len(timeline))
	for _, t := range timeline {
		b, _ := json.Marshal(t)
		var m map[string]interface{}
		_ = json.Unmarshal(b, &m)
		op := "系统"
		if t.WorkerID != "" && t.WorkerID != "system" {
			if n := opNames[t.WorkerID]; n != "" {
				op = n
			}
		}
		m["operator"] = op
		tl = append(tl, m)
	}
	data["timeline"] = tl
	// RS-API-5：支付/结算汇总（已付 / 待补缴 / 退款 + 明细）
	var recs []models.OrderPaymentRecord
	db.Where("order_id = ? AND order_type = ?", rr.ID, "repair").Order("created_at ASC").Find(&recs)
	type svcPaymentItem struct {
		ID             string    `json:"id"`
		Kind           string    `json:"kind"` // payment | refund
		Status         string    `json:"status"`
		Amount         int64     `json:"amount_cents"`
		CouponDiscount int64     `json:"coupon_discount_cents"` // #2120：优惠码抵扣（对照订单详情标准）
		Method         string    `json:"method,omitempty"`
		CreatedAt      time.Time `json:"created_at"`
	}
	items := []svcPaymentItem{}
	payIDs := make([]string, 0, len(recs))
	for _, r := range recs {
		m := ""
		if r.Method != nil {
			m = *r.Method
		}
		items = append(items, svcPaymentItem{ID: r.ID, Kind: "payment", Status: r.Status,
			Amount: int64(r.Amount), CouponDiscount: int64(r.CouponDiscount), Method: m, CreatedAt: r.CreatedAt})
		payIDs = append(payIDs, r.ID)
	}
	paymentTotals, err := loadRepairPaymentTotals(db, []string{rr.ID})
	if err != nil {
		log.Printf("[RepairService.Get] load payment totals failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询失败"})
		return
	}
	t := paymentTotals[rr.ID]
	var refundCents int64
	if len(payIDs) > 0 {
		var refunds []models.OrderRefundRecord
		db.Where("payment_record_id IN ?", payIDs).Order("created_at ASC").Find(&refunds)
		for _, rf := range refunds {
			items = append(items, svcPaymentItem{ID: rf.ID, Kind: "refund", Status: rf.Status,
				Amount: int64(rf.Amount), CreatedAt: rf.CreatedAt})
			if rf.Status == "refunded" || rf.Status == "refunding" {
				refundCents += int64(rf.Amount)
			}
		}
	}
	data["payments"] = gin.H{
		"made_cents":              t.PaidCents,
		"cash_paid_cents":         t.CashPaidCents,
		"coupon_discount_cents":   t.CouponDiscountCents,
		"pending_shortfall_cents": t.ShortfallCents,
		"refund_cents":            refundCents,
		"records":                 items,
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": data})
}

// SelectTechnician POST /api/user/repair-services/:id/select-technician
func (h *RepairServiceHandler) SelectTechnician(c *gin.Context) {
	var body struct {
		TechnicianID string `json:"technician_id" binding:"required"`
	}
	if err := c.ShouldBindJSON(&body); err != nil {
		// #2881：绑定失败统一走 bindmsg（必填/类型错误点名字段）
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	rr, ok := loadRepairService(db, c.Param("id"))
	if !ok {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "维修服务不存在"})
		return
	}
	if rr.UserID != middleware.GetUserID(ctx) {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "没有操作权限"})
		return
	}
	if rr.Status != models.RepairReqStatusPendingQuote {
		c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "只有报价前才能选择维修师傅"})
		return
	}
	// #2122：维修师直属商户 → 只回填商户租户，**不再挂靠网点**（清空 site_id）
	tenantID, ok := resolveTechnicianTenant(db, body.TechnicianID)
	if !ok {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "维修师傅不存在"})
		return
	}
	tenantID = normalizeRepairTenant(db, tenantID) // #2248：归属锚 = 商户 org
	if tenantID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "无法确定维修师所属商户（共享租户无法归属），请联系管理员"})
		return
	}
	tid := body.TechnicianID
	if err := db.Model(&models.RepairRequest{}).Where("id = ?", rr.ID).
		Updates(map[string]interface{}{
			"technician_id": tid,
			"site_id":       nil,
			"tenant_id":     tenantID,
			"updated_at":    time.Now(),
		}).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "选择维修师傅失败"})
		return
	}
	appendRepairServiceTimeline(db, rr.ID, middleware.GetUserID(ctx), "technician_selected", "选择维修师")
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"id": rr.ID}})
}

// siteAdminMerchantTenants（#2229）：操作者以 site_admin 身份所属站点对应的「商户（规范化
// tenant）」集合。用于「该单商户的网点管理员」转派授权，以及商户维修服务列表的可见性扩展。
func siteAdminMerchantTenants(db *gorm.DB, operatorSub string) map[string]bool {
	out := map[string]bool{}
	for _, m := range resolveOperatorSiteMemberships(db, operatorSub) {
		roles := m.Roles
		if len(roles) == 0 && m.Role != "" {
			roles = []string{m.Role}
		}
		isAdmin := false
		for _, r := range roles {
			if r == "site_admin" {
				isAdmin = true
				break
			}
		}
		if !isAdmin {
			continue
		}
		var site models.Site
		if err := db.WithContext(database.IdentityCtx(context.Background())).
			Select("tenant_id", "org_id").Where("id = ?", m.SiteID).First(&site).Error; err != nil {
			continue
		}
		if t := normalizeRepairTenant(db, site.TenantID); t != "" {
			out[t] = true
		}
		if t := normalizeRepairTenant(db, site.OrgID); t != "" {
			out[t] = true
		}
	}
	return out
}

// Reassign POST /api/repair-services/:id/reassign（#2229）——网点管理员在询价阶段把维修单
// 转派给本商户其他维修师。规则见 docs/cases/repair-service.md RS-15：
// 线下已取得顾客同意（系统不留痕）；本端点**必填原因**并留痕（时间线 + audit_logs）；
// 仅 pending_quote 可转派，主状态不变（仅归属变更）。
func (h *RepairServiceHandler) Reassign(c *gin.Context) {
	var body struct {
		TechnicianID string `json:"technician_id" binding:"required"`
		Reason       string `json:"reason"`
	}
	if err := c.ShouldBindJSON(&body); err != nil {
		// #2881：绑定失败统一走 bindmsg；业务校验（改派原因）保持在下方独立分支
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	reason := strings.TrimSpace(body.Reason)
	if reason == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请填写原因"})
		return
	}
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	// 按 id + type 载入（授权在下方显式判定：#2229 网点管理员的 {tid, oid} 可能都不等于
	// 叶组织口径的 tenant_id，沿用 staff 作用域读取会误 404）
	var rr models.RepairRequest
	if err := db.WithContext(database.IdentityCtx(ctx)).
		Where("id = ? AND type = ?", c.Param("id"), repairServiceTypeVal).First(&rr).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "维修服务不存在"})
		return
	}
	if rr.Status != models.RepairReqStatusPendingQuote {
		c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "仅待报价的维修单可转派"})
		return
	}

	// 操作者：该单商户的网点管理员（#2229）
	operatorSub := middleware.GetUserID(ctx)
	orderTenant := normalizeRepairTenant(db, rr.TenantID)
	if orderTenant == "" || !siteAdminMerchantTenants(db, operatorSub)[orderTenant] {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "只有本商户的网点管理员才能改派"})
		return
	}

	// 目标：本商户在册维修师（active 档案，见 RS-13）
	targetTenant, found := resolveTechnicianTenant(db, body.TechnicianID)
	if !found || normalizeRepairTenant(db, targetTenant) != orderTenant {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "维修师傅不属于本商户"})
		return
	}
	targetLocal := localUserIDBySub(db, body.TechnicianID)
	if targetLocal == "" {
		targetLocal = body.TechnicianID
	}
	var tpCount int64
	db.WithContext(database.IdentityCtx(ctx)).Model(&models.TechnicianProfile{}).
		Where("user_id = ? AND status = ?", targetLocal, "active").Count(&tpCount)
	if tpCount == 0 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40003, "message": "目标用户不是在职维修师傅"})
		return
	}
	if isAssignedTechnician(&rr, body.TechnicianID, db) {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "已指定维修师傅，请勿重复指定"})
		return
	}

	fromTech := ""
	if rr.TechnicianID != nil {
		fromTech = *rr.TechnicianID
	}
	names := resolveUserNamesByAnyID(db, []string{fromTech, body.TechnicianID})
	fromName := names[fromTech]
	if fromName == "" {
		fromName = fromTech
	}
	toName := names[body.TechnicianID]
	if toName == "" {
		toName = body.TechnicianID
	}

	// 归属变更（同 SelectTechnician 口径：tenant 重规范化 + 无 site 维度）；主状态不变
	if err := db.WithContext(database.IdentityCtx(ctx)).Model(&models.RepairRequest{}).
		Where("id = ?", rr.ID).Updates(map[string]interface{}{
		"technician_id": body.TechnicianID,
		"site_id":       nil,
		"tenant_id":     orderTenant,
		"updated_at":    time.Now(),
	}).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "改派维修师傅失败"})
		return
	}

	// 留痕（#2229 必填原因）：时间线 + 审计
	appendRepairServiceTimeline(db, rr.ID, operatorSub, "reassigned",
		fmt.Sprintf("转派：%s → %s；原因：%s", fromName, toName, reason))
	writeAuditLog(db, rr.TenantID, resolveLocalUserIDAny(db, operatorSub),
		"reassign_repair_service", "repair_service", rr.ID, map[string]interface{}{
			"reason":             reason,
			"from_technician_id": fromTech,
			"to_technician_id":   body.TechnicianID,
		})

	// 通知（#2090：user_id 必须落本地 id）：原师傅 + 新师傅
	codeStr := ""
	if rr.RepairCode != nil {
		codeStr = *rr.RepairCode
	}
	if codeStr == "" {
		codeStr = rr.ID
	}
	if rr.TenantID != "" {
		if fromTech != "" && fromTech != body.TechnicianID {
			services.NotifyStaff(db, rr.TenantID, rr.TenantID, resolveLocalUserIDAny(db, fromTech), "repair",
				"维修单已转派",
				fmt.Sprintf("维修单（%s）已转派给其他维修师；原因：%s", codeStr, reason),
				rr.ID, "repair_service", "repair_svc_reassign")
		}
		services.NotifyStaff(db, rr.TenantID, rr.TenantID, resolveLocalUserIDAny(db, body.TechnicianID), "repair",
			"收到转派维修单",
			fmt.Sprintf("有一张维修单（%s）转派给您，请及时报价。", codeStr),
			rr.ID, "repair_service", "repair_svc_reassign")
	}

	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{
		"id": rr.ID, "technician_id": body.TechnicianID, "status": rr.Status,
	}})
}

// parseFlexibleCents accepts omitted/null/empty-string/0 as 0; integer JSON numbers otherwise.
// Non-integer / non-empty-string forms return an error (mapped to the handler's 40002 message).
func parseFlexibleCents(raw json.RawMessage) (int64, error) {
	s := strings.TrimSpace(string(raw))
	if s == "" || s == "null" {
		return 0, nil
	}
	if strings.HasPrefix(s, "\"") {
		var str string
		if err := json.Unmarshal(raw, &str); err != nil {
			return 0, err
		}
		if strings.TrimSpace(str) == "" {
			return 0, nil
		}
		return 0, fmt.Errorf("non-empty string amount")
	}
	var n int64
	if err := json.Unmarshal(raw, &n); err != nil {
		return 0, err
	}
	return n, nil
}

// Quote POST /api/repair-services/:id/quote （师傅/员工）
func (h *RepairServiceHandler) Quote(c *gin.Context) {
	var body struct {
		QuoteRepairCents    int64           `json:"quote_repair_cents"`
		QuoteLogisticsCents json.RawMessage `json:"quote_logistics_cents"`
		QuoteMaterialCents  int64           `json:"quote_material_cents"` // #2085 料钱
	}
	if err := c.ShouldBindJSON(&body); err != nil {
		// #2881：绑定失败统一走 bindmsg
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	// #3727：物流费/上门费预估接受省略/null/""/0 并归一为 0；负数/非法类型拒绝
	logisticsCents, logiErr := parseFlexibleCents(body.QuoteLogisticsCents)
	if body.QuoteRepairCents < 0 || body.QuoteMaterialCents < 0 || logiErr != nil || logisticsCents < 0 {
		// #2881：业务校验保持 40002 + 中文可行动文案（非绑定失败，不走 bindmsg）
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "报价金额不正确"})
		return
	}
	ctx := c.Request.Context()
	role := middleware.GetRole(ctx)
	if !isRepairStaffRole(role) {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "没有操作权限"})
		return
	}
	db := database.GetDB().WithContext(ctx)
	rr, ok := loadRepairService(db, c.Param("id"))
	if !ok {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "维修服务不存在"})
		return
	}
	if rr.Status != models.RepairReqStatusPendingQuote {
		c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "只有待报价状态才能报价"})
		return
	}
	// 报价必须先选师（才有网点/租户归属），且操作者须属该网点（F1）
	if !repairServiceStaffAllowed(rr, ctx) {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "没有操作权限"})
		return
	}
	now := time.Now()
	updates := map[string]interface{}{
		"quote_repair_cents":    models.Cents(body.QuoteRepairCents),
		"quote_logistics_cents": models.Cents(logisticsCents),
		"quote_material_cents":  models.Cents(body.QuoteMaterialCents), // #2085
		"quote_status":          "pending",
		"status":                models.RepairReqStatusPendingPay,
		"updated_at":            now,
	}
	if rr.TechnicianID == nil {
		// 报价人即维修师（本地用户 id 缺省时回落 IAM sub）
		localID := localUserIDBySub(db, middleware.GetUserID(ctx))
		if localID == "" {
			localID = middleware.GetUserID(ctx)
		}
		updates["technician_id"] = localID
	}
	if err := db.Model(&models.RepairRequest{}).Where("id = ?", rr.ID).Updates(updates).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "提交报价失败"})
		return
	}
	appendRepairServiceTimeline(db, rr.ID, middleware.GetUserID(ctx), "quoted",
		fmt.Sprintf("报价：修理费 %s 元，料钱 %s 元，物流费/上门费预估 %s 元", yuanCents(body.QuoteRepairCents), yuanCents(body.QuoteMaterialCents), yuanCents(logisticsCents)))
	// #2090：通知顾客（报价已提交，请查看并支付）
	if rr.TenantID != "" {
		customerID := localUserIDBySub(db, rr.UserID)
		if customerID == "" {
			customerID = rr.UserID
		}
		codeStr := ""
		if rr.RepairCode != nil {
			codeStr = *rr.RepairCode
		}
		services.NotifyCustomer(db, rr.TenantID, customerID, "repair", "您的维修单已报价",
			fmt.Sprintf("维修单（%s）已报价，请查看并确认支付。", codeStr), rr.ID, "repair_service", "repair_svc_review")
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{
		"id":      rr.ID,
		"status":  models.RepairReqStatusPendingPay,
		"payable": body.QuoteRepairCents + body.QuoteMaterialCents + logisticsCents,
	}})
}

// AcceptQuote POST /api/user/repair-services/:id/accept （用户接受报价，随后调用 /pay/prepay）
func (h *RepairServiceHandler) AcceptQuote(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	rr, ok := loadRepairService(db, c.Param("id"))
	if !ok {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "维修服务不存在"})
		return
	}
	if rr.UserID != middleware.GetUserID(ctx) {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "没有操作权限"})
		return
	}
	if rr.Status != models.RepairReqStatusPendingPay || rr.QuoteStatus != "pending" {
		c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "没有可接受的待处理报价"})
		return
	}
	if err := db.Model(&models.RepairRequest{}).Where("id = ?", rr.ID).
		Updates(map[string]interface{}{"quote_status": "accepted", "updated_at": time.Now()}).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "接受报价失败"})
		return
	}
	amount, msg := repairServicePaymentAmount(rr)
	if msg != "" {
		c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": msg})
		return
	}
	appendRepairServiceTimeline(db, rr.ID, middleware.GetUserID(ctx), "quote_accepted", "用户接受报价")
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"id": rr.ID, "payable_cents": amount}})
}

// repairQuoteDeclineReasons 拒绝理由枚举 → 中文（#2093；前端同枚举）
var repairQuoteDeclineReasons = map[string]string{
	"too_expensive": "太贵了",
	"found_other":   "已找别人修了",
	"solved":        "问题已解决",
	"other":         "其他",
}

// DeclineQuote POST /api/user/repair-services/:id/quote/decline （用户拒绝报价，终态 cancelled）
// #2093：仅 pending_payment + quote_status=pending 可拒；无支付发生 → 无退款；通知师傅。
func (h *RepairServiceHandler) DeclineQuote(c *gin.Context) {
	var body struct {
		Reason string `json:"reason"`
		Note   string `json:"note"`
	}
	if err := c.ShouldBindJSON(&body); err != nil {
		// #2881：绑定失败统一走 bindmsg；拒单原因枚举是业务校验（下一分支）
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	reasonLabel, ok := repairQuoteDeclineReasons[body.Reason]
	if !ok {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "拒绝原因不正确"})
		return
	}
	if len([]rune(body.Note)) > 200 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "备注过长，最多 200 字"})
		return
	}

	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	rr, okLoad := loadRepairService(db, c.Param("id"))
	if !okLoad {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "维修服务不存在"})
		return
	}
	if rr.UserID != middleware.GetUserID(ctx) {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "没有操作权限"})
		return
	}
	if rr.Status != models.RepairReqStatusPendingPay || rr.QuoteStatus != "pending" {
		c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "没有可拒绝的待处理报价"})
		return
	}

	updates := map[string]interface{}{
		"status":               models.RepairReqStatusCancelled,
		"quote_status":         "declined",
		"quote_decline_reason": body.Reason,
		"updated_at":           time.Now(),
	}
	if body.Note != "" {
		updates["quote_decline_note"] = body.Note
	}
	if err := db.Model(&models.RepairRequest{}).Where("id = ?", rr.ID).Updates(updates).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "拒绝报价失败"})
		return
	}

	comment := "用户拒绝报价：" + reasonLabel
	if body.Note != "" {
		comment += "（" + body.Note + "）"
	}
	appendRepairServiceTimeline(db, rr.ID, middleware.GetUserID(ctx), "quote_declined", comment)

	// #2090/#2093：通知师傅（报价被拒绝，含理由）
	if rr.TenantID != "" && rr.TechnicianID != nil && *rr.TechnicianID != "" {
		codeStr := ""
		if rr.RepairCode != nil {
			codeStr = *rr.RepairCode
		}
		services.NotifyStaff(db, rr.TenantID, rr.TenantID, *rr.TechnicianID, "repair", "报价被拒绝",
			fmt.Sprintf("维修单（%s）的报价被顾客拒绝（%s），服务已关闭。", codeStr, reasonLabel), rr.ID, "repair_service", "repair_svc_declined")
	}

	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"id": rr.ID, "status": models.RepairReqStatusCancelled}})
}

// Ship POST /api/user/repair-services/:id/ship （用户寄出，填写物流单号）
func (h *RepairServiceHandler) Ship(c *gin.Context) {
	var body struct {
		TrackingCompany string `json:"tracking_company"`
		TrackingNumber  string `json:"tracking_number" binding:"required"`
	}
	if err := c.ShouldBindJSON(&body); err != nil {
		// #2881：绑定失败统一走 bindmsg（物流单号必填由 binding tag 保证）
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	rr, ok := loadRepairService(db, c.Param("id"))
	if !ok {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "维修服务不存在"})
		return
	}
	if rr.UserID != middleware.GetUserID(ctx) {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "没有操作权限"})
		return
	}
	if rr.Status != models.RepairReqStatusPaid {
		c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "只有支付后才能发货"})
		return
	}
	if err := db.Model(&models.RepairRequest{}).Where("id = ?", rr.ID).
		Updates(map[string]interface{}{
			"tracking_company": body.TrackingCompany,
			"tracking_number":  body.TrackingNumber,
			"status":           models.RepairReqStatusShipping,
			"updated_at":       time.Now(),
		}).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "更新物流信息失败"})
		return
	}
	appendRepairServiceTimeline(db, rr.ID, middleware.GetUserID(ctx), "shipped", "用户寄出 "+body.TrackingNumber)
	code := ""
	if rr.RepairCode != nil {
		code = *rr.RepairCode
	}
	if rr.TechnicianID != nil {
		services.NotifyStaff(db, rr.TenantID, rr.TenantID, *rr.TechnicianID, "repair", "顾客已寄出",
			"维修单（"+code+"）顾客已寄出乐器，请留意收货并拍照确认。", rr.ID, "repair_service", "repair_svc_receive")
	}
	actionData := fmt.Sprintf(`{"repair_id":%q}`, rr.ID)
	services.NotifyMerchantAdmins(db, rr.TenantID, "repair", "顾客已寄出",
		"维修单（"+code+"）顾客已寄出乐器，请留意收货。", rr.ID, "repair_service", "info", &actionData)
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"id": rr.ID, "status": models.RepairReqStatusShipping}})
}

// Receive POST /api/repair-services/:id/receive （#2116 收货确认：拍照留档）
// 双路径：维修师本人收货 → repairing；商户直属员工代收 → pending_repair（待师傅「开始维修」）。
func (h *RepairServiceHandler) Receive(c *gin.Context) {
	var body struct {
		Photos []string `json:"photos"`
	}
	if err := c.ShouldBindJSON(&body); err != nil {
		// #2881：绑定失败统一走 bindmsg；拍照留档是业务校验（下一分支）
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	if len(body.Photos) == 0 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请先拍照留档"})
		return
	}
	if len(body.Photos) > 9 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "收货照片最多 9 张"})
		return
	}
	ctx := c.Request.Context()
	if !isRepairStaffRole(middleware.GetRole(ctx)) {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "没有操作权限"})
		return
	}
	db := database.GetDB().WithContext(ctx)
	rr, ok := loadRepairService(db, c.Param("id"))
	if !ok {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "维修服务不存在"})
		return
	}
	if rr.Status != models.RepairReqStatusShipping {
		c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "当前状态不可收货确认"})
		return
	}
	uid := middleware.GetUserID(ctx)
	isTech := isAssignedTechnician(rr, uid, db)
	newStatus := models.RepairReqStatusPendingRepair
	timelineType := "received_by_staff"
	timelineMsg := "网点员工代收货（拍照留档），待维修师开始维修"
	if isTech {
		newStatus = models.RepairReqStatusRepairing
		timelineType = "received_by_tech"
		timelineMsg = "维修师确认收货（拍照留档）"
	} else if !repairServiceStaffAllowed(rr, ctx) {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "没有操作权限"})
		return
	}
	photosJSON, _ := json.Marshal(body.Photos)
	now := time.Now()
	if err := db.Model(&models.RepairRequest{}).Where("id = ?", rr.ID).
		Updates(map[string]interface{}{
			"status":         newStatus,
			"receive_photos": string(photosJSON),
			"received_by":    uid,
			"received_at":    now,
			"updated_at":     now,
		}).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "记录收货失败"})
		return
	}
	appendRepairServiceTimeline(db, rr.ID, uid, timelineType, timelineMsg)
	if !isTech && rr.TechnicianID != nil {
		code := ""
		if rr.RepairCode != nil {
			code = *rr.RepairCode
		}
		services.NotifyStaff(db, rr.TenantID, rr.TenantID, *rr.TechnicianID, "repair", "网点已代收货",
			"维修单（"+code+"）乐器已由网点代收，请打开维修单点击「开始维修」。", rr.ID, "repair_service", "repair_svc_start")
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"id": rr.ID, "status": newStatus}})
}

// Start POST /api/repair-services/:id/start （#2116：代收后维修师本人开始维修）
func (h *RepairServiceHandler) Start(c *gin.Context) {
	ctx := c.Request.Context()
	uid := middleware.GetUserID(ctx)
	db := database.GetDB().WithContext(ctx)
	rr, ok := loadRepairService(db, c.Param("id"))
	if !ok {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "维修服务不存在"})
		return
	}
	if rr.Status != models.RepairReqStatusPendingRepair {
		c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "仅待维修状态可开始维修"})
		return
	}
	if !isAssignedTechnician(rr, uid, db) {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "仅维修师本人可开始维修"})
		return
	}
	if err := db.Model(&models.RepairRequest{}).Where("id = ?", rr.ID).
		Updates(map[string]interface{}{"status": models.RepairReqStatusRepairing, "updated_at": time.Now()}).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "开始维修失败"})
		return
	}
	appendRepairServiceTimeline(db, rr.ID, uid, "repair_started", "维修师开始维修")
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"id": rr.ID, "status": models.RepairReqStatusRepairing}})
}

// AddLegFee POST /api/repair-services/:id/legs （员工实填某段物流费）
// 请求体：{leg, logistics_fee_cents}（契约见 RS-07）
func (h *RepairServiceHandler) AddLegFee(c *gin.Context) {
	var body struct {
		Leg               int             `json:"leg" binding:"required"`
		LogisticsFeeCents json.RawMessage `json:"logistics_fee_cents"`
	}
	if err := c.ShouldBindJSON(&body); err != nil {
		// #2881：绑定失败统一走 bindmsg；段数/金额是业务校验（下一分支）
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	// #3727：上门费金额接受省略/null/""/0 并归一为 0；负数/非法类型保持既有错误文案
	legFeeCents, legFeeErr := parseFlexibleCents(body.LogisticsFeeCents)
	if body.Leg < 1 || legFeeErr != nil || legFeeCents < 0 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "上门费金额不正确"})
		return
	}
	ctx := c.Request.Context()
	if !isRepairStaffRole(middleware.GetRole(ctx)) {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "没有操作权限"})
		return
	}
	db := database.GetDB().WithContext(ctx)
	rr, ok := loadRepairService(db, c.Param("id"))
	if !ok {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "维修服务不存在"})
		return
	}
	if !repairServiceStaffAllowed(rr, ctx) {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "没有操作权限"})
		return
	}
	switch rr.Status {
	case models.RepairReqStatusShipping, models.RepairReqStatusPendingRepair, models.RepairReqStatusRepairing, models.RepairReqStatusDoneRepair, models.RepairReqStatusPaid:
	default:
		c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "当前状态不允许收取上门费"})
		return
	}
	fee := models.RepairLogisticsFee{
		ID:          uuid.New().String(),
		RepairID:    rr.ID,
		Leg:         body.Leg,
		AmountCents: models.Cents(legFeeCents),
		FilledBy:    middleware.GetUserID(ctx),
		CreatedAt:   time.Now(),
	}
	if err := db.Create(&fee).Error; err != nil {
		log.Printf("[RepairService.AddLegFee] create failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "添加上门费失败"})
		return
	}
	appendRepairServiceTimeline(db, rr.ID, middleware.GetUserID(ctx), "leg_fee",
		fmt.Sprintf("第 %d 段物流费 %s 元", body.Leg, yuanCents(legFeeCents)))
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"id": fee.ID}})
}

// Adjust POST /api/repair-services/:id/adjust （师傅加价）
// 请求体（RS-06，#3622/#3720）：{new_quote_cents（新修理费总价，不含物流）, adjust_labor_cents?,
// adjust_material_cents?, adjust_logistics_cents?（新物流费，全量含原预估，可空回落 quote_logistics_cents；旧 payload 显式传入时同样落库）,
// adjust_type（mandatory|optional）, adjust_note（加价说明，≤200 字）,
// incurred_cents（必选必填：已产生检测/前置工时费；可选须省略或 0）}
func (h *RepairServiceHandler) Adjust(c *gin.Context) {
	var body struct {
		NewQuoteCents        int64  `json:"new_quote_cents" binding:"required"`
		AdjustLaborCents     *int64 `json:"adjust_labor_cents"`
		AdjustMaterialCents  *int64 `json:"adjust_material_cents"`
		AdjustLogisticsCents *int64 `json:"adjust_logistics_cents"`
		IncurredCents        *int64 `json:"incurred_cents"`
		AdjustType           string `json:"adjust_type" binding:"required"`
		AdjustNote           string `json:"adjust_note" binding:"required"`
	}
	if err := c.ShouldBindJSON(&body); err != nil {
		// #2881：绑定失败统一走 bindmsg；金额关系是业务校验（下一分支）
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	// 先保留原有金额负数检查（既有断言命中原文案），再做类型/说明/工时费校验。
	if body.NewQuoteCents < 0 || (body.IncurredCents != nil && *body.IncurredCents < 0) {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "新报价与实际发生费用不能为空"})
		return
	}
	// #3662：拆分加价校验（工时费/物料费成对提供；旧 payload 两者皆缺则保持 #3622 旧语义）。
	splitPresent := body.AdjustLaborCents != nil || body.AdjustMaterialCents != nil
	if splitPresent {
		if body.AdjustLaborCents == nil || body.AdjustMaterialCents == nil {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请同时填写工时费与物料费"})
			return
		}
		if *body.AdjustLaborCents < 0 || *body.AdjustMaterialCents < 0 {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "工时费与物料费不能为负"})
			return
		}
		if *body.AdjustLaborCents <= 0 {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请填写正确的工时费"})
			return
		}
		if body.NewQuoteCents != *body.AdjustLaborCents+*body.AdjustMaterialCents {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "新总价与工时费、物料费之和不一致"})
			return
		}
	}
	if body.AdjustType != models.RepairAdjustTypeMandatory && body.AdjustType != models.RepairAdjustTypeOptional {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请选择加价类型（必选加价或可选增项）"})
		return
	}
	note := strings.TrimSpace(body.AdjustNote)
	if note == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请填写加价说明"})
		return
	}
	if utf8.RuneCountInString(note) > 200 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "加价说明最多 200 字"})
		return
	}
	if body.AdjustType == models.RepairAdjustTypeMandatory {
		if body.IncurredCents == nil || *body.IncurredCents == 0 {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "必选加价必须填写已产生检测/前置工时费"})
			return
		}
		if *body.IncurredCents < 0 {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "已产生工时费不能为负"})
			return
		}
		if *body.IncurredCents > body.NewQuoteCents {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "已产生工时费不能超过新报价"})
			return
		}
	} else if body.IncurredCents != nil && *body.IncurredCents != 0 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "可选增项无需填写已产生工时费"})
		return
	}
	ctx := c.Request.Context()
	if !isRepairStaffRole(middleware.GetRole(ctx)) {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "没有操作权限"})
		return
	}
	db := database.GetDB().WithContext(ctx)
	rr, ok := loadRepairService(db, c.Param("id"))
	if !ok {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "维修服务不存在"})
		return
	}
	if !repairServiceStaffAllowed(rr, ctx) {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "没有操作权限"})
		return
	}
	// #2116 修订（用户裁定）：加价只能在**收货之后维修中**发起——
	// 原口径 shipping 可加价是收货环节缺失时期的过渡（发现加价点的前提是已实物收货开修）。
	switch rr.Status {
	case models.RepairReqStatusRepairing:
	default:
		c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "只有物流中或维修中才能调整费用"})
		return
	}
	if rr.QuoteRepairCents == nil {
		c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "缺少报价"})
		return
	}
	// #3681：已接受过加价（初始报价接受时 adjusted_quote_cents 为 NULL，不误封首轮）后禁止再次 adjust。
	if repairServiceHasAcceptedAdjust(rr) {
		c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "该维修单已接受过加价，不能再次发起加价"})
		return
	}
	// #3720：加价后新物流费不得为负（全量绝对值，含原预估）。
	if body.AdjustLogisticsCents != nil && *body.AdjustLogisticsCents < 0 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "物流费不能为负"})
		return
	}
	// #3681/#3720：全量新总价不得低于当前有效基准（原报价全量合计，含物流费预估）；等于允许，允许内部结构调整。
	originalFullTotal := repairServiceOriginalFullTotal(rr)
	effectiveLogistics := int64(repairServiceQuoteLogisticsCents(rr))
	if body.AdjustLogisticsCents != nil {
		effectiveLogistics = *body.AdjustLogisticsCents
	}
	var newFullTotal int64
	if splitPresent {
		newFullTotal = *body.AdjustLaborCents + *body.AdjustMaterialCents + effectiveLogistics
	} else {
		newFullTotal = body.NewQuoteCents + int64(repairServiceMaterialCents(rr)) + effectiveLogistics
	}
	if newFullTotal < originalFullTotal {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": fmt.Sprintf("新总价不能低于原报价合计（¥%s）", yuanCents(originalFullTotal))})
		return
	}
	updates := map[string]interface{}{
		"adjust_type":          body.AdjustType,
		"adjust_note":          note,
		"adjusted_quote_cents": models.Cents(body.NewQuoteCents),
		"quote_status":         "pending",
		"status":               models.RepairReqStatusAdjustPending,
		"updated_at":           time.Now(),
	}
	if splitPresent {
		updates["adjust_labor_cents"] = models.Cents(*body.AdjustLaborCents)
		updates["adjust_material_cents"] = models.Cents(*body.AdjustMaterialCents)
	} else {
		// 旧 payload：两拆分列保持 NULL，结算/展示走历史口径（显式 adjust_logistics_cents 仍落库）。
		updates["adjust_labor_cents"] = nil
		updates["adjust_material_cents"] = nil
	}
	if body.AdjustLogisticsCents != nil {
		updates["adjust_logistics_cents"] = models.Cents(*body.AdjustLogisticsCents)
	} else {
		// 未传字段：保持 NULL，读取回落 quote_logistics_cents（显式传入时已落库，含旧 payload）。
		updates["adjust_logistics_cents"] = nil
	}
	var incurredResp int64
	if body.AdjustType == models.RepairAdjustTypeMandatory {
		updates["incurred_repair_cents"] = models.Cents(*body.IncurredCents)
		incurredResp = *body.IncurredCents
	} else {
		// 可选增项：清掉历史 incurred，避免误用于结算。
		updates["incurred_repair_cents"] = nil
	}
	if err := db.Model(&models.RepairRequest{}).Where("id = ?", rr.ID).
		Updates(updates).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "提交费用调整失败"})
		return
	}
	// 用户继续时应付**差价**，非全额（#3720 统一 = 全量新总价 − 原报价全量合计）。
	diff := newFullTotal - originalFullTotal
	if diff < 0 {
		diff = 0
	}
	codeStr := ""
	if rr.RepairCode != nil {
		codeStr = *rr.RepairCode
	}
	if body.AdjustType == models.RepairAdjustTypeMandatory {
		if splitPresent {
			appendRepairServiceTimeline(db, rr.ID, middleware.GetUserID(ctx), "adjust_requested",
				fmt.Sprintf("发起必选加价：新工时费 %s 元，新物料费 %s 元，新物流费 %s 元，新总价 %s 元，已产生检测/前置工时费 %s 元，说明：%s",
					yuanCents(*body.AdjustLaborCents), yuanCents(*body.AdjustMaterialCents),
					yuanCents(effectiveLogistics), yuanCents(newFullTotal), yuanCents(incurredResp), note))
		} else {
			appendRepairServiceTimeline(db, rr.ID, middleware.GetUserID(ctx), "adjust_requested",
				fmt.Sprintf("发起必选加价：新总价 %s 元，已产生检测/前置工时费 %s 元，说明：%s",
					yuanCents(body.NewQuoteCents), yuanCents(incurredResp), note))
		}
		if rr.TenantID != "" {
			customerID := localUserIDBySub(db, rr.UserID)
			if customerID == "" {
				customerID = rr.UserID
			}
			notifyContent := fmt.Sprintf("维修单（%s）有新的必选加价申请：%s。同意需补差价，拒绝将终止维修并按已产生检测/前置工时费结算退款。", codeStr, note)
			if splitPresent {
				notifyContent = fmt.Sprintf("维修单（%s）有新的必选加价申请：工时费 %s 元、物料费 %s 元、物流费 %s 元、新总价 %s 元，说明：%s。同意需补差价，拒绝将终止维修并按已产生检测/前置工时费结算退款。",
					codeStr, yuanCents(*body.AdjustLaborCents), yuanCents(*body.AdjustMaterialCents),
					yuanCents(effectiveLogistics), yuanCents(newFullTotal), note)
			}
			services.NotifyCustomer(db, rr.TenantID, customerID, "repair", "维修单有新的加价申请",
				notifyContent, rr.ID, "repair_service", "repair_svc_adjust")
		}
	} else {
		if splitPresent {
			appendRepairServiceTimeline(db, rr.ID, middleware.GetUserID(ctx), "adjust_requested",
				fmt.Sprintf("发起可选增项：新工时费 %s 元，新物料费 %s 元，新物流费 %s 元，新总价 %s 元，说明：%s",
					yuanCents(*body.AdjustLaborCents), yuanCents(*body.AdjustMaterialCents),
					yuanCents(effectiveLogistics), yuanCents(newFullTotal), note))
		} else {
			appendRepairServiceTimeline(db, rr.ID, middleware.GetUserID(ctx), "adjust_requested",
				fmt.Sprintf("发起可选增项：新总价 %s 元，说明：%s", yuanCents(body.NewQuoteCents), note))
		}
		// #2090：通知顾客（加价待确认）
		if rr.TenantID != "" {
			customerID := localUserIDBySub(db, rr.UserID)
			if customerID == "" {
				customerID = rr.UserID
			}
			notifyContent := fmt.Sprintf("维修单（%s）有新的可选增项申请：%s。同意需补差价，拒绝仍按原报价继续基础维修。", codeStr, note)
			if splitPresent {
				notifyContent = fmt.Sprintf("维修单（%s）有新的可选增项申请：工时费 %s 元、物料费 %s 元、物流费 %s 元、新总价 %s 元，说明：%s。同意需补差价，拒绝仍按原报价继续基础维修。",
					codeStr, yuanCents(*body.AdjustLaborCents), yuanCents(*body.AdjustMaterialCents),
					yuanCents(effectiveLogistics), yuanCents(newFullTotal), note)
			}
			services.NotifyCustomer(db, rr.TenantID, customerID, "repair", "维修单有新的加价申请",
				notifyContent, rr.ID, "repair_service", "repair_svc_adjust")
		}
	}
	respData := gin.H{
		"id": rr.ID, "status": models.RepairReqStatusAdjustPending,
		"payable_cents": diff, "incurred_cents": incurredResp,
		"adjust_type": body.AdjustType, "adjust_note": note,
		"new_quote_cents":        body.NewQuoteCents,
		"adjust_logistics_cents": effectiveLogistics,
		"new_total_cents":        newFullTotal,
	}
	if splitPresent {
		respData["adjust_labor_cents"] = *body.AdjustLaborCents
		respData["adjust_material_cents"] = *body.AdjustMaterialCents
	} else {
		respData["adjust_labor_cents"] = nil
		respData["adjust_material_cents"] = nil
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": respData})
}

// AdjustAccept POST /api/user/repair-services/:id/adjust/accept
// 用户同意加价 → 保留 adjust_pending（前端调用 /pay/prepay 支付**差价**，回调置 repairing）
func (h *RepairServiceHandler) AdjustAccept(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	rr, ok := loadRepairService(db, c.Param("id"))
	if !ok {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "维修服务不存在"})
		return
	}
	if rr.UserID != middleware.GetUserID(ctx) {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "没有操作权限"})
		return
	}
	if rr.Status != models.RepairReqStatusAdjustPending {
		c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "没有待处理的费用调整"})
		return
	}
	if err := db.Model(&models.RepairRequest{}).Where("id = ?", rr.ID).
		Updates(map[string]interface{}{"quote_status": "accepted", "updated_at": time.Now()}).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "接受费用调整失败"})
		return
	}
	payable, msg := repairServicePaymentAmount(rr)
	if msg != "" {
		c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": msg})
		return
	}
	acceptComment := "用户同意加价"
	switch rr.AdjustType {
	case models.RepairAdjustTypeMandatory:
		acceptComment = "同意必选加价"
	case models.RepairAdjustTypeOptional:
		acceptComment = "同意可选增项"
	}
	appendRepairServiceTimeline(db, rr.ID, middleware.GetUserID(ctx), "adjust_accepted", acceptComment)
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"id": rr.ID, "status": rr.Status, "payable_cents": payable}})
}

// AdjustDecline POST /api/user/repair-services/:id/adjust/decline
// 用户拒绝加价（#3622 RS-06）：
//   - 可选增项 → 不执行增项，继续按原报价维修（status=repairing, action=continue）；
//   - 必选加价（及历史空类型）→ 终止维修待发回（status=done_repair, action=stopped），
//     结算修理费基准 = incurred_cents（扣除已产生检测/前置工时费）。
func (h *RepairServiceHandler) AdjustDecline(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	rr, ok := loadRepairService(db, c.Param("id"))
	if !ok {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "维修服务不存在"})
		return
	}
	if rr.UserID != middleware.GetUserID(ctx) {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "没有操作权限"})
		return
	}
	if rr.Status != models.RepairReqStatusAdjustPending {
		c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "没有待处理的费用调整"})
		return
	}
	newStatus := models.RepairReqStatusDoneRepair
	action := "stopped"
	comment := "用户拒绝必选加价，停止修理并按已产生工时费结算"
	if rr.AdjustType == models.RepairAdjustTypeOptional {
		newStatus = models.RepairReqStatusRepairing
		action = "continue"
		comment = "用户拒绝可选增项，继续按原报价维修"
	}
	if err := db.Model(&models.RepairRequest{}).Where("id = ?", rr.ID).
		Updates(map[string]interface{}{
			"quote_status": "declined",
			"status":       newStatus,
			"updated_at":   time.Now(),
		}).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "拒绝费用调整失败"})
		return
	}
	appendRepairServiceTimeline(db, rr.ID, middleware.GetUserID(ctx), "adjust_declined", comment)
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"id": rr.ID, "status": newStatus, "action": action}})
}

// Complete POST /api/repair-services/:id/complete （师傅完工；契约见 RS-07）
func (h *RepairServiceHandler) Complete(c *gin.Context) {
	ctx := c.Request.Context()
	if !isRepairStaffRole(middleware.GetRole(ctx)) {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "没有操作权限"})
		return
	}
	db := database.GetDB().WithContext(ctx)
	rr, ok := loadRepairService(db, c.Param("id"))
	if !ok {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "维修服务不存在"})
		return
	}
	if !repairServiceStaffAllowed(rr, ctx) {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "没有操作权限"})
		return
	}
	switch rr.Status {
	case models.RepairReqStatusRepairing: // #2116：收货后才可完成修理（shipping 直达完成已关闭）
	default:
		c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "当前状态无法完成维修"})
		return
	}
	// #3673：完成修理必须拍照留痕（≥1、≤9）；照片校验在权限/租户/状态之后，
	// 保持既有 403/404/409 语义。
	var body struct {
		Photos []string `json:"photos"`
	}
	if err := c.ShouldBindJSON(&body); err != nil && !errors.Is(err, io.EOF) {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	if len(body.Photos) == 0 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请先拍照留档"})
		return
	}
	if len(body.Photos) > 9 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "维修照片最多 9 张"})
		return
	}
	uid := middleware.GetUserID(ctx)
	if err := db.Transaction(func(tx *gorm.DB) error {
		if err := tx.Model(&models.RepairRequest{}).Where("id = ?", rr.ID).
			Updates(map[string]interface{}{"status": models.RepairReqStatusDoneRepair, "updated_at": time.Now()}).Error; err != nil {
			return err
		}
		return appendRepairServiceTimelineWithPhotos(tx, rr.ID, uid, "repair_completed", "师傅完成修理", body.Photos)
	}); err != nil {
		log.Printf("[RepairService.Complete] tx failed for %s: %v", rr.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "完成维修失败"})
		return
	}
	code := ""
	if rr.RepairCode != nil {
		code = *rr.RepairCode
	}
	services.NotifyCustomer(db, rr.TenantID, resolveLocalUserIDAny(db, rr.UserID), "repair", "维修完成",
		"您的维修单（"+code+"）已完成修理，待网点发回结算。", rr.ID, "repair_service", "info")
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"id": rr.ID, "status": models.RepairReqStatusDoneRepair}})
}

// Dispatch POST /api/repair-services/:id/dispatch （员工发回末段 + 结算，多退少补）
func (h *RepairServiceHandler) Dispatch(c *gin.Context) {
	var body struct {
		TrackingCompany   string          `json:"tracking_company"`
		TrackingNumber    string          `json:"tracking_number" binding:"required"`
		LogisticsFeeCents json.RawMessage `json:"logistics_fee_cents"`
	}
	if err := c.ShouldBindJSON(&body); err != nil {
		// #2881：绑定失败统一走 bindmsg；发回物流单号必填由 binding tag 保证
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	// #3727：末段物流费/上门费接受省略/null/""/0 并归一为 0；负数/非法类型拒绝
	dispatchFeeCents, dispatchFeeErr := parseFlexibleCents(body.LogisticsFeeCents)
	if dispatchFeeErr != nil || dispatchFeeCents < 0 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "物流费/上门费金额不正确"})
		return
	}
	ctx := c.Request.Context()
	if !isRepairStaffRole(middleware.GetRole(ctx)) {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "没有操作权限"})
		return
	}
	db := database.GetDB().WithContext(ctx)
	rr, ok := loadRepairService(db, c.Param("id"))
	if !ok {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "维修服务不存在"})
		return
	}
	if rr.Status != models.RepairReqStatusDoneRepair {
		c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "只有维修完成后才能派发"})
		return
	}
	if !repairServiceStaffAllowed(rr, ctx) {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "没有操作权限"})
		return
	}
	now := time.Now()

	// 实际应付 = 修理费基准 + 料钱 + Σ各段实填物流费（含本次末段费）（#2085）
	// 注意：SUM(numeric) 经 lib/pq 返回 float64，models.Cents.Scan(float64) 会按
	// 「元」再 ×100（cents.go）→ 必须先落 int64 再转换，否则金额放大 100 倍。
	var legsTotalInt int64
	db.Model(&models.RepairLogisticsFee{}).Where("repair_id = ?", rr.ID).
		Select("COALESCE(SUM(amount_cents), 0)").Scan(&legsTotalInt)
	legsTotal := models.Cents(legsTotalInt) + models.Cents(dispatchFeeCents)

	var prepaidInt int64
	db.Model(&models.OrderPaymentRecord{}).
		Where("order_id = ? AND order_type = ? AND type = ? AND status = ?", rr.ID, "repair", "payment", "paid").
		Select("COALESCE(SUM(amount), 0)").Scan(&prepaidInt)
	prepaid := models.Cents(prepaidInt)
	// #2096：优惠折扣不计入结算 actual——否则结算按原价口径会把
	// 顾客已享的优惠码折扣在「多退少补」中吞掉（白用）。
	var couponDiscountInt int64
	db.Model(&models.OrderPaymentRecord{}).
		Where("order_id = ? AND order_type = ? AND type = ? AND status = ?", rr.ID, "repair", "payment", "paid").
		Select("COALESCE(SUM(coupon_discount), 0)").Scan(&couponDiscountInt)
	actual := repairServiceActualCents(rr, legsTotal) - models.Cents(couponDiscountInt)

	result := gin.H{"id": rr.ID, "status": models.RepairReqStatusClosed,
		"actual_cents": actual, "prepaid_cents": prepaid}

	// 退款是不可回滚的外部调用 → **先执行**；失败即中止（不写任何 DB、不闭单），
	// 订单保持 done_repair 可重试。out_refund_no 稳定（`repair_re_<id8>`）→ 重试
	// 时微信按幂等处理，不会重复退款（审计 F6）。
	var refundRecord *models.OrderRefundRecord
	if prepaid > actual {
		diff := prepaid - actual
		var rec models.OrderPaymentRecord
		if err := db.Where("order_id = ? AND order_type = ? AND type = ? AND status = ?", rr.ID, "repair", "payment", "paid").
			Order("created_at DESC").First(&rec).Error; err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "未找到可退款的支付记录"})
			return
		}
		outRefundNo := fmt.Sprintf("repair_re_%s", rr.ID[:8])
		refund := models.OrderRefundRecord{
			ID:              uuid.New().String(),
			TenantID:        rr.TenantID,
			PaymentRecordID: &rec.ID,
			OutRefundNo:     &outRefundNo,
			Amount:          diff,
			Reason:          strPtr("维修服务结算退款"),
			Status:          "refunded", // 无线上支付记录（如优惠全免）时视为已退
			CreatedAt:       now,
			UpdatedAt:       now,
		}
		if rec.OutTradeNo != nil {
			resp, err := wechatpay.GetClient().Refund(ctx, wechatpay.RefundParams{
				OutTradeNo:   *rec.OutTradeNo,
				OutRefundNo:  outRefundNo,
				TotalAmount:  int64(rec.Amount),
				RefundAmount: int64(diff),
				Reason:       "维修服务结算退款",
				NotifyURL:    wechatpay.GetConfig().RefundNotifyURL,
			})
			if err != nil {
				// 红线：不静默吞错；且不闭单 —— 保持可重试（F6）
				log.Printf("[RepairService.Dispatch] refund failed for %s: %v", rr.ID, err)
				c.JSON(http.StatusBadGateway, gin.H{
					"code":    50200,
					"message": "退款失败，维修单仍保持开启，可稍后重试",
					"data": gin.H{"id": rr.ID, "refund_cents": diff,
						"actual_cents": actual, "prepaid_cents": prepaid},
				})
				return
			}
			refund.RefundID = &resp.RefundID
			refund.Status = "refunding"
		}
		refundRecord = &refund
		result["refund_cents"] = diff
		result["refund_status"] = refund.Status
	}

	// DB 部分（末段物流费 + 退款记录 + 补缴记录 + 闭单）单事务（F6）
	if err := db.Transaction(func(tx *gorm.DB) error {
		var maxLeg int
		if err := tx.Model(&models.RepairLogisticsFee{}).Where("repair_id = ?", rr.ID).
			Select("COALESCE(MAX(leg), 0)").Scan(&maxLeg).Error; err != nil {
			return err
		}
		if err := tx.Create(&models.RepairLogisticsFee{
			ID:          uuid.New().String(),
			RepairID:    rr.ID,
			Leg:         maxLeg + 1,
			AmountCents: models.Cents(dispatchFeeCents),
			FilledBy:    middleware.GetUserID(ctx),
			CreatedAt:   now,
		}).Error; err != nil {
			return err
		}
		if refundRecord != nil {
			if err := tx.Create(refundRecord).Error; err != nil {
				return err
			}
		}
		if actual > prepaid {
			diff := actual - prepaid
			if err := tx.Create(&models.OrderPaymentRecord{
				ID:        uuid.New().String(),
				TenantID:  rr.TenantID,
				UserID:    rr.UserID,
				OrderID:   &rr.ID,
				OrderType: "repair",
				Amount:    diff,
				Type:      "payment",
				Status:    "pending",
				Method:    strPtr("shortfall"),
				CreatedAt: now,
				UpdatedAt: now,
			}).Error; err != nil {
				return err
			}
		}
		return tx.Model(&models.RepairRequest{}).Where("id = ?", rr.ID).
			Updates(map[string]interface{}{
				"return_company":         body.TrackingCompany,
				"return_tracking_number": body.TrackingNumber,
				"status":                 models.RepairReqStatusClosed,
				"closed_at":              now,
				"updated_at":             now,
			}).Error
	}); err != nil {
		log.Printf("[RepairService.Dispatch] settle tx failed for %s: %v", rr.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "结算维修服务失败"})
		return
	}
	if actual > prepaid {
		result["shortfall_cents"] = actual - prepaid
	}
	settleNote := fmt.Sprintf("发回结算：应收 %s 元，已付 %s 元", yuanCents(int64(actual)), yuanCents(int64(prepaid)))
	if v, ok := result["refund_cents"]; ok {
		settleNote += fmt.Sprintf("，退 %s 元", yuanCents(int64(v.(models.Cents))))
	}
	if v, ok := result["shortfall_cents"]; ok {
		settleNote += fmt.Sprintf("，补缴 %s 元", yuanCents(int64(v.(models.Cents))))
	}
	appendRepairServiceTimeline(db, rr.ID, middleware.GetUserID(ctx), "settled", settleNote)
	// #2122：实际物流费 > 预估（已付不足）→ 生成可缴费补缴通知（镜像租赁 payment_shortfall，
	// 消息详情「去补缴」→ 支付确认页显示「物流费/上门费补缴」）；否则普通发回通知。
	if actual > prepaid {
		diff := actual - prepaid
		ad := map[string]interface{}{
			"shortfall_amount": int64(diff),
			"order_id":         rr.ID,
			"order_type":       "repair_service",
			"label":            "物流费/上门费补缴",
		}
		adJSON, _ := json.Marshal(ad)
		notifOrg := rr.SiteID // 服务单无独立 org 维度，沿用 site（空则零 UUID）
		if notifOrg == "" {
			notifOrg = "00000000-0000-0000-0000-000000000000"
		}
		notif := models.Notification{
			TenantID:   rr.TenantID,
			OrgID:      notifOrg,
			Audience:   models.NotificationAudienceCustomer,
			UserID:     resolveLocalUserIDAny(db, rr.UserID), // #2124：本地 id（消息列表口径）
			Type:       "payment_shortfall",
			Title:      "维修单需补缴物流费/上门费",
			Content:    fmt.Sprintf("维修单已发回（运单号 %s）。实际物流费/上门费超出已付，需补缴 ¥%s，补缴完成后订单自动结算。", body.TrackingNumber, yuanCents(int64(diff))),
			RefID:      rr.ID,
			RefType:    "repair",
			ActionType: "payment_shortfall",
			ActionData: strPtr(string(adJSON)),
			Status:     "unread",
			CreatedAt:  now,
		}
		if err := db.Create(&notif).Error; err != nil {
			log.Printf("[RepairService.Dispatch] failed to create shortfall notification for %s: %v", rr.ID, err)
		}
	} else {
		services.NotifyCustomer(db, rr.TenantID, resolveLocalUserIDAny(db, rr.UserID), "repair", "维修单已发回",
			"您的维修单已发回（运单号 "+body.TrackingNumber+"）。"+settleNote, rr.ID, "repair_service", "info")
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": result})
}

// Review POST /api/user/repair-services/:id/review
func (h *RepairServiceHandler) Review(c *gin.Context) {
	var body struct {
		Rating  int      `json:"rating" binding:"required"`
		Message string   `json:"message"`
		Photos  []string `json:"photos"`
	}
	if err := c.ShouldBindJSON(&body); err != nil {
		// #2881：绑定失败统一走 bindmsg；评分范围是业务校验（下一分支）
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	if body.Rating < 1 || body.Rating > 5 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "评分必须在 1 到 5 之间"})
		return
	}
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	rr, ok := loadRepairService(db, c.Param("id"))
	if !ok {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "维修服务不存在"})
		return
	}
	userID := middleware.GetUserID(ctx)
	if rr.UserID != userID {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "没有操作权限"})
		return
	}
	if rr.Status != models.RepairReqStatusClosed {
		c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "只有结算后才能评价"})
		return
	}
	var cnt int64
	db.Model(&models.RepairReview{}).Where("repair_id = ?", rr.ID).Count(&cnt)
	if cnt > 0 {
		c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "已经评价过了，请勿重复提交"})
		return
	}
	review := models.RepairReview{
		ID:        uuid.New().String(),
		RepairID:  rr.ID,
		UserID:    userID,
		Rating:    body.Rating,
		Message:   body.Message,
		CreatedAt: time.Now(),
	}
	if body.Photos != nil {
		if b, err := json.Marshal(body.Photos); err == nil {
			review.Photos = string(b)
		}
	}
	if err := db.Create(&review).Error; err != nil {
		log.Printf("[RepairService.Review] create failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "提交评价失败"})
		return
	}
	appendRepairServiceTimeline(db, rr.ID, userID, "reviewed", fmt.Sprintf("评价 %d 星", body.Rating))
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"id": review.ID}})
}

// ListPendingDispatch GET /api/repair-services/pending-dispatch （员工：待发回清单）
func (h *RepairServiceHandler) ListPendingDispatch(c *gin.Context) {
	ctx := c.Request.Context()
	if !isRepairStaffRole(middleware.GetRole(ctx)) {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "没有操作权限"})
		return
	}
	db := database.GetDB().WithContext(ctx)
	// #2513：与 ListTasks scope=site&status=done_repair 同口径（RS-05：pending-dispatch
	// 是兼容入口）；服务单无 site 维度（#1974 T1 / RS-13），过滤只按归属集合，恒空
	// 不再由 `site_id = oid` 的 ID 域事故造成。
	if !repairServiceMerchantLevel(db, ctx) {
		// #2122：维修服务仅商户层级参与——纯网点账号返回空清单
		c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"list": []interface{}{}, "total": 0}})
		return
	}
	scopes := repairServiceTenantScope(ctx)
	if len(scopes) == 0 {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "没有操作权限"})
		return
	}
	query := db.WithContext(database.IdentityCtx(ctx)).
		Where("type = ? AND status = ?", repairServiceTypeVal, models.RepairReqStatusDoneRepair).
		Where("tenant_id IN ?", scopes)
	var list []models.RepairRequest
	if err := query.Order("updated_at ASC").Find(&list).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询待派发任务失败"})
		return
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"list": list, "total": len(list)}})
}

// ListTasks GET /api/repair-services?scope=all|mine&status=<csv>
// RS-API-2（#3656 Rev3）：维修师/商户员工任务列表。scope 仅接受 all|mine；
// 无服务单能力（网点/平台/顾客）→ 403 40300；越权 scope → 403；非法值 → 400 40002。
func (h *RepairServiceHandler) ListTasks(c *gin.Context) {
	ctx := c.Request.Context()
	authDB := database.GetDB().WithContext(ctx)
	caller := resolveRepairCallerScope(ctx, authDB)
	if len(caller.serviceScopes()) == 0 {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "没有操作权限"})
		return
	}
	scopeName, statusCode, errCode, errMsg := parseRepairScopeParam(
		c.Query("scope"), caller.serviceScopes(), caller.defaultServiceScope(), "service",
		"scope 仅支持 all 或 mine")
	if statusCode != 0 {
		if statusCode == http.StatusBadRequest {
			errCode = 40002
		}
		c.JSON(statusCode, gin.H{"code": errCode, "message": errMsg})
		return
	}
	// #2134/#3656：显式按统一谓词范围过滤，关闭 GORM 自动租户范围（防求交空集）
	db := authDB.WithContext(database.IdentityCtx(ctx))
	query := db.Model(&models.RepairRequest{}).Where("type = ?", repairServiceTypeVal)
	query = applyServiceOrderScope(query, caller, scopeName)
	if statusParam := c.Query("status"); statusParam != "" {
		query = query.Where("status IN ?", strings.Split(statusParam, ","))
	}
	// #2128：可选时间区间（ISO8601；兼容移动工作台）—— updated_at ∈ [start, end)
	if startParam := c.Query("start"); startParam != "" {
		if t, ok := parseTimeParam(startParam); ok {
			query = query.Where("updated_at >= ?", t)
		}
	}
	if endParam := c.Query("end"); endParam != "" {
		if t, ok := parseTimeParam(endParam); ok {
			query = query.Where("updated_at < ?", t)
		}
	}
	// 排序：提交时间/最后更新时间 × 正/逆序（默认提交时间逆序）
	orderClause := "created_at DESC"
	switch c.DefaultQuery("sort", "-created_at") {
	case "created_at":
		orderClause = "created_at ASC"
	case "updated_at":
		orderClause = "updated_at ASC"
	case "-updated_at":
		orderClause = "updated_at DESC"
	}
	var list []models.RepairRequest
	if err := query.Order(orderClause).Limit(200).Find(&list).Error; err != nil {
		log.Printf("[RepairService.ListTasks] query failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询维修任务失败"})
		return
	}
	// #2116 修订：工作台瘦身行需要「提交人」——批量回填 user_name（additive 字段）
	userIDs := make([]string, 0, len(list))
	for _, rr := range list {
		if rr.UserID != "" {
			userIDs = append(userIDs, rr.UserID)
		}
	}
	nameByUser := resolveUserNamesByAnyID(db, userIDs)
	// #3728：批量回填只读 customer_phone（与详情 customer.phone 同源）
	phoneByUser := resolveCustomerPhonesByAnyID(db, userIDs)
	rows := make([]gin.H, 0, len(list))
	for _, rr := range list {
		b, _ := json.Marshal(rr)
		var m map[string]interface{}
		_ = json.Unmarshal(b, &m)
		m["user_name"] = nameByUser[rr.UserID]
		m["customer_phone"] = phoneByUser[rr.UserID]
		rows = append(rows, m)
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"list": rows, "total": len(rows)}})
}
