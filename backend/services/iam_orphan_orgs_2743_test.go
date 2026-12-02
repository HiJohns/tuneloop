package services

// #2743 R4：只读「IAM 孤儿组织」清单的纯函数判据（CLI `--iam-orphan-orgs` 的比较核心）。
//
// 判据（D6）：候选 = IAM 侧 is_active=true 且 is_primary=false 且 id 不在
// sites.org_id ∪ merchants.org_id。断言四类排除 + 稳定排序，并证明 CLI flag 已接线。
//
// 机器判定 token：ORPHAN_ACTIVE_LISTED / ORPHAN_REFERENCED_EXCLUDED /
// ORPHAN_INACTIVE_EXCLUDED / ORPHAN_PRIMARY_EXCLUDED / ORPHAN_ORDER_STABLE /
// ORPHAN_CASES / ORPHAN_FAIL / CLI_FLAG_WIRED / R4_OK。

import (
	"os"
	"strings"
	"testing"

	"github.com/stretchr/testify/require"
)

func TestComputeOrphanOrgs_2743(t *testing.T) {
	referenced := []string{
		"11111111-1111-4111-8111-111111111111", // sites.org_id（已引用）
		"22222222-2222-4222-8222-222222222222", // merchants.org_id（已引用）
		"",                                     // 空串必须被忽略，不能把空 id 当引用
	}

	iam := []IAMOrgRef{
		{ID: "33333333-3333-4333-8333-333333333333", Name: "测试网点B", IsActive: true},
		{ID: "11111111-1111-4111-8111-111111111111", Name: "已引用的网点", IsActive: true},
		{ID: "44444444-4444-4444-8444-444444444444", Name: "已停用的网点", IsActive: false},
		{ID: "55555555-5555-4555-8555-555555555555", Name: "命名空间主组织", IsActive: true, IsPrimary: true},
		{ID: "66666666-6666-4666-8666-666666666666", Name: "测试网点A", IsActive: true},
		{ID: "22222222-2222-4222-8222-222222222222", Name: "已引用的商户", IsActive: true},
		{ID: "", Name: "缺少 id 的组织", IsActive: true}, // 第 5 类：无 id 必须被忽略
	}

	rows := ComputeOrphanOrgs(referenced, iam)

	ids := make([]string, 0, len(rows))
	for _, row := range rows {
		ids = append(ids, row.ID)
	}

	activeListed := 0
	referencedExcluded := 1
	inactiveExcluded := 1
	primaryExcluded := 1
	orderStable := 1

	for _, id := range ids {
		if id == "33333333-3333-4333-8333-333333333333" || id == "66666666-6666-4666-8666-666666666666" {
			activeListed++
		}
		if id == "11111111-1111-4111-8111-111111111111" || id == "22222222-2222-4222-8222-222222222222" {
			referencedExcluded = 0
		}
		if id == "44444444-4444-4444-8444-444444444444" {
			inactiveExcluded = 0
		}
		if id == "55555555-5555-4555-8555-555555555555" {
			primaryExcluded = 0
		}
	}

	// 稳定排序：(name, id) 升序 → 「测试网点A」在「测试网点B」之前。
	wantOrder := []string{
		"66666666-6666-4666-8666-666666666666",
		"33333333-3333-4333-8333-333333333333",
	}
	if len(ids) != len(wantOrder) {
		orderStable = 0
	} else {
		for i := range wantOrder {
			if ids[i] != wantOrder[i] {
				orderStable = 0
			}
		}
	}

	cases := 5 // active 未引用 / 已引用 / inactive 未引用 / primary 未引用 / 缺 id
	fails := 0
	if activeListed != 2 {
		fails++
		t.Errorf("ORPHAN_ACTIVE_LISTED：两条 active 未引用组织必须被列出，实际 %v", ids)
	}
	if referencedExcluded != 1 {
		fails++
		t.Errorf("ORPHAN_REFERENCED_EXCLUDED：已引用组织不得列入，实际 %v", ids)
	}
	if inactiveExcluded != 1 {
		fails++
		t.Errorf("ORPHAN_INACTIVE_EXCLUDED：is_active=false 的组织不得列入（已被删除语义），实际 %v", ids)
	}
	if primaryExcluded != 1 {
		fails++
		t.Errorf("ORPHAN_PRIMARY_EXCLUDED：命名空间主组织不得列入，实际 %v", ids)
	}
	if orderStable != 1 {
		fails++
		t.Errorf("ORPHAN_ORDER_STABLE：输出必须按 (name,id) 稳定排序，实际 %v（期望 %v）", ids, wantOrder)
	}

	t.Logf("ORPHAN_ACTIVE_LISTED=%d", boolInt2743(activeListed == 2))
	t.Logf("ORPHAN_REFERENCED_EXCLUDED=%d", referencedExcluded)
	t.Logf("ORPHAN_INACTIVE_EXCLUDED=%d", inactiveExcluded)
	t.Logf("ORPHAN_PRIMARY_EXCLUDED=%d", primaryExcluded)
	t.Logf("ORPHAN_ORDER_STABLE=%d", orderStable)
	t.Logf("ORPHAN_CASES=%d", cases)
	t.Logf("ORPHAN_FAIL=%d", fails)

	require.Zero(t, fails, "ORPHAN_FAIL 必须为 0")
	require.Len(t, rows, 2)
}

// 空输入不得 panic，也不得产出任何行（报告必须在干净的 IAM/本地状态可用）。
func TestComputeOrphanOrgsEmpty_2743(t *testing.T) {
	require.Empty(t, ComputeOrphanOrgs(nil, nil))
	require.Empty(t, ComputeOrphanOrgs(nil, []IAMOrgRef{{ID: "", Name: "no id", IsActive: true}}))
}

// CLI 接线：`--iam-orphan-orgs` 必须由 main.go 解析并调用只读报告（无写路径）。
func TestOrphanOrgCLIFlagWired_2743(t *testing.T) {
	body, err := os.ReadFile("../main.go")
	require.NoError(t, err, "main.go 必须可读")
	src := string(body)

	flagDefined := strings.Contains(src, `flag.Bool("iam-orphan-orgs"`)
	// #2749：退出码契约下沉到 services.RunIAMOrphanOrgCLI（main.go 只做 rc → os.Exit）。
	reportCalled := strings.Contains(src, "services.RunIAMOrphanOrgCLI(db, os.Stdout)")

	wired := 0
	if flagDefined && reportCalled {
		wired = 1
	}
	t.Logf("CLI_FLAG_WIRED=%d", wired)
	require.Equal(t, 1, wired, "CLI_FLAG_WIRED：flag 必须定义并接线到 RunIAMOrphanOrgCLI")

	// 只读保证：报告实现不得出现任何写/删组织调用。
	reportSrc, err := os.ReadFile("iam_orphan_orgs.go")
	require.NoError(t, err)
	for _, forbidden := range []string{"DeleteOrganization", "UpdateOrganization", "Exec(", "Save(", "Create("} {
		require.NotContains(t, string(reportSrc), forbidden,
			"只读清单不得包含写路径（发现 %s）", forbidden)
	}
	t.Logf("R4_OK=1")
}
