package handlers

// #2964: 顾客域下单端点的身份门控（单件 + 批量）。
// 员工上下文（IsStaffContext：角色非 USER/GUEST 或 oid/tid 非空）必须在
// 绑定/影子用户/IAM/落库之前拿到 403 + 40312 且订单 0 条；
// 顾客上下文（role=USER，无 tid/oid）不受影响（201 + 20000）。

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"
)

type staffGate2964Fixture struct {
	db          *gorm.DB
	tenantID    string
	orgID       string
	siteID      string
	customerID  string
	staffRouter *gin.Engine
	custRouter  *gin.Engine
}

func newStaffGate2964Fixture(t *testing.T) *staffGate2964Fixture {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)

	f := &staffGate2964Fixture{
		db:         db,
		tenantID:   uuid.New().String(),
		orgID:      uuid.New().String(),
		siteID:     uuid.New().String(),
		customerID: uuid.New().String(),
	}
	require.NoError(t, db.Create(&models.Site{ID: f.siteID, TenantID: f.tenantID, OrgID: f.orgID, Name: "Gate Site"}).Error)
	testutil.SeedVerifiedCustomer(t, db, f.tenantID, f.orgID, f.customerID)

	handler := NewUserRentalHandler()

	buildRouter := func(role, oid, tid, userID string) *gin.Engine {
		router := gin.New()
		router.Use(func(c *gin.Context) {
			ctx := c.Request.Context()
			ctx = context.WithValue(ctx, middleware.ContextKeyUserID, userID)
			ctx = context.WithValue(ctx, middleware.ContextKeyRole, role)
			ctx = context.WithValue(ctx, middleware.ContextKeyOrgID, oid)
			ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, tid)
			c.Request = c.Request.WithContext(ctx)
			c.Next()
		})
		router.POST("/api/user/orders", handler.CreateOrder)
		router.POST("/api/user/orders/batch", handler.BatchCreateOrder)
		return router
	}

	// 员工上下文：角色 STAFF + 组织/租户非空（与生产 JWT 一致）。
	f.staffRouter = buildRouter("STAFF", f.orgID, f.tenantID, uuid.New().String())
	// 顾客上下文：role=USER，oid/tid 为空（客户无组织绑定）。
	f.custRouter = buildRouter("USER", "", "", f.customerID)
	return f
}

func (f *staffGate2964Fixture) availableInstrument2964(t *testing.T) string {
	t.Helper()
	siteID := uuid.MustParse(f.siteID)
	inst := models.Instrument{
		ID:          uuid.New().String(),
		TenantID:    f.tenantID,
		StockStatus: "available",
		Pricing:     `[{"daily_rent": 10.0, "weekly_rent": 70.0, "monthly_rent": 240.0, "deposit": 500.0}]`,
		SiteID:      &siteID,
	}
	require.NoError(t, f.db.Create(&inst).Error)
	return inst.ID
}

type gateResp2964 struct {
	Code    int    `json:"code"`
	Message string `json:"message"`
	Data    struct {
		OrderID string `json:"order_id"`
	} `json:"data"`
}

func postGate2964(t *testing.T, router *gin.Engine, path string, body interface{}) (int, gateResp2964) {
	t.Helper()
	raw, err := json.Marshal(body)
	require.NoError(t, err)
	req := httptest.NewRequest(http.MethodPost, path, bytes.NewReader(raw))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	router.ServeHTTP(w, req)
	var resp gateResp2964
	if w.Body.Len() > 0 {
		require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), "response body: %s", w.Body.String())
	}
	return w.Code, resp
}

func (f *staffGate2964Fixture) orderCount2964(t *testing.T) int64 {
	t.Helper()
	var count int64
	require.NoError(t, f.db.Model(&models.Order{}).Count(&count).Error)
	return count
}

func TestCreateOrderStaffGate2964(t *testing.T) {
	f := newStaffGate2964Fixture(t)
	instrumentID := f.availableInstrument2964(t)

	// ---- R5-1 员工单件下单 → 403 + 40312 + 订单 0 条
	singleBody := map[string]interface{}{
		"instrument_id": instrumentID,
		"start_date":    "2026-12-01",
		"end_date":      "2026-12-04",
		"rent_days":     3,
	}
	status, resp := postGate2964(t, f.staffRouter, "/api/user/orders", singleBody)
	t.Logf("STAFF_SINGLE_HTTP=%d", status)
	t.Logf("STAFF_SINGLE_CODE=%d", resp.Code)
	t.Logf("STAFF_SINGLE_ORDERS=%d", f.orderCount2964(t))
	require.Equal(t, http.StatusForbidden, status, "staff single order must be rejected")
	require.Equal(t, 40312, resp.Code, "staff single order must carry the dedicated code")
	require.Equal(t, "员工账户不支持下单，请切换到顾客身份后使用", resp.Message)
	require.EqualValues(t, 0, f.orderCount2964(t), "staff single order must not persist any order")

	// ---- R5-2 员工批量下单 → 403 + 40312 + 订单 0 条
	batchBody := map[string]interface{}{
		"items": []map[string]interface{}{{
			"instrument_id": instrumentID,
			"start_date":    "2026-12-01",
			"end_date":      "2026-12-04",
			"rent_days":     3,
		}},
	}
	status, resp = postGate2964(t, f.staffRouter, "/api/user/orders/batch", batchBody)
	t.Logf("STAFF_BATCH_HTTP=%d", status)
	t.Logf("STAFF_BATCH_CODE=%d", resp.Code)
	t.Logf("STAFF_BATCH_ORDERS=%d", f.orderCount2964(t))
	require.Equal(t, http.StatusForbidden, status, "staff batch order must be rejected")
	require.Equal(t, 40312, resp.Code, "staff batch order must carry the dedicated code")
	require.EqualValues(t, 0, f.orderCount2964(t), "staff batch order must not persist any order")

	// ---- R5-3 顾客单件下单 → 201 + 20000（不受影响正例）
	status, resp = postGate2964(t, f.custRouter, "/api/user/orders", singleBody)
	t.Logf("CUSTOMER_SINGLE_HTTP=%d", status)
	t.Logf("CUSTOMER_SINGLE_CODE=%d", resp.Code)
	require.Equal(t, http.StatusCreated, status, "customer single order must succeed (code=%d msg=%s)", resp.Code, resp.Message)
	require.Equal(t, 20000, resp.Code)
	require.NotEmpty(t, resp.Data.OrderID)
	require.EqualValues(t, 1, f.orderCount2964(t), "customer single order must persist exactly one order")

	t.Logf("R2964_HANDLER_OK")
}
