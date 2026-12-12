package middleware

// #3234 R1：可见范围唯一谓词 —— 可见范围 = 当前登录组织上下文。
//
// 判定要求（Accepted Plan §2 D1 / §3 F5）：
//   - 商户直属身份（oid == tid == 商户根，**没有** site_members 行）→ 商户子树；
//     覆盖 merchant_staff（关系角色 STAFF）、商户直属 member、商户级技师
//     （fn 含 repair_technician）。技师不再有独立可见范围分支（#2849 的商户子树
//     是本条判定的真子集，#3257 的 fn 谓词由 visible_org_fn_3257_test.go 守护）。
//   - 网点级身份（oid != tid）→ 本组织（不扩面）；site_admin 为本组织 + 下级网点。
//   - 顾客（无组织）→ 空集；他商户（O / OS）在任何身份下都不得进入可见集。
//
// 组织树由 visible_org_2849_test.go 的 httptest IAM 夹具提供（M / S1 / S2 / S3 /
// 他商户 O / OS）并注入真实 *services.IAMClient：用 nil 客户端会走 getOrgDescendants
// 的降级路径（只返回 [orgID]），用例恒真（假绿）。
//
// 机器可判定 token（scripts/verify-3234.sh r1 逐行过滤成 artifact）：
//
//	VIS_MERCHANT_STAFF_ORGS=4
//	VIS_MERCHANT_STAFF_HAS_ROOT=1
//	VIS_MERCHANT_MEMBER_ORGS=4
//	VIS_MERCHANT_TECH_ORGS=4
//	VIS_SITE_STAFF_ORGS=1
//	VIS_SITE_ADMIN_ORGS=2
//	VIS_CUSTOMER_ORGS=0
//	VIS_CROSS_MERCHANT=0

import (
	"fmt"
	"testing"

	"github.com/stretchr/testify/require"
)

type visibleOrgCase3234 struct {
	name      string
	tenant    string
	org       string
	role      string
	funcRoles []string
	want      []string // 精确期望集合（空切片 = 空集）
}

func TestVisibleOrgIDs3234(t *testing.T) {
	client := newVisibleOrgIAM2849(t)

	merchantSubtree := []string{
		visMerchantOrg2849, visSite1Org2849, visSite2Org2849, visSite3Org2849,
	}
	cases := []visibleOrgCase3234{
		// ① 商户直属身份：oid == tid == 商户根（无 site_members 行）→ 商户子树。
		{name: "MERCHANT_STAFF", tenant: visMerchantOrg2849, org: visMerchantOrg2849, role: "STAFF", want: merchantSubtree},
		{name: "MERCHANT_MEMBER", tenant: visMerchantOrg2849, org: visMerchantOrg2849, role: "member", want: merchantSubtree},
		{name: "MERCHANT_TECH", tenant: visMerchantOrg2849, org: visMerchantOrg2849, role: "repair_technician", funcRoles: []string{"repair_technician"}, want: merchantSubtree},
		// ② 网点级身份 → 本组织；site_admin = 本组织 + 下级网点（S3）。
		{name: "SITE_STAFF", tenant: visMerchantOrg2849, org: visSite1Org2849, role: "STAFF", want: []string{visSite1Org2849}},
		{name: "SITE_ADMIN", tenant: visMerchantOrg2849, org: visSite1Org2849, role: "ADMIN", want: []string{visSite1Org2849, visSite3Org2849}},
		// ③ 顾客（JWT oid 为空）→ 无组织范围。
		{name: "CUSTOMER", tenant: visMerchantOrg2849, org: "", role: "USER", want: nil},
	}

	mismatch := 0
	sets := make(map[string]map[string]bool, len(cases))
	for _, c := range cases {
		ids, err := GetVisibleOrgIDs(ctxVisible2849(visibleOrgCase2849{
			name: c.name, tenant: c.tenant, org: c.org, role: c.role, funcRoles: c.funcRoles,
		}, client))
		require.NoError(t, err, "%s: GetVisibleOrgIDs must not fail", c.name)
		set := orgSet2849(ids)
		sets[c.name] = set

		if len(ids) != len(c.want) {
			mismatch++
			t.Errorf("%s: got %v (n=%d), want n=%d", c.name, ids, len(ids), len(c.want))
		}
		for _, want := range c.want {
			if !set[want] {
				mismatch++
				t.Errorf("%s: missing %s in %v", c.name, want, ids)
			}
		}
		// 集合之外不得有额外元素（精确集合，不是「至少含」）。
		wantSet := orgSet2849(c.want)
		for _, got := range ids {
			if !wantSet[got] {
				mismatch++
				t.Errorf("%s: unexpected org %s in %v", c.name, got, ids)
			}
		}

		switch c.name {
		case "MERCHANT_STAFF":
			hasRoot := 0
			if set[visMerchantOrg2849] {
				hasRoot = 1
			}
			fmt.Printf("VIS_MERCHANT_STAFF_ORGS=%d\n", len(ids))
			fmt.Printf("VIS_MERCHANT_STAFF_HAS_ROOT=%d\n", hasRoot)
		case "MERCHANT_MEMBER":
			fmt.Printf("VIS_MERCHANT_MEMBER_ORGS=%d\n", len(ids))
		case "MERCHANT_TECH":
			fmt.Printf("VIS_MERCHANT_TECH_ORGS=%d\n", len(ids))
		case "SITE_STAFF":
			fmt.Printf("VIS_SITE_STAFF_ORGS=%d\n", len(ids))
		case "SITE_ADMIN":
			fmt.Printf("VIS_SITE_ADMIN_ORGS=%d\n", len(ids))
		case "CUSTOMER":
			fmt.Printf("VIS_CUSTOMER_ORGS=%d\n", len(ids))
		}
	}

	// 跨商户面：任何身份都不得把他商户（O / OS）纳入可见集。
	cross := 0
	for _, set := range sets {
		for _, other := range []string{visOtherMerchantOrg2849, visOtherSiteOrg2849} {
			if set[other] {
				cross++
			}
		}
	}
	if cross != 0 {
		mismatch++
	}
	fmt.Printf("VIS_CROSS_MERCHANT=%d\n", cross)

	if mismatch != 0 {
		t.Fatalf("visible-org matrix mismatch=%d", mismatch)
	}
}
