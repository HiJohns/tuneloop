package handlers

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gorm.io/gorm"

	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/testutil"
)

// #3301: 人员管理编辑组织昵称（本商户生效）——真实 PG 测试（setupPersonnel2065 世界）。

type orgNicknameResp3301 struct {
	Code    int                    `json:"code"`
	Message string                 `json:"message"`
	Error   string                 `json:"error"`
	Data    map[string]interface{} `json:"data"`
}

func boolInt3301(v bool) int {
	if v {
		return 1
	}
	return 0
}

func adminBits3301() int64 {
	return int64((1 << middleware.SysPermUserUpdate) | (1 << middleware.SysPermUserList))
}

func orgNicknameActor3301(tenantID, userID string, sysPerm int64) testutil.TestActor {
	return testutil.TestActor{
		TenantID: tenantID,
		OrgID:    tenantID,
		UserID:   userID,
		Role:     "ADMIN",
		SysPerm:  sysPerm,
	}
}

func newOrgNicknameRouter3301(actor testutil.TestActor, staff *UserStaffHandler) *gin.Engine {
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	r.PUT("/api/users/:id", middleware.RequireSysPerm(middleware.SysPermUserUpdate), staff.UpdateUser)
	r.GET("/api/admin/staff/:id", middleware.RequireSysPerm(middleware.SysPermUserList), staff.GetStaffUser)
	return r
}

func doOrgNicknameJSON3301(t *testing.T, r *gin.Engine, method, path string, body map[string]interface{}) (*httptest.ResponseRecorder, orgNicknameResp3301) {
	t.Helper()
	var reader *bytes.Reader
	if body != nil {
		raw, err := json.Marshal(body)
		require.NoError(t, err)
		reader = bytes.NewReader(raw)
	} else {
		reader = bytes.NewReader(nil)
	}
	req := httptest.NewRequest(method, path, reader)
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	var resp orgNicknameResp3301
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &resp), w.Body.String())
	return w, resp
}

func loadOrgNicknameProfiles3301(t *testing.T, db *gorm.DB, userID string) []models.TenantUserProfile {
	t.Helper()
	var rows []models.TenantUserProfile
	require.NoError(t, db.Where("user_id = ?", userID).Order("tenant_id ASC").Find(&rows).Error)
	return rows
}

func loadOrgNicknameAudits3301(t *testing.T, db *gorm.DB, targetUserID string) []models.AuditLog {
	t.Helper()
	var logs []models.AuditLog
	require.NoError(t, db.Where(
		"action = ? AND resource_type = ? AND resource_id = ?",
		"user.org_nickname_update", "user", targetUserID,
	).Order("created_at ASC, id ASC").Find(&logs).Error)
	return logs
}

func auditDetails3301(t *testing.T, log models.AuditLog) map[string]interface{} {
	t.Helper()
	require.NotNil(t, log.Details)
	var details map[string]interface{}
	require.NoError(t, json.Unmarshal([]byte(*log.Details), &details))
	return details
}

// R1: 设置/清空组织昵称、审计 from→to、个人资料零污染、幂等重复同值。
func TestUpdateOrgNicknameSetClearAudit3301(t *testing.T) {
	_, f := setupPersonnel2065(t)
	db := database.GetDB()
	require.NoError(t, db.Model(&models.User{}).Where("id = ?", f.siteMemberA).
		Updates(map[string]interface{}{"nickname": "个人昵称"}).Error)
	var before models.User
	require.NoError(t, db.First(&before, "id = ?", f.siteMemberA).Error)

	handler := &UserStaffHandler{}
	r := newOrgNicknameRouter3301(orgNicknameActor3301(f.tid, f.merchantAdmin, adminBits3301()), handler)

	// 设置
	w, resp := doOrgNicknameJSON3301(t, r, http.MethodPut, "/api/users/"+f.siteMemberA,
		map[string]interface{}{"org_nickname": "张三（东城店）"})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	require.Equal(t, 20000, resp.Code)

	rows := loadOrgNicknameProfiles3301(t, db, f.siteMemberA)
	setOK := len(rows) == 1 && rows[0].TenantID == f.tid && rows[0].Nickname == "张三（东城店）"

	var afterSet models.User
	require.NoError(t, db.First(&afterSet, "id = ?", f.siteMemberA).Error)
	nameOK := afterSet.Name == before.Name && afterSet.Name == "网点A成员"
	nicknameOK := afterSet.Nickname == before.Nickname && afterSet.Nickname == "个人昵称"

	// 重复同值 → 幂等（不写、不产生第二条审计）
	w, resp = doOrgNicknameJSON3301(t, r, http.MethodPut, "/api/users/"+f.siteMemberA,
		map[string]interface{}{"org_nickname": "张三（东城店）"})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	require.Equal(t, 20000, resp.Code)
	idempotentOK := len(loadOrgNicknameAudits3301(t, db, f.siteMemberA)) == 1

	// 清空
	w, resp = doOrgNicknameJSON3301(t, r, http.MethodPut, "/api/users/"+f.siteMemberA,
		map[string]interface{}{"org_nickname": ""})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	require.Equal(t, 20000, resp.Code)
	clearedOK := len(loadOrgNicknameProfiles3301(t, db, f.siteMemberA)) == 0

	logs := loadOrgNicknameAudits3301(t, db, f.siteMemberA)
	hasSetAudit, hasClearAudit := false, false
	for _, auditLog := range logs {
		details := auditDetails3301(t, auditLog)
		common := auditLog.TenantID == f.tid && auditLog.UserID == f.merchantAdmin &&
			details["tenant_id"] == f.tid && details["target_user_id"] == f.siteMemberA
		if common && details["from"] == "" && details["to"] == "张三（东城店）" {
			hasSetAudit = true
		}
		if common && details["from"] == "张三（东城店）" && details["to"] == "" {
			hasClearAudit = true
		}
	}
	auditFromToOK := len(logs) == 2 && hasSetAudit && hasClearAudit

	fmt.Printf("R1_ORG_NICKNAME_SET=%d\n", boolInt3301(setOK))
	fmt.Printf("R1_ORG_NICKNAME_CLEARED=%d\n", boolInt3301(clearedOK))
	fmt.Printf("R1_AUDIT_FROM_TO=%d\n", boolInt3301(auditFromToOK))
	fmt.Printf("R1_AUDIT_IDEMPOTENT=%d\n", boolInt3301(idempotentOK))
	fmt.Printf("R1_USERS_NAME_UNCHANGED=%d\n", boolInt3301(nameOK))
	fmt.Printf("R1_USERS_NICKNAME_UNCHANGED=%d\n", boolInt3301(nicknameOK))

	assert.True(t, setOK, "组织昵称应写入 tenant_user_profiles")
	assert.True(t, clearedOK, "空串应删除该租户昵称行")
	assert.True(t, auditFromToOK, "审计应记录 from/to/tenant/target/operator")
	assert.True(t, idempotentOK, "重复同值不应新增审计")
	assert.True(t, nameOK, "users.name 必须保持不变")
	assert.True(t, nicknameOK, "users.nickname 必须保持不变")
}

// R1: 缺字段（org_nickname 未提交）不得清空既有组织昵称。
func TestUpdateOrgNicknameOmittedUnchanged3301(t *testing.T) {
	_, f := setupPersonnel2065(t)
	db := database.GetDB()
	handler := &UserStaffHandler{}
	r := newOrgNicknameRouter3301(orgNicknameActor3301(f.tid, f.merchantAdmin, adminBits3301()), handler)

	w, resp := doOrgNicknameJSON3301(t, r, http.MethodPut, "/api/users/"+f.siteMemberA,
		map[string]interface{}{"org_nickname": "保留昵称"})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	require.Equal(t, 20000, resp.Code)
	auditsBefore := len(loadOrgNicknameAudits3301(t, db, f.siteMemberA))

	// 只提交 name/position（无 org_nickname 键）
	w, resp = doOrgNicknameJSON3301(t, r, http.MethodPut, "/api/users/"+f.siteMemberA,
		map[string]interface{}{"name": "网点A成员（改）", "position": "前台"})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	require.Equal(t, 20000, resp.Code)

	rows := loadOrgNicknameProfiles3301(t, db, f.siteMemberA)
	auditsAfter := len(loadOrgNicknameAudits3301(t, db, f.siteMemberA))
	omittedOK := len(rows) == 1 && rows[0].Nickname == "保留昵称" && auditsAfter == auditsBefore

	fmt.Printf("R1_OMITTED_KEEPS_ORG_NICKNAME=%d\n", boolInt3301(omittedOK))
	assert.True(t, omittedOK, "未提交 org_nickname 时既有组织昵称必须保持不变且无新审计")
}

// R2: 校验——超长拒绝、64 边界通过、控制字符/纯空白拒绝、拒绝时零写入。
func TestUpdateOrgNicknameValidation3301(t *testing.T) {
	_, f := setupPersonnel2065(t)
	db := database.GetDB()
	var before models.User
	require.NoError(t, db.First(&before, "id = ?", f.siteMemberA).Error)

	handler := &UserStaffHandler{}
	r := newOrgNicknameRouter3301(orgNicknameActor3301(f.tid, f.merchantAdmin, adminBits3301()), handler)

	w, resp := doOrgNicknameJSON3301(t, r, http.MethodPut, "/api/users/"+f.siteMemberA,
		map[string]interface{}{"org_nickname": strings.Repeat("昵", 65)})
	tooLongOK := w.Code == http.StatusBadRequest && resp.Code == 40002 && resp.Error == "org_nickname_too_long"

	w, resp = doOrgNicknameJSON3301(t, r, http.MethodPut, "/api/users/"+f.siteMemberA,
		map[string]interface{}{"org_nickname": "正常\n昵称"})
	controlOK := w.Code == http.StatusBadRequest && resp.Code == 40002 && resp.Error == "org_nickname_invalid"

	w, resp = doOrgNicknameJSON3301(t, r, http.MethodPut, "/api/users/"+f.siteMemberA,
		map[string]interface{}{"org_nickname": "   "})
	whitespaceOK := w.Code == http.StatusBadRequest && resp.Code == 40002 && resp.Error == "org_nickname_invalid"

	var afterReject models.User
	require.NoError(t, db.First(&afterReject, "id = ?", f.siteMemberA).Error)
	nothingWrittenOK := len(loadOrgNicknameProfiles3301(t, db, f.siteMemberA)) == 0 &&
		len(loadOrgNicknameAudits3301(t, db, f.siteMemberA)) == 0 &&
		afterReject.Name == before.Name && afterReject.Nickname == before.Nickname

	boundaryValue := strings.Repeat("好", 64)
	w, resp = doOrgNicknameJSON3301(t, r, http.MethodPut, "/api/users/"+f.siteMemberA,
		map[string]interface{}{"org_nickname": boundaryValue})
	rows := loadOrgNicknameProfiles3301(t, db, f.siteMemberA)
	boundaryOK := w.Code == http.StatusOK && resp.Code == 20000 &&
		len(rows) == 1 && rows[0].Nickname == boundaryValue

	fmt.Printf("R2_TOO_LONG_REJECTED=%d\n", boolInt3301(tooLongOK))
	fmt.Printf("R2_BOUNDARY_64_ACCEPTED=%d\n", boolInt3301(boundaryOK))
	fmt.Printf("R2_CONTROL_CHAR_REJECTED=%d\n", boolInt3301(controlOK))
	fmt.Printf("R2_WHITESPACE_ONLY_REJECTED=%d\n", boolInt3301(whitespaceOK))
	fmt.Printf("R2_NOTHING_WRITTEN_ON_REJECT=%d\n", boolInt3301(nothingWrittenOK))

	assert.True(t, tooLongOK, "65 rune 必须 400 + org_nickname_too_long")
	assert.True(t, controlOK, "控制字符必须 400 + org_nickname_invalid")
	assert.True(t, whitespaceOK, "纯空白必须 400 + org_nickname_invalid")
	assert.True(t, nothingWrittenOK, "校验拒绝时不得写入 profile/审计/users")
	assert.True(t, boundaryOK, "64 rune 必须接受并落库")
}

// R3: 多租户隔离（同一用户两商户各一套昵称）+ 详情回显 + 未设空串。
func TestUpdateOrgNicknameTenantIsolation3301(t *testing.T) {
	_, f := setupPersonnel2065(t)
	db := database.GetDB()

	// 同一用户在第二个商户（otherTid）也有成员关系，使其对 B 商户管理员可见。
	siteBID := uuid.New().String()
	require.NoError(t, db.Create(&models.Site{
		ID: siteBID, TenantID: f.otherTid, OrgID: f.otherTid, Name: "他商户网点B", Type: "normal", Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.SiteMember{
		TenantID: f.otherTid, SiteID: siteBID, UserID: f.siteMemberA,
		Role: "site_member", Roles: []string{"site_member"}, Status: "active",
	}).Error)

	handler := &UserStaffHandler{}
	rA := newOrgNicknameRouter3301(orgNicknameActor3301(f.tid, f.merchantAdmin, adminBits3301()), handler)
	rB := newOrgNicknameRouter3301(orgNicknameActor3301(f.otherTid, f.otherTenantUser, adminBits3301()), handler)

	// 未设时详情返回空串
	w, respA := doOrgNicknameJSON3301(t, rA, http.MethodGet, "/api/admin/staff/"+f.siteMemberA, nil)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	emptyOK := respA.Code == 20000 && respA.Data["org_nickname"] == ""

	// 商户 A 设置 → 商户 B 设置
	w, respA = doOrgNicknameJSON3301(t, rA, http.MethodPut, "/api/users/"+f.siteMemberA,
		map[string]interface{}{"org_nickname": "A店昵称"})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	require.Equal(t, 20000, respA.Code)

	w, respB := doOrgNicknameJSON3301(t, rB, http.MethodPut, "/api/users/"+f.siteMemberA,
		map[string]interface{}{"org_nickname": "B店昵称"})
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	require.Equal(t, 20000, respB.Code)

	rows := loadOrgNicknameProfiles3301(t, db, f.siteMemberA)
	byTenant := map[string]string{}
	for _, row := range rows {
		byTenant[row.TenantID] = row.Nickname
	}
	rowUnchangedOK := byTenant[f.tid] == "A店昵称"
	rowSeparateOK := len(rows) == 2 && byTenant[f.tid] == "A店昵称" && byTenant[f.otherTid] == "B店昵称"

	// 各自详情回显各自租户值
	w, respA = doOrgNicknameJSON3301(t, rA, http.MethodGet, "/api/admin/staff/"+f.siteMemberA, nil)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	prefillAOK := respA.Code == 20000 && respA.Data["org_nickname"] == "A店昵称"

	w, respB = doOrgNicknameJSON3301(t, rB, http.MethodGet, "/api/admin/staff/"+f.siteMemberA, nil)
	require.Equal(t, http.StatusOK, w.Code, w.Body.String())
	prefillBOK := respB.Code == 20000 && respB.Data["org_nickname"] == "B店昵称"

	fmt.Printf("R3_TENANT_A_PREFILL=%d\n", boolInt3301(prefillAOK))
	fmt.Printf("R3_TENANT_B_PREFILL=%d\n", boolInt3301(prefillBOK))
	fmt.Printf("R3_TENANT_A_ROW_UNCHANGED=%d\n", boolInt3301(rowUnchangedOK))
	fmt.Printf("R3_TENANT_B_ROW_SEPARATE=%d\n", boolInt3301(rowSeparateOK))
	fmt.Printf("R3_DETAIL_EMPTY_WHEN_UNSET=%d\n", boolInt3301(emptyOK))

	assert.True(t, emptyOK, "未设组织昵称时详情 org_nickname 应为空串")
	assert.True(t, rowUnchangedOK, "B 商户写入不得覆盖 A 商户昵称行")
	assert.True(t, rowSeparateOK, "同一用户两商户应各有独立 nickname 行")
	assert.True(t, prefillAOK, "A 详情应回显 A 店昵称")
	assert.True(t, prefillBOK, "B 详情应回显 B 店昵称")
}

// R3: 权限——无 user:update(bit18) → 403/40303 且零写入；有 bit18 → 200。
func TestUpdateOrgNicknamePermission3301(t *testing.T) {
	_, f := setupPersonnel2065(t)
	db := database.GetDB()
	handler := &UserStaffHandler{}

	noUpdateBits := int64(1 << middleware.SysPermUserList)
	rDenied := newOrgNicknameRouter3301(orgNicknameActor3301(f.tid, f.merchantAdmin, noUpdateBits), handler)
	w, resp := doOrgNicknameJSON3301(t, rDenied, http.MethodPut, "/api/users/"+f.siteMemberA,
		map[string]interface{}{"org_nickname": "应被拒绝"})
	deniedOK := w.Code == http.StatusForbidden && resp.Code == 40303 &&
		len(loadOrgNicknameProfiles3301(t, db, f.siteMemberA)) == 0 &&
		len(loadOrgNicknameAudits3301(t, db, f.siteMemberA)) == 0

	rAllowed := newOrgNicknameRouter3301(orgNicknameActor3301(f.tid, f.merchantAdmin, adminBits3301()), handler)
	w, resp = doOrgNicknameJSON3301(t, rAllowed, http.MethodPut, "/api/users/"+f.siteMemberA,
		map[string]interface{}{"org_nickname": "有权限昵称"})
	rows := loadOrgNicknameProfiles3301(t, db, f.siteMemberA)
	allowedOK := w.Code == http.StatusOK && resp.Code == 20000 &&
		len(rows) == 1 && rows[0].Nickname == "有权限昵称"

	fmt.Printf("R3_NO_USER_UPDATE_PERM_403=%d\n", boolInt3301(deniedOK))
	fmt.Printf("R3_WITH_USER_UPDATE_PERM_OK=%d\n", boolInt3301(allowedOK))

	assert.True(t, deniedOK, "无 user:update 权限必须 403/40303 且无写入")
	assert.True(t, allowedOK, "有 user:update 权限必须 200 并写入")
}
