package handlers

import (
	"encoding/json"
	"fmt"
	"log"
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
						item.UserName = u.Name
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
			data.UserName = user.Name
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

	// Get appeal with damage report
	var appeal models.Appeal
	if err := db.Where("id = ? AND tenant_id = ?", appealID, tenantID).First(&appeal).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "appeal not found"})
		return
	}

	// Get associated damage report
	var damageReport models.DamageReport
	if err := db.Where("id = ?", appeal.DamageReportID).First(&damageReport).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "定损单不存在"})
		return
	}

	// Get associated order (DamageReport.LeaseID stores orderID)
	var order models.Order
	if err := db.Where("id = ? AND tenant_id = ?", damageReport.LeaseID, tenantID).First(&order).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "order not found"})
		return
	}

	now := time.Now()
	userID := middleware.GetUserID(ctx)

	// Calculate final amount, then use the unified split-account breakdown for
	// ALL state/notification/amount decisions (#3709; no deposit-diff formula).
	var finalAmount float64
	var finalPrefix, notifTitle string
	var nextOrderStatus string
	var notifType, notifContent, notifActionType string
	var notifActionData string

	switch req.Decision {
	case "no_damage":
		finalAmount = 0
		damageReport.Status = "cancelled"
		damageReport.DepositDeducted = 0
		finalPrefix = "经理判定无损坏"
		notifTitle = "申诉结果：无损坏"

	case "adjust":
		if req.AdjustAmount <= 0 {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "调整金额不能为空"})
			return
		}
		finalAmount = req.AdjustAmount
		damageReport.DepositDeducted = models.FromYuan(req.AdjustAmount)
		damageReport.Status = "resolved"
		finalPrefix = fmt.Sprintf("调整后金额 ¥%.2f", req.AdjustAmount)
		notifTitle = "申诉结果：金额调整"

	case "confirm":
		if damageReport.DamageAmount == nil {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "定损单缺少金额"})
			return
		}
		finalAmount = (*damageReport.DamageAmount).ToYuan()
		damageReport.DepositDeducted = models.FromYuan(finalAmount)
		damageReport.Status = "resolved"
		finalPrefix = fmt.Sprintf("确认定损金额 ¥%.2f", finalAmount)
		notifTitle = "申诉结果：金额确认"
	}

	finalCents := models.FromYuan(finalAmount)
	finalCentsInt := int64(finalCents)
	bd, bdErr := computeDamageBreakdown(db, order, &finalCentsInt)
	if bdErr != nil {
		log.Printf("[ResolveAppeal] compute damage breakdown failed for order %s: %v", order.ID, bdErr)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "结算计算失败，请稍后重试"})
		return
	}
	if bd.NetCashCents < 0 {
		// 需补缴现金：adjust 保持当前状态；confirm 沿用既有 completed（由
		// executeRefund 在缺额时回退 returning）。
		if req.Decision == "confirm" {
			nextOrderStatus = models.OrderStatusCompleted
		} else {
			nextOrderStatus = order.Status
		}
		notifType = "payment"
		notifActionType = "payment"
		parts := []string{finalPrefix}
		if bd.PointsRefund > 0 {
			parts = append(parts, fmt.Sprintf("乐币退还 %d 点（面值 ¥%.2f）", bd.PointsRefund, float64(bd.PointsRefundCents)/100))
		}
		parts = append(parts, fmt.Sprintf("需补缴 ¥%.2f", float64(bd.PayCents)/100))
		notifContent = strings.Join(parts, "，")
	} else {
		nextOrderStatus = models.OrderStatusDepositRefunding
		if bd.RefundCents > 0 || bd.PointsRefund > 0 {
			notifType = "refund"
		} else {
			notifType = "appeal"
		}
		notifActionType = "info"
		parts := []string{finalPrefix}
		if bd.PointsRefund > 0 {
			parts = append(parts, fmt.Sprintf("乐币退还 %d 点（面值 ¥%.2f）", bd.PointsRefund, float64(bd.PointsRefundCents)/100))
		}
		if bd.RefundCents > 0 {
			parts = append(parts, fmt.Sprintf("应退现金 ¥%.2f", float64(bd.RefundCents)/100))
		}
		if bd.RefundCents == 0 && bd.PointsRefund == 0 {
			parts = append(parts, "无现金与乐币退补")
		}
		notifContent = strings.Join(parts, "，")
	}

	// Update appeal
	appeal.Status = "resolved"
	appeal.Resolution = req.Decision
	appeal.FinalAmount = &finalCents
	appeal.ManagerComment = req.Comment
	appeal.ResolvedAt = &now

	// Save appeal
	if err := db.Save(&appeal).Error; err != nil {
		// #2942：上游原文只进日志，用户侧固定中文可行动文案（api.md §1.3）。
		log.Printf("[Appeal] resolve save failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "处理申诉失败，请稍后重试"})
		return
	}

	// Save damage report
	if err := db.Save(&damageReport).Error; err != nil {
		log.Printf("[ResolveAppeal] Failed to update damage report: %v", err)
	}

	// Update order status
	if err := db.Model(&models.Order{}).Where("id = ? AND tenant_id = ?", order.ID, tenantID).Update("status", nextOrderStatus).Error; err != nil {
		log.Printf("[ResolveAppeal] Failed to update order status: %v", err)
	}

	// Update instrument if order completed or refunding
	// (#1866): skip available rollback when instrument is in active repair
	// (repair_pending/repair_in_progress) — repair chain must close the loop.
	if nextOrderStatus == models.OrderStatusCompleted || nextOrderStatus == models.OrderStatusDepositRefunding {
		var inst models.Instrument
		if err := db.Where("id = ?", order.InstrumentID).First(&inst).Error; err != nil {
			log.Printf("[ResolveAppeal] Failed to load instrument: %v", err)
		} else if inst.RepairStatus != "repair_pending" && inst.RepairStatus != "repair_in_progress" {
			if err := db.Model(&inst).Update("stock_status", models.StockStatusAvailable).Error; err != nil {
				log.Printf("[ResolveAppeal] Failed to update instrument status: %v", err)
			}
		}
	}

	// Execute final settlement + refund (#1530): appeal resolution that
	// completes the order must compute actual rent and refund the
	// difference (rent overpayment + remaining deposit).
	if nextOrderStatus == models.OrderStatusCompleted {
		var completedOrder models.Order
		if err := db.Where("id = ?", order.ID).First(&completedOrder).Error; err != nil {
			log.Printf("[ResolveAppeal] Failed to reload order for settlement: %v", err)
		} else {
			if _, err := executeRefund(db, completedOrder); err != nil {
				log.Printf("[ResolveAppeal] Settlement failed for order %s: %v", order.ID, err)
			}
		}
	}

	// Record status history
	history := models.OrderStatusHistory{
		ID:         uuid.New().String(),
		TenantID:   tenantID,
		OrderID:    order.ID,
		StatusFrom: order.Status,
		StatusTo:   nextOrderStatus,
		Notes:      fmt.Sprintf("申诉解决: %s - %s", req.Decision, req.Comment),
		ChangedBy:  stringPtr(userID),
		ChangedAt:  now,
	}
	if err := db.Create(&history).Error; err != nil {
		log.Printf("[ResolveAppeal] Failed to record status history: %v", err)
	}

	// Create notification — action_data carries split-account fields (#3709).
	adMap := map[string]interface{}{
		"final_amount":        int64(finalCents),
		"deposit":             int64(order.Deposit),
		"order_id":            order.ID,
		"membership":          true,
		"pay_amount":          bd.PayCents,
		"refund_amount":       bd.RefundCents,
		"shortfall_cents":     bd.PayCents,
		"points_refund":       bd.PointsRefund,
		"points_refund_cents": bd.PointsRefundCents,
		"net_cash":            bd.NetCashCents,
		"direction":           bd.NetDirection,
		"net_cash_direction":  bd.NetDirection,
	}
	if bd.NetCashCents < 0 {
		adMap["payment_required"] = true
		adMap["amount"] = bd.PayCents
	}
	if adBytes, mErr := json.Marshal(adMap); mErr == nil {
		notifActionData = string(adBytes)
	} else {
		log.Printf("[ResolveAppeal] marshal action_data failed for order %s: %v", order.ID, mErr)
	}

	// If the order completed (refund triggered), enhance the customer
	// notification with the standard receipt breakdown (#1603) + thank-you
	// + membership link (L-06). #1747: 感谢语统一进 buildRefundReceipt，
	// action_data 升级结构化收支明细。
	if nextOrderStatus == models.OrderStatusCompleted {
		var completedOrder models.Order
		if err := db.Where("id = ?", order.ID).First(&completedOrder).Error; err == nil {
			if result, err := executeRefund(db, completedOrder); err == nil {
				notifContent = buildRefundReceipt(db, completedOrder, result)
				notifActionData = buildRefundActionData(db, completedOrder, result)
			}
		}
	}

	notification := models.Notification{
		TenantID:   tenantID,
		OrgID:      middleware.GetOrgID(ctx),
		UserID:     order.UserID,
		Type:       notifType,
		Title:      notifTitle,
		Content:    notifContent,
		RefID:      appeal.ID,
		RefType:    "appeal",
		ActionType: notifActionType,
		ActionData: &notifActionData,
		Status:     "unread",
	}
	if err := db.Create(&notification).Error; err != nil {
		log.Printf("[ResolveAppeal] Failed to create notification: %v", err)
	}

	// Notify site staff of the final resolution so they can review the
	// refund (actionType='order' → 查看退款详情 button). Site is resolved
	// via the instrument's SiteID.
	if nextOrderStatus == models.OrderStatusCompleted {
		var instrument models.Instrument
		if err := db.Where("id = ?", order.InstrumentID).First(&instrument).Error; err == nil && instrument.SiteID != nil {
			staffActionData := fmt.Sprintf(`{"order_id":"%s"}`, order.ID)
			services.NotifyUsersBySiteWithAction(db, tenantID, instrument.SiteID.String(), "refund", "申诉终审：退款完成", notifContent, order.ID, "order", []string{"site_admin", "site_member"}, "order", &staffActionData)
		}
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "操作成功",
		"data":    appeal,
	})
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

	// #1742: resolve LOCAL user id — damage_reports.user_id and
	// notification.user_id store the local users.id, not the JWT sub.
	localUserID, err := middleware.LocalUserID(ctx, db)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "获取用户信息失败"})
		return
	}

	// #1724: customer (USER) JWT 无 tid——按 #688 规则不能用 GetTenantID 过滤，
	// report/order 只按 id+user 查询，tenant 从 order 推导。
	var damageReport models.DamageReport
	if err := db.Where("id = ? AND user_id = ?", damageID, localUserID).First(&damageReport).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "定损单不存在"})
		return
	}

	// #1858 幂等守卫：已处理（agreed/appealed/closed）的定损不接受重复同意——
	// 否则重复落账并重复发「押金退还通知」。HTTP 200 + 40900，前端按业务冲突
	// toast 提示后返回，不产生任何实质动作。
	if damageReport.Status != "pending" {
		c.JSON(http.StatusOK, gin.H{"code": 40900, "message": "定损已处理，请勿重复操作"})
		return
	}

	// Get associated order (DamageReport.LeaseID stores orderID)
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

	damageReport.Status = "agreed"

	var nextOrderStatus string
	var notifType, notifTitle, notifContent, notifActionType string

	// #3602：方向与金额统一由 computeDamageBreakdown 判定（D1/D5）——
	// due = 折后租金 + 物流 + 定损，paid = 已付合计（含押金），
	// pay/refund 为互斥净额；不再前后两次减扣或另写公式。
	damageYuan := damageAmount.ToYuan()
	damageCents := int64(damageAmount)
	bd, bdErr := computeDamageBreakdown(db, order, &damageCents)
	if bdErr != nil {
		log.Printf("[AgreeDamage] compute damage breakdown failed for order %s: %v", order.ID, bdErr)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "定损结算计算失败，请稍后重试"})
		return
	}
	payYuan := float64(bd.PayCents) / 100
	refundYuan := float64(bd.RefundCents) / 100
	pointsRefundYuan := float64(bd.PointsRefundCents) / 100
	if bd.NetCashCents < 0 {
		// 需补缴现金（现金执行方向唯一由 net_cash 决定）。
		nextOrderStatus = order.Status // keep current status, wait for payment
		damageReport.DepositDeducted = damageAmount
		notifType = "payment"
		notifActionType = "payment"
		notifTitle = "定损付款通知"
		parts := []string{fmt.Sprintf("定损金额 ¥%.2f", damageYuan)}
		if bd.PointsRefund > 0 {
			parts = append(parts, fmt.Sprintf("乐币退还 %d 点（面值 ¥%.2f）", bd.PointsRefund, pointsRefundYuan))
		}
		parts = append(parts, fmt.Sprintf("需补缴 ¥%.2f", payYuan))
		notifContent = strings.Join(parts, "，")
	} else {
		// 押金/余额退还（含恒等 0；也涵盖仅乐币退还）：按实际存在项分列。
		nextOrderStatus = models.OrderStatusDepositRefunding
		damageReport.DepositDeducted = damageAmount
		notifType = "refund"
		notifActionType = "info"
		notifTitle = "押金退还通知"
		parts := []string{fmt.Sprintf("定损金额 ¥%.2f", damageYuan)}
		if bd.PointsRefund > 0 {
			parts = append(parts, fmt.Sprintf("乐币退还 %d 点（面值 ¥%.2f）", bd.PointsRefund, pointsRefundYuan))
		}
		if bd.RefundCents > 0 {
			parts = append(parts, fmt.Sprintf("应退现金 ¥%.2f", refundYuan))
		}
		if bd.RefundCents == 0 && bd.PointsRefund == 0 {
			parts = append(parts, "无额外补缴或退还")
		}
		notifContent = strings.Join(parts, "，")
	}

	// Update damage report
	if err := db.Save(&damageReport).Error; err != nil {
		// #2942：上游原文只进日志，用户侧固定中文可行动文案（api.md §1.3）。
		log.Printf("[Appeal] damage report save failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "更新定损单失败，请稍后重试"})
		return
	}

	// Update order status (only change for deposit refund, keep current for payment-needed)
	if err := db.Model(&models.Order{}).Where("id = ? AND tenant_id = ?", order.ID, tenantID).Update("status", nextOrderStatus).Error; err != nil {
		log.Printf("[AgreeDamage] Failed to update order status: %v", err)
	}

	// Create customer notification before branching so the payment-required
	// path also emits its notification (#3602 Bug1). action_data carries the
	// single-source net amounts (cents) so MessageDetail never falls back to
	// the stale damage−deposit formula.
	// #1724：customer 无 org → OrgID 用 order.OrgID，空串 uuid 报 22P02
	// #1742: notification.user_id must be the LOCAL users.id so the customer
	// query side resolves it; skip when no local user exists.
	ad := fmt.Sprintf(`{"damage_amount":%d,"deposit":%d,"order_id":"%s","pay_amount":%d,"refund_amount":%d,"net_cash":%d,"net_cash_direction":"%s","points_refund":%d,"points_refund_cents":%d}`,
		int64(damageAmount), int64(order.Deposit), order.ID, bd.PayCents, bd.RefundCents,
		bd.NetCashCents, bd.NetDirection, bd.PointsRefund, bd.PointsRefundCents)
	notifOrgID := middleware.GetOrgID(ctx)
	if notifOrgID == "" {
		notifOrgID = order.OrgID
	}
	if localUserID != "" {
		notification := models.Notification{
			TenantID:   tenantID,
			OrgID:      notifOrgID,
			UserID:     localUserID,
			Type:       notifType,
			Title:      notifTitle,
			Content:    notifContent,
			RefID:      order.ID,
			RefType:    "order",
			ActionType: notifActionType,
			ActionData: &ad,
			Status:     "unread",
		}
		if err := db.Create(&notification).Error; err != nil {
			log.Printf("[AgreeDamage] Failed to create notification: %v", err)
		}
	} else {
		log.Printf("[AgreeDamage] no local user for iam_sub %s — skip customer notification", userID)
	}

	// For payment-needed damage, create payment record（#3602：补缴 = 单一净额）
	if bd.PayCents > 0 {
		payDiff := models.Cents(bd.PayCents)
		outTradeNo := fmt.Sprintf("dm_%s_%d", order.ID[:8], time.Now().Unix())

		record := models.OrderPaymentRecord{
			ID:         uuid.New().String(),
			TenantID:   tenantID,
			UserID:     userID,
			OrderID:    &order.ID,
			OrderType:  "damage",
			OutTradeNo: &outTradeNo,
			Amount:     payDiff,
			Type:       "payment",
			Status:     "pending",
			Method:     strPtr("jsapi"),
			CreatedAt:  time.Now(),
			UpdatedAt:  time.Now(),
		}

		db.Create(&record)
		c.JSON(http.StatusOK, gin.H{
			"code":    20000,
			"message": "请完成支付",
			"data": gin.H{
				"payment_required": true,
				"amount":           payYuan,
				"out_trade_no":     outTradeNo,
				"damage_report_id": damageID,
			},
		})
		return
	}

	// Update instrument if order completed (reached when no payment needed)
	// (#1866): skip available rollback when instrument is in active repair
	// (repair_pending/repair_in_progress) — repair chain must close the loop.
	if nextOrderStatus == models.OrderStatusCompleted || nextOrderStatus == models.OrderStatusDepositRefunding {
		var inst models.Instrument
		if err := db.Where("id = ?", order.InstrumentID).First(&inst).Error; err != nil {
			log.Printf("[AgreeDamage] Failed to load instrument: %v", err)
		} else if inst.RepairStatus != "repair_pending" && inst.RepairStatus != "repair_in_progress" {
			if err := db.Model(&inst).Update("stock_status", models.StockStatusAvailable).Error; err != nil {
				log.Printf("[AgreeDamage] Failed to update instrument status: %v", err)
			}
		}
	}

	// Execute final settlement + refund (#1530/#3709): 仅当无需现金补缴
	// （net_cash >= 0）时执行，使乐币退还/押金退还闭环；需补缴路径与支付
	// 回调保持一致（不提前结算）。
	if bd.NetCashCents >= 0 {
		var completedOrder models.Order
		if err := db.Where("id = ?", order.ID).First(&completedOrder).Error; err != nil {
			log.Printf("[AgreeDamage] Failed to reload order for settlement: %v", err)
		} else {
			if _, err := executeRefund(db, completedOrder); err != nil {
				log.Printf("[AgreeDamage] Settlement failed for order %s: %v", order.ID, err)
			}
		}
	}

	// Record order status history
	history := models.OrderStatusHistory{
		ID:         uuid.New().String(),
		TenantID:   tenantID,
		OrderID:    order.ID,
		StatusFrom: order.Status,
		StatusTo:   nextOrderStatus,
		Notes:      "用户同意定损",
		ChangedBy:  stringPtr(userID),
		ChangedAt:  now,
	}
	if err := db.Create(&history).Error; err != nil {
		log.Printf("[AgreeDamage] Failed to record status history: %v", err)
	}

	// L-04 path 2: customer accepted damage (deposit_refunding) → notify
	// site staff so they can trigger the refund from the order detail.
	if nextOrderStatus == models.OrderStatusDepositRefunding {
		var instrument models.Instrument
		if err := db.Where("id = ?", order.InstrumentID).First(&instrument).Error; err == nil && instrument.SiteID != nil {
			staffContent := fmt.Sprintf("顾客已接受定损 ¥%.2f，订单进入退款中。请打开订单详情点击退款。", damageAmount.ToYuan())
			staffActionData := fmt.Sprintf(`{"order_id":"%s"}`, order.ID)
			services.NotifyUsersBySiteWithAction(db, tenantID, instrument.SiteID.String(), "refund", "定损已接受：待退款", staffContent, order.ID, "order", []string{"site_admin", "site_member"}, "order", &staffActionData)
		}
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "操作成功",
		"data": gin.H{
			"damage_report":    damageReport,
			"order_status":     nextOrderStatus,
			"deposit_deducted": damageReport.DepositDeducted,
		},
	})
}

func float64Ptr(f float64) *float64 {
	return &f
}
