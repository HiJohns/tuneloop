package handlers

import (
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"math"
	"net/http"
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

type RenewalCalculateRequest struct {
	AdditionalDays int `json:"additional_days" binding:"required,min=1"`
}

type RenewalCalculateResponse struct {
	RenewalCost           float64                      `json:"renewal_cost"`
	OverdueBalance        float64                      `json:"overdue_balance"`
	TotalAmount           float64                      `json:"total_amount"`
	NewEndDate            string                       `json:"new_end_date"`
	MinAdditionalDays     int                          `json:"min_additional_days"`
	TierBreakdown         []services.TierSegment       `json:"tier_breakdown"`
	DailyRate             float64                      `json:"daily_rate"`
	OverdueDailyRate      float64                      `json:"overdue_daily_rate"`
	OverdueDays           int                          `json:"overdue_days"`
	PendingObligations    []services.PendingObligation `json:"pending_obligations,omitempty"`
	HasPendingObligations bool                         `json:"has_pending_obligations"`
}

type RenewalConfirmRequest struct {
	AdditionalDays int    `json:"additional_days" binding:"required,min=1"`
	OpenID         string `json:"open_id,omitempty"`
	CouponCode     string `json:"coupon_code,omitempty"` // #1744: 每次支付手动输入，可不同可不用
}

type RenewalConfirmResponse struct {
	Success bool        `json:"success"`
	Message string      `json:"message,omitempty"`
	Data    *PrepayData `json:"data,omitempty"`
}

type renewalMetadata struct {
	AdditionalDays int    `json:"additional_days"`
	OrderID        string `json:"order_id"`
	OutTradeNo     string `json:"out_trade_no"`
}

func loadOrderForRenewal(db *gorm.DB, orderID, userID string) (*models.Order, error) {
	var localUser models.User
	if err := db.Where("iam_sub = ?", userID).First(&localUser).Error; err == nil {
		userID = localUser.ID
	}
	var order models.Order
	if err := db.Where("id = ? AND user_id = ?", orderID, userID).First(&order).Error; err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			return nil, fmt.Errorf("订单不存在或无权访问")
		}
		log.Printf("[renewal] load order %s failed: %v", orderID, err)
		return nil, fmt.Errorf("读取订单失败，请稍后重试")
	}
	// GORM can't map PostgreSQL DATE → *string, read dates via raw query
	var sd, ed *string
	db.Raw("SELECT start_date::text, end_date::text FROM orders WHERE id = ?", orderID).Row().Scan(&sd, &ed)
	order.StartDate = sd
	order.EndDate = ed
	if order.Status != models.OrderStatusInLease && order.Status != models.OrderStatusExpired {
		return nil, fmt.Errorf("只有租用中或已到期的订单才能续租")
	}
	return &order, nil
}

func parseDatePtr(s *string) time.Time {
	if s == nil || *s == "" {
		return services.BusinessDateStart(time.Now())
	}
	for _, layout := range []string{"2006-01-02", time.RFC3339, "2006-01-02T15:04:05"} {
		if t, err := time.Parse(layout, *s); err == nil {
			return t
		}
	}
	return services.BusinessDateStart(time.Now())
}

func loadRenewalPricing(db *gorm.DB, order *models.Order) (baseRate float64, pricingTiers []services.PricingTierConfig, cumulativeDiscount float64) {
	var pb services.PricingBreakdown
	if order.PricingBreakdown != nil && *order.PricingBreakdown != "" {
		json.Unmarshal([]byte(*order.PricingBreakdown), &pb)
	}
	// #1734: 快照 base_daily_rent 存量为元语义（迁移遗漏），P3 后为分——
	// 统一走 helper 归一为分。
	baseRate = resolveBaseDailyRentCents(db, order, pb.BaseDailyRent)
	if baseRate <= 0 && order.MonthlyRent > 0 {
		// #1761: monthly rent is Cents (分) — daily = monthly/30, cents.
		// Previously this returned yuan (ToYuan()/30), breaking the cent
		// contract and showing ¥0.50/day for a ¥0.01/day instrument.
		baseRate = float64(order.MonthlyRent) / 30
	}
	if baseRate <= 0 {
		// #1761: final fallback — the instrument's own base_daily_rate
		// (cents). Previously a hardcoded 50 (¥0.50) masked real pricing.
		var inst models.Instrument
		if err := db.Select("base_daily_rate").Where("id = ?", order.InstrumentID).First(&inst).Error; err == nil && inst.BaseDailyRate != nil && *inst.BaseDailyRate > 0 {
			baseRate = float64(*inst.BaseDailyRate)
		}
	}
	if baseRate <= 0 {
		// #1781: snapshot base_daily_rent may be 0 (instrument base_daily_rate
		// unconfigured; daily rate lives in pricing JSON, e.g. CV-08 ¥0.01/day).
		// Recover from snapshot pricing_tiers[0].daily_rate (cents, P3-migrated).
		if len(pb.PricingTiers) > 0 && pb.PricingTiers[0].DailyRate > 0 {
			baseRate = pb.PricingTiers[0].DailyRate
		}
	}
	disc := 1.0
	for _, p := range pb.AppliedPolicies {
		if p.Type == "membership_discount" || p.Type == "promo_campaign" {
			disc *= p.Rate
		}
	}
	return baseRate, pb.PricingTiers, disc
}

func CalculateRenewal(c *gin.Context) {
	orderID := c.Param("id")
	var req RenewalCalculateRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}

	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	userID := middleware.GetUserID(ctx)

	order, err := loadOrderForRenewal(db, orderID, userID)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": err.Error()})
		return
	}
	obligations, oblErr := services.ListPendingObligations(db, order.UserID, time.Now())
	if oblErr != nil {
		log.Printf("[CalculateRenewal] obligation lookup failed for order %s: %v", orderID, oblErr)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询待补缴义务失败，请稍后重试"})
		return
	}

	startDate := parseDatePtr(order.StartDate)
	endDate := parseDatePtr(order.EndDate)
	today := services.BusinessDateStart(time.Now())

	// consumedDays = original lease term (not up to today)
	// #1761/#1762: lease_term may be stale when end_date was miscomputed at
	// order creation — prefer pricing_breakdown.rent_days (same covered-days
	// semantics as settlement C, #1743), falling back to lease_term.
	leaseTerm := order.LeaseTerm
	if leaseTerm <= 0 {
		leaseTerm = services.CalculateDays(startDate, endDate)
	}
	consumedDays := leaseTerm
	if order.PricingBreakdown != nil && *order.PricingBreakdown != "" {
		var pb struct {
			RentDays int `json:"rent_days"`
		}
		if json.Unmarshal([]byte(*order.PricingBreakdown), &pb) == nil && pb.RentDays > 0 {
			consumedDays = pb.RentDays
		}
	}
	if consumedDays < 0 {
		consumedDays = 0
	}

	// Overdue days: endDate to yesterday (today not counted toward overdue)
	var overdueDays int
	if today.After(endDate) {
		yesterday := today.AddDate(0, 0, -1)
		overdueDays = services.CalculateDays(endDate, yesterday)
		if overdueDays < 0 {
			overdueDays = 0
		}
	}

	// Minimum renewal days: when overdue, renewal must cover at least the
	// overdue period so the new end date stays after today (continuous).
	// #1997: = 逾期天数（与 OverdueDays 同口径，end_date → 昨天含终点日），
	// 使 new_end_date = end_date + N ≥ 今天。此前用 CalculateDays(endDate, today)
	// 会多算 1 天（逾期 N 天强制续 N+1，费用亦按 N+1 计）。
	minAdditionalDays := overdueDays
	if req.AdditionalDays < minAdditionalDays {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": fmt.Sprintf("续期天数至少为 %d 天（需覆盖逾期期）", minAdditionalDays),
		})
		return
	}

	baseDate := endDate
	newEndDate := baseDate.AddDate(0, 0, req.AdditionalDays)
	baseRate, pricingTiers, cumDisc := loadRenewalPricing(db, order)

	renewalCost, tierBreakdown := services.CalculateRenewalPricing(
		baseRate, pricingTiers, consumedDays, req.AdditionalDays, cumDisc,
	)

	var overdueBalance float64

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": RenewalCalculateResponse{
			RenewalCost:           renewalCost,
			OverdueBalance:        overdueBalance,
			TotalAmount:           renewalCost + overdueBalance,
			NewEndDate:            newEndDate.Format("2006-01-02"),
			MinAdditionalDays:     minAdditionalDays,
			TierBreakdown:         tierBreakdown,
			DailyRate:             baseRate,
			OverdueDailyRate:      0,
			OverdueDays:           overdueDays,
			PendingObligations:    obligations,
			HasPendingObligations: len(obligations) > 0,
		},
	})
}

func ConfirmRenewal(c *gin.Context) {
	orderID := c.Param("id")
	var req RenewalConfirmRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}

	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)
	userID := middleware.GetUserID(ctx)
	db := database.GetDB().WithContext(ctx)

	// For customer (USER) JWT, tenantID is empty — derive from the order
	if tenantID == "" {
		var ord struct{ TenantID string }
		if err := db.Table("orders").Select("tenant_id").Where("id = ?", orderID).Scan(&ord).Error; err == nil {
			tenantID = ord.TenantID
		}
	}

	order, err := loadOrderForRenewal(db, orderID, userID)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": err.Error()})
		return
	}

	startDate := parseDatePtr(order.StartDate)
	endDate := parseDatePtr(order.EndDate)
	today := services.BusinessDateStart(time.Now())
	leaseTerm := order.LeaseTerm
	if leaseTerm <= 0 {
		leaseTerm = services.CalculateDays(startDate, endDate)
	}
	consumedDays := leaseTerm
	if consumedDays < 0 {
		consumedDays = 0
	}
	// #1781: same as CalculateRenewal — extract rent_days from the pricing
	// breakdown snapshot so consumedDays reflects the actual covered period,
	// not the potentially stale lease_term.
	if order.PricingBreakdown != nil && *order.PricingBreakdown != "" {
		var pbConsumed struct {
			RentDays int `json:"rent_days"`
		}
		if json.Unmarshal([]byte(*order.PricingBreakdown), &pbConsumed) == nil && pbConsumed.RentDays > 0 {
			consumedDays = pbConsumed.RentDays
		}
	}
	baseRate, pricingTiers, cumDisc := loadRenewalPricing(db, order)

	// Minimum renewal days: must cover the overdue period (continuous).
	// #1997: 与 CalculateRenewal 一致 —— min = 逾期天数（不再 +1）。
	if today.After(endDate) {
		minAdditionalDays := services.CalculateDays(endDate, today.AddDate(0, 0, -1))
		if minAdditionalDays < 1 {
			minAdditionalDays = 1
		}
		if req.AdditionalDays < minAdditionalDays {
			c.JSON(http.StatusBadRequest, gin.H{
				"code":    40002,
				"message": fmt.Sprintf("续期天数至少为 %d 天（需覆盖逾期期）", minAdditionalDays),
			})
			return
		}
	}
	renewalCost, _ := services.CalculateRenewalPricing(
		baseRate, pricingTiers, consumedDays, req.AdditionalDays, cumDisc,
	)

	// #1744: 续期支付可手动输入优惠码（可不同、可不用）——服务端整单折扣，
	// 同 prepay 语义（waive 全免 / percent 按千分比）。
	totalAmount := renewalCost
	couponApplied := ""
	if req.CouponCode != "" {
		var coupon models.Coupon
		if err := db.Where("code = ? AND active = ?", strings.ToUpper(req.CouponCode), true).First(&coupon).Error; err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "优惠码无效"})
			return
		}
		switch coupon.Type {
		case "waive":
			totalAmount = 0
		case "percent":
			totalAmount = math.Round(renewalCost*float64(coupon.Value)/1000*100) / 100
		default:
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "优惠码无效"})
			return
		}
		couponApplied = coupon.Code
	}
	// 优惠快照回写（#1744）：记录最近一次支付使用的码 + 折扣（分）。
	// discountCents 提升作用域：record 创建后补写本笔优惠事实（#1853）。
	var discountCents models.Cents
	if couponApplied != "" {
		discountCents = models.Cents(renewalCost) - models.Cents(totalAmount)
		if discountCents < 0 {
			discountCents = 0
		}
		if err := db.Model(&models.Order{}).Where("id = ?", orderID).
			Updates(map[string]interface{}{"coupon_code": couponApplied, "coupon_discount": int64(discountCents)}).Error; err != nil {
			log.Printf("[ConfirmRenewal] failed to write coupon snapshot for order %s: %v", orderID, err)
		}
	}

	cfg := wechatpay.GetConfig()
	outTradeNo := fmt.Sprintf("renewal%s%d", uuid.New().String()[:8], time.Now().Unix())

	meta := renewalMetadata{
		AdditionalDays: req.AdditionalDays,
		OrderID:        orderID,
		OutTradeNo:     outTradeNo,
	}
	metaJSON, _ := json.Marshal(meta)
	metaStr := string(metaJSON)

	record := models.OrderPaymentRecord{
		ID:          uuid.New().String(),
		TenantID:    tenantID,
		OrgID:       &order.OrgID,
		UserID:      userID,
		OrderID:     &orderID,
		OrderType:   "renewal",
		OutTradeNo:  &outTradeNo,
		Amount:      models.Cents(totalAmount),
		Type:        "payment",
		Status:      "pending",
		RawResponse: &metaStr,
		Days:        &req.AdditionalDays, // #1802 T1: 续费天数独立持久化（RawResponse 会被微信回调覆盖）
		CreatedAt:   time.Now(),
		UpdatedAt:   time.Now(),
	}

	if err := db.Create(&record).Error; err != nil {
		log.Printf("[ConfirmRenewal] create payment record failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "支付创建失败，请重试"})
		return
	}

	// #1853: 逐笔折扣入库 — record 已落库，补写本笔优惠事实（码 + 折扣分）。
	// 无码续费（couponApplied 为空）不写，保持列默认 NULL/0。
	if couponApplied != "" {
		cc := couponApplied
		if err := db.Model(&record).Updates(map[string]interface{}{
			"coupon_code": cc, "coupon_discount": int64(discountCents),
		}).Error; err != nil {
			log.Printf("[ConfirmRenewal] failed to write payment coupon for record %s: %v", record.ID, err)
		}
	}

	// #1760: resolve openid server-side when the client omits it — the
	// frontend cannot be trusted to know the payer's openid (prepay
	// backfills it per #1678; renewal/confirm was the only missing path).
	// Empty after fallback → explicit 40002, never a 500 from WeChat.
	if req.OpenID == "" {
		req.OpenID = openidOfUser(db, userID)
	}
	if req.OpenID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "未绑定微信，请先绑定后继续"})
		return
	}

	client := wechatpay.GetClient()
	result, err := client.CreateJSAPIOrder(ctx, wechatpay.JSAPIParams{
		OutTradeNo:  outTradeNo,
		OpenID:      req.OpenID,
		TotalAmount: int64(totalAmount),
		Description: fmt.Sprintf("TuneLoop 续期 %s", orderID[:8]),
		NotifyURL:   cfg.NotifyURL,
	})
	if err != nil {
		record.Status = "failed"
		fr := err.Error()
		record.FailReason = &fr
		db.Model(&record).Updates(map[string]interface{}{"status": "failed", "fail_reason": fr})
		// #2942：上游原文只进日志（fail_reason 仍保留诊断值），用户侧固定中文文案。
		log.Printf("[Renewal] create jsapi order failed: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "创建支付记录失败，请稍后重试"})
		return
	}

	db.Model(&record).Update("prepay_id", result.PrepayID)
	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": RenewalConfirmResponse{
			Success: true,
			Data: &PrepayData{
				OutTradeNo: outTradeNo,
				PrepayID:   result.PrepayID,
				AppID:      cfg.AppID,
				TimeStamp:  result.TimeStamp,
				NonceStr:   result.NonceStr,
				Package:    result.Package,
				SignType:   result.SignType,
				PaySign:    result.Sign,
			},
		},
	})
}

func applyRenewalSideEffects(tx *gorm.DB, record *models.OrderPaymentRecord, now time.Time) error {
	var meta renewalMetadata
	if record.RawResponse != nil && *record.RawResponse != "" {
		if err := json.Unmarshal([]byte(*record.RawResponse), &meta); err != nil {
			return err
		}
	}
	// #1802 T1: 续费天数从独立 Days 列读取（RawResponse 被微信回调覆盖后
	// 不再可靠）；历史记录无 Days 时 fallback 到 RawResponse meta。
	additionalDays := 0
	if record.Days != nil {
		additionalDays = *record.Days
	} else if meta.AdditionalDays > 0 {
		additionalDays = meta.AdditionalDays
	}
	orderID := meta.OrderID
	if orderID == "" && record.OrderID != nil {
		orderID = *record.OrderID
	}
	if orderID == "" || additionalDays <= 0 {
		return fmt.Errorf("invalid renewal metadata")
	}

	var order models.Order
	if err := tx.Where("id = ?", orderID).First(&order).Error; err != nil {
		return err
	}
	oldEndDate := ""
	if order.EndDate != nil {
		oldEndDate = *order.EndDate
	}

	// Renewal continues from the original end date (not from today), so an
	// overdue order's new end date = end_date + additional_days (continuous).
	endDate := parseDatePtr(order.EndDate)
	newEndDate := endDate.AddDate(0, 0, additionalDays)
	newEndDateStr := newEndDate.Format("2006-01-02")

	if err := tx.Model(&order).Updates(map[string]interface{}{
		"end_date":   newEndDateStr,
		"status":     models.OrderStatusInLease,
		"updated_at": now,
	}).Error; err != nil {
		return err
	}

	// #2282 P4a：pricing_breakdown 创建后只读——续租仅追加 term_version。
	// 续期档位段（分语义）写入版本，供审计/结算区间核对。
	termSegmentsJSON := "[]"
	termTotalCents := record.Amount
	if order.PricingBreakdown != nil && *order.PricingBreakdown != "" {
		var pb services.PricingBreakdown
		if err := json.Unmarshal([]byte(*order.PricingBreakdown), &pb); err == nil {
			offset := pb.RentDays
			if usedDays, _, ok := termVersionTotals(tx, orderID); ok {
				offset = usedDays
			}
			segs := services.ComputeTierSegmentsFromOffset(offset, additionalDays, pb.PricingTiers)
			cumulativeDiscount := 1.0
			for _, p := range pb.AppliedPolicies {
				if (p.Type == "membership_discount" || p.Type == "promo_campaign") && p.Rate > 0 {
					cumulativeDiscount *= p.Rate
				}
			}
			total := 0.0
			for i := range segs {
				s := &segs[i]
				s.Rate = pb.BaseDailyRent
				s.Discount = s.Discount * cumulativeDiscount
				s.Subtotal = s.Rate * s.Discount * float64(s.Days)
				total += s.Subtotal
			}
			if b, err := json.Marshal(segs); err == nil {
				termSegmentsJSON = string(b)
				// #2282 P4a：版本金额 = 档位段合计（租金口径，分）；现金实付见支付流水。
				termTotalCents = models.Cents(math.Round(total))
			}
		}
	}

	// Update cash_paid / prepaid_points_used with renewal payment
	renewalAmount := record.Amount
	if record.Status == "paid" && renewalAmount > 0 {
		if err := addOrderCashPaid(tx, orderID, renewalAmount); err != nil {
			log.Printf("[Renewal] add cash_paid failed for order %s: %v", orderID, err)
		}
	}

	// #2282 P4a：追加不可变期限版本（pricing_breakdown 的读切换在 P4b 完成前暂保留）
	var lastVer int
	tx.Model(&models.OrderTermVersion{}).Where("order_id = ?", orderID).
		Select("COALESCE(MAX(version),0)").Scan(&lastVer)
	termStart := oldEndDate
	tv := models.OrderTermVersion{
		OrderID: orderID, Version: lastVer + 1, StartDate: &termStart, EndDate: &newEndDateStr,
		Days: additionalDays, TierSegments: termSegmentsJSON, TotalAmount: termTotalCents,
	}
	if record.ID != "" {
		tv.PaymentRecordID = &record.ID
	}
	if err := tx.Create(&tv).Error; err != nil {
		log.Printf("[Renewal] insert term_version failed for order %s: %v", orderID, err)
	}

	// 续期是顾客主动发起（续期页选天数 + 微信支付），日志须归属支付人
	// （record.UserID = iam_sub），否则订单详情显示 "system"（误标系统操作）。
	operatorID := record.UserID
	tx.Create(&models.OrderLog{
		OrderID:    orderID,
		Event:      "renewed",
		OperatorID: &operatorID,
		CreatedAt:  now,
	})

	tx.Create(&models.OrderLog{
		OrderID:    orderID,
		Event:      fmt.Sprintf("续期 %d 天, 新到期日 %s", additionalDays, newEndDateStr),
		OperatorID: &operatorID,
		CreatedAt:  now,
	})

	// Query instrument SN so the notification identifies the instrument.
	instrumentLabel := ""
	if order.InstrumentID != "" {
		var inst models.Instrument
		if err := tx.Where("id = ?", order.InstrumentID).First(&inst).Error; err == nil {
			if inst.SN != "" {
				instrumentLabel = inst.SN
			}
			if inst.CategoryName != "" {
				instrumentLabel = fmt.Sprintf("%s（%s）", instrumentLabel, inst.CategoryName)
			}
		}
	}
	if instrumentLabel == "" {
		instrumentLabel = orderID[:8]
	}

	// #1742: record.UserID stores the JWT sub (prepay-time GetUserID), but
	// notification.user_id must be the LOCAL users.id — reverse lookup via
	// iam_sub; skip the notification when no local user exists.
	notified := false
	var renewalUser models.User
	if err := tx.Where("iam_sub = ?", record.UserID).First(&renewalUser).Error; err == nil {
		tx.Create(&models.Notification{
			TenantID:   record.TenantID,
			OrgID:      order.OrgID,
			Audience:   models.NotificationAudienceCustomer,
			UserID:     renewalUser.ID,
			Type:       "renewal",
			Title:      "续期成功",
			Content:    fmt.Sprintf("乐器 %s 续期 %d 天成功，新到期日：%s", instrumentLabel, additionalDays, newEndDateStr),
			RefID:      orderID,
			RefType:    "order",
			ActionType: "order",
			ActionData: strPtr(fmt.Sprintf(`{"order_id":"%s"}`, orderID)),
			Status:     "unread",
			CreatedAt:  now,
		})
		notified = true
	}
	if !notified {
		log.Printf("[applyRenewalSideEffects] no local user for iam_sub %s — skip renewal notification", record.UserID)
	}

	// Re-evaluate membership level after renewal payment
	if err := services.CheckAndUpgradeLevel(record.UserID, nil); err != nil {
		log.Printf("[applyRenewalSideEffects] membership level check failed: %v", err)
	}

	return nil
}
