package handlers

// #2788：网点/商户成员创建的密码模式与 pending 账号角色分配。
//
// R1 自动生成 + 邮箱 → 直接激活并一次性回显密码（旧实现被邮箱静默降级为邀请）；
// R2 子例 A 新用户邀请分支 / 子例 B 已存在的 pending 账号 → 角色模板分配顺延为
//    deferred_roles，不产生 role_errors，且不得再发无效的 assign 调用；
// 另含本地 users 缓存真值（username / status / force_password_change）。
//
// mock IAM 按 beaconiam 真实行为实现：pending 账号的 bind 只入队（响应正文含
// `queued`），无 active 关系的角色分配返回 404。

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

// iam2788 simulates beaconiam: pending users get their bind queued and their role
// assignment answered with 404 (no active org relation yet).
type iam2788 struct {
	mu          sync.Mutex
	lastCreate  map[string]interface{}
	pending     map[string]bool
	assignCalls int
	created     int
}

func (f *iam2788) isPending(userID string) bool {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.pending[userID]
}

func (f *iam2788) markPending(userID string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.pending[userID] = true
}

func setupMemberCreate2788(t *testing.T) (tenantID, siteID string, router *gin.Engine, db *gorm.DB, fake *iam2788) {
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
		Username: "op2788m", Role: "admin", Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.Site{
		ID: siteID, TenantID: tenantID, OrgID: tenantID, Name: "S2788", Status: "active",
	}).Error)

	fake = &iam2788{pending: map[string]bool{}}

	writeJSON := func(w http.ResponseWriter, v interface{}) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(v)
	}

	mux := http.NewServeMux()
	mux.HandleFunc("/api/v1/auth/token", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, map[string]interface{}{"access_token": "t2788", "expires_in": 7200, "token_type": "Bearer"})
	})
	mux.HandleFunc("/api/v1/users", func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodGet { // CreateOrGetUser 的冲突预检
			writeJSON(w, map[string]interface{}{"data": []interface{}{}})
			return
		}
		body := map[string]interface{}{}
		_ = json.NewDecoder(r.Body).Decode(&body)
		fake.mu.Lock()
		fake.lastCreate = body
		fake.created++
		userID := uuid.New().String()
		skip, _ := body["skip_activation"].(bool)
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
	// PUT /api/v1/organizations/{org}/users/{uid}/bind
	mux.HandleFunc("/api/v1/organizations/", func(w http.ResponseWriter, r *http.Request) {
		userID := ""
		parts := strings.Split(strings.Trim(r.URL.Path, "/"), "/")
		if len(parts) >= 6 && parts[4] == "users" {
			userID = parts[5]
		}
		if fake.isPending(userID) {
			// beaconiam: 关系未建，仅入队。
			writeJSON(w, map[string]interface{}{
				"success": true,
				"message": "user binding queued for pending user, will be applied after confirmation",
			})
			return
		}
		writeJSON(w, map[string]interface{}{"success": true, "message": "bound"})
	})
	// POST /api/v1/users/{uid}/roles
	mux.HandleFunc("/api/v1/users/", func(w http.ResponseWriter, r *http.Request) {
		parts := strings.Split(strings.Trim(r.URL.Path, "/"), "/")
		if len(parts) >= 5 && parts[4] == "roles" {
			userID := parts[2]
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
		if bytes.Contains([]byte(r.URL.Path), []byte("role-templates")) {
			writeJSON(w, []map[string]string{
				{"id": "tmpl-2788-site-member", "code": "site_member"},
			})
			return
		}
		writeJSON(w, map[string]interface{}{"id": "mock-ns-2788"})
	})
	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	t.Setenv("IAM_SECRET", testIAMSecret)

	h := NewSiteMemberHandler()
	router = gin.New()
	router.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(
			testutil.TestActor{TenantID: tenantID, OrgID: tenantID, UserID: operatorID, Role: "ADMIN"}.InjectContext(c.Request.Context()))
		c.Next()
	})
	router.POST("/sites/:id/members", h.AddMember)
	return tenantID, siteID, router, db, fake
}

func postMembers2788(t *testing.T, r *gin.Engine, siteID string, body map[string]interface{}) (int, map[string]interface{}) {
	t.Helper()
	b, err := json.Marshal(body)
	require.NoError(t, err)
	req := httptest.NewRequest("POST", "/sites/"+siteID+"/members", bytes.NewReader(b))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)

	var resp map[string]interface{}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), "body=%s", w.Body.String())
	return w.Code, resp
}

// R1: auto_generate + email ⇒ direct activation + one-time password.
func TestAddMember2788_AutoGenerateWithEmail(t *testing.T) {
	tenantID, siteID, router, db, fake := setupMemberCreate2788(t)

	code, resp := postMembers2788(t, router, siteID, map[string]interface{}{
		"new_users": []map[string]interface{}{
			{
				"username":              "u2788",
				"name":                  "成员2788",
				"email":                 "u2788@example.com",
				"phone":                 "13900002788",
				"auto_generate":         true,
				"force_password_change": true,
			},
		},
	})
	require.Equal(t, http.StatusCreated, code, "resp=%v", resp)
	require.EqualValues(t, 20100, resp["code"])

	data := resp["data"].(map[string]interface{})

	passwords, ok := data["initial_passwords"].([]interface{})
	require.True(t, ok, "auto_generate 必须回显一次性密码：%v", data)
	require.Len(t, passwords, 1)
	pw := passwords[0].(map[string]interface{})
	assert.Equal(t, "u2788", pw["identifier"], "identifier = 实际登录名")
	generated, _ := pw["password"].(string)
	assert.Len(t, generated, 12, "自动生成密码为 12 位")
	assert.NoError(t, validatePassword(generated))

	// IAM 请求：直接激活、无邀请回调、邮箱仅作通知通道。
	require.NotNil(t, fake.lastCreate, "应调用 IAM 创建用户")
	assert.Equal(t, generated, fake.lastCreate["password"])
	assert.Equal(t, true, fake.lastCreate["skip_activation"])
	_, hasCallback := fake.lastCreate["callback_url"]
	assert.False(t, hasCallback, "直接激活不得下发邀请回调")
	assert.Equal(t, true, fake.lastCreate["send_notification_email"])
	assert.Equal(t, true, fake.lastCreate["force_password_change"])

	added := data["directly_added"].([]interface{})
	require.Len(t, added, 1)
	userID := added[0].(map[string]interface{})["user_id"].(string)

	var u models.User
	require.NoError(t, db.Where("id = ? AND tenant_id = ?", userID, tenantID).First(&u).Error)
	assert.Equal(t, "active", u.Status, "直接激活的用户本地状态必须是 active")
	assert.Equal(t, "u2788", u.Username, "本地缓存必须写 username（查重/展示依赖）")
	assert.True(t, u.ForcePasswordChange, "本地缓存必须写 force_password_change")

	assert.NotContains(t, data, "role_errors", "直接激活不得产生角色分配失败")
	assert.Equal(t, 1, fake.assignCalls, "直接激活应正常分配一次角色模板")

	roleErrors := 0
	if v, ok := data["role_errors"].([]interface{}); ok {
		roleErrors = len(v)
	}
	t.Logf("AUTOGEN_PASSWORD_RETURNED=%d", len(passwords))
	t.Logf("AUTOGEN_PASSWORD_LEN=%d", len(generated))
	t.Logf("AUTOGEN_SKIP_ACTIVATION=%d", b2i(fake.lastCreate["skip_activation"] == true))
	t.Logf("AUTOGEN_NO_CALLBACK=%d", b2i(!hasCallback))
	t.Logf("AUTOGEN_NOTIFY_EMAIL=%d", b2i(fake.lastCreate["send_notification_email"] == true))
	t.Logf("AUTOGEN_LOCAL_STATUS=%s", u.Status)
	t.Logf("AUTOGEN_LOCAL_USERNAME=%d", b2i(u.Username == "u2788"))
	t.Logf("AUTOGEN_FORCE_CHANGE=%d", b2i(u.ForcePasswordChange))
	t.Logf("AUTOGEN_ROLE_ERRORS=%d", roleErrors)
}

// R2-A: invite branch (no password mode + email) ⇒ pending account, roles deferred.
func TestAddMember2788_LegacyInviteDefersRoles(t *testing.T) {
	tenantID, siteID, router, db, fake := setupMemberCreate2788(t)

	code, resp := postMembers2788(t, router, siteID, map[string]interface{}{
		"new_users": []map[string]interface{}{
			{"username": "u2788b", "name": "受邀2788", "email": "u2788b@example.com"},
		},
	})
	require.Equal(t, http.StatusCreated, code, "resp=%v", resp)
	require.EqualValues(t, 20100, resp["code"])

	data := resp["data"].(map[string]interface{})
	assert.NotContains(t, data, "initial_passwords", "邀请分支不得回显密码")

	roles, ok := data["deferred_roles"].([]interface{})
	require.True(t, ok, "pending 账号必须透出 deferred_roles：%v", data)
	require.Len(t, roles, 1)
	entry := roles[0].(map[string]interface{})
	assert.Equal(t, "pending_activation", entry["reason"])
	assert.Equal(t, "site_member", entry["template_code"])

	assert.NotContains(t, data, "role_errors", "pending 账号不得产生角色失败告警")
	assert.Equal(t, 0, fake.assignCalls, "pending 账号不得再发无效的 assign 调用")

	added := data["directly_added"].([]interface{})
	require.Len(t, added, 1)
	userID := added[0].(map[string]interface{})["user_id"].(string)
	var u models.User
	require.NoError(t, db.Where("id = ? AND tenant_id = ?", userID, tenantID).First(&u).Error)
	assert.Equal(t, "pending", u.Status, "邀请分支本地状态必须与 IAM 一致（pending）")
	assert.Equal(t, "u2788b", u.Username)

	t.Logf("CASE_A_DEFERRED=%d", len(roles))
	t.Logf("CASE_A_ASSIGN=%d", fake.assignCalls)
	t.Logf("CASE_A_ROLE_ERRORS=%d", countKey(data, "role_errors"))
	t.Logf("CASE_A_NO_PASSWORD=%d", b2i(!hasKey(data, "initial_passwords")))
	t.Logf("CASE_A_REASON=%s", entry["reason"])
	t.Logf("CASE_A_LOCAL_STATUS=%s", u.Status)
}

// R2-B: an existing pending user attached via user_ids also gets deferred roles.
func TestAddMember2788_ExistingPendingUserDefersRoles(t *testing.T) {
	tenantID, siteID, router, db, fake := setupMemberCreate2788(t)

	existingID := uuid.New().String()
	fake.markPending(existingID)
	require.NoError(t, db.Create(&models.User{
		ID: existingID, IAMSub: existingID, TenantID: tenantID, OrgID: tenantID,
		Username: "u2788c", Name: "已存在2788", Email: "u2788c@example.com",
		Role: "site_member", Status: "pending",
	}).Error)

	code, resp := postMembers2788(t, router, siteID, map[string]interface{}{
		"user_ids": []map[string]interface{}{
			{"user_id": existingID, "role": "site_member"},
		},
	})
	require.Equal(t, http.StatusCreated, code, "resp=%v", resp)
	require.EqualValues(t, 20100, resp["code"])

	data := resp["data"].(map[string]interface{})
	roles, ok := data["deferred_roles"].([]interface{})
	require.True(t, ok, "已有 pending 账号同样必须顺延：%v", data)
	require.Len(t, roles, 1)
	entry := roles[0].(map[string]interface{})
	assert.Equal(t, existingID, entry["user_id"])
	assert.Equal(t, "pending_activation", entry["reason"])

	assert.NotContains(t, data, "role_errors")
	assert.Equal(t, 0, fake.assignCalls, "pending 账号不得调用角色模板分配")

	local := models.User{}
	require.NoError(t, db.Where("id = ?", existingID).First(&local).Error)
	t.Logf("CASE_B_DEFERRED=%d", len(roles))
	t.Logf("CASE_B_ASSIGN=%d", fake.assignCalls)
	t.Logf("CASE_B_ROLE_ERRORS=%d", countKey(data, "role_errors"))
	t.Logf("CASE_B_REASON=%s", entry["reason"])
	t.Logf("CASE_B_LOCAL_STATUS=%s", local.Status)
}

// b2i / hasKey / countKey keep the token lines readable.
func b2i(v bool) int {
	if v {
		return 1
	}
	return 0
}

func hasKey(m map[string]interface{}, key string) bool {
	_, ok := m[key]
	return ok
}

func countKey(m map[string]interface{}, key string) int {
	if v, ok := m[key].([]interface{}); ok {
		return len(v)
	}
	return 0
}
