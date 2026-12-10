package handlers

// #3258 R2 / R3 / R5：维修师「能力写入」链路（分配 / 停用启用 / 双能力并存）。
//
// 断言（计划 Evidence Contract）：
//   R2  POST /api/technician-profiles：IAM 功能角色先写、本地档案后落；
//       外商户 40003 与重复关联 40900 均零 IAM 调用。
//   R3  PUT /api/technician-profiles/:id/status：inactive 删能力（保留
//       merchant_staff）、active 追加能力；IAM 失败时本地 status 不变；
//       users.role 镜像随 reconcileUserCache 收敛。
//   R5  员工 + 技师并存：beaconiam 合并语义，追加技师不覆盖 merchant_staff。
//
// token 行格式：`#3258 NAME=<int>`（由 scripts/verify-3258.sh r2/r3/r5 提取）。

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"tuneloop-backend/database"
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

const (
	techAdminToken3258 = "admin-token-3258"
	techSvcToken3258   = "svc-token-3258"
)

// fakeTechIAM3258 是 beaconiam 功能角色端点（`/users/{id}/roles`）的最小假实现。
// 它维护每个用户的**能力集合**（合并语义），并记录调用次数/绑定的关系角色。
type fakeTechIAM3258 struct {
	mu          sync.Mutex
	server      *httptest.Server
	roles       map[string]map[string]bool
	assignCalls int
	removeCalls int
	writeCalls  int
	bindRole    string
	bindOrg     string
	bindUser    string
	failAssign  bool
	failRemove  bool
	onAssign    func(iamSub string)
}

func newFakeTechIAM3258(t *testing.T) *fakeTechIAM3258 {
	t.Helper()
	f := &fakeTechIAM3258{roles: map[string]map[string]bool{}}
	f.server = httptest.NewServer(http.HandlerFunc(f.handle))
	t.Cleanup(f.server.Close)
	services.SetIAMInternalURLForTesting(f.server.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	t.Setenv("IAM_NAMESPACE", "test-ns-3258")
	t.Setenv("IAM_SECRET", "test-secret-3258")
	return f
}

func (f *fakeTechIAM3258) handle(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	path := r.URL.Path
	switch {
	case path == "/api/v1/auth/token":
		_ = json.NewEncoder(w).Encode(map[string]interface{}{"access_token": techSvcToken3258, "expires_in": 7200})
		return
	case path == "/api/v1/perm-version/increment":
		_, _ = w.Write([]byte(`{"code":20000}`))
		return
	case strings.HasSuffix(path, "/bind"):
		body, _ := io.ReadAll(r.Body)
		var payload struct {
			Role string `json:"role"`
		}
		_ = json.Unmarshal(body, &payload)
		parts := strings.Split(strings.Trim(path, "/"), "/")
		// /api/v1/organizations/{org}/users/{user}/bind
		f.mu.Lock()
		f.bindRole = payload.Role
		f.writeCalls++
		if len(parts) >= 6 {
			f.bindOrg = parts[3]
			f.bindUser = parts[5]
		}
		f.mu.Unlock()
		_, _ = w.Write([]byte(`{"code":20000}`))
		return
	case strings.HasPrefix(path, "/api/v1/namespaces/"):
		if strings.HasSuffix(path, "/role-templates") {
			_, _ = w.Write([]byte(`[]`))
			return
		}
		_, _ = w.Write([]byte(`{"id":"ns-3258"}`))
		return
	}

	parts := strings.Split(strings.Trim(path, "/"), "/")
	// /api/v1/users/{id}/roles[/{code}]
	if len(parts) >= 5 && parts[1] == "v1" && parts[2] == "users" {
		userID := parts[3]
		switch {
		case r.Method == http.MethodPost && len(parts) == 5 && parts[4] == "roles":
			body, _ := io.ReadAll(r.Body)
			var payload struct {
				RoleIDs []string `json:"role_ids"`
			}
			_ = json.Unmarshal(body, &payload)
			f.mu.Lock()
			hook := f.onAssign
			f.assignCalls++
			f.writeCalls++
			fail := f.failAssign
			f.mu.Unlock()
			if hook != nil {
				hook(userID)
			}
			if fail {
				w.WriteHeader(http.StatusForbidden)
				_, _ = w.Write([]byte(`{"code":40300,"message":"forbidden"}`))
				return
			}
			f.mu.Lock()
			if f.roles[userID] == nil {
				f.roles[userID] = map[string]bool{}
			}
			for _, code := range payload.RoleIDs {
				f.roles[userID][strings.ToLower(code)] = true
			}
			f.mu.Unlock()
			_, _ = w.Write([]byte(`{"code":20000}`))
			return
		case r.Method == http.MethodDelete && len(parts) == 6 && parts[4] == "roles":
			code := strings.ToLower(parts[5])
			f.mu.Lock()
			f.removeCalls++
			f.writeCalls++
			fail := f.failRemove
			present := f.roles[userID][code]
			f.mu.Unlock()
			if fail {
				w.WriteHeader(http.StatusForbidden)
				_, _ = w.Write([]byte(`{"code":40300,"message":"forbidden"}`))
				return
			}
			// 与 beaconiam RemoveRole 保持一致：能力本来就没分配 → 404 role not assigned。
			// （旧 fake 恒 200，正是「停用不可幂等」缺陷未被证据发现的原因 —— audit R1 Bug 2。）
			if !present {
				w.WriteHeader(http.StatusNotFound)
				_, _ = w.Write([]byte(`{"error":"role not assigned to user"}`))
				return
			}
			f.mu.Lock()
			if f.roles[userID] != nil {
				delete(f.roles[userID], code)
			}
			f.mu.Unlock()
			_, _ = w.Write([]byte(`{"code":20000}`))
			return
		}
	}

	_, _ = w.Write([]byte(`{"code":20000}`))
}

func (f *fakeTechIAM3258) grant(iamSub, code string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.roles[iamSub] == nil {
		f.roles[iamSub] = map[string]bool{}
	}
	f.roles[iamSub][strings.ToLower(code)] = true
}

func (f *fakeTechIAM3258) has(iamSub, code string) bool {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.roles[iamSub][strings.ToLower(code)]
}

// revoke 直接移除某能力（模拟「IAM 侧本来就没有该 fn」的存量账号，见 R3 幂等断言）。
func (f *fakeTechIAM3258) revoke(iamSub, code string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.roles[iamSub] != nil {
		delete(f.roles[iamSub], strings.ToLower(code))
	}
}

func (f *fakeTechIAM3258) roleSet(iamSub string) []string {
	f.mu.Lock()
	defer f.mu.Unlock()
	out := make([]string, 0, len(f.roles[iamSub]))
	for code := range f.roles[iamSub] {
		out = append(out, code)
	}
	return out
}

func (f *fakeTechIAM3258) counts() (assign, remove int) {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.assignCalls, f.removeCalls
}

// writes 返回 IAM **写调用**总数（bind / assign / remove）。
// 只读组织查询（CreateUser 的前置平台判定）不计入。
func (f *fakeTechIAM3258) writes() int {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.writeCalls
}

type techFixture3258 struct {
	db           *gorm.DB
	tenantID     string // JWT tid == 商户根组织
	namespaceOrg string // merchants.tenant_id（命名空间 org）
	merchant     models.Merchant
	adminID      string
	iam          *fakeTechIAM3258
	// profileRowsAtAssign 由 IAM 假实现的 assign hook 写入（顺序断言用）。
	profileRowsAtAssign int64
}

func setupTechFixture3258(t *testing.T) *techFixture3258 {
	t.Helper()
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	iam := newFakeTechIAM3258(t)

	tenantID := uuid.New().String()
	namespaceOrg := uuid.New().String()
	testfixtures.SeedTenantFK(t, db, tenantID, namespaceOrg)
	adminID := uuid.New().String()
	merchant := models.Merchant{
		ID: uuid.New().String(), TenantID: namespaceOrg, OrgID: tenantID,
		AdminUID: adminID, Name: "M3258-" + tenantID[:8], Status: "active",
	}
	require.NoError(t, db.Create(&merchant).Error)
	return &techFixture3258{
		db: db, tenantID: tenantID, namespaceOrg: namespaceOrg,
		merchant: merchant, adminID: adminID, iam: iam,
	}
}

// seedUser3258 建一条本商户 active 账号（users.role=STAFF 表示登录身份是员工）。
func seedUser3258(t *testing.T, fx *techFixture3258, tenantID, orgID, name string) models.User {
	t.Helper()
	u := models.User{
		ID: uuid.New().String(), IAMSub: uuid.New().String(),
		TenantID: tenantID, OrgID: orgID,
		Username: "u3258_" + uuid.New().String()[:8], Name: name, Status: "active", Role: "STAFF",
	}
	require.NoError(t, fx.db.Create(&u).Error)
	return u
}

func seedProfile3258(t *testing.T, fx *techFixture3258, userID, status string) models.TechnicianProfile {
	t.Helper()
	p := models.TechnicianProfile{
		ID: uuid.New().String(), UserID: userID, TenantID: fx.merchant.OrgID, Status: status,
	}
	require.NoError(t, fx.db.Create(&p).Error)
	return p
}

func countProfiles3258(db *gorm.DB, userID string) int64 {
	var n int64
	db.Session(&gorm.Session{NewDB: true}).Model(&models.TechnicianProfile{}).
		Where("user_id = ?", userID).Count(&n)
	return n
}

// newCtx3258 构造带 JWT claims 的 gin 上下文（tenant/org/role/functional roles + 调用者 token）。
func newCtx3258(t *testing.T, method, target, body string, tenantID, orgID, role, userID string, funcRoles []string) (*gin.Context, *httptest.ResponseRecorder) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	w := httptest.NewRecorder()
	c, _ := gin.CreateTestContext(w)
	req := httptest.NewRequest(method, target, strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Authorization", "Bearer "+techAdminToken3258)
	ctx := req.Context()
	ctx = context.WithValue(ctx, middleware.ContextKeyTenantID, tenantID)
	ctx = context.WithValue(ctx, middleware.ContextKeyOrgID, orgID)
	ctx = context.WithValue(ctx, middleware.ContextKeyUserID, userID)
	ctx = context.WithValue(ctx, middleware.ContextKeyRole, role)
	ctx = context.WithValue(ctx, middleware.ContextKeyNamespaceID, "ns-3258")
	ctx = context.WithValue(ctx, middleware.ContextKeyFunctionalRoles, funcRoles)
	ctx = database.SetTenantID(ctx, tenantID)
	c.Request = req.WithContext(ctx)
	return c, w
}

func responseCode3258(t *testing.T, w *httptest.ResponseRecorder) int {
	t.Helper()
	var payload struct {
		Code int `json:"code"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &payload), "response: %s", w.Body.String())
	return payload.Code
}

// TestTechnicianCreateAssignsFunctionalRole3258 覆盖 R2。
func TestTechnicianCreateAssignsFunctionalRole3258(t *testing.T) {
	fx := setupTechFixture3258(t)
	user := seedUser3258(t, fx, fx.tenantID, fx.tenantID, "技师A")
	foreign := seedUser3258(t, fx, uuid.New().String(), uuid.New().String(), "外商户")

	// 记录「写 IAM 能力那一刻本地档案行数」——顺序断言 fn 必须先于本地档案。
	fx.iam.mu.Lock()
	fx.iam.onAssign = func(iamSub string) {
		if iamSub != user.IAMSub {
			return
		}
		var n int64
		fx.db.Session(&gorm.Session{NewDB: true}).Model(&models.TechnicianProfile{}).
			Where("user_id = ?", user.ID).Count(&n)
		fx.profileRowsAtAssign = n
	}
	fx.iam.mu.Unlock()

	c, w := newCtx3258(t, http.MethodPost, "/api/technician-profiles",
		`{"user_id":"`+user.ID+`"}`,
		fx.tenantID, fx.tenantID, "merchant_admin", fx.adminID, []string{"merchant_admin"})
	(&TechnicianProfileHandler{}).Create(c)
	require.Equal(t, http.StatusOK, w.Code, "body=%s", w.Body.String())
	require.Equal(t, 20000, responseCode3258(t, w))

	assignCalls, _ := fx.iam.counts()
	fnCodeOK := 0
	if fx.iam.has(user.IAMSub, services.RoleRepairTechnician) {
		fnCodeOK = 1
	}
	fnBeforeProfile := 0
	if fx.profileRowsAtAssign == 0 {
		fnBeforeProfile = 1
	}
	profileRows := countProfiles3258(fx.db, user.ID)

	// 外商户用户：40003 且零 IAM。
	assignBefore, _ := fx.iam.counts()
	cForeign, wForeign := newCtx3258(t, http.MethodPost, "/api/technician-profiles",
		`{"user_id":"`+foreign.ID+`"}`,
		fx.tenantID, fx.tenantID, "merchant_admin", fx.adminID, []string{"merchant_admin"})
	(&TechnicianProfileHandler{}).Create(cForeign)
	assignAfterForeign, _ := fx.iam.counts()
	foreignRejected := 0
	if wForeign.Code == http.StatusBadRequest && responseCode3258(t, wForeign) == 40003 {
		foreignRejected = 1
	}

	// 重复关联：40900 且零 IAM。
	cDup, wDup := newCtx3258(t, http.MethodPost, "/api/technician-profiles",
		`{"user_id":"`+user.ID+`"}`,
		fx.tenantID, fx.tenantID, "merchant_admin", fx.adminID, []string{"merchant_admin"})
	(&TechnicianProfileHandler{}).Create(cDup)
	assignAfterDup, _ := fx.iam.counts()
	duplicateRejected := 0
	if wDup.Code == http.StatusConflict && responseCode3258(t, wDup) == 40900 {
		duplicateRejected = 1
	}

	t.Logf("#3258 TECH_CREATE_FN_CALLS=%d", assignCalls)
	t.Logf("#3258 TECH_CREATE_FN_CODE_OK=%d", fnCodeOK)
	t.Logf("#3258 TECH_CREATE_FN_BEFORE_PROFILE=%d", fnBeforeProfile)
	t.Logf("#3258 TECH_CREATE_PROFILE_ROWS=%d", profileRows)
	t.Logf("#3258 TECH_CREATE_FOREIGN_USER_REJECTED=%d", foreignRejected)
	t.Logf("#3258 TECH_CREATE_FOREIGN_IAM_CALLS=%d", assignAfterForeign-assignBefore)
	t.Logf("#3258 TECH_CREATE_DUPLICATE_IAM_CALLS=%d", assignAfterDup-assignAfterForeign)

	assert.Equal(t, 1, assignCalls)
	assert.Equal(t, 1, fnCodeOK)
	assert.Equal(t, 1, fnBeforeProfile)
	assert.EqualValues(t, 1, profileRows)
	assert.Equal(t, 1, foreignRejected)
	assert.Equal(t, assignBefore, assignAfterForeign)
	assert.Equal(t, assignAfterForeign, assignAfterDup)
	assert.Equal(t, 1, duplicateRejected)
}

// TestTechnicianStatusSync3258 覆盖 R3。
func TestTechnicianStatusSync3258(t *testing.T) {
	fx := setupTechFixture3258(t)
	user := seedUser3258(t, fx, fx.tenantID, fx.tenantID, "技师B")
	profile := seedProfile3258(t, fx, user.ID, "active")
	fx.iam.grant(user.IAMSub, services.RoleMerchantStaff)
	fx.iam.grant(user.IAMSub, services.RoleRepairTechnician)

	setStatus := func(profileID, status string) *httptest.ResponseRecorder {
		c, w := newCtx3258(t, http.MethodPut, "/api/technician-profiles/"+profileID+"/status",
			`{"status":"`+status+`"}`,
			fx.tenantID, fx.tenantID, "merchant_admin", fx.adminID, []string{"merchant_admin"})
		c.Params = gin.Params{{Key: "id", Value: profileID}}
		(&TechnicianProfileHandler{}).SetStatus(c)
		return w
	}

	// inactive → 回收 repair_technician，保留 merchant_staff。
	wInactive := setStatus(profile.ID, "inactive")
	require.Equal(t, http.StatusOK, wInactive.Code, "body=%s", wInactive.Body.String())
	_, removeCalls := fx.iam.counts()
	fnAfterInactive := 0
	if fx.iam.has(user.IAMSub, services.RoleRepairTechnician) {
		fnAfterInactive = 1
	}
	staffKept := 0
	if fx.iam.has(user.IAMSub, services.RoleMerchantStaff) {
		staffKept = 1
	}
	var afterInactive models.TechnicianProfile
	require.NoError(t, fx.db.Where("id = ?", profile.ID).First(&afterInactive).Error)
	var userAfterInactive models.User
	require.NoError(t, fx.db.Where("id = ?", user.ID).First(&userAfterInactive).Error)
	mirrorReconciled := 0
	if afterInactive.Status == "inactive" && userAfterInactive.Role != services.RoleRepairTechnician {
		mirrorReconciled = 1
	}

	// active → 追加 repair_technician。
	wActive := setStatus(profile.ID, "active")
	require.Equal(t, http.StatusOK, wActive.Code, "body=%s", wActive.Body.String())
	assignAfterActive, _ := fx.iam.counts()
	activeAssignCalls := assignAfterActive
	// audit R1：旧断言只断言「停用后 role != repair_technician」，而 seed 的 role 本就是
	// STAFF —— 恒真。先断言启用后镜像**确实**变成技师，停用断言才有意义。
	var userAfterActive models.User
	require.NoError(t, fx.db.Where("id = ?", user.ID).First(&userAfterActive).Error)
	require.Equal(t, services.RoleRepairTechnician, userAfterActive.Role,
		"启用后 users.role 镜像必须派生为技师")

	// IAM 失败 → 本地 status 不变（先停用再注入失败，断言仍是 active）。
	fx.iam.mu.Lock()
	fx.iam.failRemove = true
	fx.iam.mu.Unlock()
	wFail := setStatus(profile.ID, "inactive")
	fx.iam.mu.Lock()
	fx.iam.failRemove = false
	fx.iam.mu.Unlock()
	var afterFail models.TechnicianProfile
	require.NoError(t, fx.db.Where("id = ?", profile.ID).First(&afterFail).Error)
	iamFailLocalUnchanged := 0
	if wFail.Code == http.StatusInternalServerError && afterFail.Status == "active" {
		iamFailLocalUnchanged = 1
	}

	// audit R1 Bug 2：能力本就缺失时停用必须**幂等成功**（beaconiam RemoveRole 返回
	// 404 `role not assigned` = 目标态已达成）。否则「测试1 / 鸿波」这类 fn 缺失账号
	// 按存量纠偏 runbook 停用恒 500，纠偏交付物不可执行。
	fx.iam.revoke(user.IAMSub, services.RoleRepairTechnician)
	wIdempotent := setStatus(profile.ID, "inactive")
	require.Equal(t, http.StatusOK, wIdempotent.Code,
		"fn 已缺失时停用必须幂等成功，body=%s", wIdempotent.Body.String())
	require.Equal(t, 20000, responseCode3258(t, wIdempotent))
	var afterIdempotent models.TechnicianProfile
	require.NoError(t, fx.db.Where("id = ?", profile.ID).First(&afterIdempotent).Error)
	require.Equal(t, "inactive", afterIdempotent.Status, "幂等停用后本地 status 必须更新")
	var userAfterIdempotent models.User
	require.NoError(t, fx.db.Where("id = ?", user.ID).First(&userAfterIdempotent).Error)
	require.NotEqual(t, services.RoleRepairTechnician, userAfterIdempotent.Role)

	t.Logf("#3258 TECH_STATUS_INACTIVE_REMOVE_CALLS=%d", removeCalls)
	t.Logf("#3258 TECH_STATUS_INACTIVE_FN_AFTER=%d", fnAfterInactive)
	t.Logf("#3258 TECH_STATUS_STAFF_KEPT=%d", staffKept)
	t.Logf("#3258 TECH_STATUS_ACTIVE_ASSIGN_CALLS=%d", activeAssignCalls)
	t.Logf("#3258 TECH_STATUS_IAM_FAIL_LOCAL_UNCHANGED=%d", iamFailLocalUnchanged)
	t.Logf("#3258 TECH_STATUS_MIRROR_RECONCILED=%d", mirrorReconciled)

	assert.Equal(t, 1, removeCalls)
	assert.Equal(t, 0, fnAfterInactive)
	assert.Equal(t, 1, staffKept)
	assert.Equal(t, 1, mirrorReconciled)
	assert.Equal(t, 1, iamFailLocalUnchanged)
}

// TestTechnicianDualCapability3258 覆盖 R5。
func TestTechnicianDualCapability3258(t *testing.T) {
	fx := setupTechFixture3258(t)
	user := seedUser3258(t, fx, fx.tenantID, fx.tenantID, "员工兼技师")
	fx.iam.grant(user.IAMSub, services.RoleMerchantStaff)

	c, w := newCtx3258(t, http.MethodPost, "/api/technician-profiles",
		`{"user_id":"`+user.ID+`"}`,
		fx.tenantID, fx.tenantID, "merchant_admin", fx.adminID, []string{"merchant_admin"})
	(&TechnicianProfileHandler{}).Create(c)
	require.Equal(t, http.StatusOK, w.Code, "body=%s", w.Body.String())

	set := fx.iam.roleSet(user.IAMSub)
	hasStaff, hasTech := 0, 0
	for _, code := range set {
		switch code {
		case services.RoleMerchantStaff:
			hasStaff = 1
		case services.RoleRepairTechnician:
			hasTech = 1
		}
	}
	overwrite := 0
	if hasStaff == 0 {
		overwrite = 1 // merchant_staff 被追加覆盖掉即失败
	}

	t.Logf("#3258 DUAL_FN_FINAL_COUNT=%d", len(set))
	t.Logf("#3258 DUAL_HAS_MERCHANT_STAFF=%d", hasStaff)
	t.Logf("#3258 DUAL_HAS_REPAIR_TECH=%d", hasTech)
	t.Logf("#3258 DUAL_OVERWRITE=%d", overwrite)

	assert.Equal(t, 2, len(set))
	assert.Equal(t, 1, hasStaff)
	assert.Equal(t, 1, hasTech)
	assert.Equal(t, 0, overwrite)
}
