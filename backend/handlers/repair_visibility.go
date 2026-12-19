package handlers

// #3656：维修域统一可见性谓词（维修工单 + 维修服务单列表与详情的唯一判定源）。
//
// Owner 口径（2026-12-19，#3656 评论 5/7/8）：
//   - 店员（site_member/site_admin/merchant_staff/merchant_admin）：
//     服务单 = 本商户（MerchantScopes）；工单 = 本网点（成员站点）或本商户全部（MerchantWideStaff）。
//   - 维修师（JWT fn_roles 含 repair_technician）：
//     服务单 = 指派给本人（technician_id 双键匹配 Sub / 本地 users.id）；
//     工单 = 指派给本人（worker_id 双键匹配）∪ 未被认领（worker_id 空且非终态），且限定本商户范围。
//   - 顾客：保持按 user_id 本人（由调用方处理）。
//
// 角色能力以 IAM JWT `fn_roles` 为权威，并与本地 active `site_members.EffectiveRoles()` 取并集；
// 同时保留 JWT 关系角色（OWNER/ADMIN/STAFF 等）与业务角色判据（fail-closed）。

import (
	"context"
	"strings"

	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"

	"gorm.io/gorm"
)

type repairCallerScope struct {
	Sub            string
	LocalUserID    string
	Role           string
	EffectiveRoles []string

	MemberSiteIDs   []string
	MerchantScopes  []string
	MerchantSiteIDs []string

	IsOwner           bool
	IsTechnician      bool
	IsStaff           bool
	MerchantWideStaff bool
}

func normRoleCode(value string) string {
	return strings.ToLower(strings.TrimSpace(value))
}

func appendUniqueStrings(dst []string, values ...string) []string {
	for _, v := range values {
		v = strings.TrimSpace(v)
		if v == "" {
			continue
		}
		found := false
		for _, existing := range dst {
			if existing == v {
				found = true
				break
			}
		}
		if !found {
			dst = append(dst, v)
		}
	}
	return dst
}

func repairStringInList(list []string, want string) bool {
	for _, v := range list {
		if v == want {
			return true
		}
	}
	return false
}

func repairAnyStringInList(list []string, wants ...string) bool {
	for _, w := range wants {
		if repairStringInList(list, w) {
			return true
		}
	}
	return false
}

// normalizeRoleList 归一化角色码集合（小写 + 去空白 + 去重保序）。
func normalizeRepairRoleList(values []string) []string {
	out := make([]string, 0, len(values))
	for _, v := range values {
		out = appendUniqueStrings(out, normRoleCode(v))
	}
	return out
}

// effectiveSiteMemberships 返回调用者的 active site_members 成员关系，并将 JWT fn_roles
// 并入每条 membership 的 Roles（IAM 权威 ∪ 本地派生镜像）。
func effectiveSiteMemberships(ctx context.Context, db *gorm.DB, userID string) []siteMembership {
	if userID == "" {
		return nil
	}
	scopedDB := db
	if ctx != nil {
		scopedDB = db.WithContext(ctx)
	}
	members := resolveOperatorSiteMemberships(scopedDB, userID)
	fnRoles := normalizeRepairRoleList(middleware.GetFunctionalRoles(dbContext(scopedDB)))
	if len(fnRoles) == 0 || len(members) == 0 {
		return members
	}
	for i := range members {
		merged := make([]string, 0, len(members[i].Roles)+len(fnRoles)+1)
		for _, r := range members[i].Roles {
			merged = appendUniqueStrings(merged, normRoleCode(r))
		}
		if members[i].Role != "" {
			merged = appendUniqueStrings(merged, normRoleCode(members[i].Role))
		}
		for _, r := range fnRoles {
			merged = appendUniqueStrings(merged, r)
		}
		members[i].Roles = merged
	}
	return members
}

func resolveLocalUserIDForScope(ctx context.Context, db *gorm.DB, sub string) string {
	if sub == "" {
		return ""
	}
	base := db.WithContext(database.IdentityCtx(ctx))
	var u models.User
	if err := base.Select("id").Where("iam_sub = ?", sub).First(&u).Error; err == nil && u.ID != "" {
		return u.ID
	}
	if err := base.Select("id").Where("id = ?", sub).First(&u).Error; err == nil && u.ID != "" {
		return u.ID
	}
	return ""
}

// resolveRepairCallerScope 构造调用者维修域能力与范围（唯一入口，fail-closed）。
func resolveRepairCallerScope(ctx context.Context, db *gorm.DB) repairCallerScope {
	scope := repairCallerScope{
		Sub:  strings.TrimSpace(middleware.GetUserID(ctx)),
		Role: normRoleCode(middleware.GetRole(ctx)),
	}
	scope.LocalUserID = resolveLocalUserIDForScope(ctx, db, scope.Sub)

	roles := normalizeRepairRoleList(middleware.GetFunctionalRoles(ctx))
	if scope.Role != "" {
		roles = appendUniqueStrings(roles, scope.Role)
	}
	memberships := effectiveSiteMemberships(ctx, db, scope.Sub)
	for _, m := range memberships {
		if m.SiteID != "" {
			scope.MemberSiteIDs = appendUniqueStrings(scope.MemberSiteIDs, m.SiteID)
		}
		for _, r := range m.Roles {
			roles = appendUniqueStrings(roles, normRoleCode(r))
		}
		if m.Role != "" {
			roles = appendUniqueStrings(roles, normRoleCode(m.Role))
		}
	}
	scope.EffectiveRoles = roles

	scope.IsOwner = scope.Role == "owner"
	scope.IsTechnician = repairStringInList(roles, "repair_technician")
	scope.IsStaff = repairAnyStringInList(roles, "site_member", "site_admin", "merchant_staff", "merchant_admin") ||
		scope.Role == "owner" || scope.Role == "admin" || scope.Role == "worker" ||
		(scope.Role == "staff" && !scope.IsTechnician)
	repoBusinessRole := middleware.GetBusinessRole(ctx)
	scope.MerchantWideStaff = scope.IsOwner ||
		repairAnyStringInList(roles, "merchant_admin", "merchant_staff") ||
		repoBusinessRole == middleware.BusinessRoleMerchantAdmin

	// 商户范围：既有 repairServiceTenantScope（tid/oid/商户锚）+ 成员站点归属商户锚。
	scope.MerchantScopes = repairServiceTenantScope(ctx)
	idb := db.WithContext(database.IdentityCtx(ctx))
	for _, sid := range scope.MemberSiteIDs {
		var site models.Site
		if err := idb.Select("tenant_id", "org_id").Where("id = ?", sid).First(&site).Error; err != nil {
			continue
		}
		// 成员站点 -> 商户锚：优先按 tenant 归属（多商户共享 tenant 时仅用 org 精确唯一命中），
		// 二者无法形成唯一归属时 fail-closed（不得借用其它租户的 org_id 扩大范围）。
		var matched []models.Merchant
		if site.TenantID != "" {
			idb.Where("tenant_id = ?", site.TenantID).Limit(2).Find(&matched)
			if len(matched) > 1 && site.OrgID != "" {
				var one []models.Merchant
				idb.Where("tenant_id = ? AND org_id = ?", site.TenantID, site.OrgID).Limit(2).Find(&one)
				matched = one
			}
		} else if site.OrgID != "" {
			idb.Where("org_id = ?", site.OrgID).Limit(2).Find(&matched)
		}
		if len(matched) == 1 {
			scope.MerchantScopes = appendUniqueStrings(scope.MerchantScopes, merchantScopeIDs2247(db, matched[0])...)
		}
	}
	if len(scope.MerchantScopes) > 0 {
		var siteIDs []string
		if err := idb.Model(&models.Site{}).
			Where("tenant_id IN ? OR org_id IN ?", scope.MerchantScopes, scope.MerchantScopes).
			Pluck("id", &siteIDs).Error; err == nil {
			scope.MerchantSiteIDs = appendUniqueStrings(scope.MerchantSiteIDs, siteIDs...)
		}
	}
	scope.MerchantSiteIDs = appendUniqueStrings(scope.MerchantSiteIDs, scope.MemberSiteIDs...)
	return scope
}

func scopeIdentityIDs(scope repairCallerScope) []string {
	ids := make([]string, 0, 2)
	if scope.Sub != "" {
		ids = appendUniqueStrings(ids, scope.Sub)
	}
	if scope.LocalUserID != "" {
		ids = appendUniqueStrings(ids, scope.LocalUserID)
	}
	return ids
}

func (s repairCallerScope) hasCapability() bool {
	return s.IsStaff || s.IsOwner || s.IsTechnician
}

// applyServiceOrderVisibility 为服务单查询（已限定 type='service'）附加统一可见性过滤。
func applyServiceOrderVisibility(q *gorm.DB, scope repairCallerScope) *gorm.DB {
	if q == nil {
		return q
	}
	if scope.IsStaff || scope.IsOwner {
		if len(scope.MerchantScopes) == 0 {
			return q.Where("1 = 0")
		}
		return q.Where("tenant_id IN ?", scope.MerchantScopes)
	}
	if scope.IsTechnician {
		ids := scopeIdentityIDs(scope)
		if len(scope.MerchantScopes) == 0 || len(ids) == 0 {
			return q.Where("1 = 0")
		}
		return q.Where("tenant_id IN ?", scope.MerchantScopes).
			Where("CAST(technician_id AS TEXT) IN ?", ids)
	}
	return q.Where("1 = 0")
}

// applyWorkOrderVisibility 为工单查询（已限定 type<>'service'）附加统一可见性过滤。
func applyWorkOrderVisibility(q *gorm.DB, scope repairCallerScope) *gorm.DB {
	if q == nil {
		return q
	}
	if !scope.hasCapability() {
		return q.Where("1 = 0")
	}
	var conds []string
	var args []interface{}

	if scope.IsStaff || scope.IsOwner {
		if scope.MerchantWideStaff {
			var parts []string
			if len(scope.MerchantScopes) > 0 {
				parts = append(parts, "tenant_id IN ?")
				args = append(args, scope.MerchantScopes)
			}
			if len(scope.MerchantSiteIDs) > 0 {
				parts = append(parts, "site_id IN ?")
				args = append(args, scope.MerchantSiteIDs)
			}
			if len(parts) > 0 {
				conds = append(conds, "("+strings.Join(parts, " OR ")+")")
			}
		} else if len(scope.MemberSiteIDs) > 0 {
			conds = append(conds, "site_id IN ?")
			args = append(args, scope.MemberSiteIDs)
		}
	}

	if scope.IsTechnician {
		ids := scopeIdentityIDs(scope)
		if len(ids) > 0 {
			rangeParts := make([]string, 0, 2)
			rangeArgs := make([]interface{}, 0, 2)
			if len(scope.MerchantSiteIDs) > 0 {
				rangeParts = append(rangeParts, "site_id IN ?")
				rangeArgs = append(rangeArgs, scope.MerchantSiteIDs)
			}
			if len(scope.MerchantScopes) > 0 {
				// 无站点工单（site_id 为空/NULL）按商户范围兜底；带站点行必须站点属于本商户，
				// 防止「他商户站点 + 本商户 tenant」的误归属行泄漏（#3613 既有负例）。
				rangeParts = append(rangeParts, "(site_id IS NULL OR CAST(site_id AS TEXT) = '') AND tenant_id IN ?")
				rangeArgs = append(rangeArgs, scope.MerchantScopes)
			}
			if len(rangeParts) > 0 {
				techCond := "(((worker_id IN ?) OR ((worker_id IS NULL OR worker_id = '') AND status NOT IN ('closed','cancelled'))) AND (" +
					strings.Join(rangeParts, " OR ") + "))"
				techArgs := make([]interface{}, 0, 1+len(rangeArgs))
				techArgs = append(techArgs, ids)
				techArgs = append(techArgs, rangeArgs...)
				conds = append(conds, techCond)
				args = append(args, techArgs...)
			}
		}
	}

	if len(conds) == 0 {
		return q.Where("1 = 0")
	}
	return q.Where("("+strings.Join(conds, " OR ")+")", args...)
}

// workOrderSiteAllowed 是 SQL 中 `site_id IN <allowed>` 的单条等价判定。
// 注意：只比较工单主站点 site_id（与 applyWorkOrderVisibility 的 SQL 谓词逐字对齐），
// 不使用 transit_site_id/controlled_site_id，避免列表与详情结论分叉。
func (s repairCallerScope) workOrderSiteAllowed(siteID string, allowed []string) bool {
	if siteID == "" {
		return false
	}
	return repairStringInList(allowed, siteID)
}

// wideStaffWorkOrderRangeAllows 对应 SQL：tenant_id IN MerchantScopes OR site_id IN MerchantSiteIDs。
func (s repairCallerScope) wideStaffWorkOrderRangeAllows(req models.RepairRequest) bool {
	if req.TenantID != "" && repairStringInList(s.MerchantScopes, req.TenantID) {
		return true
	}
	return s.workOrderSiteAllowed(req.SiteID, s.MerchantSiteIDs)
}

// siteStaffWorkOrderAllows 对应 SQL：site_id IN MemberSiteIDs。
func (s repairCallerScope) siteStaffWorkOrderAllows(req models.RepairRequest) bool {
	return s.workOrderSiteAllowed(req.SiteID, s.MemberSiteIDs)
}

// technicianWorkOrderRangeAllows 对应 SQL：
// site_id IN MerchantSiteIDs OR ((site_id IS NULL OR site_id = ”) AND tenant_id IN MerchantScopes)。
// 保持 #3613 负例：他商户站点 + 本商户 tenant 的误归属行不可被维修师看到。
func (s repairCallerScope) technicianWorkOrderRangeAllows(req models.RepairRequest) bool {
	if req.SiteID != "" {
		return s.workOrderSiteAllowed(req.SiteID, s.MerchantSiteIDs)
	}
	return req.TenantID != "" && repairStringInList(s.MerchantScopes, req.TenantID)
}

// allowsWorkOrder 是 applyWorkOrderVisibility 的单条同义判定（详情/鉴权复用）。
func (s repairCallerScope) allowsWorkOrder(req models.RepairRequest) bool {
	if !s.hasCapability() {
		return false
	}
	staffBranch := s.IsStaff || s.IsOwner
	techBranch := s.IsTechnician

	if staffBranch {
		if s.MerchantWideStaff {
			if s.wideStaffWorkOrderRangeAllows(req) {
				return true
			}
		} else if s.siteStaffWorkOrderAllows(req) {
			return true
		}
	}

	if techBranch {
		ids := scopeIdentityIDs(s)
		worker := ""
		if req.WorkerID != nil {
			worker = strings.TrimSpace(*req.WorkerID)
		}
		own := worker != "" && repairStringInList(ids, worker)
		terminal := req.Status == "closed" || req.Status == "cancelled"
		unclaimed := worker == "" && !terminal
		if (own || unclaimed) && s.technicianWorkOrderRangeAllows(req) {
			return true
		}
	}
	return false
}

// canViewServiceOrder 是 applyServiceOrderVisibility 的单条同义判定（详情复用）。
func canViewServiceOrder(rr *models.RepairRequest, scope repairCallerScope, db *gorm.DB) bool {
	if rr == nil || !scope.hasCapability() {
		return false
	}
	if !repairStringInList(scope.MerchantScopes, rr.TenantID) {
		return false
	}
	if scope.IsStaff || scope.IsOwner {
		return true
	}
	if scope.IsTechnician {
		if rr.TechnicianID == nil {
			return false
		}
		techID := strings.TrimSpace(*rr.TechnicianID)
		if techID == "" {
			return false
		}
		if repairStringInList(scopeIdentityIDs(scope), techID) {
			return true
		}
		return isAssignedTechnician(rr, scope.Sub, db)
	}
	return false
}
