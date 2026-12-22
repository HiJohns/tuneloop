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
	"os"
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
	"gorm.io/gorm/clause"
)

type UserSettlementHandler struct{}

func NewUserSettlementHandler() *UserSettlementHandler {
	return &UserSettlementHandler{}
}

func parsePricingBreakdown(pbJSON *string) (map[string]interface{}, float64, error) {
	result := map[string]interface{}{}
	if pbJSON == nil || *pbJSON == "" {
		return result, 0, fmt.Errorf("no pricing breakdown")
	}
	if err := json.Unmarshal([]byte(*pbJSON), &result); err != nil {
		return result, 0, err
	}
	finalDaily, _ := result["final_daily_rent"].(float64)
	// #1728 P3：JSONB 金额为分，计算链按元 → /100。
	return result, finalDaily / 100, nil
}

func parsePointsPolicySnapshot(ppsJSON *string) (map[string]interface{}, float64, float64) {
	result := map[string]interface{}{}
	if ppsJSON == nil || *ppsJSON == "" {
		return result, 0, 0
	}
	json.Unmarshal([]byte(*ppsJSON), &result)
	capRate, _ := result["cap_rate"].(float64)
	payRatio, _ := result["pay_ratio"].(float64)
	return result, capRate, payRatio
}

func (h *UserSettlementHandler) CalculateSettlement(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	orderID := c.Param("id")
	var order models.Order
	if err := db.Where("id = ?", orderID).First(&order).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "未找到订单"})
		return
	}

	result, err := computeSettlement(order, db)
	if err != nil {
		log.Printf("[CalculateSettlement] compute settlement failed for order %s: %v", order.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "结算计算失败，请稍后重试"})
		return
	}

	// #1738 P2: persist the preview computation and respond with exactly the
	// persisted bytes — what the client sees is what the audit trail stores.
	breakdownJSON, _ := json.Marshal(result.Breakdown)
	if _, err := recordSettlementCalculation(db, &order, "preview", result.ActualDays, breakdownJSON); err != nil {
		log.Printf("[SettlementAudit] preview record failed for order %s: %v", order.ID, err)
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": json.RawMessage(breakdownJSON),
	})
}

// recordSettlementCalculation (#1738 P2): append-only audit row capturing
// the order input snapshot and the computed result. Best-effort: a failed
// insert is logged loudly but never blocks the settlement flow itself.
func recordSettlementCalculation(db *gorm.DB, order *models.Order, trigger string, actualDays int, breakdownJSON []byte) (models.SettlementCalculation, error) {
	inputs, err := json.Marshal(map[string]interface{}{
		"order_id":                  order.ID,
		"status":                    order.Status,
		"start_date":                order.StartDate,
		"end_date":                  order.EndDate,
		"delivered_at":              order.DeliveredAt,
		"returned_at":               order.ReturnedAt,
		"cash_paid_cents":           int64(order.CashPaid),
		"prepaid_points_used_cents": int64(order.PrepaidPointsUsed),
		"gift_points_used_cents":    int64(order.GiftPointsUsed),
		"deposit_cents":             int64(order.Deposit),
		"shipping_fee_cents":        int64(order.ShippingFee),
		"pricing_breakdown":         order.PricingBreakdown,
	})
	if err != nil {
		return models.SettlementCalculation{}, err
	}
	ledger, err := LoadOrderLedger(db, order.ID)
	if err != nil {
		return models.SettlementCalculation{}, err
	}
	snap := string(inputs)
	res := string(breakdownJSON)
	row := models.SettlementCalculation{
		ID:            uuid.New().String(),
		OrderID:       order.ID,
		TenantID:      order.TenantID,
		Trigger:       trigger,
		InputSnapshot: &snap,
		Result:        &res,
		ActualDays:    actualDays,
		LedgerVersion: ledger.Version,
		CreatedAt:     time.Now(),
	}
	tx := db.Clauses(clause.OnConflict{
		Columns:   []clause.Column{{Name: "order_id"}, {Name: "trigger"}, {Name: "ledger_version"}},
		DoNothing: true,
	}).Create(&row)
	if tx.Error != nil {
		return row, tx.Error
	}
	if tx.RowsAffected == 0 {
		var existing models.SettlementCalculation
		if err := db.Where("order_id = ? AND trigger = ? AND ledger_version = ?", order.ID, trigger, ledger.Version).
			First(&existing).Error; err != nil {
			return row, err
		}
		return existing, nil
	}
	return row, nil
}

func (h *UserSettlementHandler) ConfirmSettlement(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	userID, err := middleware.EnsureLocalUser(ctx, db)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "用户信息同步失败，请重试"})
		return
	}

	orderID := c.Param("id")

	var req struct {
		RefundMethod string `json:"refund_method"`
	}
	// #2881：body 可选。io.EOF = 未传 body → 保持原默认（refund_method=prepaid）；
	// 坏 JSON / 类型错 → 400/40002 + bindmsg（禁止静默吞错，D2）。
	if err := c.ShouldBindJSON(&req); err != nil {
		if !errors.Is(err, io.EOF) {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
			return
		}
		req.RefundMethod = "prepaid"
	}

	var order models.Order
	if err := db.Where("id = ? AND user_id = ?", orderID, userID).First(&order).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "未找到订单"})
		return
	}

	// #3291：定损申诉未裁决 → 争议金额挂起，不得结算（fail-closed）。
	// 必须放在状态白名单**之前**：pending 申诉只产生于 damage_appealing，而该状态
	// 不在白名单内；放在之后会得到不可达 guard（Rev 2 D-8）。无申诉时行为完全不变。
	if err := holdForDispute(db, orderID); err != nil {
		if errors.Is(err, ErrSettlementDisputePending) {
			c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "定损申诉处理中，争议金额已挂起，申诉结案后可结算"})
			return
		}
		log.Printf("[ConfirmSettlement] #3291 dispute lookup failed for %s: %v", orderID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "结算争议状态查询失败，请稍后重试"})
		return
	}

	if order.Status != models.OrderStatusInLease && order.Status != models.OrderStatusReturning && order.Status != models.OrderStatusDepositRefunding {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "订单不在可结算状态"})
		return
	}

	var existing models.Settlement
	if err := db.Where("order_id = ?", orderID).First(&existing).Error; err == nil {
		c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "结算单已存在"})
		return
	}

	result, err := computeSettlement(order, db)
	if err != nil {
		log.Printf("[ConfirmSettlement] compute settlement failed for order %s: %v", orderID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "结算计算失败，请稍后重试"})
		return
	}

	breakdownJSON, _ := json.Marshal(result.Breakdown)

	tx := db.Begin()

	settlement := models.Settlement{
		ID:                 uuid.New().String(),
		OrderID:            orderID,
		ActualRentDays:     result.ActualDays,
		ActualRentAmount:   models.FromYuan(result.RentPayable),
		OriginalRentAmount: models.FromYuan(result.TotalRentPaid + order.GiftPointsUsed.ToYuan()),
		GiftPointsRefunded: models.FromYuan(result.GiftPointsRefunded),
		// #2424 Phase B（D3）：DB 落实际退款净额（支付页/对账与真实资金一致）。
		CashRefundable:      models.FromYuan(math.Max(0, result.NetCash)),
		RefundMethod:        req.RefundMethod,
		RefundStatus:        "pending",
		OverdueChargesTotal: models.FromYuan(result.OverdueChargesTotal),
		Breakdown:           string(breakdownJSON),
		CreatedAt:           time.Now(),
		UpdatedAt:           time.Now(),
	}

	if err := tx.Create(&settlement).Error; err != nil {
		tx.Rollback()
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "创建结算单失败"})
		return
	}

	if result.GiftPointsRefunded > 0 {
		// #1947 Sub-D: 按消费逆序恢复原批次（transaction = 该订单 rent 支付记录 ID）
		var refundPayRec models.OrderPaymentRecord
		if err := tx.Where("order_id = ? AND order_type = ? AND status = ?", orderID, "rent", "paid").First(&refundPayRec).Error; err == nil && refundPayRec.ID != "" {
			if _, rerr := services.RestorePointsByTransaction(tx, userID, refundPayRec.ID, models.FromYuan(result.GiftPointsRefunded)); rerr != nil {
				log.Printf("[Settlement] restore points batches failed: %v", rerr)
			}
		} else {
			log.Printf("[Settlement] rent payment record not found for points restore (order %s)", orderID)
		}
		// #1983 阶段 2：不再写 users.promo_points 快照（上一步已按批次恢复）
	}

	// #2424 Phase B（D1）：净额执行——net<0 生成补缴记录，不发起退款。
	if result.NetCash < 0 {
		shortfallOrgID := order.OrgID
		if shortfallOrgID == "" {
			shortfallOrgID = "00000000-0000-0000-0000-000000000000"
		}
		var shortfallCount int64
		tx.Model(&models.OrderPaymentRecord{}).
			Where("order_id = ? AND order_type = ? AND status = ?", orderID, "payment_shortfall", "pending").
			Count(&shortfallCount)
		if shortfallCount == 0 {
			shortfallRecord := models.OrderPaymentRecord{
				ID:        uuid.New().String(),
				TenantID:  order.TenantID,
				OrgID:     &shortfallOrgID,
				UserID:    order.UserID,
				OrderID:   &order.ID,
				OrderType: "payment_shortfall",
				Amount:    models.FromYuan(-result.NetCash),
				Type:      "payment",
				Status:    "pending",
				CreatedAt: time.Now(),
				UpdatedAt: time.Now(),
			}
			if err := tx.Create(&shortfallRecord).Error; err != nil {
				tx.Rollback()
				c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "创建欠款记录失败"})
				return
			}
		}
		if err := tx.Model(&settlement).Update("refund_status", "pending").Error; err != nil {
			tx.Rollback()
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "更新结算状态失败"})
			return
		}
		if order.Status == models.OrderStatusCompleted {
			tx.Model(&models.Order{}).Where("id = ?", orderID).Update("status", models.OrderStatusReturning)
		}
	} else if result.NetCash == 0 {
		if err := tx.Model(&settlement).Update("refund_status", "completed").Error; err != nil {
			tx.Rollback()
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "更新结算状态失败"})
			return
		}
	}

	// Cash refund via WeChat Pay (if cash was paid on this order)
	if result.NetCash > 0 {
		rec, status, refundErr := initiateCashRefund(c.Request.Context(), tx, order, models.FromYuan(result.NetCash), "租赁结算退款")
		settlement.RefundStatus = status
		if refundErr != nil {
			log.Printf("[ConfirmSettlement] refund failed for order %s: %v", orderID, refundErr)
		}
		if rec == nil {
			tx.Rollback()
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "创建退款记录失败"})
			return
		}
		if err := tx.Model(&settlement).Update("refund_status", settlement.RefundStatus).Error; err != nil {
			tx.Rollback()
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "更新结算状态失败"})
			return
		}
	}

	// Increment total spending by the CASH portion (C1, L-06); #1901: test
	// coupons (points_basis=gross, non-production only) count the full rent.
	spendingBasis := result.CashBasis
	if couponCountsAsPaid(tx, order) || spendingBasis <= 0 {
		spendingBasis = result.RentPayable
	}
	if err := tx.Model(&models.User{}).Where("id = ?", userID).Updates(map[string]interface{}{
		"total_spending": gorm.Expr("total_spending + ?", models.FromYuan(spendingBasis)),
		"updated_at":     time.Now(),
	}).Error; err != nil {
		tx.Rollback()
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "更新累计消费失败"})
		return
	}

	// Close the order (L-06): manual settlement confirmation marks the
	// order completed, matching the auto-refund path.
	if err := tx.Model(&models.Order{}).Where("id = ?", orderID).
		Update("status", models.OrderStatusCompleted).Error; err != nil {
		tx.Rollback()
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "关闭订单失败"})
		return
	}

	// Restore instrument stock_status to available (#1767)
	if err := tx.Model(&models.Instrument{}).Where("id = ?", order.InstrumentID).
		Update("stock_status", models.StockStatusAvailable).Error; err != nil {
		tx.Rollback()
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "恢复乐器状态失败"})
		return
	}

	tx.Commit()

	// #2327 S3b/D14: 现金结算落库后再收口支付分订单（complete/cancel）。
	if err := settlePayscoreGuarantee(ctx, order, result.PayscoreAction); err != nil {
		log.Printf("[ConfirmSettlement] %v", err)
	}

	// #1738 P2: audit the confirm-time recomputation (inputs + final numbers).
	if _, err := recordSettlementCalculation(db, &order, "confirm", result.ActualDays, breakdownJSON); err != nil {
		log.Printf("[SettlementAudit] confirm record failed for order %s: %v", order.ID, err)
	}

	// Check and upgrade membership level after settlement
	if err := services.CheckAndUpgradeLevel(userID, nil); err != nil {
		log.Printf("[WARN] Membership upgrade check failed for user %s: %v", userID, err)
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "结算已确认",
		"data": gin.H{
			"settlement_id":        settlement.ID,
			"cash_refundable":      result.CashRefundable,
			"gift_points_refunded": result.GiftPointsRefunded,
		},
	})
}

// executeRefund computes the settlement for an order and performs the
// actual refund (gift points → prepaid points → cash) inside the given
// transaction. Called automatically when an order reaches "completed"
// (good inspection, appeal resolution, agree-damage, damage payment
// callback) so refunds never depend on a manual step (#1530).
//
// Idempotent: if a settlement already exists for the order it returns
// the existing result without refunding twice.
// testCouponGrossBasisEnabled reports whether gross-basis test coupons are
// active. Explicit opt-in: TEST_COUPON_GROSS_POINTS=true must only be set in
// non-production environments (#1901).
func testCouponGrossBasisEnabled() bool {
	return os.Getenv("TEST_COUPON_GROSS_POINTS") == "true"
}

// couponCountsAsPaid reports whether the order's coupon counts as fully paid
// for membership spend and rebate purposes. Only coupons with
// points_basis='gross' qualify, and only when the non-production flag is on.
func couponCountsAsPaid(db *gorm.DB, order models.Order) bool {
	if !testCouponGrossBasisEnabled() || order.CouponCode == nil || *order.CouponCode == "" {
		return false
	}
	var coupon models.Coupon
	if err := db.Where("code = ?", *order.CouponCode).First(&coupon).Error; err != nil {
		return false
	}
	return coupon.PointsBasis == "gross"
}

func executeRefund(tx *gorm.DB, order models.Order) (*settlementResult, error) {
	// #3291：争议未裁决不得执行资金动作——不建 settlements、不退款、不写
	// order_refund_records；错误向上抛（调用方已 log.Printf，不静默）。
	if err := holdForDispute(tx, order.ID); err != nil {
		return nil, err
	}

	var existing models.Settlement
	existingFound := tx.Where("order_id = ?", order.ID).First(&existing).Error == nil
	if existingFound && existing.RefundStatus != "failed" {
		var result settlementResult
		json.Unmarshal([]byte(existing.Breakdown), &result.Breakdown)
		result.RentPayable = existing.ActualRentAmount.ToYuan()
		result.TotalRentPaid = existing.OriginalRentAmount.ToYuan()
		result.GiftPointsRefunded = existing.GiftPointsRefunded.ToYuan()
		result.CashRefundable = existing.CashRefundable.ToYuan()
		result.OverdueChargesTotal = existing.OverdueChargesTotal.ToYuan()
		result.ActualDays = existing.ActualRentDays
		// #2327 S3b: 幂等重入也必须补齐支付分收口（上次可能只完成了现金侧）。
		result.PayscoreAction = payscoreActionForOrder(order)
		if err := settlePayscoreGuarantee(context.Background(), order, result.PayscoreAction); err != nil {
			log.Printf("[executeRefund] %v", err)
		}
		return &result, nil
	}

	// A previous attempt left a failed settlement — reuse its numbers and
	// retry only the cash refund (do not double-credit gift points).
	// Otherwise compute a fresh settlement.
	var result settlementResult
	var settlement *models.Settlement
	if existingFound {
		json.Unmarshal([]byte(existing.Breakdown), &result.Breakdown)
		result.RentPayable = existing.ActualRentAmount.ToYuan()
		result.TotalRentPaid = existing.OriginalRentAmount.ToYuan()
		result.GiftPointsRefunded = existing.GiftPointsRefunded.ToYuan()
		result.CashRefundable = existing.CashRefundable.ToYuan()
		result.OverdueChargesTotal = existing.OverdueChargesTotal.ToYuan()
		result.ActualDays = existing.ActualRentDays
		result.PayscoreAction = payscoreActionForOrder(order)
	} else {
		var calcErr error
		result, calcErr = computeSettlement(order, tx)
		if calcErr != nil {
			return nil, calcErr
		}

		breakdownJSON, _ := json.Marshal(result.Breakdown)

		settlement = &models.Settlement{
			ID:                 uuid.New().String(),
			OrderID:            order.ID,
			ActualRentDays:     result.ActualDays,
			ActualRentAmount:   models.FromYuan(result.RentPayable),
			OriginalRentAmount: models.FromYuan(result.TotalRentPaid + order.GiftPointsUsed.ToYuan()),
			GiftPointsRefunded: models.FromYuan(result.GiftPointsRefunded),
			// #2424 Phase B（D3）：DB 落实际退款净额（毛额见 breakdown）。
			CashRefundable:      models.FromYuan(math.Max(0, result.NetCash)),
			PrepaidRefunded:     0, // no prepaid-points deduction logic yet (#1636)
			RefundMethod:        "wechat_pay",
			RefundStatus:        "pending",
			OverdueChargesTotal: models.FromYuan(result.OverdueChargesTotal),
			Breakdown:           string(breakdownJSON),
			CreatedAt:           time.Now(),
			UpdatedAt:           time.Now(),
		}

		if err := tx.Create(settlement).Error; err != nil {
			return nil, fmt.Errorf("failed to create settlement: %w", err)
		}

		// Refund gift points (over cap portion) to promo_points
		if result.GiftPointsRefunded > 0 {
			// #1947 Sub-D: 按消费逆序恢复原批次（transaction = 该订单 rent 支付记录 ID）
			var refundPayRec models.OrderPaymentRecord
			if err := tx.Where("order_id = ? AND order_type = ? AND status = ?", order.ID, "rent", "paid").First(&refundPayRec).Error; err == nil && refundPayRec.ID != "" {
				if _, rerr := services.RestorePointsByTransaction(tx, order.UserID, refundPayRec.ID, models.FromYuan(result.GiftPointsRefunded)); rerr != nil {
					log.Printf("[Settlement] restore points batches failed: %v", rerr)
				}
			}
			// #1983 阶段 2：不再写 users.promo_points 快照（上方已按批次恢复）
		}
	}

	// #1746 L-04C 总账补缴分流：应付 > 已付（含免押金/优惠码少付）→
	// 不静默 clamp——生成补缴记录（pending），订单回退等待补缴，
	// settlement 保持 pending 直至补缴支付回调闭环（L-04 关键规则：
	// 补缴完成前订单不关单）。
	if result.NetCash < 0 {
		shortfallAmount := -result.NetCash
		if settlement != nil {
			settlement.RefundStatus = "pending"
		}
		// 幂等：同一订单未完成补缴不重复生成（out_trade_no 由 prepay 生成唯一）
		var shortfallCount int64
		tx.Model(&models.OrderPaymentRecord{}).
			Where("order_id = ? AND order_type = ? AND status = ?", order.ID, "payment_shortfall", "pending").
			Count(&shortfallCount)
		if shortfallCount == 0 {
			// 空 OrgID 防御（uuid 列不可为空串，参照 prepay 零 uuid 惯例）
			shortfallOrgID := order.OrgID
			if shortfallOrgID == "" {
				shortfallOrgID = "00000000-0000-0000-0000-000000000000"
			}
			shortfallRecord := models.OrderPaymentRecord{
				ID:        uuid.New().String(),
				TenantID:  order.TenantID,
				OrgID:     &shortfallOrgID,
				UserID:    order.UserID,
				OrderID:   &order.ID,
				OrderType: "payment_shortfall",
				Amount:    models.FromYuan(shortfallAmount),
				Type:      "payment",
				Status:    "pending",
				CreatedAt: time.Now(),
				UpdatedAt: time.Now(),
			}
			if err := tx.Create(&shortfallRecord).Error; err != nil {
				log.Printf("[executeRefund] failed to create shortfall record for %s: %v", order.ID, err)
			}
			// #1747 L-04C 流程 2：补缴通知（结构化 action_data，
			// MessageDetail 渲染「去补缴」按钮）。out_trade_no 在 prepay
			// 时生成并回写记录——通知携带 order_id 由前端走 prepay。
			shortfallContent := fmt.Sprintf(
				"您的订单实际费用超出已付金额，需补缴 ¥%.2f。补缴完成后订单将自动完成结算。\n%s",
				shortfallAmount,
				buildShortfallBreakdownText(order, &result),
			)
			shortfallAD := map[string]interface{}{
				"shortfall_amount": result.CashShortfallCents,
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
			adJSON, _ := json.Marshal(shortfallAD)
			notifOrgID := order.OrgID
			if notifOrgID == "" {
				notifOrgID = "00000000-0000-0000-0000-000000000000"
			}
			notif := models.Notification{
				TenantID:   order.TenantID,
				OrgID:      notifOrgID,
				UserID:     order.UserID,
				Type:       "payment_shortfall",
				Title:      "订单需补缴",
				Content:    shortfallContent,
				RefID:      order.ID,
				RefType:    "order",
				ActionType: "payment_shortfall",
				ActionData: strPtr(string(adJSON)),
				Status:     "unread",
				CreatedAt:  time.Now(),
			}
			if err := tx.Create(&notif).Error; err != nil {
				log.Printf("[executeRefund] failed to create shortfall notification for %s: %v", order.ID, err)
			}
		}
		// 补缴完成前订单不关单：completed → returning（等待补缴的
		// 统一中间态；三路径均从 returning 系触发）
		if order.Status == models.OrderStatusCompleted {
			tx.Model(&models.Order{}).Where("id = ?", order.ID).
				Update("status", models.OrderStatusReturning)
		}
	} else if result.NetCash <= 0 && settlement != nil {
		// #1743: nothing cash-refundable → the settlement is DONE. Leaving
		// "pending" kept the customer UI on 处理中 forever. (Guarded: the
		// existingFound retry path has no fresh settlement row here.)
		settlement.RefundStatus = "completed"
	}

	// Cash refund via WeChat Pay
	if result.NetCash > 0 {
		ctx := tx.Statement.Context
		if ctx == nil {
			ctx = context.Background()
		}
		rec, status, refundErr := initiateCashRefund(ctx, tx, order, models.FromYuan(result.NetCash), "租赁结算退款")
		if refundErr != nil {
			log.Printf("[executeRefund] refund failed for order %s: %v", order.ID, refundErr)
		}
		if rec == nil {
			return nil, fmt.Errorf("failed to create refund record for order %s", order.ID)
		}
		if settlement != nil {
			settlement.RefundStatus = status
		}
	}
	// 结算状态持久化（含零现金 → completed）
	if settlement != nil {
		if err := tx.Model(settlement).Update("refund_status", settlement.RefundStatus).Error; err != nil {
			return nil, fmt.Errorf("failed to update settlement status: %w", err)
		}
	}
	// 退款执行后标记押金已退（保持 #1743 旧语义）
	if err := tx.Model(&models.Order{}).Where("id = ?", order.ID).Update("deposit_refunded", true).Error; err != nil {
		return nil, fmt.Errorf("failed to mark deposit refunded: %w", err)
	}

	// Increment total spending by the CASH portion of actual rental amount
	// (C1 = R1 − A1, gift points excluded — prevents gift-point feedback
	// loops, L-06). Industry practice: growth values count real spend.
	// #1901: test coupons count the full rent in non-production.
	spendingBasis := result.CashBasis
	if couponCountsAsPaid(tx, order) || spendingBasis <= 0 {
		spendingBasis = result.RentPayable
	}
	if err := tx.Model(&models.User{}).Where("id = ?", order.UserID).Updates(map[string]interface{}{
		"total_spending": gorm.Expr("total_spending + ?", models.FromYuan(spendingBasis)),
		"updated_at":     time.Now(),
	}).Error; err != nil {
		return nil, fmt.Errorf("failed to update total spending: %w", err)
	}

	// #2282 P4c：返点按实收现金（CashBasis）、结算时点、order_id 幂等、等级取订单快照、0 现金不发。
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
								log.Printf("[executeRefund] create fission points batch failed: %v", berr)
							}
							tx.Create(&models.PointsTransaction{
								ID: uuid.New().String(), UserID: referrer.ID, TenantID: order.TenantID,
								Type: "referral", Amount: refCents, OrderID: &order.ID,
								Description: fmt.Sprintf("介绍人返赠点: 实收现金 ¥%.2f × %.2f%%", basis, policy.ReferralRatio*100),
								CreatedAt:   time.Now(),
							})
						}
					}
				}
			}
		}
	}

	// #2327 S3b/D14: 现金退款执行完毕后再收口支付分订单（complete/cancel）。
	// 只做支付分动作，不发起任何现金退款；失败不阻断现金结算（可重入补齐）。
	if err := settlePayscoreGuarantee(context.Background(), order, result.PayscoreAction); err != nil {
		log.Printf("[executeRefund] %v", err)
	}

	return &result, nil
}

func (h *UserSettlementHandler) GetSettlement(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	orderID := c.Param("id")

	var settlement models.Settlement
	if err := db.Where("order_id = ?", orderID).First(&settlement).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "结算单不存在"})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": settlement,
	})
}

func parseDate(s *string) *time.Time {
	if s == nil || *s == "" {
		return nil
	}
	// GORM scans gorm:"type:date" columns into *string as RFC3339
	// (e.g. "2026-07-01T00:00:00Z"), not bare "2006-01-02". Parse all
	// layouts used by the codebase so settlement math works on
	// DB-loaded orders (discovered by TestSettlementFlow, #1563).
	for _, layout := range []string{"2006-01-02", time.RFC3339, "2006-01-02T15:04:05"} {
		if t, err := time.Parse(layout, *s); err == nil {
			return &t
		}
	}
	return nil
}

// settlementResult holds the canonical settlement calculation for an order.
type settlementResult struct {
	RentPayable            float64
	TotalRentPaid          float64
	RemainingDeposit       float64
	DepositDeductedOverdue float64
	DamageDeducted         float64
	TotalRefund            float64
	CashRefundable         float64
	PayableShortfall       float64 // #1743: 补缴金额（totalRefund<0 时，需顾客补付）
	// #2424 Phase A：spec v2.3 分账户预览（不改旧字段语义）。
	NetCash               float64
	CashRefundableGross   float64
	PayableShortfallGross float64
	GiftPointsRefunded    float64
	OverdueChargesTotal   float64
	ActualDays            int
	// #3291：定损争议隔离（P6/§8）。DamageDeducted 收窄为「本期实际扣款的定损额」
	// （= undisputedDamage），是 buildRefundReceipt / loadShortfallPayment / 前端
	// 「损坏扣款」行的唯一来源；定损全额只在 breakdown 的 `damage_fee_cents` 暴露。
	DeductionsTotalCents      int64
	DisputedAmountCents       int64
	UndisputedDeductionsCents int64
	DisputeStatus             string
	DisputeReferenceID        string
	SettlementHold            bool
	CashBasis                 float64 // C1: cash actually paid for rent (R1 − A1), spending/rebate basis
	DiscountedRent            float64 // #1836: 段级折后租金应收（元）
	DiscountedDue             float64 // #1836: 段级折后应收（元，含物流原价）
	SegmentModel              bool    // #1836: 净额是否由段级模型判定（false=#1743 兜底）
	// #3602: 定损净缺口单一口径的结算快照（分）。PaidTotalCents 含押金与
	// 已核销补款（租金券已折入折后租金，不重复计入）；ShippingFeeCents 与
	// 结算净额使用同一 shippingFee 变量（含归还追加物流费）。
	PaidTotalCents   int64
	ShippingFeeCents int64
	// #2327 S3b/D14: 支付分收口动作（complete/cancel），空=未走支付分。
	// 现金退款与支付分担保是两条独立通道，本字段只决定支付分侧动作。
	PayscoreAction      string
	PayscoreDeductCents int64 // 超出押金的扣款额（应由支付分完结收取，≤ risk amount）
	Breakdown           map[string]interface{}

	// #3709: 分账户字段（现金分为 int64 分；乐币分为 int64 点/面值分，绝不混加）。
	CashPaidCollectedCents     int64
	PointsUsedPoints           int64
	PointsCapPoints            int64
	PointsConsumedPoints       int64
	PointsRefundPoints         int64
	PointsUsedCents            int64
	PointsConsumedCents        int64
	PointsRefundedCents        int64
	CashPaidNetCents           int64
	CashRefundableCents        int64
	CashShortfallCents         int64
	NetCashCents               int64
	NetCashDirection           string
	CashRefundableGrossCents   int64
	PayableShortfallGrossCents int64
	RentListCents              int64
	CouponDiscountCents        int64
	AfterCouponRentCents       int64
	PayableOverdueFeeCents     int64
	PayableShippingFeeCents    int64
	PayableDamageFeeCents      int64
	PayableDisputedCents       int64
	PayableTotalCents          int64
	DepositDeductionsCents     int64
}

// netCashDirection 是现金执行方向的唯一判定（enum: refund|shortfall|none）。
func netCashDirection(netCashCents int64) string {
	switch {
	case netCashCents > 0:
		return "refund"
	case netCashCents < 0:
		return "shortfall"
	default:
		return "none"
	}
}

func accountInt64(v interface{}) (int64, bool) {
	switch n := v.(type) {
	case int64:
		return n, true
	case int:
		return int64(n), true
	case int32:
		return int64(n), true
	case float64:
		return int64(math.Round(n)), true
	case models.Cents:
		return int64(n), true
	default:
		return 0, false
	}
}

func breakdownAccountInt(s map[string]interface{}, account, key string) (int64, bool) {
	if s == nil {
		return 0, false
	}
	am, ok := s[account].(map[string]interface{})
	if !ok {
		return 0, false
	}
	return accountInt64(am[key])
}

// hasAccounts reports whether s carries #3709 split-account fields (either
// struct fields or breakdown account objects from a persisted snapshot).
func (s *settlementResult) hasAccounts() bool {
	if s == nil {
		return false
	}
	for _, k := range []string{"points_account", "cash_account", "payable_account"} {
		if s.Breakdown != nil {
			if _, ok := s.Breakdown[k]; ok {
				return true
			}
		}
	}
	return s.RentListCents != 0 || s.PayableTotalCents != 0 || s.CashPaidCollectedCents != 0 ||
		s.NetCashCents != 0 || s.PointsUsedPoints != 0 || s.PointsRefundPoints != 0 ||
		s.CashRefundableCents != 0 || s.CashShortfallCents != 0 || s.AfterCouponRentCents != 0
}

func (s *settlementResult) accountField(field int64, account, key string) int64 {
	if v, ok := breakdownAccountInt(s.Breakdown, account, key); ok {
		return v
	}
	if s.hasAccounts() {
		return field
	}
	return 0
}

func (s *settlementResult) payableTotalCentsValue(order models.Order) int64 {
	if v, ok := breakdownAccountInt(s.Breakdown, "payable_account", "payable_total_cents"); ok {
		return v
	}
	if s.hasAccounts() {
		return s.PayableTotalCents
	}
	return int64(math.Round((s.RentPayable+s.DamageDeducted+s.OverdueChargesTotal)*100)) + int64(order.ShippingFee)
}

func (s *settlementResult) netCashCentsValue() int64 {
	if v, ok := breakdownAccountInt(s.Breakdown, "cash_account", "net_cash_cents"); ok {
		return v
	}
	if s.hasAccounts() {
		return s.NetCashCents
	}
	return int64(models.FromYuan(s.NetCash))
}

func (s *settlementResult) netCashDirectionValue() string {
	if v, ok := breakdownAccountInt(s.Breakdown, "cash_account", "net_cash_cents"); ok {
		return netCashDirection(v)
	}
	if s.hasAccounts() {
		if s.NetCashDirection != "" {
			return s.NetCashDirection
		}
		return netCashDirection(s.NetCashCents)
	}
	return netCashDirection(int64(models.FromYuan(s.NetCash)))
}

func (s *settlementResult) receivedCashCollectedCents() int64 {
	if v, ok := breakdownAccountInt(s.Breakdown, "cash_account", "cash_paid_collected_cents"); ok {
		return v
	}
	if s.hasAccounts() {
		return s.CashPaidCollectedCents
	}
	return 0
}

func (s *settlementResult) pointsUsedValue() int64 {
	if v, ok := breakdownAccountInt(s.Breakdown, "points_account", "used_points"); ok {
		return v
	}
	if s.hasAccounts() {
		return s.PointsUsedPoints
	}
	return 0
}

func (s *settlementResult) pointsConsumedValue() int64 {
	if v, ok := breakdownAccountInt(s.Breakdown, "points_account", "consumed_points"); ok {
		return v
	}
	if s.hasAccounts() {
		return s.PointsConsumedPoints
	}
	return 0
}

func (s *settlementResult) pointsRefundValue() int64 {
	if v, ok := breakdownAccountInt(s.Breakdown, "points_account", "refund_points"); ok {
		return v
	}
	if s.hasAccounts() {
		return s.PointsRefundPoints
	}
	return int64(math.Round(s.GiftPointsRefunded))
}

func (s *settlementResult) pointsRefundCentsValue() int64 {
	if v, ok := breakdownAccountInt(s.Breakdown, "points_account", "refund_cents"); ok {
		return v
	}
	if s.hasAccounts() {
		return s.PointsRefundedCents
	}
	return int64(models.FromYuan(s.GiftPointsRefunded))
}

func (s *settlementResult) cashRefundableValue() int64 {
	if v, ok := breakdownAccountInt(s.Breakdown, "cash_account", "cash_refundable_cents"); ok {
		return v
	}
	if s.hasAccounts() {
		return s.CashRefundableCents
	}
	if n := s.netCashCentsValue(); n > 0 {
		return n
	}
	return 0
}

func (s *settlementResult) cashShortfallValue() int64 {
	if v, ok := breakdownAccountInt(s.Breakdown, "cash_account", "cash_shortfall_cents"); ok {
		return v
	}
	if s.hasAccounts() {
		return s.CashShortfallCents
	}
	if n := s.netCashCentsValue(); n < 0 {
		return -n
	}
	return 0
}

// refundSpecInputParams 汇总 computeSettlement 已算出的中间量（金额为元，除显式标注 Cents 的字段）。
// #2424 Phase A：只做「元→分」换算与 spec §3.1 口径推导，不含任何资金动作。
type refundSpecInputParams struct {
	AfterCouponYuan     float64 // 段模型 discountedRent，或 #1743 兜底 rentPayable×couponRatio
	AfterCouponCents    *int64  // #3709: 调用方已换算好的券后租金（分），避免二次取整
	CashPaidCents       int64   // 租金+押金现金净实收（已剔除非租金 supplement 现金）
	DepositCents        int64   // order.Deposit
	ContractListCents   int64   // 合同标价合计（版本/定价快照/段 subtotal 兜底）
	GiftPointsUsedCents int64   // order.GiftPointsUsed（存储分语义）
	OtherFeeYuan        float64 // 逾期 + 定损 + 物流（无争议部分）
	SupplementPaidYuan  float64 // 已收补缴/定损款（含优惠券冲减）
	CouponRemainderYuan float64 // 未折入租金的券剩余抵扣
	PayRatio            float64
}

// deriveRefundSpecInput 按 spec v2.3 §3.1/§4 从订单中间量推导 ComputeRefundSpec 输入（分）。
// 口径（#2424 Rev.3 Phase A 步骤 1）：
//   - cash_rent_portion = max(0, cash_paid − deposit)；upfront_fees = max(0, portion − contract_list)；
//   - rent_cash_paid_net = portion − upfront_fees；deposit_collected = min(deposit, cash_paid)；
//   - fees_due = max(0, other_fee − upfront_fees − supplement_paid)，再减券剩余抵扣（不产生负数）；
//   - cash_paid_for_spec = rent_cash_paid_net + deposit_collected（保证 §4 守恒）。
func deriveRefundSpecInput(p refundSpecInputParams) (services.RefundSpecInput, error) {
	var out services.RefundSpecInput

	afterCouponCents := int64(math.Round(p.AfterCouponYuan * 100))
	if p.AfterCouponCents != nil {
		afterCouponCents = *p.AfterCouponCents
	}
	if afterCouponCents < 0 {
		afterCouponCents = 0
	}
	cashRentPortion := p.CashPaidCents - p.DepositCents
	if cashRentPortion < 0 {
		cashRentPortion = 0
	}
	contractList := p.ContractListCents
	if contractList < 0 {
		contractList = 0
	}
	// #3709: legacy/no-pricing orders have no contract list snapshot; treating
	// all cash as upfront fees would drop the rent refund/deposit basis.
	// Fall back to the cash rent portion so rent cash stays in the rent account.
	if contractList == 0 && cashRentPortion > 0 {
		contractList = cashRentPortion
	}
	upfrontFees := cashRentPortion - contractList
	if upfrontFees < 0 {
		upfrontFees = 0
	}
	rentCashPaidNet := cashRentPortion - upfrontFees

	depositCollected := p.DepositCents
	if p.CashPaidCents < depositCollected {
		depositCollected = p.CashPaidCents
	}
	if depositCollected < 0 {
		depositCollected = 0
	}

	feesDue := int64(math.Round(p.OtherFeeYuan*100)) -
		upfrontFees - int64(math.Round(p.SupplementPaidYuan*100))
	if feesDue < 0 {
		feesDue = 0
	}
	if couponRemainder := int64(math.Round(p.CouponRemainderYuan * 100)); couponRemainder > 0 {
		feesDue -= couponRemainder
		if feesDue < 0 {
			feesDue = 0
		}
	}

	pUsed, err := services.PointsFromStoredCents(p.GiftPointsUsedCents)
	if err != nil {
		return out, err
	}
	ratioNum := int64(math.Round(p.PayRatio * 1e6))
	ratioDen := int64(1e6)
	if ratioNum < 0 {
		ratioNum = 0
	}
	if ratioNum > ratioDen {
		ratioNum = ratioDen
	}

	return services.RefundSpecInput{
		RAfterCouponCents:            afterCouponCents,
		PUsedPoints:                  pUsed,
		RentCashPaidNetCents:         rentCashPaidNet,
		DepositCashCollectedNetCents: depositCollected,
		DepositHeldCents:             p.DepositCents,
		OtherFeeCents:                feesDue,
		CashPaidNetCents:             rentCashPaidNet + depositCollected,
		RatioNum:                     ratioNum,
		RatioDen:                     ratioDen,
	}, nil
}

// computeSettlement performs the tier-based rent calculation and refund math.
// It mirrors docs/cases/cases.md §2.7. Any refund-spec validation/invariant
// failure returns a zero-value result and an error (fail-closed).
func computeSettlement(order models.Order, db *gorm.DB) (settlementResult, error) {
	return computeSettlementWithDamageOverride(order, db, nil)
}

// computeSettlementWithDamageOverride (#3709) is the single calculation source.
// damageOverrideCents non-nil forces the damage deduction to the adjudicated /
// confirmed amount and treats it as non-disputed (AgreeDamage / ResolveAppeal).
func computeSettlementWithDamageOverride(order models.Order, db *gorm.DB, damageOverrideCents *int64) (settlementResult, error) {
	// #3709 D4: cash_paid_collected_cents = ledger Paid (支付期实收，不因退款回调归零);
	// 无账本回退 ledger 覆盖前的 order.CashPaid。
	cashPaidCollectedCents := int64(order.CashPaid)
	// #2281 P3 步骤2：有账本时以账本净额为准（无流水旧单保持 cash_paid fallback）。
	if l, err := LoadOrderLedger(db, order.ID); err != nil {
		log.Printf("[computeSettlement] ledger load failed for order %s: %v — falling back to order.cash_paid", order.ID, err)
	} else if l.HasLedger {
		cashPaidCollectedCents = int64(l.Paid)
		if order.CashPaid != l.Net {
			log.Printf("[Ledger] cash_paid(%d) != ledger net(%d) for order %s, using ledger", order.CashPaid, l.Net, order.ID)
		}
		order.CashPaid = l.Net
	}
	_, finalDailyRent, _ := parsePricingBreakdown(order.PricingBreakdown)
	// #1803 T2: 首期基准日租（分语义），用于首期/续费阶梯展开（Rate 赋值）。
	// final_daily_rent 为折扣后，base_daily_rent 为折扣前基准。
	baseDailyRentCents := 0.0
	if order.PricingBreakdown != nil && *order.PricingBreakdown != "" {
		var pb map[string]interface{}
		if json.Unmarshal([]byte(*order.PricingBreakdown), &pb) == nil {
			if v, ok := pb["base_daily_rent"].(float64); ok && v > 0 {
				// #1734: 统一分语义（存量元残留归一）。
				baseDailyRentCents = resolveBaseDailyRentCents(db, &order, v)
			}
			if finalDailyRent == 0 {
				// 原 fallback 逻辑：base_daily_rent 归一为分后再 /100 得元。
				if baseDailyRentCents > 0 {
					finalDailyRent = baseDailyRentCents / 100
				}
			}
		}
	}
	_, capRate, snapPayRatio := parsePointsPolicySnapshot(order.PointsPolicySnapshot)

	// #2282 P4a：有 term_versions → 覆盖天数/日均以版本为准；无版本走旧单 fallback。
	versionDays, versionTotal, hasVersions := termVersionTotals(db, order.ID)
	if hasVersions && versionTotal > 0 && versionDays > 0 {
		finalDailyRent = float64(versionTotal) / 100 / float64(versionDays)
	}

	var tierSegments []services.TierSegment
	coverDays := 0
	if order.PricingBreakdown != nil && *order.PricingBreakdown != "" {
		var pb struct {
			RentDays     int                    `json:"rent_days"`
			TierSegments []services.TierSegment `json:"tier_segments"`
		}
		if err := json.Unmarshal([]byte(*order.PricingBreakdown), &pb); err == nil {
			coverDays = pb.RentDays
			tierSegments = pb.TierSegments
			for i := range tierSegments {
				tierSegments[i].Rate /= 100
				tierSegments[i].Subtotal /= 100
			}
		}
	}
	if hasVersions {
		coverDays = versionDays
		versions, _ := LoadTermVersions(db, order.ID)
		var vSegs []services.TierSegment
		segOK := len(versions) > 0
		for _, v := range versions {
			var segs []services.TierSegment
			if strings.TrimSpace(v.TierSegments) == "" || v.TierSegments == "[]" ||
				json.Unmarshal([]byte(v.TierSegments), &segs) != nil || len(segs) == 0 {
				segOK = false
				break
			}
			for i := range segs {
				segs[i].Rate /= 100
				segs[i].Subtotal /= 100
			}
			vSegs = append(vSegs, segs...)
		}
		if segOK {
			// P4a：结算按版本区间求和（档位/折扣取各版本快照）
			tierSegments = vSegs
		}
	}

	// Overdue fee for staged settlement: collected once at return inspection
	// (#1493) and persisted on the DamageReport (#1708; legacy pre-migration
	// data no longer exists). Legacy per-day overdue_charges
	// are ignored (daily deduction removed, #1492).
	var reportOverdue models.DamageReport
	if err := db.Where("lease_id = ?", order.ID).Order("created_at desc").First(&reportOverdue).Error; err != nil {
		reportOverdue = models.DamageReport{}
	}
	overdueFee := reportOverdue.OverdueFee.ToYuan()
	if overdueFee < 0 {
		overdueFee = 0
	}

	startDate := parseDate(order.StartDate)

	rentPayable := 0.0
	actualDays := 0

	// Derive actual lease period: returned_at for returned/completed orders,
	// end_date otherwise. Start from delivered_at (实际收货) when available so
	// 当天收货当天归还 (北京同日, 不足 24h) 计 1 天而非自然日 2 天 (#1665 口径).
	// #1852 B1: 归还后全部未结算态（含定损回应中/申诉中/押金退款中）租期均已定格
	// ——ReturnedAt/DeliveredAt 生效；此前缺失导致回退 end_date（可能含历史错值）
	// 使 actualDays 虚增 → 段模型拒绝 → #1743 fallback 大额错账（16fdfb81 实证）。
	leaseEnded := order.Status == "returned" || order.Status == "completed" ||
		order.Status == "returning" || order.Status == "pending_damage_response" ||
		order.Status == "damage_appealing" || order.Status == "deposit_refunding"
	actualLeaseEnd := parseDate(order.EndDate)
	if order.ReturnedAt != nil && leaseEnded {
		rt := *order.ReturnedAt
		actualLeaseEnd = &rt
	}
	// #1918: 未归还订单与下单定价口径对齐 —— 下单租金用 CalculateDays（含尾，
	// start..end 自然日数），结算 actualDays 用 CalculateLeaseDays（不含尾，
	// #1738 P3 ceil-hours/24）。未归还时 actualLeaseEnd 取 end_date+1 天使
	// 两口径等价（start 09-15、end 09-17 → 下单 3 天，结算亦 3 天而非 2 天）。
	if !leaseEnded && actualLeaseEnd != nil {
		notEndedEnd := actualLeaseEnd.AddDate(0, 0, 1)
		actualLeaseEnd = &notEndedEnd
	}
	actualLeaseStart := startDate
	if order.DeliveredAt != nil && leaseEnded {
		actualLeaseStart = order.DeliveredAt
	}
	if actualLeaseStart != nil && actualLeaseEnd != nil {
		// #1738 P3: single lease-day rule (ceil hours/24, min 1) shared with
		// order detail and damage refund previews.
		actualDays = services.CalculateLeaseDays(*actualLeaseStart, *actualLeaseEnd)
	}
	if actualDays < 1 {
		actualDays = 1
	}

	// #1997 Bug② 兜底加固：pricing_breakdown.tier_segments 未随续期扩展
	// （存量快照/续期写入前的数据）时，Σsegment.Days < rent_days(coverDays)，
	// 而下方 #1743 兜底按 Σsegments 计费 → 少计续期天数 → 续期费被整笔退回。
	// 以 rent_days 为权威覆盖天数补齐尾部段（沿用末段费率），确保已消费天数
	// 据实计费。段级模型（#1836）正常时不走此路径。
	if coverDays > 0 && len(tierSegments) > 0 {
		covered := 0
		for _, seg := range tierSegments {
			covered += seg.Days
		}
		if covered < coverDays {
			last := tierSegments[len(tierSegments)-1]
			gap := coverDays - covered
			tierSegments = append(tierSegments, services.TierSegment{
				Tier:     last.Tier,
				Days:     gap,
				Rate:     last.Rate,
				Discount: last.Discount,
				Subtotal: last.Rate * last.Discount * float64(gap),
			})
		}
	}

	if len(tierSegments) > 0 {
		cursor := 1
		for _, seg := range tierSegments {
			if cursor > actualDays {
				break
			}
			segEnd := cursor + seg.Days - 1
			// Cap segment days at actual lease days
			effectiveSegDays := seg.Days
			if cursor+effectiveSegDays-1 > actualDays {
				effectiveSegDays = actualDays - cursor + 1
			}
			if effectiveSegDays > 0 {
				rentPayable += float64(effectiveSegDays) * seg.Rate * seg.Discount
			}
			cursor = segEnd + 1
		}
	} else {
		if startDate != nil && actualLeaseEnd != nil {
			rentPayable = finalDailyRent * float64(actualDays)
		}
	}
	rentPayable = math.Round(rentPayable*100) / 100

	// #1855/#3551：定损/补缴类支付记录（含优惠码减扣）冲减应付；其现金部分已计入
	// orders.cash_paid，必须从租金实收中剔除（否则定损/补款到账被当作租金实收
	// 误退，#3551 Rev 2）。supplementPaid 计入 paidTotal 冲减应付；
	// supplementCashPaid 仅现金部分（不含 coupon），供租金实收与 spec 现金入参剔除。
	var supplementPaid float64
	var supplementCashPaid models.Cents
	var supplementRecs []models.OrderPaymentRecord
	db.Where("order_id = ? AND status IN (?) AND order_type IN (?, ?)",
		order.ID, []string{"paid", "waived"},
		"damage", "payment_shortfall").
		Select("amount, coupon_discount").Find(&supplementRecs)
	for _, sr := range supplementRecs {
		supplementPaid += sr.Amount.ToYuan() + sr.CouponDiscount.ToYuan()
		supplementCashPaid += sr.Amount
	}
	// #1621/#1721：快递费只从押金扣除（totalDepositDeducted 含 shippingFee），
	// 已付租金侧不再扣减——此前双扣导致有快递费订单少退快递费金额。
	rentConsideration := order.CashPaid + order.PrepaidPointsUsed + order.GiftPointsUsed - order.Deposit - supplementCashPaid
	if rentConsideration < 0 {
		rentConsideration = 0
	}
	totalRentPaid := rentConsideration.ToYuan()
	// #1743: the snapshot fallback must only apply to orders with NO payment
	// data at all (legacy/never-paid). A coupon-waived order (T2 wrote
	// cash_paid=0 or cash_paid==deposit-only) is a real paid state — it must
	// NOT be re-priced from the snapshot.
	if totalRentPaid == 0 && order.CashPaid == 0 && order.GiftPointsUsed == 0 && order.PrepaidPointsUsed == 0 &&
		order.PricingBreakdown != nil && *order.PricingBreakdown != "" {
		var paidCount int64
		db.Model(&models.OrderPaymentRecord{}).
			Where("order_id = ? AND status = ? AND type = ?", order.ID, "paid", "payment").
			Count(&paidCount)
		if paidCount == 0 {
			var pb map[string]interface{}
			if json.Unmarshal([]byte(*order.PricingBreakdown), &pb) == nil {
				if v, ok := pb["total_amount"].(float64); ok {
					totalRentPaid = v / 100
				}
			}
		}
	}

	var damageDeducted float64
	var report models.DamageReport
	if err := db.Where("lease_id = ?", order.ID).First(&report).Error; err == nil {
		// #1852 B2（产品拍板）：赔偿金额按状态取源——
		//   pending_damage_response / damage_appealing：预扣 DamageAmount
		//     （顾客未回应/申诉中，直观展示「若答应需补缴多少」，对应行前端标注等待回应中/申诉中）
		//   deposit_refunding 及之后（agreed）：DepositDeducted（appeal 裁决后落库的最终值）
		if order.Status == "pending_damage_response" || order.Status == "damage_appealing" {
			if report.DamageAmount != nil {
				damageDeducted = report.DamageAmount.ToYuan()
			}
		} else {
			damageDeducted = report.DepositDeducted.ToYuan()
		}
	}
	if damageOverrideCents != nil {
		if *damageOverrideCents < 0 {
			return settlementResult{}, fmt.Errorf("compute settlement order %s: %w: negative damage override %d",
				order.ID, services.ErrSettlementInvalidInput, *damageOverrideCents)
		}
		damageDeducted = float64(*damageOverrideCents) / 100
	}
	if damageDeducted < 0 {
		damageDeducted = 0
	}

	// #3291：P6/§8 争议金额隔离——申诉中的定损金额挂起，不进入本期扣款与退款。
	// 判定依据是 appeals 行（不是 order.status）：pending_damage_response 且无申诉
	// 的订单仍按全额扣款（#1852 B2 口径不变，R5 负例守护）。
	dispute := orderDispute{}
	disputeStatus := ""
	disputeRef := ""
	disputedYuan := 0.0
	if damageOverrideCents == nil {
		var disputeErr error
		dispute, disputeErr = loadOrderDispute(db, order.ID)
		if disputeErr != nil {
			// fail-closed（D-4）：查询失败按「定损全额挂起」，绝不当作无争议放行。
			log.Printf("[computeSettlement] #3291 dispute lookup failed for order %s: %v — holding full damage fee", order.ID, disputeErr)
			dispute = orderDispute{Status: services.DisputeStatusLookupError, DisputedCents: int64(math.Round(damageDeducted * 100))}
		}
		if dispute.Pending() {
			disputeStatus = dispute.Status
			disputeRef = dispute.AppealID
			disputedYuan = float64(dispute.DisputedCents) / 100
			if disputedYuan > damageDeducted {
				// 多条申诉求和后的封顶：争议额不可能超过定损全额。
				disputedYuan = damageDeducted
			}
		}
	}
	undisputedCents, splitErr := services.SplitDisputedDeductions(
		int64(math.Round(damageDeducted*100)), int64(math.Round(disputedYuan*100)))
	if splitErr != nil {
		// 上面已 cap，理论上不可达；仍显式处理（退回全额挂起），禁止静默。
		log.Printf("[computeSettlement] #3291 dispute split failed for order %s: %v — holding full damage fee", order.ID, splitErr)
		disputedYuan = damageDeducted
		undisputedCents = 0
	}
	// #3291 B4：挂起由「争议状态非空」推导，而不是「争议金额 > 0」。定损金额为
	// NULL/0 时 disputedYuan 为 0，但申诉仍待裁决，执行侧 holdForDispute 同样拒绝
	// ——预览与执行必须同口径，不能出现 settlement_hold=false 却 409 的矛盾。
	settlementHold := dispute.Pending()
	disputedCents := int64(math.Round(disputedYuan * 100))
	// 扣款侧统一使用「本期实际扣款的定损额」（元）。
	undisputedDamage := float64(undisputedCents) / 100

	// Deposit deduction: overdue fee (charged once at return, #1493) +
	// damage deduction + logistics fee (filled by staff at SHIPPING page,
	// #1541/#1621 — design moved fee entry to dispatch, not inspection) +
	// additional shipping fee (filled at return inspection, #1801, read from
	// the latest damage report — same source as overdue_fee, #1801 M2).
	// All come off the deposit; remainder participates in the refund.
	shippingFee := order.ShippingFee.ToYuan() + reportOverdue.AdditionalShippingFee.ToYuan()
	if shippingFee < 0 {
		shippingFee = 0
	}
	// #3291：只扣「未争议」部分；争议金额挂起（不进本期扣款/退款）。
	totalDepositDeducted := overdueFee + undisputedDamage + shippingFee
	remainingDeposit := order.Deposit.ToYuan() - totalDepositDeducted
	if remainingDeposit < 0 {
		remainingDeposit = 0
	}

	// ===== #1836 段级折后结算模型（全面替换 #1743 整单 r 模型）=====
	// 口径（用户/业务确认 2026-09-07）：
	//   - 优惠码可多次使用；每笔支付（合同 + 各次续费）按序覆盖租期段
	//   - 段原价 = 定价展开 subtotal（base_daily_rent × discount × days）
	//   - 段折后日租 = 段实付 × used/Days（段内均匀）；物流/逾期/定损不打折
	//   - 守恒：净额 = (折后租金应收 + 逾期 + 定损 + 物流全价) − (租金实付 + 押金)
	//     正 → 顾客补缴；负 → 应退（押金剩余 + 多付租金；路径 A 整单抵用）
	//   - 无码订单数学等价原模型（段折扣=1）；段数据畸形（缺 days/超付）时
	//     回退 #1743 原计算兜底（log 告警，不静默产出错误金额）。
	// ---- 前置：续费支付记录 / 首期天数 / 合同实付 / 定价策略 ----
	var renewalRecs []renewalRec
	if err := db.Model(&models.OrderPaymentRecord{}).
		Select("amount, days, status, coupon_discount").
		Where("order_id = ? AND order_type = ? AND type = ? AND status = ?", order.ID, "renewal", "payment", "paid").
		Order("created_at ASC").Scan(&renewalRecs).Error; err != nil {
		log.Printf("[computeSettlement] failed to load renewal records for order %s: %v", order.ID, err)
	}
	// #2424 Rev.6 D8：券权威 = 逐笔支付流水的 coupon_discount。
	var contractCouponCents int64
	if err := db.Model(&models.OrderPaymentRecord{}).
		Where("order_id = ? AND order_type = ? AND type = ? AND status IN ?",
			order.ID, "rent", "payment", []string{"paid", "waived"}).
		Select("COALESCE(SUM(coupon_discount), 0)").Row().Scan(&contractCouponCents); err != nil {
		log.Printf("[computeSettlement] failed to load contract coupon for order %s: %v", order.ID, err)
		contractCouponCents = 0
	}
	initialDays := order.LeaseTerm
	if initialDays <= 0 {
		initialDays = coverDays
	}
	renewalTotal := float64(0)
	for _, r := range renewalRecs {
		renewalTotal += r.Amount.ToYuan()
	}
	contractRent := totalRentPaid - renewalTotal
	if contractRent < 0 {
		contractRent = 0
	}
	var pricingTiers []services.PricingTierConfig
	if order.PricingBreakdown != nil && *order.PricingBreakdown != "" {
		var pb services.PricingBreakdown
		if json.Unmarshal([]byte(*order.PricingBreakdown), &pb) == nil {
			pricingTiers = pb.PricingTiers
		}
	}
	// ---- 段级净额 ----
	paidTotal := totalRentPaid + order.Deposit.ToYuan() // 实付总额（含押金）
	// #1855: 定损/补缴类支付记录（含优惠码减扣）冲减应付——此前 waived 记录
	// Amount=0 + CouponDiscount 不计入 paidTotal，结算重算时该笔优惠被视为「未收」，
	// 导致 damage 应付被重复追缴（16fdfb81 死循环根因）。
	paidTotal += supplementPaid
	useDiscounted := false
	discountedRent := 0.0
	discountedDue := 0.0
	var segmentUsage []int
	couponRemainderYuan := 0.0 // #1902: 优惠码未折入段折扣的剩余抵扣额（元）
	// #2424 Rev.6 D7：usedCoupon = Σ Usage[i]/Days[i] × segmentCoupon[i]（元）。
	usedCouponYuan := 0.0
	// 合同初始覆盖天数（#1838 二次修正 + #1837 共用）：orders.lease_term 为【月】语义
	// （days/30，日租单=0），不可作为段模型输入。权威反推：pricing_breakdown.
	// rent_days 被续费累加为"全部覆盖天数"（renewal.go）→ 合同初始天数 =
	// rent_days − Σ续费 days（续费 payment.days T1 落库，逐笔事实）。
	// 29846d18: 3−1−1=1；1bf456df: 2−1=1。反推 ≤0 或续费缺 days →
	// 段模型不可用 → #1743 兜底（log）。
	contractDays := 0
	if hasVersions {
		versions, _ := LoadTermVersions(db, order.ID)
		if len(versions) > 0 {
			contractDays = versions[0].Days
		}
	}
	if contractDays == 0 && order.PricingBreakdown != nil && *order.PricingBreakdown != "" {
		var pb services.PricingBreakdown
		if json.Unmarshal([]byte(*order.PricingBreakdown), &pb) == nil && pb.RentDays > 0 {
			renewalDays := 0
			renewalDaysOK := true
			for _, r := range renewalRecs {
				if r.Days == nil || *r.Days <= 0 {
					renewalDaysOK = false
					break
				}
				renewalDays += *r.Days
			}
			if renewalDaysOK {
				contractDays = pb.RentDays - renewalDays
			}
		}
	}
	if contractDays > 0 {
		var segs []PaidSegment
		var paidTotalCents int64
		segs, paidTotalCents, segErr := makePaidSegments(contractDays, pricingTiers, baseDailyRentCents,
			contractRent, contractCouponCents, renewalRecs, int64(order.CouponDiscount))
		if segErr == nil {
			if ds, dsErr := computeDiscountedSettlement(actualDays, segs, int64(math.Round(shippingFee*100)), paidTotalCents); dsErr == nil {
				useDiscounted = true
				discountedRent = float64(ds.DiscountedRent) / 100
				discountedDue = float64(ds.DiscountedDue) / 100
				segmentUsage = ds.Usage
				usedCouponCents := int64(0)
				for i := range segs {
					if ds.Usage[i] > 0 && segs[i].Days > 0 {
						usedCouponCents += int64(math.Round(float64(segs[i].CouponDiscountCents) *
							float64(ds.Usage[i]) / float64(segs[i].Days)))
					}
				}
				usedCouponYuan = float64(usedCouponCents) / 100
				// #1902: 段折扣率只承载了优惠码中「折入租金」的部分；押金/物流等
				// 非租金抵扣额不在段模型内 → 未折入部分继续抵扣净额补缴，
				// 余额不产生退款（OREZ 整单免 → 不退也不补，#1743 第四轮口径）。
				couponAppliedToRentCents := int64(0)
				for _, seg := range segs {
					couponAppliedToRentCents += int64(math.Round(float64(seg.OriginalDaily) * float64(seg.Days) * (1 - seg.Rate)))
				}
				couponRemainder := (order.CouponDiscount.ToYuan()*100 - float64(couponAppliedToRentCents)) / 100
				if couponRemainder > 0 {
					couponRemainderYuan = couponRemainder
				}
			} else {
				log.Printf("[computeSettlement] segment model rejected order %s: %v — falling back to #1743", order.ID, dsErr)
			}
		} else {
			log.Printf("[computeSettlement] segment build failed for order %s: %v — falling back to #1743", order.ID, segErr)
		}
	} else {
		log.Printf("[computeSettlement] order %s contract days unresolvable (lease_term=%d, rent_days-derived=%d) — segment model skipped, falling back to #1743", order.ID, order.LeaseTerm, contractDays)
	}

	couponRatioForSpec := 1.0
	if !useDiscounted {
		// #1743 兜底（历史数据不具备段条件时）：整单比例 r。
		originalTotal := paidTotal + order.CouponDiscount.ToYuan()
		couponRatio := 1.0
		if originalTotal > 0 {
			couponRatio = paidTotal / originalTotal
		}
		couponRatioForSpec = couponRatio
	}

	// Early-return rebate: rent paid for days not actually used.
	earlyReturnRebate := totalRentPaid - rentPayable
	if earlyReturnRebate < 0 {
		earlyReturnRebate = 0
	}

	// #2424 Phase B：spec v2.3 是唯一成功路径（任何校验/守恒失败 fail-closed）。
	payRatio := snapPayRatio
	levelID := 0
	if order.UserID != "" {
		var u models.User
		if err := db.Select("membership_level_id").Where("id = ?", order.UserID).First(&u).Error; err == nil && u.MembershipLevelID != nil {
			levelID = *u.MembershipLevelID
		}
	}
	if payRatio <= 0 {
		if policy := services.GetGiftPolicyByLevel(db, levelID); policy != nil {
			payRatio = policy.PayRatio
		}
	}
	if payRatio <= 0 {
		// legacy fallback: cap_rate (percent) → ratio
		payRatio = capRate / 100
	}
	if payRatio <= 0 {
		payRatio = 0.3
	}
	contractListCents := int64(0)
	if hasVersions && versionTotal > 0 {
		contractListCents = int64(versionTotal)
	} else {
		segSubtotalCents := 0.0
		for _, ts := range tierSegments {
			segSubtotalCents += ts.Subtotal * 100
		}
		contractListCents = int64(math.Round(segSubtotalCents))
		if contractListCents == 0 && order.PricingBreakdown != nil && *order.PricingBreakdown != "" {
			var pb map[string]interface{}
			if json.Unmarshal([]byte(*order.PricingBreakdown), &pb) == nil {
				if v, ok := pb["total_amount"].(float64); ok {
					contractListCents = int64(math.Round(v))
				}
			}
		}
	}
	// #2424 Rev.6 D7：R_after_coupon = 标价租金 − usedCoupon。
	// usedCoupon 由逐笔支付流水的券额按 PaidSegment.Usage 分配到实际使用段；
	// discountedRent / couponAppliedToRent 同时含乐币，禁止作为券额（会与 p_used 双重抵扣）。
	// 校验：#2339 fixture（R1=2800、现金 2000、乐币 1000、押金 500）→ net ¥40；
	// SegmentScenarios 场景1（券 35.64/笔、实租 1 天）→ R_after 36 分。
	afterCouponYuan := rentPayable - usedCouponYuan
	if !useDiscounted {
		afterCouponYuan = rentPayable * couponRatioForSpec
	}
	if afterCouponYuan < 0 {
		afterCouponYuan = 0
	}
	// #1728 P3：breakdown JSONB 金额存分（元 ×100）；比例（pay_ratio）保持小数。
	c := func(v float64) int64 { return int64(math.Round(v * 100)) }
	afterCouponCents := c(afterCouponYuan)
	netCashPaid := order.CashPaid - supplementCashPaid
	if netCashPaid < 0 {
		netCashPaid = 0
	}
	specInput, err := deriveRefundSpecInput(refundSpecInputParams{
		AfterCouponYuan:     afterCouponYuan,
		AfterCouponCents:    &afterCouponCents,
		CashPaidCents:       int64(netCashPaid),
		DepositCents:        int64(order.Deposit),
		ContractListCents:   contractListCents,
		GiftPointsUsedCents: int64(order.GiftPointsUsed),
		OtherFeeYuan:        overdueFee + undisputedDamage + shippingFee,
		SupplementPaidYuan:  supplementPaid,
		CouponRemainderYuan: couponRemainderYuan,
		PayRatio:            payRatio,
	})
	if err != nil {
		return settlementResult{}, fmt.Errorf("compute settlement order %s: %w", order.ID, err)
	}
	spec, err := services.ComputeRefundSpec(specInput)
	if err != nil {
		return settlementResult{}, fmt.Errorf("compute settlement order %s: %w", order.ID, err)
	}
	netCash := float64(spec.NetCashCents) / 100
	cashRefundable := float64(spec.CashRefundableCents) / 100
	cashRefundableGross := cashRefundable
	payableShortfall := float64(spec.PayableShortfallCents) / 100
	payableShortfallGross := payableShortfall
	// #2424 Phase B（D1/D2）：对外字段切换为 spec 语义——
	// CashRefundable/PayableShortfall 为毛额，TotalRefund = 乐币面值 + 现金毛额，
	// RemainingDeposit 用 spec 押金退额；执行侧只认 NetCash。
	giftPointsRefunded := float64(spec.PRefundPoints)
	totalRefund := (float64(spec.PRefundPoints)*100 + float64(spec.CashRefundableCents)) / 100
	remainingDeposit = float64(spec.DepositRefundCents) / 100

	// #3709 分账户（唯一来源 = ComputeRefundSpec 结果）。
	pointsUsedCents := services.StoredCentsFromPoints(spec.PUsedPoints)
	pointsConsumedCents := services.StoredCentsFromPoints(spec.PConsumedPoints)
	pointsRefundedCents := services.StoredCentsFromPoints(spec.PRefundPoints)
	cashRefundableExecCents := int64(0)
	if spec.NetCashCents > 0 {
		cashRefundableExecCents = spec.NetCashCents
	}
	cashShortfallExecCents := int64(0)
	if spec.NetCashCents < 0 {
		cashShortfallExecCents = -spec.NetCashCents
	}
	netCashDir := netCashDirection(spec.NetCashCents)
	rentListCents := c(rentPayable)
	couponDiscountCents := rentListCents - afterCouponCents
	if couponDiscountCents < 0 {
		couponDiscountCents = 0
	}
	overdueCents := c(overdueFee)
	shippingCents := c(shippingFee)
	damageFeeCents := c(undisputedDamage)
	payableTotalCents := afterCouponCents + overdueCents + shippingCents + damageFeeCents
	pointsAccount := map[string]interface{}{
		"used_points":     spec.PUsedPoints,
		"cap_points":      spec.PCapPoints,
		"consumed_points": spec.PConsumedPoints,
		"refund_points":   spec.PRefundPoints,
		"used_cents":      pointsUsedCents,
		"consumed_cents":  pointsConsumedCents,
		"refund_cents":    pointsRefundedCents,
	}
	cashAccount := map[string]interface{}{
		"cash_paid_collected_cents":     cashPaidCollectedCents,
		"cash_paid_net_cents":           specInput.CashPaidNetCents,
		"cash_refundable_cents":         cashRefundableExecCents,
		"cash_shortfall_cents":          cashShortfallExecCents,
		"net_cash_cents":                spec.NetCashCents,
		"net_cash_direction":            netCashDir,
		"cash_refundable_gross_cents":   spec.CashRefundableCents,
		"payable_shortfall_gross_cents": spec.PayableShortfallCents,
	}
	payableAccount := map[string]interface{}{
		"rent_list_cents":         rentListCents,
		"coupon_discount_cents":   couponDiscountCents,
		"rent_after_coupon_cents": afterCouponCents,
		"overdue_fee_cents":       overdueCents,
		"shipping_fee_cents":      shippingCents,
		"damage_fee_cents":        damageFeeCents,
		"disputed_amount_cents":   disputedCents,
		"payable_total_cents":     payableTotalCents,
	}
	tierSegsCents := make([]map[string]interface{}, 0, len(tierSegments))
	for _, ts := range tierSegments {
		tierSegsCents = append(tierSegsCents, map[string]interface{}{
			"tier": ts.Tier, "days": ts.Days,
			"rate": c(ts.Rate), "discount": ts.Discount, "subtotal": c(ts.Subtotal),
		})
	}
	// #1764: fee_items — per-item directionized amounts (cents).
	// Each amount = (paid / creditable) − (payable) for that item:
	//   positive → refund (待退), negative → pay (待补缴), zero → hidden.
	// Total direction matches the aggregate refund/shortfall judgement (#1745
	// L-04C): driven by totalRefund vs payableShortfall above.
	feeItem := func(item string, v float64) map[string]interface{} {
		direction := "pay"
		if v > 0 {
			direction = "refund"
		}
		return map[string]interface{}{"item": item, "direction": direction, "amount": c(v)}
	}
	// Rent: paid rent minus payable rent. Deposit: deposit minus
	// deductions (overdue + damage only — shipping is a separate line item,
	// not deducted from deposit). #1784
	// #1836: rent 项用段级折后差（租金实付 − 段级折后应收），
	// 其余项为应收方向（负）或押金退回（正）；方向与净额语义一致。
	rentFee := totalRentPaid - rentPayable
	if useDiscounted {
		rentFee = totalRentPaid - discountedRent
	}
	feeItems := []map[string]interface{}{
		feeItem("rent", rentFee),
		feeItem("deposit", order.Deposit.ToYuan()-(overdueFee+undisputedDamage)),
		feeItem("shipping_fee", -shippingFee),
		feeItem("overdue_fee", -overdueFee),
		feeItem("damage", -undisputedDamage),
	}

	// #1803 T2: 三段统一费用明细（实付段/应付段/净额段）——单一数据源。
	// （renewalRecs/initialDays/contractRent/pricingTiers 已在上方段级块前置计算。）

	// 实付段：合同租金（含阶梯）+ 押金 + 各次续费（含阶梯）+ 合计实付。
	// ComputeTierSegments 只产出 Tier/Days/Discount——Rate 需按基准日租赋值，
	// Subtotal = Rate × Discount × Days（与 applyRenewalSideEffects 同口径）。
	segmentToMap := func(seg services.TierSegment) map[string]interface{} {
		subtotal := baseDailyRentCents * seg.Discount * float64(seg.Days)
		return map[string]interface{}{
			"tier": seg.Tier, "rate": int64(math.Round(baseDailyRentCents)),
			"days": seg.Days, "subtotal": int64(math.Round(subtotal)),
		}
	}
	contractTiers := make([]map[string]interface{}, 0, 4)
	contractTierDays := initialDays
	if contractDays > 0 {
		contractTierDays = contractDays
	}
	for _, seg := range services.ComputeTierSegments(contractTierDays, pricingTiers) {
		contractTiers = append(contractTiers, segmentToMap(seg))
	}
	contractTierSubtotal := int64(0)
	for _, t := range contractTiers {
		contractTierSubtotal += t["subtotal"].(int64)
	}
	contractDiscount := contractTierSubtotal - c(contractRent)
	contractRentBlock := map[string]interface{}{
		"amount": c(contractRent),
		"date":   order.CreatedAt.In(time.Local).Format("2006-01-02"), // #1857: 业务时区折算（北京凌晨下单差一天）
		"tiers":  contractTiers,
	}
	if contractDiscount > 0 {
		contractRentBlock["discount_amount"] = contractDiscount
	}
	paidBlock := map[string]interface{}{
		"contract_rent": contractRentBlock,
		"deposit": map[string]interface{}{
			"amount": int64(order.Deposit),
		},
		"renewals": []map[string]interface{}{},
	}
	renewalBlocks := []map[string]interface{}{}
	renewalAmountSum := float64(0)
	// #1837 R2: renewal 阶梯 offset 必须与合同段（contractTierDays/contractDays）
	// 续接——真实续费发生在合同覆盖之后，展开起点 = contractDays；此前从
	// initialDays（lease_term 月语义或 coverDays=总覆盖天数）起步会在合同段与
	// 续费段之间留下空洞，续费整段落入更高折扣 tier，与段模型 makePaidSegments
	// （offset 从 contractDays 起）错位 → 无码续费可能产生伪 discount_amount。
	// contractDays 不可反推（segment_model=false）时维持 legacy initialDays 起点。
	renewalOffset := initialDays
	if contractDays > 0 {
		renewalOffset = contractDays
	}
	for _, r := range renewalRecs {
		var tiers []map[string]interface{}
		if r.Days != nil && *r.Days > 0 {
			for _, seg := range services.ComputeTierSegmentsFromOffset(renewalOffset, *r.Days, pricingTiers) {
				tiers = append(tiers, segmentToMap(seg))
			}
			renewalOffset += *r.Days
		}
		block := map[string]interface{}{
			"amount": int64(r.Amount),
			"days":   r.Days,
			"tiers":  tiers,
		}
		if len(tiers) > 0 {
			renewalTierSubtotal := int64(0)
			for _, t := range tiers {
				renewalTierSubtotal += t["subtotal"].(int64)
			}
			renewalDiscount := renewalTierSubtotal - int64(r.Amount)
			if renewalDiscount > 0 {
				block["discount_amount"] = renewalDiscount
			}
		}
		renewalBlocks = append(renewalBlocks, block)
		renewalAmountSum += r.Amount.ToYuan()
	}
	paidBlock["renewals"] = renewalBlocks
	paidSubtotal := contractRent + order.Deposit.ToYuan() + renewalAmountSum
	paidBlock["subtotal"] = c(paidSubtotal)

	// 应付段：实际租金（含阶梯）+ 逾期费 + 物流费 + 实际应付。
	// #1850: tiers 按 actualDays 截断（与 rentPayable L782-798 同 cursor 口径）——
	// 提前归还时 amount 已按实际租期计算，tiers 若全租期展开会与 amount 矛盾
	// （16fdfb81: amount=¥36/1天 vs Σtiers=¥72/2天）。截断后 Σtiers==amount 逐分一致。
	payableTiers := make([]map[string]interface{}, 0, len(tierSegments))
	cursor := 1
	for _, ts := range tierSegments {
		if cursor > actualDays {
			break
		}
		effectiveDays := ts.Days
		if cursor+effectiveDays-1 > actualDays {
			effectiveDays = actualDays - cursor + 1
		}
		if effectiveDays > 0 {
			payableTiers = append(payableTiers, map[string]interface{}{
				"tier": ts.Tier, "rate": c(ts.Rate), "days": effectiveDays,
				"subtotal": c(float64(effectiveDays) * ts.Rate * ts.Discount),
			})
		}
		cursor += ts.Days
	}
	payableBlock := map[string]interface{}{
		"actual_rent": map[string]interface{}{
			"amount": c(rentPayable), "days": actualDays, "tiers": payableTiers,
		},
		"overdue_fee": map[string]interface{}{
			"amount": c(overdueFee), "days": reportOverdue.OverdueDays,
		},
		"shipping_fee": map[string]interface{}{
			"amount": c(shippingFee),
		},
		// #3709: 损坏赔偿行（未争议/已裁决部分；争议金额按 #3291 隔离，不入本行）。
		"damage_fee": map[string]interface{}{
			"amount": damageFeeCents,
		},
		"subtotal": payableTotalCents,
	}
	if couponDiscountCents > 0 {
		payableBlock["discount_amount"] = couponDiscountCents
	}

	// #1803 T2: settled = 非进行中状态（与 fee_summary 的 unsettled 集合互补）。
	unsettledStatus := map[string]bool{
		models.OrderStatusReturning:             true,
		models.OrderStatusPendingDamageResponse: true,
		models.OrderStatusDamageAppealing:       true,
		models.OrderStatusDepositRefunding:      true,
	}

	// 净额段：方向/金额唯一由 net_cash 执行口径决定（refund|shortfall|none）。
	netAmountCents := spec.NetCashCents
	if netAmountCents < 0 {
		netAmountCents = -netAmountCents
	}
	netBlock := map[string]interface{}{
		"direction": netCashDir,
		"amount":    netAmountCents,
		"items":     feeItems,
	}

	breakdown := map[string]interface{}{
		"original_total":            int64(order.CashPaid + order.PrepaidPointsUsed + order.GiftPointsUsed),
		"total_rent_paid":           c(totalRentPaid),
		"deposit":                   int64(order.Deposit),
		"deposit_deducted_overdue":  c(overdueFee),
		"deposit_deducted_damage":   c(undisputedDamage),
		"deposit_deducted_shipping": c(shippingFee),
		"remaining_deposit":         c(remainingDeposit),
		"damage_deducted":           c(undisputedDamage), // #3291：实际扣款的定损额（争议部分不入）
		// #3291：争议隔离对外字段（P6/§8）。damage_fee_cents 是定损全额（信息展示），
		// deductions_total_cents 是全额合计，undisputed_deductions_cents 是本期实际扣款。
		"damage_fee_cents":            c(damageDeducted),
		"deductions_total_cents":      c(overdueFee + damageDeducted + shippingFee),
		"disputed_amount_cents":       disputedCents,
		"undisputed_deductions_cents": c(overdueFee + undisputedDamage + shippingFee),
		"dispute_status":              disputeStatus,
		"dispute_reference_id":        disputeRef,
		"settlement_hold":             settlementHold,
		"settlement_hold_reason":      settlementHoldReason(settlementHold, disputeStatus),
		"overdue_fee":                 c(overdueFee),
		"overdue_days":                reportOverdue.OverdueDays,
		"cover_days":                  coverDays, // #1743: C = ΣC0..Cn 总覆盖天数（P=Period(C) 的输入）
		"early_return_rebate":         c(earlyReturnRebate),
		"rent_payable":                c(rentPayable),
		"actual_rent_amount":          c(rentPayable), // backward-compatible alias
		"actual_rent_days":            actualDays,
		"final_daily_rent":            c(finalDailyRent),
		"total_refund":                c(totalRefund),
		"cash_refundable":             c(cashRefundable),
		"payable_shortfall":           c(payableShortfall), // #1743: 补缴金额（应付 > 已付）
		"gift_points_used":            int64(order.GiftPointsUsed),
		"gift_cap":                    int64(spec.PCapPoints),
		"gift_points_refunded":        c(giftPointsRefunded),
		"cash_paid":                   int64(order.CashPaid),
		"cash_paid_collected":         cashPaidCollectedCents,
		"pay_ratio":                   payRatio,
		"tier_segments":               tierSegsCents,
		"fee_items":                   feeItems,
		// #2424 Phase A：spec v2.3 分账户预览（旧键语义不变）。
		"net_cash":                c(netCash),
		"cash_refundable_gross":   c(cashRefundableGross),
		"payable_shortfall_gross": c(payableShortfallGross),
		// #3709: 统一分账户对象（金额分、乐币点/面值分，绝不混加）。
		"points_account":     pointsAccount,
		"cash_account":       cashAccount,
		"payable_account":    payableAccount,
		"net_cash_cents":     spec.NetCashCents,
		"net_cash_direction": netCashDir,
	}

	// #1803 T2: 三段统一费用明细（实付段/应付段/净额段）——单一数据源，
	// 落库 settlement.Breakdown 后 settled 态直接读回复现（重建现场）。
	breakdown["paid_block"] = paidBlock
	breakdown["payable_block"] = payableBlock
	breakdown["net_block"] = netBlock
	breakdown["settled"] = !unsettledStatus[order.Status]
	// #1836 段级折后字段（分；discounted_* 供 UI 折后口径展示，#1837）
	breakdown["segment_model"] = useDiscounted
	breakdown["discounted_rent"] = c(discountedRent)
	breakdown["discounted_due"] = c(discountedDue)
	usageCents := make([]int64, len(segmentUsage))
	for i, u := range segmentUsage {
		usageCents[i] = int64(u)
	}
	breakdown["segment_usage"] = usageCents

	// #2424 Phase B：C1 口径与 spec 的 rent_cash_due 对齐。
	cashBasis := float64(spec.RentCashDueCents) / 100

	// #2327 S3b/D14: 结算时区分「现金押金」与「支付分担保」两条通道。
	// 现金退款只来自实付押金；支付分只做 complete/cancel，绝不返现。
	payAction := services.ResolveSettlementAction(
		order.DepositTier,
		order.DepositCreditPath,
		order.CreditState,
		int64(order.Deposit),
		int64(models.FromYuan(totalDepositDeducted)),
		order.Status != models.OrderStatusCancelled,
	)
	breakdown["payscore_action"] = payAction.PayscoreAction
	breakdown["payscore_deduct_cents"] = payAction.PayscoreDeductCents

	return settlementResult{
		RentPayable:               rentPayable,
		TotalRentPaid:             totalRentPaid,
		RemainingDeposit:          remainingDeposit,
		DepositDeductedOverdue:    overdueFee,
		DamageDeducted:            undisputedDamage, // #3291：实际扣款额（争议部分不入）
		DeductionsTotalCents:      int64(math.Round((overdueFee + damageDeducted + shippingFee) * 100)),
		DisputedAmountCents:       disputedCents,
		UndisputedDeductionsCents: int64(math.Round((overdueFee + undisputedDamage + shippingFee) * 100)),
		DisputeStatus:             disputeStatus,
		DisputeReferenceID:        disputeRef,
		SettlementHold:            settlementHold,
		TotalRefund:               totalRefund,
		CashRefundable:            cashRefundable,
		PayableShortfall:          payableShortfall,
		NetCash:                   netCash,
		CashRefundableGross:       cashRefundableGross,
		PayableShortfallGross:     payableShortfallGross,
		GiftPointsRefunded:        giftPointsRefunded,
		OverdueChargesTotal:       overdueFee,
		ActualDays:                actualDays,
		CashBasis:                 cashBasis,
		DiscountedRent:            discountedRent,
		DiscountedDue:             discountedDue,
		SegmentModel:              useDiscounted,
		PaidTotalCents:            cashPaidCollectedCents,
		ShippingFeeCents:          c(shippingFee),
		PayscoreAction:            payAction.PayscoreAction,
		PayscoreDeductCents:       payAction.PayscoreDeductCents,
		Breakdown:                 breakdown,
		// #3709 分账户字段
		CashPaidCollectedCents:     cashPaidCollectedCents,
		PointsUsedPoints:           spec.PUsedPoints,
		PointsCapPoints:            spec.PCapPoints,
		PointsConsumedPoints:       spec.PConsumedPoints,
		PointsRefundPoints:         spec.PRefundPoints,
		PointsUsedCents:            pointsUsedCents,
		PointsConsumedCents:        pointsConsumedCents,
		PointsRefundedCents:        pointsRefundedCents,
		CashPaidNetCents:           specInput.CashPaidNetCents,
		CashRefundableCents:        cashRefundableExecCents,
		CashShortfallCents:         cashShortfallExecCents,
		NetCashCents:               spec.NetCashCents,
		NetCashDirection:           netCashDir,
		CashRefundableGrossCents:   spec.CashRefundableCents,
		PayableShortfallGrossCents: spec.PayableShortfallCents,
		RentListCents:              rentListCents,
		CouponDiscountCents:        couponDiscountCents,
		AfterCouponRentCents:       afterCouponCents,
		PayableOverdueFeeCents:     overdueCents,
		PayableShippingFeeCents:    shippingCents,
		PayableDamageFeeCents:      damageFeeCents,
		PayableDisputedCents:       disputedCents,
		PayableTotalCents:          payableTotalCents,
		DepositDeductionsCents:     spec.DepositDeductionsCents,
	}, nil
}

// buildRefundReceipt generates the standard receipt text for refund
// notifications (cases.md 退货-定损-申诉-退款用例). Fields:
//
//	rent = actual rent paid, shipping_fee = order.ShippingFee,
//	overdue = assessment overdue, damage = damage deducted,
//	renewal = sum of paid renewal payments, total_paid = all payments,
//	actual_refund = settlement refund amount.
func buildRefundReceipt(db *gorm.DB, order models.Order, s *settlementResult) string {
	var renewalTotal float64
	db.Model(&models.OrderPaymentRecord{}).
		Where("order_id = ? AND order_type = ? AND status = ? AND type = ?", order.ID, "renewal", "paid", "payment").
		Select("COALESCE(SUM(amount),0)").Scan(&renewalTotal)
	renewalTotal = renewalTotal / 100 // #1728 P3：SUM 为分 → 收据按元展示

	// Instrument SN (category) for the receipt header (L-06)
	instrumentLabel := ""
	if order.InstrumentID != "" {
		var inst struct {
			SN           string
			CategoryName string
		}
		if err := db.Model(&models.Instrument{}).
			Select("sn, category_name").
			Where("id = ?", order.InstrumentID).
			First(&inst).Error; err == nil && inst.SN != "" {
			if inst.CategoryName != "" {
				instrumentLabel = fmt.Sprintf("%s（%s）", inst.SN, inst.CategoryName)
			} else {
				instrumentLabel = inst.SN
			}
		}
	}

	rentCents := s.AfterCouponRentCents
	if v, ok := breakdownAccountInt(s.Breakdown, "payable_account", "rent_after_coupon_cents"); ok {
		rentCents = v
	} else if !s.hasAccounts() {
		rentCents = int64(math.Round(s.RentPayable * 100))
	}
	shippingCents := s.PayableShippingFeeCents
	if v, ok := breakdownAccountInt(s.Breakdown, "payable_account", "shipping_fee_cents"); ok {
		shippingCents = v
	} else if !s.hasAccounts() {
		if s.ShippingFeeCents > 0 {
			shippingCents = s.ShippingFeeCents
		} else {
			shippingCents = int64(order.ShippingFee)
		}
	}
	overdueCents := s.PayableOverdueFeeCents
	if v, ok := breakdownAccountInt(s.Breakdown, "payable_account", "overdue_fee_cents"); ok {
		overdueCents = v
	} else if !s.hasAccounts() {
		overdueCents = int64(math.Round(s.OverdueChargesTotal * 100))
	}
	damageCents := s.PayableDamageFeeCents
	if v, ok := breakdownAccountInt(s.Breakdown, "payable_account", "damage_fee_cents"); ok {
		damageCents = v
	} else if !s.hasAccounts() {
		damageCents = int64(math.Round(s.DamageDeducted * 100))
	}
	payableTotalCents := s.payableTotalCentsValue(order)
	pointsConsumed := s.pointsConsumedValue()
	pointsConsumedCents := s.PointsConsumedCents
	if v, ok := breakdownAccountInt(s.Breakdown, "points_account", "consumed_cents"); ok {
		pointsConsumedCents = v
	} else if !s.hasAccounts() {
		pointsConsumedCents = 0
	}
	pointsRefund := s.pointsRefundValue()
	pointsRefundCents := s.pointsRefundCentsValue()

	var sb strings.Builder
	sb.WriteString("租赁结算明细\n")
	if instrumentLabel != "" {
		sb.WriteString(fmt.Sprintf("乐器：%s\n", instrumentLabel))
	}
	sb.WriteString(fmt.Sprintf("实际租期：%d 天\n", s.ActualDays))
	sb.WriteString("——\n")
	sb.WriteString(fmt.Sprintf("租金：¥%.2f\n", float64(rentCents)/100))
	if shippingCents > 0 {
		sb.WriteString(fmt.Sprintf("物流费：¥%.2f\n", float64(shippingCents)/100))
	}
	if overdueCents > 0 {
		sb.WriteString(fmt.Sprintf("逾期费：¥%.2f\n", float64(overdueCents)/100))
	}
	if damageCents > 0 {
		sb.WriteString(fmt.Sprintf("损坏赔偿：¥%.2f\n", float64(damageCents)/100))
	}
	if renewalTotal > 0 {
		sb.WriteString(fmt.Sprintf("续期费用：¥%.2f\n", renewalTotal))
	}
	sb.WriteString("——\n")
	sb.WriteString(fmt.Sprintf("应付合计：¥%.2f\n", float64(payableTotalCents)/100))
	if pointsConsumed > 0 {
		sb.WriteString(fmt.Sprintf("乐币消耗：%d 点（面值 ¥%.2f）\n", pointsConsumed, float64(pointsConsumedCents)/100))
	}
	receivedCash := float64(s.receivedCashCollectedCents()) / 100
	if !s.hasAccounts() {
		receivedCash = (order.CashPaid + order.PrepaidPointsUsed + order.GiftPointsUsed + order.Deposit).ToYuan()
	}
	sb.WriteString(fmt.Sprintf("已收（含押金）：¥%.2f\n", receivedCash))
	sb.WriteString(fmt.Sprintf("押金退还：¥%.2f\n", s.RemainingDeposit))
	// #1747 L-04 流程 5：收支明细（支付记录/退款记录逐条，颗粒度 = 订单详情）
	var payments []struct {
		Amount models.Cents
		Method *string
	}
	db.Model(&models.OrderPaymentRecord{}).
		Where("order_id = ? AND status = ? AND type = ?", order.ID, "paid", "payment").
		Order("created_at ASC").Find(&payments)
	for _, p := range payments {
		m := "支付"
		if p.Method != nil && *p.Method != "" {
			m = *p.Method
		}
		sb.WriteString(fmt.Sprintf("实付（%s）：¥%.2f\n", m, p.Amount.ToYuan()))
	}
	var refunds []struct {
		Amount models.Cents
	}
	// OrderRefundRecord links to orders via payment_record_id (#1747 audit:
	// the previous `WHERE order_id` referenced a non-existent column and
	// silently swallowed the SQL error, so refund lines never rendered).
	if err := db.Model(&models.OrderRefundRecord{}).
		Where("payment_record_id IN (SELECT id FROM order_payment_records WHERE order_id = ?)", order.ID).
		Order("created_at ASC").Find(&refunds).Error; err != nil {
		log.Printf("[buildRefundReceipt] refund records query failed for order %s: %v", order.ID, err)
	} else {
		for _, r := range refunds {
			sb.WriteString(fmt.Sprintf("退款：¥%.2f\n", r.Amount.ToYuan()))
		}
	}
	sb.WriteString("——\n")
	if pointsRefund > 0 {
		sb.WriteString(fmt.Sprintf("乐币退还：%d 点（面值 ¥%.2f）\n", pointsRefund, float64(pointsRefundCents)/100))
	}
	// #3709：现金执行方向唯一由 net_cash 决定；退回现金与应补缴互斥分列。
	netCents := s.netCashCentsValue()
	if netCents > 0 {
		sb.WriteString(fmt.Sprintf("退回微信：¥%.2f\n", float64(netCents)/100))
	} else if netCents < 0 {
		sb.WriteString(fmt.Sprintf("应补缴现金：¥%.2f\n", float64(-netCents)/100))
	}
	sb.WriteString("返点赠点到账：详见会员中心\n")
	// #1747 L-04 流程 5：三路径通知统一含感谢语
	sb.WriteString("感谢您的租赁，欢迎再次光临！")
	return sb.String()
}

// buildRefundActionData (#1747 L-04 流程 5)：三路径退款通知的结构化
// action_data——保留兼容字段（order_id/membership）+ 收支明细（分）。
// result 可空（调用方无结算结果时仅出收支明细）。
func buildRefundActionData(db *gorm.DB, order models.Order, s *settlementResult) string {
	ad := map[string]interface{}{
		"order_id":   order.ID,
		"membership": true,
	}
	if s != nil {
		// #3709：退款/补缴金额取执行净额（分），乐币与现金分列（毛额仅展示兼容）。
		netCents := s.netCashCentsValue()
		refundCents := int64(0)
		shortfallCents := int64(0)
		if netCents > 0 {
			refundCents = netCents
		} else if netCents < 0 {
			shortfallCents = -netCents
		}
		ad["refund_cents"] = refundCents
		ad["shortfall_cents"] = shortfallCents
		ad["gift_refund_cents"] = s.pointsRefundCentsValue()
		ad["points_refunded_points"] = s.pointsRefundValue()
		ad["net_cash_direction"] = s.netCashDirectionValue()
		grossRefund := s.CashRefundableGrossCents
		if v, ok := breakdownAccountInt(s.Breakdown, "cash_account", "cash_refundable_gross_cents"); ok {
			grossRefund = v
		} else if !s.hasAccounts() {
			grossRefund = int64(models.FromYuan(s.CashRefundable))
		}
		grossShortfall := s.PayableShortfallGrossCents
		if v, ok := breakdownAccountInt(s.Breakdown, "cash_account", "payable_shortfall_gross_cents"); ok {
			grossShortfall = v
		} else if !s.hasAccounts() {
			grossShortfall = int64(models.FromYuan(s.PayableShortfall))
		}
		ad["cash_refundable_gross_cents"] = grossRefund
		ad["payable_shortfall_gross_cents"] = grossShortfall
		// Compatibility aliases consumed by appeal/notification detail views.
		ad["pay_amount"] = shortfallCents
		ad["net_cash"] = netCents
		ad["points_refund"] = s.pointsRefundValue()
		ad["direction"] = s.netCashDirectionValue()
	}
	ad["payments"] = buildPaymentRecordsJSON(db, order.ID)
	ad["refunds"] = buildRefundRecordsJSON(db, order.ID)
	b, _ := json.Marshal(ad)
	return string(b)
}

func buildPaymentRecordsJSON(db *gorm.DB, orderID string) []map[string]interface{} {
	var records []struct {
		Amount models.Cents
		Method *string
		Status string
	}
	db.Model(&models.OrderPaymentRecord{}).
		Where("order_id = ? AND status = ? AND type = ?", orderID, "paid", "payment").
		Order("created_at ASC").Find(&records)
	out := make([]map[string]interface{}, 0, len(records))
	for _, r := range records {
		out = append(out, map[string]interface{}{
			"amount_cents": int64(r.Amount),
			"method":       nilStr(r.Method),
		})
	}
	return out
}

func buildRefundRecordsJSON(db *gorm.DB, orderID string) []map[string]interface{} {
	var records []struct {
		Amount models.Cents
		Status string
	}
	// OrderRefundRecord links to orders via payment_record_id (#1747 audit:
	// same non-existent-column defect as buildRefundReceipt — fix + no
	// silent error swallow).
	if err := db.Model(&models.OrderRefundRecord{}).
		Where("payment_record_id IN (SELECT id FROM order_payment_records WHERE order_id = ?)", orderID).
		Order("created_at ASC").Find(&records).Error; err != nil {
		log.Printf("[buildRefundRecordsJSON] refund records query failed for order %s: %v", orderID, err)
	}
	out := make([]map[string]interface{}, 0, len(records))
	for _, r := range records {
		out = append(out, map[string]interface{}{
			"amount_cents": int64(r.Amount),
			"status":       r.Status,
		})
	}
	return out
}

func nilStr(s *string) string {
	if s == nil {
		return ""
	}
	return *s
}

// buildShortfallBreakdownText (#1747 L-04C)：补缴通知文本明细（元展示）。
// #3709：按分账户口径输出（现金/乐币分列），只围绕补缴义务，不出现退款进度。
func buildShortfallBreakdownText(order models.Order, s *settlementResult) string {
	rentCents := s.AfterCouponRentCents
	if v, ok := breakdownAccountInt(s.Breakdown, "payable_account", "rent_after_coupon_cents"); ok {
		rentCents = v
	} else if !s.hasAccounts() {
		rentCents = int64(math.Round(s.RentPayable * 100))
	}
	overdueCents := s.PayableOverdueFeeCents
	if v, ok := breakdownAccountInt(s.Breakdown, "payable_account", "overdue_fee_cents"); ok {
		overdueCents = v
	} else if !s.hasAccounts() {
		overdueCents = int64(math.Round(s.OverdueChargesTotal * 100))
	}
	shippingCents := s.PayableShippingFeeCents
	if v, ok := breakdownAccountInt(s.Breakdown, "payable_account", "shipping_fee_cents"); ok {
		shippingCents = v
	} else if !s.hasAccounts() {
		if s.ShippingFeeCents > 0 {
			shippingCents = s.ShippingFeeCents
		} else {
			shippingCents = int64(order.ShippingFee)
		}
	}
	damageCents := s.PayableDamageFeeCents
	if v, ok := breakdownAccountInt(s.Breakdown, "payable_account", "damage_fee_cents"); ok {
		damageCents = v
	} else if !s.hasAccounts() {
		damageCents = int64(math.Round(s.DamageDeducted * 100))
	}
	payableTotalCents := s.payableTotalCentsValue(order)
	cashPaidCollected := s.receivedCashCollectedCents()
	if !s.hasAccounts() {
		cashPaidCollected = int64(order.CashPaid)
	}
	pointsConsumed := s.pointsConsumedValue()
	pointsConsumedCents := s.PointsConsumedCents
	if v, ok := breakdownAccountInt(s.Breakdown, "points_account", "consumed_cents"); ok {
		pointsConsumedCents = v
	} else if !s.hasAccounts() {
		pointsConsumedCents = 0
	}
	netCents := s.netCashCentsValue()

	var sb strings.Builder
	sb.WriteString("结算明细：\n")
	sb.WriteString(fmt.Sprintf("租金：¥%.2f\n", float64(rentCents)/100))
	if shippingCents > 0 {
		sb.WriteString(fmt.Sprintf("物流费：¥%.2f\n", float64(shippingCents)/100))
	}
	if overdueCents > 0 {
		sb.WriteString(fmt.Sprintf("逾期费：¥%.2f\n", float64(overdueCents)/100))
	}
	if damageCents > 0 {
		sb.WriteString(fmt.Sprintf("损坏赔偿：¥%.2f\n", float64(damageCents)/100))
	}
	sb.WriteString(fmt.Sprintf("应付合计：¥%.2f\n", float64(payableTotalCents)/100))
	if pointsConsumed > 0 {
		sb.WriteString(fmt.Sprintf("乐币消耗：%d 点（面值 ¥%.2f）\n", pointsConsumed, float64(pointsConsumedCents)/100))
	}
	sb.WriteString(fmt.Sprintf("已收现金：¥%.2f\n", float64(cashPaidCollected)/100))
	shortfallCents := int64(0)
	if netCents < 0 {
		shortfallCents = -netCents
	}
	sb.WriteString(fmt.Sprintf("需补缴：¥%.2f", float64(shortfallCents)/100))
	return sb.String()
}

// StaffRefundOrder POST /orders/:id/refund — staff-triggered refund for an
// order in deposit_refunding (L-04 path 2/3). Executes the differential
// settlement (L-06), closes the order (completed) and returns the receipt.
func (h *UserSettlementHandler) StaffRefundOrder(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	orderID := c.Param("id")

	// Staff-only: site_admin / site_member (merchant_admin & system admin
	// also allowed for platform-level operations).
	role := middleware.GetBusinessRole(ctx)
	switch role {
	case middleware.BusinessRoleSiteAdmin, middleware.BusinessRoleSiteMember,
		middleware.BusinessRoleMerchantAdmin, middleware.BusinessRoleSystemAdmin:
		// allowed
	default:
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "没有退款权限"})
		return
	}

	var order models.Order
	if err := db.Where("id = ?", orderID).First(&order).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "order not found"})
		return
	}

	// Org isolation: site staff may only refund orders whose instrument is
	// under their visible orgs. order.OrgID inherits the instrument's
	// TENANT-level org (#1860), so comparing it to the staff JWT oid (site
	// org) structurally fails for site-based instruments. The authoritative
	// bridge: instrument OrgID / its site(s) org_id ∈ GetVisibleOrgIDs.
	if role == middleware.BusinessRoleSiteAdmin || role == middleware.BusinessRoleSiteMember {
		orgID := middleware.GetOrgID(ctx)
		if orgID == "" {
			c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "该订单不属于当前网点"})
			return
		}
		visible, visErr := middleware.GetVisibleOrgIDs(ctx)
		// GetVisibleOrgIDs: site_member=[oid], site_admin=oid+descendants;
		// err → 保守降级为 [oid]（与旧行为等价，仅兜底路径）。
		if visErr != nil || len(visible) == 0 {
			visible = []string{orgID}
		}
		inVisible := func(org string) bool {
			for _, v := range visible {
				if v != "" && v == org {
					return true
				}
			}
			return false
		}
		allowed := inVisible(order.OrgID) // 兼容：乐器挂在员工 org（老布局）
		if !allowed && order.InstrumentID != "" {
			var inst models.Instrument
			if err := db.Where("id = ?", order.InstrumentID).First(&inst).Error; err == nil {
				if inst.OrgID != nil && inVisible(*inst.OrgID) {
					allowed = true
				}
				if !allowed {
					// 乐器所在网点桥：site.org_id = 员工可见 org
					for _, sid := range []*uuid.UUID{inst.SiteID, inst.CurrentSiteID} {
						if sid == nil {
							continue
						}
						var site models.Site
						if err := db.Where("id = ?", sid.String()).First(&site).Error; err == nil && site.OrgID != "" && inVisible(site.OrgID) {
							allowed = true
							break
						}
					}
				}
			}
		}
		if !allowed {
			c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "该订单不属于当前网点"})
			return
		}
	}

	// #3291：定损申诉未裁决 → 争议金额挂起，不得发起退款（fail-closed）。
	// 与 ConfirmSettlement 同序：guard 在状态白名单**之前**（Rev 2 D-8），
	// 无申诉时行为完全不变（仍 409/40900「订单不在退款中状态」）。
	if err := holdForDispute(db, orderID); err != nil {
		if errors.Is(err, ErrSettlementDisputePending) {
			c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "定损申诉处理中，争议金额已挂起，申诉结案后可结算"})
			return
		}
		log.Printf("[StaffRefundOrder] #3291 dispute lookup failed for %s: %v", orderID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "结算争议状态查询失败，请稍后重试"})
		return
	}

	if order.Status != models.OrderStatusDepositRefunding {
		c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "订单不在退款中状态"})
		return
	}

	result, err := executeRefund(db, order)
	if err != nil {
		// #3291：争议挂起是**可行动**的业务分支，不是系统错误——必须 409/40900，
		// 不能被下方通用 500 掩盖（executeRefund 首行也有同一 guard，防并发窗口）。
		if errors.Is(err, ErrSettlementDisputePending) {
			c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "定损申诉处理中，争议金额已挂起，申诉结案后可结算"})
			return
		}
		log.Printf("[StaffRefundOrder] executeRefund failed for %s: %v", orderID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "退款失败，请稍后重试"})
		return
	}

	// Close the order (L-04/L-06): deposit_refunding → completed
	if err := db.Model(&models.Order{}).Where("id = ?", orderID).
		Update("status", models.OrderStatusCompleted).Error; err != nil {
		log.Printf("[StaffRefundOrder] failed to close order %s: %v", orderID, err)
	}

	// Restore instrument stock_status to available (#1767)
	if err := db.Model(&models.Instrument{}).Where("id = ?", order.InstrumentID).
		Update("stock_status", models.StockStatusAvailable).Error; err != nil {
		log.Printf("[StaffRefundOrder] failed to restore instrument status %s: %v", order.InstrumentID, err)
	}

	receipt := buildRefundReceipt(db, order, result)

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "退款已处理",
		"data": gin.H{
			"order_id":             orderID,
			"cash_refundable":      result.CashRefundable,
			"gift_points_refunded": result.GiftPointsRefunded,
			"receipt":              receipt,
		},
	})
}

// #2278：补缴到账后重算结算；超收（cash_paid > 应结）生成幂等退款流水。
// initiateCashRefund 发起现金退款（执行退款 API；供 executeRefund/补缴超收复用）。
func initiateCashRefund(ctx context.Context, tx *gorm.DB, order models.Order, amount models.Cents, reason string) (*models.OrderRefundRecord, string, error) {
	var pr models.OrderPaymentRecord
	found := tx.Where("order_id = ? AND order_type = ? AND status = ?", order.ID, "rent", "paid").First(&pr).Error == nil && pr.ID != ""
	raw := strings.ReplaceAll(uuid.NewString(), "-", "")
	no := "ex" + raw[:29]
	rec := models.OrderRefundRecord{
		ID: uuid.New().String(), TenantID: order.TenantID, OutRefundNo: &no,
		Amount: amount, Reason: &reason, Status: "refunded",
		CreatedAt: time.Now(), UpdatedAt: time.Now(),
	}
	rec.OrderID = &order.ID
	settleStatus := "completed"
	if found {
		rec.PaymentRecordID = &pr.ID
		outTradeNo := ""
		if pr.OutTradeNo != nil {
			outTradeNo = *pr.OutTradeNo
		}
		notifyURL := ""
		if cfg := wechatpay.GetConfig(); cfg != nil {
			notifyURL = cfg.RefundNotifyURL
		}
		client := wechatpay.GetClient()
		if client == nil {
			rec.Status = "failed"
			fr := "wechatpay client not initialized"
			rec.FailReason = &fr
			settleStatus = "failed"
			if e := tx.Create(&rec).Error; e != nil {
				return nil, settleStatus, e
			}
			return &rec, settleStatus, fmt.Errorf("%s", fr)
		}
		resp, err := client.Refund(ctx, wechatpay.RefundParams{
			OutTradeNo: outTradeNo, OutRefundNo: no,
			TotalAmount: int64(pr.Amount), RefundAmount: int64(amount),
			Reason: reason, NotifyURL: notifyURL,
		})
		if err != nil {
			rec.Status = "failed"
			fr := err.Error()
			rec.FailReason = &fr
			settleStatus = "failed"
			if e := tx.Create(&rec).Error; e != nil {
				return nil, settleStatus, e
			}
			return &rec, settleStatus, err
		}
		rec.RefundID = &resp.RefundID
		// 旧契约：退款流水保持 pending，等待 REFUND.SUCCESS 回调置 refunded
		rec.Status = "pending"
		settleStatus = "refunding"
	}
	if err := tx.Create(&rec).Error; err != nil {
		return nil, settleStatus, err
	}
	return &rec, settleStatus, nil
}

// shortfallSettlementDueCents resolves the cash amount the order should retain
// when a payment_shortfall arrives. The authoritative source is the persisted
// settlement.Breakdown snapshot: cash_paid - net_cash (both cents). Legacy
// settlements without that snapshot fall back to Breakdown line items, and
// settlements without any Breakdown keep the historical column formula so
// #2268/#2278 excess-refund behavior stays intact.
func shortfallSettlementDueCents(st models.Settlement, order models.Order) models.Cents {
	raw := strings.TrimSpace(st.Breakdown)
	if raw == "" || raw == "null" {
		return legacyShortfallDueCents(st, order)
	}
	var fields map[string]json.RawMessage
	if err := json.Unmarshal([]byte(raw), &fields); err != nil {
		log.Printf("[applyShortfallSettlement] order %s: invalid settlement breakdown JSON: %v; falling back to legacy columns", st.OrderID, err)
		return legacyShortfallDueCents(st, order)
	}
	if len(fields) == 0 {
		return legacyShortfallDueCents(st, order)
	}

	cashPaid, cashOK, cashErr := breakdownCentsField(fields, "cash_paid")
	netCash, netOK, netErr := breakdownCentsField(fields, "net_cash")
	if cashErr != nil || netErr != nil {
		log.Printf("[applyShortfallSettlement] order %s: invalid breakdown snapshot cash_paid=%v net_cash=%v; falling back to legacy breakdown", st.OrderID, cashErr, netErr)
	} else if cashOK && netOK {
		due := cashPaid - netCash
		if due < 0 {
			due = 0
		}
		return due
	} else if cashOK != netOK {
		log.Printf("[applyShortfallSettlement] order %s: incomplete breakdown snapshot cash_paid=%t net_cash=%t; falling back to legacy breakdown", st.OrderID, cashOK, netOK)
	}

	due, ok := legacyBreakdownDueCents(st, order, fields)
	if !ok {
		return legacyShortfallDueCents(st, order)
	}
	if due < 0 {
		due = 0
	}
	return due
}

func legacyBreakdownDueCents(st models.Settlement, order models.Order, fields map[string]json.RawMessage) (models.Cents, bool) {
	segmentModel, err := breakdownBoolField(fields, "segment_model")
	if err != nil {
		log.Printf("[applyShortfallSettlement] order %s: invalid breakdown %v; falling back to legacy columns", st.OrderID, err)
		return 0, false
	}
	rent := st.ActualRentAmount
	if segmentModel {
		if v, ok, err := breakdownCentsField(fields, "discounted_rent"); err != nil {
			log.Printf("[applyShortfallSettlement] order %s: invalid breakdown discounted_rent: %v; falling back to legacy columns", st.OrderID, err)
			return 0, false
		} else if ok {
			rent = v
		}
	}
	overdue := st.OverdueChargesTotal
	if v, ok, err := breakdownCentsField(fields, "overdue_fee"); err != nil {
		log.Printf("[applyShortfallSettlement] order %s: invalid breakdown overdue_fee: %v; falling back to legacy columns", st.OrderID, err)
		return 0, false
	} else if ok {
		overdue = v
	}
	damage := models.Cents(0)
	if v, ok, err := breakdownCentsField(fields, "damage_deducted"); err != nil {
		log.Printf("[applyShortfallSettlement] order %s: invalid breakdown damage_deducted: %v; falling back to legacy columns", st.OrderID, err)
		return 0, false
	} else if ok {
		damage = v
	}
	shipping := order.ShippingFee
	if v, ok, err := breakdownCentsField(fields, "deposit_deducted_shipping"); err != nil {
		log.Printf("[applyShortfallSettlement] order %s: invalid breakdown deposit_deducted_shipping: %v; falling back to legacy columns", st.OrderID, err)
		return 0, false
	} else if ok {
		shipping = v
	}
	return rent + overdue + damage + shipping, true
}

func legacyShortfallDueCents(st models.Settlement, order models.Order) models.Cents {
	due := st.ActualRentAmount + st.OverdueChargesTotal + order.ShippingFee
	if due < 0 {
		due = 0
	}
	return due
}

func breakdownCentsField(fields map[string]json.RawMessage, key string) (models.Cents, bool, error) {
	raw, ok := fields[key]
	if !ok || len(raw) == 0 || string(raw) == "null" {
		return 0, false, nil
	}
	var num json.Number
	if err := json.Unmarshal(raw, &num); err != nil {
		return 0, true, fmt.Errorf("%s is not a number", key)
	}
	if i, err := strconv.ParseInt(num.String(), 10, 64); err == nil {
		return models.Cents(i), true, nil
	}
	f, err := strconv.ParseFloat(num.String(), 64)
	if err != nil || math.IsNaN(f) || math.IsInf(f, 0) || f != math.Trunc(f) {
		return 0, true, fmt.Errorf("%s is not integer cents: %s", key, num.String())
	}
	return models.Cents(int64(f)), true, nil
}

func breakdownBoolField(fields map[string]json.RawMessage, key string) (bool, error) {
	raw, ok := fields[key]
	if !ok || len(raw) == 0 || string(raw) == "null" {
		return false, nil
	}
	var b bool
	if err := json.Unmarshal(raw, &b); err != nil {
		return false, fmt.Errorf("%s is not a boolean", key)
	}
	return b, nil
}

func applyShortfallSettlement(tx *gorm.DB, orderID string) error {
	var order models.Order
	if err := tx.Where("id = ?", orderID).First(&order).Error; err != nil {
		return err
	}
	var st models.Settlement
	if err := tx.Where("order_id = ?", orderID).First(&st).Error; err != nil {
		return nil
	}
	due := shortfallSettlementDueCents(st, order)
	excess := order.CashPaid - due
	if excess < 0 {
		excess = 0
	}
	// 已有超收退款：结算状态跟随流水，避免重复发起
	if excess > 0 {
		var cnt int64
		if err := tx.Model(&models.OrderRefundRecord{}).
			Where("order_id = ? AND reason = ?", orderID, "补缴超收退款").Count(&cnt).Error; err != nil {
			return err
		}
		if cnt > 0 {
			var existing models.OrderRefundRecord
			if e := tx.Where("order_id = ? AND reason = ?", orderID, "补缴超收退款").
				Order("created_at DESC").First(&existing).Error; e == nil {
				mapped := "refunding"
				switch existing.Status {
				case "refunded":
					mapped = "completed"
				case "failed":
					mapped = "failed"
				case "pending":
					// 流水 pending = 微信退款已提交待回调；结算仍为 refunding
					mapped = "refunding"
				}
				return tx.Model(&st).Updates(map[string]interface{}{"cash_refundable": excess, "refund_status": mapped}).Error
			}
		}
	}
	status := "completed"
	if excess > 0 {
		status = "pending"
	}
	if err := tx.Model(&st).Updates(map[string]interface{}{
		"cash_refundable": excess, "refund_status": status, "updated_at": time.Now(),
	}).Error; err != nil {
		return err
	}
	if excess <= 0 {
		return nil
	}
	ctx := tx.Statement.Context
	if ctx == nil {
		ctx = context.Background()
	}
	_, settleStatus, err := initiateCashRefund(ctx, tx, order, excess, "补缴超收退款")
	if err != nil {
		tx.Model(&st).Update("refund_status", settleStatus)
		return err
	}
	return tx.Model(&st).Update("refund_status", settleStatus).Error
}
