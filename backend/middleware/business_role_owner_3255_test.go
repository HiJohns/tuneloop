package middleware

// #3255 R3：`owner ⊃ admin` 继承 —— 网点/加盟级 OWNER 必须至少是 site_admin，
// 商户级 OWNER 仍是 merchant_admin。
//
// 机器可判定 token（scripts/verify-3255.sh 逐行过滤成 artifact）：
//
//	OWNER_SITE_BUSINESS_ROLE_SITE_ADMIN / OWNER_MERCHANT_BUSINESS_ROLE_MERCHANT_ADMIN
//	OWNER_IS_ADMIN_SUBSET

import (
	"context"
	"fmt"
	"testing"
)

const (
	ownerMerchantOrg3255 = "b7d1c0de-0000-4000-8000-000000003255"
	ownerSiteOrg3255     = "b7d1c0de-0000-4000-8000-000000003256"
)

func businessRoleForOwner3255(tenant, org, role string) string {
	ctx := context.Background()
	ctx = context.WithValue(ctx, ContextKeyTenantID, tenant)
	ctx = context.WithValue(ctx, ContextKeyOrgID, org)
	ctx = context.WithValue(ctx, ContextKeyRole, role)
	return GetBusinessRole(ctx)
}

// isAdminBusinessRole3255 reports whether the value carries admin capability.
// `owner ⇒ admin` means an OWNER's business role must land on one of these.
func isAdminBusinessRole3255(role string) bool {
	return role == BusinessRoleMerchantAdmin || role == BusinessRoleSiteAdmin || role == BusinessRoleSystemAdmin
}

func TestOwnerImpliesAdmin3255(t *testing.T) {
	siteOwner := businessRoleForOwner3255(ownerMerchantOrg3255, ownerSiteOrg3255, "OWNER")
	merchantOwner := businessRoleForOwner3255(ownerMerchantOrg3255, ownerMerchantOrg3255, "OWNER")

	if siteOwner != BusinessRoleSiteAdmin {
		t.Fatalf("网点级 OWNER business role = %q, want %q", siteOwner, BusinessRoleSiteAdmin)
	}
	if merchantOwner != BusinessRoleMerchantAdmin {
		t.Fatalf("商户级 OWNER business role = %q, want %q", merchantOwner, BusinessRoleMerchantAdmin)
	}

	subset := 0
	if isAdminBusinessRole3255(siteOwner) && isAdminBusinessRole3255(merchantOwner) {
		subset = 1
	}
	if subset != 1 {
		t.Fatalf("owner ⇒ admin 不成立：site=%q merchant=%q", siteOwner, merchantOwner)
	}

	fmt.Printf("OWNER_SITE_BUSINESS_ROLE_SITE_ADMIN=%d\n", boolToken3255(siteOwner == BusinessRoleSiteAdmin))
	fmt.Printf("OWNER_MERCHANT_BUSINESS_ROLE_MERCHANT_ADMIN=%d\n", boolToken3255(merchantOwner == BusinessRoleMerchantAdmin))
	fmt.Printf("OWNER_IS_ADMIN_SUBSET=%d\n", subset)
}

func boolToken3255(v bool) int {
	if v {
		return 1
	}
	return 0
}
