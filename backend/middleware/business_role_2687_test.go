package middleware

import (
	"context"
	"fmt"
	"testing"
)

// #2687：merchant_admin 白名单回归（Follow-up of #2681）。
//
// 根因：#2681 只把 `role ∈ {STAFF, WORKER}` 前移到 `tid == oid` 之前，
// `tid == oid ⇒ merchant_admin` 这一**结构性兜底**仍在，且不区分角色码。
// 商户根组织（tid == oid 恒真）下，`repair_technician`（商户级维修师邀请）、
// `member`（默认直属邀请）以及任意未知码都被升格为 merchant_admin。
//
// 本用例锁定收敛后的判定：merchant_admin 只认 IAM 关系角色 OWNER / ADMIN。
// 上下文键与 IAMInterceptor 注入的 claims 一致（ContextKeyRole /
// ContextKeyTenantID / ContextKeyOrgID / ContextKeyFunctionalRoles）。
//
// 机器可判定 token（scripts/verify-2687.sh 逐行过滤成 artifact）：
//
//	BR2687_CASE=<name> got=<business_role> want=<business_role> ok=<0|1>

const (
	// merchantOrg2687 商户根组织：商户直属成员的 users.org_id，即 JWT tid == oid。
	merchantOrg2687 = "bd6bfa4b-0000-4000-8000-000000002687"
	// siteOrg2687 网点组织：tid != oid 的站点维度身份。
	siteOrg2687 = "bd6bfa4b-0000-4000-8000-000000002688"
	// platformOrg2687 平台根组织：由 SetPlatformRootOrgIDForTesting 注入。
	platformOrg2687 = "11111111-1111-4111-8111-000000002687"
)

type businessRoleCase2687 struct {
	name    string
	tenant  string
	org     string
	role    string
	fnRoles []string
	want    string
}

// negativeRoleMatrix2687（R1）：商户根组织下的非管理员角色码，一律不得是 merchant_admin。
// `*_CODE` 后缀表示「业务角色码被当关系角色写入」的存量形态（#2687 数据侧实测存在）。
var negativeRoleMatrix2687 = []businessRoleCase2687{
	{name: "N_MEMBER_ROOT", tenant: merchantOrg2687, org: merchantOrg2687, role: "member", want: BusinessRoleSiteMember},
	{name: "N_REPAIR_TECH_ROOT", tenant: merchantOrg2687, org: merchantOrg2687, role: "repair_technician", want: BusinessRoleSiteMember},
	{name: "N_MERCHANT_ADMIN_CODE_ROOT", tenant: merchantOrg2687, org: merchantOrg2687, role: "merchant_admin", want: BusinessRoleSiteMember},
	{name: "N_TENANT_ADMIN_CODE_ROOT", tenant: merchantOrg2687, org: merchantOrg2687, role: "tenant_admin", want: BusinessRoleSiteMember},
	{name: "N_UNKNOWN_ROOT", tenant: merchantOrg2687, org: merchantOrg2687, role: "unknown_code", want: BusinessRoleSiteMember},
}

// regressionMatrix2687（R2）：白名单正例 + #2681 既有语义 + 系统/平台/顾客分支。
var regressionMatrix2687 = []businessRoleCase2687{
	{name: "P_OWNER_ROOT", tenant: merchantOrg2687, org: merchantOrg2687, role: "OWNER", want: BusinessRoleMerchantAdmin},
	{name: "P_ADMIN_ROOT", tenant: merchantOrg2687, org: merchantOrg2687, role: "ADMIN", want: BusinessRoleMerchantAdmin},

	{name: "REG_STAFF_ROOT", tenant: merchantOrg2687, org: merchantOrg2687, role: "STAFF", want: BusinessRoleSiteMember},
	{name: "REG_WORKER_ROOT", tenant: merchantOrg2687, org: merchantOrg2687, role: "WORKER", want: BusinessRoleSiteMember},
	{name: "REG_ADMIN_SITE", tenant: merchantOrg2687, org: siteOrg2687, role: "ADMIN", want: BusinessRoleSiteAdmin},
	{name: "REG_STAFF_SITE", tenant: merchantOrg2687, org: siteOrg2687, role: "STAFF", want: BusinessRoleSiteMember},
	{name: "REG_OWNER_SITE", tenant: merchantOrg2687, org: siteOrg2687, role: "OWNER", want: BusinessRoleSiteAdmin}, // #3255 翻转：owner ⊃ admin

	{name: "SYS_NAMESPACE_ADMIN", tenant: merchantOrg2687, org: siteOrg2687, role: "NAMESPACE_ADMIN", want: BusinessRoleSystemAdmin},
	{name: "SYS_FN_NAMESPACE_ADMIN", tenant: merchantOrg2687, org: merchantOrg2687, role: "STAFF", fnRoles: []string{"namespace_admin"}, want: BusinessRoleSystemAdmin},
	{name: "SYS_EMPTY_TENANT", tenant: "", org: siteOrg2687, role: "ADMIN", want: BusinessRoleSystemAdmin},
	{name: "SYS_PLATFORM_STAFF", tenant: merchantOrg2687, org: platformOrg2687, role: "STAFF", want: BusinessRolePlatformStaff},
	{name: "SYS_USER", tenant: merchantOrg2687, org: siteOrg2687, role: "USER", want: BusinessRoleCustomer},
	{name: "SYS_EMPTY_ROLE", tenant: merchantOrg2687, org: siteOrg2687, role: "", want: BusinessRoleCustomer},
}

func contextForBusinessRole2687(c businessRoleCase2687) context.Context {
	ctx := context.Background()
	ctx = context.WithValue(ctx, ContextKeyTenantID, c.tenant)
	ctx = context.WithValue(ctx, ContextKeyOrgID, c.org)
	ctx = context.WithValue(ctx, ContextKeyRole, c.role)
	ctx = context.WithValue(ctx, ContextKeyFunctionalRoles, c.fnRoles)
	return ctx
}

func runBusinessRoleMatrix2687(t *testing.T, cases []businessRoleCase2687) (fail int) {
	t.Helper()
	originalPlatformRoot := PlatformRootOrgID()
	SetPlatformRootOrgIDForTesting(platformOrg2687)
	defer SetPlatformRootOrgIDForTesting(originalPlatformRoot)

	for _, c := range cases {
		c := c
		t.Run(c.name, func(t *testing.T) {
			got := GetBusinessRole(contextForBusinessRole2687(c))
			ok := got == c.want
			fmt.Printf("BR2687_CASE=%s got=%s want=%s ok=%d\n", c.name, got, c.want, map[bool]int{true: 1, false: 0}[ok])
			if !ok {
				fail++
				t.Fatalf("%s: role=%q tid=%q oid=%q fn_roles=%v -> got %q, want %q",
					c.name, c.role, c.tenant, c.org, c.fnRoles, got, c.want)
			}
		})
	}
	return fail
}

// TestGetBusinessRole_MerchantRootNonAdmin_2687 是 R1：商户根组织下的
// `member` / `repair_technician` / 业务码 / 未知码一律判 site_member。
func TestGetBusinessRole_MerchantRootNonAdmin_2687(t *testing.T) {
	runBusinessRoleMatrix2687(t, negativeRoleMatrix2687)
}

// TestGetBusinessRole_NonAdminNotMerchantAdmin_2687 是 R1 的显式负例：
// 断言写成「不等于 merchant_admin」，避免矩阵口径被改成另一个非管理员取值后
// 负例失效（例如有人把期望改成 site_admin 而缺陷依旧）。
func TestGetBusinessRole_NonAdminNotMerchantAdmin_2687(t *testing.T) {
	originalPlatformRoot := PlatformRootOrgID()
	SetPlatformRootOrgIDForTesting(platformOrg2687)
	defer SetPlatformRootOrgIDForTesting(originalPlatformRoot)

	hits := 0
	for _, c := range negativeRoleMatrix2687 {
		got := GetBusinessRole(contextForBusinessRole2687(c))
		if got == BusinessRoleMerchantAdmin {
			hits++
			t.Errorf("%s: role=%q 被升格为 merchant_admin", c.name, c.role)
		}
	}
	fmt.Printf("NON_ADMIN_ROLE_HITS=%d\n", hits)
	fmt.Printf("NON_ADMIN_ROLE_CASES=%d\n", len(negativeRoleMatrix2687))
}

// TestGetBusinessRole_MerchantAdminRegression_2687 是 R2：OWNER/ADMIN 白名单与
// #2681 既有语义全部不回归（同一矩阵在 verify-2687.sh r2 中与新用例一并复跑）。
func TestGetBusinessRole_MerchantAdminRegression_2687(t *testing.T) {
	runBusinessRoleMatrix2687(t, regressionMatrix2687)
}

// TestGetBusinessRole_2681MatrixStillGreen_2687 直接复跑 #2681 的既有矩阵，
// 证明本单收敛未破坏上一单的冻结口径（翻转 0 处断言）。
func TestGetBusinessRole_2681MatrixStillGreen_2687(t *testing.T) {
	originalPlatformRoot := PlatformRootOrgID()
	SetPlatformRootOrgIDForTesting(platformOrg2681)
	defer SetPlatformRootOrgIDForTesting(originalPlatformRoot)

	fail := 0
	for _, c := range businessRoleMatrix2681 {
		got := GetBusinessRole(contextForBusinessRole2681(c))
		ok := got == c.want
		if !ok {
			fail++
			t.Errorf("#2681 矩阵回归失败：%s role=%q tid=%q oid=%q -> got %q, want %q",
				c.name, c.role, c.tenant, c.org, got, c.want)
		}
	}
	fmt.Printf("LEGACY_2681_CASES=%d\n", len(businessRoleMatrix2681))
	fmt.Printf("LEGACY_2681_FAIL=%d\n", fail)
}
