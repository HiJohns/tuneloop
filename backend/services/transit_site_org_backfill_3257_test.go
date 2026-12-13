package services

// #3257 R3（中转回填）：`transitBackfillIAMRole` 不得把本地角色原样透传为 IAM 关系角色。
//
// 缺陷形态：旧实现 `default: return strings.TrimSpace(role)` —— 网点成员角色若是
// `staff`（小写）或其它客户角色，会被**原样**写进 `user_org_relations.role`
// （#3054 预生产实测就有一行 `staff`）。
//
// 新语义（D4）：只映射 merchant_admin→OWNER / site_admin→ADMIN /
// site_member|merchant_staff→STAFF，其余返回空串；调用点对空串跳过该行并计入
// `skipped`（不静默、不透传）。
//
// 本文件只测纯函数，不需要 DB / fake IAM（调用点的跳过计数由同一谓词保证）。

import (
	"fmt"
	"testing"
)

func TestTransitBackfillIAMRole_3257(t *testing.T) {
	// 计划列出的 5 类本地角色：4 类可映射 + 1 类必须跳过。
	cases := []struct {
		local string
		want  string
	}{
		{"merchant_admin", IAMRoleOwner},
		{"site_admin", IAMRoleAdmin},
		{"site_member", IAMRoleStaff},
		{"merchant_staff", IAMRoleStaff},
		{"staff", ""}, // 客户角色：旧实现原样透传，正是 #3054 的脏行来源
	}

	legal, skipped := 0, 0
	for _, tc := range cases {
		got := transitBackfillIAMRole(tc.local)
		if got == tc.want {
			if got == "" {
				skipped++
			} else {
				legal++
			}
		} else {
			t.Errorf("transitBackfillIAMRole(%q)=%q，期望 %q", tc.local, got, tc.want)
		}
		if got != "" {
			if _, ok := IAMRelationRoles[got]; !ok {
				t.Errorf("transitBackfillIAMRole(%q)=%q 不在写侧白名单内", tc.local, got)
			}
		}
		fmt.Printf("TRANSIT_CASE=%q mapped=%q\n", tc.local, got)
	}

	// 同类扫描：其它客户角色/未知码同样必须 fail-closed（不计入合同 token）。
	for _, local := range []string{"repair_technician", "customer", "namespace_admin", "Manager", ""} {
		if got := transitBackfillIAMRole(local); got != "" {
			t.Errorf("transitBackfillIAMRole(%q)=%q，未知/客户角色必须返回空串", local, got)
		}
	}

	fmt.Printf("TRANSIT_BACKFILL_LEGAL=%d\n", legal)
	fmt.Printf("TRANSIT_BACKFILL_SKIPPED=%d\n", skipped)

	if legal != 4 {
		t.Fatalf("TRANSIT_BACKFILL_LEGAL=%d (want 4)", legal)
	}
	if skipped != 1 {
		t.Fatalf("TRANSIT_BACKFILL_SKIPPED=%d (want 1)", skipped)
	}
}
