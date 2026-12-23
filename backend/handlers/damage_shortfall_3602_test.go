package handlers

// #3602：定损补缴金额单一权威（面板预览 / 接受定损 / 支付计算 / prepay 同源）。
// 夹具按生产订单 YL20261218-001：30 天合同、base_daily_rent=100（分/天）、
// tier_segments rate=100 days=30 subtotal=3000、total_amount=3000；优惠券 3000
// 抵完租金；物流 1000；定损 10000；同日归还（实租 1 天）；押金 0。
// 期望：全部入口 11000 分（¥110.00），不得出现 18000 / 8100 旧值。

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
)

type damage3602Fixture struct {
	TenantID string
	OrgID    string
	UserID   string
	Order    models.Order
	Report   models.DamageReport
}

func seedDamage3602(t *testing.T, db *gorm.DB, legacyInflated bool) damage3602Fixture {
	t.Helper()

	tenantID := uuid.NewString()
	orgID := tenantID
	userID := uuid.NewString()
	instID := uuid.NewString()
	testfixtures.SeedTenantFK(t, db, tenantID)
	testfixtures.SeedUserFK(t, db, userID, tenantID, orgID)
	testfixtures.SeedInstrumentFK(t, db, instID, tenantID, orgID)

	delivered := time.Date(2026, 12, 18, 18, 54, 41, 0, time.UTC)
	returned := time.Date(2026, 12, 18, 18, 55, 4, 0, time.UTC)
	pb := `{"base_daily_rent":100,"rent_days":30,"deposit":0,"total_amount":3000,` +
		`"tier_segments":[{"tier":1,"days":30,"rate":100,"discount":1,"subtotal":3000}]}`
	order := models.Order{
		ID:               uuid.NewString(),
		TenantID:         tenantID,
		OrgID:            orgID,
		UserID:           userID,
		InstrumentID:     instID,
		Level:            "entry",
		LeaseTerm:        30,
		Status:           models.OrderStatusPendingDamageResponse,
		StartDate:        strPtr("2026-12-18"),
		EndDate:          strPtr("2027-01-16"),
		DeliveredAt:      &delivered,
		ReturnedAt:       &returned,
		Deposit:          0,
		CashPaid:         0,
		ShippingFee:      models.Cents(1000),
		CouponDiscount:   models.Cents(3000),
		PricingBreakdown: &pb,
	}
	testfixtures.SeedOrderParents(t, db, &order)
	require.NoError(t, db.Create(&order).Error)

	tradeNo := "dmg3602rent" + uuid.NewString()[:10]
	require.NoError(t, db.Create(&models.OrderPaymentRecord{
		ID:             uuid.NewString(),
		TenantID:       tenantID,
		OrgID:          &orgID,
		UserID:         userID,
		OrderID:        &order.ID,
		OutTradeNo:     &tradeNo,
		OrderType:      "rent",
		Amount:         models.Cents(0),
		CouponDiscount: models.Cents(3000),
		Type:           "payment",
		Status:         "paid",
		Method:         strPtr("jsapi"),
	}).Error)

	insertInitialTermVersion(db, &order)
	if legacyInflated {
		require.NoError(t, db.Model(&models.OrderTermVersion{}).
			Where("order_id = ? AND version = 1", order.ID).
			Update("total_amount", models.Cents(300000)).Error)
	}

	damageAmount := models.Cents(10000)
	report := models.DamageReport{
		ID:                uuid.NewString(),
		TenantID:          tenantID,
		OrgID:             orgID,
		LeaseID:           order.ID,
		InstrumentID:      instID,
		UserID:            userID,
		DamageAmount:      &damageAmount,
		DamageDescription: "面板划痕",
		Status:            "pending",
	}
	require.NoError(t, db.Create(&report).Error)

	return damage3602Fixture{TenantID: tenantID, OrgID: orgID, UserID: userID, Order: order, Report: report}
}

func cents3602(v interface{}) int64 {
	switch n := v.(type) {
	case int64:
		return n
	case int:
		return int64(n)
	case float64:
		return int64(math.Round(n))
	case models.Cents:
		return int64(n)
	default:
		return -1
	}
}

type damage3602Run struct {
	panelShortfall  int64
	paycalcAmount   int64
	agreePending    int64
	detailsKeysOK   bool
	detailsSumOK    bool
	oldAmountAbsent bool
	agreeAmountYuan float64
}

func runDamage3602Scenario(t *testing.T, db *gorm.DB, fx damage3602Fixture) damage3602Run {
	t.Helper()

	panel, err := buildDamagePanelData(db, &fx.Order, &fx.Report, nil, nil)
	if err != nil {
		t.Fatalf("buildDamagePanelData: %v", err)
	}
	panelShortfall := cents3602(panel["shortfall"])
	require.Equal(t, int64(11000), panelShortfall, "panel shortfall = 11000")
	require.Equal(t, int64(0), cents3602(panel["refund"]), "panel refund = 0")
	require.Equal(t, int64(0), cents3602(panel["paid_total"]), "panel paid_total = 0")
	require.Equal(t, int64(0), cents3602(panel["actual_rent_amount"]), "panel actual_rent_amount = 0")
	require.Equal(t, int64(1000), cents3602(panel["shipping_fee"]), "panel shipping_fee = 1000")

	var calcResp PaymentCalculateResponse
	if err := loadDamagePayment(db, fx.Report.ID, &calcResp); err != nil {
		t.Fatalf("loadDamagePayment: %v", err)
	}
	paycalcAmount := int64(math.Round(calcResp.Amount))
	require.Equal(t, int64(11000), paycalcAmount, "pay/calculate amount = 11000")

	// #3709: details now include split-account keys (cents keys are models.Cents;
	// points keys int64; direction is a string enum).
	wantDetails := map[string]int64{
		"rent_subtotal":       0,
		"deposit":             0,
		"shipping_fee":        1000,
		"paid_total":          0,
		"damage_amount":       10000,
		"deposit_deduction":   0,
		"pay_amount":          11000,
		"refund_amount":       0,
		"points_used":         0,
		"points_cap":          0,
		"points_consumed":     0,
		"points_refund":       0,
		"points_refund_cents": 0,
		"net_cash":            -11000,
	}
	detailsKeysOK := len(calcResp.Details) == len(wantDetails)+1
	for key, want := range wantDetails {
		if key == "points_used" || key == "points_cap" || key == "points_consumed" || key == "points_refund" {
			v, ok := calcResp.Details[key].(int64)
			if !ok || v != want {
				detailsKeysOK = false
			}
			continue
		}
		v, ok := calcResp.Details[key].(models.Cents)
		if !ok || int64(v) != want {
			detailsKeysOK = false
		}
	}
	if dir, ok := calcResp.Details["net_cash_direction"].(string); !ok || dir != "shortfall" {
		detailsKeysOK = false
	}
	require.True(t, detailsKeysOK, "details must expose split-account keys: %#v", calcResp.Details)
	rent := cents3602(calcResp.Details["rent_subtotal"])
	shipping := cents3602(calcResp.Details["shipping_fee"])
	damage := cents3602(calcResp.Details["damage_amount"])
	paidTotal := cents3602(calcResp.Details["paid_total"])
	pay := cents3602(calcResp.Details["pay_amount"])
	netCash := cents3602(calcResp.Details["net_cash"])
	pointsRefund := cents3602(calcResp.Details["points_refund"])
	expectedPay := rent + shipping + damage - paidTotal
	if expectedPay < 0 {
		expectedPay = 0
	}
	detailsSumOK := pay == expectedPay && pay == 11000 && netCash == -pay && pointsRefund == 0
	require.True(t, detailsSumOK, "split-account equation: pay_amount == rent + shipping + damage - paid_total; net_cash == -pay")

	router := newCustomerRouter(fx.UserID, func(r *gin.Engine) {
		r.POST("/api/user/appeals/:id/agree", (&AppealHandler{}).AgreeDamage)
		r.GET("/api/user/notifications/:id", GetNotificationDetail)
	})
	req := httptest.NewRequest("POST", "/api/user/appeals/"+fx.Report.ID+"/agree", nil)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var agreeResp struct {
		Code int `json:"code"`
		Data struct {
			PaymentRequired bool    `json:"payment_required"`
			Amount          float64 `json:"amount"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &agreeResp))
	require.Equal(t, 20000, agreeResp.Code, w.Body.String())
	require.True(t, agreeResp.Data.PaymentRequired, "payment required")
	require.InDelta(t, 110.0, agreeResp.Data.Amount, 0.001, "agree response amount = 110 yuan")

	var rec models.OrderPaymentRecord
	require.NoError(t, db.Where("order_id = ? AND order_type = ? AND status = ?",
		fx.Order.ID, "payment_shortfall", "pending").First(&rec).Error)
	agreePending := int64(rec.Amount)
	require.Equal(t, int64(11000), agreePending, "pending payment_shortfall = 11000")

	// #3602 Bug1: AgreeDamage payment path must emit a payment notification
	// whose action_data carries the single-source pay_amount, and
	// GetNotificationDetail merges it into ref so MessageDetail's button shows
	// ¥110.00 rather than the stale damage−deposit fallback (¥100.00).
	var payNotif models.Notification
	require.NoError(t, db.Where("user_id = ? AND action_type = ? AND ref_id = ?",
		fx.UserID, "payment_shortfall", fx.Order.ID).Order("created_at DESC").First(&payNotif).Error,
		"AgreeDamage shortfall path must create a shortfall obligation notification")
	require.NotNil(t, payNotif.ActionData, "notification action_data present")
	require.Equal(t, "payment_shortfall", payNotif.ActionType, "notification action_type = payment_shortfall")
	require.Equal(t, "订单需补缴", payNotif.Title)
	var ad map[string]interface{}
	require.NoError(t, json.Unmarshal([]byte(*payNotif.ActionData), &ad))
	require.Equal(t, float64(11000), ad["pay_amount"], "notification action_data.pay_amount = 11000")
	require.Equal(t, float64(11000), ad["shortfall_amount"], "notification action_data.shortfall_amount = 11000")
	require.NotNil(t, ad["breakdown"], "notification action_data.breakdown present")

	reqNotif := httptest.NewRequest("GET", "/api/user/notifications/"+payNotif.ID, nil)
	wNotif := httptest.NewRecorder()
	router.ServeHTTP(wNotif, reqNotif)
	require.Equal(t, http.StatusOK, wNotif.Code, wNotif.Body.String())
	var notifResp struct {
		Code int `json:"code"`
		Data struct {
			Ref map[string]interface{} `json:"ref"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(wNotif.Body.Bytes(), &notifResp))
	require.Equal(t, 20000, notifResp.Code, wNotif.Body.String())
	require.Equal(t, float64(11000), notifResp.Data.Ref["pay_amount"],
		"GetNotificationDetail ref.pay_amount = 11000 (MessageDetail button source)")
	require.Equal(t, fx.Order.ID, notifResp.Data.Ref["order_id"], "ref.order_id matches order")

	oldAbsent := panelShortfall != 18000 && paycalcAmount != 18000 && agreePending != 18000 &&
		panelShortfall != 8100 && paycalcAmount != 8100 && agreePending != 8100 &&
		pay != 18000 && pay != 8100
	require.True(t, oldAbsent, "old amounts 18000/8100 must be absent")

	return damage3602Run{
		panelShortfall:  panelShortfall,
		paycalcAmount:   paycalcAmount,
		agreePending:    agreePending,
		detailsKeysOK:   detailsKeysOK,
		detailsSumOK:    detailsSumOK,
		oldAmountAbsent: oldAbsent,
		agreeAmountYuan: agreeResp.Data.Amount,
	}
}

func TestDamageShortfall3602_SingleSource(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	fx := seedDamage3602(t, db, false)
	run := runDamage3602Scenario(t, db, fx)
	fmt.Printf("D3602_PANEL_SHORTFALL=%d\n", run.panelShortfall)
	fmt.Printf("D3602_PAYCALC_AMOUNT=%d\n", run.paycalcAmount)
	fmt.Printf("D3602_AGREE_PENDING=%d\n", run.agreePending)
	singleSource := int64(0)
	if run.panelShortfall == run.paycalcAmount && run.paycalcAmount == run.agreePending {
		singleSource = 1
	}
	fmt.Printf("D3602_SINGLE_SOURCE=%d\n", singleSource)
	keys := 0
	if run.detailsKeysOK {
		keys = 1
	}
	fmt.Printf("D3602_RECEIPT_KEYS=%d\n", keys)
	sumOK := 0
	if run.detailsSumOK {
		sumOK = 1
	}
	fmt.Printf("D3602_RECEIPT_SUM_OK=%d\n", sumOK)
	oldAbsent := 0
	if run.oldAmountAbsent {
		oldAbsent = 1
	}
	fmt.Printf("D3602_OLD_AMOUNT_ABSENT=%d\n", oldAbsent)

	t.Run("legacy_inflated_version", func(t *testing.T) {
		ldb := testfixtures.SetupTestDB(t)
		legacy := seedDamage3602(t, ldb, true)
		lr := runDamage3602Scenario(t, ldb, legacy)
		require.Equal(t, run.panelShortfall, lr.panelShortfall)
		require.Equal(t, run.paycalcAmount, lr.paycalcAmount)
		require.Equal(t, run.agreePending, lr.agreePending)
		require.Equal(t, int64(11000), lr.panelShortfall)
	})
}

func TestDamageReceipt3602_DepositBreakdown(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	fx := seedDispute3291(t, db, models.OrderStatusPendingDamageResponse, false)
	bd, err := computeDamageBreakdown(db, fx.Order, nil)
	if err != nil {
		t.Fatalf("computeDamageBreakdown: %v", err)
	}

	// #3709: 分账户口径（现金实收不含乐币；逾期 10000 进入押金扣用与应付账户）。
	require.Equal(t, int64(10000), bd.RentCents, "rent = 10000")
	require.Equal(t, int64(30000), bd.DamageCents, "damage = 30000")
	require.Equal(t, int64(60000), bd.PaidTotalCents, "cash collected includes deposit = 60000")
	require.Equal(t, int64(50000), bd.DepositCents, "deposit = 50000")
	require.Equal(t, int64(10000), bd.RefundCents, "cash refundable = deposit refund 10000")
	require.Equal(t, int64(0), bd.PayCents, "pay = 0")
	require.Equal(t, int64(10000), bd.NetCashCents, "net_cash_cents")
	require.Equal(t, "refund", bd.NetDirection, "net_cash_direction")
	require.Equal(t, int64(40000), bd.DepositDeductionCents,
		"deposit_deduction = min(deposit, overdue+damage)")
	require.Equal(t, int64(50000), bd.PayableTotalCents,
		"payable_total = rent_after_coupon + overdue + shipping + damage")
	require.Equal(t, int64(0), bd.PointsRefund)
	require.Equal(t, int64(0), bd.PointsRefundCents)
	require.Equal(t, bd.NetCashCents+bd.PointsRefundCents,
		bd.CashPaidNetCents+bd.PointsUsed*100-bd.PayableTotalCents,
		"split-account identity: net_cash_cents + points_refund_cents = cash_paid_net + points_used_cents - payable_total")
}

type damage3602PrepayStub struct {
	wechatpay.Client
	nativeAmounts []int64
}

func (s *damage3602PrepayStub) CreateNativeOrder(_ context.Context, p wechatpay.NativeParams) (*wechatpay.NativeResult, error) {
	s.nativeAmounts = append(s.nativeAmounts, p.TotalAmount)
	return &wechatpay.NativeResult{CodeURL: "weixin://wxpay/bizpayurl?pr=stub3602"}, nil
}

func TestDamagePrepay3602_ServerPriced(t *testing.T) {
	gin.SetMode(gin.TestMode)
	stub := &damage3602PrepayStub{}
	wechatpay.SetClientForTesting(stub, &wechatpay.Config{
		AppID:           "wxcb44a1be70e356ed",
		NotifyURL:       "http://localhost/notify",
		RefundNotifyURL: "http://localhost/notify",
	})
	t.Cleanup(wechatpay.ResetGlobalForTesting)

	db := testfixtures.SetupTestDB(t)
	fx := seedDamage3602(t, db, false)

	router := newCustomerRouter(fx.UserID, func(r *gin.Engine) {
		r.POST("/api/pay/prepay", PrepayOrder)
	})
	body, err := json.Marshal(map[string]interface{}{
		"order_id":   fx.Order.ID,
		"order_type": "damage",
		"amount":     1.80, // stale client amount (180 cents) must be ignored
	})
	require.NoError(t, err)
	req := httptest.NewRequest("POST", "/api/pay/prepay", bytes.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("X-Client-Platform", "h5")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	var resp struct {
		Code int `json:"code"`
		Data struct {
			Success bool `json:"success"`
			Data    struct {
				OutTradeNo string `json:"out_trade_no"`
			} `json:"data"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, 20000, resp.Code, w.Body.String())
	require.NotEmpty(t, stub.nativeAmounts, "CreateNativeOrder must be called")
	prepayAmount := stub.nativeAmounts[0]
	require.Equal(t, int64(11000), prepayAmount, "Native TotalAmount = 11000 cents")

	var rec models.OrderPaymentRecord
	require.NoError(t, db.Where("order_id = ? AND order_type = ? AND status = ?",
		fx.Order.ID, "damage", "pending").Order("created_at DESC").First(&rec).Error)
	pendingAmount := int64(rec.Amount)
	require.Equal(t, int64(11000), pendingAmount, "pending record = 11000 cents (not stale 180)")

	staleIgnored := 0
	if prepayAmount == 11000 && pendingAmount == 11000 && resp.Code == 20000 {
		staleIgnored = 1
	}
	fmt.Printf("D3602_PREPAY_AMOUNT=%d\n", prepayAmount)
	fmt.Printf("D3602_PREPAY_STALE_IGNORED=%d\n", staleIgnored)
}
