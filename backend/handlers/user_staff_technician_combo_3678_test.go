package handlers

// #3678：人员管理编辑维修师 — 归属只读（直属商户）+ 维修师兼任角色集合
// （repair_technician 可兼任 merchant_staff 或 merchant_admin，二者互斥；
// 切换兼任保留 repair_technician 并回收旧兼任码）。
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

// --- 自包含 IAM fake（仅覆盖本单需要的外部端点） ---

type comboRel3678 struct {
	Role  string
	Roles []string
}

type iamCombo3678 struct {
	mu           sync.Mutex
	relations    map[string]map[string]*comboRel3678
	removedCodes []string
	requestCount int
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
			f.mu.Unlock()
			writeJSON(w, http.StatusCreated, map[string]interface{}{"ok": true})
			return
		}
		if r.Method == http.MethodDelete && len(parts) == 6 && parts[4] == "roles" {
			code := parts[5]
			orgID := r.URL.Query().Get("org_id")
			f.mu.Lock()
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
			f.mu.Unlock()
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
			rel := f.relLocked(sub, orgID)
			rel.Role = body.Role
			f.mu.Unlock()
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
	fakeIAM.seed(techSub, tenantID, "STAFF", "repair_technician")

	actor := testutil.TestActor{
		TenantID: tenantID, OrgID: tenantID, UserID: adminID, Role: "OWNER",
		FunctionalRoles: []string{"merchant_admin"},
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

	// 1) repair_technician + merchant_staff
	status, resp := put(techID, map[string]interface{}{"roles": []string{"repair_technician", "merchant_staff"}})
	require.Equal(t, http.StatusOK, status, "resp=%v", resp)
	if re, ok := resp["data"].(map[string]interface{})["role_errors"]; ok {
		require.Empty(t, re, "step1 must not report role_errors: %v", re)
	}
	u1 := loadUser(techID)
	iamRole1, iamRoles1 := fakeIAM.snapshot(techSub, tenantID)
	var auditDetails1 string
	require.NoError(t, db.Model(&models.AuditLog{}).
		Where("action = ? AND resource_id = ?", "user.role_update", techID).
		Order("created_at DESC").Limit(1).Pluck("details", &auditDetails1).Error)
	staffSetOK := u1.Role == "repair_technician" &&
		roleSetEqual3678(u1.Roles, "repair_technician", "merchant_staff") &&
		roleSetEqual3678(iamRoles1, "repair_technician", "merchant_staff") &&
		iamRole1 == "STAFF" &&
		auditCount(techID) == 1 &&
		strings.Contains(auditDetails1, "roles_to")
	emit3678("TECH_COMBO_STAFF_SET", boolInt3678(staffSetOK))
	assert.True(t, staffSetOK, "db_role=%s db_roles=%v iam_role=%s iam_roles=%v audit=%q",
		u1.Role, u1.Roles, iamRole1, iamRoles1, auditDetails1)

	// 2) 切换为 repair_technician + merchant_admin：保留维修师、回收 merchant_staff、relation=OWNER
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
	adminSwitchOK := u2.Role == "merchant_admin" &&
		roleSetEqual3678(u2.Roles, "repair_technician", "merchant_admin") &&
		roleSetEqual3678(iamRoles2, "repair_technician", "merchant_admin") &&
		iamRole2 == "OWNER" &&
		noTechRemoved
	emit3678("TECH_COMBO_ADMIN_SWITCH", boolInt3678(adminSwitchOK))
	assert.True(t, adminSwitchOK, "db_role=%s db_roles=%v iam_role=%s iam_roles=%v removed=%v",
		u2.Role, u2.Roles, iamRole2, iamRoles2, removed2)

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
	clearOK := u3.Role == "repair_technician" &&
		roleSetEqual3678(u3.Roles, "repair_technician") &&
		roleSetEqual3678(iamRoles3, "repair_technician") &&
		iamRole3 == "STAFF"
	emit3678("TECH_COMBO_CLEAR", boolInt3678(clearOK))
	assert.True(t, clearOK, "db_role=%s db_roles=%v iam_role=%s iam_roles=%v",
		u3.Role, u3.Roles, iamRole3, iamRoles3)

	// snapshot before negative cases
	beforeTech := u3
	beforeAudit := auditCount(techID)
	beforeIAMRequests := fakeIAM.requests()

	expectReject := func(name string, id string, payload map[string]interface{}, wantSubstr string) (int, bool) {
		status, resp := put(id, payload)
		codeOK := false
		if code, ok := resp["code"].(float64); ok && int(code) == 40002 {
			codeOK = true
		}
		msg, _ := resp["message"].(string)
		msgOK := wantSubstr == "" || strings.Contains(msg, wantSubstr)
		return status, codeOK && msgOK
	}

	// 4) 同时兼任 merchant_staff + merchant_admin → 400 40002 含「不能同时兼任」
	status, rej := expectReject("both", techID,
		map[string]interface{}{"roles": []string{"repair_technician", "merchant_staff", "merchant_admin"}},
		"不能同时兼任")
	bothRejected := status == http.StatusBadRequest && rej
	emit3678("TECH_COMBO_BOTH_REJECTED", boolInt3678(bothRejected))
	assert.True(t, bothRejected)

	// 5) 含网点级角色 → 400 40002
	status, rej = expectReject("site-role", techID,
		map[string]interface{}{"roles": []string{"repair_technician", "site_member"}}, "")
	siteRoleRejected := status == http.StatusBadRequest && rej
	emit3678("TECH_COMBO_SITE_ROLE_REJECTED", boolInt3678(siteRoleRejected))
	assert.True(t, siteRoleRejected)

	// 6) 非技师目标 → 400 40002
	nonTechID := uuid.NewString()
	require.NoError(t, db.Create(&models.User{
		ID: nonTechID, IAMSub: uuid.NewString(), TenantID: tenantID, OrgID: tenantID,
		Username: "staff3678", Name: "直属员工3678", Role: "merchant_staff",
		Roles: []string{"merchant_staff"}, Status: "active",
	}).Error)
	beforeNonTech := loadUser(nonTechID)
	status, rej = expectReject("non-tech", nonTechID,
		map[string]interface{}{"roles": []string{"repair_technician", "merchant_staff"}}, "")
	nonTechRejected := status == http.StatusBadRequest && rej
	emit3678("TECH_COMBO_NON_TECH_REJECTED", boolInt3678(nonTechRejected))
	assert.True(t, nonTechRejected)
	assert.Equal(t, beforeNonTech.Role, loadUser(nonTechID).Role)

	// 7) 网点域目标 → 400 40002 含「维修师傅为商户级角色」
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
	status, rej = expectReject("site-domain", siteTechID,
		map[string]interface{}{"roles": []string{"repair_technician", "merchant_staff"}},
		"维修师傅为商户级角色")
	siteDomainRejected := status == http.StatusBadRequest && rej
	emit3678("TECH_COMBO_SITE_DOMAIN_REJECTED", boolInt3678(siteDomainRejected))
	assert.True(t, siteDomainRejected)
	assert.Equal(t, beforeSiteTech.Role, loadUser(siteTechID).Role)

	// 9) 既有单值白名单守卫：role=merchant_admin 仍 403 40301 且零 IAM
	status, resp = put(techID, map[string]interface{}{"role": "merchant_admin"})
	roleCode, _ := resp["code"].(float64)
	roleForbidden := status == http.StatusForbidden && int(roleCode) == 40301
	emit3678("TECH_COMBO_ROLE_STILL_FORBIDDEN", boolInt3678(roleForbidden))
	assert.True(t, roleForbidden, "status=%d resp=%v", status, resp)

	// 8) 汇总：所有拒绝后 DB 行/审计未新增、IAM 调用零增量
	afterTech := loadUser(techID)
	noHalfWrite := afterTech.Role == beforeTech.Role &&
		roleSetEqual3678(afterTech.Roles, beforeTech.Roles...) &&
		afterTech.OrgID == beforeTech.OrgID &&
		afterTech.UpdatedAt.Equal(beforeTech.UpdatedAt) &&
		auditCount(techID) == beforeAudit &&
		fakeIAM.requests() == beforeIAMRequests
	emit3678("TECH_COMBO_NO_HALF_WRITE_ON_REJECT", boolInt3678(noHalfWrite))
	assert.True(t, noHalfWrite, "role=%s/%s roles=%v/%v audit=%d/%d iam=%d/%d",
		beforeTech.Role, afterTech.Role, beforeTech.Roles, afterTech.Roles,
		beforeAudit, auditCount(techID), beforeIAMRequests, fakeIAM.requests())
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
		Type: "org", OrgID: tenantID, Role: "OWNER",
		FunctionalRoles: []string{"repair_technician", "merchant_admin"},
	}})
	staffPayload := loginContextsPayload3565(db, userID, []services.WxContext{{
		Type: "org", OrgID: tenantID, Role: "STAFF",
		FunctionalRoles: []string{"repair_technician", "merchant_staff"},
	}})
	adminBadgesOK := len(adminPayload) == 1 &&
		badgeContains3678(adminPayload[0]["role_badges"], "维修师傅") &&
		badgeContains3678(adminPayload[0]["role_badges"], "商户管理员")
	staffBadgesOK := len(staffPayload) == 1 &&
		badgeContains3678(staffPayload[0]["role_badges"], "维修师傅") &&
		badgeContains3678(staffPayload[0]["role_badges"], "商户员工")
	loginBadgeOK := adminBadgesOK && staffBadgesOK
	emit3678("TECH_COMBO_LOGIN_BADGE", boolInt3678(loginBadgeOK))
	assert.True(t, loginBadgeOK, "admin=%v staff=%v", adminPayload, staffPayload)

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
		TenantID: tenantID, OrgID: tenantID, UserID: sub, Role: "OWNER",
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
