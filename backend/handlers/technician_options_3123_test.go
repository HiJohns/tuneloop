package handlers

// #3123：`GET /api/technician-options`（窄读选项端点）契约。
//
// 背景：维修师档案端点收紧为商户级人员管理（`member:invite`）后，#2229 网点管理员
// 在「待报价」行转派时的目标师傅下拉不能变空 → 新增本端点，守卫 `repair:read`，
// 只返回 `{id, name}`。本文件用**真实 handler + 真实门控 + 一次性测试库**验收：
//   R4-1 默认 `status` 只返回 active（inactive 行不出现）且 HTTP 200；
//   R4-2 `list[]` 每行键集合**恰好**为 `{id,name}`（多一个 photo/bio/tenant_id 即红）；
//   R4-3 负例：无 `repair:read` 的 `site_member` 位图 → 403。
//
// 输出 token（供 scripts/verify-3123.sh r4 断言）：
//   OPTIONS_STATUS / OPTIONS_KEY_SET_OK / OPTIONS_DEFAULT_ACTIVE_ONLY / OPTIONS_SITE_MEMBER_STATUS

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"sort"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"tuneloop-backend/testutil"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
)

// optionsGuardCode3123 是端点在 backend/main.go 装配的门控码（#3123）。
const optionsGuardCode3123 = "repair:read"

// roleCusPerm3123 由真实注册表 + 真实角色模板计算位图（不写魔法数）。
func roleCusPerm3123(t *testing.T, reg *services.PermissionRegistry, role string) int64 {
	t.Helper()
	tmpl, ok := services.AllRoleTemplates[role]
	require.Truef(t, ok, "role template %q missing from services.AllRoleTemplates", role)
	bitmap, _ := services.ComputeCusPermBitmapExt(tmpl.CusPermCodes, reg.GetCusPermBit)
	return bitmap
}

// TestTechnicianOptions3123_Contract 覆盖 R4 全部四个 token。
func TestTechnicianOptions3123_Contract(t *testing.T) {
	db := testfixtures.SetupTestDB(t)
	if db == nil {
		t.Skip("test database unavailable")
	}
	testutil.SetDB(t, db)

	// ── 夹具：1 个商户 org + 3 条档案（2 active / 1 inactive），均绑定 active 用户 ──
	orgID := uuid.New().String()
	namespaceID := uuid.New().String()
	testfixtures.SeedTenantFK(t, db, orgID, namespaceID)
	require.NoError(t, db.Create(&models.Merchant{
		ID: uuid.New().String(), TenantID: namespaceID, OrgID: orgID,
		AdminUID: uuid.New().String(), Name: "M3123-" + orgID[:8], Status: "active",
	}).Error)

	type seed struct {
		name   string
		status string
	}
	seeds := []seed{
		{name: "维修师甲3123", status: "active"},
		{name: "维修师乙3123", status: "active"},
		{name: "维修师丙3123", status: "inactive"},
	}
	expectedActiveNameByUserID := make(map[string]string, len(seeds))
	inactiveNameByUserID := make(map[string]string)
	for _, s := range seeds {
		userID := uuid.New().String()
		require.NoError(t, db.Create(&models.User{
			ID: userID, IAMSub: userID, TenantID: orgID, OrgID: orgID,
			Username: "tech3123-" + userID[:8], Name: s.name, Status: "active",
		}).Error)
		require.NoError(t, db.Create(&models.TechnicianProfile{
			ID: uuid.New().String(), UserID: userID, TenantID: orgID,
			Status: s.status, Experience: "[]",
		}).Error)
		if s.status == "active" {
			expectedActiveNameByUserID[userID] = s.name
		} else {
			inactiveNameByUserID[userID] = s.name
		}
	}
	require.Len(t, expectedActiveNameByUserID, 2)
	require.Len(t, inactiveNameByUserID, 1)

	// ── 生产注册表（与 backend/main.go 装配一致）──────────────────────────────
	prevRegistry := middleware.PermissionRegistry
	reg := services.NewPermissionRegistry()
	middleware.PermissionRegistry = reg
	t.Cleanup(func() { middleware.PermissionRegistry = prevRegistry })
	require.GreaterOrEqual(t, reg.GetCusPermBit(optionsGuardCode3123), 0, "repair:read must be registered")

	// 真实路由装配：ExplicitTenantScope + RequireCusPerm("repair:read") + Options。
	requestAs3123 := func(role string, cusPerm int64) *httptest.ResponseRecorder {
		t.Helper()
		gin.SetMode(gin.TestMode)
		r := gin.New()
		r.GET("/technician-options",
			middleware.ExplicitTenantScope(),
			middleware.RequireCusPerm(optionsGuardCode3123),
			NewTechnicianProfileHandler().Options)
		actor := testutil.TestActor{
			TenantID: orgID, OrgID: orgID, UserID: uuid.New().String(), Role: role, CusPerm: cusPerm,
		}
		req := httptest.NewRequest(http.MethodGet, "/technician-options", nil)
		req = req.WithContext(actor.InjectContext(context.Background()))
		w := httptest.NewRecorder()
		r.ServeHTTP(w, req)
		return w
	}

	siteAdminPerm := roleCusPerm3123(t, reg, "site_admin")
	siteMemberPerm := roleCusPerm3123(t, reg, "site_member")

	// ── 正例：site_admin（持 repair:read）默认 status=active ───────────────────
	w := requestAs3123("STAFF", siteAdminPerm)
	require.Equal(t, http.StatusOK, w.Code, "site_admin must read options (body=%s)", w.Body.String())
	t.Logf("OPTIONS_STATUS=%d", w.Code)

	var payload struct {
		Code int `json:"code"`
		Data struct {
			List  []map[string]interface{} `json:"list"`
			Total int                      `json:"total"`
		} `json:"data"`
	}
	require.NoError(t, json.Unmarshal(w.Body.Bytes(), &payload))
	require.Equal(t, 20000, payload.Code)

	// R4-2：键集合**恰好**为 {id,name}（集合相等，不是「包含」）。
	keySetOK := 1
	for _, row := range payload.Data.List {
		keys := make([]string, 0, len(row))
		for k := range row {
			keys = append(keys, k)
		}
		sort.Strings(keys)
		if len(keys) != 2 || keys[0] != "id" || keys[1] != "name" {
			keySetOK = 0
			t.Errorf("option row keys must be exactly {id,name}, got %v", keys)
		}
		if id, ok := row["id"].(string); !ok || id == "" {
			keySetOK = 0
			t.Errorf("option row id must be the technician users.id, got %v", row["id"])
		}
		if name, ok := row["name"].(string); !ok || name == "" {
			keySetOK = 0
			t.Errorf("option row name must be the technician display name, got %v", row["name"])
		}
	}
	require.NotEmpty(t, payload.Data.List, "active technician profiles must be returned")
	require.Equal(t, len(payload.Data.List), payload.Data.Total, "total must equal list length")
	t.Logf("OPTIONS_KEY_SET_OK=%d", keySetOK)

	// R4-1：默认只返回 active（inactive 的「维修师丙3123」不得出现），且 active 行一个不少。
	activeOnly := 1
	returnedID := make(map[string]bool, len(payload.Data.List))
	for _, row := range payload.Data.List {
		id, _ := row["id"].(string)
		returnedID[id] = true
		if _, isInactive := inactiveNameByUserID[id]; isInactive {
			activeOnly = 0
			t.Errorf("inactive profile leaked into default options: %v", row)
		}
	}
	for userID, wantName := range expectedActiveNameByUserID {
		if !returnedID[userID] {
			activeOnly = 0
			t.Errorf("active profile %s (%s) missing from default options", userID, wantName)
		}
	}
	require.Len(t, payload.Data.List, 2, "default status=active must return exactly the 2 active rows")
	t.Logf("OPTIONS_DEFAULT_ACTIVE_ONLY=%d", activeOnly)

	// ── R4-3 负例：无 repair:read 的 site_member 必须被拒 ──────────────────────
	wDenied := requestAs3123("STAFF", siteMemberPerm)
	require.Equal(t, http.StatusForbidden, wDenied.Code,
		"site_member has no repair:read and must be rejected (body=%s)", wDenied.Body.String())
	require.Contains(t, wDenied.Body.String(), "40305")
	t.Logf("OPTIONS_SITE_MEMBER_STATUS=%d", wDenied.Code)
}
