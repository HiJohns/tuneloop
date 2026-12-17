package handlers

import (
	"encoding/json"
	"fmt"
	"log"
	"math"
	"net/http"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"

	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services/wechatpay"
)

// #3516：待支付（reserved）订单金额修改（租金 / 押金 / 物流费）。
// 新权限 order:amount_edit（bit 32，仅 site_admin/site_member 默认授予）；
// 逐项修改写入 order_logs.detail + audit_logs.details，同事务；
// 旧 pending rent 支付记录关闭 + 尽力 CloseOrder；支付链路以订单权威应付为准。

const (
	amountEditMaxCents      int64 = 100000000000 // 1e11 分：防溢出上限
	amountEditReasonTextMax       = 200
	amountEditRequestIDMax        = 64
)

var amountEditReasonCodes = map[string]bool{
	"negotiation_discount": true,
	"fee_waiver":           true,
	"shipping_adjust":      true,
	"compensation":         true,
	"other":                true,
}

type updateOrderAmountsRequest struct {
	MonthlyRentCents *int64 `json:"monthly_rent_cents"`
	DepositCents     *int64 `json:"deposit_cents"`
	ShippingFeeCents *int64 `json:"shipping_fee_cents"`
	ReasonCode       string `json:"reason_code"`
	ReasonText       string `json:"reason_text"`
	RequestID        string `json:"request_id"`
}

type amountEditItem struct {
	Field       string `json:"field"`
	Label       string `json:"label"`
	BeforeCents int64  `json:"before_cents"`
	AfterCents  int64  `json:"after_cents"`
	DeltaCents  int64  `json:"delta_cents"`
}

type amountEditOperator struct {
	ID    string `json:"id"`
	Name  string `json:"name"`
	Role  string `json:"role"`
	OrgID string `json:"org_id"`
}

type amountEditDetail struct {
	Items            []amountEditItem   `json:"items"`
	TotalBeforeCents int64              `json:"total_before_cents"`
	TotalAfterCents  int64              `json:"total_after_cents"`
	ReasonText       string             `json:"reason_text"`
	ReasonCode       string             `json:"reason_code"`
	RequestID        string             `json:"request_id"`
	Operator         amountEditOperator `json:"operator"`
}

type amountEditResult struct {
	OrderID          string           `json:"order_id"`
	Items            []amountEditItem `json:"items"`
	TotalBeforeCents int64            `json:"total_before_cents"`
	TotalAfterCents  int64            `json:"total_after_cents"`
	ReasonCode       string           `json:"reason_code"`
	ReasonText       string           `json:"reason_text"`
	RequestID        string           `json:"request_id"`
}

func validateUpdateOrderAmounts(req *updateOrderAmountsRequest) string {
	req.ReasonText = strings.TrimSpace(req.ReasonText)
	if req.ReasonText == "" {
		return "请填写修改原因"
	}
	if utf8.RuneCountInString(req.ReasonText) > amountEditReasonTextMax {
		return fmt.Sprintf("修改原因不能超过 %d 个字符", amountEditReasonTextMax)
	}
	req.ReasonCode = strings.TrimSpace(req.ReasonCode)
	if req.ReasonCode == "" {
		req.ReasonCode = "other"
	}
	if !amountEditReasonCodes[req.ReasonCode] {
		return "修改原因分类不合法"
	}
	req.RequestID = strings.TrimSpace(req.RequestID)
	if req.RequestID == "" || len(req.RequestID) > amountEditRequestIDMax {
		return "请求标识缺失或过长"
	}
	if req.MonthlyRentCents == nil && req.DepositCents == nil && req.ShippingFeeCents == nil {
		return "请至少填写一项要修改的金额"
	}
	fields := []struct {
		name string
		val  *int64
	}{
		{"租金", req.MonthlyRentCents},
		{"押金", req.DepositCents},
		{"物流费", req.ShippingFeeCents},
	}
	for _, f := range fields {
		if f.val == nil {
			continue
		}
		if *f.val < 0 || *f.val > amountEditMaxCents {
			return fmt.Sprintf("%s金额不合法", f.name)
		}
	}
	return ""
}

func writeAmountEditError(c *gin.Context, tx *gorm.DB, status, code int, message string) {
	if tx != nil {
		tx.Rollback()
	}
	c.JSON(status, gin.H{"code": code, "message": message})
}

// UpdateOrderAmounts handles PUT /api/orders/:id/amounts.
func UpdateOrderAmounts(c *gin.Context) {
	var req updateOrderAmountsRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请求参数格式不正确"})
		return
	}
	if msg := validateUpdateOrderAmounts(&req); msg != "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": msg})
		return
	}

	orderID := c.Param("id")
	if _, err := uuid.Parse(orderID); err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "未找到订单"})
		return
	}

	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	tx := db.Begin()
	if tx.Error != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "更新订单金额失败，请稍后重试"})
		return
	}

	var order models.Order
	q := tx.Model(&models.Order{})
	q = applyOrderVisibilityScope(q, ctx)
	if err := q.Clauses(clause.Locking{Strength: "UPDATE"}).Where("orders.id = ?", orderID).First(&order).Error; err != nil {
		if err == gorm.ErrRecordNotFound {
			writeAmountEditError(c, tx, http.StatusNotFound, 40400, "未找到订单")
			return
		}
		log.Printf("[UpdateOrderAmounts] order lookup failed: id=%s err=%v", orderID, err)
		writeAmountEditError(c, tx, http.StatusInternalServerError, 50000, "更新订单金额失败，请稍后重试")
		return
	}

	// Idempotency has priority over state/basis checks: replaying a request_id
	// returns the original result without mutating or logging again.
	var existing models.OrderLog
	if err := tx.Where("order_id = ? AND event = ? AND detail->>'request_id' = ?",
		order.ID, "amount_edited", req.RequestID).First(&existing).Error; err == nil {
		var detail amountEditDetail
		if existing.Detail == nil || json.Unmarshal([]byte(*existing.Detail), &detail) != nil {
			writeAmountEditError(c, tx, http.StatusInternalServerError, 50000, "历史修改记录解析失败")
			return
		}
		res := amountEditResult{
			OrderID:          order.ID,
			Items:            detail.Items,
			TotalBeforeCents: detail.TotalBeforeCents,
			TotalAfterCents:  detail.TotalAfterCents,
			ReasonCode:       detail.ReasonCode,
			ReasonText:       detail.ReasonText,
			RequestID:        detail.RequestID,
		}
		if err := tx.Commit().Error; err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "更新订单金额失败，请稍后重试"})
			return
		}
		c.JSON(http.StatusOK, gin.H{"code": 20000, "data": res})
		return
	} else if err != gorm.ErrRecordNotFound {
		log.Printf("[UpdateOrderAmounts] idempotency lookup failed: order=%s err=%v", order.ID, err)
		writeAmountEditError(c, tx, http.StatusInternalServerError, 50000, "更新订单金额失败，请稍后重试")
		return
	}

	if order.Status != models.OrderStatusReserved {
		writeAmountEditError(c, tx, http.StatusConflict, 40904, "仅待支付订单可修改金额")
		return
	}

	pb := map[string]interface{}{}
	if order.PricingBreakdown != nil && *order.PricingBreakdown != "" {
		if err := json.Unmarshal([]byte(*order.PricingBreakdown), &pb); err != nil || pb == nil {
			pb = nil
		}
	}
	if pb == nil {
		writeAmountEditError(c, tx, http.StatusConflict, 40904, "订单金额基准缺失，无法修改")
		return
	}
	totalRaw, ok := pb["total_amount"].(float64)
	if !ok {
		writeAmountEditError(c, tx, http.StatusConflict, 40904, "订单金额基准缺失，无法修改")
		return
	}
	rentDaysFloat, ok := pb["rent_days"].(float64)
	if !ok || rentDaysFloat <= 0 {
		writeAmountEditError(c, tx, http.StatusConflict, 40904, "订单金额基准缺失，无法修改")
		return
	}
	rentDays := int(math.Round(rentDaysFloat))
	if rentDays <= 0 {
		writeAmountEditError(c, tx, http.StatusConflict, 40904, "订单金额基准缺失，无法修改")
		return
	}

	rentBefore := models.Cents(math.Round(totalRaw))
	depositBefore := order.Deposit
	shippingBefore := order.ShippingFee
	totalBefore := int64(rentBefore) + int64(depositBefore) + int64(shippingBefore)

	newRent := rentBefore
	newDeposit := depositBefore
	newShipping := shippingBefore
	if req.MonthlyRentCents != nil {
		newRent = models.Cents(*req.MonthlyRentCents)
	}
	if req.DepositCents != nil {
		newDeposit = models.Cents(*req.DepositCents)
	}
	if req.ShippingFeeCents != nil {
		newShipping = models.Cents(*req.ShippingFeeCents)
	}

	items := make([]amountEditItem, 0, 3)
	addItem := func(field, label string, before, after models.Cents) {
		if before == after {
			return
		}
		items = append(items, amountEditItem{
			Field:       field,
			Label:       label,
			BeforeCents: int64(before),
			AfterCents:  int64(after),
			DeltaCents:  int64(after) - int64(before),
		})
	}
	addItem("monthly_rent", "租金", rentBefore, newRent)
	addItem("deposit", "押金", depositBefore, newDeposit)
	addItem("shipping_fee", "物流费", shippingBefore, newShipping)
	if len(items) == 0 {
		writeAmountEditError(c, tx, http.StatusBadRequest, 40002, "金额未发生变化")
		return
	}
	totalAfter := int64(newRent) + int64(newDeposit) + int64(newShipping)

	// Rewrite pricing_breakdown deterministically (D2 step 7).
	// total_price is the instrument list price snapshot (#3516 audit Bug 4); it
	// must be preserved, never overwritten with the order payable sum.
	pb["total_amount"] = float64(newRent)
	var rewrittenSegmentsJSON string
	if newRent != rentBefore {
		daily := math.Round(float64(newRent) / float64(rentDays))
		pb["final_daily_rent"] = daily
		pb["base_daily_rent"] = daily
		rewrittenSegments := []map[string]interface{}{
			{
				"tier":     1,
				"days":     rentDays,
				"rate":     float64(newRent) / float64(rentDays),
				"discount": 1,
				"subtotal": float64(newRent),
			},
		}
		pb["tier_segments"] = rewrittenSegments
		segBytes, segErr := json.Marshal(rewrittenSegments)
		if segErr != nil {
			log.Printf("[UpdateOrderAmounts] tier_segments marshal failed: order=%s err=%v", order.ID, segErr)
			writeAmountEditError(c, tx, http.StatusInternalServerError, 50000, "更新订单金额失败，请稍后重试")
			return
		}
		rewrittenSegmentsJSON = string(segBytes)
	}
	pb["deposit"] = float64(newDeposit)
	pb["shipping_fee"] = float64(newShipping)
	pbBytes, err := json.Marshal(pb)
	if err != nil {
		log.Printf("[UpdateOrderAmounts] pricing_breakdown marshal failed: order=%s err=%v", order.ID, err)
		writeAmountEditError(c, tx, http.StatusInternalServerError, 50000, "更新订单金额失败，请稍后重试")
		return
	}
	pbJSON := string(pbBytes)

	now := time.Now()
	updates := map[string]interface{}{
		"monthly_rent":      int64(newRent),
		"deposit":           int64(newDeposit),
		"shipping_fee":      int64(newShipping),
		"pricing_breakdown": pbJSON,
		"updated_at":        now,
	}
	if newDeposit != depositBefore {
		updates["deposit_tier"] = ""
	}
	if err := tx.Model(&models.Order{}).Where("id = ?", order.ID).Updates(updates).Error; err != nil {
		log.Printf("[UpdateOrderAmounts] order update failed: order=%s err=%v", order.ID, err)
		writeAmountEditError(c, tx, http.StatusInternalServerError, 50000, "更新订单金额失败，请稍后重试")
		return
	}

	// Keep the initial term version snapshot (written at order creation by real
	// CreateOrder/BatchCreateOrder paths) in sync with the edited rent, otherwise
	// computeSettlement prefers the stale version and fee_detail stays on old rent.
	if newRent != rentBefore {
		if err := tx.Model(&models.OrderTermVersion{}).
			Where("order_id = ? AND version = ?", order.ID, 1).
			Updates(map[string]interface{}{
				"total_amount":  int64(newRent),
				"tier_segments": rewrittenSegmentsJSON,
			}).Error; err != nil {
			log.Printf("[UpdateOrderAmounts] term version update failed: order=%s err=%v", order.ID, err)
			writeAmountEditError(c, tx, http.StatusInternalServerError, 50000, "更新订单金额失败，请稍后重试")
			return
		}
	}

	// Close pending rent payment records (old QR/session must not pay old amount).
	var pendingRecords []models.OrderPaymentRecord
	if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).
		Where("order_id = ? AND order_type = ? AND type = ? AND status = ?", order.ID, "rent", "payment", "pending").
		Find(&pendingRecords).Error; err != nil {
		log.Printf("[UpdateOrderAmounts] pending payment lookup failed: order=%s err=%v", order.ID, err)
		writeAmountEditError(c, tx, http.StatusInternalServerError, 50000, "更新订单金额失败，请稍后重试")
		return
	}
	outTradeNos := make([]string, 0, len(pendingRecords))
	for _, rec := range pendingRecords {
		if rec.OutTradeNo != nil && *rec.OutTradeNo != "" {
			outTradeNos = append(outTradeNos, *rec.OutTradeNo)
		}
	}
	if len(pendingRecords) > 0 {
		if err := tx.Model(&models.OrderPaymentRecord{}).
			Where("order_id = ? AND order_type = ? AND type = ? AND status = ?", order.ID, "rent", "payment", "pending").
			Updates(map[string]interface{}{
				"status":      "closed",
				"fail_reason": "order_amount_edited",
				"updated_at":  now,
			}).Error; err != nil {
			log.Printf("[UpdateOrderAmounts] close pending payment failed: order=%s err=%v", order.ID, err)
			writeAmountEditError(c, tx, http.StatusInternalServerError, 50000, "更新订单金额失败，请稍后重试")
			return
		}
	}

	// Operator snapshot (local user id for order_logs + audit_logs.user_id).
	var localUser models.User
	operatorID := middleware.GetUserID(ctx)
	operatorName := middleware.GetName(ctx)
	identityDB := database.GetDB().WithContext(database.IdentityCtx(ctx))
	if err := identityDB.Where("iam_sub = ?", operatorID).First(&localUser).Error; err == nil && localUser.ID != "" {
		operatorID = localUser.ID
		if localUser.Name != "" {
			operatorName = localUser.Name
		}
	}
	if operatorName == "" {
		operatorName = operatorID
	}
	operatorOrgID := middleware.GetOrgID(ctx)
	if operatorOrgID == "" {
		operatorOrgID = order.OrgID
	}
	operator := amountEditOperator{
		ID:    operatorID,
		Name:  operatorName,
		Role:  middleware.GetBusinessRole(ctx),
		OrgID: operatorOrgID,
	}

	detail := amountEditDetail{
		Items:            items,
		TotalBeforeCents: totalBefore,
		TotalAfterCents:  totalAfter,
		ReasonText:       req.ReasonText,
		ReasonCode:       req.ReasonCode,
		RequestID:        req.RequestID,
		Operator:         operator,
	}
	detailBytes, err := json.Marshal(detail)
	if err != nil {
		log.Printf("[UpdateOrderAmounts] detail marshal failed: order=%s err=%v", order.ID, err)
		writeAmountEditError(c, tx, http.StatusInternalServerError, 50000, "更新订单金额失败，请稍后重试")
		return
	}
	detailJSON := string(detailBytes)

	opID := operatorID
	opName := operatorName
	if err := tx.Create(&models.OrderLog{
		OrderID:      order.ID,
		Event:        "amount_edited",
		OperatorID:   &opID,
		OperatorName: &opName,
		Detail:       &detailJSON,
		CreatedAt:    now,
	}).Error; err != nil {
		log.Printf("[UpdateOrderAmounts] order log create failed: order=%s err=%v", order.ID, err)
		writeAmountEditError(c, tx, http.StatusInternalServerError, 50000, "更新订单金额失败，请稍后重试")
		return
	}

	var auditOrgID *string
	if order.OrgID != "" {
		orgID := order.OrgID
		auditOrgID = &orgID
	}
	if err := tx.Create(&models.AuditLog{
		ID:           uuid.NewString(),
		TenantID:     order.TenantID,
		OrgID:        auditOrgID,
		UserID:       operatorID,
		ActorName:    operatorName,
		ActorRole:    operator.Role,
		Action:       "order.amount_edited",
		ResourceType: "order",
		ResourceID:   order.ID,
		StatusCode:   http.StatusOK,
		Status:       "success",
		Details:      &detailJSON,
		CreatedAt:    now,
	}).Error; err != nil {
		log.Printf("[UpdateOrderAmounts] audit log create failed: order=%s err=%v", order.ID, err)
		writeAmountEditError(c, tx, http.StatusInternalServerError, 50000, "更新订单金额失败，请稍后重试")
		return
	}

	if err := tx.Commit().Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "更新订单金额失败，请稍后重试"})
		return
	}

	// Best-effort WeChat close of stale orders after commit (records are
	// already closed in DB; callback-side checks reject stale payments too).
	if len(outTradeNos) > 0 {
		if client := wechatpay.GetClient(); client != nil {
			for _, outTradeNo := range outTradeNos {
				if err := client.CloseOrder(ctx, outTradeNo); err != nil {
					log.Printf("[UpdateOrderAmounts] CloseOrder failed: order=%s out_trade_no=%s err=%v", order.ID, outTradeNo, err)
				}
			}
		}
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": amountEditResult{
			OrderID:          order.ID,
			Items:            items,
			TotalBeforeCents: totalBefore,
			TotalAfterCents:  totalAfter,
			ReasonCode:       req.ReasonCode,
			ReasonText:       req.ReasonText,
			RequestID:        req.RequestID,
		},
	})
}
