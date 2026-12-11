package services

// #3257 D-12：`IsMerchantLevelTechnician` 按**功能角色**判定的独立验收
// （open worktree 的既有 8 例在 `technician_scope_test.go` 原位补 fn，token 不变；
// 本文件只承载 fn 语义的新增/负例，避免把历史一次性证据 runner 的
// `SCOPE_CASES=8` 变成假回归 —— D-16）。
//
// 口径（Accepted Plan R7）：
//   - 关系角色 STAFF + fn 含 repair_technician + oid==tid → 商户级技师（true）；
//   - 只有关系角色（无 fn）→ false（迁移前的「关系角色=repair_technician」不再生效）；
//   - fn 含技师但 oid!=tid（存量网点技师）→ false（不扩面，#2849 D6）；
//   - 无 fn → false。
//
// 机器可判定 token（scripts/verify-3257.sh r7）：
//
//	FN_TECH_CASES=4
//	FN_TECH_MISMATCH=0
//	FN_MERCHANT_TECH_TRUE=1
//	FN_RELATION_ONLY_FALSE=1
//	FN_SITE_TECH_FALSE=1
//	FN_EMPTY_FN_FALSE=1

import (
	"fmt"
	"testing"
)

const (
	fnMerchant3257 = "32570000-0000-4000-8000-000000000001"
	fnSite3257     = "32570000-0000-4000-8000-000000000002"
)

func TestTechnicianScopeFn3257(t *testing.T) {
	cases := []struct {
		name      string
		funcRoles []string
		orgID     string
		tenantID  string
		want      bool
	}{
		{
			name:      "RELATION_STAFF_WITH_FN_AT_ROOT",
			funcRoles: []string{"repair_technician"},
			orgID:     fnMerchant3257,
			tenantID:  fnMerchant3257,
			want:      true,
		},
		{
			name:      "RELATION_STAFF_WITHOUT_FN",
			funcRoles: nil,
			orgID:     fnMerchant3257,
			tenantID:  fnMerchant3257,
			want:      false,
		},
		{
			name:      "FN_TECH_AT_SITE",
			funcRoles: []string{"repair_technician"},
			orgID:     fnSite3257,
			tenantID:  fnMerchant3257,
			want:      false,
		},
		{
			name:      "EMPTY_FN_AT_ROOT",
			funcRoles: []string{},
			orgID:     fnMerchant3257,
			tenantID:  fnMerchant3257,
			want:      false,
		},
	}

	mismatch := 0
	tokens := map[string]int{}
	for _, c := range cases {
		got := IsMerchantLevelTechnician(c.funcRoles, c.orgID, c.tenantID)
		ok := got == c.want
		if !ok {
			mismatch++
			t.Errorf("%s: got %v want %v (fn=%v oid=%q tid=%q)", c.name, got, c.want, c.funcRoles, c.orgID, c.tenantID)
		}
		tokens[c.name] = 0
		if got {
			tokens[c.name] = 1
		}
	}

	// fn 混合形态回归：多角色用户（含其它 fn 码）仍应判为技师。
	mixed := IsMerchantLevelTechnician([]string{"merchant_staff", "repair_technician"}, fnMerchant3257, fnMerchant3257)
	if !mixed {
		mismatch++
		t.Errorf("MULTI_FN_WITH_TECHNICIAN: got false, want true")
	}

	fmt.Printf("FN_TECH_CASES=%d\n", len(cases))
	fmt.Printf("FN_TECH_MISMATCH=%d\n", mismatch)
	fmt.Printf("FN_MERCHANT_TECH_TRUE=%d\n", tokens["RELATION_STAFF_WITH_FN_AT_ROOT"])
	fmt.Printf("FN_RELATION_ONLY_FALSE=%d\n", 1-tokens["RELATION_STAFF_WITHOUT_FN"])
	fmt.Printf("FN_SITE_TECH_FALSE=%d\n", 1-tokens["FN_TECH_AT_SITE"])
	fmt.Printf("FN_EMPTY_FN_FALSE=%d\n", 1-tokens["EMPTY_FN_AT_ROOT"])
	if mismatch != 0 {
		t.Fatalf("technician fn predicate mismatch=%d", mismatch)
	}
}
