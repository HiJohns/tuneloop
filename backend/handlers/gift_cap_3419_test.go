package handlers

// #3419 契约测试（#3582 翻转为整点口径）：报价侧 `gift_points_max`（元）与支付页
// `wallet.max_gift_amount`（分）必须严格相等（整点 floor(R_after_coupon × ratio)）。
//
//	子例 A（非整百基数、余额充足）：券后租金（仅租金，不含押金）6800 分 × 3/10 →
//	  整点 cap 20 点 = 2000 分；报价 20 元、支付 2000 分，严格相等成立（旧非整点
//	  2040 分是历史基线，必须不出现）。
//	子例 B（余额夹取只在报价侧）：余额 1000 分 → 报价 10 元（`min(1000, 2000)`）；
//	  支付侧 `max_gift_amount` 仍 2000 分（余额只在 `wallet.promo_points` 单独给出）。
//
// 夹具自建，不复用 #3397 的用例函数（两张单的验收合同互不牵连）；
// `seedPointsBatch` 是共享 seed 工具，可直接调用。测试库由
// TUNELOOP_TEST_DB / POSTGRES_* 提供；不可达时 testfixtures.GetTestDB 直接
// Fatal（禁止 TUNELOOP_TEST_ALLOW_SKIP 假绿）。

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
	"tuneloop-backend/testutil"
)

// giftCapFixture3419 是子例共用的一次性夹具：租户 + 定价 + 乐器 + 顾客 + 订单。
type giftCapFixture3419 struct {
	router       *gin.Engine
	db           *gorm.DB
	userID       string
	tenantID     string
	instrumentID string
	orderID      string
}

func setupGiftCap3419(t *testing.T, balanceCents models.Cents) *giftCapFixture3419 {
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

	// 乐器：68 元/天、显式押金 20 元（2000 分）。
	instrumentID := uuid.New().String()
	base := models.FromYuan(68)
	total := models.FromYuan(1000)
	deposit := models.FromYuan(20)
	require.NoError(t, db.Create(&models.Instrument{
		ID:            instrumentID,
		TenantID:      tenantID,
		OrgID:         &orgID,
		SN:            "SN-GIFT-3419",
		BaseDailyRate: &base,
		TotalPrice:    &total,
		Deposit:       &deposit,
		StockStatus:   "available",
		Pricing:       `{}`,
	}).Error)

	// 顾客：iam_sub = id，无会员等级（→ level 0 策略），余额由子例给定。
	require.NoError(t, db.Create(&models.User{
		ID:       userID,
		IAMSub:   userID,
		TenantID: tenantID,
		OrgID:    orgID,
		Username: "gift-cap-3419",
		Status:   "active",
	}).Error)
	seedPointsBatch(t, db, userID, balanceCents)

	// 订单：租金 6800 分、押金 2000 分、物流费 0（新单不收取，#1621）。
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
		Deposit:          models.FromYuan(20), // 2000 分
		ShippingFee:      models.Cents(0),
		PricingBreakdown: strPtr3419(`{"total_amount":6800}`),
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

	return &giftCapFixture3419{
		router:       router,
		db:           db,
		userID:       userID,
		tenantID:     tenantID,
		instrumentID: instrumentID,
		orderID:      orderID,
	}
}

func strPtr3419(s string) *string { return &s }

// clearGiftSources3419 清空两侧策略，保证解析分支确定，再落 level-0 策略。
func clearGiftSources3419(t *testing.T, db *gorm.DB) {
	t.Helper()
	require.NoError(t, db.Where("1 = 1").Delete(&models.GiftPolicy{}).Error)
	require.NoError(t, db.Where("1 = 1").Delete(&models.PointsPolicy{}).Error)
	require.NoError(t, db.Create(&models.GiftPolicy{
		LevelID: 0, PayRatio: 0.3, ReferralRatio: 0, ReferralRegPoints: 10, IsActive: true,
	}).Error)
}

// quoteGift3419 调 POST /api/rental/calculate 并返回 data。
func quoteGift3419(t *testing.T, f *giftCapFixture3419, days int) map[string]interface{} {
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

// payGift3419 调 POST /api/pay/calculate 并返回 (data, wallet)。
func payGift3419(t *testing.T, f *giftCapFixture3419) (map[string]interface{}, map[string]interface{}) {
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

func intField3419(t *testing.T, data map[string]interface{}, key string) int64 {
	t.Helper()
	v, ok := data[key].(float64)
	require.True(t, ok, "%s must be a number, got %T", key, data[key])
	return int64(math.Round(v))
}

func token3419(t *testing.T, name string, got, want interface{}) {
	t.Helper()
	t.Logf("USER3419_TOKEN %s=%v", name, got)
	assert.Equal(t, want, got, "%s mismatch", name)
}

// TestGiftCapWholeYuanGranularity3419 锁定「整点一致」：两侧都按整点 cap 计算，
// `gift_points_max × 100 == max_gift_amount` 必须成立（#3582 翻转旧非整点断言）。
func TestGiftCapWholeYuanGranularity3419(t *testing.T) {
	t.Run("whole_point_parity", func(t *testing.T) {
		f := setupGiftCap3419(t, models.FromYuan(2000)) // 余额 200000 分
		clearGiftSources3419(t, f.db)

		quote := quoteGift3419(t, f, 1)
		totalRent := intField3419(t, quote, "total_rent")
		deposit := intField3419(t, quote, "deposit")
		shipping := intField3419(t, quote, "shipping_fee")
		cash := intField3419(t, quote, "cash_to_pay")
		quoteCapYuan := intField3419(t, quote, "gift_points_max")

		pay, wallet := payGift3419(t, f)
		payAmount := intField3419(t, pay, "amount")
		payCapCents := intField3419(t, wallet, "max_gift_amount")

		// 夹具自证：券后租金 = 仅租金（不含押金/物流）；现金应付仍为租金+押金。
		token3419(t, "Q2_TOTAL_RENT_CENTS", totalRent, int64(6800))
		token3419(t, "Q2_DEPOSIT_CENTS", deposit, int64(2000))
		token3419(t, "Q2_SHIPPING_FEE_CENTS", shipping, int64(5000))
		token3419(t, "Q2_CASH_TO_PAY_CENTS", cash, int64(8800))
		token3419(t, "Q2_PAY_AMOUNT_CENTS", payAmount, int64(8800))

		// 核心断言：报价与支付都按整点 cap；基数为券后租金 6800 分（20 点 = 2000 分）。
		token3419(t, "Q2_QUOTE_CAP_YUAN", quoteCapYuan, int64(20))
		token3419(t, "Q2_PAY_MAX_GIFT_CENTS", payCapCents, int64(2000))

		quoteTimes100 := quoteCapYuan * 100
		token3419(t, "Q2_QUOTE_TIMES100_CENTS", quoteTimes100, int64(2000))

		strictEqual := int64(0)
		if quoteTimes100 == payCapCents {
			strictEqual = 1
		}
		// 正例：整点口径下两侧必须逐值相等。
		token3419(t, "Q2_STRICT_EQUAL", strictEqual, int64(1))

		granularEqual := int64(0)
		if quoteTimes100 <= payCapCents && payCapCents < quoteTimes100+100 {
			granularEqual = 1
		}
		token3419(t, "Q2_GRANULAR_EQUAL", granularEqual, int64(1))

		token3419(t, "Q2_DIFF_CENTS", payCapCents-quoteTimes100, int64(0))

		// 负例：旧非整点值 2040 分必须不再出现。
		nonWholeCents := int64(math.Floor(float64(totalRent) * 0.3))
		token3419(t, "Q2_NON_WHOLE_CENTS", nonWholeCents, int64(2040))
		nonWholeIncluded := int64(0)
		if payCapCents == nonWholeCents {
			nonWholeIncluded = 1
		}
		token3419(t, "Q2_NON_WHOLE_INCLUDED", nonWholeIncluded, int64(0))

		// 负例：旧口径把押金算进基数 → 2640 分；必须不出现。
		oldDepositCapCents := int64(math.Floor(float64(totalRent+deposit) * 0.3))
		token3419(t, "Q2_OLD_DEPOSIT_CAP_CENTS", oldDepositCapCents, int64(2640))
		depositIncluded := int64(0)
		if payCapCents == oldDepositCapCents {
			depositIncluded = 1
		}
		token3419(t, "Q2_DEPOSIT_INCLUDED", depositIncluded, int64(0))
		// 聚合标记（非独立断言）：置位表示子例 A 断言全部执行完毕。
		token3419(t, "Q2_OK", 1, 1)
	})

	t.Run("balance_clamped_on_quote_only", func(t *testing.T) {
		f := setupGiftCap3419(t, models.FromYuan(10)) // 余额 1000 分
		clearGiftSources3419(t, f.db)

		quote := quoteGift3419(t, f, 1)
		quoteCapYuan := intField3419(t, quote, "gift_points_max")

		_, wallet := payGift3419(t, f)
		payCapCents := intField3419(t, wallet, "max_gift_amount")
		balanceCents := intField3419(t, wallet, "promo_points")

		token3419(t, "Q2_BALANCE_CENTS", balanceCents, int64(1000))
		// 报价侧 `min(余额, 上限)` 再取整元：floor(1000/100) = 10 元。
		token3419(t, "Q2_BALANCE_QUOTE_YUAN", quoteCapYuan, int64(10))
		// 支付侧不夹余额：`max_gift_amount` 仍按券后租金（仅租金）整点 cap=2000 分计算。
		token3419(t, "Q2_BALANCE_PAY_CENTS", payCapCents, int64(2000))

		payIgnoresBalance := int64(0)
		if payCapCents > balanceCents {
			payIgnoresBalance = 1
		}
		// 负例：支付侧被余额夹取（2000 > 1000）即判红。
		token3419(t, "Q2_PAY_IGNORES_BALANCE", payIgnoresBalance, int64(1))

		// 负例：余额夹取时两侧不再相等（10 × 100 = 1000 ≠ 2000），上界仅在
		// 「余额 ≥ 基数上限分（余额不夹取）」时有保证。
		balanceBoundHolds := int64(0)
		if quoteCapYuan*100 <= payCapCents && payCapCents < quoteCapYuan*100+100 {
			balanceBoundHolds = 1
		}
		token3419(t, "Q2_BALANCE_BOUND_HOLDS", balanceBoundHolds, int64(0))
	})
}
