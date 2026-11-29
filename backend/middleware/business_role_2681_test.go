package middleware

import (
	"context"
	"fmt"
	"testing"
)

// #2681：GetBusinessRole 判定顺序回归。
//
// 根因：`tid == oid` 分支先于 IAM 关系角色判定执行，而商户直属员工的
// users.org_id 就是商户根组织（merchants.org_id）→ 直属员工（IAM 关系角色
// STAFF/WORKER）恒被判为 merchant_admin（界面徽标「管理员」+ 权限面越界）。
//
// 表驱动夹具：真实角色组合 × tid/oid 关系，上下文键与 IAMInterceptor 注入的
// claims 完全一致（ContextKeyRole / ContextKeyTenantID / ContextKeyOrgID /
// ContextKeyFunctionalRoles），不经过 HTTP/DB。
//
// 每个用例打印机器可判定 token（scripts/verify-2681.sh 逐行过滤成 artifact）：
//
//	BR_CASE=<name> got=<business_role> want=<business_role> ok=<0|1>

const (
	// merchantOrg2681 商户根组织：商户直属成员的 users.org_id，即 JWT tid == oid。
	merchantOrg2681 = "bd6bfa4b-0000-4000-8000-000000000001"
	// siteOrg2681 网点组织：tid != oid 的站点维度身份。
	siteOrg2681 = "bd6bfa4b-0000-4000-8000-000000000002"
	// platformOrg2681 平台根组织：由 SetPlatformRootOrgIDForTesting 注入。
	platformOrg2681 = "11111111-1111-4111-8111-111111111111"
)

type businessRoleCase2681 struct {
	name    string
	tenant  string
	org     string
	role    string
	fnRoles []string
	want    string
}

// businessRoleMatrix2681 覆盖 R1–R5：
//   - R1 商户直属员工（STAFF/WORKER + tid==oid）→ site_member（负例：不得 merchant_admin）
//   - R2 商户管理员（OWNER/ADMIN + tid==oid）→ merchant_admin（不回归）
//   - R3 网点管理员（ADMIN + tid!=oid）→ site_admin（不回归）
//   - R4 网点员工（STAFF/WORKER + tid!=oid）→ site_member（不回归）
//   - R5 系统管理员 / 平台员工 / 顾客（不回归）
var businessRoleMatrix2681 = []businessRoleCase2681{
	{name: "R1_STAFF_MERCHANT_ROOT", tenant: merchantOrg2681, org: merchantOrg2681, role: "STAFF", want: BusinessRoleSiteMember},
	{name: "R1_WORKER_MERCHANT_ROOT", tenant: merchantOrg2681, org: merchantOrg2681, role: "WORKER", want: BusinessRoleSiteMember},

	{name: "R2_OWNER_MERCHANT_ROOT", tenant: merchantOrg2681, org: merchantOrg2681, role: "OWNER", want: BusinessRoleMerchantAdmin},
	{name: "R2_ADMIN_MERCHANT_ROOT", tenant: merchantOrg2681, org: merchantOrg2681, role: "ADMIN", want: BusinessRoleMerchantAdmin},

	{name: "R3_ADMIN_SITE", tenant: merchantOrg2681, org: siteOrg2681, role: "ADMIN", want: BusinessRoleSiteAdmin},

	{name: "R4_STAFF_SITE", tenant: merchantOrg2681, org: siteOrg2681, role: "STAFF", want: BusinessRoleSiteMember},
	{name: "R4_WORKER_SITE", tenant: merchantOrg2681, org: siteOrg2681, role: "WORKER", want: BusinessRoleSiteMember},

	{name: "R5_NAMESPACE_ADMIN", tenant: merchantOrg2681, org: siteOrg2681, role: "NAMESPACE_ADMIN", want: BusinessRoleSystemAdmin},
	{name: "R5_FN_NAMESPACE_ADMIN", tenant: merchantOrg2681, org: merchantOrg2681, role: "STAFF", fnRoles: []string{"namespace_admin"}, want: BusinessRoleSystemAdmin},
	{name: "R5_EMPTY_TENANT", tenant: "", org: siteOrg2681, role: "ADMIN", want: BusinessRoleSystemAdmin},
	{name: "R5_PLATFORM_STAFF", tenant: merchantOrg2681, org: platformOrg2681, role: "STAFF", want: BusinessRolePlatformStaff},
	{name: "R5_USER", tenant: merchantOrg2681, org: siteOrg2681, role: "USER", want: BusinessRoleCustomer},
	{name: "R5_EMPTY_ROLE", tenant: merchantOrg2681, org: siteOrg2681, role: "", want: BusinessRoleCustomer},
}

func contextForBusinessRole2681(c businessRoleCase2681) context.Context {
	ctx := context.Background()
	ctx = context.WithValue(ctx, ContextKeyTenantID, c.tenant)
	ctx = context.WithValue(ctx, ContextKeyOrgID, c.org)
	ctx = context.WithValue(ctx, ContextKeyRole, c.role)
	ctx = context.WithValue(ctx, ContextKeyFunctionalRoles, c.fnRoles)
	return ctx
}

func TestGetBusinessRole_RoleMatrix_2681(t *testing.T) {
	originalPlatformRoot := PlatformRootOrgID()
	SetPlatformRootOrgIDForTesting(platformOrg2681)
	defer SetPlatformRootOrgIDForTesting(originalPlatformRoot)

	for _, c := range businessRoleMatrix2681 {
		c := c
		t.Run(c.name, func(t *testing.T) {
			got := GetBusinessRole(contextForBusinessRole2681(c))
			ok := got == c.want
			fmt.Printf("BR_CASE=%s got=%s want=%s ok=%d\n", c.name, got, c.want, map[bool]int{true: 1, false: 0}[ok])
			if !ok {
				t.Fatalf("%s: role=%q tid=%q oid=%q fn_roles=%v -> got %q, want %q",
					c.name, c.role, c.tenant, c.org, c.fnRoles, got, c.want)
			}
		})
	}
}

// TestGetBusinessRole_MerchantStaffNotAdmin_2681 是 #2681 的显式负例：
// 商户直属员工（role=STAFF + tid==oid）**不得**被判为 merchant_admin。
// 与矩阵 R1 同口径，但断言写成「不等于 merchant_admin」，避免矩阵口径被悄悄
// 改成另一个员工取值后负例失效。
func TestGetBusinessRole_MerchantStaffNotAdmin_2681(t *testing.T) {
	originalPlatformRoot := PlatformRootOrgID()
	SetPlatformRootOrgIDForTesting(platformOrg2681)
	defer SetPlatformRootOrgIDForTesting(originalPlatformRoot)

	for _, role := range []string{"STAFF", "WORKER"} {
		ctx := contextForBusinessRole2681(businessRoleCase2681{
			tenant: merchantOrg2681,
			org:    merchantOrg2681,
			role:   role,
		})
		got := GetBusinessRole(ctx)
		fmt.Printf("BR_NEGATIVE_ROLE=%s got=%s is_merchant_admin=%d\n", role, got, map[bool]int{true: 1, false: 0}[got == BusinessRoleMerchantAdmin])
		if got == BusinessRoleMerchantAdmin {
			t.Fatalf("%s at merchant root org (tid==oid) must NOT be merchant_admin (got %q)", role, got)
		}
	}
}
