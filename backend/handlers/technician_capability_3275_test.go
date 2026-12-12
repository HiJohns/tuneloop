package handlers

// #3275：维修师**能力回收**（成员移除 / 账号停用）与网点级负例。
//
// 断言（计划 Evidence Contract）：
//   R1  DELETE /api/admin/merchants/:id/members/:uid：先回收 fn repair_technician、
//       后解绑；保留 merchant_staff；档案 inactive；审计 1 行；IAM 失败 → 500 且
//       档案仍 active、解绑 0 次。
//   R2  POST /api/admin/user-management/:id/mark-deleted：全部租户档案回收，
//       回收先于 DeleteUser；IAM 失败 → 500 且 DeleteUser 0 次、档案仍 active。
//   R3  幂等：无 active 档案 → 零 IAM 回收、成员移除仍成功、审计不新增。
//   R7  网点级移除（DELETE /api/sites/:id/members/:uid）**不得**回收商户技师能力。
//   附：回收单点的损坏输入拒绝（空 user id / 缺 iam_sub）+ 无档案零 IAM。
//
// token 行格式：`#3275 NAME=<int>`（由 scripts/verify-3275.sh r1/r2/r3/r7 提取）。

import (
	"context"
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

// fakeCapIAM3275 是 beaconiam 回收相关端点的最小假实现。
//
// 覆盖：client_credentials token、逐码回收（`DELETE /users/{id}/roles/{code}`）、
// 解绑（`PUT /organizations/{org}/users/{user}/bind`，action=unbind）、
// 停用用户（`DELETE /users/{id}`）。它记录**调用顺序**，用于「先回收后解绑/停用」断言。
type fakeCapIAM3275 struct {
	mu              sync.Mutex
	server          *httptest.Server
	removeCalls     int
	removeCodes     []string
	removeOrgs      []string
	unbindCalls     int
	deleteUserCalls int
	failRemove      bool
	// removeNotFound 模拟 beaconiam 的「该能力本来就没分配」响应：
	// 404 `{"code":40404,"message":"role not assigned to user"}`（Round 1 audit Bug 2）。
	// 回收语义是「确保能力不存在」，因此客户端（#3258 services.removeFunctionalRole）
	// 必须把它当成功；假 IAM 不能恒回 200，否则测试无法暴露非幂等缺陷。
	removeNotFound bool
	// removeMissingMode 是 #3343 的两类「该 org 无此能力」404 变体（默认 "" = #3275 行为不变）：
	//   relation → 404 `{"error":"user not found in organization"}`（关系已解绑/已停用，
	//              逐码回收必须幂等成功）；
	//   unknown  → 404 `{"error":"not found"}`（非幂等文案：端点写错/网关页，必须仍 fail-closed）。
	removeMissingMode string
	removeAt          int // 逐码回收在 events 中的序号（-1 = 未发生）
	deleteUserAt      int // 停用用户在 events 中的序号（-1 = 未发生）
	events            []string
}

func newFakeCapIAM3275(t *testing.T) *fakeCapIAM3275 {
	t.Helper()
	f := &fakeCapIAM3275{removeAt: -1, deleteUserAt: -1}
	f.server = httptest.NewServer(http.HandlerFunc(f.handle))
	t.Cleanup(f.server.Close)
	services.SetIAMInternalURLForTesting(f.server.URL)
	t.Cleanup(func() { services.SetIAMInternalURLForTesting("") })
	t.Setenv("IAM_NAMESPACE", "test-ns-3275")
	t.Setenv("IAM_SECRET", "test-secret-3275")
	return f
}

func (f *fakeCapIAM3275) handle(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	path := r.URL.Path
	switch {
	case path == "/api/v1/auth/token":
		_, _ = w.Write([]byte(`{"access_token":"svc-token-3275","expires_in":7200}`))
		return
	case path == "/api/v1/perm-version/increment":
		_, _ = w.Write([]byte(`{"code":20000}`))
		return
	case strings.HasPrefix(path, "/api/v1/organizations/") && strings.HasSuffix(path, "/bind"):
		if r.Method == http.MethodPut {
			f.mu.Lock()
			f.unbindCalls++
			f.mu.Unlock()
		}
		_, _ = w.Write([]byte(`{"code":20000}`))
		return
	}

	parts := strings.Split(strings.Trim(path, "/"), "/")
	if len(parts) >= 4 && parts[1] == "v1" && parts[2] == "users" && r.Method == http.MethodDelete {
		switch {
		case len(parts) == 4: // DELETE /api/v1/users/{id} → 停用账号
			f.mu.Lock()
			f.deleteUserCalls++
			f.deleteUserAt = len(f.events)
			f.events = append(f.events, "delete_user")
			f.mu.Unlock()
			_, _ = w.Write([]byte(`{"code":20000}`))
			return
		case len(parts) == 6 && parts[4] == "roles": // DELETE /api/v1/users/{id}/roles/{code}?org_id=
			code := strings.ToLower(parts[5])
			f.mu.Lock()
			fail := f.failRemove
			notFound := f.removeNotFound
			missingMode := f.removeMissingMode
			f.mu.Unlock()
			if fail {
				w.WriteHeader(http.StatusForbidden)
				_, _ = w.Write([]byte(`{"code":40300,"message":"forbidden"}`))
				return
			}
			f.mu.Lock()
			f.removeCalls++
			f.removeCodes = append(f.removeCodes, code)
			f.removeOrgs = append(f.removeOrgs, r.URL.Query().Get("org_id"))
			if f.removeAt < 0 {
				f.removeAt = len(f.events)
			}
			f.events = append(f.events, "remove_role:"+code)
			f.mu.Unlock()
			if missingMode != "" {
				// #3343：关系已解绑/已停用 → beaconiam `First(is_active=true)` 落空返回
				// 404 `user not found in organization`；另给一个非幂等文案做负例。
				w.WriteHeader(http.StatusNotFound)
				if missingMode == "relation" {
					_, _ = w.Write([]byte(`{"error":"user not found in organization"}`))
					return
				}
				_, _ = w.Write([]byte(`{"error":"not found"}`))
				return
			}
			if notFound {
				// beaconiam permission_handler.RemoveRole：关系在、fn 未分配 → 404。
				w.WriteHeader(http.StatusNotFound)
				_, _ = w.Write([]byte(`{"code":40404,"message":"role not assigned to user"}`))
				return
			}
			_, _ = w.Write([]byte(`{"code":20000}`))
			return
		}
	}
	_, _ = w.Write([]byte(`{"code":20000}`))
}

func (f *fakeCapIAM3275) setFailRemove(fail bool) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.failRemove = fail
}

// setRemoveNotFound 切换「该能力本来就没分配」的 404 响应（幂等回收变体）。
func (f *fakeCapIAM3275) setRemoveNotFound(notFound bool) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.removeNotFound = notFound
}

// setRemoveMissingMode 切换 #3343 的两类 404 变体（"" / relation / unknown）。
// 默认 "" 时既有 #3275 用例行为与断言完全不变。
func (f *fakeCapIAM3275) setRemoveMissingMode(mode string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.removeMissingMode = mode
}

func (f *fakeCapIAM3275) snapshot() (remove int, codes []string, orgs []string, unbind, deleted int) {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.removeCalls, append([]string(nil), f.removeCodes...), append([]string(nil), f.removeOrgs...),
		f.unbindCalls, f.deleteUserCalls
}

func (f *fakeCapIAM3275) revokeBeforeDelete() int {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.removeAt < 0 || f.deleteUserAt < 0 {
		return -1
	}
	if f.removeAt < f.deleteUserAt {
		return 1
	}
	return 0
}

type capFixture3275 struct {
	db         *gorm.DB
	tenantID   string // merchants.tenant_id（命名空间 org，共享值）
	orgID      string // merchants.org_id == JWT tid == 档案 tenant_id
	merchant   models.Merchant
	adminID    string
	iam        *fakeCapIAM3275
	actorOrgID string
}

func setupCapFixture3275(t *testing.T) *capFixture3275 {
	t.Helper()
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	iam := newFakeCapIAM3275(t)

	orgID := uuid.NewString()
	namespaceOrg := uuid.NewString()
	testfixtures.SeedTenantFK(t, db, orgID, namespaceOrg)
	adminID := uuid.NewString()
	merchant := models.Merchant{
		ID: uuid.NewString(), Code: testfixtures.UniqueCode("m3275"), TenantID: namespaceOrg, OrgID: orgID,
		AdminUID: adminID, Name: "M3275-" + orgID[:8], Address: "x", ContactName: "c", ContactPhone: "1",
		Status: "active",
	}
	require.NoError(t, db.Create(&merchant).Error)
	return &capFixture3275{
		db: db, tenantID: namespaceOrg, orgID: orgID, merchant: merchant, adminID: adminID,
		iam: iam, actorOrgID: orgID,
	}
}

// seedCapUser3275 建一条本商户账号（关系角色 STAFF = 员工登录身份）。
func seedCapUser3275(t *testing.T, fx *capFixture3275, name string) models.User {
	t.Helper()
	u := models.User{
		ID: uuid.NewString(), IAMSub: uuid.NewString(), TenantID: fx.orgID, OrgID: fx.orgID,
		Username: "u3275_" + uuid.NewString()[:8], Name: name, Status: "active", Role: "STAFF",
	}
	require.NoError(t, fx.db.Create(&u).Error)
	return u
}

func seedCapProfile3275(t *testing.T, fx *capFixture3275, userID, status string) models.TechnicianProfile {
	t.Helper()
	p := models.TechnicianProfile{ID: uuid.NewString(), UserID: userID, TenantID: fx.orgID, Status: status}
	require.NoError(t, fx.db.Create(&p).Error)
	return p
}

func seedCapMember3275(t *testing.T, fx *capFixture3275, userID, role string) {
	t.Helper()
	require.NoError(t, fx.db.Create(&models.MerchantMember{
		ID: uuid.NewString(), TenantID: fx.orgID, MerchantID: fx.merchant.ID, UserID: userID,
		Role: role, Status: "active",
	}).Error)
}

func profileStatus3275(t *testing.T, db *gorm.DB, profileID string) string {
	t.Helper()
	var p models.TechnicianProfile
	require.NoError(t, db.Session(&gorm.Session{NewDB: true}).Where("id = ?", profileID).First(&p).Error)
	return p.Status
}

func revokeAuditRows3275(db *gorm.DB) int64 {
	var n int64
	db.Session(&gorm.Session{NewDB: true}).Model(&models.AuditLog{}).
		Where("action = ?", techRevokeAuditAction).Count(&n)
	return n
}

func actorMiddleware3275(fx *capFixture3275) gin.HandlerFunc {
	return func(c *gin.Context) {
		c.Request = c.Request.WithContext(testutil.TestActor{
			TenantID: fx.actorOrgID, OrgID: fx.actorOrgID, UserID: fx.adminID, Role: "OWNER",
			FunctionalRoles: []string{"merchant_admin"},
		}.InjectContext(c.Request.Context()))
		c.Next()
	}
}

func callMerchantRemove3275(t *testing.T, fx *capFixture3275, merchantID, userID string) *httptest.ResponseRecorder {
	t.Helper()
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(actorMiddleware3275(fx))
	r.DELETE("/admin/merchants/:id/members/:uid", (&MerchantMemberHandler{}).RemoveMember)
	req := httptest.NewRequest(http.MethodDelete, "/admin/merchants/"+merchantID+"/members/"+userID, nil)
	req.Header.Set("Authorization", "Bearer operator-token-3275")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w
}

func callMarkDeleted3275(t *testing.T, fx *capFixture3275, userID string) *httptest.ResponseRecorder {
	t.Helper()
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(actorMiddleware3275(fx))
	r.POST("/admin/user-management/:id/mark-deleted", (&UserManagementHandler{}).MarkDeleted)
	req := httptest.NewRequest(http.MethodPost, "/admin/user-management/"+userID+"/mark-deleted", nil)
	req.Header.Set("Authorization", "Bearer operator-token-3275")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w
}

func responseCode3275(t *testing.T, w *httptest.ResponseRecorder) int {
	t.Helper()
	var payload struct {
		Code int `json:"code"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &payload), "response: %s", w.Body.String())
	return payload.Code
}

// TestTechCapability3275MemberRemove 覆盖 R1（成功 + IAM 失败两个方向）。
func TestTechCapability3275MemberRemove(t *testing.T) {
	fx := setupCapFixture3275(t)

	// 双能力账号：员工关系 + 商户直属成员行 + active 技师档案 + fn 并集。
	user := seedCapUser3275(t, fx, "员工兼技师")
	seedCapMember3275(t, fx, user.ID, "merchant_staff")
	profile := seedCapProfile3275(t, fx, user.ID, "active")
	require.NoError(t, fx.db.Model(&models.User{}).Where("id = ?", user.ID).
		Update("role", services.RoleRepairTechnician).Error)

	w := callMerchantRemove3275(t, fx, fx.merchant.ID, user.ID)
	require.Equal(t, http.StatusOK, w.Code, "body=%s", w.Body.String())

	removeCalls, codes, orgs, unbindCalls, _ := fx.iam.snapshot()
	codeOK := 0
	staffRemoved := 0
	for i, code := range codes {
		if code == services.RoleRepairTechnician && orgs[i] == fx.orgID {
			codeOK = 1
		}
		if code == services.RoleMerchantStaff {
			staffRemoved = 1
		}
	}
	staffPreserved := 0
	if staffRemoved == 0 && removeCalls == 1 {
		staffPreserved = 1
	}
	profileInactive := 0
	if profileStatus3275(t, fx.db, profile.ID) == "inactive" {
		profileInactive = 1
	}
	auditRows := revokeAuditRows3275(fx.db)
	var userAfter models.User
	require.NoError(t, fx.db.Session(&gorm.Session{NewDB: true}).Where("id = ?", user.ID).First(&userAfter).Error)
	mirrorReconciled := 0
	if userAfter.Role != services.RoleRepairTechnician {
		mirrorReconciled = 1
	}
	var memberRows int64
	fx.db.Session(&gorm.Session{NewDB: true}).Model(&models.MerchantMember{}).
		Where("merchant_id = ? AND user_id = ?", fx.merchant.ID, user.ID).Count(&memberRows)

	// 负例：IAM 逐码回收 403 → 500，且档案仍 active、未解绑、成员行仍在。
	failing := seedCapUser3275(t, fx, "回收失败账号")
	seedCapMember3275(t, fx, failing.ID, "merchant_staff")
	failingProfile := seedCapProfile3275(t, fx, failing.ID, "active")
	_, _, _, unbindBeforeFail, _ := fx.iam.snapshot()
	fx.iam.setFailRemove(true)
	wFail := callMerchantRemove3275(t, fx, fx.merchant.ID, failing.ID)
	_, _, _, unbindAfterFail, _ := fx.iam.snapshot()
	failHTTP := wFail.Code
	failCode := responseCode3275(t, wFail)
	profileActiveAfterFail := 0
	if profileStatus3275(t, fx.db, failingProfile.ID) == "active" {
		profileActiveAfterFail = 1
	}
	var memberRowsAfterFail int64
	fx.db.Session(&gorm.Session{NewDB: true}).Model(&models.MerchantMember{}).
		Where("merchant_id = ? AND user_id = ?", fx.merchant.ID, failing.ID).Count(&memberRowsAfterFail)
	failUnbindCalls := unbindAfterFail - unbindBeforeFail

	// 变体（Round 1 audit Bug 2）：目标 org 本来就没有 fn（beaconiam 404
	// `role not assigned to user`）→ 回收必须**幂等成功**：成员移除仍 200、
	// 档案转 inactive、不得出现 500（存量残差/重试路径）。
	missing := seedCapUser3275(t, fx, "能力已缺失账号")
	seedCapMember3275(t, fx, missing.ID, "merchant_staff")
	missingProfile := seedCapProfile3275(t, fx, missing.ID, "active")
	fx.iam.setFailRemove(false)
	fx.iam.setRemoveNotFound(true)
	wMissing := callMerchantRemove3275(t, fx, fx.merchant.ID, missing.ID)
	fx.iam.setRemoveNotFound(false)
	missingHTTP := wMissing.Code
	missingProfileInactive := 0
	if profileStatus3275(t, fx.db, missingProfile.ID) == "inactive" {
		missingProfileInactive = 1
	}
	var missingMemberRows int64
	fx.db.Session(&gorm.Session{NewDB: true}).Model(&models.MerchantMember{}).
		Where("merchant_id = ? AND user_id = ?", fx.merchant.ID, missing.ID).Count(&missingMemberRows)

	t.Logf("#3275 MEMBER_REMOVE_FN_REMOVE_CALLS=%d", removeCalls)
	t.Logf("#3275 MEMBER_REMOVE_CODE_OK=%d", codeOK)
	t.Logf("#3275 MEMBER_REMOVE_STAFF_PRESERVED=%d", staffPreserved)
	t.Logf("#3275 MEMBER_REMOVE_PROFILE_INACTIVE=%d", profileInactive)
	t.Logf("#3275 MEMBER_REMOVE_AUDIT_ROWS=%d", auditRows)
	t.Logf("#3275 MEMBER_REMOVE_MIRROR_RECONCILED=%d", mirrorReconciled)
	t.Logf("#3275 MEMBER_REMOVE_UNBIND_CALLS=%d", unbindCalls)
	t.Logf("#3275 MEMBER_REMOVE_MEMBER_ROWS=%d", memberRows)
	t.Logf("#3275 MEMBER_REMOVE_IAM_FAIL_HTTP=%d", failHTTP)
	t.Logf("#3275 MEMBER_REMOVE_IAM_FAIL_CODE=%d", failCode)
	t.Logf("#3275 MEMBER_REMOVE_IAM_FAIL_PROFILE_ACTIVE=%d", profileActiveAfterFail)
	t.Logf("#3275 MEMBER_REMOVE_IAM_FAIL_UNBIND_CALLS=%d", failUnbindCalls)
	t.Logf("#3275 MEMBER_REMOVE_IAM_FAIL_MEMBER_ROWS=%d", memberRowsAfterFail)
	t.Logf("#3275 MEMBER_REMOVE_FN_MISSING_HTTP=%d", missingHTTP)
	t.Logf("#3275 MEMBER_REMOVE_FN_MISSING_PROFILE_INACTIVE=%d", missingProfileInactive)
	t.Logf("#3275 MEMBER_REMOVE_FN_MISSING_MEMBER_ROWS=%d", missingMemberRows)

	assert.Equal(t, 1, removeCalls, "只回收一条能力")
	assert.Equal(t, 1, codeOK, "回收的码必须是 repair_technician 且锚定本商户 org")
	assert.Equal(t, 1, staffPreserved, "merchant_staff 必须保留（不得误删）")
	assert.Equal(t, 1, profileInactive, "档案必须置 inactive")
	assert.EqualValues(t, 1, auditRows, "回收审计恰好 1 行")
	assert.Equal(t, 1, mirrorReconciled, "users.role 镜像必须收敛")
	assert.Equal(t, 1, unbindCalls, "成员解绑仍需执行")
	assert.EqualValues(t, 0, memberRows, "成员行应删除")
	assert.Equal(t, http.StatusInternalServerError, failHTTP)
	assert.Equal(t, 50000, failCode)
	assert.Equal(t, 1, profileActiveAfterFail, "IAM 失败时档案必须保持 active（零本地变更）")
	assert.Equal(t, 0, failUnbindCalls, "IAM 失败时不得解绑")
	assert.EqualValues(t, 1, memberRowsAfterFail, "IAM 失败时成员行必须保留")
	// 幂等变体：fn 已缺失（404 role not assigned）不得把成员移除卡成 500。
	assert.Equal(t, http.StatusOK, missingHTTP, "fn 已缺失时必须成功（404 视为回收完成）")
	assert.Equal(t, 1, missingProfileInactive, "fn 已缺失时档案仍必须转 inactive")
	assert.EqualValues(t, 0, missingMemberRows, "fn 已缺失时成员行仍应删除")
}

// TestTechCapability3275AccountDisable 覆盖 R2（成功 + IAM 失败两个方向）。
func TestTechCapability3275AccountDisable(t *testing.T) {
	fx := setupCapFixture3275(t)

	user := seedCapUser3275(t, fx, "待停用技师")
	profile := seedCapProfile3275(t, fx, user.ID, "active")

	w := callMarkDeleted3275(t, fx, user.ID)
	require.Equal(t, http.StatusOK, w.Code, "body=%s", w.Body.String())

	removeCalls, codes, orgs, _, deleteCalls := fx.iam.snapshot()
	codeOK := 0
	for i, code := range codes {
		if code == services.RoleRepairTechnician && orgs[i] == fx.orgID {
			codeOK = 1
		}
	}
	profileInactive := 0
	if profileStatus3275(t, fx.db, profile.ID) == "inactive" {
		profileInactive = 1
	}
	revokeBefore := fx.iam.revokeBeforeDelete()
	var userAfter models.User
	require.NoError(t, fx.db.Session(&gorm.Session{NewDB: true}).Where("id = ?", user.ID).First(&userAfter).Error)
	userDisabled := 0
	if userAfter.Status == "inactive" {
		userDisabled = 1
	}

	// 负例：IAM 回收 403 → 500，且 DeleteUser 未被调用、档案仍 active。
	failing := seedCapUser3275(t, fx, "停用失败账号")
	failingProfile := seedCapProfile3275(t, fx, failing.ID, "active")
	_, _, _, _, deleteBefore := fx.iam.snapshot()
	fx.iam.setFailRemove(true)
	wFail := callMarkDeleted3275(t, fx, failing.ID)
	_, _, _, _, deleteAfter := fx.iam.snapshot()
	failHTTP := wFail.Code
	failCode := responseCode3275(t, wFail)
	deleteUserCalls := deleteAfter - deleteBefore
	profileActiveAfterFail := 0
	if profileStatus3275(t, fx.db, failingProfile.ID) == "active" {
		profileActiveAfterFail = 1
	}
	var failUser models.User
	require.NoError(t, fx.db.Session(&gorm.Session{NewDB: true}).Where("id = ?", failing.ID).First(&failUser).Error)
	failUserStillActive := 0
	if failUser.Status == "active" {
		failUserStillActive = 1
	}

	// 变体（Round 1 audit Bug 2）：该 org 已无 fn（beaconiam 404 role not assigned）
	// → 停用必须成功（幂等），不得把账号停用永久卡成 500。
	missing := seedCapUser3275(t, fx, "停用且能力已缺失账号")
	missingProfile := seedCapProfile3275(t, fx, missing.ID, "active")
	fx.iam.setFailRemove(false)
	fx.iam.setRemoveNotFound(true)
	wMissing := callMarkDeleted3275(t, fx, missing.ID)
	fx.iam.setRemoveNotFound(false)
	missingHTTP := wMissing.Code
	missingProfileInactive := 0
	if profileStatus3275(t, fx.db, missingProfile.ID) == "inactive" {
		missingProfileInactive = 1
	}
	var missingUser models.User
	require.NoError(t, fx.db.Session(&gorm.Session{NewDB: true}).Where("id = ?", missing.ID).First(&missingUser).Error)
	missingUserDisabled := 0
	if missingUser.Status == "inactive" {
		missingUserDisabled = 1
	}

	t.Logf("#3275 DISABLE_FN_REMOVE_CALLS=%d", removeCalls)
	t.Logf("#3275 DISABLE_CODE_OK=%d", codeOK)
	t.Logf("#3275 DISABLE_REVOKE_BEFORE_DELETE=%d", revokeBefore)
	t.Logf("#3275 DISABLE_PROFILE_INACTIVE=%d", profileInactive)
	t.Logf("#3275 DISABLE_DELETE_USER_CALLS=%d", deleteCalls)
	t.Logf("#3275 DISABLE_USER_STATUS_INACTIVE=%d", userDisabled)
	t.Logf("#3275 DISABLE_IAM_FAIL_HTTP=%d", failHTTP)
	t.Logf("#3275 DISABLE_IAM_FAIL_CODE=%d", failCode)
	t.Logf("#3275 DISABLE_IAM_FAIL_DELETE_USER_CALLS=%d", deleteUserCalls)
	t.Logf("#3275 DISABLE_IAM_FAIL_PROFILE_ACTIVE=%d", profileActiveAfterFail)
	t.Logf("#3275 DISABLE_IAM_FAIL_USER_ACTIVE=%d", failUserStillActive)
	t.Logf("#3275 DISABLE_FN_MISSING_HTTP=%d", missingHTTP)
	t.Logf("#3275 DISABLE_FN_MISSING_PROFILE_INACTIVE=%d", missingProfileInactive)
	t.Logf("#3275 DISABLE_FN_MISSING_USER_STATUS_INACTIVE=%d", missingUserDisabled)

	assert.Equal(t, 1, removeCalls)
	assert.Equal(t, 1, codeOK)
	assert.Equal(t, 1, revokeBefore, "必须【先】回收能力、【后】停用账号")
	assert.Equal(t, 1, profileInactive)
	assert.Equal(t, 1, deleteCalls)
	assert.Equal(t, 1, userDisabled)
	assert.Equal(t, http.StatusInternalServerError, failHTTP)
	assert.Equal(t, 50000, failCode)
	assert.Equal(t, 0, deleteUserCalls, "回收失败时不得调用 DeleteUser")
	assert.Equal(t, 1, profileActiveAfterFail, "回收失败时档案必须保持 active")
	assert.Equal(t, 1, failUserStillActive, "回收失败时账号必须保持 active")
	// 幂等变体：fn 已缺失时停用必须成功，且本地照常收敛。
	assert.Equal(t, http.StatusOK, missingHTTP, "fn 已缺失时必须成功（404 视为回收完成）")
	assert.Equal(t, 1, missingProfileInactive, "fn 已缺失时档案仍必须转 inactive")
	assert.Equal(t, 1, missingUserDisabled, "fn 已缺失时账号仍必须停用")
}

// TestTechCapability3275Idempotent 覆盖 R3：无 active 档案 → 零 IAM 回收。
func TestTechCapability3275Idempotent(t *testing.T) {
	fx := setupCapFixture3275(t)

	user := seedCapUser3275(t, fx, "已停用技师")
	seedCapMember3275(t, fx, user.ID, "merchant_staff")
	profile := seedCapProfile3275(t, fx, user.ID, "inactive")

	w := callMerchantRemove3275(t, fx, fx.merchant.ID, user.ID)
	require.Equal(t, http.StatusOK, w.Code, "body=%s", w.Body.String())

	removeCalls, _, _, unbindCalls, _ := fx.iam.snapshot()
	auditRows := revokeAuditRows3275(fx.db)
	var memberRows int64
	fx.db.Session(&gorm.Session{NewDB: true}).Model(&models.MerchantMember{}).
		Where("merchant_id = ? AND user_id = ?", fx.merchant.ID, user.ID).Count(&memberRows)
	statusKept := 0
	if profileStatus3275(t, fx.db, profile.ID) == "inactive" {
		statusKept = 1
	}

	t.Logf("#3275 IDEMPOTENT_FN_REMOVE_CALLS=%d", removeCalls)
	t.Logf("#3275 IDEMPOTENT_UNBIND_CALLS=%d", unbindCalls)
	t.Logf("#3275 IDEMPOTENT_AUDIT_ROWS=%d", auditRows)
	t.Logf("#3275 IDEMPOTENT_HTTP=%d", w.Code)
	t.Logf("#3275 IDEMPOTENT_MEMBER_ROWS=%d", memberRows)
	t.Logf("#3275 IDEMPOTENT_PROFILE_STATUS_KEPT=%d", statusKept)

	assert.Equal(t, 0, removeCalls, "无 active 档案时不得调用 IAM 回收")
	assert.Equal(t, 1, unbindCalls, "成员移除仍需解绑")
	assert.EqualValues(t, 0, auditRows, "未回收能力不得写回收审计")
	assert.Equal(t, http.StatusOK, w.Code)
	assert.EqualValues(t, 0, memberRows)
	assert.Equal(t, 1, statusKept)
}

// TestTechCapability3275SiteRemoveNegative 覆盖 R7：网点级移除不得回收商户技师能力。
func TestTechCapability3275SiteRemoveNegative(t *testing.T) {
	fx := setupCapFixture3275(t)

	siteID := uuid.NewString()
	require.NoError(t, fx.db.Create(&models.Site{
		ID: siteID, TenantID: fx.orgID, OrgID: uuid.NewString(),
		Name: "S3275-" + siteID[:8], Type: "store", Status: "active",
	}).Error)
	user := seedCapUser3275(t, fx, "网点员工兼技师")
	testfixtures.SeedUserFK(t, fx.db, user.ID, fx.orgID, fx.orgID)
	require.NoError(t, fx.db.Create(&models.SiteMember{
		ID: uuid.NewString(), TenantID: fx.orgID, SiteID: siteID, UserID: user.ID,
		Role: "site_member", Status: "active",
	}).Error)
	profile := seedCapProfile3275(t, fx, user.ID, "active")

	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(actorMiddleware3275(fx))
	r.DELETE("/sites/:id/members/:uid", (&SiteMemberHandler{}).RemoveMember)
	req := httptest.NewRequest(http.MethodDelete, "/sites/"+siteID+"/members/"+user.ID, nil)
	req.Header.Set("Authorization", "Bearer operator-token-3275")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	require.Equal(t, http.StatusOK, w.Code, "body=%s", w.Body.String())

	removeCalls, _, _, _, _ := fx.iam.snapshot()
	profileActive := 0
	if profileStatus3275(t, fx.db, profile.ID) == "active" {
		profileActive = 1
	}
	var memberRows int64
	fx.db.Session(&gorm.Session{NewDB: true}).Model(&models.SiteMember{}).
		Where("site_id = ? AND user_id = ?", siteID, user.ID).Count(&memberRows)

	t.Logf("#3275 SITE_REMOVE_FN_REMOVE_CALLS=%d", removeCalls)
	t.Logf("#3275 SITE_REMOVE_PROFILE_ACTIVE=%d", profileActive)
	t.Logf("#3275 SITE_REMOVE_MEMBER_ROWS=%d", memberRows)

	assert.Equal(t, 0, removeCalls, "网点级移除不得回收商户级技师能力")
	assert.Equal(t, 1, profileActive, "档案必须保持 active")
	assert.EqualValues(t, 0, memberRows, "网点成员行应删除")
}

// TestTechCapability3275RevokeHelperGuards 覆盖回收单点的损坏输入拒绝与零调用分支。
func TestTechCapability3275RevokeHelperGuards(t *testing.T) {
	fx := setupCapFixture3275(t)

	// 空 user id → 错误。
	_, errEmpty := revokeTechnicianCapability(capCtx3275(t, fx), fx.db, technicianRevoke{Source: techRevokeSourceMemberRemove})
	// 无档案用户 → (0, nil) 且零 IAM。
	noProfile := seedCapUser3275(t, fx, "无档案用户")
	nNoProfile, errNoProfile := revokeTechnicianCapability(capCtx3275(t, fx), fx.db, technicianRevoke{
		TenantID: fx.orgID, UserID: noProfile.ID, Source: techRevokeSourceMemberRemove,
	})
	removeAfterNoProfile, _, _, _, _ := fx.iam.snapshot()
	// 有档案但缺 iam_sub → 错误，零 IAM、零本地写入。
	noSub := models.User{
		ID: uuid.NewString(), TenantID: fx.orgID, OrgID: fx.orgID,
		Username: "u3275_nosub_" + uuid.NewString()[:6], Name: "缺 IAM 绑定", Status: "active", Role: "STAFF",
	}
	require.NoError(t, fx.db.Create(&noSub).Error)
	noSubProfile := seedCapProfile3275(t, fx, noSub.ID, "active")
	_, errNoSub := revokeTechnicianCapability(capCtx3275(t, fx), fx.db, technicianRevoke{
		TenantID: fx.orgID, UserID: noSub.ID, Source: techRevokeSourceMemberRemove,
	})
	removeAfterNoSub, _, _, _, _ := fx.iam.snapshot()
	noSubStillActive := 0
	if profileStatus3275(t, fx.db, noSubProfile.ID) == "active" {
		noSubStillActive = 1
	}

	emptyRejected := 0
	if errEmpty != nil {
		emptyRejected = 1
	}
	noSubRejected := 0
	if errNoSub != nil {
		noSubRejected = 1
	}
	noProfileZero := 0
	if errNoProfile == nil && nNoProfile == 0 {
		noProfileZero = 1
	}

	t.Logf("#3275 GUARD_EMPTY_USER_REJECTED=%d", emptyRejected)
	t.Logf("#3275 GUARD_NO_PROFILE_ZERO=%d", noProfileZero)
	t.Logf("#3275 GUARD_NO_PROFILE_FN_REMOVE_CALLS=%d", removeAfterNoProfile)
	t.Logf("#3275 GUARD_NO_IAM_SUB_REJECTED=%d", noSubRejected)
	t.Logf("#3275 GUARD_NO_IAM_SUB_FN_REMOVE_CALLS=%d", removeAfterNoSub-removeAfterNoProfile)
	t.Logf("#3275 GUARD_NO_IAM_SUB_PROFILE_ACTIVE=%d", noSubStillActive)

	assert.Equal(t, 1, emptyRejected)
	assert.Equal(t, 1, noProfileZero)
	assert.Equal(t, 0, removeAfterNoProfile)
	assert.Equal(t, 1, noSubRejected)
	assert.Equal(t, 0, removeAfterNoSub-removeAfterNoProfile)
	assert.Equal(t, 1, noSubStillActive)
}

// capCtx3275 构造带身份 claims 的 context（审计 user_id 依赖它）。
func capCtx3275(t *testing.T, fx *capFixture3275) context.Context {
	t.Helper()
	return testutil.TestActor{
		TenantID: fx.orgID, OrgID: fx.orgID, UserID: fx.adminID, Role: "OWNER",
		FunctionalRoles: []string{"merchant_admin"},
	}.InjectContext(context.Background())
}
