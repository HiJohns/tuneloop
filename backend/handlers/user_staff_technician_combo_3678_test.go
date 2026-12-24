package handlers

// #3678：人员管理编辑维修师 — 归属只读（直属商户）+ 维修师兼任角色集合
// （repair_technician 可兼任 merchant_staff 或 merchant_admin，二者互斥；
// 切换兼任保留 repair_technician 并回收旧兼任码）。
//
// Rev2（Owner 预生产复测）：IAM 单 OWNER 不变量（admin 兼任写 ADMIN，目标已是
// OWNER 保持 OWNER / 降级拒绝）、IAM 失败显式 502 零本地写 + 补偿回滚、半同步
// 漂移自愈、登录点徽标 ADMIN+merchant_admin 归一不追加 site_admin。
//
// 所有 token 输出由 scripts/verify-3678.sh r1 提取。

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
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
)

func emit3678(name string, v int) {
	fmt.Printf("%s=%d\n", name, v)
}

func boolInt3678(v bool) int {
	if v {
		return 1
	}
	return 0
}

func roleSetEqual3678(got []string, want ...string) bool {
	if len(got) != len(want) {
		return false
	}
	seen := make(map[string]bool, len(got))
	for _, raw := range got {
		seen[strings.ToLower(strings.TrimSpace(raw))] = true
	}
	if len(seen) != len(want) {
		return false
	}
	for _, w := range want {
		if !seen[strings.ToLower(strings.TrimSpace(w))] {
			return false
		}
	}
	return true
}

func badgeContains3678(value interface{}, want string) bool {
	switch v := value.(type) {
	case []string:
		for _, item := range v {
			if item == want {
				return true
			}
		}
	case []interface{}:
		for _, item := range v {
			if s, ok := item.(string); ok && s == want {
				return true
			}
		}
	}
	return false
}

func equalStringSlice3678(value interface{}, want []string) bool {
	var got []string
	switch v := value.(type) {
	case []string:
		got = v
	case []interface{}:
		for _, item := range v {
			s, ok := item.(string)
			if !ok {
				return false
			}
			got = append(got, s)
		}
	default:
		return false
	}
	if len(got) != len(want) {
		return false
	}
	for i := range want {
		if got[i] != want[i] {
			return false
		}
	}
	return true
}

// --- 自包含 IAM fake（仅覆盖本单需要的外部端点；强制单 OWNER 不变量） ---

type comboRel3678 struct {
	Role  string
	Roles []string
}

type iamCombo3678 struct {
	mu             sync.Mutex
	relations      map[string]map[string]*comboRel3678
	removedCodes   []string
	requestCount   int
	roleWrites     int
	assignCalls    int
	removeCalls    int
	failNextAssign bool
	failNextRemove bool
	ownerWriteSubs []string
}

func newComboFake3678(t *testing.T) *iamCombo3678 {
	t.Helper()
	f := &iamCombo3678{relations: make(map[string]map[string]*comboRel3678)}
	writeJSON := func(w http.ResponseWriter, status int, v interface{}) {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(status)
		_ = json.NewEncoder(w).Encode(v)
	}
	countRequest := func() {
		f.mu.Lock()
		f.requestCount++
		f.mu.Unlock()
	}
	mux := http.NewServeMux()
	mux.HandleFunc("/api/v1/auth/token", func(w http.ResponseWriter, r *http.Request) {
		countRequest()
		writeJSON(w, http.StatusOK, map[string]interface{}{"access_token": "svc-3678", "expires_in": 3600})
	})
	mux.HandleFunc("/api/v1/users/", func(w http.ResponseWriter, r *http.Request) {
		countRequest()
		parts := strings.Split(strings.Trim(r.URL.Path, "/"), "/") // [api v1 users <sub> roles ...]
		if len(parts) < 4 {
			writeJSON(w, http.StatusOK, map[string]interface{}{"code": 20000})
			return
		}
		sub := parts[3]
		if r.Method == http.MethodGet && len(parts) == 4 {
			f.mu.Lock()
			orgs := make([]map[string]interface{}, 0)
			for orgID, rel := range f.relations[sub] {
				rolesJSON, _ := json.Marshal(rel.Roles)
				orgs = append(orgs, map[string]interface{}{
					"id":               orgID,
					"role":             rel.Role,
					"functional_roles": string(rolesJSON),
					"is_active":        true,
				})
			}
			f.mu.Unlock()
			// 同时满足 GetUser（data.status）与 GetUserRelations（organizations）。
			writeJSON(w, http.StatusOK, map[string]interface{}{
				"data":          map[string]interface{}{"id": sub, "status": "active"},
				"organizations": orgs,
			})
			return
		}
		if r.Method == http.MethodPost && len(parts) == 5 && parts[4] == "roles" {
			var body struct {
				RoleIDs []string `json:"role_ids"`
				OrgID   string   `json:"org_id"`
			}
			_ = json.NewDecoder(r.Body).Decode(&body)
			f.mu.Lock()
			defer f.mu.Unlock()
			f.assignCalls++
			if f.failNextAssign {
				f.failNextAssign = false
				writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "injected assign failure"})
				return
			}
			rel := f.relLocked(sub, body.OrgID)
			for _, raw := range body.RoleIDs {
				code := strings.ToLower(strings.TrimSpace(raw))
				if code == "" {
					continue
				}
				exists := false
				for _, have := range rel.Roles {
					if strings.EqualFold(have, code) {
						exists = true
						break
					}
				}
				if !exists {
					rel.Roles = append(rel.Roles, code)
				}
			}
			writeJSON(w, http.StatusCreated, map[string]interface{}{"ok": true})
			return
		}
		if r.Method == http.MethodDelete && len(parts) == 6 && parts[4] == "roles" {
			code := parts[5]
			orgID := r.URL.Query().Get("org_id")
			f.mu.Lock()
			defer f.mu.Unlock()
			f.removeCalls++
			if f.failNextRemove {
				f.failNextRemove = false
				writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "injected remove failure"})
				return
			}
			f.removedCodes = append(f.removedCodes, code)
			if rel := f.relations[sub][orgID]; rel != nil {
				kept := make([]string, 0, len(rel.Roles))
				for _, have := range rel.Roles {
					if !strings.EqualFold(strings.TrimSpace(have), strings.TrimSpace(code)) {
						kept = append(kept, have)
					}
				}
				rel.Roles = kept
			}
			writeJSON(w, http.StatusOK, map[string]interface{}{"ok": true})
			return
		}
		writeJSON(w, http.StatusNotFound, map[string]string{"error": "not found"})
	})
	mux.HandleFunc("/api/v1/organizations/", func(w http.ResponseWriter, r *http.Request) {
		countRequest()
		// PUT /api/v1/organizations/{org}/users/{sub}/role
		parts := strings.Split(strings.Trim(r.URL.Path, "/"), "/")
		if r.Method == http.MethodPut && len(parts) >= 7 && parts[4] == "users" && parts[6] == "role" {
			var body struct {
				Role string `json:"role"`
			}
			_ = json.NewDecoder(r.Body).Decode(&body)
			orgID, sub := parts[3], parts[5]
			f.mu.Lock()
			defer f.mu.Unlock()
			f.roleWrites++
			switch body.Role {
			case services.IAMRoleOwner, services.IAMRoleAdmin, services.IAMRoleStaff, services.IAMRoleMember:
			default:
				writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid relation role"})
				return
			}
			currentRole := ""
			if rel := f.relations[sub][orgID]; rel != nil {
				currentRole = rel.Role
			}
			if body.Role == services.IAMRoleOwner {
				f.ownerWriteSubs = append(f.ownerWriteSubs, sub)
				if !strings.EqualFold(currentRole, services.IAMRoleOwner) {
					for otherSub, orgs := range f.relations {
						if otherSub == sub || orgs == nil {
							continue
						}
						if other := orgs[orgID]; other != nil && strings.EqualFold(other.Role, services.IAMRoleOwner) {
							writeJSON(w, http.StatusConflict, map[string]string{"error": "organization already has an owner; use transfer-ownership"})
							return
						}
					}
				}
			}
			if strings.EqualFold(currentRole, services.IAMRoleOwner) && body.Role != services.IAMRoleOwner {
				writeJSON(w, http.StatusBadRequest, map[string]string{"error": "cannot change the owner's role; transfer ownership instead"})
				return
			}
			rel := f.relLocked(sub, orgID)
			rel.Role = body.Role
			writeJSON(w, http.StatusOK, map[string]interface{}{"code": 20000})
			return
		}
		writeJSON(w, http.StatusNotFound, map[string]string{"error": "not found"})
	})
	srv := httptest.NewServer(mux)
	previous := services.GetIAMInternalURL()
	services.SetIAMInternalURLForTesting(srv.URL)
	t.Cleanup(func() {
		srv.Close()
		services.SetIAMInternalURLForTesting(previous)
	})
	t.Setenv("IAM_SECRET", testIAMSecret)
	t.Setenv("IAM_NAMESPACE", "test-ns")
	return f
}

func (f *iamCombo3678) relLocked(sub, orgID string) *comboRel3678 {
	if f.relations[sub] == nil {
		f.relations[sub] = make(map[string]*comboRel3678)
	}
	rel := f.relations[sub][orgID]
	if rel == nil {
		rel = &comboRel3678{}
		f.relations[sub][orgID] = rel
	}
	return rel
}

func (f *iamCombo3678) seed(sub, orgID, role string, roles ...string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	rel := f.relLocked(sub, orgID)
	rel.Role = role
	rel.Roles = append([]string(nil), roles...)
}

func (f *iamCombo3678) snapshot(sub, orgID string) (string, []string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	rel := f.relations[sub][orgID]
	if rel == nil {
		return "", nil
	}
	return rel.Role, append([]string(nil), rel.Roles...)
}

func (f *iamCombo3678) requests() int {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.requestCount
}

func (f *iamCombo3678) writes() int {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.roleWrites + f.assignCalls + f.removeCalls
}

func (f *iamCombo3678) ownerWriteSubsSnapshot() []string {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]string(nil), f.ownerWriteSubs...)
}

func (f *iamCombo3678) setFailNextAssign(v bool) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.failNextAssign = v
}

func (f *iamCombo3678) setFailNextRemove(v bool) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.failNextRemove = v
}

func (f *iamCombo3678) removed() []string {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]string(nil), f.removedCodes...)
}

func (f *iamCombo3678) resetRemoved() {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.removedCodes = nil
}

// --- 校验 helper 表驱动单测 ---

func TestTechCombo3678_NormalizeRoles(t *testing.T) {
	valid := []struct {
		in   []string
		want []string
	}{
		{[]string{"repair_technician"}, []string{"repair_technician"}},
		{[]string{"repair_technician", "merchant_staff"}, []string{"repair_technician", "merchant_staff"}},
		{[]string{"merchant_admin", "repair_technician"}, []string{"repair_technician", "merchant_admin"}},
		{[]string{" Repair_Technician ", "REPAIR_TECHNICIAN", "merchant_staff"}, []string{"repair_technician", "merchant_staff"}},
	}
	for _, tc := range valid {
		got, msg := normalizeTechnicianComboRoles(tc.in)
		require.Empty(t, msg, "input=%v", tc.in)
		assert.Equal(t, tc.want, got, "input=%v", tc.in)
	}
	invalid := []struct {
		in  []string
		msg string
	}{
		{[]string{}, "必须包含 repair_technician"},
		{[]string{"merchant_staff"}, "必须包含 repair_technician"},
		{[]string{"repair_technician", "merchant_staff", "merchant_admin"}, "不能同时兼任"},
		{[]string{"repair_technician", "site_member"}, "只允许维修师兼任"},
		{[]string{"repair_technician", "site_admin"}, "只允许维修师兼任"},
		{[]string{"repair_technician", "unknown_role"}, "只允许维修师兼任"},
	}
	for _, tc := range invalid {
		_, msg := normalizeTechnicianComboRoles(tc.in)
		assert.Contains(t, msg, tc.msg, "input=%v", tc.in)
	}
}

func TestTechCombo3678_RelationRoleMapping(t *testing.T) {
	role, msg := technicianComboRelationRole(services.RoleMerchantAdmin, services.IAMRoleStaff)
	assert.Equal(t, services.IAMRoleAdmin, role)
	assert.Empty(t, msg)

	role, msg = technicianComboRelationRole(services.RoleMerchantAdmin, services.IAMRoleOwner)
	assert.Equal(t, services.IAMRoleOwner, role)
	assert.Empty(t, msg)

	_, msg = technicianComboRelationRole(services.RoleRepairTechnician, services.IAMRoleOwner)
	assert.Contains(t, msg, "负责人")
	assert.Contains(t, msg, "转让所有权")

	role, msg = technicianComboRelationRole(services.RoleRepairTechnician, services.IAMRoleStaff)
	assert.Equal(t, services.IAMRoleStaff, role)
	assert.Empty(t, msg)

	role, msg = technicianComboRelationRole(services.RoleRepairTechnician, services.IAMRoleAdmin)
	assert.Equal(t, services.IAMRoleStaff, role)
	assert.Empty(t, msg)

	_, msg = technicianComboRelationRole("unknown", services.IAMRoleStaff)
	assert.NotEmpty(t, msg)

	assert.True(t, technicianComboFuncsMatch(
		[]string{"repair_technician", "merchant_staff", "site_admin"},
		[]string{"repair_technician", "merchant_staff"}))
	assert.False(t, technicianComboFuncsMatch(
		[]string{"repair_technician"},
		[]string{"repair_technician", "merchant_admin"}))
	assert.False(t, technicianComboFuncsMatch(
		[]string{"repair_technician", "merchant_staff"},
		[]string{"repair_technician", "merchant_admin"}))
	assert.True(t, technicianComboFuncsMatch(
		[]string{"repair_technician", "merchant_admin", "namespace_admin"},
		[]string{"repair_technician", "merchant_admin"}))

	assert.Equal(t, []string{"merchant_staff"}, technicianComboStaleFuncs(
		[]string{"repair_technician", "merchant_staff"},
		[]string{"repair_technician", "merchant_admin"}))
	assert.Empty(t, technicianComboStaleFuncs(
		[]string{"repair_technician", "site_admin", "namespace_admin"},
		[]string{"repair_technician"}))
}

// --- R1：roles 通道写路径 / 负例零写入 / 徽标与 repair_access ---

func TestTechCombo3678_RolesUpdate(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)

	tenantID := uuid.NewString()
	testfixtures.SeedTenantFK(t, db, tenantID)
	adminID := uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: adminID, IAMSub: adminID, TenantID: tenantID, OrgID: tenantID,
		Username: "admin3678", Name: "管理员3678", Role: "merchant_admin", Status: "active",
	}).Error)
	techID := uuid.NewString()
	techSub := uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: techID, IAMSub: techSub, TenantID: tenantID, OrgID: tenantID,
		Username: "tech3678", Name: "维修师3678", Role: "repair_technician",
		Roles: []string{"repair_technician"}, Status: "active",
	}).Error)
	// 无 merchant_members 行：effectiveOrgID 必须回退 users.org_id。
	require.NoError(t, db.Create(&models.TechnicianProfile{
		ID: uuid.NewString(), UserID: techID, TenantID: tenantID, Status: "active",
	}).Error)

	fakeIAM := newComboFake3678(t)
	ownerSub := uuid.NewString()
	fakeIAM.seed(ownerSub, tenantID, services.IAMRoleOwner)
	fakeIAM.seed(techSub, tenantID, services.IAMRoleStaff, services.RoleRepairTechnician)

	// 商户级 ADMIN 操作者（对应预生产 linwx1978@yahoo.com，不是 OWNER）。
	actor := testutil.TestActor{
		TenantID: tenantID, OrgID: tenantID, UserID: adminID, Role: "ADMIN",
		FunctionalRoles: []string{services.RoleRepairTechnician, services.RoleMerchantAdmin},
	}
	r := gin.New()
	r.Use(func(c *gin.Context) {
		c.Request = c.Request.WithContext(actor.InjectContext(c.Request.Context()))
		c.Next()
	})
	r.PUT("/users/:id", (&UserStaffHandler{}).UpdateUser)

	put := func(id string, payload map[string]interface{}) (int, map[string]interface{}) {
		b, _ := json.Marshal(payload)
		req := httptest.NewRequest(http.MethodPut, "/users/"+id, bytes.NewReader(b))
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("Authorization", "Bearer combo-3678-token")
		w := httptest.NewRecorder()
		r.ServeHTTP(w, req)
		var resp map[string]interface{}
		_ = json.Unmarshal(w.Body.Bytes(), &resp)
		return w.Code, resp
	}
	loadUser := func(id string) models.User {
		var u models.User
		require.NoError(t, db.Where("id = ?", id).First(&u).Error)
		return u
	}
	auditCount := func(id string) int64 {
		var n int64
		require.NoError(t, db.Model(&models.AuditLog{}).
			Where("action = ? AND resource_id = ?", "user.role_update", id).Count(&n).Error)
		return n
	}
	latestAuditDetails := func(id string) string {
		var details string
		require.NoError(t, db.Model(&models.AuditLog{}).
			Where("action = ? AND resource_id = ?", "user.role_update", id).
			Order("created_at DESC").Limit(1).Pluck("details", &details).Error)
		return details
	}
	auditRolesTo := func(details string) interface{} {
		var parsed map[string]interface{}
		if err := json.Unmarshal([]byte(details), &parsed); err != nil {
			return nil
		}
		return parsed["roles_to"]
	}
	noRoleErrors := func(resp map[string]interface{}) bool {
		data, ok := resp["data"].(map[string]interface{})
		if !ok {
			return false
		}
		re, exists := data["role_errors"]
		if !exists || re == nil {
			return true
		}
		if arr, ok := re.([]interface{}); ok {
			return len(arr) == 0
		}
		return false
	}
	setLocalCombo := func(id, primary string, roles []string) {
		expr, err := userRolesExpr(roles)
		require.NoError(t, err)
		require.NoError(t, db.Model(&models.User{}).Where("id = ?", id).
			Updates(map[string]interface{}{"role": primary, "roles": expr}).Error)
	}

	// 1) repair_technician + merchant_staff
	status, resp := put(techID, map[string]interface{}{"roles": []string{"repair_technician", "merchant_staff"}})
	require.Equal(t, http.StatusOK, status, "resp=%v", resp)
	u1 := loadUser(techID)
	iamRole1, iamRoles1 := fakeIAM.snapshot(techSub, tenantID)
	auditDetails1 := latestAuditDetails(techID)
	staffSetOK := noRoleErrors(resp) &&
		u1.Role == "repair_technician" &&
		roleSetEqual3678(u1.Roles, "repair_technician", "merchant_staff") &&
		roleSetEqual3678(iamRoles1, "repair_technician", "merchant_staff") &&
		iamRole1 == "STAFF" &&
		auditCount(techID) == 1 &&
		strings.Contains(auditDetails1, "roles_to")
	emit3678("TECH_COMBO_STAFF_SET", boolInt3678(staffSetOK))
	assert.True(t, staffSetOK, "db_role=%s db_roles=%v iam_role=%s iam_roles=%v audit=%q",
		u1.Role, u1.Roles, iamRole1, iamRoles1, auditDetails1)

	// 2) 切换为 repair_technician + merchant_admin：保留维修师、回收 merchant_staff、
	// 关系角色为 ADMIN（不向已有 OWNER 的商户授第二个 OWNER，不改既有 OWNER）。
	fakeIAM.resetRemoved()
	status, resp = put(techID, map[string]interface{}{"roles": []string{"repair_technician", "merchant_admin"}})
	require.Equal(t, http.StatusOK, status, "resp=%v", resp)
	u2 := loadUser(techID)
	iamRole2, iamRoles2 := fakeIAM.snapshot(techSub, tenantID)
	removed2 := fakeIAM.removed()
	noTechRemoved := true
	for _, code := range removed2 {
		if strings.EqualFold(code, "repair_technician") {
			noTechRemoved = false
		}
	}
	adminSwitchOK := noRoleErrors(resp) &&
		u2.Role == "merchant_admin" &&
		roleSetEqual3678(u2.Roles, "repair_technician", "merchant_admin") &&
		roleSetEqual3678(iamRoles2, "repair_technician", "merchant_admin") &&
		noTechRemoved
	emit3678("TECH_COMBO_ADMIN_SWITCH", boolInt3678(adminSwitchOK))
	assert.True(t, adminSwitchOK, "db_role=%s db_roles=%v iam_role=%s iam_roles=%v removed=%v",
		u2.Role, u2.Roles, iamRole2, iamRoles2, removed2)

	relationAdminOK := iamRole2 == services.IAMRoleAdmin
	emit3678("TECH_COMBO_ADMIN_RELATION_ADMIN", boolInt3678(relationAdminOK))
	assert.True(t, relationAdminOK, "iam_role=%s (want ADMIN, not OWNER)", iamRole2)

	ownerRole, _ := fakeIAM.snapshot(ownerSub, tenantID)
	ownerWritesToTech := false
	for _, sub := range fakeIAM.ownerWriteSubsSnapshot() {
		if sub == techSub {
			ownerWritesToTech = true
		}
	}
	noSecondOwnerOK := ownerRole == services.IAMRoleOwner && !ownerWritesToTech
	emit3678("TECH_COMBO_NO_SECOND_OWNER", boolInt3678(noSecondOwnerOK))
	assert.True(t, noSecondOwnerOK, "owner_role=%s owner_writes=%v", ownerRole, fakeIAM.ownerWriteSubsSnapshot())

	localMirrorOK := u2.Role == "merchant_admin" &&
		roleSetEqual3678(u2.Roles, "repair_technician", "merchant_admin")
	emit3678("TECH_COMBO_LOCAL_MIRROR", boolInt3678(localMirrorOK))
	assert.True(t, localMirrorOK)

	// 3) 清空兼任：仅保留 repair_technician，回收 merchant_admin，relation=STAFF
	fakeIAM.resetRemoved()
	status, resp = put(techID, map[string]interface{}{"roles": []string{"repair_technician"}})
	require.Equal(t, http.StatusOK, status, "resp=%v", resp)
	u3 := loadUser(techID)
	iamRole3, iamRoles3 := fakeIAM.snapshot(techSub, tenantID)
	auditDetails3 := latestAuditDetails(techID)
	clearAuditOK := equalStringSlice3678(auditRolesTo(auditDetails3), []string{"repair_technician"})
	clearOK := noRoleErrors(resp) &&
		u3.Role == "repair_technician" &&
		roleSetEqual3678(u3.Roles, "repair_technician") &&
		roleSetEqual3678(iamRoles3, "repair_technician") &&
		iamRole3 == "STAFF" &&
		clearAuditOK
	emit3678("TECH_COMBO_CLEAR", boolInt3678(clearOK))
	assert.True(t, clearOK, "db_role=%s db_roles=%v iam_role=%s iam_roles=%v audit=%q",
		u3.Role, u3.Roles, iamRole3, iamRoles3, auditDetails3)

	// 4) 半同步自愈：本地已是 admin 组合但 IAM 关系仍 STAFF（Rev1 失败残留），
	// 重存相同 roles 必须按 IAM 权威收敛并写审计。
	setLocalCombo(techID, "merchant_admin", []string{"repair_technician", "merchant_admin"})
	auditBeforeHeal := auditCount(techID)
	status, resp = put(techID, map[string]interface{}{"roles": []string{"repair_technician", "merchant_admin"}})
	require.Equal(t, http.StatusOK, status, "resp=%v", resp)
	healRole, healFuncs := fakeIAM.snapshot(techSub, tenantID)
	selfHealOK := noRoleErrors(resp) &&
		healRole == services.IAMRoleAdmin &&
		roleSetEqual3678(healFuncs, "repair_technician", "merchant_admin") &&
		auditCount(techID) == auditBeforeHeal+1
	emit3678("TECH_COMBO_SELF_HEAL", boolInt3678(selfHealOK))
	assert.True(t, selfHealOK, "iam_role=%s iam_roles=%v audit=%d->%d", healRole, healFuncs, auditBeforeHeal, auditCount(techID))
	// 复位纯维修师
	status, resp = put(techID, map[string]interface{}{"roles": []string{"repair_technician"}})
	require.Equal(t, http.StatusOK, status, "reset resp=%v", resp)

	// 5) 目标已是 OWNER 的技师：兼任 admin 组合保持 OWNER；降级请求被 400 拒绝。
	ownerTechID := uuid.NewString()
	ownerTechSub := uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: ownerTechID, IAMSub: ownerTechSub, TenantID: tenantID, OrgID: tenantID,
		Username: "ownertech3678", Name: "负责人技师3678", Role: "repair_technician",
		Roles: []string{"repair_technician"}, Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.TechnicianProfile{
		ID: uuid.NewString(), UserID: ownerTechID, TenantID: tenantID, Status: "active",
	}).Error)
	fakeIAM.seed(ownerTechSub, tenantID, services.IAMRoleOwner, services.RoleRepairTechnician)
	status, resp = put(ownerTechID, map[string]interface{}{"roles": []string{"repair_technician", "merchant_admin"}})
	require.Equal(t, http.StatusOK, status, "resp=%v", resp)
	ownerKeepRole, ownerKeepFuncs := fakeIAM.snapshot(ownerTechSub, tenantID)
	ownerTechLocal := loadUser(ownerTechID)
	ownerPreservedOK := noRoleErrors(resp) &&
		ownerKeepRole == services.IAMRoleOwner &&
		roleSetEqual3678(ownerKeepFuncs, "repair_technician", "merchant_admin") &&
		ownerTechLocal.Role == "merchant_admin" &&
		roleSetEqual3678(ownerTechLocal.Roles, "repair_technician", "merchant_admin")
	emit3678("TECH_COMBO_OWNER_PRESERVED", boolInt3678(ownerPreservedOK))
	assert.True(t, ownerPreservedOK, "iam_role=%s iam_roles=%v local=%s/%v", ownerKeepRole, ownerKeepFuncs, ownerTechLocal.Role, ownerTechLocal.Roles)

	writesBeforeDemote := fakeIAM.writes()
	ownerBeforeDemote := loadUser(ownerTechID)
	auditBeforeDemote := auditCount(ownerTechID)
	status, resp = put(ownerTechID, map[string]interface{}{"roles": []string{"repair_technician"}})
	codeVal, _ := resp["code"].(float64)
	msgVal, _ := resp["message"].(string)
	ownerAfterDemote := loadUser(ownerTechID)
	ownerDemoteRejectedOK := status == http.StatusBadRequest &&
		int(codeVal) == 40002 &&
		strings.Contains(msgVal, "负责人") &&
		strings.Contains(msgVal, "转让所有权") &&
		fakeIAM.writes() == writesBeforeDemote &&
		ownerAfterDemote.Role == ownerBeforeDemote.Role &&
		roleSetEqual3678(ownerAfterDemote.Roles, ownerBeforeDemote.Roles...) &&
		ownerAfterDemote.UpdatedAt.Equal(ownerBeforeDemote.UpdatedAt) &&
		auditCount(ownerTechID) == auditBeforeDemote
	emit3678("TECH_COMBO_OWNER_DEMOTE_REJECTED", boolInt3678(ownerDemoteRejectedOK))
	assert.True(t, ownerDemoteRejectedOK, "status=%d resp=%v writes=%d->%d", status, resp, writesBeforeDemote, fakeIAM.writes())

	// 6) IAM 失败原子性：复位纯 STAFF + repair_technician；注入 assign 失败 → 502 固定提示、
	// 本地/审计零变化、IAM 回滚到 STAFF + repair_technician。
	status, resp = put(techID, map[string]interface{}{"roles": []string{"repair_technician"}})
	require.Equal(t, http.StatusOK, status, "pre-fail reset resp=%v", resp)
	resetRole, resetFuncs := fakeIAM.snapshot(techSub, tenantID)
	require.Equal(t, "STAFF", resetRole)
	require.True(t, roleSetEqual3678(resetFuncs, "repair_technician"), "reset funcs=%v", resetFuncs)

	beforeFailUser := loadUser(techID)
	beforeFailAudit := auditCount(techID)
	fakeIAM.setFailNextAssign(true)
	status, resp = put(techID, map[string]interface{}{"roles": []string{"repair_technician", "merchant_admin"}})
	failCode, _ := resp["code"].(float64)
	failMsg, _ := resp["message"].(string)
	afterFailUser := loadUser(techID)
	afterFailRole, afterFailFuncs := fakeIAM.snapshot(techSub, tenantID)
	iamFailAtomicOK := status == http.StatusBadGateway &&
		int(failCode) == 50200 &&
		strings.Contains(failMsg, "未保存任何更改") &&
		afterFailUser.Role == beforeFailUser.Role &&
		roleSetEqual3678(afterFailUser.Roles, beforeFailUser.Roles...) &&
		afterFailUser.UpdatedAt.Equal(beforeFailUser.UpdatedAt) &&
		auditCount(techID) == beforeFailAudit &&
		afterFailRole == "STAFF" &&
		roleSetEqual3678(afterFailFuncs, "repair_technician")
	emit3678("TECH_COMBO_IAM_FAIL_ATOMIC", boolInt3678(iamFailAtomicOK))
	assert.True(t, iamFailAtomicOK, "status=%d resp=%v db=%s/%v iam=%s/%v audit=%d->%d",
		status, resp, afterFailUser.Role, afterFailUser.Roles, afterFailRole, afterFailFuncs, beforeFailAudit, auditCount(techID))
	fakeIAM.setFailNextAssign(false)

	// snapshot before negative cases
	beforeTech := loadUser(techID)
	beforeAudit := auditCount(techID)
	beforeWrites := fakeIAM.writes()

	expectReject := func(id string, payload map[string]interface{}, wantSubstr string) (int, bool) {
		status, resp := put(id, payload)
		codeOK := false
		if code, ok := resp["code"].(float64); ok && int(code) == 40002 {
			codeOK = true
		}
		msg, _ := resp["message"].(string)
		msgOK := wantSubstr == "" || strings.Contains(msg, wantSubstr)
		return status, codeOK && msgOK
	}

	// 7) 同时兼任 merchant_staff + merchant_admin → 400 40002 含「不能同时兼任」
	status, rej := expectReject(techID,
		map[string]interface{}{"roles": []string{"repair_technician", "merchant_staff", "merchant_admin"}},
		"不能同时兼任")
	bothRejected := status == http.StatusBadRequest && rej
	emit3678("TECH_COMBO_BOTH_REJECTED", boolInt3678(bothRejected))
	assert.True(t, bothRejected)

	// 8) 含网点级角色 → 400 40002
	status, rej = expectReject(techID,
		map[string]interface{}{"roles": []string{"repair_technician", "site_member"}}, "")
	siteRoleRejected := status == http.StatusBadRequest && rej
	emit3678("TECH_COMBO_SITE_ROLE_REJECTED", boolInt3678(siteRoleRejected))
	assert.True(t, siteRoleRejected)

	// 9) 非技师目标 → 400 40002
	nonTechID := uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: nonTechID, IAMSub: uuid.NewString(), TenantID: tenantID, OrgID: tenantID,
		Username: "staff3678", Name: "直属员工3678", Role: "merchant_staff",
		Roles: []string{"merchant_staff"}, Status: "active",
	}).Error)
	beforeNonTech := loadUser(nonTechID)
	status, rej = expectReject(nonTechID,
		map[string]interface{}{"roles": []string{"repair_technician", "merchant_staff"}}, "")
	nonTechRejected := status == http.StatusBadRequest && rej
	emit3678("TECH_COMBO_NON_TECH_REJECTED", boolInt3678(nonTechRejected))
	assert.True(t, nonTechRejected)
	assert.Equal(t, beforeNonTech.Role, loadUser(nonTechID).Role)

	// 10) 网点域目标 → 400 40002 含「维修师傅为商户级角色」
	siteOrg := uuid.NewString()
	require.NoError(t, db.Create(&models.Site{
		ID: uuid.NewString(), TenantID: tenantID, OrgID: siteOrg,
		Name: "网点3678", Type: "normal", Status: "active",
	}).Error)
	siteTechID := uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: siteTechID, IAMSub: uuid.NewString(), TenantID: tenantID, OrgID: siteOrg,
		Username: "sitetech3678", Name: "网点技师3678", Role: "repair_technician",
		Roles: []string{"repair_technician"}, Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.TechnicianProfile{
		ID: uuid.NewString(), UserID: siteTechID, TenantID: tenantID, Status: "active",
	}).Error)
	beforeSiteTech := loadUser(siteTechID)
	status, rej = expectReject(siteTechID,
		map[string]interface{}{"roles": []string{"repair_technician", "merchant_staff"}},
		"维修师傅为商户级角色")
	siteDomainRejected := status == http.StatusBadRequest && rej
	emit3678("TECH_COMBO_SITE_DOMAIN_REJECTED", boolInt3678(siteDomainRejected))
	assert.True(t, siteDomainRejected)
	assert.Equal(t, beforeSiteTech.Role, loadUser(siteTechID).Role)

	// 11) 既有单值白名单守卫：role=merchant_admin 仍 403 40301 且零 IAM 写
	status, resp = put(techID, map[string]interface{}{"role": "merchant_admin"})
	roleCode, _ := resp["code"].(float64)
	roleForbidden := status == http.StatusForbidden && int(roleCode) == 40301
	emit3678("TECH_COMBO_ROLE_STILL_FORBIDDEN", boolInt3678(roleForbidden))
	assert.True(t, roleForbidden, "status=%d resp=%v", status, resp)

	// 12) 汇总：所有拒绝后 DB 行/审计未新增、IAM 写调用零增量
	afterTech := loadUser(techID)
	noHalfWrite := afterTech.Role == beforeTech.Role &&
		roleSetEqual3678(afterTech.Roles, beforeTech.Roles...) &&
		afterTech.OrgID == beforeTech.OrgID &&
		afterTech.UpdatedAt.Equal(beforeTech.UpdatedAt) &&
		auditCount(techID) == beforeAudit &&
		fakeIAM.writes() == beforeWrites
	emit3678("TECH_COMBO_NO_HALF_WRITE_ON_REJECT", boolInt3678(noHalfWrite))
	assert.True(t, noHalfWrite, "role=%s/%s roles=%v/%v audit=%d/%d writes=%d/%d",
		beforeTech.Role, afterTech.Role, beforeTech.Roles, afterTech.Roles,
		beforeAudit, auditCount(techID), beforeWrites, fakeIAM.writes())
}

func TestTechCombo3678_BadgesAndRepairAccess(t *testing.T) {
	gin.SetMode(gin.TestMode)
	db := testfixtures.SetupTestDB(t)
	testutil.SetDB(t, db)
	tenantID := uuid.NewString()
	testfixtures.SeedTenantFK(t, db, tenantID)
	require.NoError(t, db.Create(&models.Merchant{
		ID: uuid.NewString(), Code: testfixtures.UniqueCode("C3678"),
		TenantID: tenantID, OrgID: tenantID, Name: "商户3678",
		Address: "x", ContactName: "c", ContactPhone: "1",
		Status: "active", AdminUID: uuid.NewString(),
	}).Error)
	userID := uuid.NewString()
	sub := uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: userID, IAMSub: sub, TenantID: tenantID, OrgID: tenantID,
		Username: "combo3678", Name: "组合3678", Role: "merchant_admin",
		Roles: []string{"repair_technician", "merchant_admin"}, Status: "active",
	}).Error)

	adminPayload := loginContextsPayload3565(db, userID, []services.WxContext{{
		Type: "org", OrgID: tenantID, Role: "ADMIN",
		FunctionalRoles: []string{"repair_technician", "merchant_admin"},
	}})
	staffPayload := loginContextsPayload3565(db, userID, []services.WxContext{{
		Type: "org", OrgID: tenantID, Role: "STAFF",
		FunctionalRoles: []string{"repair_technician", "merchant_staff"},
	}})
	adminBadgesOK := len(adminPayload) == 1 &&
		equalStringSlice3678(adminPayload[0]["role_badges"], []string{"维修师傅", "商户管理员"}) &&
		!badgeContains3678(adminPayload[0]["role_badges"], "网点管理员")
	staffBadgesOK := len(staffPayload) == 1 &&
		badgeContains3678(staffPayload[0]["role_badges"], "维修师傅") &&
		badgeContains3678(staffPayload[0]["role_badges"], "商户员工")
	loginBadgeOK := adminBadgesOK && staffBadgesOK
	emit3678("TECH_COMBO_LOGIN_BADGE", boolInt3678(loginBadgeOK))
	assert.True(t, loginBadgeOK, "admin=%v staff=%v", adminPayload, staffPayload)

	adminCtx := testutil.TestActor{
		TenantID: tenantID, OrgID: tenantID, UserID: sub, Role: "ADMIN",
		FunctionalRoles: []string{"repair_technician", "merchant_admin"},
	}.InjectContext(context.Background())
	businessRoleOK := middleware.GetBusinessRole(adminCtx) == middleware.BusinessRoleMerchantAdmin
	emit3678("TECH_COMBO_BUSINESS_ROLE", boolInt3678(businessRoleOK))
	assert.True(t, businessRoleOK, "business_role=%s", middleware.GetBusinessRole(adminCtx))

	checkAccess := func(actor testutil.TestActor, label string) bool {
		ctx := actor.InjectContext(context.Background())
		scope := resolveRepairCallerScope(ctx, db)
		payload := repairAccessPayload(scope)
		ok := payload["context"] == "merchant" &&
			equalStringSlice3678(payload["tabs"], []string{"service", "warranty"}) &&
			equalStringSlice3678(payload["work_scopes"], []string{"all", "mine", "unassigned"}) &&
			equalStringSlice3678(payload["service_scopes"], []string{"all", "mine"}) &&
			payload["can_claim"] == true
		if !ok {
			t.Logf("%s repair_access mismatch: %v", label, payload)
		}
		return ok
	}
	adminAccessOK := checkAccess(testutil.TestActor{
		TenantID: tenantID, OrgID: tenantID, UserID: sub, Role: "ADMIN",
		FunctionalRoles: []string{"repair_technician", "merchant_admin"},
	}, "admin")
	staffAccessOK := checkAccess(testutil.TestActor{
		TenantID: tenantID, OrgID: tenantID, UserID: sub, Role: "STAFF",
		FunctionalRoles: []string{"repair_technician", "merchant_staff"},
	}, "staff")
	repairAccessOK := adminAccessOK && staffAccessOK
	emit3678("TECH_COMBO_REPAIR_ACCESS", boolInt3678(repairAccessOK))
	assert.True(t, repairAccessOK)
}
