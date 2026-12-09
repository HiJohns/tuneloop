package handlers

// #3170：信用评测停用开关的服务端契约（PAYSCORE_ENFORCE 停用 → 整条评测链路不参与）。
//
// Owner 2026-12-07 裁定：微信支付分信用评测暂停。停用时评测不参与下单/支付/发货，
// 而不是「评测失败才放行」。本文件覆盖 Evidence Contract R1–R4 / R6 / R7，
// 每个用例用 t.Logf 输出 `<ROW>_<TOKEN>=<int>`，由 scripts/verify-3170.sh 采集。
//
// R5（GET /api/config 能力位）在 package main 的 backend/app_config_3163_test.go。

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"sync"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/services/wechatpay"
	"tuneloop-backend/testutil"
)

// spyPayscoreProvider 在 mock provider 外记录 CreateOrder / QueryOrder 调用次数，
// 用于证明「停用时不调 provider」。mock 本身零网络（payscore_provider.go 约定）。
type spyPayscoreProvider struct {
	mu     sync.Mutex
	inner  *wechatpay.MockPayscoreProvider
	create int
	query  int
}

func newSpyPayscoreProvider() *spyPayscoreProvider {
	return &spyPayscoreProvider{inner: wechatpay.NewMockPayscoreProvider()}
}

func (s *spyPayscoreProvider) CreateOrder(ctx context.Context, params wechatpay.PayScoreCreateParams) (*wechatpay.PayScoreOrder, error) {
	s.mu.Lock()
	s.create++
	s.mu.Unlock()
	return s.inner.CreateOrder(ctx, params)
}

func (s *spyPayscoreProvider) QueryOrder(ctx context.Context, serviceID, outOrderNo string) (*wechatpay.PayScoreOrder, error) {
	s.mu.Lock()
	s.query++
	s.mu.Unlock()
	return s.inner.QueryOrder(ctx, serviceID, outOrderNo)
}

func (s *spyPayscoreProvider) CancelOrder(ctx context.Context, serviceID, outOrderNo string) error {
	return s.inner.CancelOrder(ctx, serviceID, outOrderNo)
}

func (s *spyPayscoreProvider) CompleteOrder(ctx context.Context, serviceID, outOrderNo string) error {
	return s.inner.CompleteOrder(ctx, serviceID, outOrderNo)
}

func (s *spyPayscoreProvider) VerifyPayScoreCallback(headers wechatpay.PayScoreCallbackHeaders, body []byte) (*wechatpay.PayScoreCallback, error) {
	return s.inner.VerifyPayScoreCallback(headers, body)
}

func (s *spyPayscoreProvider) IsMock() bool { return s.inner.IsMock() }

func (s *spyPayscoreProvider) calls() (create, query int) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.create, s.query
}

func b2i3163(v bool) int {
	if v {
		return 1
	}
	return 0
}

// seedCredit3163User 建一个顾客账号（EnsureLocalUser 按 iam_sub 解析）。
func seedCredit3163User(t *testing.T, db *gorm.DB) (tenantID, iamSub, userID string) {
	t.Helper()
	tenantID = uuid.New().String()
	iamSub = uuid.New().String()
	userID = uuid.New().String()
	require.NoError(t, db.Create(&models.User{
		ID: userID, IAMSub: iamSub, TenantID: tenantID, OrgID: tenantID,
		Username: "credit-disabled-" + iamSub[:8], Status: "active",
	}).Error)
	return tenantID, iamSub, userID
}

// seedCredit3163Order 直插一张指定档位/路径/状态的订单（含测试库 FK 种子）。
func seedCredit3163Order(t *testing.T, db *gorm.DB, tenantID, userID, tier, creditPath, creditState, serviceNo string) string {
	t.Helper()
	orderID := uuid.New().String()
	o := models.Order{
		ID:                   orderID,
		TenantID:             tenantID,
		OrgID:                tenantID,
		UserID:               userID,
		InstrumentID:         uuid.New().String(),
		Status:               models.OrderStatusReserved,
		DepositTier:          tier,
		DepositCreditPath:    creditPath,
		CreditState:          creditState,
		CreditServiceOrderNo: serviceNo,
		CashPaid:             models.FromYuan(100),
	}
	testfixtures.SeedOrderParents(t, db, &o)
	require.NoError(t, db.Create(&o).Error)
	return orderID
}

// newCredit3163Router 以生产 handler + 顾客身份装配 payscore 两个端点。
func newCredit3163Router(t *testing.T, db *gorm.DB, provider wechatpay.PayscoreProvider, tenantID, iamSub string) (*gin.Engine, *PayscoreHandler) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	handler := NewPayscoreHandler(db, provider, &wechatpay.Config{PayScoreServiceID: "SVC1"})
	actor := testutil.MakeCustomer(tenantID, iamSub)
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := actor.InjectContext(c.Request.Context())
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.POST("/api/orders/:id/credit-assessment", handler.CreateAssessment)
	router.GET("/api/orders/:id/credit-status", handler.GetCreditStatus)
	return router, handler
}

func postCredit3163(t *testing.T, router *gin.Engine, orderID string) (httpCode, bizCode int, data map[string]interface{}, message string) {
	t.Helper()
	req := httptest.NewRequest(http.MethodPost, "/api/orders/"+orderID+"/credit-assessment", bytes.NewReader([]byte("{}")))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	var resp struct {
		Code    int                    `json:"code"`
		Message string                 `json:"message"`
		Data    map[string]interface{} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), w.Body.String())
	return w.Code, resp.Code, resp.Data, resp.Message
}

// R1：停用下单（单品 full 档）→ 不落 pending，响应 requires_assessment=false。
func TestCreditAssessmentDisabledOrderCreate3163(t *testing.T) {
	t.Setenv("PAYSCORE_ENFORCE", "")
	db, handler := setup1867Fixture(t)
	tenantID, orgID, _ := testfixtures.NewTenantIDs("3170a1b2c3d4")
	sub := uuid.New().String()
	seed1867User(t, db, tenantID, orgID, sub, true, strPtr1867("student"), true, 700)
	instID := seedTierInstrument(t, db, tenantID, orgID, 500, ptrFloat(200))
	router := newCustomerOrderRouter(handler, sub)

	httpCode, bizCode, data := post1867JSON(t, router, "/api/user/orders", map[string]interface{}{
		"instrument_id": instID, "start_date": "2026-12-15", "end_date": "2026-12-20",
	})
	require.Equal(t, http.StatusCreated, httpCode)
	require.Equal(t, 20000, bizCode)

	requires, present := data["requires_assessment"].(bool)
	require.True(t, present, "下单响应必须在顶层下发 requires_assessment（#3170 D6）")
	require.False(t, requires, "停用时下单响应 requires_assessment 必须为 false")

	orderID, _ := data["order_id"].(string)
	require.NotEmpty(t, orderID)
	var order models.Order
	require.NoError(t, db.Where("id = ?", orderID).First(&order).Error)
	require.Equal(t, models.DepositTierFull, order.DepositTier, "默认档位 full（对照组口径）")
	require.Equal(t, "", order.CreditState, "停用下单不得写 credit_state=pending")

	t.Logf("R1_ORDER_HTTP=%d", httpCode)
	t.Logf("R1_ORDER_CREDIT_STATE_EMPTY=%d", b2i3163(order.CreditState == ""))
	t.Logf("R1_ORDER_REQUIRES_FALSE=%d", b2i3163(present && !requires))
}

// R2：停用批量下单 → 逐单不落 pending，data.orders[i].requires_assessment=false。
func TestCreditAssessmentDisabledBatch3163(t *testing.T) {
	t.Setenv("PAYSCORE_ENFORCE", "")
	db, handler := setup1867Fixture(t)
	tenantID, orgID, _ := testfixtures.NewTenantIDs("3170b2c3d4e5")
	sub := uuid.New().String()
	userID := seed1867User(t, db, tenantID, orgID, sub, true, strPtr1867("student"), true, 700)
	instA := seedTierInstrument(t, db, tenantID, orgID, 500, ptrFloat(200))
	instB := seedTierInstrument(t, db, tenantID, orgID, 400, ptrFloat(150))
	router := newCustomerOrderRouter(handler, sub)

	httpCode, bizCode, data := post1867JSON(t, router, "/api/user/orders/batch", map[string]interface{}{
		"items": []map[string]interface{}{
			{"instrument_id": instA, "start_date": "2026-12-15", "end_date": "2026-12-20"},
			{"instrument_id": instB, "start_date": "2026-12-15", "end_date": "2026-12-20"},
		},
	})
	require.Equal(t, http.StatusCreated, httpCode)
	require.Equal(t, 20000, bizCode)

	rawOrders, ok := data["orders"].([]interface{})
	require.True(t, ok, "批量响应必须含 data.orders 数组")
	require.Len(t, rawOrders, 2)

	requiresFalse := 0
	for i, raw := range rawOrders {
		item, ok := raw.(map[string]interface{})
		require.True(t, ok, "orders[%d] 必须是对象", i)
		requires, present := item["requires_assessment"].(bool)
		require.True(t, present, "orders[%d] 必须下发 requires_assessment", i)
		if !requires {
			requiresFalse++
		}
		require.Empty(t, item["error"], "批量下单不得有单条失败")
	}
	require.Equal(t, 2, requiresFalse, "停用时两个订单都必须 requires_assessment=false")

	var dbOrders []models.Order
	require.NoError(t, db.Where("user_id = ?", userID).Find(&dbOrders).Error)
	require.Len(t, dbOrders, 2)
	empty := 0
	for _, o := range dbOrders {
		if o.CreditState == "" {
			empty++
		}
	}
	require.Equal(t, 2, empty, "停用批量下单不得写 credit_state=pending")

	t.Logf("R2_BATCH_HTTP=%d", httpCode)
	t.Logf("R2_BATCH_REQUIRES_FALSE=%d", requiresFalse)
	t.Logf("R2_BATCH_STATES_EMPTY=%d", empty)
}

// R3：停用 credit-status → requires_assessment=false，且不向 provider 查询。
func TestCreditAssessmentDisabledStatus3163(t *testing.T) {
	t.Setenv("PAYSCORE_ENFORCE", "")
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	tenantID, iamSub, userID := seedCredit3163User(t, db)
	orderID := seedCredit3163Order(t, db, tenantID, userID,
		models.DepositTierFull, models.DepositCreditPathPayscore, services.CreditStatePending, "svc-3170")

	spy := newSpyPayscoreProvider()
	router, _ := newCredit3163Router(t, db, spy, tenantID, iamSub)

	req := httptest.NewRequest(http.MethodGet, "/api/orders/"+orderID+"/credit-status", nil)
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())

	var resp struct {
		Code int                    `json:"code"`
		Data map[string]interface{} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp))
	require.Equal(t, 20000, resp.Code)

	requires, present := resp.Data["requires_assessment"].(bool)
	require.True(t, present)
	require.False(t, requires, "停用时 credit-status 载荷 requires_assessment 必须为 false")

	createCalls, queryCalls := spy.calls()
	require.Zero(t, queryCalls, "停用时不得向 provider 查询（refreshCreditState 必须短路）")
	require.Zero(t, createCalls)

	var order models.Order
	require.NoError(t, db.Where("id = ?", orderID).First(&order).Error)
	require.Equal(t, services.CreditStatePending, order.CreditState, "停用轮询不得推进状态机")

	t.Logf("R3_STATUS_HTTP=%d", w.Code)
	t.Logf("R3_STATUS_REQUIRES_FALSE=%d", b2i3163(present && !requires))
	t.Logf("R3_PROVIDER_QUERY_CALLS=%d", queryCalls)
}

// R4：停用评测端点 → full/reduced/zero 三档一律 400/40002「信用评测已停用」，
// 零建单、零写入（负例口径，不得用 404）。
func TestCreditAssessmentDisabledAssessment3163(t *testing.T) {
	t.Setenv("PAYSCORE_ENFORCE", "")
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	tenantID, iamSub, userID := seedCredit3163User(t, db)

	spy := newSpyPayscoreProvider()
	router, _ := newCredit3163Router(t, db, spy, tenantID, iamSub)

	cases := []struct {
		name string
		tier string
	}{
		{"FULL", models.DepositTierFull},
		{"REDUCED", models.DepositTierReduced},
		{"ZERO", models.DepositTierZero},
	}

	type result struct {
		http int
		code int
	}
	got := map[string]result{}
	emptyServiceNos := 0

	for _, tc := range cases {
		orderID := seedCredit3163Order(t, db, tenantID, userID,
			tc.tier, models.DepositCreditPathPayscore, services.CreditStatePending, "")

		httpCode, bizCode, _, message := postCredit3163(t, router, orderID)
		got[tc.name] = result{http: httpCode, code: bizCode}

		require.Equal(t, http.StatusBadRequest, httpCode, "%s 档停用时必须 400（不得 200/404）", tc.tier)
		require.Equal(t, 40002, bizCode, "%s 档停用时业务码必须是 40002", tc.tier)
		require.Equal(t, "信用评测已停用", message, "%s 档停用文案必须逐字一致", tc.tier)

		var order models.Order
		require.NoError(t, db.Where("id = ?", orderID).First(&order).Error)
		require.Equal(t, services.CreditStatePending, order.CreditState, "%s 档停用不得改 credit_state", tc.tier)
		if order.CreditServiceOrderNo == "" {
			emptyServiceNos++
		}
	}

	createCalls, queryCalls := spy.calls()
	require.Zero(t, createCalls, "停用时不得建 provider 评测单")
	require.Zero(t, queryCalls)
	require.Equal(t, 3, emptyServiceNos, "三档订单 credit_service_order_no 都必须保持为空")

	t.Logf("R4_FULL_HTTP=%d", got["FULL"].http)
	t.Logf("R4_FULL_CODE=%d", got["FULL"].code)
	t.Logf("R4_REDUCED_HTTP=%d", got["REDUCED"].http)
	t.Logf("R4_REDUCED_CODE=%d", got["REDUCED"].code)
	t.Logf("R4_ZERO_HTTP=%d", got["ZERO"].http)
	t.Logf("R4_ZERO_CODE=%d", got["ZERO"].code)
	t.Logf("R4_PROVIDER_CREATE_CALLS=%d", createCalls)
	t.Logf("R4_SERVICE_NO_EMPTY=%d", emptyServiceNos)
}

// R6：启用回归 —— 下单落 pending + requires_assessment=true，评测端点可发起并落服务单号。
func TestCreditAssessmentEnabledRegression3163(t *testing.T) {
	t.Setenv("PAYSCORE_ENFORCE", "true")
	db, handler := setup1867Fixture(t)
	tenantID, orgID, _ := testfixtures.NewTenantIDs("3170c3d4e5f6")
	sub := uuid.New().String()
	seed1867User(t, db, tenantID, orgID, sub, true, strPtr1867("student"), true, 700)
	instID := seedTierInstrument(t, db, tenantID, orgID, 500, ptrFloat(200))
	orderRouter := newCustomerOrderRouter(handler, sub)

	httpCode, bizCode, data := post1867JSON(t, orderRouter, "/api/user/orders", map[string]interface{}{
		"instrument_id": instID, "start_date": "2026-12-15", "end_date": "2026-12-20",
	})
	require.Equal(t, http.StatusCreated, httpCode)
	require.Equal(t, 20000, bizCode)

	requires, present := data["requires_assessment"].(bool)
	require.True(t, present)
	require.True(t, requires, "启用时下单响应 requires_assessment 必须为 true")

	orderID, _ := data["order_id"].(string)
	require.NotEmpty(t, orderID)
	var order models.Order
	require.NoError(t, db.Where("id = ?", orderID).First(&order).Error)
	require.Equal(t, services.CreditStatePending, order.CreditState, "启用下单与 develop 一致：落 pending")

	spy := newSpyPayscoreProvider()
	router, _ := newCredit3163Router(t, db, spy, tenantID, sub)
	assessHTTP, assessCode, _, message := postCredit3163(t, router, orderID)
	require.Equal(t, http.StatusOK, assessHTTP, "启用时评测端点必须可发起（%s）", message)
	require.Equal(t, 20000, assessCode)

	require.NoError(t, db.Where("id = ?", orderID).First(&order).Error)
	require.NotEmpty(t, order.CreditServiceOrderNo, "启用评测必须落服务单号")
	createCalls, _ := spy.calls()
	require.Equal(t, 1, createCalls, "启用时恰好调用一次 provider CreateOrder")

	t.Logf("R6_ORDER_STATE_PENDING=%d", b2i3163(order.CreditState == services.CreditStatePending))
	t.Logf("R6_ORDER_REQUIRES_TRUE=%d", b2i3163(present && requires))
	t.Logf("R6_ASSESS_HTTP=%d", assessHTTP)
	t.Logf("R6_ASSESS_SERVICE_NO=%d", b2i3163(order.CreditServiceOrderNo != ""))
}

// R7：停用支付闸门放行（三档均无 40320），启用对照 full 未评测 → 40320（证明断言非恒真）。
func TestCreditAssessmentDisabledPayGate3163(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	tenantID, iamSub, userID := seedCredit3163User(t, db)
	router := newPayGateRouter(t, db, iamSub)

	t.Setenv("PAYSCORE_ENFORCE", "")
	disabledCodes := map[string]int{}
	for _, tier := range []string{models.DepositTierFull, models.DepositTierReduced, models.DepositTierZero} {
		orderID := seedCredit3163Order(t, db, tenantID, userID, tier, models.DepositCreditPathPayscore, "", "")
		httpCode, bizCode := postGateJSON(t, router, "/api/orders/"+orderID+"/pay", map[string]interface{}{})
		require.Equal(t, http.StatusOK, httpCode, "停用时 %s 档支付必须放行", tier)
		require.Equal(t, 20000, bizCode, "停用时 %s 档不得返回 40320", tier)
		disabledCodes[tier] = bizCode
	}

	t.Setenv("PAYSCORE_ENFORCE", "true")
	controlID := seedCredit3163Order(t, db, tenantID, userID,
		models.DepositTierFull, models.DepositCreditPathPayscore, services.CreditStatePending, "")
	controlHTTP, controlCode := postGateJSON(t, router, "/api/orders/"+controlID+"/pay", map[string]interface{}{})
	require.Equal(t, http.StatusForbidden, controlHTTP, "启用对照必须被闸门拦截")
	require.Equal(t, 40320, controlCode, "启用对照必须返回 40320（证明停用放行断言非恒真）")

	t.Logf("R7_PAY_FULL_CODE=%d", disabledCodes[models.DepositTierFull])
	t.Logf("R7_PAY_REDUCED_CODE=%d", disabledCodes[models.DepositTierReduced])
	t.Logf("R7_PAY_ZERO_CODE=%d", disabledCodes[models.DepositTierZero])
	t.Logf("R7_CONTROL_CODE=%d", controlCode)
}
