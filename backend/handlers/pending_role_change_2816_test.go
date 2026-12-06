package handlers

// #2816：人员管理改角色（PUT /api/users/:id）与角色设置（PUT /api/admin/users/:id/roles）
// 对 pending（未激活）账号的角色写入顺延。
//
// R1 人员编辑 pending → 200 + data.deferred_roles，IAM update-role / 模板调用 0，本地 users.role 已更新；
// R2 角色设置 pending → 200（非 500）+ data.deferred_roles，IAM update-role 0，本地 site_members.role 已更新；
// R3 active 路径回归：不顺延、roleCalls 保持；active + IAM 500 仍 fail-fast 500；
// R4 不可判定（IAM 用户详情 500）→ 沿用既有路径：人员编辑 200 + role_errors，角色设置 500，两者均无 deferred_roles。

import (
	"bytes"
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
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"
)

type roleStatus2816 int

const (
	statusPending2816 roleStatus2816 = iota
	statusActive2816
	statusUnknown2816
)

type iamRoleMock2816 struct {
	mu sync.Mutex

	statuses   map[string]roleStatus2816 // iam_sub → 状态
	roleStatus int                       // PUT .../role 的 HTTP 状态（0=200）

	roleCalls    int
	tmplCalls    int
	lastRoleSub  string
	lastTemplate string
}

func (m *iamRoleMock2816) statusOf(sub string) roleStatus2816 {
	m.mu.Lock()
	defer m.mu.Unlock()
	if s, ok := m.statuses[sub]; ok {
		return s
	}
	return statusActive2816
}

func (m *iamRoleMock2816) setup(t *testing.T) {
	t.Helper()
	writeJSON := func(w http.ResponseWriter, v interface{}) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(v)
	}
	mux := http.NewServeMux()
	mux.HandleFunc("/api/v1/auth/token", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, map[string]interface{}{"access_token": "svc-2816", "expires_in": 3600})
	})
	// GET /api/v1/users/{id}（IAM 用户详情 = status 真值）；POST /api/v1/users/{id}/roles（模板分配）
	mux.HandleFunc("/api/v1/users/", func(w http.ResponseWriter, r *http.Request) {
		parts := strings.Split(strings.Trim(r.URL.Path, "/"), "/") // [api v1 users <id> ...]
		if len(parts) < 4 {
			writeJSON(w, map[string]interface{}{"code": 20000})
			return
		}
		sub := parts[3]
		if r.Method == http.MethodPost && len(parts) >= 5 && parts[4] == "roles" {
			m.mu.Lock()
			m.tmplCalls++
			m.lastTemplate = sub
			m.mu.Unlock()
			writeJSON(w, map[string]interface{}{"code": 20000})
			return
		}
		switch m.statusOf(sub) {
		case statusUnknown2816:
			w.WriteHeader(http.StatusInternalServerError)
			writeJSON(w, map[string]interface{}{"error": "iam unavailable"})
		case statusPending2816:
			writeJSON(w, map[string]interface{}{"data": map[string]interface{}{"id": sub, "status": "pending"}})
		default:
			writeJSON(w, map[string]interface{}{"data": map[string]interface{}{"id": sub, "status": "active"}})
		}
	})
	mux.HandleFunc("/api/v1/organizations/", func(w http.ResponseWriter, r *http.Request) {
		parts := strings.Split(strings.Trim(r.URL.Path, "/"), "/") // [api v1 organizations <org> users <sub> role]
		sub := ""
		if len(parts) >= 6 && parts[4] == "users" {
			sub = parts[5]
		}
		if r.Method == http.MethodPut && len(parts) >= 7 && parts[6] == "role" {
			m.mu.Lock()
			m.roleCalls++
			m.lastRoleSub = sub
			status := m.roleStatus
			m.mu.Unlock()
			if status != 0 && status != http.StatusOK {
				w.WriteHeader(status)
				writeJSON(w, map[string]string{"error": "role endpoint unavailable"})
				return
			}
			// beaconiam 真实行为：pending 账号没有 active 关系 → 角色写入 404。
			if m.statusOf(sub) == statusPending2816 {
				w.WriteHeader(http.StatusNotFound)
				writeJSON(w, map[string]string{"error": "user not found in organization"})
				return
			}
			writeJSON(w, map[string]interface{}{"code": 20000})
			return
		}
		writeJSON(w, map[string]interface{}{"code": 20000})
	})
	mux.HandleFunc("/api/v1/namespaces/", func(w http.ResponseWriter, r *http.Request) {
		if strings.HasSuffix(r.URL.Path, "/role-templates") {
			writeJSON(w, []map[string]string{
				{"id": "tmpl-site_member", "code": "site_member"},
				{"id": "tmpl-repair_technician", "code": "repair_technician"},
			})
			return
		}
		writeJSON(w, map[string]interface{}{"id": "ns-2816"})
	})
	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	t.Setenv("IAM_SECRET", testIAMSecret)
	t.Setenv("IAM_NAMESPACE", "test-ns")
}

func newRoleMock2816() *iamRoleMock2816 {
	return &iamRoleMock2816{statuses: map[string]roleStatus2816{}}
}

// seedUser2816 建 tenant + site + site_members + users（本地 id ≠ iam_sub）。
func seedUser2816(t *testing.T, st roleStatus2816) (tenantID, siteID, localUserID, iamSub string) {
	t.Helper()
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	tenantID = uuid.NewString()
	testfixtures.SeedTenantFK(t, db, tenantID)
	siteID = uuid.NewString()
	orgID := uuid.NewString()
	require.NoError(t, db.Create(&models.Site{
		ID: siteID, TenantID: tenantID, OrgID: orgID, Name: "S2816", Type: "normal", Status: "active",
	}).Error)
	localUserID = uuid.NewString()
	iamSub = uuid.NewString()
	status := "active"
	if st == statusPending2816 {
		status = "pending"
	}
	require.NoError(t, db.Create(&models.User{
		ID: localUserID, IAMSub: iamSub, TenantID: tenantID, OrgID: orgID,
		Username: "u-" + uuid.NewString()[:8], Name: "U2816", Role: "site_member", Status: status,
	}).Error)
	require.NoError(t, db.Create(&models.SiteMember{
		ID: uuid.NewString(), TenantID: tenantID, SiteID: siteID, UserID: localUserID,
		Role: "site_member", Roles: []string{"site_member"},
	}).Error)
	return tenantID, siteID, localUserID, iamSub
}

func putRole2816(t *testing.T, r *gin.Engine, path, body string) *httptest.ResponseRecorder {
	t.Helper()
	req := httptest.NewRequest(http.MethodPut, path, bytes.NewBufferString(body))
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Authorization", "Bearer tok-2816")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w
}

func deferredList2816(t *testing.T, body []byte, path ...string) []interface{} {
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
	return list
}

func countArr2816(t *testing.T, body []byte, path ...string) int {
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
		if cur == nil {
			return 0
		}
	}
	if list, ok := cur.([]interface{}); ok {
		return len(list)
	}
	return 0
}

func setRoleRouter2816(t *testing.T, tenantID string) *gin.Engine {
	t.Helper()
	r := gin.New()
	r.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(
			testutil.TestActor{TenantID: tenantID, OrgID: tenantID, UserID: uuid.NewString(), Role: "ADMIN"}.InjectContext(c.Request.Context()))
		c.Next()
	})
	h := NewPermissionManageHandler(database.GetDB(), services.NewIAMClient(), nil)
	r.PUT("/admin/users/:id/roles", h.SetUserRole)
	return r
}

// R1: 人员编辑改角色 — pending 顺延。
func TestUpdateUserPendingDefersRole2816(t *testing.T) {
	gin.SetMode(gin.TestMode)
	tenantID, _, localID, iamSub := seedUser2816(t, statusPending2816)
	mock := newRoleMock2816()
	mock.statuses[iamSub] = statusPending2816
	mock.setup(t)

	r := roleRouter2375(tenantID, uuid.NewString(), "ADMIN", func(r *gin.Engine, h *UserStaffHandler) {
		r.PUT("/users/:id", h.UpdateUser)
	})
	// #2849 D4：网点归属账号改派技师被拒绝（400 + 40002），且不触达 IAM。
	wTech := putRole2816(t, r, "/users/"+localID, `{"role":"repair_technician"}`)
	require.Equal(t, http.StatusBadRequest, wTech.Code, "网点域技师必须 400：%s", wTech.Body.String())
	require.Contains(t, wTech.Body.String(), `"code":40002`)
	mock.mu.Lock()
	roleCallsAfterTech := mock.roleCalls
	mock.mu.Unlock()
	require.Equal(t, 0, roleCallsAfterTech, "拒绝路径不得调用 IAM update-role")

	w := putRole2816(t, r, "/users/"+localID, `{"role":"site_admin"}`)
	require.Equal(t, http.StatusOK, w.Code, "pending 改角色不得失败：%s", w.Body.String())

	deferred := deferredList2816(t, w.Body.Bytes(), "data", "deferred_roles")
	mock.mu.Lock()
	roleCalls, tmplCalls := mock.roleCalls, mock.tmplCalls
	mock.mu.Unlock()
	var got models.User
	require.NoError(t, database.GetDB().Where("id = ?", localID).First(&got).Error)
	localRoleMatch := 0
	if got.Role == "site_admin" {
		localRoleMatch = 1
	}
	reason := ""
	if len(deferred) > 0 {
		if e, ok := deferred[0].(map[string]interface{}); ok {
			reason, _ = e["reason"].(string)
			if uid, _ := e["user_id"].(string); uid != localID {
				localRoleMatch = 0
			}
			if tc, _ := e["template_code"].(string); tc != "site_admin" {
				localRoleMatch = 0
			}
		}
	}

	// 观测值先落 token 再断言：base 树（红样）在同一用例失败时仍要产出机器可判定 token。
	t.Logf("USER_EDIT_HTTP=%d", w.Code)
	t.Logf("USER_EDIT_DEFERRED=%d", len(deferred))
	t.Logf("USER_EDIT_REASON=%s", reason)
	t.Logf("USER_EDIT_ROLE_ERRORS=%d", countArr2816(t, w.Body.Bytes(), "data", "role_errors"))
	t.Logf("USER_EDIT_ROLE_CALLS=%d", roleCalls)
	t.Logf("USER_EDIT_TMPL_CALLS=%d", tmplCalls)
	t.Logf("USER_EDIT_LOCAL_ROLE=%d", localRoleMatch)

	require.Len(t, deferred, 1)
	assert.Equal(t, "pending_activation", reason)
	assert.Equal(t, 0, roleCalls, "pending 不得调用 update-role")
	assert.Equal(t, 0, tmplCalls, "pending 不得调用模板分配")
	assert.Equal(t, 1, localRoleMatch, "本地 users.role 必须更新为新角色且 deferred.user_id 为本地 id")
}

// R2: 角色设置 — pending 顺延（不再 500）。
func TestSetUserRolePendingDefers2816(t *testing.T) {
	gin.SetMode(gin.TestMode)
	tenantID, _, localID, iamSub := seedUser2816(t, statusPending2816)
	mock := newRoleMock2816()
	mock.statuses[iamSub] = statusPending2816
	mock.setup(t)

	r := setRoleRouter2816(t, tenantID)
	w := putRole2816(t, r, "/admin/users/"+localID+"/roles", `{"role_code":"repair_technician"}`)
	require.Equal(t, http.StatusOK, w.Code, "pending 角色设置不得 500：%s", w.Body.String())

	deferred := deferredList2816(t, w.Body.Bytes(), "data", "deferred_roles")
	mock.mu.Lock()
	roleCalls := mock.roleCalls
	mock.mu.Unlock()

	var m models.SiteMember
	require.NoError(t, database.GetDB().Where("user_id = ?", localID).First(&m).Error)
	localMatch := 0
	if m.Role == "repair_technician" {
		localMatch = 1
	}

	t.Logf("SETROLE_HTTP=%d", w.Code)
	t.Logf("SETROLE_DEFERRED=%d", len(deferred))
	t.Logf("SETROLE_ROLE_CALLS=%d", roleCalls)
	t.Logf("SETROLE_LOCAL_ROLE=%d", localMatch)

	require.Len(t, deferred, 1)
	assert.Equal(t, 0, roleCalls, "pending 不得调用 update-role")
	assert.Equal(t, 1, localMatch, "本地 site_members.role 必须更新")
}

// R3: active 路径回归 —— 不顺延、roleCalls 保持；active + IAM 500 仍 fail-fast。
func TestPendingRoleActivePaths2816(t *testing.T) {
	gin.SetMode(gin.TestMode)
	tenantID, _, localID, iamSub := seedUser2816(t, statusActive2816)
	mock := newRoleMock2816()
	mock.statuses[iamSub] = statusActive2816
	mock.setup(t)

	counts := func() (int, int) {
		mock.mu.Lock()
		defer mock.mu.Unlock()
		return mock.roleCalls, mock.tmplCalls
	}

	// ① 人员编辑（active）
	a0, _ := counts()
	r := roleRouter2375(tenantID, uuid.NewString(), "ADMIN", func(r *gin.Engine, h *UserStaffHandler) {
		r.PUT("/users/:id", h.UpdateUser)
	})
	w := putRole2816(t, r, "/users/"+localID, `{"role":"site_admin"}`)
	require.Equal(t, http.StatusOK, w.Code, "active 改角色应成功：%s", w.Body.String())
	editDeferred := countArr2816(t, w.Body.Bytes(), "data", "deferred_roles")
	editRoleErrors := countArr2816(t, w.Body.Bytes(), "data", "role_errors")
	a1, _ := counts()
	editRoleCalls := a1 - a0

	// ② 角色设置（active）→ roleCalls 保持
	b0, _ := counts()
	setR := setRoleRouter2816(t, tenantID)
	w2 := putRole2816(t, setR, "/admin/users/"+localID+"/roles", `{"role_code":"site_member"}`)
	require.Equal(t, http.StatusOK, w2.Code, "active 角色设置应成功：%s", w2.Body.String())
	b1, _ := counts()
	setRoleCalls := b1 - b0

	// ③ active + IAM 500 → 仍 fail-fast 500（角色设置）
	mock.mu.Lock()
	mock.roleStatus = http.StatusInternalServerError
	mock.mu.Unlock()
	failR := setRoleRouter2816(t, tenantID)
	w3 := putRole2816(t, failR, "/admin/users/"+localID+"/roles", `{"role_code":"site_member"}`)

	t.Logf("ACTIVE_USER_EDIT_DEFERRED=%d", editDeferred)
	t.Logf("ACTIVE_USER_EDIT_ROLE_CALLS=%d", editRoleCalls)
	t.Logf("ACTIVE_USER_EDIT_ROLE_ERRORS=%d", editRoleErrors)
	t.Logf("ACTIVE_SETROLE_ROLE_CALLS=%d", setRoleCalls)
	t.Logf("ACTIVE_SETROLE_FAILFAST_HTTP=%d", w3.Code)

	assert.Equal(t, 0, editDeferred, "active 不得顺延")
	assert.Equal(t, 1, editRoleCalls, "active 人员编辑一次 update-role")
	assert.Equal(t, 0, editRoleErrors, "active 成功路径无 role_errors")
	assert.Equal(t, 1, setRoleCalls, "active 角色设置一次 update-role")
	assert.Equal(t, http.StatusInternalServerError, w3.Code, "IAM 500 仍 fail-fast")
}

// R4: 不可判定（IAM 详情 500）→ 沿用既有路径，不顺延、不改错误码。
func TestPendingRoleUnknownStatus2816(t *testing.T) {
	gin.SetMode(gin.TestMode)
	tenantID, _, localID, iamSub := seedUser2816(t, statusActive2816)
	mock := newRoleMock2816()
	mock.statuses[iamSub] = statusUnknown2816
	mock.roleStatus = http.StatusNotFound // 既有写路径仍 404（成员/关系未建）
	mock.setup(t)

	r := roleRouter2375(tenantID, uuid.NewString(), "ADMIN", func(r *gin.Engine, h *UserStaffHandler) {
		r.PUT("/users/:id", h.UpdateUser)
	})
	w := putRole2816(t, r, "/users/"+localID, `{"role":"site_admin"}`)

	setR := setRoleRouter2816(t, tenantID)
	w2 := putRole2816(t, setR, "/admin/users/"+localID+"/roles", `{"role_code":"site_member"}`)

	t.Logf("UNKNOWN_USER_EDIT_HTTP=%d", w.Code)
	t.Logf("UNKNOWN_USER_EDIT_ROLE_ERRORS=%d", countArr2816(t, w.Body.Bytes(), "data", "role_errors"))
	t.Logf("UNKNOWN_USER_EDIT_DEFERRED=%d", countArr2816(t, w.Body.Bytes(), "data", "deferred_roles"))
	t.Logf("UNKNOWN_SETROLE_HTTP=%d", w2.Code)
	t.Logf("UNKNOWN_SETROLE_DEFERRED=%d", countArr2816(t, w2.Body.Bytes(), "data", "deferred_roles"))

	assert.Equal(t, http.StatusOK, w.Code, "不可判定时人员编辑仍 200（既有契约）：%s", w.Body.String())
	assert.GreaterOrEqual(t, countArr2816(t, w.Body.Bytes(), "data", "role_errors"), 1, "不可判定沿用既有 role_errors 路径")
	assert.Equal(t, 0, countArr2816(t, w.Body.Bytes(), "data", "deferred_roles"), "不可判定不得顺延")
	assert.Equal(t, http.StatusInternalServerError, w2.Code, "不可判定时角色设置仍 fail-fast 500")
	assert.Equal(t, 0, countArr2816(t, w2.Body.Bytes(), "data", "deferred_roles"))
}
