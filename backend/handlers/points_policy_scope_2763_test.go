package handlers

// #2763: 积分政策三级端点的 scope 解析（真实路径带 /api 前缀）回归。
//
// 覆盖：路径矩阵（纯函数）+ 生产形态路由（Group("/api")）下三级端点可用、
// 绑定错误不被 scope 错误抢占、商户锚真正生效（跨商户 PUT 404）。

import (
	"encoding/json"
	"net/http"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

// scopePathCases2763 is the locked 12-row path matrix (plan R1): three /api
// forms, three legacy bare forms, two false prefixes, and four non-config paths.
var scopePathCases2763 = []struct {
	path string
	want string
}{
	{"/api/admin/points-policies", "system"},
	{"/api/merchant/points-policies", "merchant"},
	{"/api/site/points-policies", "site"},
	{"/admin/points-policies", "system"},
	{"/merchant/points-policies", "merchant"},
	{"/site/points-policies", "site"},
	{"/api/adminx/points-policies", ""},
	{"/apix/admin/points-policies", ""},
	{"/api", ""},
	{"/", ""},
	{"/health", ""},
	{"/t/points-policies", ""},
}

func TestScopeTypeFromPath2763(t *testing.T) {
	cases, failed := 0, 0
	apiPrefixOK, falsePrefixRejected, legacyOK := true, true, true

	for _, tc := range scopePathCases2763 {
		got := scopeTypeFromPath(tc.path)
		cases++
		if got != tc.want {
			failed++
			t.Errorf("scopeTypeFromPath(%q) = %q, want %q", tc.path, got, tc.want)
		}
		switch tc.path {
		case "/api/admin/points-policies", "/api/merchant/points-policies", "/api/site/points-policies":
			if got != tc.want {
				apiPrefixOK = false
			}
		case "/api/adminx/points-policies", "/apix/admin/points-policies":
			if got != "" {
				falsePrefixRejected = false
			}
		case "/admin/points-policies", "/merchant/points-policies", "/site/points-policies":
			if got != tc.want {
				legacyOK = false
			}
		}
	}

	t.Logf("SCOPE_PATH_CASES=%d", cases)
	t.Logf("SCOPE_PATH_FAILED=%d", failed)
	t.Logf("API_PREFIX_STRIPPED=%d", boolToken2763(apiPrefixOK))
	t.Logf("FALSE_PREFIX_REJECTED=%d", boolToken2763(falsePrefixRejected))
	t.Logf("LEGACY_FORM_STILL_OK=%d", boolToken2763(legacyOK))
}

func boolToken2763(ok bool) int {
	if ok {
		return 1
	}
	return 0
}

// setupPointsPolicyRoutes2763 mirrors the production registration: the three
// endpoints live under the /api group (main.go), which is exactly the shape the
// old prefix matcher failed on.
func setupPointsPolicyRoutes2763(t *testing.T, tenant string) *gin.Engine {
	t.Helper()
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(func(c *gin.Context) {
		orgID := c.GetHeader("X-Test-Org")
		c.Request = c.Request.WithContext(testutil.TestActor{
			TenantID: tenant, OrgID: orgID, UserID: uuid.NewString(), Role: "OWNER",
		}.InjectContext(c.Request.Context()))
		c.Next()
	})
	api := r.Group("/api")
	api.GET("/admin/points-policies", ListPointsPolicies)
	api.POST("/admin/points-policies", CreatePointsPolicy)
	api.GET("/merchant/points-policies", ListPointsPolicies)
	api.POST("/merchant/points-policies", CreatePointsPolicy)
	api.PUT("/merchant/points-policies/:id", UpdatePointsPolicy)
	api.GET("/site/points-policies", ListPointsPolicies)
	return r
}

func TestPointsPolicyScopeRoutes2763(t *testing.T) {
	tenant := uuid.NewString()
	orgA, orgB := uuid.NewString(), uuid.NewString()
	r := setupPointsPolicyRoutes2763(t, tenant)
	db := testfixtures.SetupTestDB(t)

	// ---- admin 三级：List / Create / 绑定错误不被抢占 ----
	w := configRequest(t, r, http.MethodGet, "/api/admin/points-policies", orgA, nil)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var adminList struct {
		Code int `json:"code"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &adminList))
	t.Logf("ADMIN_LIST_STATUS=%d", w.Code)
	t.Logf("ADMIN_LIST_CODE=%d", adminList.Code)

	w = configRequest(t, r, http.MethodPost, "/api/admin/points-policies", orgA, map[string]interface{}{
		"max_pay_ratio": 0.5, "valid_days": 30, "is_active": true,
	})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var created struct {
		Data models.PointsPolicy `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &created))
	t.Logf("ADMIN_CREATE_STATUS=%d", w.Code)
	t.Logf("ADMIN_CREATE_SCOPE=%s", created.Data.ScopeType)
	assert.Equal(t, "system", created.Data.ScopeType, "admin 端点的策略 scope_type 必须是 system")

	// 绑定错误必须命中 bindmsg 文案，而不是被 scope 错误（请求地址不正确）抢占
	w = configRequest(t, r, http.MethodPost, "/api/admin/points-policies", orgA, map[string]interface{}{
		"valid_days": "abc",
	})
	assert.Equal(t, http.StatusBadRequest, w.Code, w.Body.String())
	var bindResp struct {
		Code    int    `json:"code"`
		Message string `json:"message"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &bindResp))
	t.Logf("BIND_AFTER_SCOPE_CODE=%d", bindResp.Code)
	t.Logf("BIND_AFTER_SCOPE_MSG=%s", bindResp.Message)
	assert.Equal(t, 40002, bindResp.Code)
	assert.Equal(t, "参数不合法：有效天数类型不正确", bindResp.Message)

	// ---- 商户锚：两个共享 tenant 的商户，A 的策略对 B 不可见/不可改 ----
	for _, m := range []models.Merchant{
		{Code: testfixtures.UniqueCode("M"), ID: uuid.NewString(), TenantID: tenant, OrgID: orgA,
			Name: "M2763-A", Address: "x", ContactName: "c", ContactPhone: "1", Status: "active", AdminUID: uuid.NewString()},
		{Code: testfixtures.UniqueCode("M"), ID: uuid.NewString(), TenantID: tenant, OrgID: orgB,
			Name: "M2763-B", Address: "x", ContactName: "c", ContactPhone: "1", Status: "active", AdminUID: uuid.NewString()},
	} {
		merchant := m
		require.NoError(t, db.Create(&merchant).Error)
	}
	orgAValue := orgA
	policyA := models.PointsPolicy{
		ID: uuid.NewString(), ScopeType: "merchant", ScopeID: &orgAValue,
		MaxPayRatio: 0.4, ValidDays: 20, IsActive: true,
	}
	require.NoError(t, db.Create(&policyA).Error)

	w = configRequest(t, r, http.MethodGet, "/api/merchant/points-policies", orgA, nil)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	var merchantList struct {
		Data []models.PointsPolicy `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &merchantList))
	onlyOwn := 1
	for _, p := range merchantList.Data {
		if p.ScopeID == nil || *p.ScopeID != orgA {
			onlyOwn = 0
		}
	}
	if len(merchantList.Data) != 1 {
		onlyOwn = 0
	}
	t.Logf("MERCHANT_LIST_ONLY_OWN=%d", onlyOwn)
	assert.Equal(t, 1, onlyOwn, "商户必须只看到本商户 org 的策略")

	// 跨商户按 id 改写：锚生效 → 404（403 说明锚解析失败，属假绿）
	w = configRequest(t, r, http.MethodPut, "/api/merchant/points-policies/"+policyA.ID, orgB, map[string]interface{}{
		"max_pay_ratio": 0.9,
	})
	t.Logf("MERCHANT_CROSS_PUT_STATUS=%d", w.Code)
	assert.Equal(t, http.StatusNotFound, w.Code, w.Body.String())

	// ---- site ----
	w = configRequest(t, r, http.MethodGet, "/api/site/points-policies", orgA, nil)
	t.Logf("SITE_LIST_STATUS=%d", w.Code)
	assert.Equal(t, http.StatusOK, w.Code, w.Body.String())
}
