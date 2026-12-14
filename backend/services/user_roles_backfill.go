package services

// #2703：`users.roles` 镜像的一次性回填**计划器**（只读，不写库）。
//
// 缺陷链路：迁移 20261128001 只加列（DEFAULT '[]'）不回填 → 存量员工行镜像恒为空；
// 读路径只回退单值 → 编辑页只显示一个角色；改角色时基线取空镜像 → 丢掉既有功能角色。
//
// 本文件只做两件事：
//  1. PlanUserRolesBackfill：只读聚合成员关系，算出每行**应有的**镜像与主角色；
//  2. RenderUserRolesBackfillSQL：把计划渲染成幂等的 up/down 单语句 SQL。
//
// 真正的执行（`psql -f up.sql`）属部署侧 + Owner 授权（DB 写红线），Go 侧不写库。

import (
	"fmt"
	"sort"
	"strings"

	"gorm.io/gorm"
)

// BackfillPlanRow 是单个用户的回填计划行。
type BackfillPlanRow struct {
	UserID  string
	Before  []string // 当前 users.roles（按原样，含未知码时会触发 NeedsUpdate）
	Primary string   // 当前 users.role
	Desired []string // 期望 users.roles（规范码、保序去重、已按 D4 排序）
	// DesiredPrimary 是期望的 users.role（DeriveRoles 派生主角色）。
	DesiredPrimary string
	// NeedsUpdate = 集合不同 **或** 主角色不同；集合相同且主角色相同 → false（不重写）。
	NeedsUpdate bool
	// SkipNoStaff = 该行没有任何员工身份（无 membership/无 profile/无规范 users.role）。
	SkipNoStaff bool
}

// BackfillPlan 是回填计划的聚合结果（可直接打印计数用于 dry-run）。
type BackfillPlan struct {
	Rows []BackfillPlanRow
}

// CountNeedsUpdate 返回需要更新的行数。
func (p BackfillPlan) CountNeedsUpdate() int {
	n := 0
	for _, row := range p.Rows {
		if row.NeedsUpdate {
			n++
		}
	}
	return n
}

// CountSkipNoStaff 返回无员工身份（保持 `[]`）的行数。
func (p BackfillPlan) CountSkipNoStaff() int {
	n := 0
	for _, row := range p.Rows {
		if row.SkipNoStaff {
			n++
		}
	}
	return n
}

// CountNoop 返回已一致（不重写）的行数。
func (p BackfillPlan) CountNoop() int {
	n := 0
	for _, row := range p.Rows {
		if !row.NeedsUpdate && !row.SkipNoStaff {
			n++
		}
	}
	return n
}

type backfillMembershipRow struct {
	UserID    string
	SiteRoles string // site_members.roles::text
	SiteRole  string // site_members.role（单值兜底）
	Merchant  string // merchant_members.role
}

// PlanUserRolesBackfill 只读聚合 → 回填计划（#2703 D3/D4）。
//
// 口径（与 Accepted Plan 的 Assertions 一致）：
//   - 只处理「有员工身份」的行：active 的 site_members / merchant_members /
//     technician_profiles，或规范码的 users.role；纯顾客（users.role=USER、
//     无任何 membership/profile）→ SkipNoStaff，保持 `[]`；
//   - 期望集合 = FilterKnownRoleCodes(所有 active membership 的并集 ∪ users.role ∪ users.roles)，
//     主角色由 DeriveRoles 的唯一派生点产出；
//   - NeedsUpdate 按**集合**比较 + 主角色比较，已一致行不重写；
//   - 结果按 user_id 排序，保证渲染确定性。
func PlanUserRolesBackfill(db *gorm.DB) (BackfillPlan, error) {
	plan := BackfillPlan{}

	var users []struct {
		ID    string
		Role  string
		Roles string // users.roles::text
	}
	if err := db.Raw("SELECT id, role, roles::text AS roles FROM users WHERE deleted_at IS NULL ORDER BY id").
		Scan(&users).Error; err != nil {
		return plan, fmt.Errorf("load users: %w", err)
	}

	var memberships []backfillMembershipRow
	if err := db.Raw(`
SELECT sm.user_id AS user_id, sm.roles::text AS site_roles, sm.role AS site_role, '' AS merchant
FROM site_members sm
WHERE sm.status = 'active'
UNION ALL
SELECT mm.user_id AS user_id, '' AS site_roles, '' AS site_role, mm.role AS merchant
FROM merchant_members mm
WHERE mm.status = 'active'
ORDER BY user_id, merchant
`).Scan(&memberships).Error; err != nil {
		return plan, fmt.Errorf("load memberships: %w", err)
	}

	siteRolesByUser := make(map[string][]string)
	merchantRoleByUser := make(map[string]string)
	siteRoleByUser := make(map[string]string)
	for _, m := range memberships {
		if strings.TrimSpace(m.SiteRoles) != "" {
			siteRolesByUser[m.UserID] = append(siteRolesByUser[m.UserID], parseRolesJSON(m.SiteRoles)...)
		}
		if m.SiteRole != "" && siteRoleByUser[m.UserID] == "" {
			siteRoleByUser[m.UserID] = m.SiteRole
		}
		// #2747：`merchant_members` 允许同一用户多行（直属 + 跨商户影子，idx_mm_unique
		// 只是普通索引），而行序不稳定。这里**只记录直属行**：若先扫到影子行再把单值填满，
		// 同一用户就会丢掉真实直属身份并被判 SkipNoStaff（非确定性）。
		if m.Merchant != "" && merchantRoleByUser[m.UserID] == "" && IsDirectMerchantRole(m.Merchant) {
			merchantRoleByUser[m.UserID] = m.Merchant
		}
	}

	techUsers := make(map[string]struct{})
	var techIDs []struct{ UserID string }
	// #3258 D-6：只回填**启用**的技师档案；停用档案不得让 users.roles 重新出现技师码。
	if err := db.Raw("SELECT DISTINCT user_id FROM technician_profiles WHERE status = 'active'").Scan(&techIDs).Error; err != nil {
		return plan, fmt.Errorf("load technician profiles: %w", err)
	}
	for _, t := range techIDs {
		if t.UserID != "" {
			techUsers[t.UserID] = struct{}{}
		}
	}

	for _, u := range users {
		before := parseRolesJSON(u.Roles)
		candidates := make([]string, 0, len(before)+4)
		candidates = append(candidates, before...)
		candidates = append(candidates, siteRolesByUser[u.ID]...)
		if role := siteRoleByUser[u.ID]; role != "" {
			candidates = append(candidates, role)
		}
		// #2747：只有真正的直属角色才并入镜像；影子码（member / site_member /
		// site_admin）是统计归属，写进 users.roles 会把它们回流成主角色。
		merchantDirectRole := ""
		if role := merchantRoleByUser[u.ID]; IsDirectMerchantRole(role) {
			merchantDirectRole = role
			candidates = append(candidates, role)
		}
		if _, ok := techUsers[u.ID]; ok {
			candidates = append(candidates, RoleRepairTechnician)
		}
		candidates = append(candidates, u.Role)

		_, isTech := techUsers[u.ID]
		hasStaffIdentity := len(siteRolesByUser[u.ID]) > 0 ||
			siteRoleByUser[u.ID] != "" ||
			merchantDirectRole != "" ||
			isTech
		desired := FilterKnownRoleCodes(candidates)

		row := BackfillPlanRow{
			UserID:      u.ID,
			Before:      before,
			Primary:     strings.TrimSpace(u.Role),
			Desired:     desired,
			NeedsUpdate: false,
			SkipNoStaff: false,
		}

		// users.role 自身是规范码时也是员工身份（直属员工存量行可能没有 membership）。
		if !hasStaffIdentity && KnownRoleCode(u.Role) {
			hasStaffIdentity = true
		}

		if !hasStaffIdentity {
			row.SkipNoStaff = true
			row.Desired = nil
			row.DesiredPrimary = row.Primary
			plan.Rows = append(plan.Rows, row)
			continue
		}
		if len(desired) == 0 {
			// 有员工身份却推不出规范码：不生成写语句（宁可留空，也不写脏集合）。
			row.SkipNoStaff = true
			row.Desired = nil
			row.DesiredPrimary = row.Primary
			plan.Rows = append(plan.Rows, row)
			continue
		}

		// 唯一派生点：主角色由集合的 D4 优先级决定（与写路径同源）。
		derived := DeriveRoles("", "", desired)
		row.Desired = derived.All
		row.DesiredPrimary = derived.Primary
		row.NeedsUpdate = !equalRoleSets(before, derived.All) || row.Primary != derived.Primary
		plan.Rows = append(plan.Rows, row)
	}

	sort.Slice(plan.Rows, func(i, j int) bool { return plan.Rows[i].UserID < plan.Rows[j].UserID })
	return plan, nil
}

// equalRoleSets 比较两个角色集合（顺序无关；调用方已保证两侧均已规范化）。
func equalRoleSets(a, b []string) bool {
	if len(a) != len(b) {
		return false
	}
	seen := make(map[string]int, len(a))
	for _, v := range a {
		seen[normalizeRole(v)]++
	}
	for _, v := range b {
		key := normalizeRole(v)
		if seen[key] == 0 {
			return false
		}
		seen[key]--
	}
	return true
}

// parseRolesJSON 解析 jsonb::text 形态的角色集合；空/NULL/损坏一律当作空集合。
func parseRolesJSON(raw string) []string {
	raw = strings.TrimSpace(raw)
	if raw == "" || raw == "null" || raw == "[]" {
		return nil
	}
	trimmed := strings.TrimPrefix(strings.TrimSuffix(raw, "]"), "[")
	if strings.TrimSpace(trimmed) == "" {
		return nil
	}
	parts := strings.Split(trimmed, ",")
	roles := make([]string, 0, len(parts))
	for _, part := range parts {
		code := strings.Trim(strings.TrimSpace(part), `"`)
		if code == "" {
			continue
		}
		roles = append(roles, code)
	}
	return roles
}

// BackfillSQL 是渲染结果：两条幂等单语句 SQL。
type BackfillSQL struct {
	Up   string
	Down string
}

// RenderUserRolesBackfillSQL 把计划渲染成幂等的 up/down SQL（#2703 D3）。
//
// 语义：
//   - 只包含 NeedsUpdate 的行，按 user_id 排序（确定性）；
//   - 更新条件是「与目标值不同」（`IS DISTINCT FROM`），重复执行第二次为 0 行；
//   - `down` 用 before-image 还原（`users.roles` 与 `users.role` 两列同时还原）。
func RenderUserRolesBackfillSQL(plan BackfillPlan) (BackfillSQL, error) {
	rows := make([]BackfillPlanRow, 0, len(plan.Rows))
	for _, row := range plan.Rows {
		if row.NeedsUpdate {
			rows = append(rows, row)
		}
	}
	sort.Slice(rows, func(i, j int) bool { return rows[i].UserID < rows[j].UserID })

	up, err := renderRoleUpdateSQL(rows, true)
	if err != nil {
		return BackfillSQL{}, err
	}
	down, err := renderRoleUpdateSQL(rows, false)
	if err != nil {
		return BackfillSQL{}, err
	}
	return BackfillSQL{Up: up, Down: down}, nil
}

func renderRoleUpdateSQL(rows []BackfillPlanRow, forward bool) (string, error) {
	if len(rows) == 0 {
		// 无可更新行：渲染成显式 no-op，避免生成空文件被误判为「已执行」。
		return "-- no rows need update\nSELECT 1 WHERE false;\n", nil
	}
	values := make([]string, 0, len(rows))
	for _, row := range rows {
		roles := row.Desired
		primary := row.DesiredPrimary
		if !forward {
			roles = row.Before
			primary = row.Primary
		}
		if roles == nil {
			roles = []string{}
		}
		rolesJSON, err := jsonMarshalRoles(roles)
		if err != nil {
			return "", fmt.Errorf("encode roles for user %s: %w", row.UserID, err)
		}
		values = append(values, fmt.Sprintf("('%s', '%s'::jsonb, '%s')", row.UserID, rolesJSON, escapeSQL(primary)))
	}
	var b strings.Builder
	b.WriteString("UPDATE users AS u SET roles = v.roles, role = v.role, updated_at = now()\n")
	b.WriteString("FROM (VALUES\n  ")
	b.WriteString(strings.Join(values, ",\n  "))
	b.WriteString("\n) AS v(id, roles, role)\n")
	b.WriteString("WHERE u.id::text = v.id AND u.deleted_at IS NULL\n")
	b.WriteString("  AND (u.roles IS DISTINCT FROM v.roles OR u.role IS DISTINCT FROM v.role);\n")
	return b.String(), nil
}

func jsonMarshalRoles(roles []string) (string, error) {
	parts := make([]string, 0, len(roles))
	for _, role := range roles {
		parts = append(parts, `"`+escapeSQL(strings.ToLower(strings.TrimSpace(role)))+`"`)
	}
	return "[" + strings.Join(parts, ",") + "]", nil
}

func escapeSQL(s string) string {
	return strings.ReplaceAll(s, "'", "''")
}
