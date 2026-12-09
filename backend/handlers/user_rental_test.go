package handlers

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"
)

func TestListUserInstruments(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)

	tenantID := uuid.New().String()
	categoryID := uuid.New().String()
	siteID := uuid.New().String()

	// Create test instruments with JSON pricing
	siteUUID := uuid.MustParse(siteID)
	instrument1 := models.Instrument{
		ID:          uuid.New().String(),
		TenantID:    tenantID,
		CategoryID:  &categoryID,
		SiteID:      &siteUUID,
		LevelID:     nil,
		StockStatus: "available",
		Pricing:     `[{"daily_rent": 10.5, "weekly_rent": 73.5, "monthly_rent": 252.0, "deposit": 500.0}]`,
	}
	db.Create(&instrument1)

	instrument2 := models.Instrument{
		ID:          uuid.New().String(),
		TenantID:    tenantID,
		CategoryID:  &categoryID,
		SiteID:      &siteUUID,
		LevelID:     nil,
		StockStatus: "available",
		Pricing:     `[{"daily_rent": 15.0, "weekly_rent": 105.0, "monthly_rent": 360.0, "deposit": 750.0}]`,
	}
	db.Create(&instrument1)
	db.Create(&instrument2)

	handler := NewUserRentalHandler()
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, tenantID)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.GET("/api/user/instruments", handler.ListInstruments)

	req := httptest.NewRequest("GET", "/api/user/instruments?page=1&pageSize=10&sort=price", nil)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	assert.Equal(t, http.StatusOK, w.Code)
	var response struct {
		Code int `json:"code"`
		Data struct {
			List     []map[string]interface{} `json:"list"`
			Total    int64                    `json:"total"`
			Page     int                      `json:"page"`
			PageSize int                      `json:"pageSize"`
		} `json:"data"`
	}
	err := json.Unmarshal(w.Body.Bytes(), &response)
	require.NoError(t, err)
	assert.Equal(t, 20000, response.Code)
	assert.Equal(t, int64(2), response.Data.Total)
	assert.Equal(t, 2, len(response.Data.List))
}

func TestGetUserInstrumentDetail(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)

	tenantID := uuid.New().String()
	instrumentID := uuid.New().String()
	instrument := models.Instrument{
		ID:          instrumentID,
		TenantID:    tenantID,
		StockStatus: "available",

		Pricing: `{"daily_rent": 12.5, "weekly_rent": 87.5, "monthly_rent": 300.0, "deposit": 600.0}`,
	}
	db.Create(&instrument)

	handler := NewUserRentalHandler()
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, tenantID)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.GET("/api/user/instruments/:id", handler.GetInstrument)

	req := httptest.NewRequest("GET", "/api/user/instruments/"+instrumentID, nil)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	assert.Equal(t, http.StatusOK, w.Code)
	var response struct {
		Code int                    `json:"code"`
		Data map[string]interface{} `json:"data"`
	}
	err := json.Unmarshal(w.Body.Bytes(), &response)
	require.NoError(t, err)
	assert.Equal(t, 20000, response.Code)
	assert.Equal(t, instrumentID, response.Data["id"])
	// #3202：daily_rent 语义从「存量快照价」翻转为「读时计算的最低档展示价」。
	// 该夹具无 base_daily_rate，resolveDailyRateCents 回退 pricing.daily_rent=12.5，
	// 内置 0/20/40% 模板 → 档位 12.5 / 10 / 7.5 → 最低档 7.5。
	assert.Equal(t, 7.5, response.Data["daily_rent"])
	// instruments.deposit 为 NULL → CalculatePricing 回退 pricing.deposit=600（手工值权威）。
	assert.Equal(t, 600.0, response.Data["deposit"])
}

func TestCreateRentalOrder(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)

	tenantID := uuid.New().String()
	userID := uuid.New().String()
	instrumentID := uuid.New().String()

	// #2339/#2357: 严格 schema 下 tenants/sites 有 FK；#2040 下单要求已核身用户。
	testfixtures.SeedTenantFK(t, db, tenantID)
	testfixtures.SeedSiteFK(t, db, tenantID, tenantID)
	testutil.SeedVerifiedCustomer(t, db, tenantID, tenantID, userID)

	// Create available instrument
	// #3126: 顾客 actor 不再携带 tid/oid，订单归属由 handler 从 instrument 推导
	// （resolveOrderOrgID），因此 fixture 必须给出 org_id，否则退化为 40002
	// 「乐器归属信息不完整」。
	instrument := models.Instrument{
		ID:            instrumentID,
		TenantID:      tenantID,
		OrgID:         &tenantID,
		StockStatus:   "available",
		BaseDailyRate: models.ToCentsPtr(float64Ptr(10)),
		Pricing:       `{"daily_rent": 10.0, "weekly_rent": 70.0, "monthly_rent": 240.0, "deposit": 500.0}`,
	}
	db.Create(&instrument)

	handler := NewUserRentalHandler()
	router := gin.New()
	router.Use(func(c *gin.Context) {
		// #3126: 生产顾客身份（role=USER，无 tid/oid）；#2964 门控据此放行。
		actor := testutil.MakeOrderingCustomer(userID)
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	router.POST("/api/user/orders", handler.CreateOrder)

	reqBody := map[string]interface{}{
		"instrument_id": instrumentID,
		"start_date":    "2024-01-01",
		"end_date":      "2024-01-15",
		"delivery_address": map[string]string{
			"street": "123 Music St",
			"city":   "Music City",
		},
		"notes": "Please deliver in the morning",
	}
	jsonBody, _ := json.Marshal(reqBody)
	req := httptest.NewRequest("POST", "/api/user/orders", bytes.NewBuffer(jsonBody))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	assert.Equal(t, http.StatusCreated, w.Code)
	var response struct {
		Code    int                    `json:"code"`
		Message string                 `json:"message"`
		Data    map[string]interface{} `json:"data"`
	}
	err := json.Unmarshal(w.Body.Bytes(), &response)
	require.NoError(t, err)
	assert.Equal(t, 20000, response.Code)
	// #2797: 顾客可见文案中文化后期望串同步（HTTP/code 断言不变）。
	assert.Equal(t, "下单成功", response.Message)
	assert.NotEmpty(t, response.Data["order_id"])
	assert.NotEmpty(t, response.Data["lease_id"])
	// #2339 D5：CalculateDays 含结束日（1/1–1/15 = 15 天）+ 押金 500 → 650。
	assert.Equal(t, 650.0, response.Data["amount"])
}

func TestGetElectronicContract(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)

	tenantID := uuid.New().String()
	userID := uuid.New().String()
	contractID := uuid.New().String()

	contract := models.ElectronicContract{
		ID:             contractID,
		TenantID:       tenantID,
		UserID:         userID,
		OrderID:        uuid.New().String(),
		InstrumentID:   uuid.New().String(),
		ContractURL:    "https://contracts.example.com/" + contractID,
		ContractNumber: "CTR-" + contractID[:8],
		Status:         "signed",
		GeneratedAt:    time.Now(),
	}
	db.Create(&contract)

	handler := NewUserRentalHandler()
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, tenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, userID)
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.GET("/api/user/contracts/:id", handler.GetContract)

	req := httptest.NewRequest("GET", "/api/user/contracts/"+contractID, nil)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	assert.Equal(t, http.StatusOK, w.Code)
	var response struct {
		Code int                    `json:"code"`
		Data map[string]interface{} `json:"data"`
	}
	err := json.Unmarshal(w.Body.Bytes(), &response)
	require.NoError(t, err)
	assert.Equal(t, 20000, response.Code)
	assert.Equal(t, contractID, response.Data["id"])
	assert.Equal(t, "signed", response.Data["status"])
}
