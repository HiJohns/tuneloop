package handlers

import (
	"bytes"
	"encoding/json"
	"math"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"
)

type giftPolicyFixture3578 struct {
	db       *gorm.DB
	router   *gin.Engine
	tenantID string
	userID   string
	orderID  string
}

type prepayResp3578 struct {
	Code    int    `json:"code"`
	Message string `json:"message"`
}

func postPrepay3578(t *testing.T, router *gin.Engine, body map[string]interface{}) (*httptest.ResponseRecorder, prepayResp3578) {
	t.Helper()
	payload, err := json.Marshal(body)
	require.NoError(t, err)
	req := httptest.NewRequest(http.MethodPost, "/api/pay/prepay", bytes.NewBuffer(payload))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	var resp prepayResp3578
	_ = json.Unmarshal(w.Body.Bytes(), &resp)
	return w, resp
}

func setupGiftPolicyFixture3578(t *testing.T) *giftPolicyFixture3578 {
	t.Helper()
	gin.SetMode(gin.TestMode)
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

	require.NoError(t, db.Create(&models.GiftPolicy{
		LevelID:           0,
		PayRatio:          1.0,
		ReferralRatio:     0,
		ReferralRegPoints: 0,
		IsActive:          true,
	}).Error)
	seedPointsBatch(t, db, userID, models.Cents(100000))

	startDate := "2026-12-01"
	endDate := "2026-12-31"
	pricing := `{"total_amount":50}` // 5 分租金，不含押金/物流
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
		Deposit:          models.Cents(1000), // 10 元押金
		ShippingFee:      models.Cents(10),   // 0.10 元物流
		PricingBreakdown: &pricing,
	}
	// SeedOrderParents 幂等确保 orders 外键存在（tenant/user/instrument）。
	testfixtures.SeedOrderParents(t, db, &order)
	require.NoError(t, db.Create(&order).Error)

	router := gin.New()
	router.Use(func(c *gin.Context) {
		actor := testutil.MakeOrderingCustomer(userID)
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	router.POST("/api/pay/prepay", PrepayOrder)
	router.POST("/api/pay/calculate", CalculatePayment)

	return &giftPolicyFixture3578{
		db:       db,
		router:   router,
		tenantID: tenantID,
		userID:   userID,
		orderID:  orderID,
	}
}

func countPaymentRecords3578(t *testing.T, db *gorm.DB) int64 {
	t.Helper()
	var n int64
	require.NoError(t, db.Model(&models.OrderPaymentRecord{}).Count(&n).Error)
	return n
}

func TestGiftPointsPolicyGuards3578(t *testing.T) {
	f := setupGiftPolicyFixture3578(t)

	// 1. 非 rent/renewal 类型携带 gift_used=1 必须 40002 且不落支付记录。
	rejectedTokens := []string{
		"GUARD_REPAIR_REJECTED",
		"GUARD_DAMAGE_REJECTED",
		"GUARD_PAYMENT_SHORTFALL_REJECTED",
		"GUARD_LOSS_REJECTED",
		"GUARD_MEMBERSHIP_REJECTED",
	}
	rejected := map[string]int{
		"GUARD_REPAIR_REJECTED":            0,
		"GUARD_DAMAGE_REJECTED":            0,
		"GUARD_PAYMENT_SHORTFALL_REJECTED": 0,
		"GUARD_LOSS_REJECTED":              0,
		"GUARD_MEMBERSHIP_REJECTED":        0,
	}
	typeCases := []struct {
		orderType string
		wantMsg   string
		token     string
	}{
		{"repair", "该支付类型不支持乐币抵扣", "GUARD_REPAIR_REJECTED"},
		{"damage", "该支付类型不支持乐币抵扣", "GUARD_DAMAGE_REJECTED"},
		{"payment_shortfall", "该支付类型不支持乐币抵扣", "GUARD_PAYMENT_SHORTFALL_REJECTED"},
		{"loss", "该支付类型不支持乐币抵扣", "GUARD_LOSS_REJECTED"},
		{"membership", "会员费不支持乐币抵扣", "GUARD_MEMBERSHIP_REJECTED"},
	}
	for _, tc := range typeCases {
		before := countPaymentRecords3578(t, f.db)
		w, resp := postPrepay3578(t, f.router, map[string]interface{}{
			"order_id":   f.orderID,
			"order_type": tc.orderType,
			"amount":     9.60,
			"gift_used":  1,
		})
		after := countPaymentRecords3578(t, f.db)
		if w.Code == http.StatusBadRequest && resp.Code == 40002 && resp.Message == tc.wantMsg && before == after {
			rejected[tc.token] = 1
		} else {
			t.Logf("type=%s unexpected http=%d resp=%+v before=%d after=%d body=%s",
				tc.orderType, w.Code, resp, before, after, w.Body.String())
		}
	}
	for _, tok := range rejectedTokens {
		require.Equal(t, 1, rejected[tok], "%s must reject with matching 40002 and no payment record", tok)
		t.Logf("%s=%d", tok, rejected[tok])
	}

	// 2. 非整元/非整点 gift_used=0.5 必须 40002 且不落记录。
	before := countPaymentRecords3578(t, f.db)
	wNonWhole, respNonWhole := postPrepay3578(t, f.router, map[string]interface{}{
		"order_id":   f.orderID,
		"order_type": "rent",
		"amount":     10.10,
		"gift_used":  0.5,
	})
	after := countPaymentRecords3578(t, f.db)
	nonWholeRejected := 0
	if wNonWhole.Code == http.StatusBadRequest && respNonWhole.Code == 40002 &&
		respNonWhole.Message == "乐币必须为整点数（100 分/点）" && before == after {
		nonWholeRejected = 1
	} else {
		t.Logf("non-whole unexpected http=%d resp=%+v before=%d after=%d body=%s",
			wNonWhole.Code, respNonWhole, before, after, wNonWhole.Body.String())
	}
	require.Equal(t, 1, nonWholeRejected, "non-whole gift_used=0.5 must return 40002 and create no record")
	t.Logf("GUARD_NON_WHOLE_POINT_REJECTED=%d", nonWholeRejected)

	// 3. 押金/物流不进 prepay 基数：rent=50c, deposit=1000c, shipping=10c,
	//    ratio=1.0；amount=9.60 + gift_used=1 => 1060c（等于应付总额）。
	//    租金基数 50c 上限 50c < 100c => 40002 乐币抵扣超出本单上限，无记录。
	before = countPaymentRecords3578(t, f.db)
	wDeposit, respDeposit := postPrepay3578(t, f.router, map[string]interface{}{
		"order_id":   f.orderID,
		"order_type": "rent",
		"amount":     9.60,
		"gift_used":  1,
	})
	after = countPaymentRecords3578(t, f.db)
	depositExcluded := 0
	if wDeposit.Code == http.StatusBadRequest && respDeposit.Code == 40002 &&
		respDeposit.Message == "乐币抵扣超出本单上限" && before == after {
		depositExcluded = 1
	} else {
		t.Logf("deposit-excluded unexpected http=%d resp=%+v before=%d after=%d body=%s",
			wDeposit.Code, respDeposit, before, after, wDeposit.Body.String())
	}
	require.Equal(t, 1, depositExcluded, "deposit/shipping must not enter prepay gift cap base")
	t.Logf("GUARD_PREPAY_DEPOSIT_EXCLUDED=%d", depositExcluded)

	// 4. POST /api/pay/calculate：rent 基数仅租金 50c（#3582 整点后 floor(50×1/100)=0 点）；
	//    deposit-refund max_gift_amount=0。
	calcCall := func(typ string) (int, map[string]interface{}) {
		body, err := json.Marshal(map[string]interface{}{"type": typ, "id": f.orderID})
		require.NoError(t, err)
		req := httptest.NewRequest(http.MethodPost, "/api/pay/calculate", bytes.NewReader(body))
		req.Header.Set("Content-Type", "application/json")
		w := httptest.NewRecorder()
		f.router.ServeHTTP(w, req)
		var resp struct {
			Code int                    `json:"code"`
			Data map[string]interface{} `json:"data"`
		}
		require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), "body=%s", w.Body.String())
		wallet, _ := resp.Data["wallet"].(map[string]interface{})
		return w.Code, map[string]interface{}{"code": float64(resp.Code), "wallet": wallet, "body": w.Body.String()}
	}
	rentHTTP, rentCalc := calcCall("rent")
	rentWallet, _ := rentCalc["wallet"].(map[string]interface{})
	rentMaxGift := int64(-1)
	if rentWallet != nil {
		if v, ok := rentWallet["max_gift_amount"].(float64); ok {
			rentMaxGift = int64(math.Round(v))
		}
	}
	require.Equal(t, http.StatusOK, rentHTTP, "rent calculate body=%s", rentCalc["body"])
	require.Equal(t, int64(0), rentMaxGift, "rent max_gift_amount must use rent-only base 50c, whole-point floor -> 0c")
	t.Logf("GUARD_RENT_PAY_MAX_GIFT_CENTS=%d", rentMaxGift)

	depHTTP, depCalc := calcCall("deposit-refund")
	depWallet, _ := depCalc["wallet"].(map[string]interface{})
	depMaxGift := int64(-1)
	if depWallet != nil {
		if v, ok := depWallet["max_gift_amount"].(float64); ok {
			depMaxGift = int64(math.Round(v))
		}
	}
	require.Equal(t, http.StatusOK, depHTTP, "deposit-refund calculate body=%s", depCalc["body"])
	require.Equal(t, int64(0), depMaxGift, "deposit-refund max_gift_amount must be 0")
	t.Logf("GUARD_DEPOSIT_REFUND_MAX_GIFT_CENTS=%d", depMaxGift)

	// 5. giftPointsAllowedOrderType direct assertions.
	allowed := map[string]bool{"rent": true, "renewal": true}
	for _, typ := range []string{"repair", "repair_service", "damage", "payment_shortfall", "loss", "membership", "refund"} {
		allowed[typ] = false
	}
	helperOK := 1
	for typ, want := range allowed {
		if giftPointsAllowedOrderType(typ) != want {
			helperOK = 0
			t.Logf("giftPointsAllowedOrderType(%q) mismatch want=%v", typ, want)
		}
	}
	require.Equal(t, 1, helperOK, "giftPointsAllowedOrderType must allow only rent/renewal")
	t.Logf("GUARD_HELPER_RENT_RENEWAL_ONLY=%d", helperOK)
}
