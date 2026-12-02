package handlers

// #2842：CreateSite（POST /api/merchant/sites）级联创建负责人后，对仍是 pending
// 的负责人仍分配 site_admin 角色模板 —— 3 次 404 重试后仅 log.Printf 静默丢弃，
// 本地 users 镜像还硬写 status=active（有绑定无功能角色 + 本地状态谎报）。
//
// 期望语义（Accepted Plan B1–B3）：
//   pending 负责人 → deferred_roles[{user_id, template_code=site_admin,
//   reason=pending_activation}] + WARN，不调用 assign、不进入重试；
//   真实分配失败（非 pending）→ role_errors 透出；
//   本地 users.status 取 IAM 真值（邀请 ⇒ pending）。
//
// 证据行（脚本 scripts/verify-2842.sh r1/r2/r4/r5）：
//   R1 pending（邀请分支）  → 201、assign 0、template 0、deferred 1、本地 pending
//   R2 active（直接激活）   → 201、assign 1、template site_admin、无 deferred
//   R4 active + 3×500      → 201、assign 3、role_errors 1
//   R5 manager_id + pending → 201、assign 0、deferred.user_id == manager_id

import (
	"bytes"
	"encoding/json"
	"log"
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
	"github.com/stretchr/testify/require"
)

const siteCreateUserToken2842 = "user-token-2842"

// fakeIAMCreateSite2842 covers every IAM endpoint CreateSite touches, plus the
// user-status query that pendingActivationGuard (#2815) depends on.
type fakeIAMCreateSite2842 struct {
	srv           *httptest.Server
	mu            sync.Mutex
	adminID       string
	siteOrgID     string
	adminStatus   string // IAM truth for GET /users/:id ("pending" / "active")
	assignStatus  []int  // per-call status codes; defaults to 200
	assignCalls   int
	templateCalls int
	userQueries   int
	lastRoleCode  string
}

func newFakeIAMCreateSite2842(t *testing.T, adminID, adminStatus string, assignStatus ...int) *fakeIAMCreateSite2842 {
	t.Helper()
	f := &fakeIAMCreateSite2842{
		adminID:      adminID,
		adminStatus:  adminStatus,
		siteOrgID:    uuid.NewString(),
		assignStatus: assignStatus,
	}
	f.srv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		switch {
		case strings.HasSuffix(r.URL.Path, "/auth/token"):
			_ = json.NewEncoder(w).Encode(map[string]interface{}{
				"access_token": "svc-token-2842", "expires_in": 3600, "token_type": "Bearer",
			})
		case r.Method == http.MethodPost && strings.HasSuffix(r.URL.Path, "/organizations"):
			f.mu.Lock()
			orgID, admin := f.siteOrgID, f.adminID
			f.mu.Unlock()
			_ = json.NewEncoder(w).Encode(map[string]interface{}{"org_id": orgID, "admin_id": admin})
		case r.Method == http.MethodGet && strings.Contains(r.URL.Path, "role-templates"):
			f.mu.Lock()
			f.templateCalls++
			f.mu.Unlock()
			_ = json.NewEncoder(w).Encode([]map[string]interface{}{
				{"id": "tpl-site-admin", "code": "site_admin"},
				{"id": "tpl-site-member", "code": "site_member"},
			})
		case r.Method == http.MethodGet && strings.Contains(r.URL.Path, "/users/"):
			// IsUserPending -> GetUser: response shape {user:{id,status}}.
			id := r.URL.Path[strings.LastIndex(r.URL.Path, "/")+1:]
			f.mu.Lock()
			f.userQueries++
			status := f.adminStatus
			f.mu.Unlock()
			_ = json.NewEncoder(w).Encode(map[string]interface{}{
				"user": map[string]interface{}{"id": id, "status": status},
			})
		case r.Method == http.MethodGet && strings.Contains(r.URL.Path, "/namespaces/"):
			_ = json.NewEncoder(w).Encode(map[string]interface{}{"id": "ns-2842"})
		case r.Method == http.MethodPost && strings.Contains(r.URL.Path, "/users/") && strings.HasSuffix(r.URL.Path, "/roles"):
			var body struct {
				RoleIDs []string `json:"role_ids"`
			}
			_ = json.NewDecoder(r.Body).Decode(&body)
			f.mu.Lock()
			f.assignCalls++
			if len(body.RoleIDs) > 0 {
				f.lastRoleCode = body.RoleIDs[0]
			}
			status := http.StatusOK
			if len(f.assignStatus) >= f.assignCalls {
				status = f.assignStatus[f.assignCalls-1]
			}
			f.mu.Unlock()
			if status != http.StatusOK {
				w.WriteHeader(status)
				_, _ = w.Write([]byte(`{"error":"cannot assign role template: user not found in organization"}`))
				return
			}
			_ = json.NewEncoder(w).Encode(map[string]interface{}{"ok": true})
		default:
			_ = json.NewEncoder(w).Encode(map[string]interface{}{"code": 20000})
		}
	}))
	t.Cleanup(f.srv.Close)
	services.SetIAMInternalURLForTesting(f.srv.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	return f
}

func (f *fakeIAMCreateSite2842) counts() (assign, template, userQueries int) {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.assignCalls, f.templateCalls, f.userQueries
}

func (f *fakeIAMCreateSite2842) roleCode() string {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.lastRoleCode
}

// captureStdLog2842 captures the standard logger (CreateSite only uses log.Printf).
func captureStdLog2842(t *testing.T) *bytes.Buffer {
	t.Helper()
	var buf bytes.Buffer
	prev := log.Writer()
	log.SetOutput(&buf)
	t.Cleanup(func() { log.SetOutput(prev) })
	return &buf
}

func seedMerchantForSiteCreate2842(t *testing.T) (merchantOrg, tenantID string) {
	t.Helper()
	db := testfixtures.GetTestDB(t)
	tenantID = uuid.NewString()
	merchantOrg = uuid.NewString()
	testfixtures.SeedTenantFK(t, db, tenantID)
	require.NoError(t, db.Create(&models.Merchant{
		ID: uuid.NewString(), Code: testfixtures.UniqueCode("M2842"), TenantID: tenantID,
		OrgID: merchantOrg, Name: "商户2842", Status: "active", AdminUID: uuid.NewString(),
	}).Error)
	return merchantOrg, tenantID
}

func postCreateSite2842(t *testing.T, merchantOrg, tenantID, body string) (int, map[string]interface{}) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(func(c *gin.Context) {
		actor := testutil.TestActor{
			TenantID: tenantID, OrgID: merchantOrg, UserID: uuid.NewString(), Role: "OWNER",
		}
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	r.POST("/api/merchant/sites", NewSiteHandler().CreateSite)

	req := httptest.NewRequest(http.MethodPost, "/api/merchant/sites", strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Authorization", "Bearer "+siteCreateUserToken2842)
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	var resp map[string]interface{}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), "body=%s", w.Body.String())
	return w.Code, resp
}

func responseData2842(t *testing.T, resp map[string]interface{}) map[string]interface{} {
	t.Helper()
	raw, ok := resp["data"].(map[string]interface{})
	require.True(t, ok, "response data must be an object; resp=%v", resp)
	return raw
}

func deferredRoles2842(t *testing.T, data map[string]interface{}) []map[string]interface{} {
	t.Helper()
	raw, ok := data["deferred_roles"]
	if !ok || raw == nil {
		return nil
	}
	list, ok := raw.([]interface{})
	require.True(t, ok, "deferred_roles must be an array; got %T", raw)
	out := make([]map[string]interface{}, 0, len(list))
	for _, item := range list {
		entry, ok := item.(map[string]interface{})
		require.True(t, ok, "deferred_roles entry must be an object; got %T", item)
		out = append(out, entry)
	}
	return out
}

func roleErrors2842(t *testing.T, data map[string]interface{}) []map[string]interface{} {
	t.Helper()
	raw, ok := data["role_errors"]
	if !ok || raw == nil {
		return nil
	}
	list, ok := raw.([]interface{})
	require.True(t, ok, "role_errors must be an array; got %T", raw)
	out := make([]map[string]interface{}, 0, len(list))
	for _, item := range list {
		entry, ok := item.(map[string]interface{})
		require.True(t, ok, "role_errors entry must be an object; got %T", item)
		out = append(out, entry)
	}
	return out
}

func str2842(v interface{}) string {
	s, _ := v.(string)
	return s
}

// R1: invite (pending) admin → role assignment deferred, local mirror pending,
// zero 404 retries. Token lines are emitted before assertions so the red run on
// the pre-fix tree still records CASE_PENDING_DEFERRED=0 (verify-2842.sh r3).
func TestCreateSite2842_PendingAdminDefersRoleTemplate(t *testing.T) {
	testfixtures.SetupTestDB(t)
	db := testfixtures.GetTestDB(t)
	merchantOrg, tenantID := seedMerchantForSiteCreate2842(t)
	adminID := uuid.NewString()
	iam := newFakeIAMCreateSite2842(t, adminID, "pending")
	logs := captureStdLog2842(t)

	body := `{"name":"测试网点 2842-A","manager_name":"待激活负责人","manager_email":"pending2842@example.com"}`
	code, resp := postCreateSite2842(t, merchantOrg, tenantID, body)
	data := responseData2842(t, resp)

	deferred := deferredRoles2842(t, data)
	roleErrs := roleErrors2842(t, data)
	assign, template, _ := iam.counts()

	var local models.User
	localFound := db.Where("iam_sub = ?", adminID).First(&local).Error == nil

	deferredCode := ""
	deferredReason := ""
	deferredUser := ""
	if len(deferred) == 1 {
		deferredCode = str2842(deferred[0]["template_code"])
		deferredReason = str2842(deferred[0]["reason"])
		deferredUser = str2842(deferred[0]["user_id"])
	}
	deferredUserKind := "none"
	switch {
	case deferredUser == "":
		deferredUserKind = "none"
	case localFound && deferredUser == local.ID:
		deferredUserKind = "local"
	case deferredUser == adminID && !localFound:
		deferredUserKind = "iam"
	}
	localStatus := ""
	if localFound {
		localStatus = local.Status
	}

	logText := logs.String()
	warnLogged := 0
	if strings.Contains(logText, "role assignment deferred") {
		warnLogged = 1
	}
	retryLogs := 0
	if strings.Contains(logText, "AssignRoleTemplate attempt") {
		retryLogs = 1
	}

	t.Logf("CASE_PENDING_STATUS=%d", code)
	t.Logf("CASE_PENDING_ASSIGN=%d", assign)
	t.Logf("CASE_PENDING_TEMPLATE_CALLS=%d", template)
	t.Logf("CASE_PENDING_DEFERRED=%d", len(deferred))
	t.Logf("CASE_PENDING_DEFERRED_CODE=%s", orNone2842(deferredCode))
	t.Logf("CASE_PENDING_DEFERRED_REASON=%s", orNone2842(deferredReason))
	t.Logf("CASE_PENDING_DEFERRED_USER=%s", deferredUserKind)
	t.Logf("CASE_PENDING_LOCAL_STATUS=%s", orNone2842(localStatus))
	t.Logf("CASE_PENDING_ROLE_ERRORS=%d", len(roleErrs))
	t.Logf("CASE_PENDING_WARN=%d", warnLogged)
	t.Logf("CASE_PENDING_RETRY_LOGS=%d", retryLogs)

	require.Equal(t, http.StatusCreated, code, "既有成功契约是 201 Created; body=%v", resp)
	require.Zero(t, assign, "pending 负责人不得调用 AssignRoleTemplate")
	require.Zero(t, template, "pending 分支不得拉取角色模板")
	require.Len(t, deferred, 1, "pending 必须恰好一条 deferred_roles")
	require.Equal(t, "site_admin", deferredCode)
	require.Equal(t, "pending_activation", deferredReason)
	require.True(t, localFound, "邀请分支必须创建本地 users 镜像行")
	require.Equal(t, local.ID, deferredUser, "deferred_roles.user_id 必须是本地 users.id")
	require.Equal(t, "pending", localStatus, "本地镜像不得对 pending 账号谎报 active")
	require.Empty(t, roleErrs, "pending 不得写入 role_errors")
	require.Contains(t, logText, "role assignment deferred")
	require.NotContains(t, logText, "AssignRoleTemplate attempt")
}

// R2: already-active admin keeps the normal assign path (no over-deferral).
func TestCreateSite2842_ActiveAdminAssigns(t *testing.T) {
	testfixtures.SetupTestDB(t)
	db := testfixtures.GetTestDB(t)
	merchantOrg, tenantID := seedMerchantForSiteCreate2842(t)
	adminID := uuid.NewString()
	iam := newFakeIAMCreateSite2842(t, adminID, "active")
	captureStdLog2842(t)

	body := `{"name":"测试网点 2842-B","manager_name":"已激活负责人","manager_email":"active2842@example.com"}`
	code, resp := postCreateSite2842(t, merchantOrg, tenantID, body)
	data := responseData2842(t, resp)

	deferred := deferredRoles2842(t, data)
	roleErrs := roleErrors2842(t, data)
	assign, template, userQueries := iam.counts()
	roleCode := iam.roleCode()

	var local models.User
	localFound := db.Where("iam_sub = ?", adminID).First(&local).Error == nil
	localStatus := ""
	if localFound {
		localStatus = local.Status
	}

	t.Logf("CASE_ACTIVE_STATUS=%d", code)
	t.Logf("CASE_ACTIVE_ASSIGN=%d", assign)
	t.Logf("CASE_ACTIVE_TEMPLATE_CODE=%s", orNone2842(roleCode))
	t.Logf("CASE_ACTIVE_TEMPLATE_CALLS=%d", template)
	t.Logf("CASE_ACTIVE_USER_QUERIES=%d", userQueries)
	t.Logf("CASE_ACTIVE_DEFERRED=%d", len(deferred))
	t.Logf("CASE_ACTIVE_LOCAL_STATUS=%s", orNone2842(localStatus))
	t.Logf("CASE_ACTIVE_ROLE_ERRORS=%d", len(roleErrs))

	require.Equal(t, http.StatusCreated, code, "既有成功契约是 201 Created; body=%v", resp)
	require.Equal(t, 1, assign, "active 负责人必须正常分配一次模板")
	require.Equal(t, "site_admin", roleCode)
	require.Empty(t, deferred, "active 负责人不得被顺延")
	require.True(t, localFound)
	require.Equal(t, "active", localStatus)
	require.Empty(t, roleErrs)
}

// R4: non-pending real assign failure must be visible (no more silent log-only).
func TestCreateSite2842_ActiveAssignFailureSurfacesRoleErrors(t *testing.T) {
	testfixtures.SetupTestDB(t)
	merchantOrg, tenantID := seedMerchantForSiteCreate2842(t)
	adminID := uuid.NewString()
	iam := newFakeIAMCreateSite2842(t, adminID, "active",
		http.StatusInternalServerError, http.StatusInternalServerError, http.StatusInternalServerError)
	captureStdLog2842(t)

	body := `{"name":"测试网点 2842-C","manager_name":"失败负责人","manager_email":"fail2842@example.com"}`
	code, resp := postCreateSite2842(t, merchantOrg, tenantID, body)
	data := responseData2842(t, resp)

	deferred := deferredRoles2842(t, data)
	roleErrs := roleErrors2842(t, data)
	assign, _, _ := iam.counts()

	roleErrCode := ""
	roleErrNonEmpty := 0
	if len(roleErrs) == 1 {
		roleErrCode = str2842(roleErrs[0]["template_code"])
		if strings.TrimSpace(str2842(roleErrs[0]["error"])) != "" {
			roleErrNonEmpty = 1
		}
	}

	t.Logf("CASE_FAIL_STATUS=%d", code)
	t.Logf("CASE_FAIL_ASSIGN=%d", assign)
	t.Logf("CASE_FAIL_ROLE_ERRORS=%d", len(roleErrs))
	t.Logf("CASE_FAIL_ROLE_ERROR_CODE=%s", orNone2842(roleErrCode))
	t.Logf("CASE_FAIL_ROLE_ERROR_NONEMPTY=%d", roleErrNonEmpty)
	t.Logf("CASE_FAIL_DEFERRED=%d", len(deferred))

	require.Equal(t, http.StatusCreated, code, "角色失败不改变创建成功语义; body=%v", resp)
	require.Equal(t, 3, assign, "真实失败必须走既有 3 次重试")
	require.Len(t, roleErrs, 1, "真实失败必须透出 role_errors")
	require.Equal(t, "site_admin", roleErrCode)
	require.Equal(t, 1, roleErrNonEmpty, "role_errors[].error 必须非空")
	require.Empty(t, deferred, "真实失败不得记入 deferred_roles")
}

// R5: manager_id path — local mirror row absent, deferred user_id must be the
// caller-supplied manager_id (= local users.id) instead of the IAM id.
func TestCreateSite2842_ManagerIDPendingDefersWithLocalID(t *testing.T) {
	testfixtures.SetupTestDB(t)
	db := testfixtures.GetTestDB(t)
	merchantOrg, tenantID := seedMerchantForSiteCreate2842(t)
	adminID := uuid.NewString()
	managerID := uuid.NewString()
	iam := newFakeIAMCreateSite2842(t, adminID, "pending")
	captureStdLog2842(t)

	body := `{"name":"测试网点 2842-D","manager_id":"` + managerID + `","manager_name":"待激活负责人"}`
	code, resp := postCreateSite2842(t, merchantOrg, tenantID, body)
	data := responseData2842(t, resp)

	deferred := deferredRoles2842(t, data)
	roleErrs := roleErrors2842(t, data)
	assign, _, _ := iam.counts()

	deferredUser := ""
	if len(deferred) == 1 {
		deferredUser = str2842(deferred[0]["user_id"])
	}
	deferredUserKind := "none"
	switch deferredUser {
	case "":
		deferredUserKind = "none"
	case managerID:
		deferredUserKind = "manager_id"
	case adminID:
		deferredUserKind = "iam"
	}

	var local models.User
	localFound := db.Where("id = ?", managerID).First(&local).Error == nil
	localStatus := ""
	if localFound {
		localStatus = local.Status
	}

	t.Logf("CASE_MID_STATUS=%d", code)
	t.Logf("CASE_MID_ASSIGN=%d", assign)
	t.Logf("CASE_MID_DEFERRED_USER=%s", deferredUserKind)
	t.Logf("CASE_MID_LOCAL_STATUS=%s", orNone2842(localStatus))
	t.Logf("CASE_MID_ROLE_ERRORS=%d", len(roleErrs))

	require.Equal(t, http.StatusCreated, code, "既有成功契约是 201 Created; body=%v", resp)
	require.Zero(t, assign, "pending 负责人不得调用 AssignRoleTemplate")
	require.Len(t, deferred, 1)
	require.Equal(t, managerID, deferredUser, "manager_id 路径的 deferred_roles.user_id 必须是本地 users.id")
	require.True(t, localFound, "manager_id 路径必须补建本地镜像行")
	require.Equal(t, "pending", localStatus)
	require.Empty(t, roleErrs)
}

func orNone2842(v string) string {
	if strings.TrimSpace(v) == "" {
		return "none"
	}
	return v
}
