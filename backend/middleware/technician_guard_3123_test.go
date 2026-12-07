package middleware

// #3123：维修师档案是**商户级人员管理**（`technician_profiles.tenant_id` = 商户 org），
// 门控由乐器域 `instrument:read` / `instrument:update` 重绑到人员域 `member:invite`（bit 30）。
//
// 本文件的位图**不写魔法数**：一律由真实注册表（`services.NewPermissionRegistry()`）+
// 真实角色模板（`services.AllRoleTemplates`）经 `services.ComputeCusPermBitmapExt` 算出，
// 与生产 `backend/main.go:1253` 装配的是同一个注册表。因此：
//   - `site_admin` / `site_member` 若被重新授予 `member:invite`，用例立刻转红；
//   - 若为「通过本单」新增 bit 或改写角色模板，`MEMBER_INVITE_BIT=30` 立刻转红。
//
// 输出 token（供 scripts/verify-3123.sh r1/r2/r5 断言）：
//
//	TestTechnicianGuard3123_Bitmap : MEMBER_INVITE_BIT / SITE_ADMIN_HAS_MEMBER_INVITE /
//	  SITE_MEMBER_HAS_MEMBER_INVITE / MERCHANT_ADMIN_HAS_MEMBER_INVITE /
//	  SITE_ADMIN_CUSPERM / SITE_MEMBER_CUSPERM / MERCHANT_ADMIN_CUSPERM /
//	  SITE_ADMIN_SYSPERM / SITE_MEMBER_SYSPERM / MERCHANT_ADMIN_SYSPERM /
//	  CUSPERM_MAPPING_JSON
//	TestTechnicianGuard3123_Denied  : ARCHIVE_DENIED_40305
//	TestTechnicianGuard3123_Allowed : ARCHIVE_ALLOWED_NON_403 / ARCHIVE_ALLOWED_5XX

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"tuneloop-backend/services"

	"github.com/gin-gonic/gin"
)

// 维修师档案端点在本单之后统一装配的门控码（与 backend/main.go 的 5 条注册行一致）。
const archiveGuardCode3123 = "member:invite"

func registry3123(t *testing.T) *services.PermissionRegistry {
	t.Helper()
	reg := services.NewPermissionRegistry()
	if bit := reg.GetCusPermBit(archiveGuardCode3123); bit < 0 {
		t.Fatalf("%s is not registered in the permission registry", archiveGuardCode3123)
	}
	return reg
}

// roleTemplate3123 返回真实角色模板（不存在即失败，不得静默跳过）。
func roleTemplate3123(t *testing.T, role string) services.RoleTemplate {
	t.Helper()
	tmpl, ok := services.AllRoleTemplates[role]
	if !ok {
		t.Fatalf("role template %q is missing from services.AllRoleTemplates", role)
	}
	return tmpl
}

// roleBitmap3123 用真实注册表把角色模板的 cus_perm code 清单算成位图。
func roleBitmap3123(t *testing.T, reg *services.PermissionRegistry, role string) int64 {
	t.Helper()
	tmpl := roleTemplate3123(t, role)
	bitmap, _ := services.ComputeCusPermBitmapExt(tmpl.CusPermCodes, reg.GetCusPermBit)
	return bitmap
}

// roleSysPerm3123 把角色模板的 sys_perm 位清单算成位图。
func roleSysPerm3123(t *testing.T, role string) int64 {
	t.Helper()
	tmpl := roleTemplate3123(t, role)
	var bitmap int64
	for _, bit := range tmpl.SysPermBits {
		if bit >= 0 && bit < 64 {
			bitmap |= 1 << bit
		}
	}
	return bitmap
}

// withActor3123 构造带真实位图的请求上下文（角色由 role 参数决定业务角色判定）。
func withActor3123(role, tenantID, orgID string, sysPerm, cusPerm int64) (*gin.Context, *httptest.ResponseRecorder) {
	gin.SetMode(gin.TestMode)
	w := httptest.NewRecorder()
	c, _ := gin.CreateTestContext(w)
	c.Request = httptest.NewRequest(http.MethodGet, "/technician-profiles", nil)
	ctx := c.Request.Context()
	ctx = context.WithValue(ctx, ContextKeyRole, role)
	ctx = context.WithValue(ctx, ContextKeyTenantID, tenantID)
	ctx = context.WithValue(ctx, ContextKeyOrgID, orgID)
	ctx = context.WithValue(ctx, ContextKeySysPerm, sysPerm)
	ctx = context.WithValue(ctx, ContextKeyCusPerm, cusPerm)
	c.Request = c.Request.WithContext(ctx)
	return c, w
}

// withRealRegistry3123 用生产注册表替换包级单例（默认是 mock），用例结束恢复。
func withRealRegistry3123(t *testing.T) *services.PermissionRegistry {
	t.Helper()
	prev := PermissionRegistry
	reg := registry3123(t)
	PermissionRegistry = reg
	t.Cleanup(func() { PermissionRegistry = prev })
	return reg
}

// TestTechnicianGuard3123_Bitmap 钉住位图真值（不连库、不手写魔法数）。
func TestTechnicianGuard3123_Bitmap(t *testing.T) {
	reg := withRealRegistry3123(t)

	bit := reg.GetCusPermBit(archiveGuardCode3123)
	if bit != 30 {
		t.Fatalf("%s bit must stay 30 (Owner decision A: no new cus_perm bit), got %d", archiveGuardCode3123, bit)
	}
	t.Logf("MEMBER_INVITE_BIT=%d", bit)

	hasMemberInvite := func(bitmap int64) int {
		if bitmap&(1<<uint(bit)) != 0 {
			return 1
		}
		return 0
	}

	siteAdmin := roleBitmap3123(t, reg, "site_admin")
	siteMember := roleBitmap3123(t, reg, "site_member")
	merchantAdmin := roleBitmap3123(t, reg, "merchant_admin")

	if got := hasMemberInvite(siteAdmin); got != 0 {
		t.Fatalf("site_admin must NOT hold %s (it is a merchant-level personnel permission), got 1", archiveGuardCode3123)
	}
	if got := hasMemberInvite(siteMember); got != 0 {
		t.Fatalf("site_member must NOT hold %s, got 1", archiveGuardCode3123)
	}
	if got := hasMemberInvite(merchantAdmin); got != 1 {
		t.Fatalf("merchant_admin must hold %s (default owner of technician profiles), got 0", archiveGuardCode3123)
	}
	t.Logf("SITE_ADMIN_HAS_MEMBER_INVITE=%d", hasMemberInvite(siteAdmin))
	t.Logf("SITE_MEMBER_HAS_MEMBER_INVITE=%d", hasMemberInvite(siteMember))
	t.Logf("MERCHANT_ADMIN_HAS_MEMBER_INVITE=%d", hasMemberInvite(merchantAdmin))

	// 真实位图与 sys_perm 位图（供 frontend-pc/tests/technicianProfilesAccess-3123.test.mjs
	// 以 env 注入，使前端判定与后端同一份真值）。
	t.Logf("SITE_ADMIN_CUSPERM=%d", siteAdmin)
	t.Logf("SITE_MEMBER_CUSPERM=%d", siteMember)
	t.Logf("MERCHANT_ADMIN_CUSPERM=%d", merchantAdmin)
	t.Logf("SITE_ADMIN_SYSPERM=%d", roleSysPerm3123(t, "site_admin"))
	t.Logf("SITE_MEMBER_SYSPERM=%d", roleSysPerm3123(t, "site_member"))
	t.Logf("MERCHANT_ADMIN_SYSPERM=%d", roleSysPerm3123(t, "merchant_admin"))

	mapping, err := json.Marshal(reg.GetCusPermMapping())
	if err != nil {
		t.Fatalf("cannot serialize cus_perm mapping: %v", err)
	}
	t.Logf("CUSPERM_MAPPING_JSON=%s", string(mapping))
}

// TestTechnicianGuard3123_Denied 负例（本单核心期望）：网点角色的 URL 直输不可绕过。
// 5 个档案端点装配的都是同一个 `RequireCusPerm("member:invite")`。
func TestTechnicianGuard3123_Denied(t *testing.T) {
	reg := withRealRegistry3123(t)
	denied := 0

	for _, role := range []string{"site_admin", "site_member"} {
		c, w := withActor3123("STAFF", "tenant-3123", "org-3123", roleSysPerm3123(t, role), roleBitmap3123(t, reg, role))
		RequireCusPerm(archiveGuardCode3123)(c)
		body := w.Body.String()
		if w.Code != http.StatusForbidden || !containsJSONCode(body, "40305") {
			t.Fatalf("%s must be rejected with 403/40305 by %s, got %d body=%s", role, archiveGuardCode3123, w.Code, body)
		}
		denied++
	}

	if denied != 2 {
		t.Fatalf("ARCHIVE_DENIED_40305 must be 2 (site_admin + site_member), got %d", denied)
	}
	t.Logf("ARCHIVE_DENIED_40305=%d", denied)
}

// TestTechnicianGuard3123_Allowed 正例：商户管理员与平台角色不得回归（#1964 旁路保留）。
func TestTechnicianGuard3123_Allowed(t *testing.T) {
	reg := withRealRegistry3123(t)
	allowed := 0
	serverErrors := 0

	// 商户管理员：真实位图含 member:invite。
	c, w := withActor3123("ADMIN", "tenant-3123", "org-3123", roleSysPerm3123(t, "merchant_admin"), roleBitmap3123(t, reg, "merchant_admin"))
	RequireCusPerm(archiveGuardCode3123)(c)
	if w.Code >= http.StatusInternalServerError {
		serverErrors++
	}
	if w.Code != http.StatusForbidden {
		allowed++
	} else {
		t.Fatalf("merchant_admin must not be rejected by %s, got 403 body=%s", archiveGuardCode3123, w.Body.String())
	}

	// 平台角色（system_admin）：RequireCusPerm 的系统级旁路（#1964）。
	SetPlatformRootOrgIDForTesting("")
	c2, w2 := withActor3123("NAMESPACE_ADMIN", "tenant-3123", "", 0, 0)
	RequireCusPerm(archiveGuardCode3123)(c2)
	if w2.Code >= http.StatusInternalServerError {
		serverErrors++
	}
	if w2.Code != http.StatusForbidden {
		allowed++
	} else {
		t.Fatalf("system_admin must not be rejected by %s (#1964 bypass), got 403 body=%s", archiveGuardCode3123, w2.Body.String())
	}

	if allowed != 2 {
		t.Fatalf("ARCHIVE_ALLOWED_NON_403 must be 2, got %d", allowed)
	}
	if serverErrors != 0 {
		t.Fatalf("ARCHIVE_ALLOWED_5XX must be 0, got %d", serverErrors)
	}
	t.Logf("ARCHIVE_ALLOWED_NON_403=%d", allowed)
	t.Logf("ARCHIVE_ALLOWED_5XX=%d", serverErrors)
}

// containsJSONCode 判断响应体里的 code 字段是否为给定值。
func containsJSONCode(body, code string) bool {
	var payload struct {
		Code json.Number `json:"code"`
	}
	if err := json.Unmarshal([]byte(body), &payload); err != nil {
		return false
	}
	return payload.Code.String() == code
}
