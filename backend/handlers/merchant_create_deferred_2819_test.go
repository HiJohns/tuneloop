package handlers

// #2819：商户创建 POST /api/merchants 邀请分支（pending 管理员）的角色分配顺延。
//
// R1 邀请分支（SkipActivation=false，管理员经 CreateOrGetUser 无密码建为 pending）
//    → IAM bind 只入队（`queued`）→ 角色模板分配**顺延**：透出 deferred_roles、
//    不产生 role_errors、不发无效 assign，本地 users.status 取 IAM 真值 pending。
//    两个用例分别钉死 deferred_roles.user_id 的三段解析：
//      · 本地有镜像行（id=L、iam_sub=U）⇒ user_id = L（本地 users.id 优先）
//      · 本地无镜像行（邀请刚建号）⇒ user_id = U（回退 IAM 用户 id）
// R2 负例对照：SkipActivation=true（bind 非 queued、建号 active）⇒ 照常分配一次模板，
//    门闩不得过度触发。
//
// mock IAM 按 beaconiam 真实行为实现：pending 账号的 bind 只入队（`queued`），
// 无 active 关系的角色分配回答 404 `user not found in organization`。

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"
)

// iam2819 simulates beaconiam for the merchant-creation path: the created admin
// user's status decides whether the bind is queued, and a pending user's
// role-template assignment answers 404.
type iam2819 struct {
	mu          sync.Mutex
	userID      string
	status      string
	queued      bool
	assignCalls int
	bindCalls   int
	lastCreate  map[string]interface{}
}

func setupCreateMerchant2819(t *testing.T) (tenantID string, router *gin.Engine, db *gorm.DB, fake *iam2819) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	db = testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)

	tenantID = uuid.New().String()
	operatorID := uuid.New().String()
	require.NoError(t, db.Create(&models.User{
		ID: operatorID, IAMSub: operatorID, TenantID: tenantID, OrgID: tenantID,
		Username: "op2819", Role: "admin", Status: "active",
	}).Error)

	fake = &iam2819{userID: uuid.New().String(), status: "pending", queued: true}

	writeJSON := func(w http.ResponseWriter, v interface{}) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(v)
	}

	mux := http.NewServeMux()
	mux.HandleFunc("/api/v1/auth/token", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, map[string]interface{}{"access_token": "t2819", "expires_in": 7200, "token_type": "Bearer"})
	})
	// GET /api/v1/users（CreateOrGetUser 冲突预检）/ POST /api/v1/users（建号）
	mux.HandleFunc("/api/v1/users", func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodGet {
			writeJSON(w, map[string]interface{}{"data": []interface{}{}})
			return
		}
		body := map[string]interface{}{}
		_ = json.NewDecoder(r.Body).Decode(&body)
		fake.mu.Lock()
		fake.lastCreate = body
		userID, status := fake.userID, fake.status
		fake.mu.Unlock()
		w.WriteHeader(http.StatusCreated)
		writeJSON(w, map[string]interface{}{"user_id": userID, "status": status})
	})
	// POST /api/v1/users/{uid}/roles → 角色模板分配
	mux.HandleFunc("/api/v1/users/", func(w http.ResponseWriter, r *http.Request) {
		parts := strings.Split(strings.Trim(r.URL.Path, "/"), "/")
		if len(parts) >= 5 && parts[4] == "roles" {
			userID := parts[3]
			fake.mu.Lock()
			fake.assignCalls++
			queued := fake.queued
			ownID := fake.userID
			fake.mu.Unlock()
			if queued && userID == ownID {
				w.WriteHeader(http.StatusNotFound)
				writeJSON(w, map[string]interface{}{"error": "user not found in organization"})
				return
			}
			writeJSON(w, map[string]interface{}{"success": true})
			return
		}
		writeJSON(w, map[string]interface{}{"success": true})
	})
	// PUT /api/v1/organizations/{org}/users/{uid}/bind
	mux.HandleFunc("/api/v1/organizations/", func(w http.ResponseWriter, r *http.Request) {
		parts := strings.Split(strings.Trim(r.URL.Path, "/"), "/")
		if r.Method == http.MethodPut && len(parts) >= 6 && parts[4] == "users" {
			fake.mu.Lock()
			fake.bindCalls++
			queued := fake.queued
			fake.mu.Unlock()
			if queued {
				// beaconiam: pending 账号的关系未建，仅入队。
				writeJSON(w, map[string]interface{}{
					"success": true,
					"message": "user binding queued for pending user, will be applied after confirmation",
				})
				return
			}
			writeJSON(w, map[string]interface{}{"success": true, "message": "bound"})
			return
		}
		writeJSON(w, map[string]interface{}{"code": 20000, "message": "success"})
	})
	mux.HandleFunc("/api/v1/namespaces/", func(w http.ResponseWriter, r *http.Request) {
		switch {
		case strings.Contains(r.URL.Path, "role-templates"):
			if r.Method == http.MethodGet {
				writeJSON(w, []map[string]string{{"id": "tmpl-2819-merchant-admin", "code": "merchant_admin"}})
				return
			}
			writeJSON(w, map[string]interface{}{"code": 20000, "message": "success"})
		case r.Method == http.MethodPost && strings.HasSuffix(r.URL.Path, "/organizations"):
			w.WriteHeader(http.StatusCreated)
			writeJSON(w, map[string]interface{}{"data": map[string]interface{}{
				"org_id":   uuid.New().String(),
				"admin_id": uuid.New().String(),
			}})
		default:
			writeJSON(w, map[string]interface{}{"id": "mock-ns-2819"})
		}
	})
	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	t.Setenv("IAM_SECRET", testIAMSecret)

	router = gin.New()
	router.Use(func(c *gin.Context) {
		ctx := c.Request.Context()
		ctx = testutil.TestActor{TenantID: tenantID, OrgID: tenantID, UserID: operatorID, Role: "ADMIN"}.InjectContext(ctx)
		ctx = context.WithValue(ctx, middleware.ContextKeyNamespaceID, "ns-2819")
		c.Request = c.Request.WithContext(ctx)
		c.Set("tenant_id", tenantID)
		c.Set("user_id", operatorID)
		c.Next()
	})
	router.POST("/api/merchants", NewMerchantHandler().CreateMerchant)
	return tenantID, router, db, fake
}

func postCreateMerchant2819(t *testing.T, r *gin.Engine, body map[string]interface{}) (int, map[string]interface{}) {
	t.Helper()
	raw, err := json.Marshal(body)
	require.NoError(t, err)
	req := httptest.NewRequest(http.MethodPost, "/api/merchants", bytes.NewReader(raw))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)

	var resp map[string]interface{}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), "body=%s", w.Body.String())
	return w.Code, resp
}

func deferredRoleFields2819(t *testing.T, data map[string]interface{}) (count int, reason, templateCode, userIDField string) {
	t.Helper()
	roles, _ := data["deferred_roles"].([]interface{})
	if len(roles) > 0 {
		if entry, ok := roles[0].(map[string]interface{}); ok {
			reason, _ = entry["reason"].(string)
			templateCode, _ = entry["template_code"].(string)
			userIDField, _ = entry["user_id"].(string)
		}
	}
	return len(roles), reason, templateCode, userIDField
}

// R1a: invite branch with a local mirror row ⇒ roles deferred, user_id = local users.id.
func TestCreateMerchant2819_InviteDefersRoles(t *testing.T) {
	tenantID, router, db, fake := setupCreateMerchant2819(t)

	// 本地镜像行：id=L、iam_sub=U（IAM 建号返回的 id），状态仍是 active 旧值。
	localMirrorID := uuid.New().String()
	require.NoError(t, db.Create(&models.User{
		ID: localMirrorID, IAMSub: fake.userID, TenantID: tenantID, OrgID: tenantID,
		Username: "admin2819", Name: "受邀管理员2819", Email: "admin2819@example.com",
		Status: "active",
	}).Error)

	code, resp := postCreateMerchant2819(t, router, map[string]interface{}{
		"name":        "受邀商户2819",
		"admin_name":  "受邀管理员2819",
		"admin_email": "admin2819@example.com",
		"admin_phone": "13900002819",
	})
	require.Equal(t, http.StatusCreated, code, "resp=%v", resp)
	require.EqualValues(t, 20100, resp["code"])

	data, ok := resp["data"].(map[string]interface{})
	require.True(t, ok, "resp=%v", resp)

	count, reason, templateCode, userIDField := deferredRoleFields2819(t, data)
	matches := 0
	if userIDField != "" && userIDField == localMirrorID {
		matches = 1
	}

	var mirror models.User
	require.NoError(t, db.Where("id = ?", localMirrorID).First(&mirror).Error)

	t.Logf("CASE_INVITE_DEFERRED=%d", count)
	t.Logf("CASE_INVITE_REASON=%s", reason)
	t.Logf("CASE_INVITE_TEMPLATE=%s", templateCode)
	t.Logf("CASE_INVITE_USER_ID_LOCAL=%d", matches)
	t.Logf("CASE_INVITE_ASSIGN=%d", fake.assignCalls)
	t.Logf("CASE_INVITE_ROLE_ERRORS=%d", countKey(data, "role_errors"))
	t.Logf("CASE_INVITE_LOCAL_STATUS=%s", mirror.Status)

	require.Equal(t, 1, count, "pending 管理员必须透出 deferred_roles：%v", data)
	assert.Equal(t, "pending_activation", reason)
	assert.Equal(t, "merchant_admin", templateCode)
	assert.Equal(t, localMirrorID, userIDField, "deferred_roles.user_id 必须优先取本地 users.id")
	assert.NotEqual(t, fake.userID, userIDField, "不得直接填 IAM sub")
	assert.NotContains(t, data, "role_errors", "pending 管理员不得产生角色失败告警")
	assert.Equal(t, 0, fake.assignCalls, "pending 管理员不得再发无效的 assign 调用")
	assert.Equal(t, 1, fake.bindCalls, "admin bind 必须仍被调用一次")
	assert.Equal(t, "pending", mirror.Status, "本地 mirror status 必须取 IAM 真值（pending）")
}

// R1b: invite branch without a local mirror row ⇒ user_id falls back to the IAM id.
func TestCreateMerchant2819_InviteNoMirrorFallsBackToIAMID(t *testing.T) {
	_, router, _, fake := setupCreateMerchant2819(t)

	code, resp := postCreateMerchant2819(t, router, map[string]interface{}{
		"name":        "受邀商户2819b",
		"admin_name":  "受邀管理员2819b",
		"admin_email": "admin2819b@example.com",
		"admin_phone": "13900002820",
	})
	require.Equal(t, http.StatusCreated, code, "resp=%v", resp)
	require.EqualValues(t, 20100, resp["code"])

	data, ok := resp["data"].(map[string]interface{})
	require.True(t, ok, "resp=%v", resp)

	count, _, _, userIDField := deferredRoleFields2819(t, data)
	fallback := 0
	if userIDField != "" && userIDField == fake.userID {
		fallback = 1
	}

	t.Logf("CASE_INVITE_USER_ID_FALLBACK=%d", fallback)
	t.Logf("CASE_INVITE_ASSIGN=%d", fake.assignCalls)
	t.Logf("CASE_INVITE_ROLE_ERRORS=%d", countKey(data, "role_errors"))

	assert.Equal(t, 1, count, "无本地镜像行时仍必须透出 deferred_roles：%v", data)
	assert.Equal(t, fake.userID, userIDField, "无本地镜像行时 user_id 回退 IAM 用户 id")
	assert.NotContains(t, data, "role_errors")
	assert.Equal(t, 0, fake.assignCalls)
}

// R2: directly activated admin still assigns exactly one template (gate must not over-trigger).
func TestCreateMerchant2819_ActiveAdminAssigns(t *testing.T) {
	tenantID, router, db, fake := setupCreateMerchant2819(t)
	fake.mu.Lock()
	fake.status = "active"
	fake.queued = false
	fake.mu.Unlock()

	localMirrorID := uuid.New().String()
	require.NoError(t, db.Create(&models.User{
		ID: localMirrorID, IAMSub: fake.userID, TenantID: tenantID, OrgID: tenantID,
		Username: "admin2819active", Name: "直激活管理员2819", Email: "admin2819active@example.com",
		Status: "pending",
	}).Error)

	code, resp := postCreateMerchant2819(t, router, map[string]interface{}{
		"name":            "直激活商户2819",
		"admin_name":      "直激活管理员2819",
		"admin_email":     "admin2819active@example.com",
		"admin_phone":     "13900002821",
		"skip_activation": true,
	})
	require.Equal(t, http.StatusCreated, code, "resp=%v", resp)
	require.EqualValues(t, 20100, resp["code"])

	data, ok := resp["data"].(map[string]interface{})
	require.True(t, ok, "resp=%v", resp)

	var mirror models.User
	require.NoError(t, db.Where("id = ?", localMirrorID).First(&mirror).Error)

	t.Logf("CASE_ACTIVE_ASSIGN=%d", fake.assignCalls)
	t.Logf("CASE_ACTIVE_DEFERRED=%d", countKey(data, "deferred_roles"))
	t.Logf("CASE_ACTIVE_ROLE_ERRORS=%d", countKey(data, "role_errors"))
	t.Logf("CASE_ACTIVE_LOCAL_STATUS=%s", mirror.Status)

	assert.NotContains(t, data, "deferred_roles", "直接激活不得顺延角色分配")
	assert.NotContains(t, data, "role_errors", "直接激活不得产生角色失败告警")
	assert.Equal(t, 1, fake.assignCalls, "直接激活应正常分配一次角色模板")
	assert.Equal(t, "active", mirror.Status)
}
