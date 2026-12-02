package handlers

// #2815：成员改角色路径对 pending（未激活）账号的角色写入顺延。
//
// R1 网点成员（site_admin 分支以 bind `queued` 判定；site_member 分支以 IAM status 判定；
//    不可判定时沿用既有写路径 → 502）
// R2 商户成员（merchant_admin / merchant_staff 两分支）
// R3 中转网点成员（IAM 主体必须是 users.iam_sub，不是本地 users.id）
// R4 active 路径回归（三端点都不顺延，写调用保持）
//
// mock IAM 按 beaconiam 真实行为实现：pending 账号 bind 只入队（正文含 `queued`）、
// 无 active 关系时角色写入 404、GET /users/:id 返回 status。

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/database"
	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

type roleIAMMock2815 struct {
	mu sync.Mutex

	// pending[iamSub] = true → 该用户是 pending 账号。
	pending map[string]bool
	// unknown[iamSub] = true → GET /users/:id 返回 500（不可判定态）。
	unknown map[string]bool

	bindCalls       int
	updateRoleCalls int
	assignCalls     int

	lastRoleSub   string
	lastAssignSub string
}

func (m *roleIAMMock2815) isPending(sub string) bool {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.pending[sub]
}

func (m *roleIAMMock2815) setup(t *testing.T) {
	t.Helper()
	writeJSON := func(w http.ResponseWriter, v interface{}) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(v)
	}
	mux := http.NewServeMux()
	mux.HandleFunc("/api/v1/auth/token", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, map[string]interface{}{"access_token": "svc-token-2815", "expires_in": 3600})
	})
	// GET /api/v1/users/{id} — IAM 用户详情（status 真值来源）
	// POST /api/v1/users/{id}/roles — 角色模板分配
	mux.HandleFunc("/api/v1/users/", func(w http.ResponseWriter, r *http.Request) {
		parts := strings.Split(strings.Trim(r.URL.Path, "/"), "/") // [api v1 users <id> ...]
		if len(parts) < 4 {
			writeJSON(w, map[string]interface{}{"code": 20000})
			return
		}
		sub := parts[3]
		if r.Method == http.MethodPost && len(parts) >= 5 && parts[4] == "roles" {
			m.mu.Lock()
			m.assignCalls++
			m.lastAssignSub = sub
			m.mu.Unlock()
			if m.isPending(sub) {
				w.WriteHeader(http.StatusNotFound)
				writeJSON(w, map[string]interface{}{"error": "user not found in organization"})
				return
			}
			writeJSON(w, map[string]interface{}{"code": 20000})
			return
		}
		// GET detail
		m.mu.Lock()
		unknown := m.unknown[sub]
		m.mu.Unlock()
		if unknown {
			w.WriteHeader(http.StatusInternalServerError)
			writeJSON(w, map[string]interface{}{"error": "iam unavailable"})
			return
		}
		status := "active"
		if m.isPending(sub) {
			status = "pending"
		}
		// GetUser 解析 {user:...} / {data:...} 包装；裸对象不算命中。
		writeJSON(w, map[string]interface{}{"data": map[string]interface{}{"id": sub, "status": status}})
	})
	mux.HandleFunc("/api/v1/organizations/", func(w http.ResponseWriter, r *http.Request) {
		parts := strings.Split(strings.Trim(r.URL.Path, "/"), "/") // [api v1 organizations <org> users <sub> <verb>]
		sub := ""
		if len(parts) >= 6 && parts[4] == "users" {
			sub = parts[5]
		}
		verb := ""
		if len(parts) >= 7 {
			verb = parts[6]
		}
		switch {
		case r.Method == http.MethodPut && verb == "bind":
			m.mu.Lock()
			m.bindCalls++
			m.mu.Unlock()
			if m.isPending(sub) {
				// beaconiam：pending 账号 bind 只入队。
				writeJSON(w, map[string]interface{}{
					"success": true,
					"message": "user binding queued for pending user, will be applied after confirmation",
				})
				return
			}
			writeJSON(w, map[string]interface{}{"success": true, "message": "bound"})
		case r.Method == http.MethodPut && verb == "role":
			m.mu.Lock()
			m.updateRoleCalls++
			m.lastRoleSub = sub
			m.mu.Unlock()
			if m.isPending(sub) {
				w.WriteHeader(http.StatusNotFound)
				writeJSON(w, map[string]interface{}{"error": "user not found in organization"})
				return
			}
			writeJSON(w, map[string]interface{}{"code": 20000})
		default:
			writeJSON(w, map[string]interface{}{"code": 20000})
		}
	})
	mux.HandleFunc("/api/v1/namespaces/", func(w http.ResponseWriter, r *http.Request) {
		if strings.HasSuffix(r.URL.Path, "/role-templates") {
			writeJSON(w, []map[string]string{
				{"id": "tmpl-site_admin", "code": "site_admin"},
				{"id": "tmpl-site_member", "code": "site_member"},
				{"id": "tmpl-repair_technician", "code": "repair_technician"},
				{"id": "tmpl-merchant_admin", "code": "merchant_admin"},
				{"id": "tmpl-merchant_staff", "code": "merchant_staff"},
			})
			return
		}
		writeJSON(w, map[string]interface{}{"id": "ns-2815"})
	})
	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	t.Setenv("IAM_SECRET", testIAMSecret)
	t.Setenv("IAM_NAMESPACE", "test-ns")
}

func newRoleMock2815() *roleIAMMock2815 {
	return &roleIAMMock2815{pending: map[string]bool{}, unknown: map[string]bool{}}
}

func roleTestRouter2815(h gin.HandlerFunc, method, path, tenantID string) *gin.Engine {
	r := gin.New()
	r.Use(func(c *gin.Context) {
		ctx := context.WithValue(c.Request.Context(), middleware.ContextKeyTenantID, tenantID)
		ctx = context.WithValue(ctx, middleware.ContextKeyUserID, uuid.NewString())
		ctx = context.WithValue(ctx, middleware.ContextKeyNamespaceID, "ns-2815")
		c.Request = c.Request.WithContext(ctx)
		c.Next()
	})
	r.Handle(method, path, h)
	return r
}

func putJSON2815(t *testing.T, r *gin.Engine, path, body string) *httptest.ResponseRecorder {
	t.Helper()
	req := httptest.NewRequest(http.MethodPut, path, bytes.NewBufferString(body))
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Authorization", "Bearer tok-2815")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w
}

// seedSitePending2815 建 tenant + site(OrgID) + 本地 users(id != iam_sub) + site_members。
func seedSitePending2815(t *testing.T) (tenantID, siteID, localUserID, iamSub string) {
	t.Helper()
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	tenantID = uuid.NewString()
	testfixtures.SeedTenantFK(t, db, tenantID)
	siteID = uuid.NewString()
	orgID := uuid.NewString()
	require.NoError(t, db.Create(&models.Site{
		ID: siteID, TenantID: tenantID, OrgID: orgID, Name: "S2815", Type: "normal", Status: "active",
	}).Error)
	localUserID = uuid.NewString()
	iamSub = uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: localUserID, IAMSub: iamSub, TenantID: tenantID, OrgID: orgID,
		Username: "u-" + uuid.NewString()[:8], Role: "site_member", Status: "pending",
	}).Error)
	require.NoError(t, db.Create(&models.SiteMember{
		ID: uuid.NewString(), TenantID: tenantID, SiteID: siteID, UserID: localUserID,
		Role: "site_member", Roles: []string{"site_member"},
	}).Error)
	return tenantID, siteID, localUserID, iamSub
}

func deferredOf(t *testing.T, body []byte, path ...string) []map[string]interface{} {
	t.Helper()
	var root map[string]interface{}
	require.NoError(t, json.Unmarshal(body, &root), "body=%s", string(body))
	var cur interface{} = root
	for _, p := range path {
		m, ok := cur.(map[string]interface{})
		if !ok {
			return nil
		}
		cur = m[p]
		if cur == nil {
			return nil
		}
	}
	list, ok := cur.([]interface{})
	require.True(t, ok, "expected array at %v: %s", path, string(body))
	out := make([]map[string]interface{}, 0, len(list))
	for _, it := range list {
		m, ok := it.(map[string]interface{})
		require.True(t, ok)
		out = append(out, m)
	}
	return out
}

// R1-①: 网点成员提到 site_admin（bind 返回 queued）→ 顺延，不发 assign。
func TestUpdateSiteMemberRole2815_PendingSiteAdmin(t *testing.T) {
	gin.SetMode(gin.TestMode)
	tenantID, siteID, localUserID, iamSub := seedSitePending2815(t)
	mock := newRoleMock2815()
	mock.pending[iamSub] = true
	mock.setup(t)

	r := roleTestRouter2815(NewSiteMemberHandler().UpdateMemberRole, http.MethodPut, "/api/sites/:id/members/:uid", tenantID)
	w := putJSON2815(t, r, "/api/sites/"+siteID+"/members/"+localUserID, `{"role":"site_admin"}`)
	require.Equal(t, http.StatusOK, w.Code, "pending 改角色不得失败：%s", w.Body.String())

	roles := deferredOf(t, w.Body.Bytes(), "data", "deferred_roles")
	mock.mu.Lock()
	binds, assigns := mock.bindCalls, mock.assignCalls
	mock.mu.Unlock()
	roleErrors := countKey2815(t, w.Body.Bytes(), "data", "role_errors")

	// 观测值先落 token 再断言：base 树（红样）在同一用例失败时仍要产出机器可判定 token。
	t.Logf("SITE_ADMIN_HTTP=%d", w.Code)
	t.Logf("SITE_ADMIN_DEFERRED=%d", len(roles))
	t.Logf("SITE_ADMIN_ASSIGN=%d", assigns)
	t.Logf("SITE_ADMIN_ROLE_ERRORS=%d", roleErrors)

	require.Len(t, roles, 1)
	assert.Equal(t, localUserID, roles[0]["user_id"])
	assert.Equal(t, "site_admin", roles[0]["template_code"])
	assert.Equal(t, "pending_activation", roles[0]["reason"])
	assert.Equal(t, 1, binds, "pending 仍会尝试 bind（拿 queued 信号）")
	assert.Equal(t, 0, assigns, "pending 不得再发无效的 assign 调用")

	var m models.SiteMember
	require.NoError(t, database.GetDB().Where("site_id = ? AND user_id = ?", siteID, localUserID).First(&m).Error)
	assert.Equal(t, "site_admin", m.Role, "本地角色仍按请求更新")
}

// R1-②: 网点成员降到 site_member 且 roles 含 2 个角色 → IAM status pending 判定顺延，
// 不发 update-role、不发 assign，deferred 条目数 = 请求角色数。
func TestUpdateSiteMemberRole2815_PendingSiteMemberMultiRole(t *testing.T) {
	gin.SetMode(gin.TestMode)
	tenantID, siteID, localUserID, iamSub := seedSitePending2815(t)
	mock := newRoleMock2815()
	mock.pending[iamSub] = true
	mock.setup(t)

	r := roleTestRouter2815(NewSiteMemberHandler().UpdateMemberRole, http.MethodPut, "/api/sites/:id/members/:uid", tenantID)
	w := putJSON2815(t, r, "/api/sites/"+siteID+"/members/"+localUserID,
		`{"role":"site_member","roles":["site_member","repair_technician"]}`)
	require.Equal(t, http.StatusOK, w.Code, "pending 改角色不得失败：%s", w.Body.String())

	roles := deferredOf(t, w.Body.Bytes(), "data", "deferred_roles")
	require.Len(t, roles, 2, "每个请求角色一条顺延记录")
	for _, e := range roles {
		assert.Equal(t, localUserID, e["user_id"])
		assert.Equal(t, "pending_activation", e["reason"])
	}

	mock.mu.Lock()
	updateRole, assigns := mock.updateRoleCalls, mock.assignCalls
	mock.mu.Unlock()
	assert.Equal(t, 0, updateRole, "pending 不得调用 update-role")
	assert.Equal(t, 0, assigns, "pending 不得调用 assign")

	var m models.SiteMember
	require.NoError(t, database.GetDB().Where("site_id = ? AND user_id = ?", siteID, localUserID).First(&m).Error)
	assert.ElementsMatch(t, []string{"site_member", "repair_technician"}, m.Roles)

	t.Logf("SITE_MEMBER_HTTP=%d", w.Code)
	t.Logf("SITE_MEMBER_DEFERRED=%d", len(roles))
	t.Logf("SITE_MEMBER_UPDATE_ROLE=%d", updateRole)
	t.Logf("SITE_MEMBER_ASSIGN=%d", assigns)
}

// R1-③: IAM 不可判定（GET /users/:id 500）→ 不得顺延，沿用既有写路径（404 → 502）。
func TestUpdateSiteMemberRole2815_UnknownKeepsLegacyPath(t *testing.T) {
	gin.SetMode(gin.TestMode)
	tenantID, siteID, localUserID, iamSub := seedSitePending2815(t)
	mock := newRoleMock2815()
	mock.unknown[iamSub] = true
	mock.pending[iamSub] = true // 关系未建 → 既有写路径 404
	mock.setup(t)

	r := roleTestRouter2815(NewSiteMemberHandler().UpdateMemberRole, http.MethodPut, "/api/sites/:id/members/:uid", tenantID)
	w := putJSON2815(t, r, "/api/sites/"+siteID+"/members/"+localUserID, `{"role":"site_member"}`)
	require.Equal(t, http.StatusBadGateway, w.Code, "不可判定时沿用既有 502：%s", w.Body.String())
	assert.Empty(t, deferredOf(t, w.Body.Bytes(), "data", "deferred_roles"), "不可判定不得顺延")

	mock.mu.Lock()
	updateRole := mock.updateRoleCalls
	mock.mu.Unlock()
	assert.Equal(t, 1, updateRole, "不可判定时保持既有 update-role 调用")

	t.Logf("SITE_UNKNOWN_HTTP=%d", w.Code)
	t.Logf("SITE_UNKNOWN_DEFERRED=%d", countKey2815(t, w.Body.Bytes(), "data", "deferred_roles"))
}

// R2: 商户成员（merchant_admin 分支 queued / merchant_staff 分支 IAM status pending）顺延。
func TestUpdateMerchantMemberRole2815_Pending(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	tenantID := uuid.NewString()
	testfixtures.SeedTenantFK(t, db, tenantID)
	orgID := uuid.NewString()
	merchantID := uuid.NewString()
	require.NoError(t, db.Create(&models.Merchant{
		ID: merchantID, TenantID: tenantID, OrgID: orgID, Name: "M2815", Status: "active",
		AdminUID: uuid.NewString(),
	}).Error)

	mock := newRoleMock2815()
	r := roleTestRouter2815(NewMerchantMemberHandler().UpdateMemberRole, http.MethodPut, "/api/admin/merchants/:id/members/:uid", tenantID)

	// ① merchant_admin 分支：bind 返回 queued
	adminLocal := uuid.NewString()
	adminSub := uuid.NewString()
	mock.pending[adminSub] = true
	require.NoError(t, db.Create(&models.User{
		ID: adminLocal, IAMSub: adminSub, TenantID: tenantID, OrgID: orgID,
		Username: "ma-" + uuid.NewString()[:8], Role: "merchant_staff", Status: "pending",
	}).Error)
	require.NoError(t, db.Create(&models.MerchantMember{
		ID: uuid.NewString(), TenantID: orgID, MerchantID: merchantID, UserID: adminLocal,
		Role: "merchant_staff", Status: "active",
	}).Error)

	// ② merchant_staff 分支：IAM status pending
	staffLocal := uuid.NewString()
	staffSub := uuid.NewString()
	mock.pending[staffSub] = true
	require.NoError(t, db.Create(&models.User{
		ID: staffLocal, IAMSub: staffSub, TenantID: tenantID, OrgID: orgID,
		Username: "ms-" + uuid.NewString()[:8], Role: "repair_technician", Status: "pending",
	}).Error)
	require.NoError(t, db.Create(&models.MerchantMember{
		ID: uuid.NewString(), TenantID: orgID, MerchantID: merchantID, UserID: staffLocal,
		Role: "repair_technician", Status: "active",
	}).Error)
	mock.setup(t)

	// ①
	w := putJSON2815(t, r, "/api/admin/merchants/"+merchantID+"/members/"+adminLocal, `{"role":"merchant_admin"}`)
	require.Equal(t, http.StatusOK, w.Code, "pending merchant_admin 不得 500：%s", w.Body.String())
	roles := deferredOf(t, w.Body.Bytes(), "data", "deferred_roles")
	require.Len(t, roles, 1)
	assert.Equal(t, adminLocal, roles[0]["user_id"])
	assert.Equal(t, "merchant_admin", roles[0]["template_code"])

	// ②
	w2 := putJSON2815(t, r, "/api/admin/merchants/"+merchantID+"/members/"+staffLocal, `{"role":"site_member"}`)
	require.Equal(t, http.StatusOK, w2.Code, "pending merchant_staff 不得 500：%s", w2.Body.String())
	roles2 := deferredOf(t, w2.Body.Bytes(), "data", "deferred_roles")
	require.Len(t, roles2, 1)
	assert.Equal(t, staffLocal, roles2[0]["user_id"])
	assert.Equal(t, "site_member", roles2[0]["template_code"])

	mock.mu.Lock()
	assigns := mock.assignCalls
	updateRole := mock.updateRoleCalls
	mock.mu.Unlock()
	assert.Equal(t, 0, assigns, "pending 不得调用 assign")
	assert.Equal(t, 0, updateRole, "pending 不得调用 update-role")

	t.Logf("MERCHANT_ADMIN_HTTP=%d", w.Code)
	t.Logf("MERCHANT_ADMIN_DEFERRED=%d", len(roles))
	t.Logf("MERCHANT_ADMIN_ASSIGN=%d", assigns)
	t.Logf("MERCHANT_STAFF_HTTP=%d", w2.Code)
	t.Logf("MERCHANT_STAFF_DEFERRED=%d", len(roles2))
	t.Logf("MERCHANT_STAFF_UPDATE_ROLE=%d", updateRole)
	t.Logf("MERCHANT_STAFF_ASSIGN=%d", assigns)
}

// R3: 中转网点成员 pending → 顺延，且 IAM 主体必须是 users.iam_sub（不是本地 id）。
func TestUpdateTransitSiteMemberRole2815_PendingUsesIAMSub(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	tenantID := uuid.NewString()
	testfixtures.SeedTenantFK(t, db, tenantID)
	orgID := uuid.NewString()
	siteID := uuid.NewString()
	require.NoError(t, db.Create(&models.Site{
		ID: siteID, TenantID: tenantID, OrgID: orgID, Name: "T2815", Type: transitSiteType, Status: "active",
	}).Error)
	localUserID := uuid.NewString()
	iamSub := uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: localUserID, IAMSub: iamSub, TenantID: tenantID, OrgID: orgID,
		Username: "t-" + uuid.NewString()[:8], Role: "site_member", Status: "pending",
	}).Error)
	require.NoError(t, db.Create(&models.SiteMember{
		ID: uuid.NewString(), TenantID: tenantID, SiteID: siteID, UserID: localUserID,
		Role: "site_member", Roles: []string{"site_member"},
	}).Error)

	mock := newRoleMock2815()
	mock.pending[iamSub] = true
	mock.setup(t)

	r := roleTestRouter2815(UpdateTransitSiteMemberRole, http.MethodPut, "/api/admin/transit-sites/:id/members/:user_id", tenantID)
	w := putJSON2815(t, r, "/api/admin/transit-sites/"+siteID+"/members/"+localUserID, `{"role":"site_admin"}`)
	require.Equal(t, http.StatusOK, w.Code, "pending 中转成员改角色不得失败：%s", w.Body.String())

	roles := deferredOf(t, w.Body.Bytes(), "deferred_roles") // 顶层
	require.Len(t, roles, 1)
	assert.Equal(t, localUserID, roles[0]["user_id"], "响应 user_id 仍是本地 id")
	assert.Equal(t, "site_admin", roles[0]["template_code"])
	assert.Equal(t, "pending_activation", roles[0]["reason"])

	mock.mu.Lock()
	updateRole, assigns := mock.updateRoleCalls, mock.assignCalls
	mock.mu.Unlock()
	assert.Equal(t, 0, updateRole, "pending 不得调用 update-role")
	assert.Equal(t, 0, assigns, "pending 不得调用 assign")
	assert.NotEqual(t, localUserID, iamSub)

	t.Logf("TRANSIT_HTTP=%d", w.Code)
	t.Logf("TRANSIT_DEFERRED=%d", len(roles))
	t.Logf("TRANSIT_ROLE_ERRORS=%d", countKey2815(t, w.Body.Bytes(), "role_errors"))
	t.Logf("TRANSIT_UPDATE_ROLE=%d", updateRole)
	t.Logf("TRANSIT_ASSIGN=%d", assigns)
	t.Logf("TRANSIT_IAM_SUB_USED=%d", boolToken2815(iamSub != localUserID))
}

// R4: active 路径回归 —— 三端点都不顺延，写调用保持（中转主体仍是 iam_sub）。
func TestUpdateMemberRole2815_ActivePathsUnchanged(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	tenantID := uuid.NewString()
	testfixtures.SeedTenantFK(t, db, tenantID)
	orgID := uuid.NewString()

	// 网点成员（active）
	siteID := uuid.NewString()
	require.NoError(t, db.Create(&models.Site{
		ID: siteID, TenantID: tenantID, OrgID: orgID, Name: "S2815A", Type: "normal", Status: "active",
	}).Error)
	siteLocal := uuid.NewString()
	siteSub := uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: siteLocal, IAMSub: siteSub, TenantID: tenantID, OrgID: orgID,
		Username: "sa-" + uuid.NewString()[:8], Role: "site_member", Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.SiteMember{
		ID: uuid.NewString(), TenantID: tenantID, SiteID: siteID, UserID: siteLocal,
		Role: "site_member", Roles: []string{"site_member"},
	}).Error)

	// 商户成员（active）
	merchantID := uuid.NewString()
	require.NoError(t, db.Create(&models.Merchant{
		ID: merchantID, TenantID: tenantID, OrgID: orgID, Name: "M2815A", Status: "active",
		AdminUID: uuid.NewString(),
	}).Error)
	merLocal := uuid.NewString()
	merSub := uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: merLocal, IAMSub: merSub, TenantID: tenantID, OrgID: orgID,
		Username: "ma-" + uuid.NewString()[:8], Role: "merchant_staff", Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.MerchantMember{
		ID: uuid.NewString(), TenantID: orgID, MerchantID: merchantID, UserID: merLocal,
		Role: "merchant_staff", Status: "active",
	}).Error)

	// 中转成员（active，本地 id != sub）
	transitID := uuid.NewString()
	require.NoError(t, db.Create(&models.Site{
		ID: transitID, TenantID: tenantID, OrgID: orgID, Name: "T2815A", Type: transitSiteType, Status: "active",
	}).Error)
	trLocal := uuid.NewString()
	trSub := uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: trLocal, IAMSub: trSub, TenantID: tenantID, OrgID: orgID,
		Username: "ta-" + uuid.NewString()[:8], Role: "site_member", Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.SiteMember{
		ID: uuid.NewString(), TenantID: tenantID, SiteID: transitID, UserID: trLocal,
		Role: "site_member", Roles: []string{"site_member"},
	}).Error)

	mock := newRoleMock2815()
	mock.setup(t)

	// 每个端点单独度量调用增量（避免累计计数掩盖某一路径未写 IAM）。
	counts := func() (int, int, string) {
		mock.mu.Lock()
		defer mock.mu.Unlock()
		return mock.assignCalls, mock.updateRoleCalls, mock.lastRoleSub
	}

	a0, u0, _ := counts()
	siteRouter := roleTestRouter2815(NewSiteMemberHandler().UpdateMemberRole, http.MethodPut, "/api/sites/:id/members/:uid", tenantID)
	w := putJSON2815(t, siteRouter, "/api/sites/"+siteID+"/members/"+siteLocal, `{"role":"site_member"}`)
	require.Equal(t, http.StatusOK, w.Code, "active 网点成员改角色应成功：%s", w.Body.String())
	siteDeferred := countKey2815(t, w.Body.Bytes(), "data", "deferred_roles")
	a1, u1, _ := counts()
	siteAssign, siteUpdate := a1-a0, u1-u0

	merchantRouter := roleTestRouter2815(NewMerchantMemberHandler().UpdateMemberRole, http.MethodPut, "/api/admin/merchants/:id/members/:uid", tenantID)
	w2 := putJSON2815(t, merchantRouter, "/api/admin/merchants/"+merchantID+"/members/"+merLocal, `{"role":"site_member"}`)
	require.Equal(t, http.StatusOK, w2.Code, "active 商户成员改角色应成功：%s", w2.Body.String())
	merDeferred := countKey2815(t, w2.Body.Bytes(), "data", "deferred_roles")
	a2, u2, _ := counts()
	merAssign, merUpdate := a2-a1, u2-u1

	transitRouter := roleTestRouter2815(UpdateTransitSiteMemberRole, http.MethodPut, "/api/admin/transit-sites/:id/members/:user_id", tenantID)
	w3 := putJSON2815(t, transitRouter, "/api/admin/transit-sites/"+transitID+"/members/"+trLocal, `{"role":"site_admin"}`)
	require.Equal(t, http.StatusOK, w3.Code, "active 中转成员改角色应成功：%s", w3.Body.String())
	trDeferred := countKey2815(t, w3.Body.Bytes(), "deferred_roles")
	a3, u3, lastSub := counts()
	trAssign, trUpdate := a3-a2, u3-u2

	assert.Equal(t, 0, siteDeferred, "active 不得顺延")
	assert.Equal(t, 0, merDeferred)
	assert.Equal(t, 0, trDeferred)
	assert.Equal(t, 1, siteAssign, "网点 active 分配一次模板")
	assert.Equal(t, 1, siteUpdate, "网点 active 一次 update-role（非 site_admin）")
	assert.Equal(t, 1, merAssign, "商户 active 分配一次模板")
	assert.Equal(t, 1, merUpdate, "商户 active 一次 update-role（非 merchant_admin）")
	assert.Equal(t, 1, trAssign, "中转 active 分配一次模板")
	assert.Equal(t, 1, trUpdate, "中转 active 一次 update-role")
	assert.Equal(t, trSub, lastSub, "中转 update-role 主体必须是 users.iam_sub")

	t.Logf("SITE_ACTIVE_DEFERRED=%d", siteDeferred)
	t.Logf("SITE_ACTIVE_ASSIGN=%d", siteAssign)
	t.Logf("MERCHANT_ACTIVE_DEFERRED=%d", merDeferred)
	t.Logf("MERCHANT_ACTIVE_ASSIGN=%d", merAssign)
	t.Logf("TRANSIT_ACTIVE_DEFERRED=%d", trDeferred)
	t.Logf("TRANSIT_ACTIVE_UPDATE_ROLE=%d", trUpdate)
	t.Logf("TRANSIT_ACTIVE_ASSIGN=%d", trAssign)
	t.Logf("TRANSIT_ACTIVE_SUB_USED=%d", boolToken2815(lastSub == trSub))
}

// countKey2815 读取嵌套键的数组长度（不存在 → 0）。
func countKey2815(t *testing.T, body []byte, path ...string) int {
	t.Helper()
	var root map[string]interface{}
	require.NoError(t, json.Unmarshal(body, &root))
	var cur interface{} = root
	for _, p := range path {
		m, ok := cur.(map[string]interface{})
		if !ok {
			return 0
		}
		cur = m[p]
	}
	if cur == nil {
		return 0
	}
	if list, ok := cur.([]interface{}); ok {
		return len(list)
	}
	return 0
}

func boolToken2815(v bool) int {
	if v {
		return 1
	}
	return 0
}
