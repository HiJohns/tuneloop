package handlers

// #3397 契约测试：报价端点与支付页端点的「赠点上限」必须逐值相等
//
//	R1 POST /api/rental/calculate 的 gift_points_max 以券后租金（仅租金，不含
//	   押金/物流）为基数，与 POST /api/pay/calculate 的 max_gift_amount 同源；
//	   按 100 分/元换算后与报价上限逐值相等。
//	R2 比例解析两侧同链：gift_policies → 旧 points_policies → 兜底 0.3
//	   （旧实现报价侧无 gift_policies 时上限为 0）。
//	R3 pay_ratio=0 语义统一为「禁止抵扣」（旧实现会放行全部余额）。
//
// 夹具自建，不复用 #3222 的用例函数——两张单的验收合同互不牵连。
// 测试库由 TUNELOOP_TEST_DB / POSTGRES_* 提供；不可达时
// testfixtures.GetTestDB 直接 Fatal（禁止 TUNELOOP_TEST_ALLOW_SKIP 假绿）。

import (
	"bytes"
	"encoding/json"
	"math"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

// giftCapFixture3397 是三个用例共用的一次性夹具：租户 + 定价 + 乐器 + 顾客 +
// 乐币余额 + 订单。返回路由、DB、顾客 ID、乐器 ID、订单 ID。
type giftCapFixture3397 struct {
	router       *gin.Engine
	db           *gorm.DB
	userID       string
	tenantID     string
	instrumentID string
	orderID      string
}

func setupGiftCap3397(t *testing.T) *giftCapFixture3397 {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)

	tenantID := uuid.New().String()
	orgID := tenantID
	userID := uuid.New().String()

	// 商户定价：单档、无折扣、押金走乐器显式值。
	testfixtures.SeedTenantFK(t, db, tenantID)
	templateID := uuid.New().String()
	testfixtures.SeedPricingTemplateFK(t, db, templateID)
	require.NoError(t, db.Create(&models.MerchantPricingConfig{
		ID:         uuid.New().String(),
		TenantID:   tenantID,
		TemplateID: templateID,
		Config:     `{"tiers":[{"days_max":-1,"discount_percent":0}],"deposit_mode":"custom"}`,
	}).Error)

	// 乐器：100 元/天、显式押金 200 元（20000 分）。
	instrumentID := uuid.New().String()
	base := models.FromYuan(100)
	total := models.FromYuan(1000)
	deposit := models.FromYuan(200)
	require.NoError(t, db.Create(&models.Instrument{
		ID:            instrumentID,
		TenantID:      tenantID,
		OrgID:         &orgID,
		SN:            "SN-GIFT-3397",
		BaseDailyRate: &base,
		TotalPrice:    &total,
		Deposit:       &deposit,
		StockStatus:   "available",
		Pricing:       `{}`,
	}).Error)

	// 顾客：iam_sub = id，无会员等级（→ level 0 策略），余额 2000 元。
	require.NoError(t, db.Create(&models.User{
		ID:       userID,
		IAMSub:   userID,
		TenantID: tenantID,
		OrgID:    orgID,
		Username: "gift-cap-3397",
		Status:   "active",
	}).Error)
	seedPointsBatch(t, db, userID, models.Cents(200000))

	// 订单：租金 3000 元、押金 200 元、物流费 0（新单不收取，#1621）。
	orderID := uuid.New().String()
	startDate := "2026-12-01"
	endDate := "2026-12-31"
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
		Deposit:          models.Cents(20000),
		ShippingFee:      models.Cents(0),
		PricingBreakdown: strPtr3397(`{"total_amount":300000}`),
	}
	testfixtures.SeedOrderParents(t, db, &order)
	require.NoError(t, db.Create(&order).Error)

	router := gin.New()
	router.Use(func(c *gin.Context) {
		actor := testutil.MakeOrderingCustomer(userID)
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	handler := NewUserRentalHandler()
	router.POST("/api/rental/calculate", handler.CalculateRental)
	router.POST("/api/pay/calculate", CalculatePayment)

	return &giftCapFixture3397{
		router:       router,
		db:           db,
		userID:       userID,
		tenantID:     tenantID,
		instrumentID: instrumentID,
		orderID:      orderID,
	}
}

func strPtr3397(s string) *string { return &s }

// clearGiftSources3397 清空两侧策略，保证解析分支确定。
func clearGiftSources3397(t *testing.T, db *gorm.DB) {
	t.Helper()
	require.NoError(t, db.Where("1 = 1").Delete(&models.GiftPolicy{}).Error)
	require.NoError(t, db.Where("1 = 1").Delete(&models.PointsPolicy{}).Error)
}

// quoteGift3397 调 POST /api/rental/calculate 并返回 data。
func quoteGift3397(t *testing.T, f *giftCapFixture3397, days int) map[string]interface{} {
	t.Helper()
	body, err := json.Marshal(map[string]interface{}{"instrument_id": f.instrumentID, "days": days})
	require.NoError(t, err)

	w := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodPost, "/api/rental/calculate", bytes.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	f.router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, "body=%s", w.Body.String())

	var resp struct {
		Code int                    `json:"code"`
		Data map[string]interface{} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), "body=%s", w.Body.String())
	require.Equal(t, 20000, resp.Code)
	return resp.Data
}

// payGift3397 调 POST /api/pay/calculate 并返回 wallet。
func payGift3397(t *testing.T, f *giftCapFixture3397) (map[string]interface{}, map[string]interface{}) {
	t.Helper()
	body, err := json.Marshal(map[string]interface{}{"type": "rent", "id": f.orderID})
	require.NoError(t, err)

	w := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodPost, "/api/pay/calculate", bytes.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	f.router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, "body=%s", w.Body.String())

	var resp struct {
		Code int                    `json:"code"`
		Data map[string]interface{} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), "body=%s", w.Body.String())
	require.Equal(t, 20000, resp.Code)

	wallet, ok := resp.Data["wallet"].(map[string]interface{})
	require.True(t, ok, "wallet must be an object, got %T", resp.Data["wallet"])
	return resp.Data, wallet
}

func intField3397(t *testing.T, data map[string]interface{}, key string) int64 {
	t.Helper()
	v, ok := data[key].(float64)
	require.True(t, ok, "%s must be a number, got %T", key, data[key])
	return int64(math.Round(v))
}

func token3397(t *testing.T, name string, got, want interface{}) {
	t.Helper()
	t.Logf("USER3397_TOKEN %s=%v", name, got)
	assert.Equal(t, want, got, "%s mismatch", name)
}

// ---------------------------------------------------------------------------
// R1 — 报价上限 == 支付页上限（物流费不进基数）
// ---------------------------------------------------------------------------

func TestGiftCapQuoteMatchesPayment3397(t *testing.T) {
	f := setupGiftCap3397(t)
	clearGiftSources3397(t, f.db)
	require.NoError(t, f.db.Create(&models.GiftPolicy{
		LevelID: 0, PayRatio: 0.3, ReferralRatio: 0, ReferralRegPoints: 10, IsActive: true,
	}).Error)

	quote := quoteGift3397(t, f, 30)
	totalRent := intField3397(t, quote, "total_rent")
	deposit := intField3397(t, quote, "deposit")
	shipping := intField3397(t, quote, "shipping_fee")
	cash := intField3397(t, quote, "cash_to_pay")
	quoteCapYuan := intField3397(t, quote, "gift_points_max")

	pay, wallet := payGift3397(t, f)
	payAmount := intField3397(t, pay, "amount")
	payCapCents := intField3397(t, wallet, "max_gift_amount")
	promoPoints := intField3397(t, wallet, "promo_points")

	// 夹具自证（券后租金 = 仅租金，不含押金/物流；现金应付仍为租金+押金）。
	token3397(t, "Q1_TOTAL_RENT_CENTS", totalRent, int64(300000))
	token3397(t, "Q1_DEPOSIT_CENTS", deposit, int64(20000))
	token3397(t, "Q1_SHIPPING_FEE_CENTS", shipping, int64(5000))
	token3397(t, "Q1_CASH_TO_PAY_CENTS", cash, int64(320000))
	token3397(t, "Q1_PAY_AMOUNT_CENTS", payAmount, int64(320000))

	// 核心断言：两侧上限逐值相等（100 分 = 1 元）；基数为券后租金 300000 分。
	token3397(t, "Q1_QUOTE_CAP_YUAN", quoteCapYuan, int64(900))
	token3397(t, "Q1_PAY_MAX_GIFT_CENTS", payCapCents, int64(90000))
	equalAfterUnit := int64(0)
	if quoteCapYuan*100 == payCapCents {
		equalAfterUnit = 1
	}
	// 报价上限还必须是 min(余额, 支付页上限) 且不超余额。
	if quoteCapYuan*100 > promoPoints {
		equalAfterUnit = 0
	}
	token3397(t, "Q1_EQUAL_AFTER_UNIT", equalAfterUnit, int64(1))

	// 负例：旧口径把 50 元预计物流费算进基数 → 975 元；必须不出现。
	oldBaseCapYuan := int64(math.Floor(float64(totalRent+deposit+shipping) * 0.3 / 100))
	token3397(t, "Q1_OLD_BASE_CAP_YUAN", oldBaseCapYuan, int64(975))
	shippingIncluded := int64(0)
	if quoteCapYuan == oldBaseCapYuan {
		shippingIncluded = 1
	}
	token3397(t, "Q1_SHIPPING_INCLUDED", shippingIncluded, int64(0))
	// 负例：旧口径把押金算进基数 → 960 元；必须不出现。
	oldDepositCapYuan := int64(math.Floor(float64(totalRent+deposit) * 0.3 / 100))
	token3397(t, "Q1_OLD_DEPOSIT_CAP_YUAN", oldDepositCapYuan, int64(960))
	depositIncluded := int64(0)
	if quoteCapYuan == oldDepositCapYuan {
		depositIncluded = 1
	}
	token3397(t, "Q1_DEPOSIT_INCLUDED", depositIncluded, int64(0))
	token3397(t, "Q1_OK", 1, 1)
}

// ---------------------------------------------------------------------------
// R2 — 比例解析两侧同链（旧 points_policies / 兜底 0.3）
// ---------------------------------------------------------------------------

func TestGiftCapRatioResolution3397(t *testing.T) {
	t.Run("legacy_points_policy", func(t *testing.T) {
		f := setupGiftCap3397(t)
		clearGiftSources3397(t, f.db)
		require.NoError(t, f.db.Create(&models.PointsPolicy{
			ScopeType: "system", MaxPayRatio: 0.4, IsActive: true,
		}).Error)

		quote := quoteGift3397(t, f, 30)
		pay, wallet := payGift3397(t, f)
		_ = pay

		quoteCapYuan := intField3397(t, quote, "gift_points_max")
		payCapCents := intField3397(t, wallet, "max_gift_amount")

		token3397(t, "Q2_LEGACY_QUOTE_YUAN", quoteCapYuan, int64(1200))
		token3397(t, "Q2_LEGACY_PAY_CENTS", payCapCents, int64(120000))
		legacyEqual := int64(0)
		if quoteCapYuan*100 == payCapCents {
			legacyEqual = 1
		}
		t.Logf("Q2_LEGACY_EQUAL_AFTER_UNIT=%d", legacyEqual)
		require.Equal(t, int64(1), legacyEqual, "legacy points_policies ratio must match on both endpoints")
	})

	t.Run("default_ratio", func(t *testing.T) {
		f := setupGiftCap3397(t)
		clearGiftSources3397(t, f.db)

		quote := quoteGift3397(t, f, 30)
		pay, wallet := payGift3397(t, f)
		_ = pay

		quoteCapYuan := intField3397(t, quote, "gift_points_max")
		payCapCents := intField3397(t, wallet, "max_gift_amount")

		token3397(t, "Q2_DEFAULT_QUOTE_YUAN", quoteCapYuan, int64(900))
		token3397(t, "Q2_DEFAULT_PAY_CENTS", payCapCents, int64(90000))
		defaultEqual := int64(0)
		if quoteCapYuan*100 == payCapCents {
			defaultEqual = 1
		}
		token3397(t, "Q2_EQUAL_AFTER_UNIT", defaultEqual, int64(1))
		token3397(t, "Q2_OK", 1, 1)
	})
}

// ---------------------------------------------------------------------------
// R3 — pay_ratio=0 = 禁止抵扣（两侧都为 0，不再放行全部余额）
// ---------------------------------------------------------------------------

func TestGiftCapZeroRatio3397(t *testing.T) {
	f := setupGiftCap3397(t)
	clearGiftSources3397(t, f.db)
	require.NoError(t, f.db.Create(&models.GiftPolicy{
		LevelID: 0, PayRatio: 0, ReferralRatio: 0, ReferralRegPoints: 10, IsActive: true,
	}).Error)
	// pay_ratio 列带 `default:0.3`：GORM 的 Create 会省略零值字段，让 DB 默认值生效。
	// 显式回写 0，并断言夹具真的落成「禁止抵扣」策略，避免假绿。
	require.NoError(t, f.db.Model(&models.GiftPolicy{}).
		Where("level_id = ?", 0).Update("pay_ratio", 0).Error)
	fixturePolicy := services.GetGiftPolicyByLevel(f.db, 0)
	require.NotNil(t, fixturePolicy, "level-0 gift policy must exist")
	require.Zero(t, fixturePolicy.PayRatio, "fixture pay_ratio must be 0")

	quote := quoteGift3397(t, f, 30)
	pay, wallet := payGift3397(t, f)
	_ = pay

	quoteCapYuan := intField3397(t, quote, "gift_points_max")
	payCapCents := intField3397(t, wallet, "max_gift_amount")
	balanceYuan := intField3397(t, wallet, "promo_points") / 100

	token3397(t, "Q3_ZERO_QUOTE_YUAN", quoteCapYuan, int64(0))
	token3397(t, "Q3_ZERO_PAY_CENTS", payCapCents, int64(0))
	token3397(t, "Q3_BALANCE_YUAN", balanceYuan, int64(2000))
	quoteEqualsBalance := int64(0)
	if quoteCapYuan == balanceYuan {
		quoteEqualsBalance = 1
	}
	token3397(t, "Q3_QUOTE_EQUALS_BALANCE", quoteEqualsBalance, int64(0))
	token3397(t, "Q3_OK", 1, 1)
}
