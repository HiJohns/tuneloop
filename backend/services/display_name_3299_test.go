package services

// #3299: 展示名解析（`ResolveDisplayName` / `LoadTenantNicknames`）的验收用例。
//
// R1 解析矩阵：12 行（见 docs/evidence/3299/plan.md §1.5），每行 `t.Logf`
// `T3299_ROW_<n>=<got>` 供 runner 归一成合同 token。
// R2 装载：真实 PG（#2949 的 service 测试库入口），验证租户隔离 / 空串忽略 /
// 去重 / 空入参不查库。

import (
	"strings"
	"testing"

	"github.com/google/uuid"
	"github.com/stretchr/testify/require"

	"tuneloop-backend/models"
)

// joinNames 把多值结果拼成 runner 可解析的单行（`B|C`；空值保留空串）。
func joinNames(values []string) string {
	return strings.Join(values, "|")
}

func TestResolveDisplayNameMatrix3299(t *testing.T) {
	cases := []struct {
		name     string
		audience Audience
		orgs     []string
		nickname string
		fullName string
		username string
		want     []string
	}{
		// 1 组织昵称优先
		{"staff_org_first", AudienceStaff, []string{"组织昵称B"}, "", "个人姓名", "u1", []string{"组织昵称B"}},
		// 2 工作场合回退个人姓名
		{"staff_fallback_name", AudienceStaff, []string{""}, "", "个人姓名", "u1", []string{"个人姓名"}},
		// 3 用户名兜底
		{"staff_username_last", AudienceStaff, []string{""}, "", "", "u1", []string{"u1"}},
		// 4 全空返回空串
		{"staff_all_empty", AudienceStaff, []string{""}, "", "", "", []string{""}},
		// 5 工作场合不回退个人昵称（N2 负例）
		{"staff_ignores_personal_nickname", AudienceStaff, []string{""}, "个人昵称", "个人姓名", "u1", []string{"个人姓名"}},
		// 6 顾客场合不读组织昵称（N3 负例）
		{"customer_nickname_first", AudienceCustomer, []string{"组织昵称B"}, "个人昵称", "个人姓名", "u1", []string{"个人昵称"}},
		// 7 顾客无昵称回退姓名
		{"customer_fallback_name", AudienceCustomer, []string{""}, "", "个人姓名", "u1", []string{"个人姓名"}},
		// 8 顾客用户名兜底
		{"customer_username_last", AudienceCustomer, []string{""}, "", "", "u1", []string{"u1"}},
		// 9 未知受众按顾客口径（fail-safe）
		{"unknown_audience_as_customer", Audience(""), []string{"组织昵称B"}, "个人昵称", "个人姓名", "u1", []string{"个人昵称"}},
		// 10 空白组织昵称视为未设
		{"staff_blank_org_nickname", AudienceStaff, []string{"   "}, "", "个人姓名", "u1", []string{"个人姓名"}},
		// 11 空白个人昵称视为未设
		{"customer_blank_personal_nickname", AudienceCustomer, []string{""}, "  ", "个人姓名", "u1", []string{"个人姓名"}},
		// 12 多商户不串号（同一 user 在两个商户各有一个组织昵称）
		{"staff_multitenant_no_crosstalk", AudienceStaff, []string{"B", "C"}, "", "个人姓名", "u1", []string{"B", "C"}},
	}

	require.Len(t, cases, 12, "解析矩阵必须恰好 12 行（合同 R1_TABLE_CASES=12）")

	for i, tc := range cases {
		user := models.User{Nickname: tc.nickname, Name: tc.fullName, Username: tc.username}
		got := make([]string, 0, len(tc.orgs))
		for _, org := range tc.orgs {
			got = append(got, ResolveDisplayName(user, org, tc.audience))
		}
		require.Equal(t, tc.want, got, "case %d (%s)", i+1, tc.name)
		t.Logf("T3299_ROW_%d=%s", i+1, joinNames(got))
	}
}

// TestResolveDisplayNameAudienceFailSafe3299 未知/零值受众永不泄漏组织昵称。
func TestResolveDisplayNameAudienceFailSafe3299(t *testing.T) {
	user := models.User{Nickname: "个人昵称", Name: "个人姓名", Username: "u1"}
	for _, audience := range []Audience{"", "admin", "STAFF", "管理端"} {
		got := ResolveDisplayName(user, "组织昵称B", audience)
		require.Equal(t, "个人昵称", got, "unknown audience %q must resolve as customer", string(audience))
	}
}

// TestLoadTenantNicknames3299 真实 PG 上的批量装载语义。
func TestLoadTenantNicknames3299(t *testing.T) {
	db := ensureServiceTestDB2949(t)
	require.NoError(t, db.AutoMigrate(&models.TenantUserProfile{}))

	tenant1 := uuid.New().String()
	tenant2 := uuid.New().String()
	userA := uuid.New().String()
	userB := uuid.New().String()
	userC := uuid.New().String() // 空串昵称：不入 map
	userD := uuid.New().String() // 仅存在于 tenant2

	t.Cleanup(func() {
		require.NoError(t,
			db.Where("tenant_id IN ?", []string{tenant1, tenant2}).
				Delete(&models.TenantUserProfile{}).Error)
	})

	seed := []models.TenantUserProfile{
		{TenantID: tenant1, UserID: userA, Nickname: "组织A"},
		{TenantID: tenant1, UserID: userB, Nickname: "组织B"},
		{TenantID: tenant1, UserID: userC, Nickname: ""},
		{TenantID: tenant2, UserID: userA, Nickname: "租户B昵称"},
		{TenantID: tenant2, UserID: userD, Nickname: "租户B独有"},
	}
	require.NoError(t, db.Create(&seed).Error)

	got, err := LoadTenantNicknames(db, tenant1, []string{userA, userB, userC, userD})
	require.NoError(t, err)
	require.Equal(t, 2, len(got), "tenant1 has exactly two nicknamed users: %v", got)
	require.Equal(t, "组织A", got[userA])
	require.Equal(t, "组织B", got[userB])
	_, hasC := got[userC]
	_, hasD := got[userD]
	require.False(t, hasC, "empty nickname must not enter the map")
	require.False(t, hasD, "tenant2 rows must never leak into a tenant1 query")

	t.Logf("R2_LOADED_COUNT=%d", len(got))
	isolated := 0
	if !hasD && got[userA] == "组织A" {
		isolated = 1
	}
	t.Logf("R2_TENANT_ISOLATED=%d", isolated)
	omitted := 0
	if !hasC {
		omitted = 1
	}
	t.Logf("R2_EMPTY_NICKNAME_OMITTED=%d", omitted)

	// 去重幂等：重复 userID 与唯一 userID 结果必须一致（且不产生 IN () 语法错）。
	dup, err := LoadTenantNicknames(db, tenant1, []string{userA, userB, userA, userC, userB})
	require.NoError(t, err)
	require.Equal(t, got, dup, "duplicate user ids must be de-duplicated")
	t.Logf("R2_DEDUPE_IDS=%d", 1)

	emptyTenant, err := LoadTenantNicknames(db, "", []string{userA, userB})
	require.NoError(t, err)
	require.Empty(t, emptyTenant, "empty tenant id must not query the database")
	t.Logf("R2_EMPTY_TENANT_NO_MAP=%d", 1)

	emptyUsers, err := LoadTenantNicknames(db, tenant1, nil)
	require.NoError(t, err)
	require.Empty(t, emptyUsers, "empty user list must not query the database")
	t.Logf("R2_EMPTY_USERS_NO_MAP=%d", 1)

	t.Logf("R2_CASES_PASSED=%d", 1)
}
