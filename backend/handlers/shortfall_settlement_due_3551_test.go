package handlers

// #3551: 补缴支付成功后不得把应付费用误判为超收并自动退回。
// 应结金额以落库 settlement.Breakdown 快照（cash_paid - net_cash）为准，
// 旧结算/无 Breakdown 逐级兼容回退。

import (
	"context"
	"fmt"
	"testing"
	"time"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/services/wechatpay"

	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
)

type shortfall3551RefundStub struct {
	wechatpay.Client
	calls  int
	params wechatpay.RefundParams
}

func (s *shortfall3551RefundStub) Refund(_ context.Context, p wechatpay.RefundParams) (*wechatpay.RefundResult, error) {
	s.calls++
	s.params = p
	return &wechatpay.RefundResult{RefundID: fmt.Sprintf("wx-3551-%d", s.calls)}, nil
}

func seedShortfall3551Order(t *testing.T, db *gorm.DB, shippingFee, additionalShippingFee float64) (models.Order, string) {
	t.Helper()
	tenantID := uuid.NewString()
	orgID := tenantID
	userID := uuid.NewString()
	instrumentID := uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: userID, IAMSub: userID, TenantID: tenantID, OrgID: orgID,
		Username: "sf3551-" + userID[:8], Status: "active",
	}).Error)

	pb := &services.PricingBreakdown{
		BaseDailyRent:  1,
		RentDays:       1,
		FinalDailyRent: 1,
		TotalAmount:    1,
		Deposit:        0,
		ShippingFee:    shippingFee,
		PricingTiers: []services.PricingTierConfig{
			{DaysMax: 1, DiscountPercent: 0, DailyRate: 1},
		},
		TierSegments: []services.TierSegment{
			{Tier: 1, Days: 1, Rate: 1, Discount: 1, Subtotal: 1},
		},
		AppliedPolicies: []services.AppliedPolicy{{Type: "tier_discount", PlanName: "阶梯折扣"}},
	}
	pbJSON := services.FormatPricingBreakdownJSON(pb)

	start := time.Date(2026, 8, 1, 0, 0, 0, 0, time.UTC)
	end := start
	ret := start.Add(12 * time.Hour)
	order := models.Order{
		ID: uuid.NewString(), TenantID: tenantID, OrgID: orgID,
		UserID: userID, InstrumentID: instrumentID,
		Level: "entry", LeaseTerm: 1,
		Deposit: 0, ShippingFee: models.FromYuan(shippingFee), CashPaid: models.FromYuan(1),
		Status:           models.OrderStatusCompleted,
		StartDate:        strPtr(start.Format("2006-01-02")),
		EndDate:          strPtr(end.Format("2006-01-02")),
		DeliveredAt:      &start,
		ReturnedAt:       &ret,
		PricingBreakdown: &pbJSON,
	}
	testfixtures.SeedUserFK(t, db, order.UserID, order.TenantID, order.OrgID)
	testfixtures.SeedInstrumentFK(t, db, instrumentID, tenantID, orgID)
	testfixtures.SeedOrderParents(t, db, &order)
	require.NoError(t, db.Create(&order).Error)

	outTradeNo := "sf3551" + uuid.NewString()[:20]
	require.NoError(t, db.Create(&models.OrderPaymentRecord{
		ID: uuid.NewString(), TenantID: tenantID, UserID: userID, OrderID: &order.ID,
		OutTradeNo: &outTradeNo, OrderType: "rent", Amount: models.FromYuan(1),
		Type: "payment", Status: "paid",
	}).Error)

	// 乐器先置于 rented，补缴回调后应恢复 available。
	require.NoError(t, db.Model(&models.Instrument{}).Where("id = ?", instrumentID).
		Update("stock_status", models.StockStatusRented).Error)

	require.NoError(t, db.Create(&models.DamageReport{
		ID: uuid.NewString(), TenantID: tenantID, OrgID: orgID,
		LeaseID: order.ID, InstrumentID: instrumentID, UserID: userID,
		DepositDeducted:       models.FromYuan(0.1),
		AdditionalShippingFee: models.FromYuan(additionalShippingFee),
		Status:                "completed",
	}).Error)

	return order, instrumentID
}

func TestShortfallSettlement3551_Flow(t *testing.T) {
	cases := []struct {
		name               string
		orderShipping      float64
		additionalShipping float64
	}{
		{name: "order_shipping", orderShipping: 0.1, additionalShipping: 0},
		{name: "additional_shipping", orderShipping: 0, additionalShipping: 0.1},
	}

	var totalRefundRecords, totalRefundCalls, totalCashRefundable, totalPending int
	refundStatusCompleted, orderStatusCompleted, instrumentUnchanged := 0, 0, 0

	for _, c := range cases {
		c := c
		t.Run(c.name, func(t *testing.T) {
			stub := &shortfall3551RefundStub{}
			wechatpay.SetClientForTesting(stub, &wechatpay.Config{
				NotifyURL: "http://localhost/notify", RefundNotifyURL: "http://localhost/notify",
			})
			t.Cleanup(wechatpay.ResetGlobalForTesting)

			db := testfixtures.SetupTestDB(t)
			order, instrumentID := seedShortfall3551Order(t, db, c.orderShipping, c.additionalShipping)

			_, err := executeRefund(db, order)
			require.NoError(t, err)

			var st models.Settlement
			require.NoError(t, db.Where("order_id = ?", order.ID).First(&st).Error)
			assert.Equal(t, "completed", st.RefundStatus, "无现金退款侧 → refund_status completed; shortfall pending does not block")

			var shortfall models.OrderPaymentRecord
			require.NoError(t, db.Where("order_id = ? AND order_type = ?", order.ID, "payment_shortfall").
				First(&shortfall).Error)
			assert.Equal(t, "pending", shortfall.Status)
			assert.Equal(t, models.FromYuan(0.2), shortfall.Amount, "补缴金额 ¥0.2 = 20 分")

			// 模拟微信支付回调：记录置 paid → 执行副作用闭环。
			shortfall.Status = "paid"
			require.NoError(t, db.Save(&shortfall).Error)
			require.NoError(t, applySideEffects(db, &shortfall, time.Now()))

			var after models.Order
			require.NoError(t, db.Where("id = ?", order.ID).First(&after).Error)
			assert.Equal(t, models.OrderStatusCompleted, after.Status)
			assert.Equal(t, models.Cents(120), after.CashPaid, "¥1.0 + 补缴 ¥0.2 = 120 分")

			var stAfter models.Settlement
			require.NoError(t, db.Where("order_id = ?", order.ID).First(&stAfter).Error)
			assert.Equal(t, "completed", stAfter.RefundStatus, "补缴仅补齐应付 → 结算完成，无退款")
			assert.Equal(t, models.Cents(0), stAfter.CashRefundable)

			var refunds int64
			require.NoError(t, db.Model(&models.OrderRefundRecord{}).
				Where("order_id = ? AND reason = ?", order.ID, "补缴超收退款").Count(&refunds).Error)
			assert.Equal(t, int64(0), refunds, "补缴仅补齐应付不得生成超收退款流水")
			assert.Equal(t, 0, stub.calls, "补缴仅补齐应付不得调用微信退款")

			var pending int64
			require.NoError(t, db.Model(&models.OrderPaymentRecord{}).
				Where("order_id = ? AND order_type = ? AND status = ?", order.ID, "payment_shortfall", "pending").
				Count(&pending).Error)
			assert.Equal(t, int64(0), pending, "pending 补缴记录应全部关闭")

			var inst models.Instrument
			require.NoError(t, db.Where("id = ?", instrumentID).First(&inst).Error)
			assert.Equal(t, models.StockStatusRented, inst.StockStatus, "#3710 callback must not mutate stock_status")

			totalRefundRecords += int(refunds)
			totalRefundCalls += stub.calls
			totalCashRefundable += int(stAfter.CashRefundable)
			totalPending += int(pending)
			if stAfter.RefundStatus == "completed" {
				refundStatusCompleted++
			}
			if after.Status == models.OrderStatusCompleted {
				orderStatusCompleted++
			}
			if inst.StockStatus == models.StockStatusRented {
				instrumentUnchanged++
			}
		})
	}

	if refundStatusCompleted == len(cases) {
		refundStatusCompleted = 1
	} else {
		refundStatusCompleted = 0
	}
	if orderStatusCompleted == len(cases) {
		orderStatusCompleted = 1
	} else {
		orderStatusCompleted = 0
	}
	if instrumentUnchanged == len(cases) {
		instrumentUnchanged = 1
	} else {
		instrumentUnchanged = 0
	}

	fmt.Printf("SHORTFALL_REFUND_RECORDS=%d\n", totalRefundRecords)
	fmt.Printf("SHORTFALL_REFUND_CALLS=%d\n", totalRefundCalls)
	fmt.Printf("SETTLEMENT_REFUND_STATUS_COMPLETED=%d\n", refundStatusCompleted)
	fmt.Printf("ORDER_STATUS_COMPLETED=%d\n", orderStatusCompleted)
	fmt.Printf("CASH_REFUNDABLE_CENTS=%d\n", totalCashRefundable)
	fmt.Printf("PENDING_SHORTFALL_LEFT=%d\n", totalPending)
	fmt.Printf("INSTRUMENT_UNCHANGED=%d\n", instrumentUnchanged)
}

func TestShortfallSettlement3551_Due(t *testing.T) {
	var dueIssue, excessIssue, dueAdditionalShipping, dueDiscounted, dueLegacyFallback models.Cents

	cases := []struct {
		name    string
		st      models.Settlement
		order   models.Order
		want    models.Cents
		onValue func(models.Cents)
	}{
		{
			name: "snapshot_issue",
			st: models.Settlement{
				ActualRentAmount: models.Cents(100),
				Breakdown:        `{"cash_paid":100,"net_cash":-20,"damage_deducted":10,"deposit_deducted_shipping":10}`,
			},
			order: models.Order{CashPaid: 120, ShippingFee: 10},
			want:  120,
			onValue: func(v models.Cents) {
				dueIssue = v
				excess := models.Cents(120) - v
				if excess < 0 {
					excess = 0
				}
				excessIssue = excess
			},
		},
		{
			name: "legacy_additional_shipping_damage",
			st: models.Settlement{
				ActualRentAmount: models.Cents(100),
				Breakdown:        `{"rent_payable":100,"damage_deducted":10,"deposit_deducted_shipping":10}`,
			},
			order:   models.Order{CashPaid: 120, ShippingFee: 0},
			want:    120,
			onValue: func(v models.Cents) { dueAdditionalShipping = v },
		},
		{
			name: "legacy_discounted",
			st: models.Settlement{
				ActualRentAmount: models.Cents(120),
				Breakdown:        `{"segment_model":true,"discounted_rent":90,"overdue_fee":0,"damage_deducted":10,"deposit_deducted_shipping":0}`,
			},
			order:   models.Order{CashPaid: 100, ShippingFee: 0},
			want:    100,
			onValue: func(v models.Cents) { dueDiscounted = v },
		},
		{
			name: "empty_breakdown_fallback",
			st: models.Settlement{
				ActualRentAmount:    models.Cents(300000),
				OverdueChargesTotal: models.Cents(0),
				Breakdown:           "{}",
			},
			order:   models.Order{ShippingFee: 0},
			want:    300000,
			onValue: func(v models.Cents) { dueLegacyFallback = v },
		},
	}

	for _, tc := range cases {
		tc := tc
		t.Run(tc.name, func(t *testing.T) {
			got := shortfallSettlementDueCents(tc.st, tc.order)
			tc.onValue(got)
			assert.Equal(t, tc.want, got)
			if tc.name == "snapshot_issue" {
				assert.Equal(t, models.Cents(0), excessIssue, "snapshot due=120 → excess=0")
			}
		})
	}

	// 真超收正例回归：旧结算无快照字段（空 Breakdown）仍需按列口径退回 70000c。
	db := testfixtures.SetupTestDB(t)
	stub := &shortfall3551RefundStub{}
	wechatpay.SetClientForTesting(stub, &wechatpay.Config{
		NotifyURL: "http://localhost/notify", RefundNotifyURL: "http://localhost/notify",
	})
	t.Cleanup(wechatpay.ResetGlobalForTesting)

	org := uuid.NewString()
	userID := uuid.NewString()
	instrumentID := uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: userID, IAMSub: userID, TenantID: org, OrgID: org,
		Username: "sf3551-overpay-" + userID[:8], Status: "active",
	}).Error)
	testfixtures.SeedInstrumentFK(t, db, instrumentID, org, org)
	order := models.Order{
		ID: uuid.NewString(), TenantID: org, OrgID: org,
		UserID: userID, InstrumentID: instrumentID,
		Level: "entry", LeaseTerm: 30, Status: "returned",
		Deposit: 0, CashPaid: models.FromYuan(3500),
	}
	testfixtures.SeedOrderParents(t, db, &order)
	require.NoError(t, db.Create(&order).Error)
	outTradeNo := "over3551" + uuid.NewString()[:20]
	require.NoError(t, db.Create(&models.OrderPaymentRecord{
		ID: uuid.NewString(), TenantID: org, UserID: userID, OrderID: &order.ID,
		OutTradeNo: &outTradeNo, OrderType: "rent", Amount: models.FromYuan(3500),
		Type: "payment", Status: "paid",
	}).Error)
	require.NoError(t, db.Create(&models.Settlement{
		OrderID: order.ID, ActualRentAmount: models.FromYuan(3000),
		RefundStatus: "pending", Breakdown: "{}",
	}).Error)

	rec := models.OrderPaymentRecord{
		ID: uuid.NewString(), TenantID: org, UserID: userID, OrderID: &order.ID,
		OrderType: "payment_shortfall", Amount: models.FromYuan(200),
		Type: "payment", Status: "paid",
	}
	require.NoError(t, db.Create(&rec).Error)
	require.NoError(t, applySideEffects(db, &rec, time.Now()))

	var after models.Order
	require.NoError(t, db.Where("id = ?", order.ID).First(&after).Error)
	excessTrueOverpay := after.CashPaid - shortfallSettlementDueCents(models.Settlement{
		ActualRentAmount: models.FromYuan(3000), Breakdown: "{}",
	}, after)
	if excessTrueOverpay < 0 {
		excessTrueOverpay = 0
	}
	assert.Equal(t, models.Cents(70000), excessTrueOverpay)

	var refunds []models.OrderRefundRecord
	require.NoError(t, db.Where("order_id = ? AND reason = ?", order.ID, "补缴超收退款").Find(&refunds).Error)
	assert.Len(t, refunds, 1)
	assert.Equal(t, 1, stub.calls)
	assert.Equal(t, int64(70000), stub.params.RefundAmount)

	fmt.Printf("DUE_ISSUE_CENTS=%d\n", dueIssue)
	fmt.Printf("EXCESS_ISSUE_CENTS=%d\n", excessIssue)
	fmt.Printf("DUE_ADDITIONAL_SHIPPING_CENTS=%d\n", dueAdditionalShipping)
	fmt.Printf("DUE_DISCOUNTED_CENTS=%d\n", dueDiscounted)
	fmt.Printf("DUE_LEGACY_FALLBACK_CENTS=%d\n", dueLegacyFallback)
	fmt.Printf("EXCESS_TRUE_OVERPAY_CENTS=%d\n", excessTrueOverpay)
	fmt.Printf("TRUE_OVERPAY_REFUND_CALLS=%d\n", stub.calls)
	fmt.Printf("TRUE_OVERPAY_REFUND_RECORDS=%d\n", len(refunds))
}
