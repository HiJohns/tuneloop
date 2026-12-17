package middleware

import (
	"context"
	"net/http"
	"sync"

	"github.com/gin-gonic/gin"
)

// isSystemLevelRole 判定请求身份是否为系统级角色（系统管理员/平台员工）——
// 这类角色走 sys_perm 语义，对 cus_perm 门控路由全量放行（#1964）。
func isSystemLevelRole(ctx context.Context) bool {
	switch GetBusinessRole(ctx) {
	case BusinessRoleSystemAdmin, BusinessRolePlatformStaff:
		return true
	default:
		return false
	}
}

// SysPerm bit codes (0-29, 6 groups × 5 bits CRUDL, defined by BeaconIAM v1.0)
const (
	SysPermNamespaceView      = 0
	SysPermNamespaceList      = 1
	SysPermNamespaceCreate    = 2
	SysPermNamespaceUpdate    = 3
	SysPermNamespaceDelete    = 4
	SysPermTenantView         = 5
	SysPermTenantList         = 6
	SysPermTenantCreate       = 7
	SysPermTenantUpdate       = 8
	SysPermTenantDelete       = 9
	SysPermOrganizationView   = 10
	SysPermOrganizationList   = 11
	SysPermOrganizationCreate = 12
	SysPermOrganizationUpdate = 13
	SysPermOrganizationDelete = 14
	SysPermUserView           = 15
	SysPermUserList           = 16
	SysPermUserCreate         = 17
	SysPermUserUpdate         = 18
	SysPermUserDelete         = 19
	SysPermRoleView           = 20
	SysPermRoleList           = 21
	SysPermRoleCreate         = 22
	SysPermRoleUpdate         = 23
	SysPermRoleDelete         = 24
	SysPermPermissionView     = 25
	SysPermPermissionList     = 26
	SysPermPermissionCreate   = 27
	SysPermPermissionUpdate   = 28
	SysPermPermissionDelete   = 29
)

// SysPermBitNames maps bit position to permission code name
var SysPermBitNames = map[int]string{
	SysPermNamespaceView:      "namespace_view",
	SysPermNamespaceList:      "namespace_list",
	SysPermNamespaceCreate:    "namespace_create",
	SysPermNamespaceUpdate:    "namespace_update",
	SysPermNamespaceDelete:    "namespace_delete",
	SysPermTenantView:         "tenant_view",
	SysPermTenantList:         "tenant_list",
	SysPermTenantCreate:       "tenant_create",
	SysPermTenantUpdate:       "tenant_update",
	SysPermTenantDelete:       "tenant_delete",
	SysPermOrganizationView:   "organization_view",
	SysPermOrganizationList:   "organization_list",
	SysPermOrganizationCreate: "organization_create",
	SysPermOrganizationUpdate: "organization_update",
	SysPermOrganizationDelete: "organization_delete",
	SysPermUserView:           "user_view",
	SysPermUserList:           "user_list",
	SysPermUserCreate:         "user_create",
	SysPermUserUpdate:         "user_update",
	SysPermUserDelete:         "user_delete",
	SysPermRoleView:           "role_view",
	SysPermRoleList:           "role_list",
	SysPermRoleCreate:         "role_create",
	SysPermRoleUpdate:         "role_update",
	SysPermRoleDelete:         "role_delete",
	SysPermPermissionView:     "permission:view",
	SysPermPermissionList:     "permission:list",
	SysPermPermissionCreate:   "permission:create",
	SysPermPermissionUpdate:   "permission:update",
	SysPermPermissionDelete:   "permission:delete",
}

// PermissionRegistry is the global permission registry (mock by default, real in Sub-task C).
var PermissionRegistry PermissionRegistryInterface = NewMockPermissionRegistry()

// PermissionRegistryInterface defines the contract for permission lookups.
type PermissionRegistryInterface interface {
	GetSysPermBit(name string) (int, bool)
	GetCusPermBit(name string) int
	GetCusPermMapping() map[string]int
}

// MockPermissionRegistry provides hardcoded sys_perm mappings.
// cus_perm returns -1 (not yet available) until Sub-task C replaces it.
type MockPermissionRegistry struct {
	mu         sync.RWMutex
	SysPermMap map[string]int
}

// NewMockPermissionRegistry creates a mock registry with hardcoded sys_perm bits.
func NewMockPermissionRegistry() *MockPermissionRegistry {
	m := &MockPermissionRegistry{
		SysPermMap: make(map[string]int),
	}
	for bit, name := range SysPermBitNames {
		m.SysPermMap[name] = bit
	}
	return m
}

func (r *MockPermissionRegistry) GetCusPermBit(name string) int {
	return -1
}

func (r *MockPermissionRegistry) GetSysPermBit(name string) (int, bool) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	bit, ok := r.SysPermMap[name]
	return bit, ok
}

func (r *MockPermissionRegistry) GetCusPermMapping() map[string]int {
	return map[string]int{}
}

// RequireSysPerm checks whether the user has a specific sys_perm bit set.
// When sys_perm is 0 (no bitmap from IAM yet), the check passes through
// to maintain backward compatibility with existing JWT tokens.
func RequireSysPerm(bit int) gin.HandlerFunc {
	return func(c *gin.Context) {
		sysPerm := GetSysPerm(c.Request.Context())
		if sysPerm == 0 {
			c.Next()
			return
		}
		if sysPerm&(1<<bit) == 0 {
			c.AbortWithStatusJSON(http.StatusForbidden, gin.H{
				"code":    40303,
				"message": "当前账号无权执行此操作",
			})
			return
		}
		c.Next()
	}
}

// RequireSysPermOrRole is RequireSysPerm plus a business-role escape hatch
// (#2546 D13): the route passes when the caller holds the sys_perm bit OR when
// the caller's business role (JWT claims, see GetBusinessRole) is one of roles.
//
// The legacy sys_perm==0 pass-through is kept unchanged; platform-only writes
// must keep RequireSysPerm so a merchant admin can never reach them.
func RequireSysPermOrRole(bit int, roles ...string) gin.HandlerFunc {
	return func(c *gin.Context) {
		sysPerm := GetSysPerm(c.Request.Context())
		if sysPerm == 0 {
			c.Next()
			return
		}
		if sysPerm&(1<<bit) != 0 {
			c.Next()
			return
		}
		role := GetBusinessRole(c.Request.Context())
		for _, allowed := range roles {
			if role == allowed {
				c.Next()
				return
			}
		}
		c.AbortWithStatusJSON(http.StatusForbidden, gin.H{
			"code":    40303,
			"message": "当前账号无权执行此操作",
		})
	}
}

// RequireCusPerm checks whether the user has a specific cus_perm bit set.
// Uses the global PermissionRegistry to resolve name to bit position.
// When cus_perm is 0 (no bitmap from IAM yet), passes through for compatibility.
// If the bit is -1 (mock mode), the permission check is skipped (pass-through).
func RequireCusPerm(name string) gin.HandlerFunc {
	return func(c *gin.Context) {
		// #1964: 系统管理员/平台员工是 sys_perm 类角色，其 cus_perm 位图不含
		// 商户/网点/员工角色的权限位 → 会被误拒 40305。数据层 GetVisibleOrgIDs
		// 已对两者返回全量可见；此处门控层同步放行（customer/商户/网点/员工
		// 仍按下方位图严格校验，不回退既有隔离）。
		if isSystemLevelRole(c.Request.Context()) {
			c.Next()
			return
		}
		bit := PermissionRegistry.GetCusPermBit(name)
		if bit < 0 {
			c.Next()
			return
		}
		cusPerm := GetCusPerm(c.Request.Context())
		if cusPerm == 0 {
			c.Next()
			return
		}
		if cusPerm&(1<<bit) == 0 {
			c.AbortWithStatusJSON(http.StatusForbidden, gin.H{
				"code":    40305,
				"message": "当前账号无权执行此操作",
			})
			return
		}
		c.Next()
	}
}

// RequireCusPermStrict enforces a cus_perm bit with fail-closed semantics (#3516).
// Unlike RequireCusPerm it never bypasses system-level roles, never treats
// cus_perm == 0 as "legacy token pass-through", and rejects unknown/out-of-range
// permission codes. Only an explicit bit in the caller's cus_perm bitmap passes.
func RequireCusPermStrict(name string) gin.HandlerFunc {
	return func(c *gin.Context) {
		if PermissionRegistry == nil {
			c.AbortWithStatusJSON(http.StatusForbidden, gin.H{
				"code":    40305,
				"message": "当前账号无权执行此操作",
			})
			return
		}
		bit := PermissionRegistry.GetCusPermBit(name)
		if bit < 0 || bit >= 64 {
			c.AbortWithStatusJSON(http.StatusForbidden, gin.H{
				"code":    40305,
				"message": "当前账号无权执行此操作",
			})
			return
		}
		cusPerm := GetCusPerm(c.Request.Context())
		if cusPerm&(1<<uint(bit)) == 0 {
			c.AbortWithStatusJSON(http.StatusForbidden, gin.H{
				"code":    40305,
				"message": "当前账号无权执行此操作",
			})
			return
		}
		c.Next()
	}
}

// RequireAnyCusPerm is like RequireCusPerm but passes when ANY of the named
// permissions is granted (#1882 transition): newly introduced permissions
// (e.g. repair:start) are not yet present in IAM role-template bitmaps for
// existing users, so routes accept the legacy permission as a fallback until
// templates are resynced and users regranted. Unknown codes are ignored; when
// every code resolves to an unknown bit the check passes through.
func RequireAnyCusPerm(names ...string) gin.HandlerFunc {
	return func(c *gin.Context) {
		// #1964: 同 RequireCusPerm —— 系统管理员/平台员工全量放行。
		if isSystemLevelRole(c.Request.Context()) {
			c.Next()
			return
		}
		hasKnownBit := false
		matched := false
		cusPerm := GetCusPerm(c.Request.Context())
		for _, name := range names {
			bit := PermissionRegistry.GetCusPermBit(name)
			if bit < 0 {
				continue
			}
			hasKnownBit = true
			if cusPerm&(1<<bit) != 0 {
				matched = true
				break
			}
		}
		if !hasKnownBit || cusPerm == 0 || matched {
			c.Next()
			return
		}
		c.AbortWithStatusJSON(http.StatusForbidden, gin.H{
			"code":    40305,
			"message": "当前账号无权执行此操作",
		})
	}
}
