package services

// #2690 R1（#3257 翻转）：写侧关系角色判定从「静默归一」改为「fail-closed 校验」。
//
// 历史：`NormalizeIAMRelationRole` 把任意角色码收敛到白名单，白名单外一律回落 STAFF。
// 该兜底在 #2690 时是修 bug 的手段，但它让**客户角色**（`repair_technician` / `staff` /
// `site_member` …）以「关系角色」身份落到 `user_org_relations.role`，或静默改变调用方语义
// （#3054 存量 5 行）。#3257 起该函数被删除，改为 `ResolveIAMRelationRole`：
//   - 4 个规范值（OWNER / ADMIN / STAFF / member）通过并原样返回；
//   - 其余 8 类输入（客户角色、业务码、大小写变体、空值）返回 ErrInvalidIAMRelationRole。
//
// 断言覆盖矩阵列出的输入形态；token 用 `RESOLVE2690_` 前缀，与 #3257 的合同 token 不重叠。

import (
	"errors"
	"fmt"
	"testing"
)

func intToken2690(ok bool) int {
	if ok {
		return 1
	}
	return 0
}

func TestResolveIAMRelationRole_2690(t *testing.T) {
	canonical := []string{IAMRoleOwner, IAMRoleAdmin, IAMRoleStaff, IAMRoleMember}
	nonCanonical := []string{
		"repair_technician", // 客户角色（技师身份只写 functional_roles）
		"REPAIR_TECHNICIAN", // 大小写变体
		"merchant_admin",    // 业务码
		"tenant_admin",      // 业务码
		"site_admin",        // 业务码
		"user",              // 业务码
		"",                  // 空值
		"staff",             // 客户角色（小写）
	}

	accepted := 0
	for _, role := range canonical {
		got, err := ResolveIAMRelationRole(role)
		if err == nil && got == role {
			accepted++
		} else {
			t.Errorf("ResolveIAMRelationRole(%q) 必须通过，实际 got=%q err=%v", role, got, err)
		}
	}

	rejected := 0
	for _, role := range nonCanonical {
		got, err := ResolveIAMRelationRole(role)
		ok := got == "" && errors.Is(err, ErrInvalidIAMRelationRole)
		if ok {
			rejected++
		} else {
			t.Errorf("ResolveIAMRelationRole(%q) 必须拒绝（got=%q err=%v）", role, got, err)
		}
		fmt.Printf("RESOLVE2690_CASE=%q rejected=%d\n", role, intToken2690(ok))
	}

	fmt.Printf("RESOLVE2690_CANONICAL_ACCEPT=%d\n", accepted)
	fmt.Printf("RESOLVE2690_NONCANONICAL_REJECT=%d\n", rejected)

	if accepted != len(canonical) {
		t.Fatalf("RESOLVE2690_CANONICAL_ACCEPT=%d (want %d)", accepted, len(canonical))
	}
	if rejected != len(nonCanonical) {
		t.Fatalf("RESOLVE2690_NONCANONICAL_REJECT=%d (want %d)", rejected, len(nonCanonical))
	}
}

// TestNormalizeIAMRelationRoleRemoved_2690 固化「静默兜底已不存在」这一事实：
// 删除而非改名，避免同名函数以旧语义复活。
func TestNormalizeIAMRelationRoleRemoved_2690(t *testing.T) {
	if _, ok := IAMRelationRoles[IAMRoleRepairTechnician]; ok {
		t.Fatalf("白名单不得包含 %q", IAMRoleRepairTechnician)
	}
	if len(IAMRelationRoles) != 4 {
		t.Fatalf("白名单必须恰好 4 个值，实际 %d", len(IAMRelationRoles))
	}
}
