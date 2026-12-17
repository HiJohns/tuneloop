package handlers

// #3551 Rev 2: 定损赔付到账（真实触发路径 order_type=damage）仅补齐应付时
// 不得自动产生「租赁结算退款」。同时锁定 order_term_versions 初始金额分单位
// 与旧 ×100 错误行的读侧兼容。

import (
	"context"
	"encoding/json"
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
)

type damage3551RefundStub struct {
	wechatpay.Client
	calls int
}

func (s *damage3551RefundStub) Refund(_ context.Context, _ wechatpay.RefundParams) (*wechatpay.RefundResult, error) {
	s.calls++
	return &wechatpay.RefundResult{RefundID: fmt.Sprintf("wx-dmg-3551-%d", s.calls)}, nil
}

type damage3551Outcome struct {
	netCash         int64
	refundRecords   int64
	refundCalls     int64
	refundCompleted int64
	orderCompleted  int64
	cashRefundable  int64
}

func runDamage3551Scenario(t *testing.T, legacyInflated bool) damage3551Outcome {
	t.Helper()

	stub := &damage3551RefundStub{}
	wechatpay.SetClientForTesting(stub, &wechatpay.Config{
		NotifyURL: "http://localhost/notify", RefundNotifyURL: "http://localhost/notify",
	})
	t.Cleanup(wechatpay.ResetGlobalForTesting)

	db := testfixtures.SetupTestDB(t)
	tenantID := uuid.NewString()
	orgID := tenantID
	userID := uuid.NewString()
	instrumentID := uuid.NewString()

	pb := &services.PricingBreakdown{
		BaseDailyRent:  1,
		RentDays:       1,
		FinalDailyRent: 1,
		TotalAmount:    1,
		Deposit:        0,
		TierSegments: []services.TierSegment{
			{Tier: 1, Days: 1, Rate: 1, Discount: 1, Subtotal: 1},
		},
	}
	pbJSON := services.FormatPricingBreakdownJSON(pb)

	start := time.Date(2026, 8, 1, 0, 0, 0, 0, time.UTC)
	end := start
	ret := start.Add(12 * time.Hour)
	order := models.Order{
		ID: uuid.NewString(), TenantID: tenantID, OrgID: orgID,
		UserID: userID, InstrumentID: instrumentID,
		Level: "entry", LeaseTerm: 1, Deposit: 0, ShippingFee: 0,
		CashPaid:         models.FromYuan(1),
		Status:           models.OrderStatusPendingDamageResponse,
		StartDate:        strPtr(start.Format("2006-01-02")),
		EndDate:          strPtr(end.Format("2006-01-02")),
		DeliveredAt:      &start,
		ReturnedAt:       &ret,
		PricingBreakdown: &pbJSON,
	}
	testfixtures.SeedOrderParents(t, db, &order)
	require.NoError(t, db.Create(&order).Error)

	rentTradeNo := "dmgrent" + uuid.NewString()[:20]
	require.NoError(t, db.Create(&models.OrderPaymentRecord{
		ID: uuid.NewString(), TenantID: tenantID, UserID: userID, OrderID: &order.ID,
		OutTradeNo: &rentTradeNo, OrderType: "rent", Amount: models.FromYuan(1),
		Type: "payment", Status: "paid",
	}).Error)

	insertInitialTermVersion(db, &order)
	if legacyInflated {
		require.NoError(t, db.Model(&models.OrderTermVersion{}).
			Where("order_id = ? AND version = 1", order.ID).
			Update("total_amount", models.Cents(10000)).Error)
	}

	require.NoError(t, db.Create(&models.DamageReport{
		ID: uuid.NewString(), TenantID: tenantID, OrgID: orgID,
		LeaseID: order.ID, InstrumentID: instrumentID, UserID: userID,
		DepositDeducted: models.FromYuan(0.2),
		Status:          "agreed",
	}).Error)

	damageTradeNo := "dmgpay" + uuid.NewString()[:20]
	damageRec := models.OrderPaymentRecord{
		ID: uuid.NewString(), TenantID: tenantID, OrgID: &orgID,
		UserID: userID, OrderID: &order.ID,
		OutTradeNo: &damageTradeNo, OrderType: "damage",
		Amount: models.FromYuan(0.2), Type: "payment", Status: "paid",
		Method: strPtr("jsapi"),
	}
	require.NoError(t, db.Create(&damageRec).Error)

	// 模拟真实回调：支付记录已置 paid 后执行副作用（入账 → completed → executeRefund）。
	require.NoError(t, applySideEffects(db, &damageRec, time.Now()))

	var after models.Order
	require.NoError(t, db.Where("id = ?", order.ID).First(&after).Error)
	assert.Equal(t, models.OrderStatusCompleted, after.Status, "定损到账后订单应为 completed")
	assert.Equal(t, models.Cents(120), after.CashPaid, "已缴租金 100 分 + 定损 20 分 = 120 分")

	var st models.Settlement
	require.NoError(t, db.Where("order_id = ?", order.ID).First(&st).Error)
	assert.Equal(t, "completed", st.RefundStatus, "仅补齐应付不得停在 pending/refunding")
	assert.Equal(t, models.Cents(0), st.CashRefundable, "net_cash=0 → 无可退现金")

	var bd struct {
		NetCash             int64 `json:"net_cash"`
		CashRefundable      int64 `json:"cash_refundable"`
		CashRefundableGross int64 `json:"cash_refundable_gross"`
		PayableShortfall    int64 `json:"payable_shortfall"`
	}
	require.NoError(t, json.Unmarshal([]byte(st.Breakdown), &bd))
	assert.Equal(t, int64(0), bd.NetCash, "定损 20 分不应被当作超收")
	assert.Equal(t, int64(0), bd.CashRefundable, "cash_refundable 必须 0")
	assert.Equal(t, int64(0), bd.CashRefundableGross, "cash_refundable_gross 必须 0")
	assert.Equal(t, int64(0), bd.PayableShortfall, "已补齐应付，不应再生成补缴")

	var refundRecords int64
	require.NoError(t, db.Model(&models.OrderRefundRecord{}).
		Where("order_id = ?", order.ID).Count(&refundRecords).Error)
	assert.Equal(t, int64(0), refundRecords, "不得生成任何退款流水")
	assert.Equal(t, 0, stub.calls, "不得调用微信退款 API")

	var pendingShortfall int64
	require.NoError(t, db.Model(&models.OrderPaymentRecord{}).
		Where("order_id = ? AND order_type = ? AND status = ?", order.ID, "payment_shortfall", "pending").
		Count(&pendingShortfall).Error)
	assert.Equal(t, int64(0), pendingShortfall, "不得产生新的 pending 补缴")

	out := damage3551Outcome{
		netCash:        bd.NetCash,
		refundRecords:  refundRecords,
		refundCalls:    int64(stub.calls),
		cashRefundable: int64(bd.CashRefundable),
	}
	if st.RefundStatus == "completed" {
		out.refundCompleted = 1
	}
	if after.Status == models.OrderStatusCompleted {
		out.orderCompleted = 1
	}
	return out
}

func TestDamagePayment3551_NoAutoRefund(t *testing.T) {
	var fresh, legacy damage3551Outcome
	t.Run("fresh_version", func(t *testing.T) {
		fresh = runDamage3551Scenario(t, false)
	})
	t.Run("legacy_inflated_version", func(t *testing.T) {
		legacy = runDamage3551Scenario(t, true)
	})

	fmt.Printf("DAMAGE_FRESH_NET_CASH_CENTS=%d\n", fresh.netCash)
	fmt.Printf("DAMAGE_FRESH_REFUND_RECORDS=%d\n", fresh.refundRecords)
	fmt.Printf("DAMAGE_FRESH_REFUND_CALLS=%d\n", fresh.refundCalls)
	fmt.Printf("DAMAGE_FRESH_REFUND_COMPLETED=%d\n", fresh.refundCompleted)
	fmt.Printf("DAMAGE_FRESH_ORDER_COMPLETED=%d\n", fresh.orderCompleted)
	fmt.Printf("DAMAGE_FRESH_CASH_REFUNDABLE_CENTS=%d\n", fresh.cashRefundable)
	fmt.Printf("DAMAGE_LEGACY_NET_CASH_CENTS=%d\n", legacy.netCash)
	fmt.Printf("DAMAGE_LEGACY_REFUND_RECORDS=%d\n", legacy.refundRecords)
	fmt.Printf("DAMAGE_LEGACY_REFUND_CALLS=%d\n", legacy.refundCalls)
}

func TestTermVersion3551_Units(t *testing.T) {
	db := testfixtures.SetupTestDB(t)

	pb := &services.PricingBreakdown{
		BaseDailyRent:  1,
		RentDays:       1,
		FinalDailyRent: 1,
		TotalAmount:    1,
		Deposit:        0,
		TierSegments: []services.TierSegment{
			{Tier: 1, Days: 1, Rate: 1, Discount: 1, Subtotal: 1},
		},
	}
	pbJSON := services.FormatPricingBreakdownJSON(pb)

	newOrder := func(tag string) models.Order {
		tenantID := uuid.NewString()
		order := models.Order{
			ID: uuid.NewString(), TenantID: tenantID, OrgID: tenantID,
			UserID: uuid.NewString(), InstrumentID: uuid.NewString(),
			Level: "entry", LeaseTerm: 1, Status: models.OrderStatusReserved,
			PricingBreakdown: &pbJSON,
		}
		testfixtures.SeedOrderParents(t, db, &order)
		require.NoError(t, db.Create(&order).Error, tag)
		return order
	}

	freshOrder := newOrder("fresh")
	insertInitialTermVersion(db, &freshOrder)
	var freshVersion models.OrderTermVersion
	require.NoError(t, db.Where("order_id = ? AND version = 1", freshOrder.ID).First(&freshVersion).Error)
	assert.Equal(t, models.Cents(100), freshVersion.TotalAmount,
		"pricing_breakdown.total_amount 已是分（100），初始版本不得再 ×100")

	legacyOrder := newOrder("legacy")
	require.NoError(t, db.Create(&models.OrderTermVersion{
		OrderID: legacyOrder.ID, Version: 1, Days: 1,
		TierSegments: "[]", TotalAmount: models.Cents(10000),
	}).Error)
	days, total, ok := termVersionTotals(db, legacyOrder.ID)
	require.True(t, ok, "legacy version row must be readable")
	assert.Equal(t, 1, days)
	assert.Equal(t, models.Cents(100), total, "旧 ×100 错误行按不可变 pricing_breakdown 归一为分")

	var rawPB string
	require.NoError(t, db.Model(&models.Order{}).Where("id = ?", legacyOrder.ID).
		Select("pricing_breakdown").Scan(&rawPB).Error)
	var parsed struct {
		TotalAmount float64 `json:"total_amount"`
	}
	require.NoError(t, json.Unmarshal([]byte(rawPB), &parsed))
	assert.InDelta(t, float64(100), parsed.TotalAmount, 0.01, "pricing_breakdown 快照不得被改写")
	var storedLegacy models.OrderTermVersion
	require.NoError(t, db.Where("order_id = ? AND version = 1", legacyOrder.ID).First(&storedLegacy).Error)
	assert.Equal(t, models.Cents(10000), storedLegacy.TotalAmount, "读侧兼容不得回写数据库")

	fmt.Printf("TV3551_INSERT_TOTAL_CENTS=%d\n", int64(freshVersion.TotalAmount))
	fmt.Printf("TV3551_LEGACY_READ_TOTAL_CENTS=%d\n", int64(total))
}
