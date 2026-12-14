package services

// #3257 R1：IAM 关系角色白名单只允许 OWNER / ADMIN / STAFF / member，
// 客户角色（`staff` / `repair_technician` / `merchant_staff` / `site_member` / …）禁止写入。
//
// 缺陷形态（#3054 预生产实测）：`user_org_relations.role` 出现 `repair_technician`（4 行）
// 与 `staff`（1 行，小写）—— 旧实现把 customer role 当关系角色写入，或靠
// `NormalizeIAMRelationRole` 静默降级成 STAFF，使「关系角色」列的语义不可判定。
//
// 本文件覆盖纯函数三件事：
//  1. 写侧白名单恰好 4 个值且不含 `repair_technician`；
//  2. `ToIAMRole` 把技师/成员级业务码映射到 STAFF（技师身份只写 functional_roles），
//     未知码返回空串（fail-closed，不再原样透传）；
//  3. `ResolveIAMRelationRole` 只接受规范形式，其余一律报错（不再静默降级）。

import (
	"errors"
	"fmt"
	"testing"
)

func intToken3257(ok bool) int {
	if ok {
		return 1
	}
	return 0
}

// mappingCases3257：ToIAMRole 的正向映射表（9 个业务码 → 合法关系角色）。
var mappingCases3257 = []struct {
	code string
	want string
}{
	{"merchant_admin", IAMRoleOwner},
	{"site_admin", IAMRoleAdmin},
	{"site_member", IAMRoleStaff},
	{"merchant_staff", IAMRoleStaff},
	{"repair_technician", IAMRoleStaff},
	{"member", IAMRoleStaff},
	{"merchant_member", IAMRoleStaff},
	{"user", IAMRoleStaff},
	{"", IAMRoleStaff},
}

// illegalRelationRoles3257：写侧必须拒绝的 9 类输入（含大小写变体与客户角色）。
var illegalRelationRoles3257 = []string{
	"staff",             // 客户角色（小写）
	"Staff",             // 大小写变体（不再折叠）
	"owner",             // 大小写变体（不再折叠）
	"repair_technician", // 客户角色：技师身份只写 functional_roles
	"merchant_admin",    // 业务码
	"site_member",       // 业务码
	"user",              // 业务码
	"",                  // 空值
	"WORKER",            // beaconiam 系统角色，不是关系角色
}

func TestIAMRelationRolesWhitelist_3257(t *testing.T) {
	_, techLegal := IAMRelationRoles[IAMRoleRepairTechnician]
	_, memberLegal := IAMRelationRoles[IAMRoleMember]

	fmt.Printf("WHITELIST_SIZE=%d\n", len(IAMRelationRoles))
	fmt.Printf("WHITELIST_TECH_WRITE_LEGAL=%d\n", intToken3257(techLegal))
	fmt.Printf("WHITELIST_MEMBER_WRITE_LEGAL=%d\n", intToken3257(memberLegal))

	if len(IAMRelationRoles) != 4 {
		t.Fatalf("IAMRelationRoles 必须恰好 4 个值，实际 %d: %v", len(IAMRelationRoles), IAMRelationRoles)
	}
	if techLegal {
		t.Fatalf("IAMRelationRoles 不得包含 %q（客户角色不是关系角色）", IAMRoleRepairTechnician)
	}
	if !memberLegal {
		t.Fatalf("IAMRelationRoles 必须包含 %q（零权限影子是合法关系角色）", IAMRoleMember)
	}
}

func TestToIAMRoleMapping_3257(t *testing.T) {
	legal := 0
	for _, tc := range mappingCases3257 {
		got := ToIAMRole(tc.code)
		if got == tc.want {
			legal++
		}
		if _, ok := IAMRelationRoles[got]; !ok {
			t.Errorf("ToIAMRole(%q)=%q 不在写侧白名单内", tc.code, got)
		}
		fmt.Printf("TO_IAM_ROLE_CASE=%q got=%s want=%s ok=%d\n", tc.code, got, tc.want, intToken3257(got == tc.want))
	}

	tech := ToIAMRole("repair_technician")
	_, techLegal := IAMRelationRoles[tech]
	unknownEmpty := ToIAMRole("tenant_admin") == ""

	fmt.Printf("TO_IAM_ROLE_TECH_LEGAL=%d\n", intToken3257(techLegal))
	fmt.Printf("TO_IAM_ROLE_TECH_STAFF=%d\n", intToken3257(tech == IAMRoleStaff))
	fmt.Printf("TO_IAM_ROLE_TABLE_LEGAL=%d\n", legal)
	fmt.Printf("TO_IAM_ROLE_UNKNOWN_EMPTY=%d\n", intToken3257(unknownEmpty))

	if legal != len(mappingCases3257) {
		t.Fatalf("TO_IAM_ROLE_TABLE_LEGAL=%d (want %d)", legal, len(mappingCases3257))
	}
	if !techLegal || tech != IAMRoleStaff {
		t.Fatalf("ToIAMRole(\"repair_technician\")=%q，必须映射为 %q（技师只写 functional_roles）", tech, IAMRoleStaff)
	}
	if !unknownEmpty {
		t.Fatalf("ToIAMRole(\"tenant_admin\")=%q，未知码必须返回空串（fail-closed）", ToIAMRole("tenant_admin"))
	}
}

func TestResolveIAMRelationRole_3257(t *testing.T) {
	accepted := 0
	for _, role := range []string{IAMRoleOwner, IAMRoleAdmin, IAMRoleStaff, IAMRoleMember} {
		got, err := ResolveIAMRelationRole(role)
		if err == nil && got == role {
			accepted++
		} else {
			t.Errorf("ResolveIAMRelationRole(%q) 必须通过，实际 got=%q err=%v", role, got, err)
		}
	}

	rejected := 0
	for _, role := range illegalRelationRoles3257 {
		got, err := ResolveIAMRelationRole(role)
		ok := got == "" && errors.Is(err, ErrInvalidIAMRelationRole)
		if ok {
			rejected++
		} else {
			t.Errorf("ResolveIAMRelationRole(%q) 必须拒绝（got=%q err=%v）", role, got, err)
		}
		fmt.Printf("RESOLVE_ILLEGAL_CASE=%q rejected=%d\n", role, intToken3257(ok))
	}

	// 规范形式保留 trim 容忍（调用方可能带空白），但不得做大小写折叠。
	if got, err := ResolveIAMRelationRole("  STAFF  "); err != nil || got != IAMRoleStaff {
		t.Errorf("ResolveIAMRelationRole(\"  STAFF  \") 必须 trim 后通过，实际 got=%q err=%v", got, err)
	}

	fmt.Printf("RESOLVE_CANONICAL_ACCEPT=%d\n", accepted)
	fmt.Printf("RESOLVE_ILLEGAL_REJECT=%d\n", rejected)

	if accepted != 4 {
		t.Fatalf("RESOLVE_CANONICAL_ACCEPT=%d (want 4)", accepted)
	}
	if rejected != len(illegalRelationRoles3257) {
		t.Fatalf("RESOLVE_ILLEGAL_REJECT=%d (want %d)", rejected, len(illegalRelationRoles3257))
	}
}
