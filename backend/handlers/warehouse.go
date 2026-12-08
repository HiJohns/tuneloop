package handlers

import (
	"encoding/json"
	"fmt"
	"log"
	"math"
	"net/http"
	"strconv"
	"strings"
	"time"

	"tuneloop-backend/bindmsg"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"gorm.io/gorm"
)

func stringPtr(s string) *string {
	return &s
}

// resolveSiteIDByOrg maps an organization ID to a site primary key (#2511).
//
// Background: #1889 asked the repair flow to record where an instrument
// physically is so the acceptance gate can verify it. Its fallback branch wrote
// `order.OrgID` (an organization ID) straight into `instruments.current_site_id`,
// which is a `sites.id` column — a cross-domain write that made acceptance look
// the site up in `site_members` and never find it.
//
// Deterministic strategy (Decision Lock D1):
//   - exactly one site in the org → that site
//   - several sites → prefer the anchor site (`sites.org_id == sites.tenant_id`),
//     otherwise the oldest by `created_at`
//   - no site / query error → "" so callers keep the existing value and WARN
//
// It must never return the organization ID itself.
func resolveSiteIDByOrg(db *gorm.DB, orgID string) string {
	if orgID == "" {
		return ""
	}
	var sites []models.Site
	if err := db.Where("org_id = ?", orgID).Order("created_at asc").Find(&sites).Error; err != nil {
		log.Printf("[WARN] #2511: failed to resolve site for org %q: %v", orgID, err)
		return ""
	}
	if len(sites) == 0 {
		return ""
	}
	if len(sites) == 1 {
		return sites[0].ID
	}
	for _, site := range sites {
		if site.TenantID != "" && site.OrgID == site.TenantID {
			return site.ID
		}
	}
	return sites[0].ID
}

type WarehouseHandler struct{}

func NewWarehouseHandler() *WarehouseHandler {
	return &WarehouseHandler{}
}

// GET /api/warehouse/orders - Get order list with status filter
func (h *WarehouseHandler) ListOrders(c *gin.Context) {
	ctx := c.Request.Context()

	status := c.Query("status")
	siteID := c.Query("site_id")
	page, _ := strconv.Atoi(c.DefaultQuery("page", "1"))
	pageSize, _ := strconv.Atoi(c.DefaultQuery("pageSize", "20"))
	pageSize = clampPageSize(pageSize, 20, maxPageSize)

	db := database.GetDB().WithContext(ctx)

	query := db.Model(&models.Order{})

	tenantID := middleware.GetTenantID(ctx)
	if tenantID != "" {
		query = query.Where("tenant_id = ?", tenantID)
	}
	// #2686 D4：措辞按权威业务角色（business_role）口径，判定行为不变
	// （merchant_admin 不追加 org 过滤；site_admin/site_member 按 org_id 隔离）。
	orgID := middleware.GetOrgID(ctx)
	if orgID != "" && orgID != tenantID {
		query = query.Where("org_id = ?", orgID)
	}
	if siteID != "" {
		query = query.Joins("JOIN instruments ON orders.instrument_id = instruments.id").Where("instruments.site_id = ?", siteID)
	}
	if status != "" {
		query = query.Where("status = ?", status)
	}
	// #1965：关键字检索（订单号 / 乐器 SN / 客户姓名 / 电话）
	if keyword := strings.TrimSpace(c.Query("keyword")); keyword != "" {
		like := "%" + keyword + "%"
		query = query.Where(
			`orders.order_no ILIKE ? OR orders.id::text ILIKE ? OR EXISTS (
				SELECT 1 FROM instruments i WHERE i.id = orders.instrument_id AND i.sn ILIKE ?
			) OR EXISTS (
				SELECT 1 FROM users u WHERE u.id = orders.user_id AND (u.name ILIKE ? OR u.phone ILIKE ?)
			)`, like, like, like, like, like)
	}

	var total int64
	query.Count(&total)

	offset := (page - 1) * pageSize
	var orders []models.Order
	query.Offset(offset).Limit(pageSize).Order("updated_at DESC").Find(&orders)

	type warehouseOrder struct {
		models.Order
		InstrumentSN       string `json:"instrument_sn"`
		InstrumentName     string `json:"instrument_name"` // #1965：乐器名称（面板既有列）
		InstrumentCategory string `json:"instrument_category"`
		CoverImage         string `json:"cover_image"`
		UserName           string `json:"user_name"` // #1965：客户姓名/电话
		UserPhone          string `json:"user_phone"`
	}
	list := make([]warehouseOrder, 0, len(orders))
	storageSvc := services.MediaStorageFromContext(c)
	for _, o := range orders {
		item := warehouseOrder{Order: o}
		var instr models.Instrument
		if err := db.Raw("SELECT sn, category_name FROM instruments WHERE id = ? LIMIT 1", o.InstrumentID).Scan(&instr).Error; err == nil {
			item.InstrumentSN = instr.SN
			item.InstrumentName = instr.CategoryName // 模型无独立 name，名称取分类名
			item.InstrumentCategory = instr.CategoryName
		}
		var cust models.User
		if err := db.Select("name, phone").Where("id = ?", o.UserID).First(&cust).Error; err == nil {
			item.UserName = cust.Name
			item.UserPhone = cust.Phone
		}
		var media models.InstrumentMedia
		if err := db.Where("instrument_id = ? AND is_display = ?", o.InstrumentID, true).Order("sort_order ASC").First(&media).Error; err == nil && media.StorageKey != "" {
			url, _ := storageSvc.GetURL(ctx, media.StorageKey)
			if url != "" {
				item.CoverImage = url
			} else {
				item.CoverImage = "/uploads/media/" + media.StorageKey
			}
		}
		list = append(list, item)
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"list":     list,
			"total":    total,
			"page":     page,
			"pageSize": pageSize,
		},
	})
}

// PUT /api/warehouse/orders/:id/shipping - Update logistics info
func (h *WarehouseHandler) UpdateShipping(c *gin.Context) {
	var req struct {
		TrackingNumber string    `json:"tracking_number" binding:"required"`
		Company        string    `json:"company" binding:"required"`
		ShippedAt      time.Time `json:"shipped_at" binding:"required"`
		ShippingFee    float64   `json:"shipping_fee"` // actual fee filled by staff (#1541)
	}

	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}

	orderID := c.Param("id")
	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)

	db := database.GetDB().WithContext(ctx)
	userID := middleware.GetUserID(ctx)

	// #1791 T3 R1: 发货强制核身校验——买家 id_verify_status=verified 才可发货，
	// 无豁免，全量强制（#1787 用户决策）。校验权威在后端，前端置灰仅为 UX。
	var orderForVerify models.Order
	if err := db.Where("id = ? AND tenant_id = ?", orderID, tenantID).First(&orderForVerify).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "order not found"})
		return
	}
	if orderForVerify.UserID != "" {
		var buyer models.User
		if err := db.Where("id = ?", orderForVerify.UserID).First(&buyer).Error; err == nil {
			if deriveIdVerifyStatus(db, &buyer) != IdVerifyStatusVerified {
				c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "user id verification required"})
				return
			}
		}
	}

	// #3164 D3: 担保协议门禁（40330）——未审核通过不得发货；先于任何状态写入，
	// 与 PayOrder / PrepayOrder 共用 agreement_gate.go 的唯一判定源。
	// Rev 3（Bug 4）：判定失败（DB 错误）必须 fail-closed —— 500 且不写状态。
	if bizCode, msg, data, gateErr := AgreementGateError(db, orderID); gateErr != nil {
		log.Printf("[Agreement] gate eval failed: order=%s err=%v", orderID, gateErr)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": agreementStateErrorMsg})
		return
	} else if bizCode != 0 {
		failAgreementGate(c, bizCode, msg, data)
		return
	}

	// #1934: 受控商户发货——订单主状态保持 shipped（设计 v1：状态在中转会话，
	// 不新增主状态）；流转进度由 outbound 会话 in_transit 承载（见下方置位）。
	_ = models.OrderStatusInTransit // 主状态语义保留约束（编译期引用）
	targetStatus := models.OrderStatusShipped

	// Update order logistics info (must be in paid status)
	shippedAt := req.ShippedAt
	company := req.Company
	trackingNumber := req.TrackingNumber
	updateFields := map[string]interface{}{
		"tracking_number": trackingNumber,
		"courier_company": company,
		"shipped_at":      shippedAt,
		"status":          targetStatus,
	}
	if req.ShippingFee > 0 {
		// #1754: staff enters yuan; Cents column stores cents.
		updateFields["shipping_fee"] = models.FromYuan(req.ShippingFee)
	}
	upd := db.Model(&models.Order{}).Where("id = ? AND tenant_id = ? AND status = ?", orderID, tenantID, models.OrderStatusPaid).Updates(updateFields)
	if upd.Error != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to update shipping: " + upd.Error.Error()})
		return
	}
	// #2339 D7：状态不是 paid 时 Updates 影响 0 行但无错误——不得继续置库存/记历史并返回 200。
	if upd.RowsAffected == 0 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "order must be paid before shipping"})
		return
	}

	// Get order to fetch org_id for history
	var order models.Order
	if err := db.Where("id = ? AND tenant_id = ?", orderID, tenantID).First(&order).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to fetch order: " + err.Error()})
		return
	}

	// Instrument remains rented during shipment
	if err := db.Model(&models.Instrument{}).Where("id = ?", order.InstrumentID).Update("stock_status", models.StockStatusRented).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to update instrument: " + err.Error()})
		return
	}

	// #1934: 受控商户 → outbound 会话置 in_transit + 录分段①（受控→中转，顾客承担）
	var outboundSession models.ForwardingSession
	if err := db.Where("order_id = ? AND direction = ? AND status = ?", orderID, models.ForwardingDirectionOutbound, models.ForwardingStatusPending).
		First(&outboundSession).Error; err == nil {
		if err := db.Model(&outboundSession).Updates(map[string]interface{}{
			"status":           models.ForwardingStatusInTransit,
			"tracking_company": company,
			"tracking_number":  trackingNumber,
		}).Error; err != nil {
			log.Printf("[UpdateShipping] forward session in_transit failed: %v", err)
		}
		recordTransitFee(db, outboundSession, TransitSegmentOutboundControlledToTransit, req.ShippingFee, middleware.GetUserID(ctx))
	}

	// Record status history
	history := models.OrderStatusHistory{
		ID:         uuid.New().String(),
		TenantID:   tenantID,
		OrgID:      stringPtr(order.OrgID),
		OrderID:    orderID,
		StatusFrom: models.OrderStatusPaid,
		StatusTo:   targetStatus,
		Notes:      "物流信息已录入",
		ChangedBy:  stringPtr(userID),
		ChangedAt:  time.Now(),
		CreatedAt:  time.Now(),
		UpdatedAt:  time.Now(),
	}
	if err := db.Create(&history).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to record status history: " + err.Error()})
		return
	}

	// Order log (order_logs drives the customer-visible 订单动态 panel —
	// without it the timeline stays empty for shipped orders)
	if err := db.Create(&models.OrderLog{
		OrderID:      orderID,
		Event:        fmt.Sprintf("已发货（%s，单号 %s）", company, trackingNumber),
		OperatorID:   stringPtr(userID),
		OperatorName: stringPtr(middleware.GetName(ctx)),
		CreatedAt:    time.Now(),
	}).Error; err != nil {
		log.Printf("[UpdateShipping] failed to write order log: %v", err)
	}

	// WeChat shipping compliance (#1693): physical goods (rent) must report
	// shipping info so the platform unfreezes funds. Non-fatal — a report
	// failure must not block the business shipment.
	reportWechatShipping(db, order, company, trackingNumber)

	resp := gin.H{
		"order_id": orderID,
		"status":   models.OrderStatusShipped,
	}

	transitInfo := GetMerchantTransitInfo(ctx, tenantID)
	if transitInfo != nil && transitInfo.MerchantType == models.MerchantTypeControlled {
		resp["transit_info"] = gin.H{
			"address": transitInfo.Address,
			"phone":   transitInfo.Phone,
			"contact": transitInfo.ContactName,
		}
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "success",
		"data":    resp,
	})
}

// PUT /api/warehouse/orders/:id/delivery - Confirm delivery (record lease start)
func (h *WarehouseHandler) ConfirmDelivery(c *gin.Context) {
	var req struct {
		DeliveredAt time.Time `json:"delivered_at" binding:"required"`
		Photos      []string  `json:"photos" binding:"required"` // #1720 收货必须上传照片
	}

	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}

	orderID := c.Param("id")
	// #1780: reject non-UUID :id (e.g. literal "null" from frontend) with 40002
	// instead of letting PG hit SQLSTATE 22P02 → misleading 404.
	if _, err := uuid.Parse(orderID); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "invalid order id"})
		return
	}
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	// 1. Look up the order to get its tenant_id (customer JWT has no tenant context)
	var order models.Order
	if err := db.First(&order, "id = ?", orderID).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "order not found"})
		return
	}

	// 2. Verify the caller may confirm delivery: staff roles (代收货, #1693)
	//    act on the courier's signed receipt — scope to their visible orgs;
	//    customers must own the order.
	userID := middleware.GetUserID(ctx)
	var localUser models.User
	if err := db.Where("iam_sub = ?", userID).First(&localUser).Error; err == nil {
		userID = localUser.ID
	}
	role := middleware.GetBusinessRole(ctx)
	isStaff := role == middleware.BusinessRoleSiteAdmin ||
		role == middleware.BusinessRoleSiteMember ||
		role == middleware.BusinessRoleMerchantAdmin ||
		role == middleware.BusinessRoleSystemAdmin
	if isStaff {
		scoped, err := middleware.ApplyOrgScope(db.Model(&models.Order{}).Where("id = ?", orderID), ctx)
		if err != nil || scoped.First(&order).Error != nil {
			c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "order not in your site scope"})
			return
		}
	} else if order.UserID != userID {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "not your order"})
		return
	}

	// 3. Update order status and record delivery time as lease start (must be in shipped status)
	//    Also recalculate start_date/end_date based on actual delivery time.
	//    Lease window semantics (#1847): N rental days cover [delivered, delivered+N-1]
	//    — same as CreateOrder's CalculateEndDate and LeaseInfo's 预期归还 (start+N).
	//    Covered-days resolution order:
	//      ① pricing_breakdown.rent_days (authoritative, renewal-accumulated,
	//        same source as renewal.go's consumedDays)
	//      ② stored date window CalculateDays(sd, ed) — no end>start gate:
	//         1-day leases have end==start and CalculateDays returns 1
	//      ③ neither available: log loudly and assume 1 day (never silently
	//        expand the lease — the old 30-day fallback turned 1-day rentals
	//        into 30-day windows, #1847)
	// #1857: 租期日历日按业务时区（Asia/Shanghai，main.go time.Local）折算——
	// 前端 delivered_at 发 UTC 串，直接 Format 会取 UTC 日历日，北京 00:00–07:59
	// 签收（=UTC 前一日 16:00–23:59）的订单租期被提前一天（当日即显示超期）。
	bjDelivered := req.DeliveredAt.In(time.Local)
	newStartDate := bjDelivered.Format("2006-01-02")
	originalDays := 0
	if order.PricingBreakdown != nil && *order.PricingBreakdown != "" {
		var pb struct {
			RentDays int `json:"rent_days"`
		}
		if json.Unmarshal([]byte(*order.PricingBreakdown), &pb) == nil && pb.RentDays > 0 {
			originalDays = pb.RentDays
		}
	}
	if originalDays <= 0 && order.StartDate != nil && order.EndDate != nil {
		// parseDatePtr (multi-layout, same helper the renewal flow uses) —
		// DATE columns can scan back as RFC3339 strings, and a plain
		// time.Parse("2006-01-02") on those would fail and silently drop
		// this fallback into a wrong day count (#1847).
		sd := parseDatePtr(order.StartDate)
		ed := parseDatePtr(order.EndDate)
		originalDays = services.CalculateDays(sd, ed)
	}
	if originalDays <= 0 {
		log.Printf("[ConfirmDelivery] order %s: no rent_days in pricing_breakdown and unparseable dates (start=%v end=%v) — assuming 1 day, please verify data",
			orderID, order.StartDate, order.EndDate)
		originalDays = 1
	}
	newEndDate := bjDelivered.AddDate(0, 0, originalDays-1).Format("2006-01-02")

	if err := db.Model(&models.Order{}).Where("id = ? AND tenant_id = ? AND status = ?", orderID, order.TenantID, models.OrderStatusShipped).Updates(map[string]interface{}{
		"status":       models.OrderStatusInLease,
		"delivered_at": req.DeliveredAt,
		"start_date":   newStartDate,
		"end_date":     newEndDate,
	}).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to confirm delivery: " + err.Error()})
		return
	}

	// 3.5 Update instrument status to rented
	if err := db.Model(&models.Instrument{}).Where("id = ?", order.InstrumentID).
		Update("stock_status", models.StockStatusRented).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to update instrument status: " + err.Error()})
		return
	}

	// 4. Record status history
	notes := "物流到达，开始租赁"
	if isStaff {
		notes = "员工代收货，物流签收，开始租赁"
	}
	history := models.OrderStatusHistory{
		ID:         uuid.New().String(),
		TenantID:   order.TenantID,
		OrderID:    orderID,
		StatusFrom: models.OrderStatusShipped,
		StatusTo:   models.OrderStatusInLease,
		Notes:      notes,
		ChangedBy:  stringPtr(userID),
		ChangedAt:  time.Now(),
	}
	if err := db.Create(&history).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to record status history: " + err.Error()})
		return
	}

	// Order timeline (order_logs) — receipt must be visible to customer
	if err := db.Create(&models.OrderLog{
		OrderID:      orderID,
		Event:        "已签收，租赁开始",
		OperatorID:   stringPtr(userID),
		OperatorName: stringPtr(middleware.GetName(ctx)),
		CreatedAt:    time.Now(),
	}).Error; err != nil {
		log.Printf("[ConfirmDelivery] failed to write order log: %v", err)
	}

	// WeChat shipping compliance (#1693): notify confirm-receive for physical
	// goods so the platform settles the frozen funds. Non-fatal.
	reportWechatConfirmReceive(db, orderID, req.DeliveredAt)

	// 5. Save delivery photos to instrument_media
	if len(req.Photos) > 0 && order.InstrumentID != "" {
		batchID := uuid.New().String()
		for i, photoURL := range req.Photos {
			media := models.InstrumentMedia{
				ID:           uuid.New().String(),
				TenantID:     order.TenantID,
				OrgID:        order.OrgID,
				InstrumentID: &order.InstrumentID,
				BatchID:      batchID,
				BatchType:    "delivery",
				FileName:     fmt.Sprintf("delivery_%d.jpg", i+1),
				FileType:     "image",
				StorageKey:   photoURL,
				IsDisplay:    false,
				SortOrder:    i,
				CreatedAt:    time.Now(),
			}
			if err := db.Create(&media).Error; err != nil {
				log.Printf("[ConfirmDelivery] Failed to save photo %d: %v", i, err)
			}
		}
	}

	// #1934: 受控商户链路 —— 顾客确认收货 = outbound 会话送达完成
	// audit #1934 Bug4: 回写失败必须留痕
	if err := db.Model(&models.ForwardingSession{}).
		Where("order_id = ? AND direction = ?", orderID, models.ForwardingDirectionOutbound).
		Where("status IN ?", []string{models.ForwardingStatusLastMile, models.ForwardingStatusDelivered}).
		Updates(map[string]interface{}{
			"status":     models.ForwardingStatusCompleted,
			"updated_at": time.Now(),
		}).Error; err != nil {
		log.Printf("[ConfirmDelivery] complete outbound session failed: %v", err)
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "success",
		"data": gin.H{
			"order_id":    orderID,
			"status":      models.OrderStatusInLease,
			"lease_start": req.DeliveredAt,
		},
	})
}

// PUT /api/warehouse/orders/:id/return-inspect - Return inspection
func (h *WarehouseHandler) InspectReturn(c *gin.Context) {
	var req struct {
		InstrumentSN          string    `json:"instrument_sn" binding:"required"`
		ScanTime              time.Time `json:"scan_time" binding:"required"`
		Condition             string    `json:"condition"` // #1801: now optional — derived from damage_amount if omitted
		Notes                 string    `json:"notes"`
		Photos                []string  `json:"photos" binding:"required"` // #1720 验收必须上传照片
		DamageAmount          float64   `json:"damage_amount"`             // staff-set compensation (#1544)
		OverdueFee            float64   `json:"overdue_fee"`               // #1801: 逾期未缴租金（元），员工手填覆盖自动计算值
		AdditionalShippingFee float64   `json:"additional_shipping_fee"`   // #1801: 追加物流费（元）
	}

	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}

	orderID := c.Param("id")
	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)

	// #1801: condition is now derived from damage_amount — employee no longer
	// toggles "good/damaged" manually. If an explicit condition conflicts with
	// damage_amount (legacy frontend), damage_amount wins — a positive damage
	// amount must never silently complete an order without customer
	// confirmation (L-04 pending_damage_response).
	derivedCondition := "good"
	if req.DamageAmount > 0 {
		derivedCondition = "damaged"
	}
	if req.Condition == "" || req.Condition != derivedCondition {
		req.Condition = derivedCondition
	}

	if req.Condition != "good" && req.Condition != "damaged" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "condition must be good or damaged"})
		return
	}

	db := database.GetDB().WithContext(ctx)

	// Get order
	var order models.Order
	if err := db.Where("id = ? AND tenant_id = ? AND status = ?", orderID, tenantID, models.OrderStatusReturning).First(&order).Error; err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "order not found or not in returning status"})
		return
	}

	// #1799: Block duplicate receive when a pending payment_shortfall exists.
	// First receive creates the shortfall record and rolls back order to returning;
	// a second receive would bypass the shortfall and mark the order completed
	// while the customer still owes money.
	var pendingShortfall int64
	db.Model(&models.OrderPaymentRecord{}).
		Where("order_id = ? AND order_type = ? AND status = ?", orderID, "payment_shortfall", "pending").
		Count(&pendingShortfall)
	if pendingShortfall > 0 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "订单待顾客补缴，补缴完成后将自动完成，请勿重复接收"})
		return
	}

	// Create the unified damage report (#1708): every acceptance — including
	// good (no damage) — writes one row (the legacy assessment table is gone).
	// The report also backs the damage notification's accept/reject buttons
	// (#1607, L-04) and the order-detail damage panel (#1707).
	userID := middleware.GetUserID(ctx)
	inspectOrgID := middleware.GetOrgID(ctx)
	report := models.DamageReport{
		ID:           uuid.New().String(),
		TenantID:     tenantID,
		OrgID:        inspectOrgID,
		LeaseID:      orderID,
		InstrumentID: order.InstrumentID,
		UserID:       order.UserID,
		Condition:    req.Condition,
		Notes:        req.Notes,
		ScanTime:     &req.ScanTime,
		AssessedBy:   stringPtr(userID),
		AssessedAt:   &req.ScanTime,
		Status:       "completed",
		CreatedAt:    time.Now(),
		UpdatedAt:    time.Now(),
	}
	if req.Condition == "damaged" {
		report.Status = "pending" // 定损决策待顾客回应
		if req.DamageAmount > 0 {
			report.DamageAmount = models.ToCentsPtr(&req.DamageAmount)
		}
		report.DamageDescription = req.Notes
	}
	// #1801: save additional shipping fee to damage report
	if req.AdditionalShippingFee > 0 {
		report.AdditionalShippingFee = models.FromYuan(req.AdditionalShippingFee)
	}
	if err := db.Create(&report).Error; err != nil {
		// Red line: never swallow — the damage report backs the
		// accept/reject notification; a silent failure leaves the
		// customer without the damage notice (#1706).
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "定损报告保存失败，请重试"})
		return
	}
	damageReportID := report.ID

	// Save return photos to instrument_media
	if len(req.Photos) > 0 && order.InstrumentID != "" {
		batchID := uuid.New().String()
		for i, photoURL := range req.Photos {
			media := models.InstrumentMedia{
				ID:           uuid.New().String(),
				TenantID:     tenantID,
				OrgID:        order.OrgID,
				InstrumentID: &order.InstrumentID,
				BatchID:      batchID,
				BatchType:    "receiving",
				FileName:     fmt.Sprintf("return_%d.jpg", i+1),
				FileType:     "image",
				StorageKey:   photoURL,
				IsDisplay:    false,
				SortOrder:    i,
				CreatedAt:    time.Now(),
			}
			if err := db.Create(&media).Error; err != nil {
				log.Printf("[InspectReturn] Failed to save photo %d: %v", i, err)
			}
		}
	}

	// Update order status
	newStatus := models.OrderStatusCompleted
	if req.Condition == "damaged" {
		newStatus = models.OrderStatusPendingDamageResponse
	}
	updateFields := map[string]interface{}{
		"status": newStatus,
	}
	// deposit_refunded is set true by executeRefund after the actual refund
	// runs (not at status change time) — see #1530.
	if err := db.Model(&models.Order{}).Where("id = ?", orderID).Updates(updateFields).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to update order status: " + err.Error()})
		return
	}

	// Order timeline (order_logs) — inspection outcome must be visible
	logEvent := "验收通过，订单完成，结算退款已自动发起"
	if req.Condition == "damaged" {
		logEvent = "已定损，等待顾客确认"
	}
	if err := db.Create(&models.OrderLog{
		OrderID:      orderID,
		Event:        logEvent,
		OperatorID:   stringPtr(middleware.GetUserID(ctx)),
		OperatorName: stringPtr(middleware.GetName(ctx)),
		CreatedAt:    time.Now(),
	}).Error; err != nil {
		log.Printf("[InspectReturn] failed to write order log: %v", err)
	}

	// Overdue fee calculation (#1493 + #1743 business rule): the lease
	// covers C = ΣC0..Cn days (pricing_breakdown.rent_days, accumulated by
	// renewals); actual days Ca = CalculateLeaseDays(delivered → scan time).
	// When Ca > C the overdue fee applies to the excess: Ro × (Ca − C),
	// charged once at return inspection.
	overdueDays := 0
	overdueDailyRate := 0.0
	overdueFee := 0.0
	coverDays := 0
	if order.PricingBreakdown != nil && *order.PricingBreakdown != "" {
		var pb struct {
			RentDays int `json:"rent_days"`
		}
		if json.Unmarshal([]byte(*order.PricingBreakdown), &pb) == nil {
			coverDays = pb.RentDays
		}
	}
	if coverDays > 0 {
		caStart := parseDatePtr(order.StartDate)
		if order.DeliveredAt != nil {
			caStart = *order.DeliveredAt
		}
		actualDays := services.CalculateLeaseDays(caStart, req.ScanTime)
		if actualDays > coverDays {
			overdueDays = actualDays - coverDays
		}
	} else {
		// Legacy orders without pricing_breakdown: fall back to the old
		// end_date-based counting.
		if endDate := parseDatePtr(order.EndDate); req.ScanTime.After(endDate) {
			start := endDate.AddDate(0, 0, 1)
			overdueDays = services.CalculateDays(start, req.ScanTime)
			if overdueDays < 0 {
				overdueDays = 0
			}
		}
	}
	if overdueDays > 0 {
		overdueDailyRate = loadOverdueDailyRate(db, order.InstrumentID, order)
		overdueFee = math.Round(overdueDailyRate*float64(overdueDays)*100) / 100
	}

	// Persist overdue days/fee on the damage report for staged refund settlement.
	// #1743: OverdueFee is a Cents column — store 分 (×100), not yuan. The
	// settlement reads it via .ToYuan(), so writing yuan here silently shrank
	// the fee by 100×.
	// #1801: employee-filled overdue fee overrides auto-calculated value.
	if req.OverdueFee > 0 {
		overdueFee = req.OverdueFee
	}
	if overdueDays > 0 || overdueFee > 0 {
		db.Model(&models.DamageReport{}).Where("id = ?", report.ID).
			Updates(map[string]interface{}{"overdue_days": overdueDays, "overdue_fee": models.FromYuan(overdueFee)})
	}

	// Update instrument status
	var updates map[string]interface{}
	if req.Condition == "damaged" {
		updates = map[string]interface{}{"stock_status": models.StockStatusMaintenance, "repair_status": "repair_pending"}
		// #1889: record where the instrument physically is so the acceptance
		// gate can verify the operator's site. Prefer the inspecting operator's
		// site; otherwise resolve the order's org to a site primary key.
		// #2511: the fallback must never write the org ID (cross-domain) —
		// keep the previous value and WARN when nothing resolves.
		if siteID := resolveOperatorSiteID(db, userID); siteID != nil {
			updates["current_site_id"] = *siteID
		} else if resolved := resolveSiteIDByOrg(db, order.OrgID); resolved != "" {
			updates["current_site_id"] = resolved
		} else {
			log.Printf("[WARN] #1889/#2511: no site resolved for instrument %s entering repair (operator has no site membership; order org %q maps to no site)", order.InstrumentID, order.OrgID)
		}
	} else {
		updates = map[string]interface{}{"stock_status": models.StockStatusAvailable, "repair_status": nil}
	}
	if err := db.Model(&models.Instrument{}).Where("id = ?", order.InstrumentID).
		Updates(updates).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to update instrument status: " + err.Error()})
		return
	}

	// Execute final settlement + refund (#1530): good condition completes
	// the order, so compute actual rent and refund the difference.
	notificationContent := ""
	var completedOrder models.Order
	var shortfallAmount int64 // #1799: >0 → 补缴场景（executeRefund 创建了 pending shortfall）
	if req.Condition == "good" {
		// #1934: 受控商户链路 —— 归还给员工验收 good = return 会话送达完成
		// audit #1934 Bug4: 回写失败必须留痕
		if err := db.Model(&models.ForwardingSession{}).
			Where("order_id = ? AND direction = ?", orderID, models.ForwardingDirectionReturn).
			Where("status IN ?", []string{models.ForwardingStatusLastMile, models.ForwardingStatusDelivered}).
			Updates(map[string]interface{}{
				"status":     models.ForwardingStatusCompleted,
				"updated_at": time.Now(),
			}).Error; err != nil {
			log.Printf("[InspectReturn] complete return session failed: %v", err)
		}

		// Re-read the order so computeSettlement sees the completed status
		// and updated returned_at.
		if err := db.Where("id = ?", orderID).First(&completedOrder).Error; err != nil {
			log.Printf("[InspectReturn] Failed to reload order for settlement: %v", err)
		} else {
			if result, err := executeRefund(db, completedOrder); err != nil {
				log.Printf("[InspectReturn] Settlement failed for order %s: %v", orderID, err)
			} else {
				notificationContent = buildRefundReceipt(db, completedOrder, result)
				// #1799: take shortfall from the settlement result — the pending
				// shortfall record is created inside executeRefund, so querying
				// the DB afterwards (or before) cannot reliably see it here.
				// #2424 Phase B：补缴取净额（-NetCash），与执行器一致。
				if result.NetCash < 0 {
					shortfallAmount = int64(models.FromYuan(-result.NetCash))
				}
			}
		}
	}

	// Record status history
	history := models.OrderStatusHistory{
		ID:         uuid.New().String(),
		TenantID:   tenantID,
		OrderID:    orderID,
		StatusFrom: models.OrderStatusReturning,
		StatusTo:   newStatus,
		Notes:      "归还验收: " + req.Condition,
		ChangedBy:  stringPtr(userID),
		ChangedAt:  time.Now(),
	}
	if err := db.Create(&history).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to record status history: " + err.Error()})
		return
	}

	// Send notification to user
	orgID := middleware.GetOrgID(ctx)
	notificationTitle := "租赁完成"
	if notificationContent == "" {
		notificationContent = "您的乐器租赁订单已完成，押金将退还至您的账户。"
	}
	actionType := "order"
	refType := "order"
	refID := orderID
	actionData := strPtr(fmt.Sprintf(`{"order_id":"%s"}`, orderID))
	if req.Condition == "damaged" {
		notificationTitle = "归还验收有损坏"
		notificationContent = fmt.Sprintf("您的订单 %s 验收发现损坏，赔偿金额 ¥%.2f。请在订单详情中确认接受或拒绝。定损理由：%s", orderID[:8], req.DamageAmount, req.Notes)
		actionType = "damage_accept_reject"
		actionData = strPtr(fmt.Sprintf(`{"damage_amount":%d,"deposit":%d,"order_id":"%s"}`, int64(models.FromYuan(req.DamageAmount)), int64(order.Deposit), orderID))
		// Point to the damage report (created above) so MessageDetail can
		// render the accept/reject buttons (ref_type=damage_report,
		// ref_id=damage_report.ID) (#1607, L-04).
		refType = "damage_report"
		if damageReportID != "" {
			refID = damageReportID
		}
	} else {
		// Completion notification (L-06): thank-you + membership center link
		// (#1747: 感谢语统一进 buildRefundReceipt；action_data 结构化收支明细)
		actionData = strPtr(buildRefundActionData(db, completedOrder, nil))
	}
	notification := models.Notification{
		TenantID:   tenantID,
		OrgID:      orgID,
		UserID:     order.UserID,
		Type:       "order",
		Title:      notificationTitle,
		Content:    notificationContent,
		RefID:      refID,
		RefType:    refType,
		ActionType: actionType,
		ActionData: actionData,
		Status:     "unread",
	}
	if err := db.Create(&notification).Error; err != nil {
		// Red line: never swallow — the customer must receive the damage /
		// completion notice; a silent failure hides it (#1706).
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "通知创建失败，请重试"})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "success",
		"data": gin.H{
			"order_id":           orderID,
			"status":             newStatus,
			"condition":          req.Condition,
			"assessment_id":      report.ID,
			"overdue_days":       overdueDays,
			"overdue_daily_rate": overdueDailyRate,
			"overdue_fee":        overdueFee,
			"shortfall_amount":   shortfallAmount, // #1799: >0 → 补缴场景，前端切换文案
		},
	})
}

// PUT /api/warehouse/orders/:id/damage - Start damage assessment
func (h *WarehouseHandler) AssessDamage(c *gin.Context) {
	var req struct {
		DamageDescription string  `json:"damage_description" binding:"required"`
		DamageAmount      float64 `json:"damage_amount" binding:"required"`
		Notes             string  `json:"notes"`
	}

	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}

	orderID := c.Param("id")
	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)

	db := database.GetDB().WithContext(ctx)

	// Get order
	var order models.Order
	if err := db.Where("id = ? AND tenant_id = ?", orderID, tenantID).First(&order).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "order not found"})
		return
	}

	// Only allow damage assessment for returning or pending_damage_response
	// orders (the latter: InspectReturn already moved the order forward,
	// but AssessDamage finalizes the report details) (#1607, L-04).
	if order.Status != models.OrderStatusReturning && order.Status != models.OrderStatusPendingDamageResponse {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "can only assess damage for orders in returning status"})
		return
	}

	orgID := middleware.GetOrgID(ctx)
	userID := middleware.GetUserID(ctx)

	// Update instrument status to maintenance + repair_pending
	instUpdates := map[string]interface{}{"stock_status": models.StockStatusMaintenance, "repair_status": "repair_pending"}
	// #1889: record where the instrument physically is so the acceptance gate
	// can verify the operator's site. Prefer the assessing operator's site;
	// otherwise resolve the order's org to a site primary key (#2511: never
	// write the org ID; keep the previous value + WARN when nothing resolves).
	if siteID := resolveOperatorSiteID(db, userID); siteID != nil {
		instUpdates["current_site_id"] = *siteID
	} else if resolved := resolveSiteIDByOrg(db, order.OrgID); resolved != "" {
		instUpdates["current_site_id"] = resolved
	} else {
		log.Printf("[WARN] #1889/#2511: no site resolved for instrument %s entering repair (operator has no site membership; order org %q maps to no site)", order.InstrumentID, order.OrgID)
	}
	if err := db.Model(&models.Instrument{}).Where("id = ?", order.InstrumentID).
		Updates(instUpdates).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to update instrument status: " + err.Error()})
		return
	}

	// Order status stays pending_damage_response (set by InspectReturn) —
	// do NOT override to returned (#1607, L-04 state machine fix).

	// Overdue fee (#1493): late return fee is charged once at damage assessment
	// when the order was returned after its end date.
	overdueDays := 0
	overdueDailyRate := 0.0
	overdueFee := 0.0
	if endDate := parseDatePtr(order.EndDate); time.Now().After(endDate) {
		start := endDate.AddDate(0, 0, 1)
		overdueDays = services.CalculateDays(start, time.Now())
		if overdueDays < 0 {
			overdueDays = 0
		}
		overdueDailyRate = loadOverdueDailyRate(db, order.InstrumentID, order)
		if overdueDays > 0 {
			overdueFee = math.Round(overdueDailyRate*float64(overdueDays)*100) / 100
		}
	}
	totalDeduction := req.DamageAmount + overdueFee

	// Create damage report (reuse the one created by InspectReturn if it
	// exists — avoid duplicates; update its amount/description instead).
	var damageReport models.DamageReport
	reportErr := db.Where("lease_id = ?", orderID).Order("created_at asc").First(&damageReport).Error
	if reportErr != nil {
		damageReport = models.DamageReport{
			ID:                uuid.New().String(),
			TenantID:          tenantID,
			OrgID:             orgID,
			LeaseID:           orderID,
			InstrumentID:      order.InstrumentID,
			UserID:            order.UserID,
			DamageAmount:      models.ToCentsPtr(&req.DamageAmount),
			DamageDescription: req.DamageDescription,
			Status:            "pending",
			CreatedAt:         time.Now(),
			UpdatedAt:         time.Now(),
		}
		if err := db.Create(&damageReport).Error; err != nil {
			// Red line: never swallow — the report backs the accept/reject
			// notification (#1706).
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "定损报告保存失败，请重试"})
			return
		}
	} else {
		// Update the existing report with the finalized damage values
		if err := db.Model(&damageReport).Updates(map[string]interface{}{
			"damage_amount":      req.DamageAmount,
			"damage_description": req.DamageDescription,
			"condition":          "damaged",
		}).Error; err != nil {
			log.Printf("[AssessDamage] Failed to update damage report: %v", err)
		}
	}

	notification := models.Notification{
		TenantID:   tenantID,
		OrgID:      orgID,
		UserID:     order.UserID,
		Type:       "damage",
		Title:      "定损通知",
		Content:    fmt.Sprintf("您的乐器租赁订单已被定损评估，定损金额：%.2f，说明：%s", req.DamageAmount, req.DamageDescription),
		RefID:      damageReport.ID,
		RefType:    "damage_report",
		ActionType: "damage_accept_reject",
		ActionData: strPtr(fmt.Sprintf(`{"damage_amount":%d,"overdue_fee":%d,"total_deduction":%d,"deposit":%d,"order_id":"%s"}`, int64(models.FromYuan(req.DamageAmount)), int64(models.FromYuan(overdueFee)), int64(models.FromYuan(totalDeduction)), int64(order.Deposit), orderID)),
		Status:     "unread",
	}
	if err := db.Create(&notification).Error; err != nil {
		log.Printf("[AssessDamage] Failed to create notification: %v", err)
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "success",
		"data": gin.H{
			"order_id":           orderID,
			"status":             models.OrderStatusReturning,
			"damage_amount":      req.DamageAmount,
			"overdue_days":       overdueDays,
			"overdue_daily_rate": overdueDailyRate,
			"overdue_fee":        overdueFee,
			"total_deduction":    totalDeduction,
		},
	})
}

// loadOverdueDailyRate returns the instrument's overdue daily fee from its
// pricing JSONB, falling back to base daily rate × 1.5 (same semantics as
// renewal). Used by return inspection (#1493).
func loadOverdueDailyRate(db *gorm.DB, instrumentID string, order models.Order) float64 {
	var instPricing struct{ Value string }
	if err := db.Raw("SELECT COALESCE(pricing, '{}') AS value FROM instruments WHERE id = ?", instrumentID).Scan(&instPricing).Error; err == nil {
		// #1743 统一解析器（元语义 + overdue fallback to daily_rent）
		if fee := services.ParseInstrumentPricing(instPricing.Value).OverdueDailyFee; fee > 0 {
			return fee
		}
	}
	baseRate := 0.0
	if order.PricingBreakdown != nil && *order.PricingBreakdown != "" {
		var pb services.PricingBreakdown
		if json.Unmarshal([]byte(*order.PricingBreakdown), &pb) == nil && pb.BaseDailyRent > 0 {
			// #1902: pricing_breakdown.base_daily_rent 为分语义（#1757），
			// 此前直接当元使用 → 逾期日租 ×100（¥150/天 → ¥15000/天）。
			baseRate = pb.BaseDailyRent / 100
		}
	}
	if baseRate <= 0 {
		var inst models.Instrument
		if db.First(&inst, "id = ?", instrumentID).Error == nil && inst.BaseDailyRate != nil {
			baseRate = (*inst.BaseDailyRate).ToYuan()
		}
	}
	if baseRate <= 0 {
		baseRate = 1
	}
	return math.Round(baseRate*1.5*100) / 100
}

// openidOfUser returns the customer's WeChat openid from the authoritative
// beaconiam binding table (#2016 S3: the local users.wx_openid cache column is
// deprecated). Accepts either the local users.id (order.UserID) or the IAM sub
// — the local row is used only to map id → iam_sub. Returns "" when unbound.
func openidOfUser(db *gorm.DB, userID string) string {
	var u models.User
	if err := db.Select("iam_sub").Where("id = ? OR iam_sub = ?", userID, userID).First(&u).Error; err != nil || u.IAMSub == "" {
		return ""
	}
	oid, err := services.NewIAMClient().ResolveUserOpenid(u.IAMSub)
	if err != nil {
		log.Printf("[openidOfUser] resolve failed: user=%s err=%v", userID, err)
		return ""
	}
	return oid
}

// reportWechatShipping reports physical-goods shipment to WeChat (#1693):
// upload_shipping_info at shipping (logistics_type=1), notify_confirm_receive
// at receipt. Only rent/repair (physical) flows report here; virtual goods
// (membership/renewal/damage/repair fee) are reported at payment time with
// logistics_type=3 (#1730). Non-fatal — failures never block business flows.
func reportWechatShipping(db *gorm.DB, order models.Order, company, trackingNumber string) {
	if order.ID == "" || trackingNumber == "" {
		return
	}
	// Locate the payment record for this order (out_trade_no + transaction_id).
	var record models.OrderPaymentRecord
	if err := db.Where("order_id = ? AND status = ?", order.ID, "paid").
		Order("created_at DESC").First(&record).Error; err != nil {
		log.Printf("[WechatShipping] no paid payment record for order %s: %v", order.ID, err)
		return
	}
	if record.OutTradeNo == nil || *record.OutTradeNo == "" {
		log.Printf("[WechatShipping] order %s has no out_trade_no", order.ID)
		return
	}
	transactionID := ""
	if record.TransactionID != nil {
		transactionID = *record.TransactionID
	}
	// #1731: the payer.openid persisted at payment callback is the
	// authoritative source; the users.wx_openid cache is only a fallback.
	openid := record.OpenID
	if openid == "" {
		openid = openidOfUser(db, record.UserID)
	}
	itemDesc := fmt.Sprintf("乐器租赁 %s", order.ID[:8])
	go func() {
		services.UploadShippingInfoWithRetry(openid, *record.OutTradeNo, transactionID, trackingNumber, company, itemDesc, 1, fmt.Sprintf("rent order %s", order.ID))
	}()
}

// reportWechatConfirmReceive notifies WeChat of the signed receipt (#1693).
// Non-fatal; the lease already started regardless.
func reportWechatConfirmReceive(db *gorm.DB, orderID string, receivedAt time.Time) {
	var record models.OrderPaymentRecord
	if err := db.Where("order_id = ? AND status = ?", orderID, "paid").
		Order("created_at DESC").First(&record).Error; err != nil {
		log.Printf("[WechatShipping] no paid payment record for order %s: %v", orderID, err)
		return
	}
	if record.OutTradeNo == nil || *record.OutTradeNo == "" {
		return
	}
	go func() {
		if err := services.NotifyConfirmReceive(*record.OutTradeNo, receivedAt); err != nil {
			log.Printf("[WechatShipping] notify_confirm_receive failed for order %s: %v", orderID, err)
		}
	}()
}
