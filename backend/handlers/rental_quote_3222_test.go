package handlers

// #3222 契约测试：POST /api/rental/calculate 的两个对外字段
//
//	R1 tiers[].discount_percent = 该段实际生效折扣（不再是恒 0），且不双重折扣
//	R2 cash_to_pay = 本单实收（total_rent + deposit），物流费不进应付，
//	   并与 POST /api/user/orders 的 amount 逐值相等
//
// 夹具沿用 #3204 的形状（商户 tiers=[{15,0%},{-1,30%}]、base=100 元/天、
// total_price=1000 元、deposit=NULL、deposit_ratio=1.0），但本文件自建 helper，
// 不复用 3204 的用例函数——两张单的验收合同互不牵连。
//
// 测试库由环境变量提供（TUNELOOP_TEST_DB / POSTGRES_*）；不可达时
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
	"tuneloop-backend/testutil"
)

// seedQuoteInstrument3222 建商户定价配置（tiers=[{15,0%},{-1,30%}]、ratio 1.0）
// + 一件 base=100 元/天、total_price=1000 元、deposit=NULL 的可租乐器。
func seedQuoteInstrument3222(t *testing.T, db *gorm.DB, tenantID string) string {
	t.Helper()
	testfixtures.SeedTenantFK(t, db, tenantID)

	templateID := uuid.New().String()
	testfixtures.SeedPricingTemplateFK(t, db, templateID)
	require.NoError(t, db.Create(&models.MerchantPricingConfig{
		ID:         uuid.New().String(),
		TenantID:   tenantID,
		TemplateID: templateID,
		Config:     `{"tiers":[{"days_max":15,"discount_percent":0},{"days_max":-1,"discount_percent":30}],"deposit_mode":"ratio","deposit_ratio":1.0}`,
	}).Error)

	instrumentID := uuid.New().String()
	base := models.FromYuan(100)
	total := models.FromYuan(1000)
	orgID := tenantID
	require.NoError(t, db.Create(&models.Instrument{
		ID:            instrumentID,
		TenantID:      tenantID,
		OrgID:         &orgID,
		SN:            "SN-QUOTE-3222",
		BaseDailyRate: &base,
		TotalPrice:    &total,
		StockStatus:   "available",
		Pricing:       `{}`,
	}).Error)
	// instruments.deposit 指针带 default:0 → 显式写 NULL，走「未配置押金」分支。
	require.NoError(t, db.Model(&models.Instrument{}).Where("id = ?", instrumentID).
		Update("deposit", gorm.Expr("NULL")).Error)

	return instrumentID
}

// setupRentalQuote3222 挂载真实 CalculateRental +（可选）CreateOrder 路由。
// withOrders=true 时用顾客身份上下文，让下单链路可跑。
func setupRentalQuote3222(t *testing.T, tenantID string, withOrders bool) (*gin.Engine, *gorm.DB, string) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)

	userID := uuid.New().String()

	router := gin.New()
	router.Use(func(c *gin.Context) {
		var actor testutil.TestActor
		if withOrders {
			actor = testutil.MakeOrderingCustomer(userID)
		} else {
			actor = testutil.TestActor{TenantID: tenantID, UserID: userID, Role: "USER"}
		}
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})

	handler := NewUserRentalHandler()
	router.POST("/api/rental/calculate", handler.CalculateRental)
	if withOrders {
		router.POST("/api/user/orders", handler.CreateOrder)
	}
	return router, db, userID
}

func postCalculate3222(t *testing.T, router *gin.Engine, instrumentID string, days int) map[string]interface{} {
	t.Helper()
	body, err := json.Marshal(map[string]interface{}{"instrument_id": instrumentID, "days": days})
	require.NoError(t, err)

	w := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodPost, "/api/rental/calculate", bytes.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, "body=%s", w.Body.String())

	var resp struct {
		Code int                    `json:"code"`
		Data map[string]interface{} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), "body=%s", w.Body.String())
	require.Equal(t, 20000, resp.Code)
	return resp.Data
}

func intField3222(t *testing.T, data map[string]interface{}, key string) int64 {
	t.Helper()
	v, ok := data[key].(float64)
	require.True(t, ok, "%s must be a number, got %T", key, data[key])
	return int64(math.Round(v))
}

func token3222(t *testing.T, name string, got, want interface{}) {
	t.Helper()
	t.Logf("USER3222_TOKEN %s=%v", name, got)
	assert.Equal(t, want, got, "%s mismatch", name)
}

// ---------------------------------------------------------------------------
// R1 — tiers[].discount_percent 真实化且不双重折扣
// ---------------------------------------------------------------------------

func TestRentalQuoteDiscountPercent3222(t *testing.T) {
	tenantID := uuid.New().String()
	router, db, _ := setupRentalQuote3222(t, tenantID, false)
	instrumentID := seedQuoteInstrument3222(t, db, tenantID)

	data := postCalculate3222(t, router, instrumentID, 30)

	tiers, ok := data["tiers"].([]interface{})
	require.True(t, ok, "tiers must be an array, got %T", data["tiers"])
	token3222(t, "Q1_TIER_ROWS", len(tiers), 2)

	baseDailyRate := int64(100)
	totalRent := intField3222(t, data, "total_rent")

	// 负例计数：discount_percent=0 却给出低于基准的 effective_rate（旧行为形态）。
	zeroDiscountWithDiscountedRate := 0
	for i, raw := range tiers {
		tier, ok := raw.(map[string]interface{})
		require.True(t, ok)

		discount := int64(math.Round(tier["discount_percent"].(float64)))
		effectiveRate := int64(math.Round(tier["effective_rate"].(float64)))
		subtotal := int64(math.Round(tier["subtotal"].(float64)))
		daysInTier := int64(math.Round(tier["days_in_tier"].(float64)))

		wantDiscount := int64(0)
		wantRate := int64(100)
		wantSubtotal := int64(150000)
		if i == 1 {
			wantDiscount = 30
			wantRate = 70
			wantSubtotal = 105000
		}
		token3222(t, "Q1_T"+(string(rune('1'+i)))+"_DISCOUNT_PERCENT", discount, wantDiscount)
		token3222(t, "Q1_T"+(string(rune('1'+i)))+"_EFFECTIVE_RATE", effectiveRate, wantRate)
		token3222(t, "Q1_T"+(string(rune('1'+i)))+"_SUBTOTAL", subtotal, wantSubtotal)

		if discount == 0 && effectiveRate < baseDailyRate {
			zeroDiscountWithDiscountedRate++
		}
		// 不双重折扣守卫：subtotal 必须等于 effective_rate × 天数（分）。
		require.Equal(t, effectiveRate*100*daysInTier, subtotal,
			"tier %d subtotal must equal effective_rate × days (no double discount)", i+1)
	}

	token3222(t, "Q1_TOTAL_RENT", totalRent, int64(255000))
	token3222(t, "Q1_ZERO_DISCOUNT_WITH_DISCOUNTED_RATE", zeroDiscountWithDiscountedRate, 0)
	token3222(t, "Q1_OK", 1, 1)
}

// ---------------------------------------------------------------------------
// R2 — cash_to_pay = 本单实收，与下单 amount 同源
// ---------------------------------------------------------------------------

func TestRentalQuoteCashToPay3222(t *testing.T) {
	tenantID := uuid.New().String()
	router, db, userID := setupRentalQuote3222(t, tenantID, true)
	instrumentID := seedQuoteInstrument3222(t, db, tenantID)

	// 下单链路需要网点与已核身顾客（与生产 CreateOrder 前置一致）。
	testfixtures.SeedSiteFK(t, db, tenantID, tenantID)
	testutil.SeedVerifiedCustomer(t, db, tenantID, tenantID, userID)

	quote := postCalculate3222(t, router, instrumentID, 30)
	totalRent := intField3222(t, quote, "total_rent")
	deposit := intField3222(t, quote, "deposit")
	shipping := intField3222(t, quote, "shipping_fee")
	cash := intField3222(t, quote, "cash_to_pay")

	token3222(t, "Q2_TOTAL_RENT", totalRent, int64(255000))
	token3222(t, "Q2_DEPOSIT", deposit, int64(100000))
	token3222(t, "Q2_SHIPPING_FEE", shipping, int64(5000))
	token3222(t, "Q2_CASH_TO_PAY", cash, int64(355000))

	includesShipping := 0
	if cash == totalRent+deposit+shipping {
		includesShipping = 1
	}
	token3222(t, "Q2_CASH_INCLUDES_SHIPPING", includesShipping, 0)

	body, err := json.Marshal(map[string]interface{}{
		"instrument_id": instrumentID,
		"start_date":    "2024-03-01",
		"end_date":      "2024-03-31", // 客户端给错也必须被 rent_days 覆盖
		"rent_days":     30,
	})
	require.NoError(t, err)
	w := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodPost, "/api/user/orders", bytes.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusCreated, w.Code, "body=%s", w.Body.String())

	var created struct {
		Code int `json:"code"`
		Data struct {
			OrderID string  `json:"order_id"`
			Amount  float64 `json:"amount"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &created))
	require.Equal(t, 20000, created.Code)

	token3222(t, "Q2_ORDER_AMOUNT_YUAN", int64(math.Round(created.Data.Amount)), int64(3550))

	equalsCharge := 0
	if int64(models.FromYuan(created.Data.Amount)) == cash {
		equalsCharge = 1
	}
	token3222(t, "Q2_CASH_EQUALS_CHARGE", equalsCharge, 1)
	token3222(t, "Q2_OK", 1, 1)
}
