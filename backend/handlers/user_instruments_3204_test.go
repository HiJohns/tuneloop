package handlers

// #3204 契约测试：顾客端乐器浏览参数（level_id / search）+ 详情档位报价。
//
// 覆盖矩阵行 R1–R5（Accepted Plan）：
//   R1 level_id 生效 / level 兼容 / 非法值 fail-closed（不静默退化为全量）
//   R2 search 命中 sn / 品牌 / 型号；空白视为未筛选；不跨租户泄漏
//   R3 筛选不改变读价（相对不变量；绝对价格口径归 #3202）
//   R4 POST /api/rental/calculate 按商户档位分段（与既有不变量一致）
//   R5 报价合计 == 下单 amount，且弹窗写的天数 == 实收天数（end = start + N − 1）
//
// 测试库由环境变量提供（TUNELOOP_TEST_DB / POSTGRES_*）；不可达时
// testfixtures.GetTestDB 直接 Fatal（禁止 TUNELOOP_TEST_ALLOW_SKIP 假绿）。

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"net/url"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

// ---------------------------------------------------------------------------
// fixtures
// ---------------------------------------------------------------------------

type userInstruments3204Response struct {
	Code int `json:"code"`
	Data struct {
		List     []map[string]interface{} `json:"list"`
		Total    int64                    `json:"total"`
		Page     int                      `json:"page"`
		PageSize int                      `json:"pageSize"`
	} `json:"data"`
}

// setupUserInstruments3204 挂载真实 GET /api/user/instruments 路由，并注入租户上下文
// （与生产 authRequired 组一致：#3202 读价需要 tenant）。
func setupUserInstruments3204(t *testing.T, tenantID string) (*gin.Engine, *gorm.DB) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	testfixtures.SeedTenantFK(t, db, tenantID)

	handler := NewUserRentalHandler()
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := context.WithValue(c.Request.Context(), middleware.ContextKeyTenantID, tenantID)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.GET("/api/user/instruments", handler.ListInstruments)
	return router, db
}

func seed3204Level(t *testing.T, db *gorm.DB, code string) uuid.UUID {
	t.Helper()
	id := uuid.New()
	require.NoError(t, db.Create(&models.InstrumentLevel{
		ID:      id,
		Caption: fmt.Sprintf("档位-%s-%s", code, uuid.New().String()[:6]),
		Code:    fmt.Sprintf("%s-%s", code, uuid.New().String()[:6]),
	}).Error)
	return id
}

// seed3204Instrument 建一件可租乐器（sn + 可选 level），返回其 id。
func seed3204Instrument(t *testing.T, db *gorm.DB, tenantID, sn string, levelID *uuid.UUID) string {
	t.Helper()
	id := uuid.New().String()
	require.NoError(t, db.Create(&models.Instrument{
		ID:          id,
		TenantID:    tenantID,
		SN:          sn,
		LevelID:     levelID,
		StockStatus: "available",
		Pricing:     `{"daily_rent": 12.5, "weekly_rent": 87.5, "monthly_rent": 300.0, "deposit": 600.0}`,
	}).Error)
	return id
}

// seed3204Property 写一条动态属性（品牌/型号存放于 instrument_properties）。
func seed3204Property(t *testing.T, db *gorm.DB, tenantID, instrumentID, name, value string) {
	t.Helper()
	require.NoError(t, db.Create(&models.InstrumentProperty{
		ID:           uuid.New().String(),
		TenantID:     tenantID,
		InstrumentID: instrumentID,
		PropertyName: name,
		Value:        value,
	}).Error)
}

func get3204(t *testing.T, router *gin.Engine, query string) (int, userInstruments3204Response) {
	t.Helper()
	w := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodGet, "/api/user/instruments"+query, nil)
	router.ServeHTTP(w, req)
	var resp userInstruments3204Response
	if w.Code == http.StatusOK {
		require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), "body=%s", w.Body.String())
	} else {
		// 错误响应没有 data.list；解析 code 即可（结构体零值容忍）。
		_ = json.Unmarshal(w.Body.Bytes(), &resp)
	}
	return w.Code, resp
}

func snSet3204(resp userInstruments3204Response) map[string]bool {
	out := make(map[string]bool, len(resp.Data.List))
	for _, item := range resp.Data.List {
		// SN 是 string，避免 nil 断言噪音。
		if sn, ok := item["sn"].(string); ok {
			out[sn] = true
		}
	}
	return out
}

func token3204(t *testing.T, name string, got, want interface{}) {
	t.Helper()
	t.Logf("USER3204_TOKEN %s=%v", name, got)
	assert.Equal(t, want, got, "%s mismatch", name)
}

// ---------------------------------------------------------------------------
// R1 — level_id 生效 / level 兼容 / 非法值 fail-closed
// ---------------------------------------------------------------------------

func TestUserInstrumentsLevelFilter3204(t *testing.T) {
	tenantID := uuid.New().String()
	otherTenant := uuid.New().String()

	router, db := setupUserInstruments3204(t, tenantID)
	testfixtures.SeedTenantFK(t, db, otherTenant)

	levelA := seed3204Level(t, db, "a")
	levelB := seed3204Level(t, db, "b")

	instA := seed3204Instrument(t, db, tenantID, "SN-ALPHA-001", &levelA)
	seed3204Property(t, db, tenantID, instA, "品牌", "雅马哈")
	instB := seed3204Instrument(t, db, tenantID, "SN-BETA-002", &levelA)
	seed3204Property(t, db, tenantID, instB, "型号", "U1")
	instC := seed3204Instrument(t, db, tenantID, "SN-GAMMA-003", &levelB)
	seed3204Property(t, db, tenantID, instC, "品牌", "卡瓦依")

	// 他租户同名片段：不得出现在任何结果里（作用域必须包住 OR）。
	seed3204Instrument(t, db, otherTenant, "SN-ALPHA-999", &levelA)

	code, all := get3204(t, router, "?page=1&pageSize=50")
	require.Equal(t, http.StatusOK, code)
	token3204(t, "L1_UNFILTERED_TOTAL", all.Data.Total, int64(3))

	code, byLevelID := get3204(t, router, "?page=1&pageSize=50&level_id="+levelA.String())
	require.Equal(t, http.StatusOK, code)
	token3204(t, "L1_LEVEL_ID_TOTAL", byLevelID.Data.Total, int64(2))

	code, byLevelCompat := get3204(t, router, "?page=1&pageSize=50&level="+levelA.String())
	require.Equal(t, http.StatusOK, code)
	token3204(t, "L1_LEVEL_COMPAT_TOTAL", byLevelCompat.Data.Total, int64(2))

	levelIDSet := snSet3204(byLevelID)
	compatSet := snSet3204(byLevelCompat)
	sameSet := len(levelIDSet) == len(compatSet)
	for sn := range levelIDSet {
		if !compatSet[sn] {
			sameSet = false
		}
	}
	sameSetTok := 0
	if sameSet {
		sameSetTok = 1
	}
	token3204(t, "L1_LEVEL_COMPAT_SAME_SET", sameSetTok, 1)

	// 非法 level_id：必须 400/40002，且不得退化为全量列表（静默忽略）。
	code, invalid := get3204(t, router, "?page=1&pageSize=50&level_id=not-a-uuid")
	token3204(t, "L1_BAD_LEVEL_HTTP", code, http.StatusBadRequest)
	token3204(t, "L1_BAD_LEVEL_CODE", invalid.Code, 40002)
	silent := 0
	if code == http.StatusOK && invalid.Data.Total > 0 {
		silent = 1
	}
	token3204(t, "L1_INVALID_LEVEL_SILENT_FILTER", silent, 0)

	okTok := 1
	token3204(t, "L1_OK", okTok, 1)
}

// ---------------------------------------------------------------------------
// R2 — search：sn / 品牌 / 型号；空白不筛选；跨租户不泄漏
// ---------------------------------------------------------------------------

func TestUserInstrumentsSearch3204(t *testing.T) {
	tenantID := uuid.New().String()
	otherTenant := uuid.New().String()

	router, db := setupUserInstruments3204(t, tenantID)
	testfixtures.SeedTenantFK(t, db, otherTenant)

	levelA := seed3204Level(t, db, "a")
	levelB := seed3204Level(t, db, "b")

	// A：sn 命中 ALPHA + 品牌 雅马哈
	instA := seed3204Instrument(t, db, tenantID, "SN-ALPHA-001", &levelA)
	seed3204Property(t, db, tenantID, instA, "品牌", "雅马哈")
	// B：型号 U1
	instB := seed3204Instrument(t, db, tenantID, "SN-BETA-002", &levelA)
	seed3204Property(t, db, tenantID, instB, "型号", "U1")
	// C：品牌 卡瓦依
	instC := seed3204Instrument(t, db, tenantID, "SN-GAMMA-003", &levelB)
	seed3204Property(t, db, tenantID, instC, "品牌", "卡瓦依")
	// E/F/G：均不命中检索词
	seed3204Instrument(t, db, tenantID, "SN-OMEGA-004", &levelB)
	instF := seed3204Instrument(t, db, tenantID, "SN-DELTA-005", &levelB)
	seed3204Property(t, db, tenantID, instF, "品牌", "珠江")
	seed3204Instrument(t, db, tenantID, "SN-SIGMA-006", &levelA)

	// 他租户：sn 片段与其他租户完全相同（ALPHA）。
	seed3204Instrument(t, db, otherTenant, "SN-ALPHA-999", &levelA)

	code, bySn := get3204(t, router, "?page=1&pageSize=50&search=ALPHA")
	require.Equal(t, http.StatusOK, code)
	token3204(t, "L2_SN_TOTAL", bySn.Data.Total, int64(1))

	code, byBrand := get3204(t, router, "?page=1&pageSize=50&search=雅马哈")
	require.Equal(t, http.StatusOK, code)
	token3204(t, "L2_BRAND_TOTAL", byBrand.Data.Total, int64(1))

	code, byModel := get3204(t, router, "?page=1&pageSize=50&search=U1")
	require.Equal(t, http.StatusOK, code)
	token3204(t, "L2_MODEL_TOTAL", byModel.Data.Total, int64(1))

	code, noMatch := get3204(t, router, "?page=1&pageSize=50&search="+url.QueryEscape("不存在的型号ZZZ"))
	require.Equal(t, http.StatusOK, code)
	token3204(t, "L2_NOMATCH_TOTAL", noMatch.Data.Total, int64(0))

	// 纯空白 = 未筛选（6 件都属于本租户）。
	code, blank := get3204(t, router, "?page=1&pageSize=50&search=%20%20")
	require.Equal(t, http.StatusOK, code)
	token3204(t, "L2_BLANK_TOTAL", blank.Data.Total, int64(6))

	// 跨租户负例：任何结果都不得来自 otherTenant。
	leak := 0
	for _, resp := range []userInstruments3204Response{bySn, byBrand, byModel, blank} {
		for _, item := range resp.Data.List {
			if tid, _ := item["tenant_id"].(string); tid == otherTenant {
				leak++
			}
		}
	}
	token3204(t, "L2_CROSS_TENANT_HITS", leak, 0)

	// 组合：level_id + search 同时生效。
	code, combined := get3204(t, router, "?page=1&pageSize=50&level_id="+levelA.String()+"&search=U1")
	require.Equal(t, http.StatusOK, code)
	token3204(t, "L2_COMBINED_TOTAL", combined.Data.Total, int64(1))

	token3204(t, "L2_OK", 1, 1)
}

// urlQueryEscape 曾用本地实现，但按 []byte 直接格式化会产生非法 UTF-8（%E4B88D…），
// 使「不命中」用例退化为无效检索词 —— 统一用 net/url（与生产客户端同口径）。

// ---------------------------------------------------------------------------
// R3 — 筛选不改变读价（相对不变量，不写死价格）
// ---------------------------------------------------------------------------

func TestUserInstrumentsPricingInvariant3204(t *testing.T) {
	tenantID := uuid.New().String()
	router, db := setupUserInstruments3204(t, tenantID)

	levelA := seed3204Level(t, db, "a")
	instID := uuid.New().String()
	base := models.FromYuan(120)
	require.NoError(t, db.Create(&models.Instrument{
		ID:            instID,
		TenantID:      tenantID,
		SN:            "SN-PRICE-3204",
		LevelID:       &levelA,
		BaseDailyRate: &base,
		StockStatus:   "available",
		Pricing:       `{"daily_rent": 12.5, "weekly_rent": 87.5, "monthly_rent": 300.0, "deposit": 600.0}`,
	}).Error)
	seed3204Property(t, db, tenantID, instID, "品牌", "雅马哈")

	var ordersBefore int64
	require.NoError(t, db.Model(&models.Order{}).Count(&ordersBefore).Error)

	fetch := func(query string) map[string]interface{} {
		code, resp := get3204(t, router, query)
		require.Equal(t, http.StatusOK, code, "query=%s", query)
		require.Len(t, resp.Data.List, 1, "query=%s", query)
		return resp.Data.List[0]
	}

	plain := fetch("?page=1&pageSize=50")
	byLevel := fetch("?page=1&pageSize=50&level_id=" + levelA.String())
	bySearch := fetch("?page=1&pageSize=50&search=雅马哈")

	fields := []string{"daily_rent", "weekly_rent", "deposit"}
	diffs := 0
	for _, f := range fields {
		if fmt.Sprint(plain[f]) != fmt.Sprint(byLevel[f]) || fmt.Sprint(plain[f]) != fmt.Sprint(bySearch[f]) {
			diffs++
			t.Logf("USER3204_DIFF %s plain=%v level=%v search=%v", f, plain[f], byLevel[f], bySearch[f])
		}
	}

	var ordersAfter int64
	require.NoError(t, db.Model(&models.Order{}).Count(&ordersAfter).Error)

	token3204(t, "L3_FIELDS_COMPARED", len(fields), 3)
	token3204(t, "L3_PRICE_DIFFS", diffs, 0)
	token3204(t, "L3_ORDER_WRITES", ordersAfter-ordersBefore, int64(0))
	token3204(t, "L3_OK", 1, 1)
}

// ---------------------------------------------------------------------------
// R4 — POST /api/rental/calculate 档位分段
// ---------------------------------------------------------------------------

// seed3204QuoteInstrument 建商户定价配置 + 一件 base=100 元/天、total_price=1000 元的乐器。
// tiers = [{15,0%},{-1,30%}]，deposit_mode=ratio / ratio=1.0，instruments.deposit = NULL。
func seed3204QuoteInstrument(t *testing.T, db *gorm.DB, tenantID string) string {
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
		SN:            "SN-QUOTE-3204",
		BaseDailyRate: &base,
		TotalPrice:    &total,
		StockStatus:   "available",
		Pricing:       `{}`,
	}).Error)
	// instruments.deposit 指针字段带 default:0 → 显式写 NULL，走「未配置押金」分支。
	require.NoError(t, db.Model(&models.Instrument{}).Where("id = ?", instrumentID).
		Update("deposit", gorm.Expr("NULL")).Error)

	return instrumentID
}

func setupRentalCalculate3204(t *testing.T, tenantID string) (*gin.Engine, *gorm.DB) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	userID := uuid.New().String()

	router := gin.New()
	router.Use(func(c *gin.Context) {
		actor := testutil.TestActor{TenantID: tenantID, UserID: userID, Role: "USER"}
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	handler := NewUserRentalHandler()
	router.POST("/api/rental/calculate", handler.CalculateRental)
	return router, db
}

func postCalculate3204(t *testing.T, router *gin.Engine, instrumentID string, days int) map[string]interface{} {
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

func intField3204(t *testing.T, data map[string]interface{}, key string) int64 {
	t.Helper()
	v, ok := data[key].(float64)
	require.True(t, ok, "%s must be a number, got %T", key, data[key])
	return int64(v)
}

func TestRentalCalculateTiers3204(t *testing.T) {
	tenantID := uuid.New().String()

	router, db := setupRentalCalculate3204(t, tenantID)
	instrumentID := seed3204QuoteInstrument(t, db, tenantID)

	data := postCalculate3204(t, router, instrumentID, 30)

	tiers, ok := data["tiers"].([]interface{})
	require.True(t, ok, "tiers must be an array, got %T", data["tiers"])
	token3204(t, "L4_TIER_ROWS", len(tiers), 2)

	totalRent := intField3204(t, data, "total_rent")
	deposit := intField3204(t, data, "deposit")
	shipping := intField3204(t, data, "shipping_fee")
	cash := intField3204(t, data, "cash_to_pay")

	// L4_RENT_DAYS = 分段天数之和（档位切分必须覆盖完整租期，不重不漏）。
	var rentDays int64
	var sum int64
	for i, raw := range tiers {
		tier, ok := raw.(map[string]interface{})
		require.True(t, ok)
		rentDays += int64(tier["days_in_tier"].(float64))
		subtotal := int64(tier["subtotal"].(float64))
		sum += subtotal
		want := int64(150000)
		if i == 1 {
			want = 105000
		}
		token3204(t, fmt.Sprintf("L4_TIER%d_SUBTOTAL", i+1), subtotal, want)
	}

	token3204(t, "L4_RENT_DAYS", rentDays, int64(30))
	token3204(t, "L4_TOTAL_RENT", totalRent, int64(255000))
	token3204(t, "L4_DEPOSIT", deposit, int64(100000))

	sumMatch := 0
	if sum == totalRent {
		sumMatch = 1
	}
	token3204(t, "L4_SUM_MATCH", sumMatch, 1)

	// #3222：应付 = 本单实收（租金 + 押金）；物流费只披露、不进 cash_to_pay。
	cashInvariant := 0
	if cash == totalRent+deposit {
		cashInvariant = 1
	}
	token3204(t, "L4_CASH_INVARIANT", cashInvariant, 1)
	// 负例：把 shipping 加回去必须不等（防止断言退化为恒真）。
	assert.NotEqual(t, totalRent+deposit+shipping, cash, "shipping_fee must stay out of cash_to_pay")
	token3204(t, "L4_OK", 1, 1)
}

// ---------------------------------------------------------------------------
// R5 — 报价合计 == 下单 amount，且天数对齐
// ---------------------------------------------------------------------------

func TestRentalQuoteMatchesCharge3204(t *testing.T) {
	tenantID := uuid.New().String()

	// 报价与下单共用同一套夹具/DB 实例：先算价，再下单。
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	instrumentID := seed3204QuoteInstrument(t, db, tenantID)

	userID := uuid.New().String()
	siteID := tenantID
	testfixtures.SeedSiteFK(t, db, siteID, tenantID)
	testutil.SeedVerifiedCustomer(t, db, tenantID, tenantID, userID)

	router := gin.New()
	router.Use(func(c *gin.Context) {
		actor := testutil.MakeOrderingCustomer(userID)
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	handler := NewUserRentalHandler()
	router.POST("/api/rental/calculate", handler.CalculateRental)
	router.POST("/api/user/orders", handler.CreateOrder)

	quote := postCalculate3204(t, router, instrumentID, 30)
	quoteRent := intField3204(t, quote, "total_rent")
	quoteDeposit := intField3204(t, quote, "deposit")
	token3204(t, "L5_QUOTE_RENT_YUAN", quoteRent/100, int64(2550))
	token3204(t, "L5_QUOTE_DEPOSIT_YUAN", quoteDeposit/100, int64(1000))

	body, err := json.Marshal(map[string]interface{}{
		"instrument_id": instrumentID,
		"start_date":    "2024-03-01",
		"end_date":      "2024-03-31", // 客户端给错（31 天）也必须被 rent_days 覆盖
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

	var order models.Order
	require.NoError(t, db.Where("id = ?", created.Data.OrderID).First(&order).Error)

	token3204(t, "L5_ORDER_AMOUNT", created.Data.Amount, float64(3550))

	chargeEqualsQuote := 0
	// 响应 amount（元）与持久化 cash_paid（分）必须同一数：报价合计 = 实收。
	if int64(models.FromYuan(created.Data.Amount)) == quoteRent+quoteDeposit &&
		order.CashPaid == models.FromYuan(created.Data.Amount) {
		chargeEqualsQuote = 1
	}
	token3204(t, "L5_CHARGE_EQUALS_QUOTE", chargeEqualsQuote, 1)

	require.NotNil(t, order.EndDate)
	require.NotNil(t, order.StartDate)

	// 日期列在不同驱动/时区下回读为 "2024-03-01" 或 RFC3339（"2024-03-01T00:00:00Z"）。
	// 统一只取日期部分比较，避免把驱动差异当成断言失败。
	startDay := datePrefix3204(*order.StartDate)
	endDay := datePrefix3204(*order.EndDate)
	t.Logf("USER3204_DEBUG start=%q end=%q lease=%d", *order.StartDate, *order.EndDate, order.LeaseTerm)

	// 实收天数 = 订单日期区间（含结束日），必须等于弹窗所选 30 天。
	orderDays := 0
	if parsedStart, perr := time.Parse("2006-01-02", startDay); perr == nil {
		if parsedEnd, perr2 := time.Parse("2006-01-02", endDay); perr2 == nil {
			orderDays = services.CalculateDays(parsedStart, parsedEnd)
		}
	}
	token3204(t, "L5_ORDER_DAYS", orderDays, 30)

	endMatch := 0
	if startDay == "2024-03-01" && endDay == "2024-03-30" {
		endMatch = 1
	}
	token3204(t, "L5_ORDER_END_DATE_MATCH", endMatch, 1)
	token3204(t, "L5_OK", 1, 1)
}

// datePrefix3204 归一化日期值为 YYYY-MM-DD（容忍 "2024-03-01" 与 RFC3339 两种回读形态）。
func datePrefix3204(v string) string {
	if len(v) >= 10 {
		return v[:10]
	}
	return v
}

// 编译期守卫：确保上面的 token 打印走 t.Log（-v 才能取），并避免未使用导入。
var _ = assert.Equal
