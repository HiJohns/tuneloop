package handlers

// #2971：IAM 账户操作面（改号/改密、跨租户检索）权限收口回归用例。
//
// 判据（Accepted Plan #2971 Rev 1 / Decision Lock D1–D7）：
//   写面 iamUpdateUserDenied  = 系统级角色豁免 | site_admin 一律拒 | 其余按 user:update(bit18) fail-closed
//   读面 iamAccountReadDenied = 仅 merchant_admin + 系统级角色
//   命中 → 403 / 40301 / 固定中文「仅商户管理员可操作用户账户，请提交申请」/ data.need_apply=true，
//   且必须在任何 IAM 调用之前（fake IAM 计数保持 0）。
//
// 输出 token 走 stdout（fmt.Printf，与 #2958 同款），供 scripts/verify-2971.sh 断言。

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	neturl "net/url"
	"sync"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
)

// testActor2971 是「合法操作者」夹具：merchant_admin（tid==oid + ADMIN）+ user:update(bit18)。
func testActor2971() testutil.TestActor {
	return testutil.TestActor{
		TenantID: "merchant-2971",
		OrgID:    "merchant-2971",
		UserID:   "operator-2971",
		Role:     "ADMIN",
		SysPerm:  1 << middleware.SysPermUserUpdate,
	}
}

func emit2971(token string) { fmt.Printf("%s\n", token) }

func boolInt2971(v bool) int {
	if v {
		return 1
	}
	return 0
}

// ---- fake IAM：改号计数 + lookup 记录（email / Authorization） ----

type iamFake2971 struct {
	mu         sync.Mutex
	updateCall int
	lookupCall int
	lastEmail  string
	lastAuth   string
}

func (f *iamFake2971) reset() {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.updateCall = 0
	f.lookupCall = 0
	f.lastEmail = ""
	f.lastAuth = ""
}

func (f *iamFake2971) updates() int {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.updateCall
}

func (f *iamFake2971) lookups() int {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.lookupCall
}

func (f *iamFake2971) lookupRecord() (string, string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.lastEmail, f.lastAuth
}

func (f *iamFake2971) serve(t *testing.T) *httptest.Server {
	t.Helper()
	mux := http.NewServeMux()
	writeJSON := func(w http.ResponseWriter, v interface{}) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(v)
	}

	mux.HandleFunc("/api/v1/auth/token", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, map[string]interface{}{"access_token": "t2971", "expires_in": 7200, "token_type": "Bearer"})
	})

	mux.HandleFunc("/api/v1/users/lookup", func(w http.ResponseWriter, r *http.Request) {
		f.mu.Lock()
		f.lookupCall++
		f.lastEmail = r.URL.Query().Get("email")
		f.lastAuth = r.Header.Get("Authorization")
		f.mu.Unlock()
		writeJSON(w, map[string]interface{}{
			"code": 20000,
			"data": map[string]interface{}{"id": "iam-2971", "email": r.URL.Query().Get("email"), "name": "样本"},
		})
	})

	mux.HandleFunc("/api/v1/users/", func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodPut {
			f.mu.Lock()
			f.updateCall++
			f.mu.Unlock()
			writeJSON(w, map[string]interface{}{"code": 20000, "message": "success"})
			return
		}
		writeJSON(w, map[string]interface{}{"code": 20000})
	})

	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	t.Setenv("IAM_SECRET", testIAMSecret)
	return srv
}

// router2971 只挂生产同款路由（门控在 handler 内）。
func router2971(actor testutil.TestActor) *gin.Engine {
	r := gin.New()
	r.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	h := NewIAMProxyHandler()
	r.PUT("/api/iam/users/:id", h.UpdateIAMUser)
	r.GET("/api/iam/users/search", h.SearchUsers)
	r.GET("/api/iam/users/lookup", h.LookupUser)
	return r
}

type resp2971 struct {
	HTTP      int
	Code      int
	Message   string
	NeedApply bool
	Body      map[string]interface{}
}

func decode2971(w *httptest.ResponseRecorder) resp2971 {
	out := resp2971{HTTP: w.Code}
	_ = json.Unmarshal(w.Body.Bytes(), &out.Body)
	if v, ok := out.Body["code"].(float64); ok {
		out.Code = int(v)
	}
	if v, ok := out.Body["message"].(string); ok {
		out.Message = v
	}
	if data, ok := out.Body["data"].(map[string]interface{}); ok {
		if v, ok := data["need_apply"].(bool); ok {
			out.NeedApply = v
		}
	}
	return out
}

func doUpdate2971(r *gin.Engine, iamSub string) resp2971 {
	body, _ := json.Marshal(map[string]interface{}{"password": "p2971", "name": "新名字2971"})
	req := httptest.NewRequest(http.MethodPut, "/api/iam/users/"+iamSub, bytes.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return decode2971(w)
}

func doSearch2971(r *gin.Engine, q string) resp2971 {
	req := httptest.NewRequest(http.MethodGet, "/api/iam/users/search?q="+urlEscape2971(q), nil)
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return decode2971(w)
}

func urlEscape2971(s string) string {
	// 与生产代码同库转义（net/url），保证查询串构造与断言口径一致。
	return neturl.QueryEscape(s)
}

// searchRows2971 从 search 响应里取出 data.users 长度与跨租户命中数。
func searchRows2971(resp resp2971, crossTenantID string) (int, int) {
	data, _ := resp.Body["data"].(map[string]interface{})
	list, _ := data["users"].([]interface{})
	cross := 0
	for _, item := range list {
		m, _ := item.(map[string]interface{})
		if id, _ := m["id"].(string); id == crossTenantID {
			cross++
		}
	}
	return len(list), cross
}

// TestIAMAccountOps2971_UpdateSiteAdminDenied 是红绿靶。
func TestIAMAccountOps2971_UpdateSiteAdminDenied(t *testing.T) {
	gin.SetMode(gin.TestMode)
	fx := &iamFake2971{}
	fx.serve(t)
	db := testfixtures.SetupTestDB(t)

	iamSub := uuid.New().String()
	require.NoError(t, db.Create(&models.User{
		ID: uuid.NewString(), IAMSub: iamSub, Name: "旧名",
		TenantID: "00000000-0000-0000-0000-000000000000",
		OrgID:    "00000000-0000-0000-0000-000000000000",
		Status:   "active",
	}).Error)
	fx.reset()

	actor := testutil.TestActor{
		TenantID: "merchant-2971", OrgID: "site-2971", UserID: "operator-2971",
		Role: "ADMIN", SysPerm: 1<<15 | 1<<16 | 1<<17,
	}
	require.Equal(t, middleware.BusinessRoleSiteAdmin, middleware.GetBusinessRole(actor.InjectContext(t.Context())),
		"夹具必须是生产 site_admin 形态（tid != oid + ADMIN）")

	resp := doUpdate2971(router2971(actor), iamSub)
	calls := fx.updates()

	require.Equal(t, http.StatusForbidden, resp.HTTP)
	require.Equal(t, 40301, resp.Code)
	require.Equal(t, iamAccountOpDenialMessage, resp.Message)
	require.True(t, resp.NeedApply)
	require.Equal(t, 0, calls, "拒绝必须早于任何 IAM 改号调用")

	emit2971(fmt.Sprintf("CASE_SA_UPDATE_HTTP=%d", resp.HTTP))
	emit2971(fmt.Sprintf("CASE_SA_UPDATE_CODE=%d", resp.Code))
	emit2971(fmt.Sprintf("CASE_SA_UPDATE_NEED_APPLY=%d", boolInt2971(resp.NeedApply)))
	emit2971(fmt.Sprintf("CASE_SA_UPDATE_IAM_CALLS=%d", calls))
	emit2971(fmt.Sprintf("CASE_SA_UPDATE_MSG_ZH=%d", boolInt2971(resp.Message == iamAccountOpDenialMessage)))
}

// TestIAMAccountOps2971_UpdateRoleBitMatrix 覆盖写面角色 × 位图矩阵。
func TestIAMAccountOps2971_UpdateRoleBitMatrix(t *testing.T) {
	gin.SetMode(gin.TestMode)
	fx := &iamFake2971{}
	fx.serve(t)
	// 允许用例会在全局 DB 上写本地缓存（不按 tenant 过滤，#2249），因此仍需一次性 PG。
	testfixtures.SetupTestDB(t)

	type matrixCase struct {
		name       string
		actor      testutil.TestActor
		wantHTTP   int
		wantCalls  int
		httpToken  string
		callsToken string
	}

	cases := []matrixCase{
		{
			name:       "site_admin_bit17",
			actor:      testutil.TestActor{TenantID: "merchant-2971", OrgID: "site-2971", UserID: "op", Role: "ADMIN", SysPerm: 1<<15 | 1<<16 | 1<<17},
			wantHTTP:   http.StatusForbidden,
			httpToken:  "CASE_UPDATE_SA_HTTP",
			callsToken: "CASE_UPDATE_SA_CALLS",
		},
		{
			name:       "site_member_legacy_zero_perm",
			actor:      testutil.TestActor{TenantID: "merchant-2971", OrgID: "site-2971", UserID: "op", Role: "STAFF", SysPerm: 0},
			wantHTTP:   http.StatusForbidden,
			httpToken:  "CASE_UPDATE_SM_LEGACY_HTTP",
			callsToken: "CASE_UPDATE_SM_LEGACY_CALLS",
		},
		{
			name:       "site_member_other_bit",
			actor:      testutil.TestActor{TenantID: "merchant-2971", OrgID: "site-2971", UserID: "op", Role: "STAFF", SysPerm: 1 << 16},
			wantHTTP:   http.StatusForbidden,
			httpToken:  "CASE_UPDATE_SM_OTHERBIT_HTTP",
			callsToken: "CASE_UPDATE_SM_OTHERBIT_CALLS",
		},
		{
			name:       "merchant_admin_allowed",
			actor:      testutil.TestActor{TenantID: "merchant-2971", OrgID: "merchant-2971", UserID: "op", Role: "ADMIN", SysPerm: 1 << middleware.SysPermUserUpdate},
			wantHTTP:   http.StatusOK,
			wantCalls:  1,
			httpToken:  "CASE_UPDATE_MA_HTTP",
			callsToken: "CASE_UPDATE_MA_CALLS",
		},
		{
			name:       "system_admin_allowed",
			actor:      testutil.TestActor{TenantID: "ns-2971", OrgID: "ns-2971", UserID: "op", Role: "NAMESPACE_ADMIN", SysPerm: 0},
			wantHTTP:   http.StatusOK,
			wantCalls:  1,
			httpToken:  "CASE_UPDATE_NSA_HTTP",
			callsToken: "CASE_UPDATE_NSA_CALLS",
		},
		{
			name:       "no_tenant_unauthorized",
			actor:      testutil.TestActor{TenantID: "", OrgID: "", UserID: "op", Role: "NAMESPACE_ADMIN", SysPerm: 1 << middleware.SysPermUserUpdate},
			wantHTTP:   http.StatusUnauthorized,
			httpToken:  "CASE_UPDATE_NOTENANT_HTTP",
			callsToken: "CASE_UPDATE_NOTENANT_CALLS",
		},
	}

	failures := 0
	for _, tc := range cases {
		fx.reset()
		iamSub := uuid.New().String()
		resp := doUpdate2971(router2971(tc.actor), iamSub)
		calls := fx.updates()
		if resp.HTTP != tc.wantHTTP || calls != tc.wantCalls {
			failures++
			t.Errorf("%s: http=%d want=%d calls=%d want=%d (message=%q)",
				tc.name, resp.HTTP, tc.wantHTTP, calls, tc.wantCalls, resp.Message)
		}
		emit2971(fmt.Sprintf("%s=%d", tc.httpToken, resp.HTTP))
		emit2971(fmt.Sprintf("%s=%d", tc.callsToken, calls))
	}

	emit2971(fmt.Sprintf("MATRIX_CASES=%d", len(cases)))
	emit2971(fmt.Sprintf("MATRIX_FAIL=%d", failures))
}

// TestIAMAccountOps2971_SearchIsolation 覆盖读面角色门控 + 跨租户结果集排除。
func TestIAMAccountOps2971_SearchIsolation(t *testing.T) {
	gin.SetMode(gin.TestMode)
	fx := &iamFake2971{}
	fx.serve(t)
	db := testfixtures.SetupTestDB(t)

	merchantOrg := uuid.NewString()
	otherMerchantOrg := uuid.NewString()
	u1 := uuid.NewString()
	u2 := uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: u1, IAMSub: u1, TenantID: merchantOrg, OrgID: merchantOrg,
		Name: "租户内样本2971", Email: "in2971@example.com", Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.User{
		ID: u2, IAMSub: u2, TenantID: otherMerchantOrg, OrgID: otherMerchantOrg,
		Name: "跨租户样本2971", Email: "out2971@example.com", Status: "active",
	}).Error)

	siteAdmin := testutil.TestActor{TenantID: merchantOrg, OrgID: uuid.NewString(), UserID: "op", Role: "ADMIN", SysPerm: 1<<15 | 1<<16 | 1<<17}
	siteMember := testutil.TestActor{TenantID: merchantOrg, OrgID: merchantOrg, UserID: "op", Role: "STAFF", SysPerm: 0}
	customer := testutil.TestActor{TenantID: merchantOrg, OrgID: "", UserID: "op", Role: "USER", SysPerm: 0}
	merchantAdmin := testutil.TestActor{TenantID: merchantOrg, OrgID: merchantOrg, UserID: "op", Role: "ADMIN", SysPerm: 1 << middleware.SysPermUserUpdate}
	systemAdmin := testutil.TestActor{TenantID: uuid.NewString(), OrgID: uuid.NewString(), UserID: "op", Role: "NAMESPACE_ADMIN", SysPerm: 0}

	cases := []struct {
		name  string
		actor testutil.TestActor
	}{
		{"site_admin", siteAdmin},
		{"site_member", siteMember},
		{"customer", customer},
		{"merchant_admin", merchantAdmin},
		{"system_admin", systemAdmin},
	}

	failures := 0
	for _, tc := range cases {
		resp := doSearch2971(router2971(tc.actor), "样本2971")
		rows, cross := searchRows2971(resp, u2)
		switch tc.name {
		case "site_admin":
			if resp.HTTP != http.StatusForbidden || !resp.NeedApply {
				failures++
				t.Errorf("site_admin 必须 403 + need_apply（got %d / need_apply=%v）", resp.HTTP, resp.NeedApply)
			}
			emit2971(fmt.Sprintf("CASE_SEARCH_SA_HTTP=%d", resp.HTTP))
			emit2971(fmt.Sprintf("CASE_SEARCH_SA_NEED_APPLY=%d", boolInt2971(resp.NeedApply)))
		case "site_member":
			if resp.HTTP != http.StatusForbidden {
				failures++
				t.Errorf("site_member 必须 403（got %d）", resp.HTTP)
			}
			emit2971(fmt.Sprintf("CASE_SEARCH_SM_HTTP=%d", resp.HTTP))
		case "customer":
			if resp.HTTP != http.StatusForbidden {
				failures++
				t.Errorf("customer 必须 403（got %d）", resp.HTTP)
			}
			emit2971(fmt.Sprintf("CASE_SEARCH_CUSTOMER_HTTP=%d", resp.HTTP))
		case "merchant_admin":
			if resp.HTTP != http.StatusOK || rows != 1 || cross != 0 {
				failures++
				t.Errorf("merchant_admin 必须 200 + 仅本租户 1 行（got http=%d rows=%d cross=%d）", resp.HTTP, rows, cross)
			}
			emit2971(fmt.Sprintf("CASE_SEARCH_MA_ROWS=%d", rows))
			emit2971(fmt.Sprintf("CASE_SEARCH_MA_CROSS_TENANT=%d", cross))
		case "system_admin":
			if resp.HTTP != http.StatusOK || rows != 2 {
				failures++
				t.Errorf("system_admin 必须 200 + 全量 2 行（got http=%d rows=%d）", resp.HTTP, rows)
			}
			emit2971(fmt.Sprintf("CASE_SEARCH_NSA_ROWS=%d", rows))
		}
	}
	emit2971(fmt.Sprintf("READ_MATRIX_CASES=%d", len(cases)))
	emit2971(fmt.Sprintf("READ_MATRIX_FAIL=%d", failures))
}

// TestIAMAccountOps2971_LookupGateAndEscape 覆盖读面查询拒绝时机 + 转义 + token 转发。
func TestIAMAccountOps2971_LookupGateAndEscape(t *testing.T) {
	gin.SetMode(gin.TestMode)
	fx := &iamFake2971{}
	fx.serve(t)

	identifier := "a&b@example.com"

	// 1) site_admin → 403，且不得发生 IAM 调用
	fx.reset()
	sa := testutil.TestActor{TenantID: "merchant-2971", OrgID: "site-2971", UserID: "op", Role: "ADMIN", SysPerm: 1<<15 | 1<<16 | 1<<17}
	req := httptest.NewRequest(http.MethodGet, "/api/iam/users/lookup?identifier="+urlEscape2971(identifier), nil)
	w := httptest.NewRecorder()
	router2971(sa).ServeHTTP(w, req)
	saResp := decode2971(w)
	saCalls := fx.lookups()

	require.Equal(t, http.StatusForbidden, saResp.HTTP)
	require.Equal(t, 40301, saResp.Code)
	require.Equal(t, 0, saCalls, "拒绝必须早于 IAM 查询调用")
	emit2971(fmt.Sprintf("CASE_LOOKUP_SA_HTTP=%d", saResp.HTTP))
	emit2971(fmt.Sprintf("CASE_LOOKUP_SA_IAM_CALLS=%d", saCalls))

	// 2) merchant_admin → 200；identifier 转义后原样到达 IAM；cookie token 原样转发
	fx.reset()
	ma := testutil.TestActor{TenantID: "merchant-2971", OrgID: "merchant-2971", UserID: "op", Role: "ADMIN", SysPerm: 1 << middleware.SysPermUserUpdate}
	req2 := httptest.NewRequest(http.MethodGet, "/api/iam/users/lookup?identifier="+urlEscape2971(identifier), nil)
	req2.AddCookie(&http.Cookie{Name: "token", Value: "tok2971"})
	w2 := httptest.NewRecorder()
	router2971(ma).ServeHTTP(w2, req2)
	maResp := decode2971(w2)
	maCalls := fx.lookups()
	gotEmail, gotAuth := fx.lookupRecord()

	require.Equal(t, http.StatusOK, maResp.HTTP)
	require.Equal(t, 1, maCalls)
	require.Equal(t, identifier, gotEmail, "identifier 必须原样到达 IAM（未被 & 截断）")
	require.Equal(t, "Bearer tok2971", gotAuth, "cookie token 必须原样转发")

	emit2971(fmt.Sprintf("CASE_LOOKUP_MA_HTTP=%d", maResp.HTTP))
	emit2971(fmt.Sprintf("CASE_LOOKUP_MA_IAM_CALLS=%d", maCalls))
	emit2971(fmt.Sprintf("CASE_LOOKUP_ESCAPE_OK=%d", boolInt2971(gotEmail == identifier)))
	emit2971(fmt.Sprintf("CASE_LOOKUP_TOKEN_FORWARDED=%d", boolInt2971(gotAuth == "Bearer tok2971")))
}
