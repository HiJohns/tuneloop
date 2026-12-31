package handlers

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"math"
	"net/http"
	"sort"
	"strconv"
	"strings"
	"time"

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

// respondEmptyOrderList 输出空订单列表（#2621 fail-closed 统一出口，保持响应形状不变）。
func respondEmptyOrderList(c *gin.Context, page, pageSize int) {
	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"list":      []interface{}{},
			"total":     0,
			"page":      page,
			"page_size": pageSize,
		},
	})
}

// GetOrders retrieves order list with pagination and status filter
func GetOrders(c *gin.Context) {
	page := 1
	pageSize := 10
	status := c.Query("status")

	// Parse pagination parameters
	if p, err := strconv.Atoi(c.DefaultQuery("page", "1")); err == nil && p > 0 {
		page = p
	}
	if ps, err := strconv.Atoi(c.DefaultQuery("page_size", "10")); err == nil && ps > 0 {
		pageSize = ps
	}
	pageSize = clampPageSize(pageSize, 10, maxPageSize)

	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	tenantID := middleware.GetTenantID(c.Request.Context())
	userID := middleware.GetUserID(c.Request.Context())
	orgID := middleware.GetOrgID(c.Request.Context())
	query := db.Model(&models.Order{})
	if tenantID != "" {
		// #2621 D8/D9（Owner 2026-11-28 裁定）：员工订单可见范围 = **当前组织上下文**
		// （JWT oid，登录时选定的网点），不是该用户 site_members 的全部网点。
		// 身份自查询失败或 oid 为空 → fail-closed（空列表），禁止退化为商户/租户范围
		// （旧实现自查询失败时跳过网点过滤 → 跨网点可见，属隔离缺陷）。
		if userID == "" || orgID == "" {
			respondEmptyOrderList(c, page, pageSize)
			return
		}
		// 身份查询用身份句柄（#2621 D1）：users.tenant_id 是 IAM 关系缓存，可能 ≠ JWT tid。
		var currentUser models.User
		identityDB := database.GetDB().WithContext(database.IdentityCtx(ctx))
		if err := identityDB.Where("iam_sub = ?", userID).First(&currentUser).Error; err != nil || currentUser.ID == "" {
			respondEmptyOrderList(c, page, pageSize)
			return
		}
		// oid == tid 表示当前上下文就是商户级（商户管理员），可见本商户全部订单；
		// 否则 oid 是网点级组织 → 只返回该网点名下订单（org_id 直达，或经 sites.org_id 映射）。
		if orgID != tenantID {
			query = query.Joins("JOIN instruments ON instruments.id = orders.instrument_id").
				Where("instruments.org_id = ? OR instruments.site_id IN (SELECT id FROM sites WHERE org_id = ?)", orgID, orgID)
		}
	} else {
		// 顾客无租户：只看自己的订单。匿名（无 token / 游客）不得查看
		// 任何订单——空 userID 不加过滤会泄漏全库订单（#1694 修复）。
		if userID == "" {
			respondEmptyOrderList(c, page, pageSize)
			return
		}
		// #2621 D1：身份自查询用身份句柄（顾客 tenant 为空，但口径必须唯一）。
		var localUser models.User
		identityDB := database.GetDB().WithContext(database.IdentityCtx(ctx))
		if err := identityDB.Where("iam_sub = ?", userID).First(&localUser).Error; err == nil {
			query = query.Where("user_id = ?", localUser.ID)
		} else {
			query = query.Where("user_id = ?", userID)
		}
	}

	// Filter by status if provided
	if status != "" {
		query = query.Where("status = ?", status)
	}

	// Get total count
	var total int64
	query.Count(&total)

	// Get orders with pagination
	var orders []models.Order
	offset := (page - 1) * pageSize
	query.Order("updated_at DESC").Offset(offset).Limit(pageSize).Find(&orders)

	// Enrich orders with instrument info and settlement data
	type orderListItem struct {
		models.Order
		InstrumentName     string   `json:"instrument_name"`
		InstrumentCategory string   `json:"instrument_category"`
		UserName           string   `json:"user_name"`
		ActualRentAmount   *float64 `json:"actual_rent_amount,omitempty"`
		CoverImage         string   `json:"cover_image"`
	}
	// #3302：批量解析列表买家展示名（受众按当前请求；每租户一次 LoadTenantNicknames）。
	// 展示租户 = 订单所属租户（商户/工作上下文），不是顾客 home 租户。
	orderUserIDs := make([]string, 0, len(orders))
	seenOrderUser := map[string]bool{}
	orderTenantByUser := map[string]string{}
	for _, o := range orders {
		if o.UserID == "" {
			continue
		}
		orderTenantByUser[o.UserID] = o.TenantID
		if !seenOrderUser[o.UserID] {
			seenOrderUser[o.UserID] = true
			orderUserIDs = append(orderUserIDs, o.UserID)
		}
	}
	userNameByID := map[string]string{}
	if len(orderUserIDs) > 0 {
		var orderUsers []models.User
		if err := db.WithContext(database.IdentityCtx(ctx)).
			Select("id, iam_sub, name, nickname, username, tenant_id, org_id").
			Where("id IN ?", orderUserIDs).Find(&orderUsers).Error; err != nil {
			log.Printf("[GetOrders] WARN: load users for display_name failed: %v", err)
			// #3302 D5：显式 WARN 后回退个人姓名查询，不得让 user_name 变空串。
			if ferr := db.WithContext(database.IdentityCtx(ctx)).
				Select("id, name").Where("id IN ?", orderUserIDs).Find(&orderUsers).Error; ferr != nil {
				log.Printf("[GetOrders] WARN: fallback personal names failed: %v", ferr)
			}
		}
		userNameByID = loadDisplayNamesForRowTenants(ctx, db, tenantID, displayAudience(ctx), orderUsers, orderTenantByUser)
		for _, u := range orderUsers {
			if strings.TrimSpace(userNameByID[u.ID]) == "" {
				userNameByID[u.ID] = strings.TrimSpace(u.Name)
			}
		}
	}
	list := make([]orderListItem, 0, len(orders))
	storageSvc := services.MediaStorageFromContext(c)
	for _, o := range orders {
		item := orderListItem{Order: o}
		var instr struct {
			SN           string `gorm:"column:sn"`
			CategoryName string `gorm:"column:category_name"`
			CoverImage   string `gorm:"column:cover_image"`
		}
		if err := db.Raw("SELECT sn, category_name, cover_image FROM instruments WHERE id = ? LIMIT 1", o.InstrumentID).Scan(&instr).Error; err == nil {
			item.InstrumentName = instr.SN
			item.InstrumentCategory = instr.CategoryName
			item.CoverImage = instr.CoverImage
		}
		// Fallback: if no dedicated cover, use first display media
		if item.CoverImage == "" {
			var media models.InstrumentMedia
			if err := db.Where("instrument_id = ? AND is_display = ?", o.InstrumentID, true).Order("sort_order ASC").First(&media).Error; err == nil && media.StorageKey != "" {
				url, _ := storageSvc.GetURL(ctx, media.StorageKey)
				if url != "" {
					item.CoverImage = url
				} else {
					item.CoverImage = "/uploads/media/" + media.StorageKey
				}
			}
		}
		item.UserName = userNameByID[o.UserID]
		var settlement models.Settlement
		if err := db.Where("order_id = ?", o.ID).Order("created_at DESC").First(&settlement).Error; err == nil {
			item.ActualRentAmount = models.ToYuanPtr(&settlement.ActualRentAmount)
		}
		list = append(list, item)
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"list":  list,
			"total": total,
			"page":  page,
		},
	})
}

// deriveActualRent resolves the authoritative actual rent figures (#1739):
// settlement values first, then pricing breakdown actual_* fields, then
// delivered_at→returned_at × base daily rent (#1734 snapshot bdr normalized).
// Amount is always returned in CENTS (settlement column and pb actual_* are
// both cents per the P3 convention — see damage_refund.go). Shared by the
// damage panel and the all-status order response.
func deriveActualRent(db *gorm.DB, order *models.Order, settlementData map[string]interface{}, pricingBreakdownData interface{}) (int, int64) {
	actualRentDays := 0
	actualRentCents := int64(0)
	if settlementData != nil {
		if v, ok := settlementData["actual_rent_days"].(int); ok {
			actualRentDays = v
		}
		// ActualRentAmount is models.Cents (named int64) — assert the named
		// type; a float64/int64 assertion silently fails here.
		if v, ok := settlementData["actual_rent_amount"].(models.Cents); ok {
			actualRentCents = int64(v)
		}
	}
	if actualRentDays == 0 && actualRentCents == 0 {
		// #1926: the lease starts at delivery — before that, initial/planned
		// actual_* snapshots in the breakdown must not surface (paid /
		// pending shipment / shipped orders show 0 days and ¥0 actual rent).
		if order.DeliveredAt == nil {
			return 0, 0
		}
		if pb, ok := pricingBreakdownData.(map[string]interface{}); ok {
			if v, ok := pb["actual_rent_days"].(float64); ok {
				actualRentDays = int(v)
			}
			if v, ok := pb["actual_rent_amount"].(float64); ok {
				actualRentCents = int64(v) // JSONB 为分（P3）
			}
		}
	}
	if actualRentDays == 0 && actualRentCents == 0 {
		if order.DeliveredAt != nil && order.ReturnedAt != nil {
			// #1738 P3: same lease-day rule as settlement money math.
			days := services.CalculateLeaseDays(*order.DeliveredAt, *order.ReturnedAt)
			actualRentDays = days
			// Daily rate from the pricing breakdown when available.
			if pb, ok := pricingBreakdownData.(map[string]interface{}); ok {
				if v, ok := pb["base_daily_rent"].(float64); ok && v > 0 {
					// #1734: 快照 bdr 统一分语义（存量元残留经 helper 归一）。
					bdr := resolveBaseDailyRentCents(db, order, v)
					actualRentCents = int64(math.Round(bdr * float64(days)))
				}
			}
		}
	}
	return actualRentDays, actualRentCents
}

// settlementTotalRefundCents returns the order-detail actual refund total
// (#3584): net cash refund (DB column) + prepaid points + gift points face
// value. This is the settled record total, distinct from the preview/confirm
// gross-amount total_refund and breakdown.total_refund (v2.3 accounting).
func settlementTotalRefundCents(s models.Settlement) models.Cents {
	return s.CashRefundable + s.PrepaidRefunded + s.GiftPointsRefunded
}

// buildFeeDetail (#1803 T2): 统一费用明细三段结构（实付段/应付段/净额段）——
// 单一数据源（computeSettlement）。settled 态从落库 settlement.Breakdown 读
// 三段（重建现场，与落库完全一致）；未 settled 态实时 computeSettlement。
// 旧落库数据无三段时 fallback 实时计算（数字为实时口径，展示降级）。
// settled 标志按订单当前状态实时判定（不读落库值——落库时订单可能未终态）。
// fetchSettlementData loads the latest settlement for an order and maps it
// to the API settlementData shape (top-level fields + parsed breakdown).
// Shared by GetOrder and GetNotificationDetail (#1858) so both derive the
// same damage/refund figures.
func fetchSettlementData(db *gorm.DB, orderID string) map[string]interface{} {
	var settlement models.Settlement
	var settlementData map[string]interface{}
	if err := db.Where("order_id = ?", orderID).Order("created_at DESC").First(&settlement).Error; err == nil {
		settlementData = map[string]interface{}{
			"id":                    settlement.ID,
			"actual_rent_days":      settlement.ActualRentDays,
			"actual_rent_amount":    settlement.ActualRentAmount,
			"original_rent_amount":  settlement.OriginalRentAmount,
			"gift_points_refunded":  settlement.GiftPointsRefunded,
			"cash_refundable":       settlement.CashRefundable,
			"prepaid_refunded":      settlement.PrepaidRefunded,
			"total_refund":          settlementTotalRefundCents(settlement),
			"refund_method":         settlement.RefundMethod,
			"refund_status":         settlement.RefundStatus,
			"overdue_charges_total": settlement.OverdueChargesTotal,
		}
		if settlement.Breakdown != "" {
			var breakdown map[string]interface{}
			if err := json.Unmarshal([]byte(settlement.Breakdown), &breakdown); err == nil {
				settlementData["breakdown"] = breakdown
			}
		}
	}
	return settlementData
}

// buildDamagePanelData assembles the damage panel object shared by the order
// detail (GET /orders/:id) and the damage notification detail
// (GET /notifications/:id, ref.damage, #1858) so both surfaces show identical
// refund/shortfall figures (fields mirror the legacy inline damageData shape).
// loadDamagePanelPhotos returns the damage confirmation photos for this order
// (#3617). Primary authority is the order link written by InspectReturn
// (object_type='order', object_id=order.ID). Legacy rows predating the link
// have no object_type/object_id, so only when no linked photos exist and a
// damage report is present do we fall back to unlinked receiving images
// created around the report timestamp (same request: report first, media after).
// A missing report never falls back (never leak all instrument history).
func loadDamagePanelPhotos(db *gorm.DB, order *models.Order, damageReport *models.DamageReport) []string {
	photos := []string{}
	appendPhotos := func(media []models.InstrumentMedia) {
		for _, m := range media {
			url := m.StorageKey
			if !strings.HasPrefix(url, "/uploads/") && !strings.HasPrefix(url, "http") {
				url = "/uploads/media/" + url
			}
			photos = append(photos, url)
		}
	}

	var receivingMedia []models.InstrumentMedia
	db.Where("tenant_id = ? AND object_type = ? AND object_id = ? AND batch_type = ? AND file_type = ?",
		order.TenantID, "order", order.ID, "receiving", "image").
		Order("sort_order asc, created_at asc").Find(&receivingMedia)
	if len(receivingMedia) > 0 {
		appendPhotos(receivingMedia)
		return photos
	}

	if damageReport == nil || order.InstrumentID == "" {
		return photos
	}
	reportAt := damageReport.CreatedAt
	db.Where("tenant_id = ? AND instrument_id = ? AND batch_type = ? AND file_type = ? "+
		"AND (object_type IS NULL OR object_type = '' OR object_id IS NULL) "+
		"AND created_at >= ? AND created_at <= ?",
		order.TenantID, order.InstrumentID, "receiving", "image",
		reportAt.Add(-1*time.Minute), reportAt.Add(5*time.Minute)).
		Order("sort_order asc, created_at asc").Find(&receivingMedia)
	appendPhotos(receivingMedia)
	return photos
}

func buildDamagePanelData(db *gorm.DB, order *models.Order, damageReport *models.DamageReport, settlementData map[string]interface{}, pricingBreakdownData interface{}) (map[string]interface{}, error) {
	// Staff photos live in instrument_media (batch_type=receiving,
	// is_display=false) — the InspectReturn photo upload writes there.
	// damage_assessments.photos JSONB is deprecated (#1708/#1710).
	photos := loadDamagePanelPhotos(db, order, damageReport)

	// Actual rent days: settlement if present, else derive from the pricing
	// breakdown (actual tier fields) or delivered_at→returned_at. All amounts
	// (rent/shipping/damage/paid/refund/shortfall) come from the single
	// computeDamageBreakdown authority in cents (#3602, D1/D8).
	actualRentDays, _ := deriveActualRent(db, order, settlementData, pricingBreakdownData)
	bd, err := computeDamageBreakdown(db, *order, nil)
	if err != nil {
		return nil, err
	}

	damageAmount := int64(0)
	description := ""
	status := ""
	reportID := ""
	if damageReport != nil {
		reportID = damageReport.ID
		status = damageReport.Status
		description = damageReport.DamageDescription
		if damageReport.DamageAmount != nil {
			damageAmount = int64(*damageReport.DamageAmount)
		}
	}
	// 净额方向（#1852 B2 拍板 3）：refund<0 即需补缴，不钳 0——前端按正负
	// 显示「退款 ¥x / 应补缴 ¥x」，直观展示若答应定损需补缴多少。
	//
	// #3291：申诉中的定损金额挂起（P6/§8）——预览只能计入「未争议」部分，
	// 争议金额待申诉结案后另行结算。damage_amount 保持全额（这是顾客被索赔/
	// 申辩的对象金额）。查询失败 → fail-closed，按全额挂起。
	dispute, disputeErr := loadOrderDispute(db, order.ID)
	if disputeErr != nil {
		log.Printf("[buildDamagePanelData] #3291 dispute lookup failed for order %s: %v — holding full damage fee", order.ID, disputeErr)
		dispute = orderDispute{Status: services.DisputeStatusLookupError, DisputedCents: damageAmount}
	}
	disputedAmount := dispute.DisputedCents
	if disputedAmount > damageAmount {
		disputedAmount = damageAmount
	}
	if disputedAmount < 0 {
		disputedAmount = 0
	}
	settledDamageCents := damageAmount - disputedAmount

	return map[string]interface{}{
		"report_id":                reportID,
		"damage_amount":            damageAmount,
		"description":              description,
		"status":                   status,
		"photos":                   photos,
		"actual_rent_days":         actualRentDays,
		"actual_rent_amount":       bd.RentCents,
		"shipping_fee":             bd.ShippingCents,
		"deposit":                  bd.DepositCents,
		"paid_total":               bd.PaidTotalCents,
		"refund":                   bd.RefundCents,
		"shortfall":                bd.PayCents, // #1852/#3602/#3709: 应补缴现金方向（单一计算函数）
		"payable_total":            bd.PayableTotalCents,
		"points_used":              bd.PointsUsed,
		"points_cap":               bd.PointsCap,
		"points_consumed":          bd.PointsConsumed,
		"points_refund":            bd.PointsRefund,
		"points_refund_cents":      bd.PointsRefundCents,
		"net_cash":                 bd.NetCashCents,
		"net_cash_direction":       bd.NetDirection,
		"cash_refundable_gross":    bd.CashRefundableGrossCents,
		"payable_shortfall_gross":  bd.PayableShortfallGrossCents,
		"disputed_amount":          disputedAmount,
		"undisputed_damage_amount": settledDamageCents,
		"dispute_status":           disputeStatusOfOrDefault(dispute),
		"dispute_reference_id":     dispute.AppealID,
		// #3291 R2 审计 Bug 1：挂起由争议状态推导（与 computeSettlement / 执行侧
		// holdForDispute / api.md 同口径）。定损金额为 NULL/0 时 disputedAmount 为 0，
		// 但申诉仍待裁决——不能在这里给出 settlement_hold=false 而执行侧 409。
		"settlement_hold": dispute.Pending(),
	}, nil
}

// disputeStatusOfOrDefault 把争议快照映射为对外状态（无争议时为空串）。
func disputeStatusOfOrDefault(d orderDispute) string {
	if !d.Pending() {
		return ""
	}
	return d.Status
}

func buildFeeDetail(order models.Order, db *gorm.DB, settlementData map[string]interface{}) (map[string]interface{}, error) {
	unsettledStatus := map[string]bool{
		models.OrderStatusReturning:             true,
		models.OrderStatusPendingDamageResponse: true,
		models.OrderStatusDamageAppealing:       true,
		models.OrderStatusDepositRefunding:      true,
	}
	settled := !unsettledStatus[order.Status]
	if settlementData != nil {
		if bd, ok := settlementData["breakdown"].(map[string]interface{}); ok {
			if pb, ok := bd["paid_block"].(map[string]interface{}); ok {
				pointsAccount := bd["points_account"]
				cashAccount := bd["cash_account"]
				payableAccount := bd["payable_account"]
				// #3709 盲区：历史落库 breakdown 缺分账户字段时仅用于展示回填
				// （不改变历史 paid_block/net_block 落库值），用 computeSettlement 回填并记日志。
				if pointsAccount == nil || cashAccount == nil || payableAccount == nil {
					log.Printf("[buildFeeDetail] historical breakdown missing accounts for order %s — backfilling display from computeSettlement", order.ID)
					result, err := computeSettlement(order, db)
					if err != nil {
						// #3756: historical persisted breakdown is display-only; when the
						// legacy data contradicts conservation/limit invariants, keep the
						// persisted blocks and omit missing account keys instead of
						// failing the whole order detail request. Calculation paths stay
						// fail-closed.
						log.Printf("[buildFeeDetail] historical breakdown missing accounts for order %s — backfill skipped, using legacy blocks: %v", order.ID, err)
					} else {
						live := result.Breakdown
						if pointsAccount == nil {
							pointsAccount = live["points_account"]
						}
						if cashAccount == nil {
							cashAccount = live["cash_account"]
						}
						if payableAccount == nil {
							payableAccount = live["payable_account"]
						}
					}
				}
				detail := map[string]interface{}{
					"settled":       settled,
					"paid_block":    pb,
					"payable_block": bd["payable_block"],
					"net_block":     bd["net_block"],
					// #1850: 透传折后口径字段（前端（折后）应付行读取），
					// Breakdown 顶层自 #1836 起持久化；旧数据缺键 → 前端 falsy 渐进降级。
					"segment_model":  bd["segment_model"],
					"discounted_due": bd["discounted_due"],
				}
				if pointsAccount != nil {
					detail["points_account"] = pointsAccount
				}
				if cashAccount != nil {
					detail["cash_account"] = cashAccount
				}
				if payableAccount != nil {
					detail["payable_account"] = payableAccount
				}
				return detail, nil
			}
		}
	}
	// 未 settled（或旧落库数据无三段）：实时计算。
	result, err := computeSettlement(order, db)
	if err != nil {
		return nil, err
	}
	bd := result.Breakdown
	return map[string]interface{}{
		"settled":         settled,
		"paid_block":      bd["paid_block"],
		"payable_block":   bd["payable_block"],
		"net_block":       bd["net_block"],
		"points_account":  bd["points_account"],
		"cash_account":    bd["cash_account"],
		"payable_account": bd["payable_account"],
		// #1850: 实时分支同样透传（Breakdown 顶层含 segment_model/discounted_due，L1226-1230）。
		"segment_model":  bd["segment_model"],
		"discounted_due": bd["discounted_due"],
	}, nil
}

// orderLogDetailRaw parses order_logs.detail JSONB into a JSON object for API
// responses (#3516): never a quoted/escaped string; absent/invalid → null.
func orderLogDetailRaw(detail *string) json.RawMessage {
	if detail == nil || strings.TrimSpace(*detail) == "" {
		return json.RawMessage("null")
	}
	if !json.Valid([]byte(*detail)) {
		return json.RawMessage("null")
	}
	return json.RawMessage(*detail)
}

type orderLogResponseEntry struct {
	ID           string          `json:"id"`
	OrderID      string          `json:"order_id"`
	Event        string          `json:"event"`
	OperatorID   *string         `json:"operator_id"`
	OperatorName *string         `json:"operator_name"`
	Detail       json.RawMessage `json:"detail"`
	CreatedAt    time.Time       `json:"created_at"`
}

func buildOrderLogResponseEntries(logs []models.OrderLog) []orderLogResponseEntry {
	entries := make([]orderLogResponseEntry, 0, len(logs))
	for _, ol := range logs {
		entries = append(entries, orderLogResponseEntry{
			ID:           ol.ID,
			OrderID:      ol.OrderID,
			Event:        ol.Event,
			OperatorID:   ol.OperatorID,
			OperatorName: ol.OperatorName,
			Detail:       orderLogDetailRaw(ol.Detail),
			CreatedAt:    ol.CreatedAt,
		})
	}
	return entries
}

// GetOrder retrieves a single order by ID
func GetOrder(c *gin.Context) {
	orderID := c.Param("id")
	if orderID == "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "缺少订单信息",
		})
		return
	}

	db := database.GetDB().WithContext(c.Request.Context())
	tenantID := middleware.GetTenantID(c.Request.Context())
	userID := middleware.GetUserID(c.Request.Context())
	role := middleware.GetRole(c.Request.Context())
	log.Printf("[GetOrder] orderID=%s tenantID=%q userID=%q role=%q", orderID, tenantID, userID, role)
	// 匿名（无 tenant 且无 userID）不得读取订单详情（#1694 泄漏修复）。
	if tenantID == "" && userID == "" {
		c.JSON(http.StatusUnauthorized, gin.H{"code": 40100, "message": "请先登录"})
		return
	}
	var order models.Order
	query := db.Where("id = ?", orderID)
	if role == "USER" {
		// Customer path keeps orders.user_id ownership filtering (not the staff helper).
		if tenantID != "" {
			query = query.Where("tenant_id = ?", tenantID)
		}
		if userID != "" {
			// Resolve local user ID from IAM sub (order stores local UUID, not IAM sub)
			var localUser models.User
			// #2621 D1：身份查询用身份句柄（users.tenant_id 是 IAM 关系缓存，可能 ≠ JWT tid）。
			if err := database.GetDB().WithContext(database.IdentityCtx(c.Request.Context())).Where("iam_sub = ?", userID).First(&localUser).Error; err == nil {
				query = query.Where("user_id = ?", localUser.ID)
			} else {
				// Fallback to direct IAM sub comparison (shadow user where ID == iam_sub)
				query = query.Where("user_id = ?", userID)
			}
		}
	} else {
		query = applyOrderVisibilityScope(query, c.Request.Context())
	}
	if err := query.First(&order).Error; err != nil {
		if err.Error() == "record not found" {
			c.JSON(http.StatusNotFound, gin.H{
				"code":    40400,
				"message": "未找到订单",
			})
			return
		}
		log.Printf("[GetOrder] query order failed: orderID=%s err=%v", orderID, err)
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "查询订单失败，请稍后重试",
		})
		return
	}

	// Fetch user name (graceful fallback — use Raw to bypass tenant scope on users table)
	userName := ""
	userEmail := ""
	userPhone := ""
	userIAMSub := ""
	userVerifyStatus := ""
	var user models.User
	if err := db.Raw("SELECT * FROM users WHERE id = ? LIMIT 1", order.UserID).Scan(&user).Error; err == nil && user.ID != "" {
		userName = user.Name
		userEmail = user.Email
		userPhone = user.Phone
		userIAMSub = user.IAMSub
		// #1791 T3 R2 H7: 订单接口返回买家聚合核身状态（字段边界：仅聚合状态，
		// 禁止 real_name/id_card_no/证件照/自拍素材——用户对商户不可见原则）。
		userVerifyStatus = deriveIdVerifyStatus(db, &user)
	}
	// If local user has no name, try to fetch from IAM
	if userName == "" && userIAMSub != "" {
		iamClient := services.NewIAMClient()
		if iamUser, iamErr := iamClient.GetUser(userIAMSub); iamErr == nil && iamUser.Name != "" {
			userName = iamUser.Name
			userEmail = iamUser.Email
			userPhone = iamUser.Phone
			db.Model(&user).Where("id = ?", order.UserID).Updates(map[string]interface{}{
				"name":  iamUser.Name,
				"email": iamUser.Email,
				"phone": iamUser.Phone,
			})
		} else if iamErr != nil {
			log.Printf("[OrderDetail] IAM GetUser failed for iam_sub=%s: %v (local cache may be stale)", userIAMSub, iamErr)
		}
	}

	// #3302：展示名经解析器（staff=组织昵称→个人姓名；customer=个人昵称→个人姓名）。
	if user.ID != "" {
		if resolved := loadDisplayNames(c.Request.Context(), db, displayTenantIDFor(c.Request.Context(), order.TenantID), displayAudience(c.Request.Context()), []models.User{user}); resolved[user.ID] != "" {
			userName = resolved[user.ID]
		}
	}

	// #2010 S2: 收货地址并入 orders.delivery_address（TEXT，创建时写入；PayOrder 可更新）
	deliveryAddress := ""
	if order.DeliveryAddress != nil {
		deliveryAddress = *order.DeliveryAddress
	}

	// Fetch instrument info
	var instrument models.Instrument
	instrumentName := ""
	instrumentCategory := ""
	if err := db.Raw("SELECT sn, category_name FROM instruments WHERE id = ? LIMIT 1", order.InstrumentID).Scan(&instrument).Error; err == nil {
		instrumentName = instrument.SN
		instrumentCategory = instrument.CategoryName
	}
	instrumentSN := instrument.SN

	// Fetch settlement (#1858: 与通知详情共享 fetchSettlementData)
	var settlementData map[string]interface{}
	settlementData = fetchSettlementData(db, order.ID)

	// #3710: expose real pending shortfall regardless of order status
	// (completed orders keep the obligation visible/payable; stale #1838
	// residue is reaped and never exposed).
	obligations, oblErr := services.ListPendingObligations(db, order.UserID, time.Now())
	if oblErr != nil {
		log.Printf("[GetOrder] obligation lookup failed for order %s: %v", order.ID, oblErr)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询待补缴义务失败，请稍后重试"})
		return
	}
	for _, obl := range obligations {
		if obl.Type == "payment_shortfall" && obl.OrderID == order.ID {
			if settlementData == nil {
				settlementData = map[string]interface{}{}
			}
			settlementData["payable_shortfall"] = obl.Amount
			break
		}
	}

	// Fetch order logs (paginated via logs_limit query param)
	logsLimit, _ := strconv.Atoi(c.DefaultQuery("logs_limit", "15"))
	var orderLogs []models.OrderLog
	q := db.Where("order_id = ?", order.ID).Order("created_at ASC")
	if logsLimit > 0 {
		q = q.Limit(logsLimit)
	}
	q.Find(&orderLogs)
	orderLogResponses := buildOrderLogResponseEntries(orderLogs)

	// Parse pricing_breakdown
	var pricingBreakdownData interface{}
	if order.PricingBreakdown != nil && *order.PricingBreakdown != "" {
		var pb map[string]interface{}
		if err := json.Unmarshal([]byte(*order.PricingBreakdown), &pb); err == nil {
			// Ensure shipping_fee from order is included in pricing_breakdown
			if _, hasFee := pb["shipping_fee"]; !hasFee && order.ShippingFee > 0 {
				pb["shipping_fee"] = order.ShippingFee
			}
			pricingBreakdownData = pb
		}
	}

	// Damage context (#1707): pending_damage_response / damage_appealing orders
	// need the damage panel data (amount, description, photos) plus a settlement
	// preview (actual rent days/tier rent/refund) so the order detail page can
	// render accept/reject — the notification may have been lost (deadlock).
	// #1858: 面板组装提取为 buildDamagePanelData，与通知详情（ref.damage）同源。
	var damageData map[string]interface{}
	if order.Status == models.OrderStatusPendingDamageResponse || order.Status == models.OrderStatusDamageAppealing {
		var damageReport models.DamageReport
		if err := db.Where("lease_id = ?", order.ID).Order("created_at asc").First(&damageReport).Error; err == nil {
			var panelErr error
			damageData, panelErr = buildDamagePanelData(db, &order, &damageReport, settlementData, pricingBreakdownData)
			if panelErr != nil {
				log.Printf("[GetOrder] build damage panel failed for order %s: %v", order.ID, panelErr)
				c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "定损结算计算失败，请稍后重试"})
				return
			}
		}
	}

	// Fetch payment time
	paidAt := ""
	var paymentRecord models.OrderPaymentRecord
	if err := db.Where("order_id = ? AND status = ? AND type = ?", orderID, "paid", "payment").
		First(&paymentRecord).Error; err == nil {
		paidAt = paymentRecord.UpdatedAt.Format("2006-01-02 15:04")
	}

	// Fetch payment records for 收支明细
	type paymentEntry struct {
		ID             string    `json:"id"`
		Amount         float64   `json:"amount"`
		Method         string    `json:"method"`
		Status         string    `json:"status"`
		CouponCode     string    `json:"coupon_code,omitempty"` // #1856: 优惠码透传（无码为空）
		CouponDiscount int64     `json:"coupon_discount"`       // #1856: 优惠码减免（分，#1743 契约）
		CreatedAt      time.Time `json:"created_at"`
	}
	var paymentEntries []paymentEntry
	var paymentRecords []models.OrderPaymentRecord
	db.Where("order_id = ? AND status = ? AND type = ?", orderID, "paid", "payment").
		Order("created_at ASC").Find(&paymentRecords)
	for _, pr := range paymentRecords {
		method := ""
		if pr.Method != nil {
			method = *pr.Method
		}
		couponCode := ""
		if pr.CouponCode != nil {
			couponCode = *pr.CouponCode
		}
		paymentEntries = append(paymentEntries, paymentEntry{
			ID:             pr.ID,
			Amount:         float64(pr.Amount), // #1743: Cents（分），前端统一 /100 显示，禁止双重 ÷100
			Method:         method,
			Status:         pr.Status,
			CouponCode:     couponCode,
			CouponDiscount: int64(pr.CouponDiscount),
			CreatedAt:      pr.CreatedAt,
		})
	}

	// Fetch refund records from settlements (authoritative refund data).
	// #1856: 零退款 settlement 不生成行（refund_records = 实际发生的退款），
	// 避免 completed 无退款订单渲染「退款 · -¥0.00」噪音行。
	type refundEntry struct {
		ID        string             `json:"id"`
		Amount    float64            `json:"amount"`
		Breakdown map[string]float64 `json:"breakdown"`
		Method    string             `json:"method"`
		Status    string             `json:"status"`
		CreatedAt time.Time          `json:"created_at"`
	}
	var refundEntries []refundEntry
	var settlements []models.Settlement
	db.Where("order_id = ?", orderID).Order("created_at DESC").Find(&settlements)
	for _, s := range settlements {
		// #3584: each settlement splits into one row per actual refund channel.
		// method=wechat_pay carries cash only — gift points and prepaid points
		// are recorded on their own rows (zero components omitted; all-zero
		// settlements filtered entirely to keep #1856 semantics).
		if settlementTotalRefundCents(s) <= 0 {
			continue
		}
		if s.CashRefundable > 0 {
			refundEntries = append(refundEntries, refundEntry{
				ID:     s.ID,
				Amount: float64(s.CashRefundable), // #1743: 分契约
				Breakdown: map[string]float64{
					"cash":    float64(s.CashRefundable),
					"prepaid": 0,
					"gift":    0,
				},
				Method:    s.RefundMethod,
				Status:    s.RefundStatus,
				CreatedAt: s.CreatedAt,
			})
		}
		if s.PrepaidRefunded > 0 {
			refundEntries = append(refundEntries, refundEntry{
				ID:     s.ID + ":prepaid",
				Amount: float64(s.PrepaidRefunded),
				Breakdown: map[string]float64{
					"cash":    0,
					"prepaid": float64(s.PrepaidRefunded),
					"gift":    0,
				},
				Method:    "prepaid",
				Status:    s.RefundStatus,
				CreatedAt: s.CreatedAt,
			})
		}
		if s.GiftPointsRefunded > 0 {
			refundEntries = append(refundEntries, refundEntry{
				ID:     s.ID + ":gift",
				Amount: float64(s.GiftPointsRefunded),
				Breakdown: map[string]float64{
					"cash":    0,
					"prepaid": 0,
					"gift":    float64(s.GiftPointsRefunded),
				},
				Method:    "gift_points",
				Status:    s.RefundStatus,
				CreatedAt: s.CreatedAt,
			})
		}
	}

	// Fetch guarantors for deposit-free orders (#1557)
	type guarantorEntry struct {
		ID      string `json:"id"`
		Name    string `json:"name"`
		Phone   string `json:"phone"`
		Company string `json:"company"`
		Title   string `json:"title"`
		Address string `json:"address"`
	}
	var guarantors []guarantorEntry
	if order.DepositWaived || order.DepositTier == models.DepositTierReduced {
		db.Table("order_guarantors og").
			Select("g.id, g.name, g.phone, g.company, g.title, g.address").
			Joins("JOIN guarantors g ON g.id = og.guarantor_id").
			Where("og.order_id = ?", order.ID).
			Order("g.created_at ASC").
			Scan(&guarantors)
	}

	orderData := map[string]interface{}{
		"id":                    order.ID,
		"order_no":              order.OrderNo,
		"tenant_id":             order.TenantID,
		"user_id":               order.UserID,
		"user_name":             userName,
		"user_id_verify_status": userVerifyStatus, // #1791 T3: 买家核身聚合状态（仅状态，无敏感字段）
		"user_email":            userEmail,
		"user_phone":            userPhone,
		"instrument_id":         order.InstrumentID,
		"instrument_name":       instrumentName,
		"instrument_category":   instrumentCategory,
		"instrument_sn":         instrumentSN,
		"level":                 order.Level,
		"lease_term":            order.LeaseTerm,
		"deposit_mode":          order.DepositMode,
		"deposit":               order.Deposit,
		"deposit_tier":          order.DepositTier,
		"deposit_full":          order.DepositFull,
		"deposit_reduced":       order.DepositReduced,
		"deposit_waived":        order.DepositWaived,
		// #3515 D-9: additive read-only fields for PC detail fulfilment blocks.
		"deposit_credit_path":   order.DepositCreditPath,
		"credit_state":          order.CreditState,
		"invoice_applied":       order.InvoiceApplied,
		"invoice_applied_at":    order.InvoiceAppliedAt,
		"recommendation_letter": order.RecommendationLetter, // #1867: letter URL for staff review
		"guarantors":            guarantors,
		"shipping_fee":          order.ShippingFee,
		"accumulated_months":    order.AccumulatedMonths,
		"status":                order.Status,
		"start_date":            order.StartDate,
		"end_date":              order.EndDate,
		"coupon_code":           order.CouponCode,     // #1744 优惠码快照（无码为 null）
		"coupon_discount":       order.CouponDiscount, // #1744 折扣金额（分，无码 0）
		"tracking_number":       order.TrackingNumber,
		"courier_company":       order.CourierCompany,
		"shipped_at":            order.ShippedAt,
		"delivered_at":          order.DeliveredAt,
		"returned_at":           order.ReturnedAt,
		"delivery_address":      deliveryAddress,
		"created_at":            order.CreatedAt,
		"updated_at":            order.UpdatedAt,
		"paid_at":               paidAt,
		"pricing_breakdown":     pricingBreakdownData,
		"settlement":            settlementData,
		"order_logs":            orderLogResponses,
		"payment_records":       paymentEntries,
		"refund_records":        refundEntries,
		"damage":                damageData,
	}

	// #3833 D3: additive read-only fields for the batch payment summary page.
	// requires_assessment reuses the single authority predicate; payable_amount
	// is in cents and shares rentOrderPayableCents with /api/pay/calculate.
	orderData["requires_assessment"] = services.RequiresCreditAssessment(
		order.DepositTier, order.DepositCreditPath, orderDepositCents(&order), wechatpay.CreditAssessmentEnabled())
	if payable, ok := rentOrderPayableCents(order); ok {
		orderData["payable_amount"] = int64(payable)
	} else {
		orderData["payable_amount"] = int64(order.Deposit + order.ShippingFee)
	}
	if order.PaymentDeadline != nil {
		orderData["payment_deadline"] = order.PaymentDeadline.Format(time.RFC3339)
	} else {
		orderData["payment_deadline"] = nil
	}

	// #1739: expose actual rent figures for ALL statuses so the detail page
	// renders server-computed values and never sums/derives amounts client-side.
	// Amount unit is cents, matching settlement.actual_rent_amount.
	allRentDays, allRentCents := deriveActualRent(db, &order, settlementData, pricingBreakdownData)
	orderData["actual_rent_days"] = allRentDays
	orderData["actual_rent_amount"] = allRentCents

	// #1803 T2/T4: 统一费用明细三段结构（单一数据源 computeSettlement）。
	// fee_detail 为权威结构（returning 实时 / settled 落库重建）；
	// fee_summary 兼容投影已在 T4 移除（前端已全部切换 fee_detail）。
	feeDetail, feeErr := buildFeeDetail(order, db, settlementData)
	if feeErr != nil {
		log.Printf("[GetOrder] build fee detail failed for order %s: %v", order.ID, feeErr)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "结算计算失败，请稍后重试"})
		return
	}
	orderData["fee_detail"] = feeDetail

	var transitInfo *MerchantTransitInfo
	transitInfo = GetMerchantTransitInfo(c.Request.Context(), order.TenantID)
	if transitInfo != nil && transitInfo.MerchantType == models.MerchantTypeControlled {
		orderData["transit_info"] = map[string]string{
			"address": transitInfo.Address,
			"phone":   transitInfo.Phone,
			"contact": transitInfo.ContactName,
		}
		// #1934: 承担矩阵聚合 —— 顾客应付物流费 = ①+②+③（paid_by=customer）；
		// 分段④（paid_by=merchant）不进入顾客口径。
		// audit #1934 Bug1: 列名为 amount（amount_cents 不存在 → 聚合恒 0）；
		// 聚合失败必须 500，不得 log 后以 0 值继续下发。
		var custFee, merchFee int64
		if err := db.Table("transit_shipping_fees").Select("COALESCE(SUM(amount),0)").
			Where("order_id = ? AND paid_by = ?", order.ID, "customer").Scan(&custFee).Error; err != nil {
			log.Printf("[GetOrder] transit fee sum failed: %v", err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "运费汇总失败，请稍后重试"})
			return
		}
		if err := db.Table("transit_shipping_fees").Select("COALESCE(SUM(amount),0)").
			Where("order_id = ? AND paid_by = ?", order.ID, "merchant").Scan(&merchFee).Error; err != nil {
			log.Printf("[GetOrder] transit fee (merchant) sum failed: %v", err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "运费汇总失败，请稍后重试"})
			return
		}
		orderData["logistics_fee_total"] = custFee // 单一项加和（docs/cases/transit.md §3）
		_ = merchFee                               // 分段④商户口径（内部/商户侧展示预留）
		// 调用方可能为受控商户员工（state-machine §4.2）：隐藏下单人三件套
		callerID := middleware.GetUserID(c.Request.Context())
		if order.UserID != "" && callerID != "" && order.UserID != callerID {
			orderData["user_id"] = ""
			orderData["user_name"] = "合作商户客户"
			orderData["user_email"] = ""
			orderData["user_phone"] = ""
		}
	}

	// #1764: merchant (tenant) name for the return settlement thank-you line
	// — resolved by order tenant_id, empty when the merchant record is absent.
	var merchantName string
	if err := db.Table("merchants").Select("name").Where("tenant_id = ?", order.TenantID).Scan(&merchantName).Error; err != nil {
		log.Printf("[GetOrder] merchant lookup failed for tenant=%s: %v", order.TenantID, err)
	}
	// #1934: 受控商户对顾客显示「合作商户」占位（docs/cases/transit.md §7）
	if transitInfo != nil && transitInfo.MerchantType == models.MerchantTypeControlled {
		if merchantName != "" {
			merchantName = "合作商户"
		}
	}
	orderData["merchant_name"] = merchantName

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": orderData,
	})
}

// PayOrder handles order payment (pending -> paid)
func PayOrder(c *gin.Context) {
	orderID := c.Param("id")
	if orderID == "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "缺少订单信息",
		})
		return
	}

	db := database.GetDB().WithContext(c.Request.Context())
	tenantID := middleware.GetTenantID(c.Request.Context())

	var req struct {
		PaymentMethod   string   `json:"payment_method"`
		DeliveryAddress string   `json:"delivery_address"`
		DepositTier     string   `json:"deposit_tier"`  // #2352 Rev.2 D3: 支付页自选 full|reduced（zero 仅 0 押金乐器）
		GuarantorIDs    []string `json:"guarantor_ids"` // reduced 必须 2 位
	}
	// #2881：body 可选（weapp 支付可只带部分字段）。io.EOF = 未传 body，保持原默认语义；
	// 其它绑定错误（坏 JSON / 字段类型错）必须拒绝，不得静默当作未传（禁止静默吞错）。
	if err := c.ShouldBindJSON(&req); err != nil && !errors.Is(err, io.EOF) {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}

	// Find order and check status
	var order models.Order
	query := db.Where("id = ?", orderID)
	if tenantID != "" {
		query = query.Where("tenant_id = ?", tenantID)
	}
	if middleware.GetRole(c.Request.Context()) == "USER" {
		iamSub := middleware.GetUserID(c.Request.Context())
		var localUser models.User
		// #2621 D1：身份查询用身份句柄（users.tenant_id 是 IAM 关系缓存，可能 ≠ JWT tid）。
		if err := database.GetDB().WithContext(database.IdentityCtx(c.Request.Context())).Where("iam_sub = ?", iamSub).First(&localUser).Error; err == nil {
			query = query.Where("user_id = ?", localUser.ID)
		} else {
			query = query.Where("user_id = ?", iamSub)
		}
	}
	if err := query.First(&order).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{
			"code":    40400,
			"message": "未找到订单",
		})
		return
	}
	// #2352 Rev.2 D3/D5: 支付页自选押金档位（确认页不再选择）。
	//   full     → 全额押金（默认；0 担保人）
	//   reduced  → 差额押金（乐器全额>0 + 2 位担保人）
	//   zero     → 仅乐器全额押金==0 时允许
	if req.DepositTier != "" && order.DepositTier != "" {
		// #3516 D-10: after a manual deposit amount edit the order clears
		// deposit_tier; a deposit_tier sent by the payment page must not
		// overwrite the staff-adjusted deposit (same policy as PrepayOrder).
		tier, dep, verr := resolvePaymentDepositTier(req.DepositTier, order.DepositFull, order.DepositReduced, req.GuarantorIDs)
		if verr != nil {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": verr.Error()})
			return
		}
		order.DepositTier = tier
		order.Deposit = dep
		if err := db.Model(&order).Updates(map[string]interface{}{
			"deposit_tier": order.DepositTier,
			"deposit":      order.Deposit,
		}).Error; err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "更新押金档位失败，请稍后重试"})
			return
		}
	}
	// #2331/#2327: 支付分档位闸门——仅 PAYSCORE_ENFORCE=true 时生效；
	// enforce=false（默认）保持现有行为不变（D12）。
	if err := services.AssertOrderPayableIfEnforced(order.DepositTier, order.DepositCreditPath, order.CreditState, orderDepositCents(&order), wechatpay.PayscoreEnforceEnabled()); err != nil {
		c.JSON(http.StatusForbidden, gin.H{
			"code":    40320,
			"message": err.Error(),
		})
		return
	}

	// Guest (tid empty): derive tenant/org from order (which inherited from instrument)
	if tenantID == "" {
		tenantID = order.TenantID
	}

	if order.Status != models.OrderStatusReserved {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "仅当订单状态为已预订时才能支付",
		})
		return
	}

	// Update order status to paid
	if err := db.Model(&order).Update("status", models.OrderStatusPaid).Error; err != nil {
		log.Printf("[PayOrder] update order status failed: orderID=%s err=%v", orderID, err)
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "更新订单状态失败，请稍后重试",
		})
		return
	}

	// Update delivery_address if provided（#2010 S2: 写入 orders.delivery_address）
	if req.DeliveryAddress != "" {
		if err := db.Model(&models.Order{}).Where("id = ?", orderID).Update("delivery_address", req.DeliveryAddress).Error; err != nil {
			log.Printf("[PayOrder] update delivery address failed: orderID=%s err=%v", orderID, err)
			c.JSON(http.StatusInternalServerError, gin.H{
				"code":    50000,
				"message": "更新收货地址失败，请稍后重试",
			})
			return
		}
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"order_id":   orderID,
			"old_status": models.OrderStatusReserved,
			"new_status": models.OrderStatusPaid,
			"updated_at": time.Now().Format(time.RFC3339),
		},
	})
}

// PickupOrder confirms order pickup (paid -> in_lease)
func PickupOrder(c *gin.Context) {
	orderID := c.Param("id")
	if orderID == "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "order_id is required",
		})
		return
	}

	db := database.GetDB().WithContext(c.Request.Context())
	tenantID := middleware.GetTenantID(c.Request.Context())

	// Find order and check status
	var order models.Order
	query := db.Where("id = ?", orderID)
	if tenantID != "" {
		query = query.Where("tenant_id = ?", tenantID)
	}
	if middleware.GetRole(c.Request.Context()) == "USER" {
		iamSub := middleware.GetUserID(c.Request.Context())
		var localUser models.User
		// #2621 D1：身份查询用身份句柄（users.tenant_id 是 IAM 关系缓存，可能 ≠ JWT tid）。
		if err := database.GetDB().WithContext(database.IdentityCtx(c.Request.Context())).Where("iam_sub = ?", iamSub).First(&localUser).Error; err == nil {
			query = query.Where("user_id = ?", localUser.ID)
		} else {
			query = query.Where("user_id = ?", iamSub)
		}
	}
	if err := query.First(&order).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{
			"code":    40400,
			"message": "order not found",
		})
		return
	}

	if order.Status != models.OrderStatusPaid {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "仅当订单状态为已支付时才能取货",
		})
		return
	}

	// Update order status to in_lease
	if err := db.Model(&order).Update("status", models.OrderStatusInLease).Error; err != nil {
		log.Printf("[PickupOrder] update order status failed: orderID=%s err=%v", orderID, err)
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "更新订单状态失败，请稍后重试",
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"order_id":   orderID,
			"old_status": models.OrderStatusPaid,
			"new_status": models.OrderStatusInLease,
			"updated_at": time.Now().Format(time.RFC3339),
		},
	})
}

// ReturnOrder initiates order return (in_lease -> returning)
func ReturnOrder(c *gin.Context) {
	orderID := c.Param("id")
	if orderID == "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "缺少订单信息",
		})
		return
	}

	var req struct {
		CourierCompany string   `json:"courier_company"`
		TrackingNumber string   `json:"tracking_number"`
		Photos         []string `json:"photos"`
	}
	// Body is optional for weapp (will fill logistics later)
	// #2881：io.EOF = 未传 body（weapp 稍后补物流）→ 保持可选；坏 JSON / 类型错 → 400/40002 + bindmsg
	if err := c.ShouldBindJSON(&req); err != nil && !errors.Is(err, io.EOF) {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}

	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	// Find order
	var order models.Order
	if err := db.Where("id = ?", orderID).First(&order).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{
			"code":    40400,
			"message": "未找到订单",
		})
		return
	}

	if order.Status != models.OrderStatusInLease && order.Status != models.OrderStatusExpired {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "仅租赁中或已超期的订单可以归还",
		})
		return
	}
	fromStatus := order.Status

	// Verify user ownership (customer-facing, no tenant context)
	userID := middleware.GetUserID(ctx)
	var localUser models.User
	// #2621 D1：身份查询用身份句柄（users.tenant_id 是 IAM 关系缓存，可能 ≠ JWT tid）。
	if err := database.GetDB().WithContext(database.IdentityCtx(ctx)).Where("iam_sub = ?", userID).First(&localUser).Error; err == nil {
		userID = localUser.ID
	}
	if order.UserID != userID {
		c.JSON(http.StatusForbidden, gin.H{
			"code":    40300,
			"message": "无权操作该订单",
		})
		return
	}

	now := time.Now()
	// Fail-closed: compute the settlement preview against the post-return order
	// shape BEFORE any state mutation. A settlement validation failure returns
	// 500 with zero side effects (no status/log/photo/history writes).
	previewOrder := order
	previewOrder.Status = models.OrderStatusReturning
	previewOrder.CourierCompany = stringPtr(req.CourierCompany)
	previewOrder.TrackingNumber = stringPtr(req.TrackingNumber)
	previewOrder.ReturnedAt = &now
	settlementPreview, previewErr := computeSettlement(previewOrder, db)
	if previewErr != nil {
		log.Printf("[ReturnOrder] compute settlement preview failed for order %s: %v", orderID, previewErr)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "结算计算失败，请稍后重试"})
		return
	}

	// Update order status: in_lease -> returning
	if err := db.Model(&models.Order{}).Where("id = ? AND tenant_id = ?", orderID, order.TenantID).
		Updates(map[string]interface{}{
			"status":          models.OrderStatusReturning,
			"courier_company": req.CourierCompany,
			"tracking_number": req.TrackingNumber,
			"returned_at":     now,
		}).Error; err != nil {
		log.Printf("[ReturnOrder] update order status failed: orderID=%s err=%v", orderID, err)
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "更新订单状态失败，请稍后重试",
		})
		return
	}

	// Order timeline (order_logs) — return submission must be visible
	if err := db.Create(&models.OrderLog{
		OrderID:      orderID,
		Event:        fmt.Sprintf("已提交归还（%s，单号 %s）", req.CourierCompany, req.TrackingNumber),
		OperatorID:   stringPtr(middleware.GetUserID(ctx)),
		OperatorName: stringPtr(middleware.GetName(ctx)),
		CreatedAt:    now,
	}).Error; err != nil {
		log.Printf("[ReturnOrder] failed to write order log: %v", err)
	}

	// Save return photos to instrument_media
	if len(req.Photos) > 0 && order.InstrumentID != "" {
		batchID := uuid.New().String()
		for i, photoURL := range req.Photos {
			media := models.InstrumentMedia{
				ID:           uuid.New().String(),
				TenantID:     order.TenantID,
				OrgID:        order.OrgID,
				InstrumentID: &order.InstrumentID,
				ObjectType:   "order",
				ObjectID:     stringPtr(orderID),
				BatchID:      batchID,
				BatchType:    "returning",
				FileName:     fmt.Sprintf("return_%d.jpg", i+1),
				FileType:     "image",
				StorageKey:   photoURL,
				IsDisplay:    false,
				SortOrder:    i,
				CreatedAt:    time.Now(),
			}
			if err := db.Create(&media).Error; err != nil {
				log.Printf("[ReturnOrder] Failed to save photo %d: %v", i, err)
			}
		}
	}

	// Instrument stays rented during return transit
	if err := db.Model(&models.Instrument{}).Where("id = ?", order.InstrumentID).
		Update("stock_status", models.StockStatusRented).Error; err != nil {
		log.Printf("[ReturnOrder] update instrument stock failed: instrumentID=%s err=%v", order.InstrumentID, err)
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "更新乐器状态失败，请稍后重试",
		})
		return
	}

	// Record audit log（#2062：经统一 helper 写合法 JSON，失败不阻断）
	writeAuditLog(db, order.TenantID, userID, "return_order", "", orderID, map[string]interface{}{
		"event": "return", "courier": req.CourierCompany, "tracking": req.TrackingNumber,
	})

	history := models.OrderStatusHistory{
		ID:         uuid.New().String(),
		TenantID:   order.TenantID,
		OrderID:    orderID,
		StatusFrom: fromStatus,
		StatusTo:   models.OrderStatusReturning,
		Notes:      "顾客发起归还",
		ChangedBy:  stringPtr(userID),
		ChangedAt:  now,
	}
	if err := db.Create(&history).Error; err != nil {
		log.Printf("[ReturnOrder] write order status history failed: orderID=%s err=%v", orderID, err)
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "记录订单状态变更失败，请稍后重试",
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"order_id":   orderID,
			"old_status": fromStatus,
			"new_status": models.OrderStatusReturning,
			// Stage-1 settlement preview (#1494): read-only cost details so the
			// user sees updated figures without an immediate refund.
			"settlement_preview": settlementPreview.Breakdown,
		},
	})
}

// CancelOrder cancels an order (pending -> cancelled)
func CancelOrder(c *gin.Context) {
	orderID := c.Param("id")
	if orderID == "" {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "order_id is required",
		})
		return
	}

	db := database.GetDB().WithContext(c.Request.Context())
	// #2261 返工：显式模式下必须限定租户
	tenantID := middleware.GetTenantID(c.Request.Context())

	// Find order and check status
	var order models.Order
	if err := db.Where("id = ? AND tenant_id = ?", orderID, tenantID).First(&order).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{
			"code":    40400,
			"message": "order not found",
		})
		return
	}

	if order.Status != models.OrderStatusReserved && order.Status != models.OrderStatusPaid {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "仅当订单状态为已预订或已支付时才能取消订单",
		})
		return
	}

	// Restore inventory when cancelling order
	if err := db.Model(&models.Instrument{}).Where("id = ?", order.InstrumentID).Update("stock_status", models.StockStatusAvailable).Error; err != nil {
		// Log error but continue with cancellation
	}

	// Update order status to cancelled
	if err := db.Model(&order).Update("status", models.OrderStatusCancelled).Error; err != nil {
		log.Printf("[CancelOrder] update order status failed: orderID=%s err=%v", orderID, err)
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "更新订单状态失败，请稍后重试",
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"order_id":   orderID,
			"old_status": order.Status,
			"new_status": models.OrderStatusCancelled,
			"updated_at": time.Now().Format(time.RFC3339),
		},
	})
}

// CancelOrderByCustomer allows a customer to cancel their own order.
// Reserved orders: direct cancel + refund points.
// Paid/pending_shipment orders: cancel + create refund session.
// Registered in userOptionalAuth — customer JWT has no tenant/org context.
func CancelOrderByCustomer(c *gin.Context) {
	orderID := c.Param("id")
	if orderID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "缺少订单信息"})
		return
	}
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	var order models.Order
	if err := db.Where("id = ?", orderID).First(&order).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "未找到订单"})
		return
	}
	userID := middleware.GetUserID(ctx)
	var localUser models.User
	if err := database.GetDB().WithContext(database.IdentityCtx(ctx)).Where("iam_sub = ?", userID).First(&localUser).Error; err == nil {
		userID = localUser.ID
	}
	if order.UserID != userID {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "无权操作该订单"})
		return
	}
	switch order.Status {
	case models.OrderStatusReserved, models.OrderStatusPaid,
		models.OrderStatusPendingShipment:
	default:
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "当前订单状态不允许取消"})
		return
	}
	oldStatus := order.Status
	tx := db.Begin()
	if err := tx.Model(&models.Instrument{}).Where("id = ?", order.InstrumentID).
		Update("stock_status", models.StockStatusAvailable).Error; err != nil {
		tx.Rollback()
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "取消订单失败，请稍后重试"})
		return
	}
	if err := tx.Model(&order).Update("status", models.OrderStatusCancelled).Error; err != nil {
		tx.Rollback()
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "取消订单失败，请稍后重试"})
		return
	}
	history := models.OrderStatusHistory{
		ID:         uuid.New().String(),
		TenantID:   order.TenantID,
		OrderID:    orderID,
		StatusFrom: oldStatus,
		StatusTo:   models.OrderStatusCancelled,
		Notes:      "顾客取消订单",
		ChangedBy:  stringPtr(userID),
		ChangedAt:  time.Now(),
	}
	if err := tx.Create(&history).Error; err != nil {
		tx.Rollback()
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "取消订单失败，请稍后重试"})
		return
	}
	if err := refundOrderPointsFailClosedTx(tx, &order); err != nil {
		tx.Rollback()
		log.Printf("[CancelOrderByCustomer] points restore failed for %s: %v", orderID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "取消失败，请稍后重试"})
		return
	}
	if err := tx.Commit().Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "取消订单失败，请稍后重试"})
		return
	}

	if oldStatus == models.OrderStatusPaid || oldStatus == models.OrderStatusPendingShipment {
		refundAmount := effectiveCashPaid(db, order)
		refundStatus := ""
		if refundAmount > 0 {
			outRefundNo := fmt.Sprintf("can_%s_%d", orderID[:8], time.Now().Unix())
			refundRecord := models.OrderRefundRecord{
				ID:          uuid.New().String(),
				TenantID:    order.TenantID,
				OrderID:     &orderID,
				Amount:      refundAmount,
				OutRefundNo: &outRefundNo,
				Reason:      strPtr("顾客取消订单"),
				Status:      "pending",
				CreatedAt:   time.Now(),
				UpdatedAt:   time.Now(),
			}
			var paymentRecord models.OrderPaymentRecord
			if err := db.Where("order_id = ? AND order_type = ? AND status = ?", orderID, "rent", "paid").
				First(&paymentRecord).Error; err == nil && paymentRecord.OutTradeNo != nil && paymentRecord.Amount > 0 {
				refundRecord.PaymentRecordID = &paymentRecord.ID
				cfg := wechatpay.GetConfig()
				client := wechatpay.GetClient()
				_, refundErr := client.Refund(context.Background(), wechatpay.RefundParams{
					OutTradeNo:   *paymentRecord.OutTradeNo,
					OutRefundNo:  outRefundNo,
					TotalAmount:  int64(paymentRecord.Amount),
					RefundAmount: int64(refundAmount),
					Reason:       "顾客取消订单",
					NotifyURL:    cfg.RefundNotifyURL,
				})
				if refundErr != nil {
					refundRecord.Status = "failed"
					fr := refundErr.Error()
					refundRecord.FailReason = &fr
					log.Printf("[CancelOrderByCustomer] refund failed for order %s: %v", orderID, refundErr)
				}
			}
			db.Create(&refundRecord)
			refundStatus = refundRecord.Status
		}
		ledgerCash := effectiveCashPaid(db, order)
		c.JSON(http.StatusOK, gin.H{
			"code": 20000,
			"data": gin.H{
				"order_id":      orderID,
				"old_status":    oldStatus,
				"new_status":    models.OrderStatusCancelled,
				"refund_amount": refundAmount,
				"refund_status": refundStatus,
				"breakdown": gin.H{
					"total_paid":     ledgerCash + order.PrepaidPointsUsed + order.GiftPointsUsed,
					"cash_paid":      ledgerCash,
					"prepaid_used":   order.PrepaidPointsUsed,
					"gift_used":      order.GiftPointsUsed,
					"total_refund":   ledgerCash + order.PrepaidPointsUsed + order.GiftPointsUsed,
					"cash_refund":    ledgerCash,
					"prepaid_refund": order.PrepaidPointsUsed,
					"gift_refund":    order.GiftPointsUsed,
				},
			},
		})
		return
	}
	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"order_id":   orderID,
			"old_status": models.OrderStatusReserved,
			"new_status": models.OrderStatusCancelled,
		},
	})
}

// StaffCancelOrder POST /api/warehouse/orders/:id/staff-cancel
// Site staff cancels a paid/pending_shipment order (e.g. deposit-free order
// whose guarantors fail verification, #1557). Refunds the original payment
// path like the customer cancellation flow.
func StaffCancelOrder(c *gin.Context) {
	orderID := c.Param("id")
	if orderID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "order_id is required"})
		return
	}
	var req struct {
		Reason string `json:"reason"`
	}
	if err := c.ShouldBindJSON(&req); err != nil && !errors.Is(err, io.EOF) {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	var order models.Order
	if err := db.Where("id = ?", orderID).First(&order).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "order not found"})
		return
	}
	if order.Status != models.OrderStatusPaid && order.Status != models.OrderStatusPendingShipment {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "仅当订单状态为已支付或待发货时，员工才能取消订单"})
		return
	}
	oldStatus := order.Status
	operatorID := middleware.GetUserID(ctx)
	operatorName := ""
	var localUser models.User
	if err := db.Where("iam_sub = ?", operatorID).First(&localUser).Error; err == nil && localUser.Name != "" {
		operatorName = localUser.Name
	}
	tx := db.Begin()
	if err := tx.Model(&models.Instrument{}).Where("id = ?", order.InstrumentID).
		Update("stock_status", models.StockStatusAvailable).Error; err != nil {
		tx.Rollback()
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "取消订单失败，请稍后重试"})
		return
	}
	if err := tx.Model(&order).Update("status", models.OrderStatusCancelled).Error; err != nil {
		tx.Rollback()
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "取消订单失败，请稍后重试"})
		return
	}
	history := models.OrderStatusHistory{
		ID:         uuid.New().String(),
		TenantID:   order.TenantID,
		OrderID:    orderID,
		StatusFrom: oldStatus,
		StatusTo:   models.OrderStatusCancelled,
		Notes:      "员工取消订单",
		ChangedBy:  stringPtr(operatorID),
		ChangedAt:  time.Now(),
	}
	if err := tx.Create(&history).Error; err != nil {
		tx.Rollback()
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "取消订单失败，请稍后重试"})
		return
	}
	logEvent := "员工取消订单"
	if req.Reason != "" {
		logEvent = fmt.Sprintf("员工取消订单: %s", req.Reason)
	}
	if err := tx.Create(&models.OrderLog{
		OrderID: orderID, Event: logEvent, OperatorID: stringPtr(operatorID),
		OperatorName: stringPtr(operatorName), CreatedAt: time.Now(),
	}).Error; err != nil {
		tx.Rollback()
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "取消订单失败，请稍后重试"})
		return
	}
	if err := refundOrderPointsFailClosedTx(tx, &order); err != nil {
		tx.Rollback()
		log.Printf("[StaffCancelOrder] points restore failed for %s: %v", orderID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "取消失败，请稍后重试"})
		return
	}
	if err := tx.Commit().Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "取消订单失败，请稍后重试"})
		return
	}

	refundAmount := effectiveCashPaid(db, order)
	refundStatus := ""
	if refundAmount > 0 {
		outRefundNo := fmt.Sprintf("scn_%s_%d", orderID[:8], time.Now().Unix())
		refundRecord := models.OrderRefundRecord{
			ID: uuid.New().String(), TenantID: order.TenantID, OrderID: &orderID,
			Amount: refundAmount, OutRefundNo: &outRefundNo, Reason: strPtr("员工取消订单"),
			Status: "pending", CreatedAt: time.Now(), UpdatedAt: time.Now(),
		}
		var paymentRecord models.OrderPaymentRecord
		if err := db.Where("order_id = ? AND order_type = ? AND status = ?", orderID, "rent", "paid").
			First(&paymentRecord).Error; err == nil && paymentRecord.OutTradeNo != nil && paymentRecord.Amount > 0 {
			refundRecord.PaymentRecordID = &paymentRecord.ID
			cfg := wechatpay.GetConfig()
			client := wechatpay.GetClient()
			_, refundErr := client.Refund(context.Background(), wechatpay.RefundParams{
				OutTradeNo: *paymentRecord.OutTradeNo, OutRefundNo: outRefundNo,
				TotalAmount: int64(paymentRecord.Amount), RefundAmount: int64(refundAmount),
				Reason: "员工取消订单", NotifyURL: cfg.RefundNotifyURL,
			})
			if refundErr != nil {
				refundRecord.Status = "failed"
				fr := refundErr.Error()
				refundRecord.FailReason = &fr
				log.Printf("[StaffCancelOrder] refund failed for order %s: %v", orderID, refundErr)
			}
		}
		db.Create(&refundRecord)
		refundStatus = refundRecord.Status
	}
	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"order_id": orderID, "old_status": oldStatus, "new_status": models.OrderStatusCancelled,
			"refund_amount": refundAmount, "refund_status": refundStatus,
		},
	})
}

// GetOrderByInstrumentSN GET /api/orders/by-instrument-sn - Find active order by instrument SN
func GetOrderByInstrumentSN(c *gin.Context) {
	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)
	sn := c.Query("sn")

	if sn == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "请提供乐器序列号"})
		return
	}

	db := database.GetDB().WithContext(ctx)

	var instrument models.Instrument
	if tenantID != "" {
		if err := db.Where("sn = ? AND tenant_id = ?", sn, tenantID).First(&instrument).Error; err != nil {
			c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "未找到乐器"})
			return
		}
	} else {
		if err := db.Where("sn = ?", sn).First(&instrument).Error; err != nil {
			c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "未找到乐器"})
			return
		}
	}

	var order models.Order
	if err := db.Where("instrument_id = ? AND status NOT IN ?",
		instrument.ID, []string{models.OrderStatusCancelled, models.OrderStatusCompleted}).
		Order("created_at DESC").First(&order).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "未找到该乐器的活跃订单"})
		return
	}

	// #2352 F1: 本人未支付订单要能「继续支付」，需要截止时间与归属判定
	// （is_mine 由服务端按 JWT 计算，避免把 user_id 暴露给任意访问者）。
	viewerID := middleware.GetUserID(ctx)
	data := gin.H{
		"order_id":      order.ID,
		"order_status":  order.Status,
		"instrument_id": instrument.ID,
		"instrument_sn": sn,
		"start_date":    order.StartDate,
		"end_date":      order.EndDate,
		"deposit":       order.Deposit,
		"is_mine":       viewerID != "" && order.UserID == viewerID,
	}
	if order.PaymentDeadline != nil {
		data["payment_deadline"] = order.PaymentDeadline.Format(time.RFC3339)
	} else {
		data["payment_deadline"] = nil
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": data})
}

// GetOrderLogs retrieves ordered timeline of events for an order
func GetOrderLogs(c *gin.Context) {
	orderID := c.Param("id")
	if orderID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "缺少订单信息"})
		return
	}

	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	tenantID := middleware.GetTenantID(ctx)
	userID := middleware.GetUserID(ctx)
	role := middleware.GetRole(ctx)
	// 匿名（无 tenant 且无 userID）不得读取订单日志（#1694 泄漏修复）。
	if tenantID == "" && userID == "" {
		c.JSON(http.StatusUnauthorized, gin.H{"code": 40100, "message": "请先登录"})
		return
	}

	// Data isolation (#3515 D-1): same single visibility predicate as GetOrder.
	query := db.Where("id = ?", orderID)
	if role == "USER" {
		if tenantID != "" {
			query = query.Where("tenant_id = ?", tenantID)
		}
		if userID != "" {
			var localUser models.User
			// #2621 D1：身份/归属判定用身份句柄（users.tenant_id 是 IAM 关系缓存，可能 ≠ JWT tid）。
			if err := database.GetDB().WithContext(database.IdentityCtx(ctx)).Where("iam_sub = ?", userID).First(&localUser).Error; err == nil {
				query = query.Where("user_id = ?", localUser.ID)
			} else {
				query = query.Where("user_id = ?", userID)
			}
		}
	} else {
		query = applyOrderVisibilityScope(query, ctx)
	}
	var order models.Order
	if err := query.First(&order).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "未找到订单"})
		return
	}

	type logEntry struct {
		Event      string          `json:"event"`
		EventLabel string          `json:"event_label"`
		Time       time.Time       `json:"time"`
		Operator   string          `json:"operator"`
		Detail     json.RawMessage `json:"detail"`
		CreatedAt  time.Time       `json:"created_at"`
	}
	logs := []logEntry{}

	// Resolve customer display name for log display (fallback: "顾客")
	audience := displayAudience(ctx)
	customerName := "顾客"
	var customer models.User
	if order.UserID != "" {
		if err := db.Where("id = ?", order.UserID).First(&customer).Error; err == nil {
			names := loadDisplayNames(ctx, db, displayTenantIDFor(ctx, order.TenantID), audience, []models.User{customer})
			if names[customer.ID] != "" {
				customerName = names[customer.ID]
			}
		}
	}
	// #3302：批量预解析 ChangedBy 操作人（按受众；system/占位语义保留）。
	var logHistory []models.OrderStatusHistory
	db.Where("order_id = ?", orderID).Order("changed_at ASC").Find(&logHistory)
	var logOrderLogs []models.OrderLog
	db.Where("order_id = ?", orderID).Order("created_at DESC").Find(&logOrderLogs)
	changedByIDs := make([]string, 0)
	for _, h := range logHistory {
		if h.ChangedBy != nil && *h.ChangedBy != "" {
			changedByIDs = append(changedByIDs, *h.ChangedBy)
		}
	}
	for _, ol := range logOrderLogs {
		if ol.OperatorID != nil && *ol.OperatorID != "" {
			changedByIDs = append(changedByIDs, *ol.OperatorID)
		}
	}
	if customer.ID != "" {
		changedByIDs = append(changedByIDs, customer.ID, customer.IAMSub)
	}
	// #3302 Bug 3：展示租户 = 订单租户（不是操作人 users.tenant_id），避免跨租户串号。
	resolvedOperatorNames := loadDisplayNamesByIDsForTenant(ctx, db, order.TenantID, audience, changedByIDs)

	// resolveOperatorName resolves a name for a ChangedBy reference (local user id or IAM sub).
	// Priority: shared display-name resolver → local by id → local by iam_sub → IAM fetch (+ cache update) → fallback.
	resolveOperatorName := func(changedBy string) string {
		if n := resolvedOperatorNames[changedBy]; n != "" {
			return n
		}
		// 1. Local by id (ChangedBy stores local user id in most flows)
		var operator models.User
		if err := db.Where("id = ?", changedBy).First(&operator).Error; err == nil && operator.ID != "" {
			if operator.Name != "" {
				return operator.Name
			}
			// found locally but name empty → try IAM via iam_sub
			if operator.IAMSub != "" {
				iamClient := services.NewIAMClient()
				if iamUser, iamErr := iamClient.GetUser(operator.IAMSub); iamErr == nil && iamUser.Name != "" {
					db.Model(&models.User{}).Where("id = ?", operator.ID).
						Update("name", iamUser.Name)
					return iamUser.Name
				}
			}
			return "顾客"
		}
		// 2. Local by iam_sub (some flows store IAM sub)
		if err := db.Where("iam_sub = ?", changedBy).First(&operator).Error; err == nil && operator.ID != "" {
			if operator.Name != "" {
				return operator.Name
			}
			// found locally but name empty → try IAM
			iamClient := services.NewIAMClient()
			if iamUser, iamErr := iamClient.GetUser(changedBy); iamErr == nil && iamUser.Name != "" {
				db.Model(&models.User{}).Where("id = ?", operator.ID).
					Update("name", iamUser.Name)
				return iamUser.Name
			}
			return "顾客"
		}
		// 3. Fall back to order owner (customer) name when changedBy matches the owner
		if order.UserID != "" && (changedBy == order.UserID || changedBy == customer.IAMSub) {
			return customerName
		}
		// 4. Not found locally → try IAM directly with changedBy as IAM sub
		iamClient := services.NewIAMClient()
		if iamUser, iamErr := iamClient.GetUser(changedBy); iamErr == nil && iamUser.Name != "" {
			return iamUser.Name
		}
		return "顾客"
	}

	// 1. Order created
	logs = append(logs, logEntry{
		Event:      "created",
		EventLabel: orderEventLabel("created"),
		Time:       order.CreatedAt,
		Operator:   customerName,
		CreatedAt:  order.CreatedAt,
	})

	// Explicit order logs (renewal, overdue, etc.) — loaded before the history
	// pass so the dedup logic (#1701) can compare against them.
	var orderLogs []models.OrderLog
	db.Where("order_id = ?", orderID).Order("created_at DESC").Find(&orderLogs)

	// 2. Status transitions from order_status_history
	// Dedup (#1701): skip a history entry when an explicit order_log already
	// describes the same transition (order_logs carries richer copy like
	// "已发货（顺丰，单号 xx）"). Keep order_logs; drop the bare history row.
	statusKeyword := map[string][]string{
		"shipped":          {"已发货"},
		"in_lease":         {"已签收", "租赁开始"},
		"returning":        {"归还"},
		"returned":         {"已归还"},
		"completed":        {"完成"},
		"cancelled":        {"取消"},
		"expired":          {"超期", "逾期"},
		"pending_shipment": {"发货"},
	}
	var history []models.OrderStatusHistory
	db.Where("order_id = ?", orderID).Order("changed_at ASC").Find(&history)
	for _, h := range history {
		if keywords, ok := statusKeyword[h.StatusTo]; ok {
			duplicated := false
			for _, ol := range orderLogs {
				for _, kw := range keywords {
					if strings.Contains(ol.Event, kw) {
						duplicated = true
						break
					}
				}
				if duplicated {
					break
				}
			}
			if duplicated {
				continue
			}
		}
		op := "顾客"
		if h.ChangedBy != nil {
			op = resolveOperatorName(*h.ChangedBy)
		}
		eventLabel := h.StatusTo
		logs = append(logs, logEntry{
			Event:      eventLabel,
			EventLabel: orderEventLabel(eventLabel),
			Time:       h.ChangedAt,
			Operator:   op,
			CreatedAt:  h.CreatedAt,
		})
	}

	// 3. Settlement confirmed (from settlements table)
	var settlement models.Settlement
	if err := db.Where("order_id = ?", orderID).Order("created_at DESC").First(&settlement).Error; err == nil {
		logs = append(logs, logEntry{
			Event:      "settlement_confirmed",
			EventLabel: orderEventLabel("settlement_confirmed"),
			Time:       settlement.CreatedAt,
			Operator:   "system",
			CreatedAt:  settlement.CreatedAt,
		})
	}

	// 4. Explicit order logs (renewal, overdue, etc.) — orderLogs loaded above
	// (before the history pass) for dedup; reuse it here.
	for _, ol := range orderLogs {
		op := "system"
		if ol.OperatorID != nil && *ol.OperatorID != "" {
			op = resolveOperatorName(*ol.OperatorID)
		} else if strings.HasPrefix(ol.Event, "已支付") || ol.Event == "renewed" || strings.HasPrefix(ol.Event, "续期 ") {
			// 支付/续期由顾客主动发起；52835216 之前的存量日志 OperatorID 为空，
			// 语义上归属订单主人而非系统（#1835）。
			op = customerName
		}
		logs = append(logs, logEntry{
			Event:      ol.Event,
			EventLabel: orderEventLabel(ol.Event),
			Time:       ol.CreatedAt,
			Operator:   op,
			Detail:     orderLogDetailRaw(ol.Detail),
			CreatedAt:  ol.CreatedAt,
		})
	}

	// Sort by time descending (newest first)
	sort.Slice(logs, func(i, j int) bool {
		return logs[i].Time.After(logs[j].Time)
	})

	total := len(logs)
	page, _ := strconv.Atoi(c.DefaultQuery("page", "1"))
	pageSize, _ := strconv.Atoi(c.DefaultQuery("pageSize", "15"))
	if page < 1 {
		page = 1
	}
	pageSize = clampPageSize(pageSize, 15, maxPageSize)
	start := (page - 1) * pageSize
	if start > total {
		start = total
	}
	end := start + pageSize
	if end > total {
		end = total
	}
	paginated := logs[start:end]

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"logs":     paginated,
			"total":    total,
			"page":     page,
			"pageSize": pageSize,
		},
	})
}

// AdminUpdateOrder allows merchant/site admins (in DEBUG_MODE) to override order dates and status.
func AdminUpdateOrder(c *gin.Context) {
	orderID := c.Param("id")
	if orderID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请先选择订单"})
		return
	}

	var req struct {
		StartDate   string `json:"start_date"`
		EndDate     string `json:"end_date"`
		Status      string `json:"status"`
		DeliveredAt string `json:"delivered_at"`
		ReturnedAt  string `json:"returned_at"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		// #2881：绑定失败统一走 bindmsg
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}

	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	updates := map[string]interface{}{}
	if req.Status != "" {
		updates["status"] = req.Status
	}
	if req.StartDate != "" {
		updates["start_date"] = req.StartDate
	}
	if req.EndDate != "" {
		updates["end_date"] = req.EndDate
	}
	if req.DeliveredAt != "" {
		updates["delivered_at"] = req.DeliveredAt
	} else if c.Query("clear_delivered") == "1" {
		updates["delivered_at"] = gorm.Expr("NULL")
	}
	if req.ReturnedAt != "" {
		updates["returned_at"] = req.ReturnedAt
	} else if c.Query("clear_returned") == "1" {
		updates["returned_at"] = gorm.Expr("NULL")
	}
	if len(updates) == 0 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "没有需要更新的内容"})
		return
	}

	// #2261 返工：显式模式更新必须限定租户
	tenantID := middleware.GetTenantID(ctx)
	res := db.Model(&models.Order{}).Where("id = ? AND tenant_id = ?", orderID, tenantID).Updates(updates)
	if res.Error != nil {
		log.Printf("[AdminUpdateOrder] update order failed: orderID=%s tenantID=%s err=%v", orderID, tenantID, res.Error)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "更新订单失败，请稍后重试"})
		return
	}
	if res.RowsAffected == 0 {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "order not found"})
		return
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "更新成功"})
}

// refundOrderPoints restores prepaid/gift points and returns an explicit error
// when the actual restoration does not match the expected amount (#3710 §5).
func refundOrderPoints(db *gorm.DB, order *models.Order) error {
	return refundOrderPointsFailClosedTx(db, order)
}

func GetOrdersByOutTradeNo(c *gin.Context) {
	ctx := c.Request.Context()
	outTradeNo := c.Param("out_trade_no")

	if outTradeNo == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "缺少支付流水号，无法继续"})
		return
	}

	db := database.GetDB().WithContext(ctx)
	// #2261 返工：显式模式关闭自动范围后，必须显式限定租户
	tenantID := middleware.GetTenantID(ctx)

	var session models.PaymentSession
	if err := db.Where("out_trade_no = ? AND tenant_id = ?", outTradeNo, tenantID).First(&session).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "未找到支付会话，请重新发起支付"})
		return
	}

	var links []models.SessionOrderLink
	if err := db.Where("session_id = ?", session.ID).Find(&links).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询订单关联信息失败，请稍后重试"})
		return
	}

	if len(links) == 0 {
		c.JSON(http.StatusOK, gin.H{"code": 20000, "data": struct {
			Orders []models.Order `json:"orders"`
		}{Orders: []models.Order{}}})
		return
	}

	orderIDs := make([]string, 0, len(links))
	for _, link := range links {
		orderIDs = append(orderIDs, link.OrderID)
	}

	var orders []models.Order
	if err := db.Where("id IN ? AND tenant_id = ?", orderIDs, tenantID).Find(&orders).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询订单列表失败，请稍后重试"})
		return
	}

	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{
		"orders": orders,
	}})
}

// resolvePaymentDepositTier 落实 #2352 Rev.2 D3：支付页自选档位。
//
//	full    → 全额押金（默认）
//	reduced → 差额押金（乐器全额>0 且有差额配置 + 至少 2 位担保人）
//	zero    → 仅乐器全额押金 == 0
func resolvePaymentDepositTier(tier string, fullDeposit, reducedDeposit *models.Cents, guarantorIDs []string) (string, models.Cents, error) {
	fullYuan := 0.0
	if fullDeposit != nil {
		fullYuan = fullDeposit.ToYuan()
	}
	switch tier {
	case models.DepositTierFull:
		if fullDeposit == nil {
			return models.DepositTierFull, 0, nil
		}
		return models.DepositTierFull, *fullDeposit, nil
	case models.DepositTierZero:
		if err := validateZeroTierForFullDeposit(models.DepositTierZero, fullYuan); err != nil {
			return "", 0, err
		}
		return models.DepositTierZero, 0, nil
	case models.DepositTierReduced:
		if fullYuan <= 0 || reducedDeposit == nil {
			return "", 0, errors.New("reduced deposit tier is unavailable for this instrument")
		}
		ids := 0
		for _, id := range guarantorIDs {
			if id != "" {
				ids++
			}
		}
		if ids < 2 {
			return "", 0, errors.New("reduced-deposit order requires at least 2 guarantors")
		}
		return models.DepositTierReduced, *reducedDeposit, nil
	default:
		return "", 0, errors.New("invalid deposit_tier")
	}
}
