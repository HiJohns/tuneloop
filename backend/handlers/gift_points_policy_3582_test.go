package handlers

// #3582 契约测试：乐币 cap 基数券后租金 + 整点 + 订单快照比例 + 入口白名单。
//   R1 POST /api/rental/calculate + POST /api/pay/calculate
//   R2 POST /api/pay/prepay
//   R3 POST /api/user/orders (+ /api/pay/calculate + /api/pay/prepay)

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"math"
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
	"tuneloop-backend/services/wechatpay"
	"tuneloop-backend/testutil"
)

type gift3582StubClient struct{}

func (gift3582StubClient) CreateJSAPIOrder(context.Context, wechatpay.JSAPIParams) (*wechatpay.JSAPIResult, error) {
	return &wechatpay.JSAPIResult{
		PrepayID:  "stub_prepay_3582",
		Package:   "prepay_id=stub_prepay_3582",
		TimeStamp: "1750003582",
		NonceStr:  "stub3582_nonce",
		SignType:  "RSA",
		Sign:      "stub3582_sign",
	}, nil
}

func (gift3582StubClient) CreateNativeOrder(context.Context, wechatpay.NativeParams) (*wechatpay.NativeResult, error) {
	return &wechatpay.NativeResult{CodeURL: "weixin://wxpay/bizpayurl?pr=stub3582"}, nil
}

func (gift3582StubClient) CreateH5Order(context.Context, wechatpay.H5Params) (*wechatpay.H5Result, error) {
	return &wechatpay.H5Result{}, nil
}

func (gift3582StubClient) QueryOrder(context.Context, string) (*wechatpay.QueryResult, error) {
	return &wechatpay.QueryResult{TradeState: "SUCCESS"}, nil
}

func (gift3582StubClient) CloseOrder(context.Context, string) error { return nil }

func (gift3582StubClient) Refund(context.Context, wechatpay.RefundParams) (*wechatpay.RefundResult, error) {
	return &wechatpay.RefundResult{}, nil
}

func (gift3582StubClient) QueryRefund(context.Context, string) (*wechatpay.RefundResult, error) {
	return &wechatpay.RefundResult{}, nil
}

func (gift3582StubClient) VerifyPaymentCallback(context.Context, []byte, string, string, string, string) (*wechatpay.CallbackResult, error) {
	return &wechatpay.CallbackResult{}, nil
}

func useGift3582Client(t *testing.T) {
	t.Helper()
	wechatpay.ResetGlobalForTesting()
	wechatpay.SetClientForTesting(gift3582StubClient{}, &wechatpay.Config{
		AppID:           "wxcb44a1be70e356ed",
		NotifyURL:       "http://localhost:5553/api/wechatpay/notify",
		RefundNotifyURL: "http://localhost:5553/api/wechatpay/notify",
	})
	t.Cleanup(func() {
		wechatpay.ResetGlobalForTesting()
		testfixtures.SetupWechatPayMock(t)
	})
}

func b2i3582(v bool) int {
	if v {
		return 1
	}
	return 0
}

func testRouter3582(userID string, routes func(*gin.Engine)) *gin.Engine {
	gin.SetMode(gin.TestMode)
	router := gin.New()
	router.Use(func(c *gin.Context) {
		actor := testutil.MakeOrderingCustomer(userID)
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	routes(router)
	return router
}

type gift3582OrderOpts struct {
	totalCents    int64
	depositCents  int64
	shippingCents int64
	snapshot      string
	balanceCents  models.Cents
	giftPolicy    *float64
}

type gift3582Fixture struct {
	db           *gorm.DB
	router       *gin.Engine
	tenantID     string
	orgID        string
	userID       string
	instrumentID string
	orderID      string
}

func setupGift3582Prepay(t *testing.T, opts gift3582OrderOpts) *gift3582Fixture {
	t.Helper()
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	testfixtures.SetupWechatPayMock(t)

	tenantID := uuid.NewString()
	orgID := tenantID
	userID := uuid.NewString()
	instrumentID := uuid.NewString()
	testfixtures.SeedTenantFK(t, db, tenantID)
	testfixtures.SeedUserFK(t, db, userID, tenantID, orgID)
	testfixtures.SeedInstrumentFK(t, db, instrumentID, tenantID, orgID)
	if opts.balanceCents > 0 {
		seedPointsBatch(t, db, userID, opts.balanceCents)
	}
	if opts.giftPolicy != nil {
		require.NoError(t, db.Create(&models.GiftPolicy{
			LevelID: 0, PayRatio: *opts.giftPolicy, ReferralRatio: 0, ReferralRegPoints: 0, IsActive: true,
		}).Error)
	}

	startDate := "2026-12-01"
	endDate := "2026-12-31"
	pricing := fmt.Sprintf(`{"total_amount":%d}`, opts.totalCents)
	orderID := uuid.NewString()
	order := models.Order{
		ID:               orderID,
		TenantID:         tenantID,
		OrgID:            orgID,
		UserID:           userID,
		InstrumentID:     instrumentID,
		StartDate:        &startDate,
		EndDate:          &endDate,
		LeaseTerm:        30,
		Status:           models.OrderStatusReserved,
		Deposit:          models.Cents(opts.depositCents),
		ShippingFee:      models.Cents(opts.shippingCents),
		PricingBreakdown: &pricing,
	}
	if opts.snapshot != "" {
		snap := opts.snapshot
		order.PointsPolicySnapshot = &snap
	}
	testfixtures.SeedOrderParents(t, db, &order)
	require.NoError(t, db.Create(&order).Error)

	router := testRouter3582(userID, func(r *gin.Engine) {
		r.POST("/api/pay/prepay", PrepayOrder)
	})
	return &gift3582Fixture{
		db: db, router: router, tenantID: tenantID, orgID: orgID,
		userID: userID, instrumentID: instrumentID, orderID: orderID,
	}
}

type gift3582PrepayResp struct {
	Code    int    `json:"code"`
	Message string `json:"message"`
}

func postGift3582Prepay(t *testing.T, router *gin.Engine, body map[string]interface{}) (*httptest.ResponseRecorder, gift3582PrepayResp) {
	t.Helper()
	payload, err := json.Marshal(body)
	require.NoError(t, err)
	req := httptest.NewRequest(http.MethodPost, "/api/pay/prepay", bytes.NewBuffer(payload))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	var resp gift3582PrepayResp
	_ = json.Unmarshal(w.Body.Bytes(), &resp)
	return w, resp
}

func countGift3582PaymentRecords(t *testing.T, db *gorm.DB) int64 {
	t.Helper()
	var n int64
	require.NoError(t, db.Model(&models.OrderPaymentRecord{}).Count(&n).Error)
	return n
}

func intField3582(t *testing.T, data map[string]interface{}, key string) int64 {
	t.Helper()
	v, ok := data[key].(float64)
	require.True(t, ok, "%s must be a number, got %T", key, data[key])
	return int64(math.Round(v))
}

func floatField3582(t *testing.T, data map[string]interface{}, key string) float64 {
	t.Helper()
	v, ok := data[key].(float64)
	require.True(t, ok, "%s must be a number, got %T", key, data[key])
	return v
}

func postGift3582JSON(t *testing.T, router *gin.Engine, path string, body map[string]interface{}) (int, map[string]interface{}) {
	t.Helper()
	payload, err := json.Marshal(body)
	require.NoError(t, err)
	req := httptest.NewRequest(http.MethodPost, path, bytes.NewReader(payload))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	var resp map[string]interface{}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), "body=%s", w.Body.String())
	return w.Code, resp
}

func setupGift3582Quote(t *testing.T) (*gift3582Fixture, string, string) {
	t.Helper()
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	testfixtures.SetupWechatPayMock(t)

	tenantID := uuid.NewString()
	orgID := tenantID
	userID := uuid.NewString()
	instrumentID := uuid.NewString()

	testfixtures.SeedTenantFK(t, db, tenantID)
	templateID := uuid.NewString()
	testfixtures.SeedPricingTemplateFK(t, db, templateID)
	require.NoError(t, db.Create(&models.MerchantPricingConfig{
		ID:         uuid.NewString(),
		TenantID:   tenantID,
		TemplateID: templateID,
		Config:     `{"tiers":[{"days_max":-1,"discount_percent":0}],"deposit_mode":"custom"}`,
	}).Error)

	base := models.FromYuan(100)
	total := models.FromYuan(1000)
	deposit := models.FromYuan(200)
	require.NoError(t, db.Create(&models.Instrument{
		ID:            instrumentID,
		TenantID:      tenantID,
		OrgID:         &orgID,
		SN:            "SN-GIFT-3582-" + uuid.NewString()[:8],
		BaseDailyRate: &base,
		TotalPrice:    &total,
		Deposit:       &deposit,
		StockStatus:   "available",
		Pricing:       `{}`,
	}).Error)
	testfixtures.SeedUserFK(t, db, userID, tenantID, orgID)
	seedPointsBatch(t, db, userID, models.Cents(500000))
	require.NoError(t, db.Create(&models.GiftPolicy{
		LevelID: 0, PayRatio: 0.3, ReferralRatio: 0, ReferralRegPoints: 0, IsActive: true,
	}).Error)

	makeOrder := func(totalAmount, depositCents, shippingCents int64, snapshot string) string {
		startDate := "2026-12-01"
		endDate := "2026-12-31"
		pricing := fmt.Sprintf(`{"total_amount":%d}`, totalAmount)
		orderID := uuid.NewString()
		order := models.Order{
			ID:                   orderID,
			TenantID:             tenantID,
			OrgID:                orgID,
			UserID:               userID,
			InstrumentID:         instrumentID,
			StartDate:            &startDate,
			EndDate:              &endDate,
			LeaseTerm:            30,
			Status:               models.OrderStatusReserved,
			Deposit:              models.Cents(depositCents),
			ShippingFee:          models.Cents(shippingCents),
			PricingBreakdown:     &pricing,
			PointsPolicySnapshot: strPtr(snapshot),
		}
		testfixtures.SeedOrderParents(t, db, &order)
		require.NoError(t, db.Create(&order).Error)
		return orderID
	}
	// Estimated shipping (5000c) is disclosed by quote only and is not charged in the order.
	order1 := makeOrder(300000, 20000, 0, `{"ratio_num":3,"ratio_den":10,"pay_ratio":0.3,"source":"points_policy"}`)
	order2 := makeOrder(6800, 0, 0, `{"ratio_num":3,"ratio_den":10,"pay_ratio":0.3,"source":"points_policy"}`)

	router := testRouter3582(userID, func(r *gin.Engine) {
		h := NewUserRentalHandler()
		r.POST("/api/rental/calculate", h.CalculateRental)
		r.POST("/api/pay/calculate", CalculatePayment)
	})
	return &gift3582Fixture{
		db: db, router: router, tenantID: tenantID, orgID: orgID,
		userID: userID, instrumentID: instrumentID,
	}, order1, order2
}

func TestGiftPointsCapBase3582(t *testing.T) {
	f, order1, order2 := setupGift3582Quote(t)

	// R1.1 quote + pay/calculate: base is rent only, cap is whole points.
	code, quoteResp := postGift3582JSON(t, f.router, "/api/rental/calculate", map[string]interface{}{
		"instrument_id": f.instrumentID, "days": 30,
	})
	require.Equal(t, http.StatusOK, code, "quote resp=%v", quoteResp)
	quote := quoteResp["data"].(map[string]interface{})
	totalRent := intField3582(t, quote, "total_rent")
	depositCents := intField3582(t, quote, "deposit")
	shippingCents := intField3582(t, quote, "shipping_fee")
	cashToPay := intField3582(t, quote, "cash_to_pay")
	quoteCapYuan := intField3582(t, quote, "gift_points_max")

	code, payResp := postGift3582JSON(t, f.router, "/api/pay/calculate", map[string]interface{}{
		"type": "rent", "id": order1,
	})
	require.Equal(t, http.StatusOK, code, "pay calc resp=%v", payResp)
	payData := payResp["data"].(map[string]interface{})
	payAmount := intField3582(t, payData, "amount")
	wallet := payData["wallet"].(map[string]interface{})
	payCapCents := intField3582(t, wallet, "max_gift_amount")
	payRatio := floatField3582(t, wallet, "max_gift_ratio")

	require.Equal(t, int64(300000), totalRent)
	require.Equal(t, int64(20000), depositCents)
	require.Equal(t, int64(5000), shippingCents)
	require.Equal(t, int64(320000), cashToPay)
	require.Equal(t, int64(320000), payAmount)
	require.Equal(t, int64(900), quoteCapYuan, "quote cap = floor(300000*3/(100*10)) = 900")
	require.Equal(t, int64(90000), payCapCents, "pay cap = 900 points * 100 cents")
	require.InDelta(t, 0.3, payRatio, 1e-9)

	parity := int64(0)
	if quoteCapYuan*100 == payCapCents {
		parity = 1
	}
	require.Equal(t, int64(1), parity)

	// Negative: old deposit/shipping-inclusive bases must not appear.
	quoteDepositIncluded := int64(0)
	if quoteCapYuan == 960 {
		quoteDepositIncluded = 1
	}
	payDepositIncluded := int64(0)
	if payCapCents == 96000 {
		payDepositIncluded = 1
	}
	shippingExcluded := int64(0)
	if quoteCapYuan != 915 && payCapCents != 91500 {
		shippingExcluded = 1
	}
	require.Equal(t, int64(0), quoteDepositIncluded)
	require.Equal(t, int64(0), payDepositIncluded)
	require.Equal(t, int64(1), shippingExcluded)

	// R1.2 whole-point anti-regression on 6800c rent base: 20 points = 2000c (not 2040c).
	code, payResp2 := postGift3582JSON(t, f.router, "/api/pay/calculate", map[string]interface{}{
		"type": "rent", "id": order2,
	})
	require.Equal(t, http.StatusOK, code, "pay calc 6800 resp=%v", payResp2)
	wallet2 := payResp2["data"].(map[string]interface{})["wallet"].(map[string]interface{})
	wholePointCapCents := intField3582(t, wallet2, "max_gift_amount")
	require.Equal(t, int64(2000), wholePointCapCents, "6800c * 3/10 -> 20 whole points = 2000c")
	require.NotEqual(t, int64(2040), wholePointCapCents)
	nonWholeRejected := b2i3582(wholePointCapCents != 2040)

	t.Logf("QUOTE_CAP_YUAN=%d", quoteCapYuan)
	t.Logf("PAY_MAX_GIFT_CENTS=%d", payCapCents)
	t.Logf("QUOTE_PAY_UNIT_PARITY=%d", parity)
	t.Logf("QUOTE_DEPOSIT_INCLUDED=%d", quoteDepositIncluded)
	t.Logf("PAY_DEPOSIT_INCLUDED=%d", payDepositIncluded)
	t.Logf("SHIPPING_EXCLUDED=%d", shippingExcluded)
	t.Logf("PAY_AMOUNT_CENTS=%d", payAmount)
	t.Logf("WHOLE_POINT_CAP_CENTS=%d", wholePointCapCents)
	t.Logf("NON_WHOLE_CAP_REJECTED=%d", nonWholeRejected)
}

func TestGiftPointsPrepayPolicy3582(t *testing.T) {
	// R2.1 non-rent/renewal types carrying gift_used>0 are rejected without records.
	fType := setupGift3582Prepay(t, gift3582OrderOpts{
		totalCents: 10000, snapshot: `{"ratio_num":1,"ratio_den":1,"pay_ratio":1,"source":"points_policy"}`, balanceCents: 20000,
	})
	typeCases := []struct {
		orderType string
		wantMsg   string
		token     string
	}{
		{"repair", "该支付类型不支持乐币抵扣", "PREPAY_REPAIR_REJECTED"},
		{"damage", "该支付类型不支持乐币抵扣", "PREPAY_DAMAGE_REJECTED"},
		{"payment_shortfall", "该支付类型不支持乐币抵扣", "PREPAY_SHORTFALL_REJECTED"},
		{"loss", "该支付类型不支持乐币抵扣", "PREPAY_LOSS_REJECTED"},
		{"membership", "会员费不支持乐币抵扣", "PREPAY_MEMBERSHIP_REJECTED"},
	}
	typeVals := map[string]int64{}
	for _, tc := range typeCases {
		before := countGift3582PaymentRecords(t, fType.db)
		w, resp := postGift3582Prepay(t, fType.router, map[string]interface{}{
			"order_id": fType.orderID, "order_type": tc.orderType, "amount": 1, "gift_used": 1,
		})
		after := countGift3582PaymentRecords(t, fType.db)
		ok := w.Code == http.StatusBadRequest && resp.Code == 40002 && resp.Message == tc.wantMsg && before == after
		typeVals[tc.token] = int64(b2i3582(ok))
		require.Equal(t, int64(1), typeVals[tc.token], "%s got http=%d resp=%+v body=%s", tc.token, w.Code, resp, w.Body.String())
	}

	// R2.2 non-whole gift_used=0.5 rejected without records.
	beforeWhole := countGift3582PaymentRecords(t, fType.db)
	wNonWhole, respNonWhole := postGift3582Prepay(t, fType.router, map[string]interface{}{
		"order_id": fType.orderID, "order_type": "rent", "amount": 99.5, "gift_used": 0.5,
	})
	afterWhole := countGift3582PaymentRecords(t, fType.db)
	nonWholeRejected := int64(b2i3582(
		wNonWhole.Code == http.StatusBadRequest && respNonWhole.Code == 40002 &&
			respNonWhole.Message == "乐币必须为整点数（100 分/点）" && beforeWhole == afterWhole,
	))
	require.Equal(t, int64(1), nonWholeRejected, "non-whole gift rejected: http=%d resp=%+v body=%s", wNonWhole.Code, respNonWhole, wNonWhole.Body.String())

	// R2.3 snapshot ratio wins over changed live policy; 901 points exceeds snapshot cap 900.
	snapStr := `{"ratio_num":3,"ratio_den":10,"pay_ratio":0.3,"source":"points_policy"}`
	fSnap := setupGift3582Prepay(t, gift3582OrderOpts{
		totalCents: 300000, snapshot: snapStr, balanceCents: 500000,
	})
	live := 0.9
	require.NoError(t, fSnap.db.Create(&models.GiftPolicy{
		LevelID: 0, PayRatio: live, ReferralRatio: 0, ReferralRegPoints: 0, IsActive: true,
	}).Error)
	beforeSnap := countGift3582PaymentRecords(t, fSnap.db)
	wSnap, respSnap := postGift3582Prepay(t, fSnap.router, map[string]interface{}{
		"order_id": fSnap.orderID, "order_type": "rent", "amount": 2099, "gift_used": 901,
	})
	afterSnap := countGift3582PaymentRecords(t, fSnap.db)
	snapshotOverCap := wSnap.Code == http.StatusBadRequest && respSnap.Code == 40002 &&
		respSnap.Message == "乐币抵扣超出本单上限" && beforeSnap == afterSnap
	require.True(t, snapshotOverCap, "snapshot cap must reject 901: http=%d resp=%+v body=%s", wSnap.Code, respSnap, wSnap.Body.String())

	// R2.4 whole-point cap on 6800c: 21 points rejected, 20 points accepted.
	fWhole := setupGift3582Prepay(t, gift3582OrderOpts{
		totalCents: 6800, snapshot: snapStr, balanceCents: 500000,
	})
	beforeWholeCap := countGift3582PaymentRecords(t, fWhole.db)
	wCap, respCap := postGift3582Prepay(t, fWhole.router, map[string]interface{}{
		"order_id": fWhole.orderID, "order_type": "rent", "amount": 47, "gift_used": 21,
	})
	afterWholeCap := countGift3582PaymentRecords(t, fWhole.db)
	wholePointCapRejected := int64(b2i3582(
		wCap.Code == http.StatusBadRequest && respCap.Code == 40002 &&
			respCap.Message == "乐币抵扣超出本单上限" && beforeWholeCap == afterWholeCap,
	))
	require.Equal(t, int64(1), wholePointCapRejected, "21 points must exceed whole-point cap 20: http=%d resp=%+v body=%s", wCap.Code, respCap, wCap.Body.String())

	useGift3582Client(t)
	wAccept, respAccept := postGift3582Prepay(t, fWhole.router, map[string]interface{}{
		"order_id": fWhole.orderID, "order_type": "rent", "amount": 48, "gift_used": 20,
	})
	require.Equal(t, http.StatusOK, wAccept.Code, "20 points must be accepted: http=%d resp=%+v body=%s", wAccept.Code, respAccept, wAccept.Body.String())
	require.Equal(t, 20000, respAccept.Code)
	wholePointCapAcceptOK := wAccept.Code == http.StatusOK && respAccept.Code == 20000

	// R2.5 legal pure-gift rent and renewal paths (0 cash path).
	fLegal := setupGift3582Prepay(t, gift3582OrderOpts{
		totalCents: 10000, snapshot: `{"ratio_num":1,"ratio_den":1,"pay_ratio":1,"source":"points_policy"}`, balanceCents: 20000,
	})
	wRent, respRent := postGift3582Prepay(t, fLegal.router, map[string]interface{}{
		"order_id": fLegal.orderID, "order_type": "rent", "amount": 0, "gift_used": 100,
	})
	var rentRec models.OrderPaymentRecord
	_ = fLegal.db.Where("order_id = ? AND order_type = ? AND status = ?", fLegal.orderID, "rent", "paid").First(&rentRec).Error
	rentAllowed := int64(b2i3582(
		wRent.Code == http.StatusOK && respRent.Code == 20000 &&
			rentRec.ID != "" && rentRec.Method != nil && *rentRec.Method == "points" &&
			rentRec.GiftPointsUsed == models.Cents(10000),
	))
	require.Equal(t, int64(1), rentAllowed, "pure gift rent failed: http=%d resp=%+v rec=%+v body=%s", wRent.Code, respRent, rentRec, wRent.Body.String())

	days := 10
	prevRenewal := models.OrderPaymentRecord{
		ID:        uuid.NewString(),
		TenantID:  fLegal.tenantID,
		UserID:    fLegal.userID,
		OrderID:   &fLegal.orderID,
		OrderType: "renewal",
		Type:      "payment",
		Status:    "pending",
		Amount:    models.Cents(10000),
		Days:      &days,
		CreatedAt: time.Now().Add(time.Second),
		UpdatedAt: time.Now().Add(time.Second),
	}
	require.NoError(t, fLegal.db.Create(&prevRenewal).Error)
	wRenewal, respRenewal := postGift3582Prepay(t, fLegal.router, map[string]interface{}{
		"order_id": fLegal.orderID, "order_type": "renewal", "amount": 0, "gift_used": 100,
	})
	var renewalRec models.OrderPaymentRecord
	_ = fLegal.db.Where("order_id = ? AND order_type = ? AND status = ?", fLegal.orderID, "renewal", "paid").
		Order("created_at desc").First(&renewalRec).Error
	renewalAllowed := int64(b2i3582(
		wRenewal.Code == http.StatusOK && respRenewal.Code == 20000 &&
			renewalRec.ID != "" && renewalRec.Method != nil && *renewalRec.Method == "points" &&
			renewalRec.GiftPointsUsed == models.Cents(10000),
	))
	require.Equal(t, int64(1), renewalAllowed, "pure gift renewal failed: http=%d resp=%+v rec=%+v body=%s", wRenewal.Code, respRenewal, renewalRec, wRenewal.Body.String())

	snapshotRatioUsed := b2i3582(snapshotOverCap)
	overCapRejected := b2i3582(snapshotOverCap)

	t.Logf("PREPAY_REPAIR_REJECTED=%d", typeVals["PREPAY_REPAIR_REJECTED"])
	t.Logf("PREPAY_DAMAGE_REJECTED=%d", typeVals["PREPAY_DAMAGE_REJECTED"])
	t.Logf("PREPAY_SHORTFALL_REJECTED=%d", typeVals["PREPAY_SHORTFALL_REJECTED"])
	t.Logf("PREPAY_LOSS_REJECTED=%d", typeVals["PREPAY_LOSS_REJECTED"])
	t.Logf("PREPAY_MEMBERSHIP_REJECTED=%d", typeVals["PREPAY_MEMBERSHIP_REJECTED"])
	t.Logf("PREPAY_NON_WHOLE_REJECTED=%d", nonWholeRejected)
	t.Logf("PREPAY_SNAPSHOT_RATIO_USED=%d", snapshotRatioUsed)
	t.Logf("PREPAY_OVER_CAP_REJECTED=%d", overCapRejected)
	t.Logf("PREPAY_WHOLE_POINT_CAP_REJECTED=%d", wholePointCapRejected)
	t.Logf("PREPAY_RENT_ALLOWED=%d", rentAllowed)
	t.Logf("PREPAY_RENEWAL_ALLOWED=%d", renewalAllowed)
	_ = wholePointCapAcceptOK
}

type gift3582LegacyFixture struct {
	db           *gorm.DB
	router       *gin.Engine
	tenantID     string
	orgID        string
	userID       string
	instrumentID string
}

func setupGift3582Legacy(t *testing.T) *gift3582LegacyFixture {
	t.Helper()
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	testfixtures.SetupWechatPayMock(t)

	tenantID := uuid.NewString()
	orgID := tenantID
	userID := uuid.NewString()
	instID := uuid.NewString()
	testfixtures.SeedTenantFK(t, db, tenantID)

	baseRate := 100.0
	deposit := 500.0
	require.NoError(t, db.Create(&models.Instrument{
		ID: instID, TenantID: tenantID, OrgID: &orgID, StockStatus: models.StockStatusAvailable,
		BaseDailyRate: models.ToCentsPtr(&baseRate), Deposit: models.ToCentsPtr(&deposit),
		Pricing: `{"daily_rent":100.0,"deposit":500.0}`,
	}).Error)
	require.NoError(t, db.Where("is_system_default = ?", true).Delete(&models.PricingTemplate{}).Error)
	require.NoError(t, db.Create(&models.PricingTemplate{
		ID: uuid.NewString(), Code: "default-3582-" + uuid.NewString()[:8], Name: "Default3582",
		IsSystemDefault: true, IsActive: true,
		ConfigSchema: `{"tiers":[{"days_max":30,"discount_percent":0},{"days_max":365,"discount_percent":20}],"deposit_ratio":0}`,
	}).Error)
	testutil.SeedVerifiedCustomer(t, db, tenantID, orgID, userID)
	require.NoError(t, db.Create(&models.PointsPolicy{
		ID: uuid.NewString(), ScopeType: "system", MaxPayRatio: 0.3, IsActive: true,
	}).Error)
	seedPointsBatch(t, db, userID, models.FromYuan(2000))

	router := testRouter3582(userID, func(r *gin.Engine) {
		h := NewUserRentalHandler()
		r.POST("/api/user/orders", h.CreateOrder)
		r.POST("/api/pay/calculate", CalculatePayment)
		r.POST("/api/pay/prepay", PrepayOrder)
	})
	return &gift3582LegacyFixture{
		db: db, router: router, tenantID: tenantID, orgID: orgID,
		userID: userID, instrumentID: instID,
	}
}

func (f *gift3582LegacyFixture) addCoupon3582(t *testing.T) {
	t.Helper()
	policyID := uuid.NewString()
	require.NoError(t, f.db.Create(&models.DiscountPolicy{
		ID: policyID, Name: "P3582-" + policyID[:8], RentDiscount: 0.9, IsActive: true,
	}).Error)
	require.NoError(t, f.db.Create(&models.DiscountCode{
		ID: uuid.NewString(), Code: "CPN3582", PolicyID: policyID, IsActive: true,
	}).Error)
}

func orderBody3582(f *gift3582LegacyFixture, extra map[string]interface{}) map[string]interface{} {
	body := map[string]interface{}{
		"instrument_id": f.instrumentID,
		"start_date":    "2026-07-01",
		"end_date":      "2026-07-30",
		"rent_days":     30,
	}
	for k, v := range extra {
		body[k] = v
	}
	return body
}

func countGift3582Orders(t *testing.T, db *gorm.DB) int64 {
	t.Helper()
	var n int64
	require.NoError(t, db.Model(&models.Order{}).Count(&n).Error)
	return n
}

func TestGiftPointsLegacyOrder3582(t *testing.T) {
	f := setupGift3582Legacy(t)
	f.addCoupon3582(t)

	// R3.1 coupon-after base 270000c, cap 810 points; 850 rejected, 810 accepted.
	beforeOrders := countGift3582Orders(t, f.db)
	code850, resp850 := postGift3582JSON(t, f.router, "/api/user/orders", orderBody3582(f, map[string]interface{}{
		"discount_code": "CPN3582", "gift_points_used": 850,
	}))
	after850 := countGift3582Orders(t, f.db)
	overCapRejected := int64(b2i3582(code850 == http.StatusBadRequest && beforeOrders == after850))
	require.Equal(t, int64(1), overCapRejected, "850 points must be rejected: code=%d resp=%v", code850, resp850)

	code810, resp810 := postGift3582JSON(t, f.router, "/api/user/orders", orderBody3582(f, map[string]interface{}{
		"discount_code": "CPN3582", "gift_points_used": 810,
	}))
	require.Equal(t, http.StatusCreated, code810, "810 points order resp=%v", resp810)
	data810 := resp810["data"].(map[string]interface{})
	orderID := data810["order_id"].(string)
	var order models.Order
	require.NoError(t, f.db.Where("id = ?", orderID).First(&order).Error)
	require.Equal(t, models.Cents(81000), order.GiftPointsUsed)
	require.Equal(t, models.Cents(50000), order.Deposit)
	require.Equal(t, models.Cents(239000), order.CashPaid)
	require.NotNil(t, order.PointsPolicySnapshot)
	var snap map[string]interface{}
	require.NoError(t, json.Unmarshal([]byte(*order.PointsPolicySnapshot), &snap))
	snapNum := int64(snap["ratio_num"].(float64))
	snapDen := int64(snap["ratio_den"].(float64))
	require.Equal(t, int64(3), snapNum)
	require.Equal(t, int64(10), snapDen)
	require.Equal(t, "points_policy", snap["source"])

	couponAfterBase := b2i3582(overCapRejected == 1 && order.CashPaid == models.Cents(239000))
	depositExcluded := b2i3582(overCapRejected == 1 && order.GiftPointsUsed == models.Cents(81000))

	// R3.2 non-whole gift 810.5 rejected and does not create an order.
	beforeNonWhole := countGift3582Orders(t, f.db)
	codeNonWhole, respNonWhole := postGift3582JSON(t, f.router, "/api/user/orders", orderBody3582(f, map[string]interface{}{
		"discount_code": "CPN3582", "gift_points_used": 810.5,
	}))
	afterNonWhole := countGift3582Orders(t, f.db)
	nonWholeRejected := int64(b2i3582(
		codeNonWhole == http.StatusBadRequest && beforeNonWhole == afterNonWhole,
	))
	require.Equal(t, int64(1), nonWholeRejected, "non-whole order must reject: code=%d resp=%v", codeNonWhole, respNonWhole)

	// R3.5 snapshot immutable after live policy changes to 0.9 (must run on f before other fixtures reset the DB).
	require.NoError(t, f.db.Create(&models.GiftPolicy{
		LevelID: 0, PayRatio: 0.9, ReferralRatio: 0, ReferralRegPoints: 0, IsActive: true,
	}).Error)
	require.NoError(t, f.db.Model(&models.PointsPolicy{}).Where("1 = 1").Update("max_pay_ratio", 0.9).Error)

	codePay, respPay := postGift3582JSON(t, f.router, "/api/pay/calculate", map[string]interface{}{
		"type": "rent", "id": orderID,
	})
	require.Equal(t, http.StatusOK, codePay, "pay calc resp=%v", respPay)
	payData := respPay["data"].(map[string]interface{})
	payAmount := intField3582(t, payData, "amount")
	payWallet := payData["wallet"].(map[string]interface{})
	payCap := intField3582(t, payWallet, "max_gift_amount")
	payRatio := floatField3582(t, payWallet, "max_gift_ratio")
	require.Equal(t, int64(320000), payAmount)
	require.Equal(t, int64(81000), payCap, "snapshot 3/10 on 270000c = 810 points = 81000c")
	require.InDelta(t, 0.3, payRatio, 1e-9)

	codePrepay, respPrepay := postGift3582JSON(t, f.router, "/api/pay/prepay", map[string]interface{}{
		"order_id": orderID, "order_type": "rent", "amount": 2389, "gift_used": 811,
	})
	prepayRejected := codePrepay == http.StatusBadRequest &&
		respPrepay["code"].(float64) == 40002 &&
		respPrepay["message"] == "乐币抵扣超出本单上限"
	require.True(t, prepayRejected, "prepay 811 must be rejected against snapshot cap 810: code=%d resp=%v", codePrepay, respPrepay)
	snapshotImmutable := b2i3582(payCap == 81000 && prepayRejected)

	// R3.3 dual policy: GiftPolicy 0.2 wins over PointsPolicy 0.4.
	fDual := setupGift3582Legacy(t)
	require.NoError(t, fDual.db.Where("1 = 1").Delete(&models.PointsPolicy{}).Error)
	require.NoError(t, fDual.db.Create(&models.PointsPolicy{
		ID: uuid.NewString(), ScopeType: "system", MaxPayRatio: 0.4, IsActive: true,
	}).Error)
	require.NoError(t, fDual.db.Create(&models.GiftPolicy{
		LevelID: 0, PayRatio: 0.2, ReferralRatio: 0, ReferralRegPoints: 0, IsActive: true,
	}).Error)
	codeDual, respDual := postGift3582JSON(t, fDual.router, "/api/user/orders", orderBody3582(fDual, nil))
	require.Equal(t, http.StatusCreated, codeDual, "dual policy order resp=%v", respDual)
	dualOrderID := respDual["data"].(map[string]interface{})["order_id"].(string)
	var dualOrder models.Order
	require.NoError(t, fDual.db.Where("id = ?", dualOrderID).First(&dualOrder).Error)
	var dualSnap map[string]interface{}
	require.NoError(t, json.Unmarshal([]byte(*dualOrder.PointsPolicySnapshot), &dualSnap))
	priorityOK := dualSnap["source"] == "gift_policy" &&
		int64(dualSnap["ratio_num"].(float64)) == 1 && int64(dualSnap["ratio_den"].(float64)) == 5

	// R3.3b GiftPolicy pay_ratio=0 is a valid 0/1 (no fallback to default 0.3).
	fZero := setupGift3582Legacy(t)
	require.NoError(t, fZero.db.Where("1 = 1").Delete(&models.PointsPolicy{}).Error)
	require.NoError(t, fZero.db.Create(&models.GiftPolicy{
		LevelID: 0, PayRatio: 0, ReferralRatio: 0, ReferralRegPoints: 0, IsActive: true,
	}).Error)
	require.NoError(t, fZero.db.Model(&models.GiftPolicy{}).Where("level_id = ?", 0).Update("pay_ratio", 0).Error)
	beforeZero := countGift3582Orders(t, fZero.db)
	codeZero, respZero := postGift3582JSON(t, fZero.router, "/api/user/orders", orderBody3582(fZero, map[string]interface{}{
		"gift_points_used": 1,
	}))
	afterZero := countGift3582Orders(t, fZero.db)
	zeroRejected := codeZero == http.StatusBadRequest && beforeZero == afterZero
	require.True(t, zeroRejected, "pay_ratio=0 must reject gift usage: code=%d resp=%v", codeZero, respZero)

	// R3.4 default fallback 3/10 and legacy pay_ratio-only snapshot normalization.
	fDefault := setupGift3582Legacy(t)
	require.NoError(t, fDefault.db.Where("1 = 1").Delete(&models.GiftPolicy{}).Error)
	require.NoError(t, fDefault.db.Where("1 = 1").Delete(&models.PointsPolicy{}).Error)
	snapDefault, okDefault := buildPointsPolicySnapshot(fDefault.db, 0, fDefault.tenantID, fDefault.orgID)
	require.True(t, okDefault)
	var defaultMap map[string]interface{}
	require.NoError(t, json.Unmarshal([]byte(snapDefault), &defaultMap))
	defaultOK := int64(defaultMap["ratio_num"].(float64)) == 3 &&
		int64(defaultMap["ratio_den"].(float64)) == 10 && defaultMap["source"] == "default"
	oldSnap := `{"pay_ratio":0.3}`
	oldNum, oldDen, oldOK := resolveOrderPointsRatio(fDefault.db, models.Order{
		UserID: fDefault.userID, TenantID: fDefault.tenantID, OrgID: fDefault.orgID,
		PointsPolicySnapshot: &oldSnap,
	})
	oldSnapshotOK := oldOK && oldNum == 3 && oldDen == 10
	require.True(t, defaultOK, "default snapshot mismatch: %v", defaultMap)
	require.True(t, oldSnapshotOK, "legacy pay_ratio snapshot mismatch: %d/%d ok=%v", oldNum, oldDen, oldOK)

	t.Logf("ORDER_COUPON_AFTER_BASE=%d", couponAfterBase)
	t.Logf("ORDER_DEPOSIT_EXCLUDED=%d", depositExcluded)
	t.Logf("ORDER_OVER_CAP_REJECTED=%d", overCapRejected)
	t.Logf("ORDER_NON_WHOLE_REJECTED=%d", nonWholeRejected)
	t.Logf("ORDER_SNAPSHOT_RATIO_NUM=%d", snapNum)
	t.Logf("ORDER_SNAPSHOT_RATIO_DEN=%d", snapDen)
	t.Logf("ORDER_GIFT_POLICY_PRIORITY=%d", b2i3582(priorityOK))
	t.Logf("ORDER_SNAPSHOT_IMMUTABLE=%d", snapshotImmutable)
}
