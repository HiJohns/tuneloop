package services

// #2703 R1：已知角色码收敛（顾客哨兵 / 历史域角色不得进入 users.roles 镜像）。
//
// 缺陷背景：I/O 两侧都按「原样小写」处理角色码，`USER`（顾客哨兵）与历史域角色
// （`STAFF`/`MANAGER`/`WORKER`）会被当成功能角色写进镜像，之后所有按集合消费的
// 读路径（编辑页、人员列）都会把它们当角色展示。
//
// Token lines are printed with fmt.Printf so scripts/verify-2703.sh can grep them
// regardless of `go test -v` indentation.

import (
	"fmt"
	"testing"

	"github.com/stretchr/testify/require"
)

func TestRoleCodeFilter2703(t *testing.T) {
	// CASE1：规范多值 —— 全部保留，顺序不变。
	case1 := FilterKnownRoleCodes([]string{"site_member", "repair_technician"})
	// CASE2：大小写 + 空白 + 重复 —— 归一为单个规范码。
	case2 := FilterKnownRoleCodes([]string{"  SITE_MEMBER ", "site_member", "Site_Member"})
	// CASE3：顾客哨兵（USER / user / customer）—— 一律丢弃。
	case3 := FilterKnownRoleCodes([]string{"USER", "user", "customer"})
	// CASE4：历史域角色（STAFF / Manager / Staff / WORKER）—— 不是规范功能角色码。
	case4 := FilterKnownRoleCodes([]string{"STAFF", "Manager", "Staff", "WORKER"})
	// CASE5：平台角色参与并保序（平台码不参与业务优先级，但属规范码）。
	case5 := FilterKnownRoleCodes([]string{"sys_admin", "site_member", "namespace_admin"})
	// CASE6：空集合。
	case6 := FilterKnownRoleCodes(nil)

	require.Equal(t, []string{"site_member", "repair_technician"}, case1)
	require.Equal(t, []string{"site_member"}, case2)
	require.Empty(t, case3)
	require.Empty(t, case4)
	require.Equal(t, []string{"sys_admin", "site_member", "namespace_admin"}, case5)
	require.Empty(t, case6)

	// KnownRoleCode 与筛选器同源：哨兵/历史码一律 false。
	require.True(t, KnownRoleCode("site_admin"))
	require.True(t, KnownRoleCode("  REPAIR_TECHNICIAN "))
	require.False(t, KnownRoleCode("USER"))
	require.False(t, KnownRoleCode("STAFF"))

	orderOK := case5[0] == "sys_admin" && case5[1] == "site_member" && case5[2] == "namespace_admin"
	filterFail := 0
	if len(case1) != 2 || len(case2) != 1 || len(case3) != 0 || len(case4) != 0 || len(case6) != 0 || !orderOK {
		filterFail = 1
	}

	fmt.Printf("CASE1_LEN=%d\n", len(case1))
	fmt.Printf("CASE2_LEN=%d\n", len(case2))
	fmt.Printf("CASE3_LEN=%d\n", len(case3))
	fmt.Printf("CASE4_LEN=%d\n", len(case4))
	fmt.Printf("CASE5_ORDER=%d\n", flag2703(orderOK))
	fmt.Printf("CASE6_LEN=%d\n", len(case6))
	fmt.Printf("FILTER_FAIL=%d\n", filterFail)

	require.Equal(t, 0, filterFail, "角色码筛选必须符合规范码白名单口径")
}

// flag2703 把布尔转成 0/1 token 值。
func flag2703(cond bool) int {
	if cond {
		return 1
	}
	return 0
}
