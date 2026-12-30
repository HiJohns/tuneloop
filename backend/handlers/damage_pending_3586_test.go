package handlers

// #3586: damage pending payment records must be closed idempotently on the
// damage payment callback, and repeated damage prepay must not leave multiple
// pending damage records behind.

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/services/wechatpay"
)

type damage3586RefundStub struct {
	wechatpay.Client
	calls int
}

func (s *damage3586RefundStub) Refund(_ context.Context, _ wechatpay.RefundParams) (*wechatpay.RefundResult, error) {
	s.calls++
	return &wechatpay.RefundResult{RefundID: fmt.Sprintf("wx-dmg-3586-%d", s.calls)}, nil
}

func useDamage3586Client(t *testing.T) *damage3586RefundStub {
	t.Helper()
	stub := &damage3586RefundStub{}
	wechatpay.SetClientForTesting(stub, &wechatpay.Config{
		AppID:           "wxcb44a1be70e356ed",
		NotifyURL:       "http://localhost/notify",
		RefundNotifyURL: "http://localhost/notify",
	})
	t.Cleanup(wechatpay.ResetGlobalForTesting)
	return stub
}

func damage3586Pricing(t *testing.T, dailyYuan float64) *string {
	t.Helper()
	pb := &services.PricingBreakdown{
		BaseDailyRent:  dailyYuan,
		RentDays:       1,
		FinalDailyRent: dailyYuan,
		TotalAmount:    dailyYuan,
		Deposit:        0,
		TierSegments: []services.TierSegment{
			{Tier: 1, Days: 1, Rate: dailyYuan, Discount: 1, Subtotal: dailyYuan},
		},
	}
	s := services.FormatPricingBreakdownJSON(pb)
	return &s
}

func seedDamage3586Order(t *testing.T, db *gorm.DB, dailyYuan float64, status string) models.Order {
	t.Helper()
	tenantID := uuid.NewString()
	orgID := tenantID
	start := time.Date(2026, 8, 1, 0, 0, 0, 0, time.UTC)
	end := start
	ret := start.Add(12 * time.Hour)
	order := models.Order{
		ID:               uuid.NewString(),
		TenantID:         tenantID,
		OrgID:            orgID,
		UserID:           uuid.NewString(),
		InstrumentID:     uuid.NewString(),
		Level:            "entry",
		LeaseTerm:        1,
		Deposit:          0,
		ShippingFee:      0,
		CashPaid:         models.FromYuan(dailyYuan),
		Status:           status,
		StartDate:        strPtr(start.Format("2006-01-02")),
		EndDate:          strPtr(end.Format("2006-01-02")),
		DeliveredAt:      &start,
		ReturnedAt:       &ret,
		PricingBreakdown: damage3586Pricing(t, dailyYuan),
	}
	testfixtures.SeedOrderParents(t, db, &order)
	require.NoError(t, db.Create(&order).Error)
	insertInitialTermVersion(db, &order)
	return order
}

func seedDamage3586Report(t *testing.T, db *gorm.DB, order models.Order, cents int64) models.DamageReport {
	t.Helper()
	amount := models.Cents(cents)
	report := models.DamageReport{
		ID:                uuid.NewString(),
		TenantID:          order.TenantID,
		OrgID:             order.OrgID,
		LeaseID:           order.ID,
		InstrumentID:      order.InstrumentID,
		UserID:            order.UserID,
		DamageAmount:      &amount,
		DepositDeducted:   models.Cents(cents),
		DamageDescription: "划痕",
		Status:            "agreed",
	}
	require.NoError(t, db.Create(&report).Error)
	return report
}

func countPayment3586(t *testing.T, db *gorm.DB, orderID, orderType, status string) int64 {
	t.Helper()
	var n int64
	require.NoError(t, db.Model(&models.OrderPaymentRecord{}).
		Where("order_id = ? AND order_type = ? AND status = ?", orderID, orderType, status).
		Count(&n).Error)
	return n
}

func seedOtherOrderDamagePending3586(t *testing.T, db *gorm.DB) string {
	t.Helper()
	other := seedDamage3586Order(t, db, 1, models.OrderStatusReserved)
	trade := "dmgo" + uuid.NewString()[:10]
	require.NoError(t, db.Create(&models.OrderPaymentRecord{
		ID: uuid.NewString(), TenantID: other.TenantID, UserID: other.UserID,
		OrderID: &other.ID, OutTradeNo: &trade, OrderType: "damage",
		Amount: models.FromYuan(0.2), Type: "payment", Status: "pending",
	}).Error)
	return other.ID
}

func TestDamagePendingClosure3586_Callback(t *testing.T) {
	stub := useDamage3586Client(t)
	db := testfixtures.SetupTestDB(t)
	order := seedDamage3586Order(t, db, 1, models.OrderStatusPendingDamageResponse)
	seedDamage3586Report(t, db, order, 20)

	rentTrade := "dmgrent" + uuid.NewString()[:10]
	require.NoError(t, db.Create(&models.OrderPaymentRecord{
		ID: uuid.NewString(), TenantID: order.TenantID, UserID: order.UserID,
		OrderID: &order.ID, OutTradeNo: &rentTrade, OrderType: "rent",
		Amount: models.FromYuan(1), Type: "payment", Status: "paid",
	}).Error)

	now := time.Now()
	damageTrade := "dmgpay" + uuid.NewString()[:10]
	damageRec := models.OrderPaymentRecord{
		ID: uuid.NewString(), TenantID: order.TenantID, OrgID: &order.OrgID,
		UserID: order.UserID, OrderID: &order.ID, OutTradeNo: &damageTrade,
		OrderType: "damage", Amount: models.FromYuan(0.2), Type: "payment",
		Status: "paid", Method: strPtr("jsapi"), CreatedAt: now, UpdatedAt: now,
	}
	require.NoError(t, db.Create(&damageRec).Error)

	dupTrade := "dmgdup" + uuid.NewString()[:10]
	require.NoError(t, db.Create(&models.OrderPaymentRecord{
		ID: uuid.NewString(), TenantID: order.TenantID, OrgID: &order.OrgID,
		UserID: order.UserID, OrderID: &order.ID, OutTradeNo: &dupTrade,
		OrderType: "damage", Amount: models.FromYuan(0.2), Type: "payment",
		Status: "pending", Method: strPtr("jsapi"), CreatedAt: now, UpdatedAt: now,
	}).Error)

	lossTrade := "dmgloss" + uuid.NewString()[:10]
	require.NoError(t, db.Create(&models.OrderPaymentRecord{
		ID: uuid.NewString(), TenantID: order.TenantID, OrgID: &order.OrgID,
		UserID: order.UserID, OrderID: &order.ID, OutTradeNo: &lossTrade,
		OrderType: "loss", Amount: models.FromYuan(0.2), Type: "payment",
		Status: "pending", Method: strPtr("loss"),
	}).Error)
	otherOrderID := seedOtherOrderDamagePending3586(t, db)

	require.NoError(t, applySideEffects(db, &damageRec, time.Now()))

	var after models.Order
	require.NoError(t, db.Where("id = ?", order.ID).First(&after).Error)
	var paidRec models.OrderPaymentRecord
	require.NoError(t, db.Where("id = ?", damageRec.ID).First(&paidRec).Error)
	var refundRecords int64
	require.NoError(t, db.Model(&models.OrderRefundRecord{}).Where("order_id = ?", order.ID).Count(&refundRecords).Error)

	completed := int64(0)
	if after.Status == models.OrderStatusCompleted {
		completed = 1
	}
	pendingLeft := countPayment3586(t, db, order.ID, "damage", "pending")
	closedDup := countPayment3586(t, db, order.ID, "damage", "closed")
	paidDamage := countPayment3586(t, db, order.ID, "damage", "paid")
	otherTypePending := countPayment3586(t, db, order.ID, "loss", "pending")
	otherOrderPending := countPayment3586(t, db, otherOrderID, "damage", "pending")

	fmt.Printf("DMG3586_CALLBACK_PENDING_LEFT=%d\n", pendingLeft)
	fmt.Printf("DMG3586_CALLBACK_CLOSED_DUP=%d\n", closedDup)
	fmt.Printf("DMG3586_CALLBACK_PAID_DAMAGE=%d\n", paidDamage)
	fmt.Printf("DMG3586_CALLBACK_PAID_AMOUNT_CENTS=%d\n", int64(paidRec.Amount))
	fmt.Printf("DMG3586_CALLBACK_ORDER_COMPLETED=%d\n", completed)
	fmt.Printf("DMG3586_CALLBACK_CASH_PAID_CENTS=%d\n", int64(after.CashPaid))
	fmt.Printf("DMG3586_CALLBACK_REFUND_RECORDS=%d\n", refundRecords)
	fmt.Printf("DMG3586_CALLBACK_REFUND_CALLS=%d\n", stub.calls)
	fmt.Printf("DMG3586_CALLBACK_OTHER_TYPE_PENDING=%d\n", otherTypePending)
	fmt.Printf("DMG3586_CALLBACK_OTHER_ORDER_PENDING=%d\n", otherOrderPending)

	require.EqualValues(t, 0, pendingLeft, "no pending damage may remain")
	require.EqualValues(t, 1, closedDup, "duplicate pending damage closed")
	require.EqualValues(t, 1, paidDamage, "paid damage record preserved")
	require.EqualValues(t, 20, int64(paidRec.Amount), "paid damage amount unchanged")
	require.EqualValues(t, 1, completed, "order completed")
	require.EqualValues(t, 120, int64(after.CashPaid), "cash_paid = rent 100 + damage 20")
	require.EqualValues(t, 0, refundRecords, "no refund record")
	require.EqualValues(t, 0, stub.calls, "no refund call")
	require.EqualValues(t, 1, otherTypePending, "other order type pending untouched")
	require.EqualValues(t, 1, otherOrderPending, "other order pending untouched")
}

func TestDamagePendingClosure3586_RepeatCallback(t *testing.T) {
	useDamage3586Client(t)
	restore := services.SetShippingBackoffsForTesting([]time.Duration{0})
	t.Cleanup(restore)

	db := testfixtures.SetupTestDB(t)
	order := seedDamage3586Order(t, db, 1, models.OrderStatusPendingDamageResponse)
	seedDamage3586Report(t, db, order, 20)

	rentTrade := "dmgrent" + uuid.NewString()[:10]
	require.NoError(t, db.Create(&models.OrderPaymentRecord{
		ID: uuid.NewString(), TenantID: order.TenantID, UserID: order.UserID,
		OrderID: &order.ID, OutTradeNo: &rentTrade, OrderType: "rent",
		Amount: models.FromYuan(1), Type: "payment", Status: "paid",
	}).Error)

	now := time.Now()
	curTrade := "dmgcur" + uuid.NewString()[:10]
	curRec := models.OrderPaymentRecord{
		ID: uuid.NewString(), TenantID: order.TenantID, OrgID: &order.OrgID,
		UserID: order.UserID, OrderID: &order.ID, OutTradeNo: &curTrade,
		OrderType: "damage", Amount: models.FromYuan(0.2), Type: "payment",
		Status: "pending", Method: strPtr("jsapi"), CreatedAt: now, UpdatedAt: now,
	}
	require.NoError(t, db.Create(&curRec).Error)
	dupTrade := "dmgdup" + uuid.NewString()[:10]
	require.NoError(t, db.Create(&models.OrderPaymentRecord{
		ID: uuid.NewString(), TenantID: order.TenantID, OrgID: &order.OrgID,
		UserID: order.UserID, OrderID: &order.ID, OutTradeNo: &dupTrade,
		OrderType: "damage", Amount: models.FromYuan(0.2), Type: "payment",
		Status: "pending", Method: strPtr("jsapi"), CreatedAt: now, UpdatedAt: now,
	}).Error)
	lossTrade := "dmgloss" + uuid.NewString()[:10]
	require.NoError(t, db.Create(&models.OrderPaymentRecord{
		ID: uuid.NewString(), TenantID: order.TenantID, OrgID: &order.OrgID,
		UserID: order.UserID, OrderID: &order.ID, OutTradeNo: &lossTrade,
		OrderType: "loss", Amount: models.FromYuan(0.2), Type: "payment",
		Status: "pending", Method: strPtr("loss"),
	}).Error)

	result := &wechatpay.CallbackResult{
		OutTradeNo:    curTrade,
		TransactionID: "wx-3586-" + uuid.NewString()[:8],
		Amount:        20,
		Success:       true,
	}
	gin.SetMode(gin.TestMode)
	newCtx := func() *gin.Context {
		wc := httptest.NewRecorder()
		c, _ := gin.CreateTestContext(wc)
		c.Request = httptest.NewRequest(http.MethodPost, "/api/wechatpay/notify", nil)
		return c
	}
	firstOK := processPaymentCallback(newCtx(), result)
	secondOK := processPaymentCallback(newCtx(), result)

	var after models.Order
	require.NoError(t, db.Where("id = ?", order.ID).First(&after).Error)
	first := int64(0)
	if firstOK {
		first = 1
	}
	second := int64(0)
	if secondOK {
		second = 1
	}
	paidDamage := countPayment3586(t, db, order.ID, "damage", "paid")
	pendingLeft := countPayment3586(t, db, order.ID, "damage", "pending")
	closedDup := countPayment3586(t, db, order.ID, "damage", "closed")
	otherTypePending := countPayment3586(t, db, order.ID, "loss", "pending")

	fmt.Printf("DMG3586_REPEAT_FIRST_OK=%d\n", first)
	fmt.Printf("DMG3586_REPEAT_SECOND_OK=%d\n", second)
	fmt.Printf("DMG3586_REPEAT_CASH_PAID_CENTS=%d\n", int64(after.CashPaid))
	fmt.Printf("DMG3586_REPEAT_PAID_DAMAGE=%d\n", paidDamage)
	fmt.Printf("DMG3586_REPEAT_PENDING_LEFT=%d\n", pendingLeft)
	fmt.Printf("DMG3586_REPEAT_CLOSED_DUP=%d\n", closedDup)
	fmt.Printf("DMG3586_REPEAT_OTHER_TYPE_PENDING=%d\n", otherTypePending)

	require.EqualValues(t, 1, first, "first callback succeeds")
	require.EqualValues(t, 1, second, "second callback idempotent success")
	require.EqualValues(t, 120, int64(after.CashPaid), "cash_paid credited once")
	require.EqualValues(t, 1, paidDamage, "one paid damage record")
	require.EqualValues(t, 0, pendingLeft, "no pending damage left")
	require.EqualValues(t, 1, closedDup, "duplicate pending closed once")
	require.EqualValues(t, 1, otherTypePending, "other order type pending untouched")
}

type damage3586PrepayStub struct {
	wechatpay.Client
	nativeAmounts []int64
}

func (s *damage3586PrepayStub) CreateNativeOrder(_ context.Context, p wechatpay.NativeParams) (*wechatpay.NativeResult, error) {
	s.nativeAmounts = append(s.nativeAmounts, p.TotalAmount)
	return &wechatpay.NativeResult{CodeURL: "weixin://wxpay/bizpayurl?pr=stub3586"}, nil
}

func postDamagePrepay3586(t *testing.T, router *gin.Engine, orderID string) (int, string, string) {
	t.Helper()
	body, err := json.Marshal(map[string]interface{}{
		"order_id":   orderID,
		"order_type": "damage",
		"amount":     0.20,
	})
	require.NoError(t, err)
	req := httptest.NewRequest("POST", "/api/pay/prepay", bytes.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("X-Client-Platform", "browser")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	var resp struct {
		Code int `json:"code"`
		Data struct {
			Success bool `json:"success"`
			Data    struct {
				OutTradeNo string `json:"out_trade_no"`
			} `json:"data"`
		} `json:"data"`
	}
	_ = json.Unmarshal(w.Body.Bytes(), &resp)
	return w.Code, fmt.Sprintf("%d", resp.Code), resp.Data.Data.OutTradeNo
}

func TestDamagePendingDedup3586_Prepay(t *testing.T) {
	gin.SetMode(gin.TestMode)
	stub := &damage3586PrepayStub{}
	wechatpay.SetClientForTesting(stub, &wechatpay.Config{
		AppID:           "wxcb44a1be70e356ed",
		NotifyURL:       "http://localhost/notify",
		RefundNotifyURL: "http://localhost/notify",
	})
	t.Cleanup(wechatpay.ResetGlobalForTesting)

	db := testfixtures.SetupTestDB(t)
	order := seedDamage3586Order(t, db, 0.2, models.OrderStatusPendingDamageResponse)
	seedDamage3586Report(t, db, order, 20)

	oldTrade := "dmgold" + uuid.NewString()[:10]
	require.NoError(t, db.Create(&models.OrderPaymentRecord{
		ID: uuid.NewString(), TenantID: order.TenantID, OrgID: &order.OrgID,
		UserID: order.UserID, OrderID: &order.ID, OutTradeNo: &oldTrade,
		OrderType: "damage", Amount: models.FromYuan(0.2), Type: "payment",
		Status: "pending", Method: strPtr("jsapi"),
	}).Error)
	paidTrade := "dmgpaid" + uuid.NewString()[:10]
	require.NoError(t, db.Create(&models.OrderPaymentRecord{
		ID: uuid.NewString(), TenantID: order.TenantID, OrgID: &order.OrgID,
		UserID: order.UserID, OrderID: &order.ID, OutTradeNo: &paidTrade,
		OrderType: "damage", Amount: models.FromYuan(0.2), Type: "payment",
		Status: "paid", Method: strPtr("jsapi"),
	}).Error)
	lossTrade := "dmgloss" + uuid.NewString()[:10]
	require.NoError(t, db.Create(&models.OrderPaymentRecord{
		ID: uuid.NewString(), TenantID: order.TenantID, OrgID: &order.OrgID,
		UserID: order.UserID, OrderID: &order.ID, OutTradeNo: &lossTrade,
		OrderType: "loss", Amount: models.FromYuan(0.2), Type: "payment",
		Status: "pending", Method: strPtr("loss"),
	}).Error)
	otherOrderID := seedOtherOrderDamagePending3586(t, db)

	router := newCustomerRouter(order.UserID, func(r *gin.Engine) {
		r.POST("/api/pay/prepay", PrepayOrder)
	})
	http1, code1, trade1 := postDamagePrepay3586(t, router, order.ID)
	require.Equal(t, http.StatusOK, http1, "first prepay http=%d code=%s", http1, code1)
	require.Equal(t, "20000", code1, "first prepay code")
	require.NotEmpty(t, trade1)
	pendingAfter1 := countPayment3586(t, db, order.ID, "damage", "pending")

	http2, code2, trade2 := postDamagePrepay3586(t, router, order.ID)
	require.Equal(t, http.StatusOK, http2, "second prepay http=%d code=%s", http2, code2)
	require.Equal(t, "20000", code2, "second prepay code")
	require.NotEmpty(t, trade2)

	pendingAfter2 := countPayment3586(t, db, order.ID, "damage", "pending")
	closedAfter2 := countPayment3586(t, db, order.ID, "damage", "closed")
	paidKept := countPayment3586(t, db, order.ID, "damage", "paid")
	otherTypePending := countPayment3586(t, db, order.ID, "loss", "pending")
	otherOrderPending := countPayment3586(t, db, otherOrderID, "damage", "pending")
	rotated := int64(0)
	if trade1 != "" && trade2 != "" && trade1 != trade2 {
		rotated = 1
	}

	fmt.Printf("DMG3586_PREPAY_PENDING_AFTER_1=%d\n", pendingAfter1)
	fmt.Printf("DMG3586_PREPAY_PENDING_AFTER_2=%d\n", pendingAfter2)
	fmt.Printf("DMG3586_PREPAY_CLOSED_AFTER_2=%d\n", closedAfter2)
	fmt.Printf("DMG3586_PREPAY_PAID_KEPT=%d\n", paidKept)
	fmt.Printf("DMG3586_PREPAY_OTHER_TYPE_PENDING=%d\n", otherTypePending)
	fmt.Printf("DMG3586_PREPAY_OTHER_ORDER_PENDING=%d\n", otherOrderPending)
	fmt.Printf("DMG3586_PREPAY_OUTTRADE_ROTATED=%d\n", rotated)

	require.EqualValues(t, 1, pendingAfter1, "one pending damage after first prepay")
	require.EqualValues(t, 1, pendingAfter2, "one pending damage after second prepay")
	require.EqualValues(t, 2, closedAfter2, "old pending closed on each prepay")
	require.EqualValues(t, 1, paidKept, "paid damage record preserved")
	require.EqualValues(t, 1, otherTypePending, "other order type pending untouched")
	require.EqualValues(t, 1, otherOrderPending, "other order pending untouched")
	require.EqualValues(t, 1, rotated, "new pending trade number rotates")
	require.Len(t, stub.nativeAmounts, 2)
}
