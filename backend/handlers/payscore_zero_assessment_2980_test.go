package handlers

// #2980：零押金（乐器本身押金 0）payscore 订单必须能真正发起信用评测。
//
// 缺陷现场：零押金新单被判「无需评测」→ 评测页 `POST /credit-assessment` 400/40002、
// 金额恒 0（显示「—」）、页面无出口。Owner 2026-12-04 裁定：零押金不豁免评测，
// 评估标的 = 乐器原价；豁免只留给历史非 payscore（`credit_path=""`）零押金单。
//
// 本文件同时是 Evidence Contract R2 的产物来源：每个用例用 t.Logf 输出 R2_* token，
// 由 scripts/verify-2980.sh r2 以 `-v` 运行并采集。

import (
	"bytes"
	"encoding/json"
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
	"tuneloop-backend/services/wechatpay"
	"tuneloop-backend/testutil"
)

type zeroDepositFixture struct {
	tenantID string
	iamSub   string
	userID   string
}

// setupZeroDepositFixture 建一次性 PG + 一个顾客账号（生产路由只校验登录态）。
func setupZeroDepositFixture(t *testing.T) (*gorm.DB, *zeroDepositFixture) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	fx := &zeroDepositFixture{
		tenantID: uuid.New().String(),
		iamSub:   uuid.New().String(),
		userID:   uuid.New().String(),
	}
	require.NoError(t, db.Create(&models.User{
		ID: fx.userID, IAMSub: fx.iamSub, TenantID: fx.tenantID, OrgID: fx.tenantID,
		Username: "zero-2980", Status: "active",
	}).Error)
	return db, fx
}

type zeroDepositOrderSpec struct {
	creditPath      string
	instrumentPrice int64
	creditState     string
	serviceOrderNo  string
}

// seedZeroDepositOrder 建一张零押金 payscore 订单（`orders.deposit = 0`）。
// instrumentPrice 是乐器原价（分）：评测标的就等于它。
func seedZeroDepositOrder(t *testing.T, db *gorm.DB, fx *zeroDepositFixture, spec zeroDepositOrderSpec) string {
	t.Helper()
	instrumentID := uuid.New().String()
	inst := models.Instrument{
		ID: instrumentID, TenantID: fx.tenantID, OrgID: &fx.tenantID,
		SN: "SN-ZERO-2980-" + uuid.New().String()[:8], StockStatus: "available",
	}
	inst.TotalPrice = ptrCents(models.Cents(spec.instrumentPrice))
	require.NoError(t, db.Create(&inst).Error)

	orderID := uuid.New().String()
	o := models.Order{
		ID: orderID, TenantID: fx.tenantID, OrgID: fx.tenantID, UserID: fx.userID,
		InstrumentID:         instrumentID,
		Status:               models.OrderStatusReserved,
		DepositTier:          models.DepositTierZero,
		DepositCreditPath:    spec.creditPath,
		CreditState:          spec.creditState,
		CreditServiceOrderNo: spec.serviceOrderNo,
	}
	testfixtures.SeedOrderParents(t, db, &o)
	require.NoError(t, db.Create(&o).Error)
	return orderID
}

// postCreditAssessment 以生产路由/生产 handler 形态发起评测。
func postCreditAssessment(t *testing.T, db *gorm.DB, fx *zeroDepositFixture, orderID string) (int, int, map[string]interface{}) {
	t.Helper()
	mock := wechatpay.NewMockPayscoreProvider()
	handler := NewPayscoreHandler(db, mock, &wechatpay.Config{PayScoreServiceID: "SVC1"})
	actor := testutil.MakeCustomer(fx.tenantID, fx.iamSub)
	router := gin.New()
	router.Use(func(c *gin.Context) {
		ctx := actor.InjectContext(c.Request.Context())
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	router.POST("/api/orders/:id/credit-assessment", handler.CreateAssessment)

	req := httptest.NewRequest(http.MethodPost, "/api/orders/"+orderID+"/credit-assessment", bytes.NewReader([]byte("{}")))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)

	var resp struct {
		Code int                    `json:"code"`
		Data map[string]interface{} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), w.Body.String())
	return w.Code, resp.Code, resp.Data
}

func b2i2980(v bool) int {
	if v {
		return 1
	}
	return 0
}

// TestZeroDepositAssessment2980：zero + payscore + 订单押金 0 → 评测必须能创建成功，
// 标的 = 乐器原价，服务单号落库，页面载荷 requires_assessment=true（修复前 400/40002）。
func TestZeroDepositAssessment2980(t *testing.T) {
	// #3170：本用例表达「启用期零押金 payscore 可发起评测」，必须显式开启评测开关。
	t.Setenv("PAYSCORE_ENFORCE", "true")
	db, fx := setupZeroDepositFixture(t)

	orderID := seedZeroDepositOrder(t, db, fx, zeroDepositOrderSpec{
		creditPath:      models.DepositCreditPathPayscore,
		instrumentPrice: int64(models.FromYuan(1000)),
		creditState:     services.CreditStatePending,
		serviceOrderNo:  "",
	})

	httpCode, bizCode, data := postCreditAssessment(t, db, fx, orderID)
	t.Logf("R2_ZERO_HTTP=%d", httpCode)
	t.Logf("R2_ZERO_CODE=%d", bizCode)
	require.Equal(t, http.StatusOK, httpCode, "零押金 payscore 新单必须可以发起评测（缺陷版 400）")
	require.Equal(t, 20000, bizCode)

	var order models.Order
	require.NoError(t, db.Where("id = ?", orderID).First(&order).Error)
	t.Logf("R2_ZERO_STATE=%s", order.CreditState)
	t.Logf("R2_ZERO_RISK=%d", order.CreditRiskAmountCents)
	t.Logf("R2_ZERO_SERVICE_NO=%d", b2i2980(order.CreditServiceOrderNo != ""))
	requires, _ := data["requires_assessment"].(bool)
	t.Logf("R2_ZERO_REQUIRES=%d", b2i2980(requires))

	assert.Equal(t, services.CreditStatePending, order.CreditState)
	assert.Equal(t, int64(100000), order.CreditRiskAmountCents, "评测标的 = 乐器原价（¥1000 = 100000 分）")
	assert.NotEmpty(t, order.CreditServiceOrderNo, "必须真正落微信服务单号")
	assert.True(t, requires, "载荷 requires_assessment 必须为 true")
}

// TestZeroDepositAssessmentLegacyEmptyPath2980：历史空路径（credit_path=""）零押金单继续豁免
// —— 这是 #2418 R3 的兼容边界，不得因为本单改成「所有零押金都放行」而消失。
func TestZeroDepositAssessmentLegacyEmptyPath2980(t *testing.T) {
	// #3170：钉住开关=启用，保证本用例继续测「历史空路径豁免」而不是被停用短路顺带满足。
	t.Setenv("PAYSCORE_ENFORCE", "true")
	db, fx := setupZeroDepositFixture(t)

	orderID := seedZeroDepositOrder(t, db, fx, zeroDepositOrderSpec{
		creditPath:      "",
		instrumentPrice: int64(models.FromYuan(1000)),
		creditState:     services.CreditStatePending,
	})

	httpCode, bizCode, _ := postCreditAssessment(t, db, fx, orderID)
	t.Logf("R2_LEGACY_HTTP=%d", httpCode)
	t.Logf("R2_LEGACY_CODE=%d", bizCode)
	assert.Equal(t, http.StatusBadRequest, httpCode)
	assert.Equal(t, 40002, bizCode)
}

// TestZeroDepositAssessmentPriceZero2980：乐器原价 0 → 仍拒绝，不得伪造成功（#2327 D0）。
func TestZeroDepositAssessmentPriceZero2980(t *testing.T) {
	// #3170：同上，钉住开关=启用（否则绿灯来自停用短路，同码不同因）。
	t.Setenv("PAYSCORE_ENFORCE", "true")
	db, fx := setupZeroDepositFixture(t)

	orderID := seedZeroDepositOrder(t, db, fx, zeroDepositOrderSpec{
		creditPath:      models.DepositCreditPathPayscore,
		instrumentPrice: 0,
		creditState:     services.CreditStatePending,
	})

	httpCode, bizCode, _ := postCreditAssessment(t, db, fx, orderID)
	t.Logf("R2_PRICE0_HTTP=%d", httpCode)
	t.Logf("R2_PRICE0_CODE=%d", bizCode)
	assert.Equal(t, http.StatusBadRequest, httpCode)
	assert.Equal(t, 40002, bizCode)
}

// TestZeroDepositPayGate2980：支付闸门与发起闸门同向 —— pending 拒绝、approved 放行。
func TestZeroDepositPayGate2980(t *testing.T) {
	reject := services.AssertOrderPayableIfEnforced(models.DepositTierZero, models.DepositCreditPathPayscore, services.CreditStatePending, 0, true)
	t.Logf("R2_PAYGATE_REJECT=%d", b2i2980(reject != nil))
	require.Error(t, reject, "零押金 payscore 未评测订单必须被支付闸门拦截")

	require.NoError(t, services.AssertOrderPayableIfEnforced(models.DepositTierZero, models.DepositCreditPathPayscore, services.CreditStateApproved, 0, true))
	t.Logf("R2_OK=1")
}
