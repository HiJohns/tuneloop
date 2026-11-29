package services

// #2690 R1：`NormalizeIAMRelationRole` 必须把任意角色码收敛到 IAM 关系角色白名单。
//
// 为什么表驱动：归一函数是写入侧的最后一道闸（`IAMClient` 4 个角色写入口都调用它），
// 只要漏一个取值形态（大小写、业务码、空值、带空白），脏角色就会被持续写进
// `user_org_relations.role`（#2690 根因）。断言覆盖矩阵列出的 15 个字面量。

import (
	"fmt"
	"testing"
)

type normalizeCase2690 struct {
	input string
	want  string
}

func intToken2690(ok bool) int {
	if ok {
		return 1
	}
	return 0
}

func TestNormalizeIAMRelationRole_2690(t *testing.T) {
	cases := []normalizeCase2690{
		{"OWNER", IAMRoleOwner},
		{"owner", IAMRoleOwner},
		{"Owner", IAMRoleOwner},
		{"ADMIN", IAMRoleAdmin},
		{"admin", IAMRoleAdmin},
		{"STAFF", IAMRoleStaff},
		{"staff", IAMRoleStaff},
		{"repair_technician", IAMRoleRepairTechnician},
		{"REPAIR_TECHNICIAN", IAMRoleRepairTechnician},
		{"merchant_admin", IAMRoleStaff},
		{"tenant_admin", IAMRoleStaff},
		{"site_admin", IAMRoleStaff},
		{"user", IAMRoleStaff},
		{"", IAMRoleStaff},
		{"  STAFF  ", IAMRoleStaff},
	}

	fails := 0
	for _, tc := range cases {
		got := NormalizeIAMRelationRole(tc.input)
		ok := got == tc.want
		if !ok {
			fails++
		}
		fmt.Printf("NORMALIZE_CASE=%q got=%s ok=%d\n", tc.input, got, intToken2690(ok))
	}

	fmt.Printf("NORMALIZE_OWNER=%s\n", NormalizeIAMRelationRole("OWNER"))
	fmt.Printf("NORMALIZE_lower_owner=%s\n", NormalizeIAMRelationRole("owner"))
	fmt.Printf("NORMALIZE_ADMIN=%s\n", NormalizeIAMRelationRole("ADMIN"))
	fmt.Printf("NORMALIZE_STAFF_TRIMMED=%s\n", NormalizeIAMRelationRole("  STAFF  "))
	fmt.Printf("NORMALIZE_REPAIR_UPPER=%s\n", NormalizeIAMRelationRole("REPAIR_TECHNICIAN"))
	fmt.Printf("NORMALIZE_MERCHANT_ADMIN_CODE=%s\n", NormalizeIAMRelationRole("merchant_admin"))
	fmt.Printf("NORMALIZE_EMPTY=%s\n", NormalizeIAMRelationRole(""))
	fmt.Printf("NORMALIZE_FAIL=%d\n", fails)

	if fails > 0 {
		t.Fatalf("NORMALIZE_FAIL=%d（归一结果与白名单期望不符）", fails)
	}
}
