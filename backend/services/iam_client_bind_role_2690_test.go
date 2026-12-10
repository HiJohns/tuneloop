package services

// #2690 R2（#3257 翻转）：写入口的**旧断言**是「8 个输入全部 NoError」。
//
// 旧期望（已被 #3257 翻转）：
//
//	inputs := {"member", "user", "site_member", "merchant_admin", "owner", "ADMIN",
//	           "repair_technician", ""}
//	→ 每个入口都 require.NoError，payload 白名单内（静默降级成 STAFF）。
//
// 新期望：其中 6 类（`user` / `site_member` / `merchant_admin` / `owner` /
// `repair_technician` / 空串）在 #3257 后**必须被拒绝**且不产生任何 IAM 请求；
// `member` 与 `ADMIN` 是规范关系角色，仍然接受（它们不是「业务码泄漏」）。
//
// 本文件只固化这次翻转，不重复 #3257 R2 的完整矩阵（见
// `iam_client_relation_role_3257_test.go`）。

import (
	"fmt"
	"testing"

	"github.com/stretchr/testify/require"
)

func TestIAMRoleWriteEntrypoints_2690(t *testing.T) {
	fake := installRoleFakeIAM3257(t)
	client := NewIAMClient()
	entrypoints := roleWriteEntrypoints3257(client)

	// 旧断言认为这些输入都合法（会被静默降级）；#3257 起必须拒绝。
	nowIllegal := []string{"user", "site_member", "merchant_admin", "owner", "repair_technician", "", "staff", "Staff"}

	rejected, httpLeaks := 0, 0
	for _, ep := range entrypoints {
		for _, in := range nowIllegal {
			before := len(fake.snapshot())
			err := ep.call(in)
			if err != nil {
				rejected++
			} else {
				t.Errorf("%s(%q) 必须返回错误（旧语义的静默降级已删除）", ep.name, in)
			}
			if len(fake.snapshot()) != before {
				httpLeaks++
				t.Errorf("%s(%q) 被拒绝的输入不得下发 IAM 请求", ep.name, in)
			}
			fmt.Printf("FLIP2690_CASE=%s input=%q rejected=%d\n", ep.name, in, intToken2690(err != nil))
		}
	}

	// 规范值仍然可用（防止「一刀切拒绝」把正常链路也切断）。
	for _, in := range []string{IAMRoleMember, IAMRoleAdmin} {
		require.NoErrorf(t, entrypoints[0].call(in), "%q 是规范关系角色，必须被接受", in)
	}

	fmt.Printf("FLIP2690_REJECTED=%d\n", rejected)
	fmt.Printf("FLIP2690_HTTP_CALLS=%d\n", httpLeaks)

	require.Equal(t, 32, rejected, "FLIP2690_REJECTED=32（4 入口 × 8 输入）")
	require.Zero(t, httpLeaks, "FLIP2690_HTTP_CALLS=0")
}
