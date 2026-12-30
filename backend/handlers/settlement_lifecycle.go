package handlers

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"math"
	"strings"
	"time"

	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

const (
	refundStatusPending   = "pending"
	refundStatusRefunding = "refunding"
	refundStatusCompleted = "completed"
	refundStatusFailed    = "failed"

	settlementNotificationTitle = "结算通知"
	shortfallObligationTitle    = "订单需补缴"
	shortfallSuccessTitle       = "补缴成功"
)

// restoreGiftPointsFailClosedTx restores gift points and enforces exact
// restoration. Any error or short restoration is returned so the caller's
// transaction rolls back (never log-and-continue).
func restoreGiftPointsFailClosedTx(tx *gorm.DB, order models.Order, expectedCents int64) error {
	if expectedCents <= 0 {
		return nil
	}
	var rentRec models.OrderPaymentRecord
	if err := tx.Where("order_id = ? AND order_type = ? AND status = ?", order.ID, "rent", "paid").
		First(&rentRec).Error; err != nil {
		return fmt.Errorf("restore gift points: rent paid record not found for order %s: %w", order.ID, err)
	}
	actual, err := services.RestorePointsByTransaction(tx, order.UserID, rentRec.ID, models.Cents(expectedCents))
	if err != nil {
		return fmt.Errorf("restore gift points failed for order %s: %w", order.ID, err)
	}
	if int64(actual) != expectedCents {
		return fmt.Errorf("restore gift points mismatch for order %s: expected %d cents, restored %d cents", order.ID, expectedCents, int64(actual))
	}
	return nil
}

// refundOrderPointsFailClosedTx is the fail-closed replacement for the old
// log-only refundOrderPoints helper. It is used by cancellation flows inside
// a transaction so any restoration failure rolls the cancellation back.
func refundOrderPointsFailClosedTx(tx *gorm.DB, order *models.Order) error {
	if order == nil {
		return nil
	}
	if order.PrepaidPointsUsed > 0 {
		res := tx.Model(&models.User{}).Where("id = ?", order.UserID).
			Update("prepaid_points", gorm.Expr("prepaid_points + ?", order.PrepaidPointsUsed))
		if res.Error != nil {
			return fmt.Errorf("refund prepaid points failed for order %s: %w", order.ID, res.Error)
		}
	}
	if order.GiftPointsUsed > 0 {
		if err := restoreGiftPointsFailClosedTx(tx, *order, int64(order.GiftPointsUsed)); err != nil {
			return err
		}
	}
	return nil
}

func settlementAccountLines(result *settlementResult, status string) string {
	if result == nil {
		return "无现金与乐币退补"
	}
	lines := make([]string, 0, 4)
	pointsRefund := result.pointsRefundValue()
	if pointsRefund > 0 {
		lines = append(lines, fmt.Sprintf("退乐币：%d 点（面值 ¥%.2f）", pointsRefund, float64(result.pointsRefundCentsValue())/100))
	}
	netCents := result.netCashCentsValue()
	if netCents > 0 {
		lines = append(lines, fmt.Sprintf("退现金：¥%.2f", float64(netCents)/100))
	} else if netCents < 0 {
		lines = append(lines, fmt.Sprintf("补现金：¥%.2f", float64(-netCents)/100))
	}
	if len(lines) == 0 {
		lines = append(lines, "无现金与乐币退补")
	}
	if status == refundStatusFailed {
		lines = append(lines, "退款失败，请稍后重试")
	}
	return strings.Join(lines, "\n")
}

func settlementNotificationContent(prefix string, result *settlementResult, status string) string {
	body := settlementAccountLines(result, status)
	if prefix == "" {
		return body
	}
	return prefix + "\n" + body
}

func shortfallObligationContent(order models.Order, result *settlementResult) string {
	shortfallCents := result.cashShortfallValue()
	return fmt.Sprintf("您的订单需补缴 ¥%.2f。\n%s", float64(shortfallCents)/100, buildShortfallBreakdownText(order, result))
}

func notificationEventExists(tx *gorm.DB, orderID, title, event string) (bool, error) {
	var count int64
	if err := tx.Model(&models.Notification{}).
		Where("ref_id = ? AND title = ? AND action_data::jsonb->>'event' = ?", orderID, title, event).
		Count(&count).Error; err != nil {
		return false, err
	}
	return count > 0, nil
}

func settlementActionData(orderID, event, status string, result *settlementResult) *string {
	ad := map[string]interface{}{
		"order_id": orderID,
		"event":    event,
		"status":   status,
	}
	if result != nil {
		ad["net_cash"] = result.netCashCentsValue()
		ad["net_cash_direction"] = result.netCashDirectionValue()
		ad["points_refund"] = result.pointsRefundValue()
		ad["refund_cents"] = int64(0)
		ad["shortfall_cents"] = int64(0)
		if net := result.netCashCentsValue(); net > 0 {
			ad["refund_cents"] = net
		} else if net < 0 {
			ad["shortfall_cents"] = -net
		}
		ad["gift_refund_cents"] = result.pointsRefundCentsValue()
	}
	b, _ := json.Marshal(ad)
	s := string(b)
	return &s
}

func createSettlementNotificationTx(tx *gorm.DB, order models.Order, notifType, actionType, prefix string, result *settlementResult, status, event string) error {
	if event != "" {
		exists, err := notificationEventExists(tx, order.ID, settlementNotificationTitle, event)
		if err != nil {
			return fmt.Errorf("check settlement notification %s: %w", event, err)
		}
		if exists {
			return nil
		}
	}
	orgID := order.OrgID
	if orgID == "" {
		orgID = "00000000-0000-0000-0000-000000000000"
	}
	notif := models.Notification{
		TenantID:   order.TenantID,
		OrgID:      orgID,
		Audience:   models.NotificationAudienceCustomer,
		UserID:     order.UserID,
		Type:       notifType,
		Title:      settlementNotificationTitle,
		Content:    settlementNotificationContent(prefix, result, status),
		RefID:      order.ID,
		RefType:    "order",
		ActionType: actionType,
		ActionData: settlementActionData(order.ID, event, status, result),
		Status:     "unread",
		CreatedAt:  time.Now(),
	}
	if err := tx.Create(&notif).Error; err != nil {
		return fmt.Errorf("create settlement notification: %w", err)
	}
	return nil
}

func createShortfallObligationNotificationTx(tx *gorm.DB, order models.Order, result *settlementResult) error {
	orgID := order.OrgID
	if orgID == "" {
		orgID = "00000000-0000-0000-0000-000000000000"
	}
	shortfallCents := result.cashShortfallValue()
	ad := map[string]interface{}{
		"shortfall_amount": shortfallCents,
		"shortfall":        shortfallCents,
		"pay_amount":       shortfallCents,
		"order_id":         order.ID,
		"breakdown": map[string]interface{}{
			"rent_after_coupon_cents": result.AfterCouponRentCents,
			"overdue_fee_cents":       result.PayableOverdueFeeCents,
			"shipping_fee_cents":      result.PayableShippingFeeCents,
			"damage_amount_cents":     result.PayableDamageFeeCents,
			"payable_total_cents":     result.PayableTotalCents,
			"cash_paid_cents":         result.CashPaidCollectedCents,
			"points_used":             result.PointsUsedPoints,
			"points_consumed":         result.PointsConsumedPoints,
			"points_refund":           result.PointsRefundPoints,
			"cash_shortfall_cents":    result.CashShortfallCents,
			"net_cash_cents":          result.NetCashCents,
		},
	}
	adJSON, _ := json.Marshal(ad)
	notif := models.Notification{
		TenantID:   order.TenantID,
		OrgID:      orgID,
		Audience:   models.NotificationAudienceCustomer,
		UserID:     order.UserID,
		Type:       "payment",
		Title:      shortfallObligationTitle,
		Content:    shortfallObligationContent(order, result),
		RefID:      order.ID,
		RefType:    "order",
		ActionType: "payment_shortfall",
		ActionData: strPtr(string(adJSON)),
		Status:     "unread",
		CreatedAt:  time.Now(),
	}
	if err := tx.Create(&notif).Error; err != nil {
		return fmt.Errorf("create shortfall obligation notification: %w", err)
	}
	return nil
}

func createShortfallSuccessNotificationTx(tx *gorm.DB, order models.Order) error {
	var existing int64
	if err := tx.Model(&models.Notification{}).
		Where("ref_id = ? AND title = ?", order.ID, shortfallSuccessTitle).
		Count(&existing).Error; err != nil {
		return fmt.Errorf("count shortfall success notification: %w", err)
	}
	if existing > 0 {
		return nil
	}
	orgID := order.OrgID
	if orgID == "" {
		orgID = "00000000-0000-0000-0000-000000000000"
	}
	userID := order.UserID
	if userID == "" {
		userID = order.UserID
	}
	ad, _ := json.Marshal(map[string]interface{}{"order_id": order.ID, "event": "shortfall_success"})
	notif := models.Notification{
		TenantID:   order.TenantID,
		OrgID:      orgID,
		Audience:   models.NotificationAudienceCustomer,
		UserID:     userID,
		Type:       "order",
		Title:      shortfallSuccessTitle,
		Content:    "您的订单补缴已成功，补缴义务已结清。",
		RefID:      order.ID,
		RefType:    "order",
		ActionType: "order",
		ActionData: strPtr(string(ad)),
		Status:     "unread",
		CreatedAt:  time.Now(),
	}
	if err := tx.Create(&notif).Error; err != nil {
		return fmt.Errorf("create shortfall success notification: %w", err)
	}
	return nil
}

// ensurePendingShortfallTx idempotently creates the single pending
// payment_shortfall obligation for an order whose final settlement has
// net_cash < 0, and emits the obligation-only notification on creation.
func ensurePendingShortfallTx(tx *gorm.DB, order models.Order, result *settlementResult, now time.Time) (bool, error) {
	if result == nil || result.netCashCentsValue() >= 0 {
		return false, nil
	}
	if _, err := services.ReapStaleShortfallRecords(tx, order.UserID); err != nil {
		return false, err
	}
	var pendingCount int64
	if err := tx.Model(&models.OrderPaymentRecord{}).
		Where("order_id = ? AND order_type = ? AND status = ? AND type = ?", order.ID, "payment_shortfall", "pending", "payment").
		Count(&pendingCount).Error; err != nil {
		return false, fmt.Errorf("count pending shortfall: %w", err)
	}
	if pendingCount > 0 {
		return false, nil
	}
	shortfallCents := result.netCashCentsValue()
	if shortfallCents >= 0 {
		return false, nil
	}
	shortfallAmount := -shortfallCents
	orgID := order.OrgID
	if orgID == "" {
		orgID = "00000000-0000-0000-0000-000000000000"
	}
	rec := models.OrderPaymentRecord{
		ID:        uuid.New().String(),
		TenantID:  order.TenantID,
		OrgID:     &orgID,
		UserID:    order.UserID,
		OrderID:   &order.ID,
		OrderType: "payment_shortfall",
		Amount:    models.Cents(shortfallAmount),
		Type:      "payment",
		Status:    "pending",
		CreatedAt: now,
		UpdatedAt: now,
	}
	if err := tx.Create(&rec).Error; err != nil {
		return false, fmt.Errorf("create pending shortfall record: %w", err)
	}
	if err := createShortfallObligationNotificationTx(tx, order, result); err != nil {
		return false, err
	}
	return true, nil
}

func settlementResultFromExisting(tx *gorm.DB, order models.Order, st models.Settlement, damageOverrideCents *int64) (*settlementResult, error) {
	var result settlementResult
	if strings.TrimSpace(st.Breakdown) != "" && st.Breakdown != "{}" && st.Breakdown != "null" {
		_ = json.Unmarshal([]byte(st.Breakdown), &result.Breakdown)
	}
	if result.Breakdown == nil || !result.hasAccounts() {
		fresh, err := computeSettlementWithDamageOverride(order, tx, damageOverrideCents)
		if err == nil {
			return &fresh, nil
		}
	}
	result.RentPayable = st.ActualRentAmount.ToYuan()
	result.TotalRentPaid = st.OriginalRentAmount.ToYuan()
	result.GiftPointsRefunded = st.GiftPointsRefunded.ToYuan()
	result.CashRefundable = st.CashRefundable.ToYuan()
	result.OverdueChargesTotal = st.OverdueChargesTotal.ToYuan()
	result.ActualDays = st.ActualRentDays
	result.NetCash = float64(result.netCashCentsValue()) / 100
	result.CashRefundableCents = result.cashRefundableValue()
	result.CashShortfallCents = result.cashShortfallValue()
	result.NetCashCents = result.netCashCentsValue()
	result.NetCashDirection = result.netCashDirectionValue()
	result.PayableShortfall = float64(result.cashShortfallValue()) / 100
	result.PayscoreAction = payscoreActionForOrder(order)
	return &result, nil
}

// applyOrderSettlementStateTx updates order status/deposit_refunded from the
// settlement/refund side without touching inventory stock_status.
func applyOrderSettlementStateTx(tx *gorm.DB, orderID string, st *models.Settlement, finalize bool) error {
	var order models.Order
	if err := tx.Where("id = ?", orderID).First(&order).Error; err != nil {
		return fmt.Errorf("load order for settlement state: %w", err)
	}
	if st == nil {
		var latest models.Settlement
		if err := tx.Where("order_id = ?", orderID).Order("created_at DESC").First(&latest).Error; err == nil {
			st = &latest
		}
	}
	pendingShortfall, err := services.HasPendingShortfallForOrder(tx, orderID)
	if err != nil {
		return err
	}
	targetStatus := order.Status
	refundSettled := false
	if st != nil {
		refundSettled = st.RefundStatus == refundStatusCompleted
	}
	if finalize {
		if st != nil && (st.RefundStatus == refundStatusPending || st.RefundStatus == refundStatusRefunding || st.RefundStatus == refundStatusFailed) {
			targetStatus = models.OrderStatusDepositRefunding
		} else {
			targetStatus = models.OrderStatusCompleted
		}
	} else if refundSettled {
		switch order.Status {
		case models.OrderStatusDepositRefunding, models.OrderStatusReturning,
			models.OrderStatusPendingDamageResponse, models.OrderStatusDamageAppealing,
			models.OrderStatusInLease:
			targetStatus = models.OrderStatusCompleted
		}
	}
	eligibleDepositRefunded := refundSettled && !pendingShortfall
	updates := map[string]interface{}{
		"status":           targetStatus,
		"deposit_refunded": eligibleDepositRefunded,
		"updated_at":       time.Now(),
	}
	if targetStatus == order.Status && order.DepositRefunded == eligibleDepositRefunded {
		return nil
	}
	if err := tx.Model(&models.Order{}).Where("id = ?", orderID).Updates(updates).Error; err != nil {
		return fmt.Errorf("update order settlement state: %w", err)
	}
	return nil
}

// initiateSettlementCashRefundTx sets settlement refund_status according to
// net_cash and the WeChat refund API result. API failure is persisted as
// failed + notification (retryable), not rolled back; DB errors are returned.
func initiateSettlementCashRefundTx(tx *gorm.DB, order models.Order, st *models.Settlement, result *settlementResult, reason string) error {
	if st == nil {
		return fmt.Errorf("nil settlement")
	}
	netCents := result.netCashCentsValue()
	if netCents <= 0 {
		st.RefundStatus = refundStatusCompleted
		return tx.Model(st).Updates(map[string]interface{}{"refund_status": refundStatusCompleted, "updated_at": time.Now()}).Error
	}
	var existing models.OrderRefundRecord
	err := tx.Where("order_id = ? AND reason = ? AND status IN ?", order.ID, reason, []string{"pending", "refunding"}).
		Order("created_at DESC").First(&existing).Error
	if err == nil {
		st.RefundStatus = refundStatusRefunding
		return tx.Model(st).Updates(map[string]interface{}{"refund_status": refundStatusRefunding, "updated_at": time.Now()}).Error
	}
	if !errors.Is(err, gorm.ErrRecordNotFound) {
		return fmt.Errorf("check existing settlement refund: %w", err)
	}
	ctx := tx.Statement.Context
	if ctx == nil {
		ctx = context.Background()
	}
	rec, status, refundErr := initiateCashRefund(ctx, tx, order, models.Cents(netCents), reason)
	if rec == nil {
		if refundErr != nil {
			return fmt.Errorf("initiate cash refund: %w", refundErr)
		}
		return fmt.Errorf("initiate cash refund returned nil record")
	}
	st.RefundStatus = status
	if err := tx.Model(st).Updates(map[string]interface{}{"refund_status": status, "updated_at": time.Now()}).Error; err != nil {
		return fmt.Errorf("update settlement refund status: %w", err)
	}
	if status == refundStatusFailed {
		log.Printf("[settlement] cash refund failed for order %s: %v", order.ID, refundErr)
		if err := createSettlementNotificationTx(tx, order, "refund", "info", "", result, refundStatusFailed, "settlement_refund_failed"); err != nil {
			return err
		}
	}
	return nil
}

func applySettlementFinancialSideEffectsTx(tx *gorm.DB, order models.Order, result *settlementResult) error {
	spendingBasis := result.CashBasis
	if couponCountsAsPaid(tx, order) || spendingBasis <= 0 {
		spendingBasis = result.RentPayable
	}
	if err := tx.Model(&models.User{}).Where("id = ?", order.UserID).Updates(map[string]interface{}{
		"total_spending": gorm.Expr("total_spending + ?", models.FromYuan(spendingBasis)),
		"updated_at":     time.Now(),
	}).Error; err != nil {
		return fmt.Errorf("failed to update total spending: %w", err)
	}
	var orderUser models.User
	if err := tx.Where("id = ?", order.UserID).First(&orderUser).Error; err == nil {
		if referrer := services.FindReferrer(order.UserID); referrer != nil {
			levelID := 0
			if order.ReferralLevelID != nil {
				levelID = *order.ReferralLevelID
			} else if referrer.MembershipLevelID != nil {
				levelID = *referrer.MembershipLevelID
			}
			basis := result.CashBasis
			if basis > 0 {
				if policy := services.GetGiftPolicyByLevel(tx, levelID); policy != nil && policy.ReferralRatio > 0 {
					refPoints := math.Floor(basis * policy.ReferralRatio)
					if refPoints > 0 {
						refCents := models.FromYuan(refPoints)
						rc := models.ReferralCommission{
							OrderID: order.ID, ReferrerID: referrer.ID, AmountCents: refCents,
							LevelID: &levelID, BasisCents: models.FromYuan(basis), CreatedAt: time.Now(),
						}
						res := tx.Clauses(clause.OnConflict{Columns: []clause.Column{{Name: "order_id"}}, DoNothing: true}).Create(&rc)
						if res.Error == nil && res.RowsAffected > 0 {
							if _, berr := services.CreatePointsBatch(tx, referrer.ID, services.PointBatchSourceFission, "referral_spend", refCents); berr != nil {
								log.Printf("[settlement] create fission points batch failed: %v", berr)
							}
							if err := tx.Create(&models.PointsTransaction{
								ID: uuid.New().String(), UserID: referrer.ID, TenantID: order.TenantID,
								Type: "referral", Amount: refCents, OrderID: &order.ID,
								Description: fmt.Sprintf("介绍人返赠点: 实收现金 ¥%.2f × %.2f%%", basis, policy.ReferralRatio*100),
								CreatedAt:   time.Now(),
							}).Error; err != nil {
								log.Printf("[settlement] create referral points transaction failed: %v", err)
							}
						}
					}
				}
			}
		}
	}
	if err := settlePayscoreGuarantee(context.Background(), order, result.PayscoreAction); err != nil {
		log.Printf("[settlement] %v", err)
	}
	return nil
}

// finalizeSettlementTx is the single finalization entry for amount-finalized
// flows (AgreeDamage / ResolveAppeal / InspectReturn good / ConfirmSettlement /
// StaffRefundOrder). It creates/reuses the final settlement snapshot, restores
// gift points fail-closed, creates the pending shortfall obligation immediately,
// initiates cash refund when net_cash > 0, and updates order state without
// touching inventory stock_status.
func finalizeSettlementTx(tx *gorm.DB, order models.Order, damageOverrideCents *int64, trigger string) (*settlementResult, *models.Settlement, error) {
	if tx == nil {
		return nil, nil, fmt.Errorf("finalize settlement: nil tx")
	}
	if err := holdForDispute(tx, order.ID); err != nil {
		return nil, nil, err
	}
	var existing models.Settlement
	existingErr := tx.Where("order_id = ?", order.ID).First(&existing).Error
	if existingErr == nil {
		result, err := settlementResultFromExisting(tx, order, existing, damageOverrideCents)
		if err != nil {
			return nil, nil, err
		}
		if result.netCashCentsValue() < 0 {
			if _, err := ensurePendingShortfallTx(tx, order, result, time.Now()); err != nil {
				return nil, nil, err
			}
		}
		switch existing.RefundStatus {
		case refundStatusRefunding:
			return result, &existing, nil
		case refundStatusFailed, refundStatusPending:
			if err := initiateSettlementCashRefundTx(tx, order, &existing, result, "租赁结算退款"); err != nil {
				return nil, nil, err
			}
			if err := applyOrderSettlementStateTx(tx, order.ID, &existing, true); err != nil {
				return nil, nil, err
			}
			return result, &existing, nil
		default:
			return result, &existing, nil
		}
	}
	if !errors.Is(existingErr, gorm.ErrRecordNotFound) {
		return nil, nil, fmt.Errorf("load existing settlement: %w", existingErr)
	}
	result, err := computeSettlementWithDamageOverride(order, tx, damageOverrideCents)
	if err != nil {
		return nil, nil, err
	}
	if result.GiftPointsRefunded > 0 {
		expected := int64(models.FromYuan(result.GiftPointsRefunded))
		if err := restoreGiftPointsFailClosedTx(tx, order, expected); err != nil {
			return nil, nil, err
		}
	}
	breakdownJSON, _ := json.Marshal(result.Breakdown)
	st := models.Settlement{
		ID:                  uuid.New().String(),
		OrderID:             order.ID,
		ActualRentDays:      result.ActualDays,
		ActualRentAmount:    models.FromYuan(result.RentPayable),
		OriginalRentAmount:  models.FromYuan(result.TotalRentPaid + order.GiftPointsUsed.ToYuan()),
		GiftPointsRefunded:  models.FromYuan(result.GiftPointsRefunded),
		CashRefundable:      models.FromYuan(math.Max(0, result.NetCash)),
		RefundMethod:        "wechat_pay",
		RefundStatus:        refundStatusPending,
		OverdueChargesTotal: models.FromYuan(result.OverdueChargesTotal),
		Breakdown:           string(breakdownJSON),
		CreatedAt:           time.Now(),
		UpdatedAt:           time.Now(),
	}
	if err := tx.Create(&st).Error; err != nil {
		return nil, nil, fmt.Errorf("create settlement: %w", err)
	}
	if err := applySettlementFinancialSideEffectsTx(tx, order, &result); err != nil {
		return nil, nil, err
	}
	if result.netCashCentsValue() < 0 {
		if _, err := ensurePendingShortfallTx(tx, order, &result, time.Now()); err != nil {
			return nil, nil, err
		}
	}
	if err := initiateSettlementCashRefundTx(tx, order, &st, &result, "租赁结算退款"); err != nil {
		return nil, nil, err
	}
	if err := applyOrderSettlementStateTx(tx, order.ID, &st, true); err != nil {
		return nil, nil, err
	}
	_ = trigger
	return &result, &st, nil
}

// settleShortfallPaymentTx applies a successful payment_shortfall/damage
// payment: credits cash_paid, closes pending shortfall rows (idempotent
// independent success notification), recomputes excess refund, and advances
// order state without touching stock_status.
func settleShortfallPaymentTx(tx *gorm.DB, orderID string, amount models.Cents, recordUserID string) error {
	if err := addOrderCashPaid(tx, orderID, amount); err != nil {
		return err
	}
	var order models.Order
	if err := tx.Where("id = ?", orderID).First(&order).Error; err != nil {
		return err
	}
	var closedPending int64
	res := tx.Model(&models.OrderPaymentRecord{}).
		Where("order_id = ? AND order_type = ? AND status = ?", orderID, "payment_shortfall", "pending").
		Update("status", "closed")
	if res.Error != nil {
		return res.Error
	}
	closedPending = res.RowsAffected
	if err := applyShortfallSettlement(tx, orderID); err != nil {
		return err
	}
	if closedPending > 0 {
		if err := createShortfallSuccessNotificationTx(tx, order); err != nil {
			return err
		}
	}
	var st models.Settlement
	if err := tx.Where("order_id = ?", orderID).Order("created_at DESC").First(&st).Error; err == nil {
		if err := applyOrderSettlementStateTx(tx, orderID, &st, false); err != nil {
			return err
		}
	}
	_ = recordUserID
	return nil
}

// notifySettlementForOrder loads the latest settlement result and creates the
// unified settlement notification (used by finalization entrypoints).
func notifySettlementForOrder(tx *gorm.DB, order models.Order, result *settlementResult, st *models.Settlement, prefix, notifType, actionType, event string) error {
	status := ""
	if st != nil {
		status = st.RefundStatus
	}
	return createSettlementNotificationTx(tx, order, notifType, actionType, prefix, result, status, event)
}
