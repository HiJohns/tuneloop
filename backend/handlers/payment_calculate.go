package handlers

import (
	"context"
	"encoding/json"
	"github.com/google/uuid"
	"log"
	"math"
	"net/http"

	"tuneloop-backend/bindmsg"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
)

type PaymentCalculateRequest struct {
	Type string `json:"type" binding:"required"`
	ID   string `json:"id"`
}

type PaymentCalculateResponse struct {
	Type    string                 `json:"type"`
	Title   string                 `json:"title"`
	Amount  float64                `json:"amount"`
	Wallet  *WalletInfo            `json:"wallet"`
	Details map[string]interface{} `json:"details,omitempty"`
}

type WalletInfo struct {
	PromoPoints   float64 `json:"promo_points"`    // cents (1 点 = 1 分, #1757)
	MaxGiftRatio  float64 `json:"max_gift_ratio"`  // ratio, unchanged
	MaxGiftAmount float64 `json:"max_gift_amount"` // cents
}

func CalculatePayment(c *gin.Context) {
	var req PaymentCalculateRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}

	ctx := c.Request.Context()
	userID := middleware.GetUserID(ctx)
	tenantID := middleware.GetTenantID(ctx)
	db := database.GetDB().WithContext(ctx)

	// #2110: 本端点各类型均需订单 id——空/非法 uuid 会在查询时空转 22P02，
	// 统一前置校验并给出可读 40002（前端据此提示"支付数据不存在"）。
	switch req.Type {
	case "rent", "repair_service", "repair", "requote", "damage", "refund", "deposit-refund", "renewal", "payment_shortfall":
		if _, err := uuid.Parse(req.ID); err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "支付数据不存在，请返回后重新进入"})
			return
		}
	}

	var resp PaymentCalculateResponse
	resp.Type = req.Type

	wallet, err := getWalletInfo(ctx, db, userID, tenantID, 0)
	if err != nil {
		log.Printf("[CalculatePayment] wallet error: %v", err)
	}
	resp.Wallet = wallet

	switch req.Type {
	case "rent":
		// #2327 D5/D12: 未通过信用评估的 reduced/zero 订单不得进入支付确认页
		// （PAYSCORE_ENFORCE=false 时放行，保持现有行为）。
		if err := creditGateError(db, req.ID); err != nil {
			failCreditGate(c, err)
			return
		}
		loadRentPayment(db, userID, req.ID, &resp)
	case "repair_service":
		// #2096: 服务流维修单（repair_services，type='service'）— 报价明细 +
		// 当前应付（repairServicePaymentAmount 权威），供标准支付页渲染明细/优惠码
		loadRepairServicePayment(db, userID, req.ID, &resp)
	case "repair", "requote":
		loadRepairPayment(db, req.ID, req.Type, &resp)
	case "damage":
		loadDamagePayment(db, req.ID, &resp)
	case "refund":
		loadRefundPayment(db, req.ID, &resp)
	case "deposit-refund":
		loadDepositRefund(db, req.ID, &resp)
	case "renewal":
		loadRenewalPayment(db, req.ID, &resp)
	case "payment_shortfall":
		if msg := loadShortfallPayment(db, req.ID, &resp); msg != "" {
			// #1785: explicit error instead of a silent HTTP 200 + Amount:0.
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": msg})
			return
		}
	default:
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "不支持的计算类型，请检查后重试"})
		return
	}

	if resp.Wallet != nil && resp.Amount > 0 {
		resp.Wallet.MaxGiftAmount = math.Floor(resp.Amount*resp.Wallet.MaxGiftRatio*100) / 100
	}

	// #3164：租金支付预览**不拦截**（拦了用户看不到金额），只回显协议状态供 UI 引导；
	// 真正的门禁在 PayOrder / PrepayOrder（D3）。Rev 3（Bug 4）：判定失败（DB 错误）
	// 不得回显猜测态（会把「查询失败」显示成可支付）→ 显式 500。
	if req.Type == "rent" && req.ID != "" {
		var order models.Order
		if err := db.Select("id", "status", "deposit_tier").Where("id = ?", req.ID).First(&order).Error; err == nil {
			required, status, agErr := AgreementStatusFor(db, &order)
			if agErr != nil {
				log.Printf("[Agreement] calculate payment agreement status failed: order=%s err=%v", req.ID, agErr)
				c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": agreementStateErrorMsg})
				return
			}
			if resp.Details == nil {
				resp.Details = map[string]interface{}{}
			}
			resp.Details["agreement_required"] = required
			resp.Details["agreement_status"] = status
			resp.Details["agreement_can_pay"] = !required || status == models.AgreementStatusApproved
		}
	}

	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": resp})
}

// getWalletInfo 解析「我自己那行」users 记录并计算钱包信息。
//
// #2621 身份查询：users 行用身份句柄（`users.tenant_id` 是 IAM 关系的本地缓存，
// 可能 ≠ JWT tid，自动租户 scope 不适用于自查询）；礼品策略 / 积分策略等**域查询**
// 仍用调用方句柄 `db`（隔离不放宽）。
func getWalletInfo(ctx context.Context, db *gorm.DB, userID, tenantID string, amount float64) (*WalletInfo, error) {
	var user models.User
	if err := db.WithContext(database.IdentityCtx(ctx)).Where("iam_sub = ?", userID).First(&user).Error; err != nil {
		return nil, err
	}

	// Gift policy per membership level (default row fallback) (#1605, L-05).
	// Old points_policies max_pay_ratio remains a fallback for legacy configs.
	maxGiftRatio := 0.3
	if policy := services.GetGiftPolicyByLevel(db, levelIDOrZero(user.MembershipLevelID)); policy != nil {
		maxGiftRatio = policy.PayRatio
	} else {
		policies, err := queryApplicablePointsPolicies(db, tenantID, "")
		if err == nil && len(policies) > 0 {
			maxGiftRatio = policies[0].MaxPayRatio
		}
	}

	// #1983 阶段 2：钱包余额 = 未过期批次 SUM（users.promo_points 快照已废弃）。
	balance, err := services.GetUserPointsBalance(db, user.ID)
	if err != nil {
		return nil, err
	}

	return &WalletInfo{
		PromoPoints:   float64(balance),
		MaxGiftRatio:  maxGiftRatio,
		MaxGiftAmount: math.Floor(amount * maxGiftRatio * 100 / 100),
	}, nil
}

// levelIDOrZero dereferences an optional membership level ID.
func levelIDOrZero(id *int) int {
	if id == nil {
		return 0
	}
	return *id
}

func loadRentPayment(db *gorm.DB, userID, id string, resp *PaymentCalculateResponse) {
	var order models.Order
	if err := db.Where("id = ?", id).First(&order).Error; err != nil {
		return
	}
	resp.Title = "租赁支付"
	resp.Amount = 0
	if order.PricingBreakdown != nil && *order.PricingBreakdown != "" {
		var pb map[string]interface{}
		if json.Unmarshal([]byte(*order.PricingBreakdown), &pb) == nil {
			if v, ok := pb["total_amount"].(float64); ok {
				resp.Amount = v // cents (P3 契约)
			}
		}
	}
	// #1758: Deposit/ShippingFee are Cents — add directly (cents), never
	// ToYuan() (yuan) which mixed units (3 分 + 0.01 元 = 3.01 元 → 多扣).
	resp.Amount += float64(order.Deposit + order.ShippingFee)
	if order.PricingBreakdown != nil && *order.PricingBreakdown != "" {
		details := map[string]interface{}{
			"pricing_breakdown": *order.PricingBreakdown,
			"deposit":           float64(order.Deposit),
			"shipping_fee":      float64(order.ShippingFee),
			"total":             resp.Amount,
		}
		// #2352 Rev.2 D3: 支付页自选档位所需的快照（全额/差额/当前档）。
		details["deposit_tier"] = order.DepositTier
		if order.DepositFull != nil {
			details["deposit_full"] = float64(*order.DepositFull)
		}
		if order.DepositReduced != nil {
			details["deposit_reduced"] = float64(*order.DepositReduced)
		}
		resp.Details = details
	}
}

// loadRepairServicePayment 服务流维修单（#2096）：明细 items + 当前应付（服务端权威）。
// 供标准支付页（Payment.jsx repair_service 分支）渲染明细与优惠码确认。
func loadRepairServicePayment(db *gorm.DB, userID, id string, resp *PaymentCalculateResponse) {
	var req models.RepairRequest
	if err := db.Where("id = ? AND type = ?", id, repairServiceTypeVal).First(&req).Error; err != nil {
		return
	}
	if req.UserID != userID {
		return // 非本人详情不回显（403 语义由支付动作端点承担）
	}
	// #2122：结算后待补缴（实际物流费 > 预估）→ 支付页展示「物流费补缴」按补缴记录额支付
	if req.Status == models.RepairReqStatusClosed {
		var rec models.OrderPaymentRecord
		if err := db.Where("order_id = ? AND order_type = ? AND type = ? AND status = ? AND method = ?",
			req.ID, "repair", "payment", "pending", "shortfall").Order("created_at DESC").First(&rec).Error; err == nil {
			resp.Title = "物流费补缴"
			resp.Amount = float64(rec.Amount)
			resp.Details = map[string]interface{}{
				"items": []map[string]interface{}{{"label": "物流费补缴", "amount": float64(rec.Amount)}},
				"total": float64(rec.Amount),
			}
			return
		}
		return // closed 且无待补缴 → 不可支付
	}
	amount, msg := repairServicePaymentAmount(&req)
	if msg != "" {
		return // prepay 同款守卫：不可支付态让支付页以错误呈现
	}
	resp.Title = "维修服务支付"
	resp.Amount = float64(amount)
	repair := models.FromYuan(0)
	var materials, logistics models.Cents
	if req.QuoteRepairCents != nil {
		repair = *req.QuoteRepairCents
	}
	if req.QuoteMaterialCents != nil {
		materials = *req.QuoteMaterialCents
	}
	if req.QuoteLogisticsCents != nil {
		logistics = *req.QuoteLogisticsCents
	}
	items := []map[string]interface{}{
		{"label": "修理费", "amount": float64(repair)},
	}
	if materials > 0 {
		items = append(items, map[string]interface{}{"label": "料钱", "amount": float64(materials)})
	}
	items = append(items, map[string]interface{}{"label": "物流费预估", "amount": float64(logistics)})
	if req.Status == models.RepairReqStatusAdjustPending {
		items = append(items, map[string]interface{}{"label": "加价补差", "amount": float64(amount)})
	}
	resp.Details = map[string]interface{}{
		"items": items,
		"total": float64(amount),
	}
}

func loadRepairPayment(db *gorm.DB, id, ptype string, resp *PaymentCalculateResponse) {
	var req models.RepairRequest
	if err := db.Where("id = ?", id).First(&req).Error; err != nil {
		return
	}
	if req.AcceptedQuoteID == nil {
		return
	}
	var quote models.RepairQuote
	if err := db.Where("id = ?", req.AcceptedQuoteID).First(&quote).Error; err != nil {
		return
	}
	if ptype == "requote" {
		resp.Title = "维修工单增补差价"
		newTotal := quote.MaterialFee + quote.ServiceFee + quote.LogisticsFee
		paid := models.Cents(0)
		if req.PaidAmount != nil {
			paid = *req.PaidAmount
		}
		// #1758: cents contract (previously ToYuan → yuan mixed units).
		resp.Amount = math.Max(0, float64(newTotal-paid))
		resp.Details = map[string]interface{}{}

		// Old quote (the previously accepted quote, before the requote) for
		// the receipt comparison view (#1577).
		var oldQuote models.RepairQuote
		if err := db.Where("repair_request_id = ? AND id != ? AND status = ?", req.ID, quote.ID, "accepted").
			Order("created_at DESC").First(&oldQuote).Error; err == nil {
			oldTotal := oldQuote.MaterialFee + oldQuote.ServiceFee + oldQuote.LogisticsFee
			resp.Details["old_quote"] = map[string]interface{}{
				"material_fee":  float64(oldQuote.MaterialFee),
				"service_fee":   float64(oldQuote.ServiceFee),
				"logistics_fee": float64(oldQuote.LogisticsFee),
				"total":         float64(oldTotal),
			}
		}
	} else {
		resp.Title = "维修工单支付"
		// #1758: cents contract (previously ToYuan → yuan).
		resp.Amount = float64(quote.MaterialFee + quote.ServiceFee + quote.LogisticsFee)
		resp.Details = map[string]interface{}{}
	}
	resp.Details["material_fee"] = float64(quote.MaterialFee)
	resp.Details["service_fee"] = float64(quote.ServiceFee)
	resp.Details["logistics_fee"] = float64(quote.LogisticsFee)
	resp.Details["total"] = resp.Amount
}

func loadDamagePayment(db *gorm.DB, id string, resp *PaymentCalculateResponse) {
	// #1854: id 兼容——先按 report.id 查，未命中按 lease_id 查最新 report（存量通知 actionData 仅含 order_id）
	var report models.DamageReport
	if err := db.Where("id = ?", id).First(&report).Error; err != nil {
		// 按 lease_id 回退（id 当 order_id）
		if err2 := db.Where("lease_id = ?", id).Order("created_at DESC").First(&report).Error; err2 != nil {
			return
		}
	}
	damageAmount := models.Cents(0)
	if report.DamageAmount != nil {
		damageAmount = *report.DamageAmount
	}
	var order models.Order
	if err := db.Where("id = ?", report.LeaseID).First(&order).Error; err != nil {
		return
	}

	// #1854：净缺口口径（damage + 折后租金 + 物流 − 已付），与 damageData.shortfall 同源
	damageYuan := damageAmount.ToYuan()
	refund, actualRent, paidTotal := computeDamageRefund(db, order, damageYuan)
	shippingFee := order.ShippingFee.ToYuan()
	payAmountYuan := damageYuan + actualRent + shippingFee - paidTotal
	if payAmountYuan < 0 {
		payAmountYuan = 0
	}
	payAmount := models.FromYuan(payAmountYuan)

	resp.Title = "定损赔偿"
	resp.Amount = float64(payAmount)
	resp.Details = map[string]interface{}{
		"paid_breakdown": map[string]float64{
			"actual_rent": actualRent,
			"shipping":    shippingFee,
			"paid_total":  paidTotal,
			"refund":      refund,
		},
		"damage_amount":     float64(damageAmount),
		"deposit_deduction": math.Min(float64(order.Deposit), float64(damageAmount)),
		"pay_amount":        payAmount,
	}
}

func loadRefundPayment(db *gorm.DB, id string, resp *PaymentCalculateResponse) {
	var settlement models.Settlement
	if err := db.Where("id = ?", id).First(&settlement).Error; err != nil {
		// Fallback: cancelled-order refund (cancel-by-customer flow has no
		// settlement record — refund the full original payment).
		loadCancelledOrderRefund(db, id, resp)
		return
	}
	resp.Title = "结算退款"
	// #1758: cents contract (previously ToYuan → yuan).
	resp.Amount = float64(settlement.CashRefundable)
	details := map[string]interface{}{
		"cash_refundable":  float64(settlement.CashRefundable),
		"prepaid_refunded": float64(settlement.PrepaidRefunded),
		"gift_refunded":    float64(settlement.GiftPointsRefunded),
	}
	// Pass through gift policy info from the settlement breakdown for
	// receipt display: A1 (gift cap at refund time) and pay_ratio (L-06).
	if settlement.Breakdown != "" {
		var bd map[string]interface{}
		if json.Unmarshal([]byte(settlement.Breakdown), &bd) == nil {
			if v, ok := bd["gift_cap"].(float64); ok {
				details["gift_cap"] = v
			}
			if v, ok := bd["pay_ratio"].(float64); ok {
				details["pay_ratio"] = v
			}
		}
	}
	resp.Details = details
}

// loadCancelledOrderRefund serves the refund page after cancel-by-customer:
// the full original payment is refunded via original channels
// (cash → WeChat original-path, prepaid/gift → wallet).
func loadCancelledOrderRefund(db *gorm.DB, id string, resp *PaymentCalculateResponse) {
	var order models.Order
	if err := db.Where("id = ? AND status = ?", id, models.OrderStatusCancelled).First(&order).Error; err != nil {
		return
	}
	// #1758: cents contract — all payment fields stay cents (frontend /100).
	// #2281：现金部分以账本净额为准（无流水旧单回退缓存）。
	cashPaid := effectiveCashPaid(db, order)
	total := float64(cashPaid + order.PrepaidPointsUsed + order.GiftPointsUsed)
	resp.Title = "取消订单退款"
	resp.Amount = total
	resp.Details = map[string]interface{}{
		"total_paid":       total,
		"cash_paid":        float64(cashPaid),
		"prepaid_used":     float64(order.PrepaidPointsUsed),
		"gift_used":        float64(order.GiftPointsUsed),
		"total_refund":     total,
		"cash_refundable":  float64(cashPaid),
		"prepaid_refunded": float64(order.PrepaidPointsUsed),
		"gift_refunded":    float64(order.GiftPointsUsed),
		"cancel_refund":    true,
	}
}

func loadDepositRefund(db *gorm.DB, id string, resp *PaymentCalculateResponse) {
	var order models.Order
	if err := db.Where("id = ?", id).First(&order).Error; err != nil {
		return
	}
	resp.Title = "押金退款"
	// #1758: cents contract (previously ToYuan → yuan).
	resp.Amount = float64(order.Deposit)
	resp.Details = map[string]interface{}{
		"deposit":  float64(order.Deposit),
		"refunded": order.DepositRefunded,
	}
}

func loadRenewalPayment(db *gorm.DB, id string, resp *PaymentCalculateResponse) {
	var record models.OrderPaymentRecord
	if err := db.Where("order_id = ? AND order_type = ? AND type = ?", id, "renewal", "payment").Order("created_at desc").First(&record).Error; err != nil {
		return
	}
	resp.Title = "续期支付"
	// #1758: record.Amount is Cents — pass through as cents (frontend /100).
	resp.Amount = float64(record.Amount)
	// 支付确认页需展示续期支付明细（此前 details 缺失 → 确认页明细面板空白）。
	// 明细以 record 为准（Days + Amount，分契约）；续期天数在 confirm 时持久化
	// 到 Days 列（#1802 T1），金额取服务端已算好的续期费。
	days := 0
	if record.Days != nil {
		days = *record.Days
	}
	resp.Details = map[string]interface{}{
		"days":         days,
		"renewal_cost": float64(record.Amount),
		"total":        float64(record.Amount),
	}
}

// loadShortfallPayment (#1746/#1748 L-04C 流程 3)：总账补缴支付确认页数据。
// 金额与明细全部来自服务端（补缴记录 + computeSettlement），前端禁止自算。
// #1785: returns a non-empty error message on failure (order/shortfall missing
// or no payable shortfall) so the caller can surface an explicit 40002 instead
// of silently returning HTTP 200 with Amount:0.
func loadShortfallPayment(db *gorm.DB, id string, resp *PaymentCalculateResponse) string {
	var order models.Order
	if err := db.Where("id = ?", id).First(&order).Error; err != nil {
		return "补缴单不存在"
	}
	var record models.OrderPaymentRecord
	if err := db.Where("order_id = ? AND order_type = ? AND status = ?", order.ID, "payment_shortfall", "pending").
		Order("created_at desc").First(&record).Error; err != nil {
		return "补缴单不存在"
	}
	result := computeSettlement(order, db)
	if result.PayableShortfall <= 0 {
		return "无需补缴"
	}
	resp.Title = "补缴差额"
	// #1758: cents contract — record.Amount and settlement fields are Cents;
	// payable shortfall from computeSettlement is yuan → convert to cents.
	resp.Amount = float64(record.Amount)
	resp.Details = map[string]interface{}{
		"shortfall_amount": float64(record.Amount),
		"rent":             result.RentPayable * 100,
		"shipping_fee":     float64(order.ShippingFee),
		"overdue_fee":      result.OverdueChargesTotal * 100,
		"damage_amount":    result.DamageDeducted * 100,
		"paid_total":       float64(effectiveCashPaid(db, order) + order.PrepaidPointsUsed + order.GiftPointsUsed),
	}
	return ""
}
