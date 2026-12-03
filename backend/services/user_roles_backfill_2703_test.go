package services_test

// #2703 R2：`users.roles` 回填计划 + 生成 SQL 的幂等/可回滚语义。
//
// 4 个 seed（与 Accepted Plan 的 G0 fixture 逐条对应）：
//
//	U1 网点多角色（空镜像）      → needs update，desired = site_member,repair_technician
//	U2 直属员工 + 维修师傅（空镜像）→ needs update，desired = merchant_staff,repair_technician
//	U3 纯顾客（role=USER，无身份）→ skip_no_staff，保持 []
//	U4 已一致（roles/role 与期望相同）→ noop，不重写
//
// 断言：apply 首次 2 行、二次 0 行（幂等）；down 首次 2 行、二次 0 行（可回滚且幂等）；
// 纯顾客从未被写入；U4 未被触碰。
//
// Token lines 用 fmt.Printf 输出，供 scripts/verify-2703.sh grep（不依赖 -v 缩进）。

import (
	"fmt"
	"strings"
	"testing"

	"tuneloop-backend/handlers/testfixtures"
	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/google/uuid"
	"github.com/stretchr/testify/require"
)

// flag2703Ext 把布尔转成 0/1 token 值（外部测试包本地 helper）。
func flag2703Ext(cond bool) int {
	if cond {
		return 1
	}
	return 0
}

func TestUserRolesBackfill2703(t *testing.T) {
	db := testfixtures.SetupTestDB(t)

	tenantID := uuid.New().String()
	testfixtures.SeedTenantFK(t, db, tenantID)
	siteID := uuid.New().String()
	require.NoError(t, db.Create(&models.Site{
		ID: siteID, TenantID: tenantID, OrgID: uuid.New().String(), Name: "回填网点-2703", Type: "normal",
	}).Error)

	mkUser := func(role string, roles []string) string {
		id := uuid.New().String()
		require.NoError(t, db.Create(&models.User{
			ID: id, IAMSub: "", TenantID: tenantID, OrgID: tenantID,
			Username: "u-" + id[:8], Name: "回填样本-" + id[:8], Role: role, Roles: roles, Status: "active",
		}).Error)
		return id
	}

	// U1：网点多角色，镜像为空（生产主诉形态）。
	u1 := mkUser("repair_technician", nil)
	require.NoError(t, db.Create(&models.SiteMember{
		ID: uuid.New().String(), TenantID: tenantID, SiteID: siteID, UserID: u1,
		Role: "site_member", Roles: []string{"site_member", "repair_technician"}, Status: "active",
	}).Error)

	// U2：商户直属员工 + 维修师傅 profile，镜像为空。
	u2 := mkUser("merchant_staff", nil)
	require.NoError(t, db.Create(&models.MerchantMember{
		ID: uuid.New().String(), TenantID: tenantID, MerchantID: tenantID, UserID: u2,
		Role: "merchant_staff", Status: "active",
	}).Error)
	require.NoError(t, db.Create(&models.TechnicianProfile{
		ID: uuid.New().String(), UserID: u2, TenantID: tenantID, Status: "active",
	}).Error)

	// U3：纯顾客（无 membership / 无 profile / role=USER）。
	u3 := mkUser("USER", nil)

	// U4：已一致（集合与主角色都已是期望值）→ 不得重写。
	u4 := mkUser("site_member", []string{"site_member"})
	require.NoError(t, db.Create(&models.SiteMember{
		ID: uuid.New().String(), TenantID: tenantID, SiteID: siteID, UserID: u4,
		Role: "site_member", Roles: []string{"site_member"}, Status: "active",
	}).Error)

	plan, err := services.PlanUserRolesBackfill(db)
	require.NoError(t, err)

	byID := make(map[string]services.BackfillPlanRow, len(plan.Rows))
	for _, row := range plan.Rows {
		byID[row.UserID] = row
	}
	require.Contains(t, byID, u1)
	require.Contains(t, byID, u2)
	require.Contains(t, byID, u3)
	require.Contains(t, byID, u4)

	u1Row := byID[u1]
	u2Row := byID[u2]
	u3Row := byID[u3]
	u4Row := byID[u4]

	require.Equal(t, []string{"site_member", "repair_technician"}, u1Row.Desired)
	require.Equal(t, "repair_technician", u1Row.DesiredPrimary)
	require.True(t, u1Row.NeedsUpdate)
	require.False(t, u1Row.SkipNoStaff)

	require.Equal(t, []string{"merchant_staff", "repair_technician"}, u2Row.Desired)
	require.Equal(t, "repair_technician", u2Row.DesiredPrimary)
	require.True(t, u2Row.NeedsUpdate)

	require.True(t, u3Row.SkipNoStaff, "纯顾客不得进入回填范围")
	require.False(t, u3Row.NeedsUpdate)
	require.Empty(t, u3Row.Desired)

	require.False(t, u4Row.NeedsUpdate, "已一致行不得被重写")
	require.False(t, u4Row.SkipNoStaff)

	// 计数守恒：needs + noop + skip == 总行数。
	require.Equal(t, len(plan.Rows), plan.CountNeedsUpdate()+plan.CountNoop()+plan.CountSkipNoStaff())

	sql, err := services.RenderUserRolesBackfillSQL(plan)
	require.NoError(t, err)

	hasDistinct := strings.Contains(sql.Up, "IS DISTINCT FROM")
	// 排序断言：SQL 中出现的 id **按其出现位置**构成的序列必须等于其排序序列。
	type posID struct {
		pos int
		id  string
	}
	var present []posID
	for _, id := range []string{u1, u2, u3, u4} {
		if pos := strings.Index(sql.Up, id); pos >= 0 {
			present = append(present, posID{pos: pos, id: id})
		}
	}
	// 按出现位置排序，得到 SQL 里的实际顺序。
	for i := 1; i < len(present); i++ {
		for j := i; j > 0 && present[j].pos < present[j-1].pos; j-- {
			present[j], present[j-1] = present[j-1], present[j]
		}
	}
	actualOrder := make([]string, 0, len(present))
	for _, p := range present {
		actualOrder = append(actualOrder, p.id)
	}
	sortedCopy := append([]string{}, actualOrder...)
	for i := 1; i < len(sortedCopy); i++ {
		for j := i; j > 0 && sortedCopy[j] < sortedCopy[j-1]; j-- {
			sortedCopy[j], sortedCopy[j-1] = sortedCopy[j-1], sortedCopy[j]
		}
	}
	upSorted := strings.Join(actualOrder, ",") == strings.Join(sortedCopy, ",")

	// 纯顾客绝不出现在写语句里。
	emptyDesiredWritten := 0
	if strings.Contains(sql.Up, u3) || strings.Contains(sql.Down, u3) {
		emptyDesiredWritten = 1
	}

	// apply：首次 2 行，二次 0 行（幂等）。
	first := db.Exec(sql.Up)
	require.NoError(t, first.Error)
	second := db.Exec(sql.Up)
	require.NoError(t, second.Error)

	// 回滚：首次 2 行，二次 0 行。
	rollback := db.Exec(sql.Down)
	require.NoError(t, rollback.Error)
	rollbackAgain := db.Exec(sql.Down)
	require.NoError(t, rollbackAgain.Error)

	// 回滚后 U1 恢复空镜像、主角色恢复旧值（before-image 正确）。
	var u1After struct {
		Role  string
		Roles string
	}
	require.NoError(t, db.Raw("SELECT role, roles::text AS roles FROM users WHERE id = ?", u1).Scan(&u1After).Error)
	require.Equal(t, "repair_technician", u1After.Role)
	require.JSONEq(t, "[]", u1After.Roles)

	// U4 全程未被触碰（noop 行不进 SQL）。
	u4Untouched := 0
	if !strings.Contains(sql.Up, u4) && !strings.Contains(sql.Down, u4) {
		u4Untouched = 1
	}

	idempotent := 0
	if second.RowsAffected == 0 && rollbackAgain.RowsAffected == 0 && first.RowsAffected == rollback.RowsAffected {
		idempotent = 1
	}

	fmt.Printf("PLAN_ROWS=%d\n", len(plan.Rows))
	fmt.Printf("PLAN_NEEDS_UPDATE=%d\n", plan.CountNeedsUpdate())
	fmt.Printf("PLAN_SKIP_NO_STAFF=%d\n", plan.CountSkipNoStaff())
	fmt.Printf("PLAN_NOOP=%d\n", plan.CountNoop())
	fmt.Printf("U1_DESIRED=%s\n", strings.Join(u1Row.Desired, ","))
	fmt.Printf("U2_DESIRED=%s\n", strings.Join(u2Row.Desired, ","))
	fmt.Printf("U1_PRIMARY=%s\n", u1Row.DesiredPrimary)
	fmt.Printf("U2_PRIMARY=%s\n", u2Row.DesiredPrimary)
	fmt.Printf("SQL_HAS_DISTINCT_WHERE=%d\n", flag2703Ext(hasDistinct))
	fmt.Printf("SQL_UP_SORTED=%d\n", flag2703Ext(upSorted))
	fmt.Printf("APPLY_FIRST_ROWS=%d\n", first.RowsAffected)
	fmt.Printf("APPLY_SECOND_ROWS=%d\n", second.RowsAffected)
	fmt.Printf("IDEMPOTENT=%d\n", idempotent)
	fmt.Printf("ROLLBACK_ROWS=%d\n", rollback.RowsAffected)
	fmt.Printf("ROLLBACK_IDEMPOTENT=%d\n", flag2703Ext(rollbackAgain.RowsAffected == 0))
	fmt.Printf("U4_UNTOUCHED=%d\n", u4Untouched)
	fmt.Printf("NEG_EMPTY_DESIRED_WRITTEN=%d\n", emptyDesiredWritten)

	require.Equal(t, int64(2), first.RowsAffected)
	require.Equal(t, int64(0), second.RowsAffected)
	require.Equal(t, int64(2), rollback.RowsAffected)
	require.Equal(t, int64(0), rollbackAgain.RowsAffected)
	require.True(t, hasDistinct, "SQL 必须带 IS DISTINCT FROM 才能幂等")
	require.True(t, upSorted, "SQL 必须按 user_id 排序（渲染确定性）")
	require.Equal(t, 1, u4Untouched, "已一致行不得进入 SQL")
	require.Equal(t, 0, emptyDesiredWritten, "纯顾客（desired 为空）绝不能被写入")
}

// TestUserRolesBackfill2747Shadow 覆盖 #2747 的回填侧口径：`merchant_members.role`
// 上的影子码（member / site_member / site_admin）是统计归属，不是员工身份——
// 不得并入 `users.roles` 镜像（否则 #2703 回填进去的影子码会把缺陷原样复活）；
// 真正的直属角色（merchant_staff）仍须并入。
//
// 独立用例（不并入 TestUserRolesBackfill2703）：#2703 的 U1–U4 期望集合与
// scripts/verify-2703.sh 的 PLAN_ROWS/PLAN_SKIP_NO_STAFF token 必须保持原值。
func TestUserRolesBackfill2747Shadow(t *testing.T) {
	db := testfixtures.SetupTestDB(t)

	tenantID := uuid.New().String()
	testfixtures.SeedTenantFK(t, db, tenantID)

	mkUser := func(role string, roles []string) string {
		id := uuid.New().String()
		require.NoError(t, db.Create(&models.User{
			ID: id, IAMSub: "", TenantID: tenantID, OrgID: tenantID,
			Username: "u-" + id[:8], Name: "影子样本-" + id[:8], Role: role, Roles: roles, Status: "active",
		}).Error)
		return id
	}

	// W1：仅影子商户行（role=site_member，无网点/无技师档案、镜像为空）。
	w1 := mkUser("USER", nil)
	require.NoError(t, db.Create(&models.MerchantMember{
		ID: uuid.New().String(), TenantID: tenantID, MerchantID: tenantID, UserID: w1,
		Role: "site_member", Status: "active",
	}).Error)

	// W2：真正的直属 staff → 仍须并入镜像。
	w2 := mkUser("USER", nil)
	require.NoError(t, db.Create(&models.MerchantMember{
		ID: uuid.New().String(), TenantID: tenantID, MerchantID: tenantID, UserID: w2,
		Role: "merchant_staff", Status: "active",
	}).Error)

	// W3/W4：同一用户同时有「直属」与「影子」两行（跨商户受邀是正常数据形态，
	// idx_mm_unique 只是普通索引）。两种插入顺序各一例：无论扫描顺序如何，
	// 直属身份都不得被影子行挤掉（Round 3 audit Bug 1）。
	mkMemberRow := func(userID, role string) {
		require.NoError(t, db.Create(&models.MerchantMember{
			ID: uuid.New().String(), TenantID: tenantID, MerchantID: tenantID, UserID: userID,
			Role: role, Status: "active",
		}).Error)
	}

	w3 := mkUser("USER", nil) // 影子先插入，直属后插入
	mkMemberRow(w3, "site_member")
	mkMemberRow(w3, "merchant_staff")

	w4 := mkUser("USER", nil) // 直属先插入，影子后插入
	mkMemberRow(w4, "merchant_staff")
	mkMemberRow(w4, "site_member")

	plan, err := services.PlanUserRolesBackfill(db)
	require.NoError(t, err)

	byID := make(map[string]services.BackfillPlanRow, len(plan.Rows))
	for _, row := range plan.Rows {
		byID[row.UserID] = row
	}
	require.Contains(t, byID, w1)
	require.Contains(t, byID, w2)

	w1Row := byID[w1]
	w2Row := byID[w2]

	shadowSkipped := w1Row.SkipNoStaff && len(w1Row.Desired) == 0
	require.True(t, shadowSkipped, "仅影子行必须 SkipNoStaff（影子码不得并入镜像）")
	for _, code := range w1Row.Desired {
		require.NotEqual(t, "site_member", code, "影子码绝不能进 users.roles")
	}

	directIncluded := false
	for _, code := range w2Row.Desired {
		if code == "merchant_staff" {
			directIncluded = true
		}
	}
	require.True(t, directIncluded, "直属 merchant_staff 仍须并入镜像")
	require.False(t, w2Row.SkipNoStaff, "直属行不得被判无员工身份")

	// W3/W4：直属 + 影子双行用户 —— 直属码必须并入，影子码不得并入，
	// 且结论与插入/扫描顺序无关（Round 3 audit Bug 1 的回归锁）。
	hasCode := func(row services.BackfillPlanRow, code string) bool {
		for _, c := range row.Desired {
			if c == code {
				return true
			}
		}
		return false
	}
	multiDirectIncluded := true
	multiShadowNotCounted := true
	for name, id := range map[string]string{"W3 影子先插入": w3, "W4 直属先插入": w4} {
		require.Contains(t, byID, id, name)
		row := byID[id]
		require.True(t, hasCode(row, "merchant_staff"), "%s：直属码必须并入镜像", name)
		require.False(t, row.SkipNoStaff, "%s：双行用户不得被判无员工身份", name)
		require.False(t, hasCode(row, "site_member"), "%s：影子码绝不能进 users.roles", name)
		if !hasCode(row, "merchant_staff") || row.SkipNoStaff {
			multiDirectIncluded = false
		}
		if hasCode(row, "site_member") {
			multiShadowNotCounted = false
		}
	}
	require.True(t, multiDirectIncluded, "双行用户（直属 + 影子）必须保留直属身份")
	require.True(t, multiShadowNotCounted, "双行用户不得把影子码并入镜像")

	fmt.Printf("BACKFILL_SHADOW_SKIPPED=%d\n", flag2703Ext(shadowSkipped))
	fmt.Printf("BACKFILL_DIRECT_INCLUDED=%d\n", flag2703Ext(directIncluded))
	fmt.Printf("SHADOW_DESIRED_EMPTY=%d\n", flag2703Ext(len(w1Row.Desired) == 0))
	fmt.Printf("BACKFILL_MULTIROW_DIRECT_INCLUDED=%d\n", flag2703Ext(multiDirectIncluded))
	fmt.Printf("BACKFILL_MULTIROW_SHADOW_NOT_COUNTED=%d\n", flag2703Ext(multiShadowNotCounted))
}
