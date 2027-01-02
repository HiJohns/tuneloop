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

	"tuneloop-backend/database"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/services/wechatpay"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

// WechatPayCallback handles POST /api/wechatpay/notify
func WechatPayCallback(c *gin.Context) {
	body, err := io.ReadAll(c.Request.Body)
	if err != nil {
		log.Printf("[WechatPayCallback] failed to read body: %v", err)
		c.JSON(http.StatusBadRequest, gin.H{"code": "FAIL", "message": "回调请求体格式不正确"})
		return
	}

	signature := c.GetHeader("Wechatpay-Signature")
	serial := c.GetHeader("Wechatpay-Serial")
	timestamp := c.GetHeader("Wechatpay-Timestamp")
	nonce := c.GetHeader("Wechatpay-Nonce")

	client := wechatpay.GetClient()
	result, err := client.VerifyPaymentCallback(c.Request.Context(), body, signature, serial, timestamp, nonce)
	if err != nil {
		// serial identifies WHICH WeChat key signed this callback — capture it
		// for key-rotation diagnosis (platform cert / 公钥 轮换时旧 key 验签失败）。
		log.Printf("[WechatPayCallback] verification failed serial=%s timestamp=%s: %v", serial, timestamp, err)
		c.JSON(http.StatusOK, gin.H{"code": "FAIL", "message": "回调签名验证失败"})
		return
	}

	if result.EventType == "REFUND.SUCCESS" {
		if processRefundCallback(c, result) {
			c.JSON(http.StatusOK, gin.H{"code": "SUCCESS", "message": "成功"})
		} else {
			c.JSON(http.StatusOK, gin.H{"code": "FAIL", "message": "退款结果处理失败"})
		}
		return
	}

	var ok bool
	if result.CombineOutTradeNo != "" {
		ok = processCombinePaymentCallback(c, result)
	} else {
		ok = processPaymentCallback(c, result)
	}
	if ok {
		c.JSON(http.StatusOK, gin.H{"code": "SUCCESS", "message": "成功"})
	} else {
		c.JSON(http.StatusOK, gin.H{"code": "FAIL", "message": "支付结果处理失败"})
	}
}

// processRefundCallback handles WeChat Pay refund result notifications (REFUND.SUCCESS).
// It updates the matching OrderRefundRecord and the associated settlement's refund status.
func processRefundCallback(c *gin.Context, result *wechatpay.CallbackResult) bool {
	if result.OutRefundNo == "" {
		log.Printf("[processRefundCallback] missing out_refund_no for refund callback")
		return false
	}

	db := database.GetDB().WithContext(c.Request.Context())
	now := time.Now()

	err := db.Transaction(func(tx *gorm.DB) error {
		var refundRecord models.OrderRefundRecord
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).
			Where("out_refund_no = ?", result.OutRefundNo).First(&refundRecord).Error; err != nil {
			return err
		}
		// 幂等：已 refunded 的回调直接成功返回，不重复扣减
		if refundRecord.Status == "refunded" {
			return nil
		}
		if err := tx.Model(&refundRecord).Updates(map[string]interface{}{
			"status":     "refunded",
			"refund_id":  result.RefundID,
			"updated_at": now,
		}).Error; err != nil {
			return err
		}

		if refundRecord.PaymentRecordID == nil {
			return nil
		}
		var payment models.OrderPaymentRecord
		if err := tx.Where("id = ?", *refundRecord.PaymentRecordID).First(&payment).Error; err != nil {
			return err
		}
		if payment.OrderID != nil {
			orderID := *payment.OrderID
			if err := addOrderCashPaid(tx, orderID, -refundRecord.Amount); err != nil {
				return err
			}
			if err := tx.Model(&models.Settlement{}).Where("order_id = ?", orderID).
				Updates(map[string]interface{}{"refund_status": refundStatusCompleted, "updated_at": now}).Error; err != nil {
				return err
			}
			var order models.Order
			if err := tx.Where("id = ?", orderID).First(&order).Error; err != nil {
				return err
			}
			var st models.Settlement
			var result *settlementResult
			if err := tx.Where("order_id = ?", orderID).Order("created_at DESC").First(&st).Error; err == nil {
				result, _ = settlementResultFromExisting(tx, order, st, nil)
				if err := applyOrderSettlementStateTx(tx, orderID, &st, false); err != nil {
					return err
				}
			} else if !errors.Is(err, gorm.ErrRecordNotFound) {
				return err
			} else {
				pendingShortfall, psErr := services.HasPendingShortfallForOrder(tx, orderID)
				if psErr != nil {
					return psErr
				}
				if !pendingShortfall {
					if err := tx.Model(&models.Order{}).Where("id = ?", orderID).
						Update("deposit_refunded", true).Error; err != nil {
						return err
					}
				}
			}
			if result == nil {
				amt := refundRecord.Amount
				result = &settlementResult{
					CashRefundable:      amt.ToYuan(),
					CashRefundableCents: int64(amt),
					NetCash:             amt.ToYuan(),
					NetCashCents:        int64(amt),
					NetCashDirection:    "refund",
				}
			}
			if err := createSettlementNotificationTx(tx, order, "refund", "info", "", result, refundStatusCompleted, "settlement_refund_success"); err != nil {
				return err
			}
		}
		return nil
	})
	if err != nil {
		log.Printf("[processRefundCallback] failed for %s: %v", result.OutRefundNo, err)
		return false
	}

	// 退款后会员等级复核（消费额下降；等级只升不降，通常为 no-op）
	if result.RefundID != "" {
		var refund models.OrderRefundRecord
		if err := db.Where("out_refund_no = ?", result.OutRefundNo).First(&refund).Error; err == nil && refund.PaymentRecordID != nil {
			var payment models.OrderPaymentRecord
			if err := db.Where("id = ?", *refund.PaymentRecordID).First(&payment).Error; err == nil {
				if err := services.CheckAndUpgradeLevel(payment.UserID, nil); err != nil {
					log.Printf("[processRefundCallback] membership level check failed: %v", err)
				}
			}
		}
	}

	log.Printf("[processRefundCallback] refund processed: out_refund_no=%s refund_id=%s", result.OutRefundNo, result.RefundID)
	return true
}

// isWxRebindError 判断 WxBind 失败是否可通过重新授权恢复（#2308）。
func isWxRebindError(err error) bool {
	if err == nil {
		return false
	}
	var mergeErr *services.WxNeedsMergeError
	if errors.As(err, &mergeErr) {
		return true
	}
	msg := err.Error()
	return strings.Contains(msg, "invalid or expired exchange_token") ||
		strings.Contains(msg, "needs merge")
}

// applySideEffectsAndRecord 在独立事务中执行 side effects，并把结果持久化到
// order_payment_records。调用方必须已把 status=paid 落库；本函数失败不回滚 paid。
func applySideEffectsAndRecord(db *gorm.DB, rec *models.OrderPaymentRecord, now time.Time) error {
	tx := db.Begin()
	if tx.Error != nil {
		return tx.Error
	}
	if err := applySideEffects(tx, rec, now); err != nil {
		tx.Rollback()
		status := "failed"
		if isWxRebindError(err) {
			status = "needs_rebind"
		}
		updates := map[string]interface{}{
			"side_effect_status":   status,
			"side_effect_error":    err.Error(),
			"side_effect_attempts": gorm.Expr("side_effect_attempts + 1"),
			"updated_at":           now,
		}
		if updErr := db.Model(rec).Updates(updates).Error; updErr != nil {
			log.Printf("[applySideEffectsAndRecord] persist side effect status failed for %s: %v", rec.ID, updErr)
		}
		if status == "needs_rebind" && rec.OrderType == "membership" && rec.SessionID != nil && *rec.SessionID != "" {
			if updErr := db.Model(&models.RegistrationSession{}).Where("id = ?", *rec.SessionID).
				Updates(map[string]interface{}{"status": "needs_rebind", "error": err.Error(), "updated_at": now}).Error; updErr != nil {
				log.Printf("[applySideEffectsAndRecord] mark session needs_rebind failed: %v", updErr)
			}
		}
		return err
	}
	if err := tx.Commit().Error; err != nil {
		return err
	}
	if err := db.Model(rec).Update("side_effect_status", "succeeded").Error; err != nil {
		log.Printf("[applySideEffectsAndRecord] mark succeeded failed for %s: %v", rec.ID, err)
	}
	return nil
}

func processPaymentCallback(c *gin.Context, result *wechatpay.CallbackResult) bool {
	if !result.Success {
		log.Printf("[processPaymentCallback] payment not successful for %s", result.OutTradeNo)
		return false
	}
	db := database.GetDB().WithContext(c.Request.Context())
	return processPaymentRecordCallback(db, result.OutTradeNo, result.TransactionID, result.Amount, result.OpenID, result, "")
}

// processPaymentRecordCallback is the single shared validation + accounting core
// for one payment record (used by single-order callbacks, combined-order
// callbacks and the scheduler's combine recovery). Returns true when the record
// is paid (including idempotent replay).
func processPaymentRecordCallback(db *gorm.DB, outTradeNo, transactionID string, amount int64, openID string, rawPayload interface{}, expectedCombineOutTradeNo string) bool {
	var record models.OrderPaymentRecord
	if err := db.Where("out_trade_no = ?", outTradeNo).First(&record).Error; err != nil {
		log.Printf("[processPaymentRecordCallback] record not found for %s", outTradeNo)
		return false
	}

	if record.Status == "paid" {
		log.Printf("[processPaymentRecordCallback] already processed: %s", outTradeNo)
		return true
	}

	// #3516 D-4: closed records (amount edit invalidated an old pending pay
	// record) must never mark the order paid or apply side effects.
	if record.Status == "closed" {
		log.Printf("[processPaymentRecordCallback] record closed (stale payment ignored): %s", outTradeNo)
		return false
	}

	// #3880: 合单回调的子单必须属于回调声明的合单总单号。
	if expectedCombineOutTradeNo != "" {
		if record.CombineOutTradeNo == nil || *record.CombineOutTradeNo != expectedCombineOutTradeNo {
			log.Printf("[processPaymentRecordCallback] combine_out_trade_no mismatch: record=%v callback=%s out_trade_no=%s",
				record.CombineOutTradeNo, expectedCombineOutTradeNo, outTradeNo)
			return false
		}
	}

	if int64(record.Amount) != amount {
		log.Printf("[processPaymentRecordCallback] amount mismatch: record=%d callback=%d", int64(record.Amount), amount)
		return false
	}

	// #3516 D-4: rent callbacks must match the order's current authoritative
	// payable amount. A payment for an amount invalidated by a staff edit (even
	// if the old QR was still paid in a close race) is rejected.
	if record.OrderType == "rent" && record.OrderID != nil && *record.OrderID != "" {
		var order models.Order
		if err := db.Where("id = ?", *record.OrderID).First(&order).Error; err == nil {
			if payable, ok := rentOrderPayableCents(order); ok {
				// A rent record may cover only the cash share after gift points
				// (#3521) and/or a coupon discount (#1853/#1744); the total value
				// attributed to the record must equal the current payable.
				covered := int64(record.Amount) + int64(record.GiftPointsUsed) + int64(record.CouponDiscount)
				if covered != int64(payable) {
					log.Printf("[processPaymentRecordCallback] stale rent amount rejected: covered=%d (cash=%d gift=%d coupon=%d) current_payable=%d out_trade_no=%s",
						covered, int64(record.Amount), int64(record.GiftPointsUsed), int64(record.CouponDiscount), int64(payable), outTradeNo)
					return false
				}
			}
		}
	}

	now := time.Now()
	record.Status = "paid"
	record.TransactionID = &transactionID
	// #1731: persist the payer.openid from the payment callback — the
	// authoritative source for later upload_shipping_info / notify_confirm_receive.
	record.OpenID = openID
	record.UpdatedAt = now

	raw, _ := json.Marshal(rawPayload)
	rawStr := string(raw)
	record.RawResponse = &rawStr

	record.SideEffectStatus = "pending"
	record.SideEffectError = nil
	if err := db.Save(&record).Error; err != nil {
		log.Printf("[processPaymentRecordCallback] failed to update record: %v", err)
		return false
	}
	// #2308: 支付已成功入账，side effect 失败不得回滚 paid（否则微信回调/调度器无限重试）。
	if err := applySideEffectsAndRecord(db, &record, now); err != nil {
		log.Printf("[processPaymentRecordCallback] side effects failed for %s: %v", outTradeNo, err)
	}
	log.Printf("[processPaymentRecordCallback] payment processed: out_trade_no=%s transaction_id=%s amount=%d type=%s", outTradeNo, transactionID, int64(record.Amount), record.OrderType)

	// #1730: virtual/service goods (no physical delivery) must report
	// shipping info (logistics_type=3) so WeChat settles the frozen funds.
	switch record.OrderType {
	case "membership", "renewal", "damage", "repair", "payment_shortfall", "loss":
		reportVirtualGoodsShipping(db, &record)
	}

	return true
}

// reportVirtualGoodsShipping reports a logistics_type=3 (virtual goods)
// shipment to WeChat right after payment (#1730): membership/renewal/damage/
// repair fees have no physical delivery, and without upload_shipping_info the
// platform keeps funds frozen forever. Non-fatal — failures are logged.
func reportVirtualGoodsShipping(db *gorm.DB, record *models.OrderPaymentRecord) {
	if record.OutTradeNo == nil || *record.OutTradeNo == "" {
		return
	}
	transactionID := ""
	if record.TransactionID != nil {
		transactionID = *record.TransactionID
	}
	itemDesc := "会员/服务费"
	switch record.OrderType {
	case "membership":
		itemDesc = "会员费"
	case "renewal":
		itemDesc = "租赁续费"
	case "damage":
		itemDesc = "定损赔付"
	case "payment_shortfall":
		itemDesc = "补缴差额"
	case "loss":
		itemDesc = "乐器丢失补缴"
	case "repair":
		itemDesc = "维修服务费"
	}
	// #1731: prefer the payer.openid persisted on this record (callback) —
	// users.wx_openid cache is only a fallback.
	openid := record.OpenID
	if openid == "" {
		openid = openidOfUser(db, record.UserID)
	}
	if openid == "" {
		log.Printf("[WechatShipping] virtual goods %s: no openid for user %s", record.OrderType, record.UserID)
	}
	go func() {
		services.UploadShippingInfoWithRetry(openid, *record.OutTradeNo, transactionID, "", "", itemDesc, 3, fmt.Sprintf("virtual %s", record.OrderType))
	}()
}

// closePendingDamagePaymentRecords closes pending damage payment records for one order.
// excludeID skips the current record (a paid damage record must never be closed).
func closePendingDamagePaymentRecords(tx *gorm.DB, orderID, excludeID string) error {
	q := tx.Model(&models.OrderPaymentRecord{}).
		Where("order_id = ? AND order_type = ? AND status = ?", orderID, "damage", "pending")
	if excludeID != "" {
		q = q.Where("id <> ?", excludeID)
	}
	return q.Update("status", "closed").Error
}

// applySideEffects updates order/repair/points state after payment is confirmed.
// Called from both processPaymentCallback (real callback) and PrepayOrder (mock mode).
func applySideEffects(tx *gorm.DB, record *models.OrderPaymentRecord, now time.Time) error {
	// Deduct points if the payment record carries prepaid/gift usage data
	if err := deductPointsFromRecord(tx, record, now); err != nil {
		return err
	}

	switch record.OrderType {
	case "rent":
		// #1743: record.Amount is the server-recomputed discounted actual
		// payment (coupon codes applied at prepay) — write it back to
		// cash_paid so settlement uses the real paid base, not the pre-order
		// full-price snapshot. gift_points_used stays untouched. Renewal has
		// its own accumulation logic (renewal.go) — never touch it here.
		if record.OrderID != nil {
			if err := tx.Model(&models.Order{}).Where("id = ?", *record.OrderID).
				Update("status", models.OrderStatusPaid).Error; err != nil {
				return err
			}
			if err := setOrderCashPaid(tx, *record.OrderID, record.Amount); err != nil {
				return err
			}
		}
		// Order timeline (order_logs) — payment must be visible to customer
		if record.OrderID != nil {
			// 支付由顾客主动发起，日志归属支付人（record.UserID = iam_sub），
			// 否则订单详情误显示 "system"。
			operatorID := record.UserID
			if err := tx.Create(&models.OrderLog{
				OrderID:    *record.OrderID,
				Event:      "已支付",
				OperatorID: &operatorID,
				CreatedAt:  now,
			}).Error; err != nil {
				log.Printf("[applySideEffects] failed to write payment order log: %v", err)
			}
		}
		return tx.Model(&models.Instrument{}).
			Where("id = (SELECT instrument_id FROM orders WHERE id = ? LIMIT 1)", record.OrderID).
			Update("stock_status", "rented").Error
	case "repair":
		// #1942 维修服务单（type='service'）状态感知：初付 → paid；
		// 加价补差价 → repairing（**不得**用 incurred 覆盖 adjusted_quote_cents：
		// 后者是「加价后新修理费总价」，结算基准，RS-06/RS-08 审计 F2）；
		// 补缴到账（RS-API-7）→ 保持 closed + 幂等关闭 pending 补缴记录。
		// v3 维修工单（warranty）保持原行为 pending_ship。
		if record.OrderID != nil {
			var rr models.RepairRequest
			if err := tx.First(&rr, "id = ?", *record.OrderID).Error; err == nil && rr.Type == repairServiceTypeVal {
				switch rr.Status {
				case models.RepairReqStatusAdjustPending:
					appendRepairServiceTimeline(tx, rr.ID, "system", "adjust_paid", "用户补差价支付成功，继续修理")
					return tx.Model(&models.RepairRequest{}).Where("id = ?", rr.ID).
						Updates(map[string]interface{}{
							"status":       models.RepairReqStatusRepairing,
							"quote_status": "accepted",
						}).Error
				case models.RepairReqStatusClosed:
					// RS-API-7 补缴到账：幂等关闭 pending 补缴记录（M-08 阻塞随之解除）
					if err := tx.Model(&models.OrderPaymentRecord{}).
						Where("order_id = ? AND order_type = ? AND status = ? AND method = ?",
							rr.ID, "repair", "pending", "shortfall").
						Update("status", "closed").Error; err != nil {
						return err
					}
					appendRepairServiceTimeline(tx, rr.ID, "system", "shortfall_paid", "用户补缴支付成功")
					return nil
				default:
					appendRepairServiceTimeline(tx, rr.ID, "system", "paid", "初付支付成功")
					return tx.Model(&models.RepairRequest{}).Where("id = ?", rr.ID).
						Update("status", models.RepairReqStatusPaid).Error
				}
			}
		}
		return tx.Model(&models.RepairRequest{}).Where("id = ?", record.OrderID).Update("status", models.RepairReqStatusPendingShip).Error
	case "membership":
		// Two-phase registration (session flow, #1663): payment completes
		// and the account is created server-side from form_data. Guarded by
		// the dedicated SessionID column — RawResponse is overwritten by the
		// callback result at processPaymentCallback, so the session link can
		// never live there (#1664 audit).
		if record.SessionID != nil && *record.SessionID != "" {
			return completeRegistrationFromSession(tx, record, now)
		}
		// Legacy membership fee (#1532): activate the highest level whose
		// MinAmount <= paid amount. OrderID stores the local user id.
		// Gift points and referral bonuses are credited during
		// registration (PostRegister) — not repeated here.
		if record.OrderID != nil {
			var levels []models.MembershipLevel
			tx.Order("min_amount ASC").Find(&levels)
			newLevelID := 0
			for _, l := range levels {
				if record.Amount >= l.MinAmount {
					newLevelID = l.ID
				}
			}
			if newLevelID > 0 {
				if err := tx.Model(&models.User{}).Where("id = ?", *record.OrderID).
					Update("membership_level_id", newLevelID).Error; err != nil {
					log.Printf("[applySideEffects] membership level activate failed: %v", err)
				}
			}
		}
		return nil
	case "damage":
		if record.OrderID == nil {
			return nil
		}
		orderID := *record.OrderID
		if err := tx.Model(&models.Order{}).Where("id = ?", orderID).Update("status", models.OrderStatusCompleted).Error; err != nil {
			return err
		}
		var report models.DamageReport
		if err := tx.Where("lease_id = ?", orderID).First(&report).Error; err == nil {
			if report.DepositDeducted <= 0 {
				tx.Model(&report).Update("deposit_deducted", gorm.Expr("deposit"))
			}
		}
		var existingSt models.Settlement
		hasSt := tx.Where("order_id = ?", orderID).First(&existingSt).Error == nil
		if err := settleShortfallPaymentTx(tx, orderID, record.Amount, record.UserID); err != nil {
			return fmt.Errorf("settle damage payment: %w", err)
		}
		if err := closePendingDamagePaymentRecords(tx, orderID, record.ID); err != nil {
			return fmt.Errorf("close pending damage records: %w", err)
		}
		if !hasSt {
			var rentPaid int64
			if err := tx.Model(&models.OrderPaymentRecord{}).
				Where("order_id = ? AND order_type = ? AND status = ?", orderID, "rent", "paid").
				Count(&rentPaid).Error; err != nil {
				return fmt.Errorf("count rent paid for damage settlement: %w", err)
			}
			if rentPaid > 0 {
				var order models.Order
				if err := tx.Where("id = ?", orderID).First(&order).Error; err != nil {
					return err
				}
				if _, _, err := finalizeSettlementTx(tx, order, nil, "damage-payment"); err != nil {
					return fmt.Errorf("finalize damage payment: %w", err)
				}
			}
		}
		return nil
	case "loss":
		// #1948 LS-06：丢失补缴到账 → 幂等关闭 pending 补缴记录（M-08 解除）。
		// 订单已因丢失置 cancelled，不改变。
		if record.OrderID != nil {
			if err := addOrderCashPaid(tx, *record.OrderID, record.Amount); err != nil {
				return err
			}
			if err := tx.Model(&models.OrderPaymentRecord{}).
				Where("order_id = ? AND order_type = ? AND status = ? AND method = ?",
					*record.OrderID, "loss", "pending", "loss").
				Update("status", "closed").Error; err != nil {
				return err
			}
		}
		return nil
	case "payment_shortfall":
		if record.OrderID == nil {
			return nil
		}
		orderID := *record.OrderID
		if err := tx.Model(&models.Order{}).Where("id = ?", orderID).Update("status", models.OrderStatusCompleted).Error; err != nil {
			return err
		}
		if err := settleShortfallPaymentTx(tx, orderID, record.Amount, record.UserID); err != nil {
			return fmt.Errorf("settle shortfall payment: %w", err)
		}
		return nil
	case "renewal":
		return applyRenewalSideEffects(tx, record, now)
	default:
		return nil
	}
}

func deductPointsFromRecord(tx *gorm.DB, record *models.OrderPaymentRecord, now time.Time) error {
	// #3521: 乐币抵扣额优先读独立列（微信回调会覆盖 raw_response）；旧记录回退
	// 解析 raw_response.gift_used（兼容修复前落库的记录与既有夹具）。
	giftUsedCents := float64(record.GiftPointsUsed)
	if giftUsedCents <= 0 {
		if record.RawResponse == nil || *record.RawResponse == "" {
			return nil
		}
		var points struct {
			GiftUsed float64 `json:"gift_used"`
		}
		// #1728 P3：raw_response gift_used 为分；#1757：promo_points 分运算。
		if err := json.Unmarshal([]byte(*record.RawResponse), &points); err != nil {
			return nil // silently ignore malformed raw_response
		}
		giftUsedCents = points.GiftUsed
		if giftUsedCents <= 0 {
			return nil
		}
	}
	// #1983 阶段 2：不再扣减 users.promo_points 快照；余额 = 批次 SUM（下方 FIFO 扣减为准）。
	if record.OrderID != nil {
		// #2279：cash_paid 已是现金净额，gift 不得再扣（gift 与 cash 完全分离）
		updates := map[string]interface{}{
			"gift_points_used": giftUsedCents,
		}
		if err := tx.Model(&models.Order{}).Where("id = ?", *record.OrderID).
			Updates(updates).Error; err != nil {
			return fmt.Errorf("update order points: %w", err)
		}
	}
	localUserID := resolveLocalUserID(tx, record)
	if localUserID == "" {
		return fmt.Errorf("local user not found for iam_sub %s", record.UserID)
	}
	// #1947 Sub-D: 按 FIFO 扣减乐币批次并留痕（transaction = 本支付记录 ID）
	if consumed, cerr := services.ConsumePointsFIFO(tx, localUserID, models.Cents(giftUsedCents), record.ID); cerr != nil {
		return fmt.Errorf("consume points batches: %w", cerr)
	} else if consumed != models.Cents(giftUsedCents) {
		log.Printf("[PointsBatch] FIFO consumed %.2f != gift_used %.2f for record %s (legacy/admin-adjusted balance?)", float64(consumed), giftUsedCents, record.ID)
	}
	pt := models.PointsTransaction{
		ID:          uuid.New().String(),
		UserID:      localUserID,
		TenantID:    record.TenantID,
		Type:        "gift_used",
		Amount:      models.Cents(giftUsedCents),
		OrderID:     record.OrderID,
		Description: fmt.Sprintf("订单支付使用赠送点数: gift=%.2f", giftUsedCents/100),
		CreatedAt:   now,
	}
	if err := tx.Create(&pt).Error; err != nil {
		return fmt.Errorf("create points transaction: %w", err)
	}
	return nil
}

// resolveLocalUserID maps the JWT subject (IAM user id) stored in
// record.UserID to the local users.id primary key. PointsTransaction
// and CheckAndUpgradeLevel reference the local users table, while
// order_payment_records.user_id stores the IAM subject — mixing them
// violates points_transactions_user_id_fkey (SQLSTATE 23503).
func resolveLocalUserID(tx *gorm.DB, record *models.OrderPaymentRecord) string {
	var u models.User
	if err := tx.Where("iam_sub = ?", record.UserID).First(&u).Error; err == nil {
		return u.ID
	}
	return ""
}

func StartPaymentScheduler(db *gorm.DB) {
	go func() {
		ticker := time.NewTicker(1 * time.Minute)
		defer ticker.Stop()
		for range ticker.C {
			scanPendingPayments(db)
		}
	}()
	log.Println("[PaymentScheduler] started (1m interval)")
}

func scanPendingPayments(db *gorm.DB) {
	cutoff := time.Now().Add(-30 * time.Minute)

	var records []models.OrderPaymentRecord
	if err := db.Where("status = ? AND created_at < ?", "pending", cutoff).Find(&records).Error; err != nil {
		log.Printf("[PaymentScheduler] query failed: %v", err)
		return
	}

	for _, rec := range records {
		processPendingRecord(db, &rec)
	}
}

func processPendingRecord(db *gorm.DB, rec *models.OrderPaymentRecord) {
	// #1787-deploy: guard against records without out_trade_no (e.g. corrupt
	// orphan pending rows) — dereferencing nil panics the payment scheduler
	// and crashes the whole service (pre-prod incident 2026-08-27).
	if rec.OutTradeNo == nil || *rec.OutTradeNo == "" {
		log.Printf("[PaymentScheduler] skip record %s: missing out_trade_no", rec.ID)
		return
	}

	client := wechatpay.GetClient()
	if client == nil {
		log.Printf("[PaymentScheduler] wechatpay client not initialized, skip %s", *rec.OutTradeNo)
		return
	}

	if rec.CombineOutTradeNo != nil && *rec.CombineOutTradeNo != "" {
		processPendingCombineRecord(db, rec, client)
		return
	}

	result, err := client.QueryOrder(context.Background(), *rec.OutTradeNo)
	if err != nil {
		log.Printf("[PaymentScheduler] query failed for %s: %v", *rec.OutTradeNo, err)
		return
	}

	if result.TradeState == "SUCCESS" {
		rec.Status = "paid"
		rec.TransactionID = &result.TransactionID
		rec.SideEffectStatus = "pending"
		rec.SideEffectError = nil
		rec.UpdatedAt = time.Now()
		if err := db.Save(rec).Error; err != nil {
			log.Printf("[PaymentScheduler] save failed for %s: %v", *rec.OutTradeNo, err)
			return
		}
		// #2308: paid 已落库；side effect 失败只记录，不再让调度器每分钟重试。
		if err := applySideEffectsAndRecord(db, rec, time.Now()); err != nil {
			log.Printf("[PaymentScheduler] side effects failed for %s: %v", *rec.OutTradeNo, err)
			return
		}
		log.Printf("[PaymentScheduler] recovered + applied: out_trade_no=%s tx_id=%s", *rec.OutTradeNo, result.TransactionID)
		return
	}

	_ = client.CloseOrder(context.Background(), *rec.OutTradeNo)

	if err := db.Model(rec).Updates(map[string]interface{}{
		"status":     "closed",
		"updated_at": time.Now(),
	}).Error; err != nil {
		log.Printf("[PaymentScheduler] failed to close timed-out payment %s: %v", *rec.OutTradeNo, err)
	}

	switch rec.OrderType {
	case "rent":
		if rec.OrderID != nil {
			db.Model(&models.Order{}).Where("id = ?", *rec.OrderID).
				Where("status = ?", models.OrderStatusReserved).
				Update("status", models.OrderStatusCancelled)
		}
	case "repair":
		// #2097：维修单支付超时**不自动取消**（用例 repair-service.md:208 明确
		// 「超时取消=未实现，勿在实现中臆造」）。此处刻意不触碰 repair_requests：
		// 仅由上方通用逻辑关闭微信侧订单 + 支付记录（record.status=closed）；
		// 订单保持 pending_payment，用户可稍后重新发起支付（prepay 允许 pending_payment）。
	case "damage":
		if rec.OrderID != nil {
			db.Model(&models.Order{}).Where("id = ?", *rec.OrderID).
				Where("status != ?", models.OrderStatusCompleted).
				Update("status", models.OrderStatusDamageAppealing)
		}
	case "renewal":
		// renewal payment timeout — close the record, order state unchanged
	case "payment_shortfall":
		// #1746: 补缴超时 → 记录关闭，订单保持 returning（等待重新补缴，
		// 不关单不催缴——催缴属 #1749 Ticker 职责）
	}

	log.Printf("[PaymentScheduler] closed timed-out payment: %s", *rec.OutTradeNo)
}
