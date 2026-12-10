package handlers

// #2567 D2: single source of truth for the local `users` cache mirror.
//
// `users.role` / `users.tenant_id` / `users.org_id` are a CACHE of the
// authoritative membership tables (merchant_members / site_members). Before
// this file every path wrote those three columns inline (or forgot to), which
// is how a merged account ended up invisible in 人员管理 while the obsolete
// source account stayed visible as "禁用".
//
// Rule: any path that changes a user's memberships (account merge, unbind,
// member removal) calls reconcileUserCache inside its transaction instead of
// writing the three columns by hand.

import (
	"fmt"
	"log"
	"strings"
	"time"

	"gorm.io/gorm"

	"tuneloop-backend/models"
	"tuneloop-backend/services"
)

// visibleUserStatuses is the allow-list used by every staff/personnel list
// (#2567 D3). Retired accounts (`obsolete`, `deleted`, `disabled`) must never
// appear — that is how the merged-away staff account surfaced as "禁用" next to
// an invisible surviving account. `pending` stays visible on purpose: the PC
// staff list renders it as 「待确认」 and the activation flow depends on it.
var visibleUserStatuses = []string{"active", "pending"}

// userCacheState is the recomputed cache triple for one user.
type userCacheState struct {
	Role     string
	TenantID string
	OrgID    string
}

// resolveUserCache derives the cache triple from membership authority.
//
// #2747: `users.role` is the DERIVED PRIMARY FUNCTIONAL ROLE. `merchant_members.role`
// values `member` / `site_member` / `site_admin` are statistics-only shadows (they let
// a merchant count "this merchant + its sites"); they carry no permission and are not
// staff, so they must never win over a functional role. Before this change the
// merchant row was consulted first, which rewrote every site admin / site technician
// back to `site_member` on the next membership change.
//
// Candidate roles (single derive point services.DeriveRoles):
//  1. site_members (active, created_at ASC) → site-side functional roles; the first
//     row anchors the site context (`sites.tenant_id` / `sites.org_id`);
//  2. technician_profiles → repair_technician (merchant-direct technician);
//  3. merchant_members (active) → ONLY direct roles (services.IsDirectMerchantRole);
//     shadow rows contribute attribution only, never a primary role.
//
// Context priority (#2747 D2): direct merchant relation > site > merchant-direct
// technician profile > shadow-only (keep the merchant attribution, do NOT zero it —
// statistics/attribution depend on it) > no membership at all (USER + nil UUID).
//
// `users.roles` is deliberately NOT an input here: its single owner is
// services.DeriveRoles, so reading the mirror back would let back-filled shadow
// codes re-become the primary role (the defect would simply reappear).
func resolveUserCache(tx *gorm.DB, userID string) (userCacheState, error) {
	candidates := make([]string, 0, 4)
	var directTenant, shadowTenant, techTenant, siteTenant, siteOrg string

	// 1) site_members: site-side functional roles + site context anchor.
	var sms []models.SiteMember
	if err := tx.Where("user_id = ? AND status = ?", userID, "active").
		Order("created_at ASC").Find(&sms).Error; err != nil {
		return userCacheState{}, fmt.Errorf("site_members lookup for %s: %w", userID, err)
	}
	if len(sms) > 0 {
		anchor := sms[0]
		var site models.Site
		// 损坏输入拒绝规则：成员行指向不存在的网点 → 返回错误，不猜归属。
		if err := tx.Where("id = ?", anchor.SiteID).First(&site).Error; err != nil {
			return userCacheState{}, fmt.Errorf("site lookup %s for user %s: %w", anchor.SiteID, userID, err)
		}
		siteTenant = site.TenantID
		if siteTenant == "" {
			siteTenant = anchor.TenantID
		}
		siteOrg = site.OrgID
		for _, sm := range sms {
			candidates = append(candidates, siteMemberRoleCandidates(sm.Roles, sm.Role)...)
		}
	}

	// 2) technician_profiles: merchant-direct technician identity.
	// #3258 D-6：只有**启用**的档案才产生技师身份 —— 停用技师必须从
	// `users.role`/`users.roles` 镜像里消失（否则停用后仍被当作技师派单）。
	var techs []models.TechnicianProfile
	if err := tx.Where("user_id = ? AND status = ?", userID, "active").
		Order("created_at ASC").Find(&techs).Error; err != nil {
		return userCacheState{}, fmt.Errorf("technician_profiles lookup for %s: %w", userID, err)
	}
	if len(techs) > 0 {
		candidates = append(candidates, services.RoleRepairTechnician)
		techTenant = techs[0].TenantID
	}

	// 3) merchant_members: direct roles only; shadow rows keep attribution only.
	var mms []models.MerchantMember
	if err := tx.Where("user_id = ? AND status = ?", userID, "active").
		Order("created_at ASC").Find(&mms).Error; err != nil {
		return userCacheState{}, fmt.Errorf("merchant_members lookup for %s: %w", userID, err)
	}
	for _, mm := range mms {
		if services.IsDirectMerchantRole(mm.Role) {
			candidates = append(candidates, strings.ToLower(strings.TrimSpace(mm.Role)))
			if directTenant == "" && mm.TenantID != "" {
				directTenant = mm.TenantID
			}
			continue
		}
		if shadowTenant == "" && mm.TenantID != "" {
			shadowTenant = mm.TenantID
		}
	}

	role := services.DeriveRoles("", "", candidates).Primary
	if role == "" {
		role = "USER"
	}

	tenant, org := zeroUUID, zeroUUID
	switch {
	case directTenant != "":
		// 直属商户关系：商户组织即其自身租户（与既有 merchant_members 语义一致）。
		tenant, org = directTenant, directTenant
	case siteTenant != "" || siteOrg != "":
		if siteTenant != "" {
			tenant = siteTenant
		}
		if siteOrg != "" {
			org = siteOrg
		}
	case techTenant != "":
		tenant, org = techTenant, techTenant
	case shadowTenant != "":
		// 仅影子：主角色回落 USER，但归属列保留（不零化，见 D2）。
		tenant, org = shadowTenant, shadowTenant
	}
	return userCacheState{Role: role, TenantID: tenant, OrgID: org}, nil
}

// siteMemberRoleCandidates 把一行 `site_members` 的角色收敛为功能角色候选（#2747）。
//
// `roles[]` 优先（同一网点可兼多角色），为空时才回退单值 `role`。
func siteMemberRoleCandidates(roles []string, primary string) []string {
	codes := make([]string, 0, len(roles)+1)
	for _, raw := range roles {
		if code := normalizeToFunctionalRole(raw); code != "" {
			codes = append(codes, code)
		}
	}
	if len(codes) == 0 {
		if code := normalizeToFunctionalRole(primary); code != "" {
			codes = append(codes, code)
		}
	}
	return codes
}

// legacySiteMemberRoleAliases 收敛历史 `site_members` 行上的域关系码（#2747 F2）。
//
// 建站写点（handlers/site.go 把负责人写成 `roles=['manager']`，小写）与既有
// handlers.normalizeRole（只认首字母大写的 `Manager`/`Staff`）口径不一致：`manager`
// 既不是规范功能角色码，也过不了 services.DeriveRoles（那里只认 IAM 关系码
// OWNER/ADMIN/STAFF/REPAIR_TECHNICIAN），于是会被 fail-closed 丢弃，网点负责人
// 在 reconcileUserCache 后被降级成 USER。语义明确的旧域名在这里收敛，未知码仍然丢弃
// （不升权）。写侧存量值不回填（D3：DB 写红线，需 Owner 授权）。
var legacySiteMemberRoleAliases = map[string]string{
	"manager": services.RoleSiteAdmin,
}

// normalizeToFunctionalRole 把成员行上的角色码收敛为规范功能角色码（#2747）。
//
// 规范码直接采用；语义明确的旧域名（见 legacySiteMemberRoleAliases）按本单口径收敛；
// 其余历史域关系码（`STAFF`/`ADMIN`/`OWNER`）按网点级别经唯一派生点
// services.DeriveRoles 映射（不在这里复制优先级表）。无法识别的返回空串，
// 调用方丢弃该候选（fail-closed）。
func normalizeToFunctionalRole(raw string) string {
	code := strings.ToLower(strings.TrimSpace(raw))
	if code == "" {
		return ""
	}
	if services.KnownRoleCode(code) {
		return code
	}
	if alias, ok := legacySiteMemberRoleAliases[code]; ok {
		return alias
	}
	return services.DeriveRoles(services.OrgLevelSite, code, nil).Primary
}

// reconcileUserCache recomputes and persists the cache triple for one user.
// Idempotent: running it twice yields the same row. Must be called inside the
// caller's transaction so the mirror commits with the membership change.
func reconcileUserCache(tx *gorm.DB, userID string) error {
	if userID == "" {
		return fmt.Errorf("reconcileUserCache: empty user id")
	}
	state, err := resolveUserCache(tx, userID)
	if err != nil {
		return err
	}
	// Cache triple only: role / tenant_id / org_id are derived from the
	// membership tables (merchant_members, site_members). users.roles is the
	// mirror of IAM user_org_relations whose single source is
	// services.DeriveRoles, so this site intentionally writes no roles mirror
	// (registering a membership-derived value here would add a second source
	// and could downgrade the IAM role set). Registered as no-mirror in
	// scripts/verify-2647.sh (REGISTRY_ROLE_NO_MIRROR) — see #2657 / #2647 R9.
	if err := tx.Model(&models.User{}).Where("id = ?", userID).Updates(map[string]interface{}{
		"role":       state.Role,
		"tenant_id":  state.TenantID,
		"org_id":     state.OrgID,
		"updated_at": time.Now(),
	}).Error; err != nil {
		return fmt.Errorf("reconcileUserCache(%s): %w", userID, err)
	}
	log.Printf("[UserCache] reconciled user=%s role=%s tenant=%s org=%s",
		userID, state.Role, state.TenantID, state.OrgID)
	return nil
}
