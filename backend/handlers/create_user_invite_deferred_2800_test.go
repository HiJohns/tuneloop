package handlers

// #2800：单用户创建 POST /api/users 的邀请分支（pending 账号）角色分配顺延。
//
// R1 邀请模式（无 password / 无 auto_generate + email）→ IAM 建出 pending 账号，bind 只入队
//    （响应正文含 `queued`）→ 角色模板分配**顺延**：透出 deferred_roles、不产生 role_errors、
//    不再发无效的 assign 调用，本地 users.status 取 IAM 真值 pending；
// R2 负例对照：直接激活模式（auto_generate）→ bind 非 queued → 照常分配一次角色模板，
//    不误触发门闩。
//
// mock IAM 按 beaconiam 真实行为实现：pending 账号的 bind 只入队（`queued`），
// 无 active 关系的角色分配返回 404 `user not found in organization`。

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
)

// iam2800 simulates beaconiam for the single-user creation path: a pending user's
// bind is only queued and its role-template assignment answers 404.
type iam2800 struct {
	mu          sync.Mutex
	pending     map[string]bool
	assignCalls int
	bindCalls   int
	lastCreate  map[string]interface{}
	lastUserID  string
}

func (f *iam2800) isPending(userID string) bool {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.pending[userID]
}

func setupCreateUser2800(t *testing.T) (tenantID, siteID string, router *gin.Engine, db *gorm.DB, fake *iam2800) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db = testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)

	tenantID = uuid.New().String()
	operatorID := uuid.New().String()
	testfixtures.SeedTenantFK(t, db, tenantID)
	siteID = uuid.New().String()
	require.NoError(t, db.Create(&models.User{
		ID: operatorID, IAMSub: operatorID, TenantID: tenantID, OrgID: tenantID,
		Username: "op2800", Role: "admin", Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.Site{
		ID: siteID, TenantID: tenantID, OrgID: tenantID, Name: "S2800", Status: "active",
	}).Error)

	fake = &iam2800{pending: map[string]bool{}}

	writeJSON := func(w http.ResponseWriter, v interface{}) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(v)
	}

	mux := http.NewServeMux()
	mux.HandleFunc("/api/v1/auth/token", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, map[string]interface{}{"access_token": "t2800", "expires_in": 7200, "token_type": "Bearer"})
	})
	mux.HandleFunc("/api/v1/users", func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodGet {
			writeJSON(w, map[string]interface{}{"data": []interface{}{}})
			return
		}
		body := map[string]interface{}{}
		_ = json.NewDecoder(r.Body).Decode(&body)
		userID := uuid.New().String()
		skip, _ := body["skip_activation"].(bool)
		fake.mu.Lock()
		fake.lastCreate = body
		fake.lastUserID = userID
		if !skip {
			fake.pending[userID] = true
		}
		fake.mu.Unlock()
		status := "active"
		if !skip {
			status = "pending"
		}
		writeJSON(w, map[string]interface{}{"user_id": userID, "status": status})
	})
	// PUT /api/v1/organizations/{org}/users/{uid}/bind (+ GET org used by the platform guard)
	mux.HandleFunc("/api/v1/organizations/", func(w http.ResponseWriter, r *http.Request) {
		parts := strings.Split(strings.Trim(r.URL.Path, "/"), "/")
		if r.Method == http.MethodPut && len(parts) >= 6 && parts[4] == "users" {
			userID := parts[5]
			fake.mu.Lock()
			fake.bindCalls++
			fake.mu.Unlock()
			if fake.isPending(userID) {
				// beaconiam: 关系未建，仅入队。
				writeJSON(w, map[string]interface{}{
					"success": true,
					"message": "user binding queued for pending user, will be applied after confirmation",
				})
				return
			}
			writeJSON(w, map[string]interface{}{"success": true, "message": "bound"})
			return
		}
		// GetOrganization（isPlatformOrg2247 预检）：无 id → 视为解析失败，非平台 org。
		writeJSON(w, map[string]interface{}{"data": map[string]interface{}{}})
	})
	// POST /api/v1/users/{uid}/roles
	mux.HandleFunc("/api/v1/users/", func(w http.ResponseWriter, r *http.Request) {
		parts := strings.Split(strings.Trim(r.URL.Path, "/"), "/")
		if len(parts) >= 5 && parts[4] == "roles" {
			// /api/v1/users/<uid>/roles → indexes: [api v1 users <uid> roles]
			userID := parts[3]
			fake.mu.Lock()
			fake.assignCalls++
			fake.mu.Unlock()
			if fake.isPending(userID) {
				w.WriteHeader(http.StatusNotFound)
				writeJSON(w, map[string]interface{}{"error": "user not found in organization"})
				return
			}
			writeJSON(w, map[string]interface{}{"success": true})
			return
		}
		writeJSON(w, map[string]interface{}{"success": true})
	})
	mux.HandleFunc("/api/v1/namespaces/", func(w http.ResponseWriter, r *http.Request) {
		if strings.Contains(r.URL.Path, "role-templates") {
			writeJSON(w, []map[string]string{
				{"id": "tmpl-2800-site-member", "code": "site_member"},
			})
			return
		}
		writeJSON(w, map[string]interface{}{"id": "mock-ns-2800"})
	})
	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	t.Setenv("IAM_SECRET", testIAMSecret)

	h := &UserStaffHandler{}
	router = gin.New()
	router.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(
			testutil.TestActor{TenantID: tenantID, OrgID: tenantID, UserID: operatorID, Role: "ADMIN"}.InjectContext(c.Request.Context()))
		c.Next()
	})
	router.POST("/users", h.CreateUser)
	return tenantID, siteID, router, db, fake
}

func postCreateUser2800(t *testing.T, r *gin.Engine, body map[string]interface{}) (int, map[string]interface{}) {
	t.Helper()
	raw, err := json.Marshal(body)
	require.NoError(t, err)
	req := httptest.NewRequest(http.MethodPost, "/users", bytes.NewReader(raw))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)

	var resp map[string]interface{}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), "body=%s", w.Body.String())
	return w.Code, resp
}

// R1: invite branch (no password mode + email) ⇒ pending account, roles deferred.
func TestCreateUser2800_InviteDefersRoles(t *testing.T) {
	tenantID, siteID, router, db, fake := setupCreateUser2800(t)

	code, resp := postCreateUser2800(t, router, map[string]interface{}{
		"username": "u2800invite",
		"name":     "受邀2800",
		"email":    "u2800@example.com",
		"phone":    "13900002800",
		"role":     "site_member",
		"site_id":  siteID,
	})
	require.Equal(t, http.StatusOK, code, "resp=%v", resp)
	require.EqualValues(t, 20000, resp["code"])

	data, ok := resp["data"].(map[string]interface{})
	require.True(t, ok, "resp=%v", resp)

	// Observed values are logged **before** the assertions so the red-green run on the
	// pre-fix tree still emits machine-readable tokens (the case must be red there).
	localID, _ := data["id"].(string)
	fake.mu.Lock()
	iamSub := fake.lastUserID
	fake.mu.Unlock()

	roles, _ := data["deferred_roles"].([]interface{})
	reason, templateCode, userIDField := "", "", ""
	if len(roles) > 0 {
		if entry, ok := roles[0].(map[string]interface{}); ok {
			reason, _ = entry["reason"].(string)
			templateCode, _ = entry["template_code"].(string)
			userIDField, _ = entry["user_id"].(string)
		}
	}
	matches := 0
	if userIDField != "" && userIDField == localID {
		matches = 1
	}
	localStatus := ""
	var u models.User
	if err := db.Where("id = ? AND tenant_id = ?", localID, tenantID).First(&u).Error; err == nil {
		localStatus = u.Status
	}

	t.Logf("CASE_INVITE_DEFERRED=%d", len(roles))
	t.Logf("CASE_INVITE_REASON=%s", reason)
	t.Logf("CASE_INVITE_TEMPLATE=%s", templateCode)
	t.Logf("CASE_INVITE_USER_ID_MATCH=%d", matches)
	t.Logf("CASE_INVITE_ASSIGN=%d", fake.assignCalls)
	t.Logf("CASE_INVITE_ROLE_ERRORS=%d", countKey(data, "role_errors"))
	t.Logf("CASE_INVITE_LOCAL_STATUS=%s", localStatus)

	require.Len(t, roles, 1, "pending 账号必须透出 deferred_roles：%v", data)
	require.NotEmpty(t, localID)
	assert.Equal(t, "pending_activation", reason)
	assert.Equal(t, "site_member", templateCode)
	assert.Equal(t, localID, userIDField, "deferred_roles.user_id 必须是本地 users.id")
	require.NotEmpty(t, iamSub)
	assert.NotEqual(t, iamSub, userIDField, "不得填 IAM sub")

	assert.NotContains(t, data, "role_errors", "pending 账号不得产生角色失败告警")
	assert.Equal(t, 0, fake.assignCalls, "pending 账号不得再发无效的 assign 调用")

	require.NoError(t, db.Where("id = ? AND tenant_id = ?", localID, tenantID).First(&u).Error)
	assert.Equal(t, "pending", u.Status, "邀请分支本地状态必须与 IAM 一致（pending）")
	assert.Equal(t, iamSub, u.IAMSub)
}

// R2: direct activation branch still assigns exactly one template (gate must not over-trigger).
func TestCreateUser2800_DirectActivationAssigns(t *testing.T) {
	tenantID, siteID, router, db, fake := setupCreateUser2800(t)

	code, resp := postCreateUser2800(t, router, map[string]interface{}{
		"username":      "u2800active",
		"name":          "直激活2800",
		"email":         "u2800active@example.com",
		"phone":         "13900002801",
		"role":          "site_member",
		"site_id":       siteID,
		"auto_generate": true,
	})
	require.Equal(t, http.StatusOK, code, "resp=%v", resp)
	require.EqualValues(t, 20000, resp["code"])

	data, ok := resp["data"].(map[string]interface{})
	require.True(t, ok, "resp=%v", resp)

	assert.NotContains(t, data, "deferred_roles", "直接激活不得顺延角色分配")
	assert.NotContains(t, data, "role_errors", "直接激活不得产生角色失败告警")
	assert.Equal(t, 1, fake.assignCalls, "直接激活应正常分配一次角色模板")

	localID, _ := data["id"].(string)
	require.NotEmpty(t, localID)
	var u models.User
	require.NoError(t, db.Where("id = ? AND tenant_id = ?", localID, tenantID).First(&u).Error)
	assert.Equal(t, "active", u.Status)

	t.Logf("CASE_ACTIVE_ASSIGN=%d", fake.assignCalls)
	t.Logf("CASE_ACTIVE_DEFERRED=%d", countKey(data, "deferred_roles"))
	t.Logf("CASE_ACTIVE_ROLE_ERRORS=%d", countKey(data, "role_errors"))
	t.Logf("CASE_ACTIVE_LOCAL_STATUS=%s", u.Status)
}
