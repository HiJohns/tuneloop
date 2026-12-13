package services

// #3255 R3：镜像主角色派生按组织级别（D5）。
// 网点/加盟级 OWNER → site_admin；商户级 OWNER → merchant_admin。
//
// 机器可判定 token（scripts/verify-3255.sh 逐行过滤成 artifact）：
//
//	DERIVE_OWNER_SITE_SITE_ADMIN / DERIVE_OWNER_FRANCHISE_SITE_ADMIN
//	DERIVE_OWNER_MERCHANT_MERCHANT_ADMIN

import (
	"fmt"
	"testing"
)

func TestDeriveRolesOwnerByLevel3255(t *testing.T) {
	site := DeriveRoles(OrgLevelSite, IAMRoleOwner, nil)
	franchise := DeriveRoles(OrgLevelFranchise, IAMRoleOwner, nil)
	merchant := DeriveRoles(OrgLevelMerchant, IAMRoleOwner, nil)

	// 先 log token、后断言（#3255 D7）：缺陷版（R3.patch）也必须产出 NEG_ token。
	fmt.Printf("DERIVE_OWNER_SITE_SITE_ADMIN=%d\n", tokenBool3255(site.Primary == RoleSiteAdmin))
	fmt.Printf("DERIVE_OWNER_FRANCHISE_SITE_ADMIN=%d\n", tokenBool3255(franchise.Primary == RoleSiteAdmin))
	fmt.Printf("DERIVE_OWNER_MERCHANT_MERCHANT_ADMIN=%d\n", tokenBool3255(merchant.Primary == RoleMerchantAdmin))

	cases := []struct {
		name string
		got  string
		want string
	}{
		{"site", site.Primary, RoleSiteAdmin},
		{"franchise", franchise.Primary, RoleSiteAdmin},
		{"merchant", merchant.Primary, RoleMerchantAdmin},
	}
	for _, tc := range cases {
		if tc.got != tc.want {
			t.Fatalf("%s OWNER derived role = %q, want %q", tc.name, tc.got, tc.want)
		}
	}

	// owner ⊃ admin：网点/加盟级 OWNER 不得被派生为高于/低于 site_admin 的值。
	if site.Primary == RoleMerchantAdmin || franchise.Primary == RoleMerchantAdmin {
		t.Fatalf("网点/加盟级 OWNER 不得派生为 merchant_admin（越权面）")
	}
}

func tokenBool3255(v bool) int {
	if v {
		return 1
	}
	return 0
}
