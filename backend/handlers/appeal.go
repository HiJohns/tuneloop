package handlers

import (
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net/http"
	"strconv"
	"time"
	"tuneloop-backend/bindmsg"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
)

type AppealHandler struct{}

func NewAppealHandler() *AppealHandler {
	return &AppealHandler{}
}

// GET /api/merchant/appeals - Get appeal list
func (h *AppealHandler) ListAppeals(c *gin.Context) {
	ctx := c.Request.Context()

	status := c.Query("status")
	page, _ := strconv.Atoi(c.DefaultQuery("page", "1"))
	pageSize, _ := strconv.Atoi(c.DefaultQuery("pageSize", "20"))
	pageSize = clampPageSize(pageSize, 20, maxPageSize)

	db := database.GetDB().WithContext(ctx)

	query := db.Model(&models.Appeal{})
	orgID := middleware.GetOrgID(ctx)
	if orgID != "" {
		query = query.Where("org_id = ?", orgID)
	}
	if status != "" {
		query = query.Where("status = ?", status)
	}

	var total int64
	query.Count(&total)

	offset := (page - 1) * pageSize
	var appeals []models.Appeal
	query.Offset(offset).Limit(pageSize).Order("submitted_at DESC").Find(&appeals)

	// Batch load related data
	type appealItem struct {
		models.Appeal
		DamageReport *models.DamageReport `json:"damage_report,omitempty"`
		Order        *models.Order        `json:"order,omitempty"`
		InstrumentSN string               `json:"instrument_sn"`
		CategoryName string               `json:"category_name"`
		UserName     string               `json:"user_name"`
	}

	var items []appealItem
	var drIDs []string
	var orderIDs []string
	for _, a := range appeals {
		if a.DamageReportID != nil {
			drIDs = append(drIDs, *a.DamageReportID)
		}
	}

	// Load all damage reports
	var damageReports []models.DamageReport
	if len(drIDs) > 0 {
		db.Where("id IN ?", drIDs).Find(&damageReports)
	}
	drMap := make(map[string]models.DamageReport)
	for _, dr := range damageReports {
		drMap[dr.ID] = dr
		orderIDs = append(orderIDs, dr.LeaseID)
	}

	// Load all orders
	var orders []models.Order
	if len(orderIDs) > 0 {
		db.Where("id IN ?", orderIDs).Find(&orders)
	}
	orderMap := make(map[string]models.Order)
	for _, o := range orders {
		orderMap[o.ID] = o
	}

	// Load all instruments and users
	var instrIDs []string
	var userIDs []string
	for _, o := range orders {
		instrIDs = append(instrIDs, o.InstrumentID)
		userIDs = append(userIDs, o.UserID)
	}

	var instruments []models.Instrument
	if len(instrIDs) > 0 {
		db.Where("id IN ?", instrIDs).Find(&instruments)
	}
	instrMap := make(map[string]models.Instrument)
	for _, inst := range instruments {
		instrMap[inst.ID] = inst
	}

	var users []models.User
	if len(userIDs) > 0 {
		db.Where("id IN ?", userIDs).Find(&users)
	}
	userMap := make(map[string]models.User)
	for _, u := range users {
		userMap[u.ID] = u
	}
	// #3302：按当前请求受众解析展示名（/appeals staff；/user/appeals customer→个人昵称）。
	// 展示租户 = 订单所属租户。
	appealTenantByUser := map[string]string{}
	for _, o := range orders {
		appealTenantByUser[o.UserID] = o.TenantID
	}
	userNameMap := loadDisplayNamesForRowTenants(ctx, db, middleware.GetTenantID(ctx), displayAudience(ctx), users, appealTenantByUser)

	for _, a := range appeals {
		item := appealItem{Appeal: a}
		if a.DamageReportID != nil {
			if dr, ok := drMap[*a.DamageReportID]; ok {
				item.DamageReport = &dr
				if o, ok := orderMap[dr.LeaseID]; ok {
					item.Order = &o
					if inst, ok := instrMap[o.InstrumentID]; ok {
						item.InstrumentSN = inst.SN
						item.CategoryName = inst.CategoryName
					}
					if u, ok := userMap[o.UserID]; ok {
						item.UserName = userNameMap[u.ID]
					}
				}
			}
		}
		items = append(items, item)
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"list":     items,
			"total":    total,
			"page":     page,
			"pageSize": pageSize,
		},
	})
}

// GET /api/merchant/appeals/:id - Get appeal details
func (h *AppealHandler) GetAppeal(c *gin.Context) {
	appealID := c.Param("id")
	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)

	db := database.GetDB().WithContext(ctx)

	var appeal models.Appeal
	if err := db.Where("id = ? AND tenant_id = ?", appealID, tenantID).First(&appeal).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "appeal not found"})
		return
	}

	var damageReport models.DamageReport
	if err := db.Where("id = ?", appeal.DamageReportID).First(&damageReport).Error; err != nil {
		damageReport = models.DamageReport{}
	}

	// Get order info
	type detailData struct {
		Appeal       models.Appeal       `json:"appeal"`
		DamageReport models.DamageReport `json:"damage_report"`
		Order        *models.Order       `json:"order,omitempty"`
		InstrumentSN string              `json:"instrument_sn"`
		CategoryName string              `json:"category_name"`
		UserName     string              `json:"user_name"`
	}

	var data detailData
	data.Appeal = appeal
	data.DamageReport = damageReport

	var order models.Order
	if err := db.Where("id = ? AND tenant_id = ?", damageReport.LeaseID, tenantID).First(&order).Error; err == nil {
		data.Order = &order

		var instrument models.Instrument
		if err := db.Where("id = ?", order.InstrumentID).First(&instrument).Error; err == nil {
			data.InstrumentSN = instrument.SN
			data.CategoryName = instrument.CategoryName
		}

		var user models.User
		if err := db.Where("id = ?", order.UserID).First(&user).Error; err == nil {
			appealNames := loadDisplayNames(ctx, db, displayTenantIDFor(ctx, order.TenantID), displayAudience(ctx), []models.User{user})
			data.UserName = appealNames[user.ID]
		}
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": data,
	})
}

// PUT /api/merchant/appeals/:id/resolve - Resolve appeal (arbitration)
func (h *AppealHandler) ResolveAppeal(c *gin.Context) {
	var req struct {
		Decision     string  `json:"decision" binding:"required"` // no_damage, adjust, confirm
		AdjustAmount float64 `json:"adjust_amount"`
		Comment      string  `json:"comment" binding:"required"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	if req.Decision != "no_damage" && req.Decision != "adjust" && req.Decision != "confirm" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "处理结论只能是无需赔付、调整金额或确认"})
		return
	}
	appealID := c.Param("id")
	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)
	db := database.GetDB().WithContext(ctx)

	var appeal models.Appeal
	if err := db.Where("id = ? AND tenant_id = ?", appealID, tenantID).First(&appeal).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "appeal not found"})
		return
	}
	var damageReport models.DamageReport
	if err := db.Where("id = ?", appeal.DamageReportID).First(&damageReport).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "定损单不存在"})
		return
	}
	var order models.Order
	if err := db.Where("id = ? AND tenant_id = ?", damageReport.LeaseID, tenantID).First(&order).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "order not found"})
		return
	}

	now := time.Now()
	userID := middleware.GetUserID(ctx)
	var finalAmount float64
	var finalPrefix string
	switch req.Decision {
	case "no_damage":
		finalAmount = 0
		damageReport.Status = "cancelled"
		damageReport.DepositDeducted = 0
		finalPrefix = "经理判定无损坏"
	case "adjust":
		if req.AdjustAmount <= 0 {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "调整金额不能为空"})
			return
		}
		finalAmount = req.AdjustAmount
		damageReport.DepositDeducted = models.FromYuan(req.AdjustAmount)
		damageReport.Status = "resolved"
		finalPrefix = fmt.Sprintf("调整后金额 ¥%.2f", req.AdjustAmount)
	case "confirm":
		if damageReport.DamageAmount == nil {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "定损单缺少金额"})
			return
		}
		finalAmount = (*damageReport.DamageAmount).ToYuan()
		damageReport.DepositDeducted = models.FromYuan(finalAmount)
		damageReport.Status = "resolved"
		finalPrefix = fmt.Sprintf("确认定损金额 ¥%.2f", finalAmount)
	}
	finalCents := models.FromYuan(finalAmount)
	finalCentsInt := int64(finalCents)
	appeal.Status = "resolved"
	appeal.Resolution = req.Decision
	appeal.FinalAmount = &finalCents
	appeal.ManagerComment = req.Comment
	appeal.ResolvedAt = &now

	tx := db.Begin()
	if err := tx.Save(&appeal).Error; err != nil {
		tx.Rollback()
		log.Printf("[Appeal] resolve save failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "处理申诉失败，请稍后重试"})
		return
	}
	if err := tx.Save(&damageReport).Error; err != nil {
		tx.Rollback()
		log.Printf("[ResolveAppeal] Failed to update damage report: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "处理申诉失败，请稍后重试"})
		return
	}
	result, settlement, err := finalizeSettlementTx(tx, order, &finalCentsInt, "resolve-appeal")
	if err != nil {
		tx.Rollback()
		if errors.Is(err, ErrSettlementDisputePending) {
			c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "定损申诉处理中，争议金额已挂起，申诉结案后可结算"})
			return
		}
		log.Printf("[ResolveAppeal] finalize failed for order %s: %v", order.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "结算计算失败，请稍后重试"})
		return
	}
	var updatedOrder models.Order
	if err := tx.Where("id = ?", order.ID).First(&updatedOrder).Error; err != nil {
		tx.Rollback()
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "读取订单失败，请稍后重试"})
		return
	}
	status := ""
	if settlement != nil {
		status = settlement.RefundStatus
	}
	notifType := "appeal"
	if result.netCashCentsValue() < 0 {
		notifType = "payment"
	} else if result.netCashCentsValue() > 0 || result.pointsRefundValue() > 0 {
		notifType = "refund"
	}
	notifActionType := "info"
	if result.netCashCentsValue() < 0 {
		notifActionType = "payment"
	}
	adMap := map[string]interface{}{
		"final_amount":        int64(finalCents),
		"deposit":             int64(order.Deposit),
		"order_id":            order.ID,
		"membership":          true,
		"pay_amount":          result.cashShortfallValue(),
		"refund_amount":       result.cashRefundableValue(),
		"shortfall_cents":     result.cashShortfallValue(),
		"points_refund":       result.pointsRefundValue(),
		"points_refund_cents": result.pointsRefundCentsValue(),
		"net_cash":            result.netCashCentsValue(),
		"direction":           result.netCashDirectionValue(),
		"net_cash_direction":  result.netCashDirectionValue(),
		"event":               "resolve_appeal_settlement",
	}
	if result.netCashCentsValue() < 0 {
		adMap["payment_required"] = true
		adMap["amount"] = result.cashShortfallValue()
		adMap["payment_type"] = "payment_shortfall"
		adMap["pending_shortfall"] = true
	} else {
		adMap["pending_shortfall"] = false
	}
	adBytes, _ := json.Marshal(adMap)
	notifOrgID := middleware.GetOrgID(ctx)
	if notifOrgID == "" {
		notifOrgID = order.OrgID
	}
	if notifOrgID == "" {
		notifOrgID = "00000000-0000-0000-0000-000000000000"
	}
	customerNotif := models.Notification{
		TenantID:   tenantID,
		OrgID:      notifOrgID,
		Audience:   models.NotificationAudienceCustomer,
		UserID:     order.UserID,
		Type:       notifType,
		Title:      settlementNotificationTitle,
		Content:    settlementNotificationContent(finalPrefix, result, status),
		RefID:      appeal.ID,
		RefType:    "appeal",
		ActionType: notifActionType,
		ActionData: strPtr(string(adBytes)),
		Status:     "unread",
		CreatedAt:  now,
	}
	if err := tx.Create(&customerNotif).Error; err != nil {
		tx.Rollback()
		log.Printf("[ResolveAppeal] Failed to create notification: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "通知创建失败，请稍后重试"})
		return
	}
	history := models.OrderStatusHistory{
		ID:         uuid.New().String(),
		TenantID:   tenantID,
		OrderID:    order.ID,
		StatusFrom: order.Status,
		StatusTo:   updatedOrder.Status,
		Notes:      fmt.Sprintf("申诉解决: %s - %s", req.Decision, req.Comment),
		ChangedBy:  stringPtr(userID),
		ChangedAt:  now,
	}
	if err := tx.Create(&history).Error; err != nil {
		tx.Rollback()
		log.Printf("[ResolveAppeal] Failed to record status history: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "处理申诉失败，请稍后重试"})
		return
	}
	if err := tx.Commit().Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "处理申诉失败，请稍后重试"})
		return
	}

	if updatedOrder.Status == models.OrderStatusDepositRefunding {
		var instrument models.Instrument
		if err := db.Where("id = ?", order.InstrumentID).First(&instrument).Error; err == nil && instrument.SiteID != nil {
			staffActionData := fmt.Sprintf(`{"order_id":"%s"}`, order.ID)
			staffContent := "申诉已终审，订单进入结算处理中。请打开订单详情处理退款/结算。"
			services.NotifyUsersBySiteWithAction(db, tenantID, instrument.SiteID.String(), "refund", "申诉终审：待退款", staffContent, order.ID, "order", []string{"site_admin", "site_member"}, "order", &staffActionData)
		}
	} else if updatedOrder.Status == models.OrderStatusCompleted {
		var instrument models.Instrument
		if err := db.Where("id = ?", order.InstrumentID).First(&instrument).Error; err == nil && instrument.SiteID != nil {
			staffActionData := fmt.Sprintf(`{"order_id":"%s"}`, order.ID)
			staffContent := "申诉已终审，结算已完成。"
			services.NotifyUsersBySiteWithAction(db, tenantID, instrument.SiteID.String(), "refund", "申诉终审：结算完成", staffContent, order.ID, "order", []string{"site_admin", "site_member"}, "order", &staffActionData)
		}
	}

	c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "操作成功", "data": appeal})
}

// POST /api/user/appeals - Submit appeal
func (h *AppealHandler) SubmitAppeal(c *gin.Context) {
	var req struct {
		DamageReportID string `json:"damage_report_id" binding:"required"`
		AppealReason   string `json:"appeal_reason" binding:"required"`
	}

	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}

	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)
	userID := middleware.GetUserID(ctx)

	db := database.GetDB().WithContext(ctx)

	// #1742: business rows (damage_reports/notifications) store the LOCAL
	// users.id while the JWT sub is the IAM-side id — resolve via read-only
	// reverse lookup. appeal.user_id itself keeps storing the JWT sub
	// (#1742 观察项，单独评估).
	localUserID, err := middleware.LocalUserID(ctx, db)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "获取用户信息失败"})
		return
	}

	// #1724: customer JWT 无 tid——按 #688 规则不能用 GetTenantID 过滤。
	var damageReport models.DamageReport
	if err := db.Where("id = ? AND user_id = ?", req.DamageReportID, localUserID).First(&damageReport).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "定损单不存在"})
		return
	}
	// #1858 幂等守卫：已同意/已申诉的定损不接受再次申诉（重复申诉会重复置
	// damage_appealing 并重复通知员工）。
	if damageReport.Status != "pending" {
		c.JSON(http.StatusOK, gin.H{"code": 40900, "message": "定损已处理，不能重复申诉"})
		return
	}
	var submitOrder models.Order
	if err := db.Where("id = ?", damageReport.LeaseID).First(&submitOrder).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "未找到订单"})
		return
	}
	tenantID = submitOrder.TenantID

	// Update damage report status
	damageReport.Status = "appealed"
	if err := db.Save(&damageReport).Error; err != nil {
		log.Printf("[SubmitAppeal] Failed to update damage report: %v", err)
	}

	// Update order status to damage_appealing
	if err := db.Model(&models.Order{}).Where("id = ?", damageReport.LeaseID).
		Update("status", models.OrderStatusDamageAppealing).Error; err != nil {
		log.Printf("[SubmitAppeal] Failed to update order status: %v", err)
	}

	// Record order status history
	now := time.Now()
	history := models.OrderStatusHistory{
		ID:         uuid.New().String(),
		TenantID:   tenantID,
		OrderID:    damageReport.LeaseID,
		StatusFrom: models.OrderStatusReturning,
		StatusTo:   models.OrderStatusDamageAppealing,
		Notes:      "用户申诉",
		ChangedBy:  stringPtr(userID),
		ChangedAt:  now,
	}
	if err := db.Create(&history).Error; err != nil {
		log.Printf("[SubmitAppeal] Failed to record status history: %v", err)
	}

	// Resolve site + instrument for appeal metadata and staff notification.
	// appeals.site_id/object_id are uuid columns — empty strings raise
	// SQLSTATE 22P02, so fall back to a zero UUID like order.go's appeal path.
	siteID := "00000000-0000-0000-0000-000000000000"
	var order models.Order
	var instrument models.Instrument
	if err := db.Where("id = ?", damageReport.LeaseID).First(&order).Error; err == nil {
		if err := db.Where("id = ?", order.InstrumentID).First(&instrument).Error; err == nil && instrument.SiteID != nil {
			siteID = instrument.SiteID.String()
		}
	}

	// Create appeal
	appeal := models.Appeal{
		ID:             uuid.New().String(),
		TenantID:       tenantID,
		OrgID:          middleware.GetOrgID(ctx),
		SiteID:         siteID,
		Category:       "damage",
		ObjectType:     "damage_report",
		ObjectID:       req.DamageReportID,
		DamageReportID: &req.DamageReportID,
		UserID:         &userID,
		AppealReason:   &req.AppealReason,
		Status:         "pending",
		SubmittedAt:    now,
	}

	if err := db.Create(&appeal).Error; err != nil {
		// #2942：上游原文只进日志，用户侧固定中文可行动文案（api.md §1.3）。
		log.Printf("[Appeal] create failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "创建申诉失败，请稍后重试"})
		return
	}

	// Create notification (#1742: notification.user_id must be the LOCAL id
	// so the customer query side can see it; skip when no local user exists).
	if localUserID != "" {
		notification := models.Notification{
			TenantID:   tenantID,
			OrgID:      middleware.GetOrgID(ctx),
			Audience:   models.NotificationAudienceCustomer,
			UserID:     localUserID,
			Type:       "appeal",
			Title:      "申诉已提交",
			Content:    fmt.Sprintf("您的申诉已提交，等待处理。申诉原因：%s", req.AppealReason),
			RefID:      appeal.ID,
			RefType:    "appeal",
			ActionType: "info",
			Status:     "unread",
		}
		if err := db.Create(&notification).Error; err != nil {
			log.Printf("[SubmitAppeal] Failed to create notification: %v", err)
		}
	} else {
		log.Printf("[SubmitAppeal] no local user for iam_sub %s — skip customer notification", userID)
	}

	// Notify site staff of the new appeal so they can review it
	// (actionType='repair_request' → 查看申诉详情 button).
	if instrument.ID != "" && instrument.SiteID != nil {
		damageAmt := 0.0
		if damageReport.DamageAmount != nil {
			damageAmt = (*damageReport.DamageAmount).ToYuan()
		}
		staffContent := fmt.Sprintf("顾客对定损 ¥%.2f 提出申诉，请处理。申诉原因：%s", damageAmt, req.AppealReason)
		staffActionData := fmt.Sprintf(`{"appeal_id":"%s"}`, appeal.ID)
		services.NotifyUsersBySiteWithAction(db, tenantID, instrument.SiteID.String(), "appeal", "新申诉待处理", staffContent, appeal.ID, "appeal", []string{"site_admin", "site_member"}, "repair_request", &staffActionData)
	}

	c.JSON(http.StatusCreated, gin.H{
		"code":    20000,
		"message": "操作成功",
		"data":    appeal,
	})
}

// POST /api/user/appeals/:damage_id/agree - Agree to damage assessment
func (h *AppealHandler) AgreeDamage(c *gin.Context) {
	damageID := c.Param("id")
	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)
	userID := middleware.GetUserID(ctx)
	db := database.GetDB().WithContext(ctx)

	localUserID, err := middleware.LocalUserID(ctx, db)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "获取用户信息失败"})
		return
	}
	var damageReport models.DamageReport
	if err := db.Where("id = ? AND user_id = ?", damageID, localUserID).First(&damageReport).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "定损单不存在"})
		return
	}
	if damageReport.Status != "pending" {
		c.JSON(http.StatusOK, gin.H{"code": 40900, "message": "定损已处理，请勿重复操作"})
		return
	}
	var order models.Order
	if err := db.Where("id = ?", damageReport.LeaseID).First(&order).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "未找到订单"})
		return
	}
	tenantID = order.TenantID
	damageAmount := models.Cents(0)
	if damageReport.DamageAmount != nil {
		damageAmount = *damageReport.DamageAmount
	}
	now := time.Now()
	damageCents := int64(damageAmount)

	tx := db.Begin()
	damageReport.Status = "agreed"
	damageReport.DepositDeducted = damageAmount
	if err := tx.Save(&damageReport).Error; err != nil {
		tx.Rollback()
		log.Printf("[Appeal] damage report save failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "更新定损单失败，请稍后重试"})
		return
	}
	result, settlement, err := finalizeSettlementTx(tx, order, &damageCents, "agree-damage")
	if result != nil {
	}
	if err != nil {
		tx.Rollback()
		if errors.Is(err, ErrSettlementDisputePending) {
			c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "定损申诉处理中，争议金额已挂起，申诉结案后可结算"})
			return
		}
		log.Printf("[AgreeDamage] finalize failed for order %s: %v", order.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "定损结算计算失败，请稍后重试"})
		return
	}
	var updatedOrder models.Order
	if err := tx.Where("id = ?", order.ID).First(&updatedOrder).Error; err != nil {
		tx.Rollback()
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "读取订单失败，请稍后重试"})
		return
	}
	status := ""
	if settlement != nil {
		status = settlement.RefundStatus
	}
	notifType := "appeal"
	if result.netCashCentsValue() < 0 {
		notifType = "payment"
	} else if result.netCashCentsValue() > 0 || result.pointsRefundValue() > 0 {
		notifType = "refund"
	}
	prefix := fmt.Sprintf("定损金额 ¥%.2f", damageAmount.ToYuan())
	// When cash-refund initiation already persisted a failed notification, do
	// not emit a second generic settlement notification for the same action.
	if status != refundStatusFailed {
		if err := createSettlementNotificationTx(tx, updatedOrder, notifType, "info", prefix, result, status, "agree_damage_settlement"); err != nil {
			tx.Rollback()
			log.Printf("[AgreeDamage] settlement notification failed: %v", err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "通知创建失败，请稍后重试"})
			return
		}
	}
	history := models.OrderStatusHistory{
		ID:         uuid.New().String(),
		TenantID:   tenantID,
		OrderID:    order.ID,
		StatusFrom: order.Status,
		StatusTo:   updatedOrder.Status,
		Notes:      "用户同意定损",
		ChangedBy:  stringPtr(userID),
		ChangedAt:  now,
	}
	if err := tx.Create(&history).Error; err != nil {
		tx.Rollback()
		log.Printf("[AgreeDamage] Failed to record status history: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "更新订单状态失败，请稍后重试"})
		return
	}
	if err := tx.Commit().Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "更新订单状态失败，请稍后重试"})
		return
	}

	if updatedOrder.Status == models.OrderStatusDepositRefunding {
		var instrument models.Instrument
		if err := db.Where("id = ?", order.InstrumentID).First(&instrument).Error; err == nil && instrument.SiteID != nil {
			staffContent := fmt.Sprintf("顾客已接受定损 ¥%.2f，订单进入结算处理中。请打开订单详情处理退款/结算。", damageAmount.ToYuan())
			staffActionData := fmt.Sprintf(`{"order_id":"%s"}`, order.ID)
			services.NotifyUsersBySiteWithAction(db, tenantID, instrument.SiteID.String(), "refund", "定损已接受：待退款", staffContent, order.ID, "order", []string{"site_admin", "site_member"}, "order", &staffActionData)
		}
	}

	if result.netCashCentsValue() < 0 {
		c.JSON(http.StatusOK, gin.H{
			"code":    20000,
			"message": "请完成支付",
			"data": gin.H{
				"payment_required": true,
				"amount":           float64(result.cashShortfallValue()) / 100,
				"payment_type":     "payment_shortfall",
				"damage_report_id": damageID,
			},
		})
		return
	}
	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "操作成功",
		"data": gin.H{
			"damage_report":    damageReport,
			"order_status":     updatedOrder.Status,
			"deposit_deducted": damageReport.DepositDeducted,
			"payment_required": false,
			"amount":           0,
		},
	})
}

func float64Ptr(f float64) *float64 {
	return &f
}
