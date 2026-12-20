package handlers

// #3656 Rev3：维修域唯一角色上下文/范围判定（维修工单 + 维修服务单 + 认领 + repair_access）。
//
// Owner 2026-12-20 定稿口径：
//   - 角色只按**当前登录组织关系**（当前 org 的 relation role + fn_roles）判定；
//     禁止合并其它组织、本地 site_members.roles / users.roles 做能力放大。
//   - 商户上下文（merchant org）：merchant_admin / merchant_staff / repair_technician；
//   - 网点上下文（site org）：site_admin / site_member（显式丢弃 repair_technician）；
//   - 平台/系统管理员、顾客/未知 → 无任何维修能力。
//   - 范围矩阵（scope = all|mine|unassigned）与 UI 默认值见 repairAccessPayload。

import (
	"context"
	"strings"

	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"

	"gorm.io/gorm"
)

const (
	repairContextMerchant = "merchant"
	repairContextSite     = "site"
	repairContextNone     = "none"

	repairScopeAll        = "all"
	repairScopeMine       = "mine"
	repairScopeUnassigned = "unassigned"
)

type repairCallerScope struct {
	Sub          string
	LocalUserID  string
	OrgID        string
	TenantID     string
	RelationRole string

	IsPlatformAdmin bool
	ContextKind     string
	SiteID          string
	Roles           []string // 当前上下文的功能角色（归一化）

	MerchantAnchors  []string // 当前商户锚（org + 唯一 tenant）
	MerchantSiteIDs  []string // 当前商户站点 id 集合
	SiteAnchors      []string // 网点上下文所属商户锚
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

// normalizeRepairRoleList 归一化角色码集合（小写 + 去空白 + 去重保序）。
func normalizeRepairRoleList(values []string) []string {
	out := make([]string, 0, len(values))
	for _, v := range values {
		out = appendUniqueStrings(out, normRoleCode(v))
	}
	return out
}

func isMerchantFunctionalRole(code string) bool {
	switch normRoleCode(code) {
	case "merchant_admin", "merchant_staff", "repair_technician":
		return true
	}
	return false
}

func isSiteFunctionalRole(code string) bool {
	switch normRoleCode(code) {
	case "site_admin", "site_member":
		return true
	}
	return false
}

func resolveLocalUserIDForScope(ctx context.Context, db *gorm.DB, sub string) string {
	if sub == "" {
		return ""
	}
	if ctx == nil {
		ctx = context.Background()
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

func resolveSiteMerchantAnchors(ctx context.Context, db *gorm.DB, site models.Site) []string {
	if ctx == nil {
		ctx = context.Background()
	}
	idb := db.WithContext(database.IdentityCtx(ctx))
	anchors := []string{}
	if site.TenantID != "" {
		var merchants []models.Merchant
		if err := idb.Where("tenant_id = ?", site.TenantID).Limit(2).Find(&merchants).Error; err == nil && len(merchants) == 1 {
			anchors = appendUniqueStrings(anchors, merchantScopeIDs2247(db, merchants[0])...)
		}
	}
	if len(anchors) == 0 && site.OrgID != "" {
		var m models.Merchant
		if err := idb.Where("org_id = ?", site.OrgID).First(&m).Error; err == nil && m.OrgID != "" {
			anchors = appendUniqueStrings(anchors, merchantScopeIDs2247(db, m)...)
		}
	}
	if len(anchors) == 0 && site.TenantID != "" {
		anchors = appendUniqueStrings(anchors, site.TenantID)
	}
	return anchors
}

// resolveRepairCallerScope 构造调用者维修域能力与范围（唯一入口，fail-closed）。
func resolveRepairCallerScope(ctx context.Context, db *gorm.DB) repairCallerScope {
	if ctx == nil {
		ctx = context.Background()
	}
	scope := repairCallerScope{
		Sub:          strings.TrimSpace(middleware.GetUserID(ctx)),
		OrgID:        strings.TrimSpace(middleware.GetOrgID(ctx)),
		TenantID:     strings.TrimSpace(middleware.GetTenantID(ctx)),
		RelationRole: normRoleCode(middleware.GetRole(ctx)),
		ContextKind:  repairContextNone,
	}
	scope.LocalUserID = resolveLocalUserIDForScope(ctx, db, scope.Sub)

	fnRoles := normalizeRepairRoleList(middleware.GetFunctionalRoles(ctx))
	roleUpper := strings.ToUpper(strings.TrimSpace(middleware.GetRole(ctx)))
	businessRole := middleware.GetBusinessRole(ctx)
	if roleUpper == "NAMESPACE_ADMIN" || roleUpper == "SYS_ADMIN" ||
		repairStringInList(fnRoles, "namespace_admin") || repairStringInList(fnRoles, "sys_admin") ||
		businessRole == middleware.BusinessRoleSystemAdmin || businessRole == middleware.BusinessRolePlatformStaff {
		scope.IsPlatformAdmin = true
		return scope
	}

	idb := db.WithContext(database.IdentityCtx(ctx))

	// 当前登录组织：先商户（org_id = oid），后网点（org_id = oid 或 id = oid 兼容历史夹具）。
	if scope.OrgID != "" {
		var merchants []models.Merchant
		if err := idb.Where("org_id = ?", scope.OrgID).Limit(2).Find(&merchants).Error; err == nil && len(merchants) > 0 {
			scope.ContextKind = repairContextMerchant
			scope.MerchantAnchors = merchantScopeIDs2247(db, merchants[0])
			if len(scope.MerchantAnchors) > 0 {
				var siteIDs []string
				if err := idb.Model(&models.Site{}).
					Where("tenant_id IN ? OR org_id IN ?", scope.MerchantAnchors, scope.MerchantAnchors).
					Pluck("id", &siteIDs).Error; err == nil {
					scope.MerchantSiteIDs = appendUniqueStrings(scope.MerchantSiteIDs, siteIDs...)
				}
			}
			roles := make([]string, 0, len(fnRoles)+2)
			for _, r := range fnRoles {
				if isMerchantFunctionalRole(r) {
					roles = appendUniqueStrings(roles, r)
				}
			}
			if isMerchantFunctionalRole(scope.RelationRole) {
				roles = appendUniqueStrings(roles, scope.RelationRole)
			}
			switch scope.RelationRole {
			case "owner", "admin":
				roles = appendUniqueStrings(roles, "merchant_admin")
			case "staff", "worker":
				if len(roles) == 0 {
					roles = appendUniqueStrings(roles, "merchant_staff")
				}
			}
			scope.Roles = roles
			if len(scope.Roles) == 0 {
				scope.ContextKind = repairContextNone
			}
			return scope
		}

		var site models.Site
		if err := idb.Where("org_id = ? OR id = ?", scope.OrgID, scope.OrgID).First(&site).Error; err == nil && site.ID != "" {
			scope.ContextKind = repairContextSite
			scope.SiteID = site.ID
			scope.SiteAnchors = resolveSiteMerchantAnchors(ctx, db, site)
			scope.MerchantAnchors = scope.SiteAnchors
			roles := make([]string, 0, len(fnRoles)+2)
			for _, r := range fnRoles {
				if isSiteFunctionalRole(r) {
					roles = appendUniqueStrings(roles, r)
				}
			}
			if isSiteFunctionalRole(scope.RelationRole) {
				roles = appendUniqueStrings(roles, scope.RelationRole)
			}
			switch scope.RelationRole {
			case "owner", "admin":
				roles = appendUniqueStrings(roles, "site_admin")
			case "staff", "worker":
				roles = appendUniqueStrings(roles, "site_member")
			}
			// 显式丢弃 repair_technician 与商户角色（site 上下文不继承维修师能力）。
			scope.Roles = roles
			if len(scope.Roles) == 0 {
				scope.ContextKind = repairContextNone
			}
			return scope
		}
	}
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

func (s repairCallerScope) isMerchantContext() bool {
	return s.ContextKind == repairContextMerchant && !s.IsPlatformAdmin
}

func (s repairCallerScope) isSiteContext() bool {
	return s.ContextKind == repairContextSite && !s.IsPlatformAdmin
}

func (s repairCallerScope) hasMerchantStaffCapability() bool {
	if !s.isMerchantContext() {
		return false
	}
	return repairAnyStringInList(s.Roles, "merchant_admin", "merchant_staff")
}

func (s repairCallerScope) hasTechnicianCapability() bool {
	return s.isMerchantContext() && repairStringInList(s.Roles, "repair_technician")
}

func (s repairCallerScope) hasSiteStaffCapability() bool {
	if !s.isSiteContext() {
		return false
	}
	return repairAnyStringInList(s.Roles, "site_admin", "site_member")
}

func (s repairCallerScope) hasCapability() bool {
	return len(s.workScopes()) > 0 || len(s.serviceScopes()) > 0
}

func (s repairCallerScope) isCombinedIdentity() bool {
	return s.hasMerchantStaffCapability() && s.hasTechnicianCapability()
}

func (s repairCallerScope) workScopes() []string {
	if s.isMerchantContext() {
		staff := s.hasMerchantStaffCapability()
		tech := s.hasTechnicianCapability()
		switch {
		case staff && tech:
			return []string{repairScopeAll, repairScopeMine, repairScopeUnassigned}
		case tech:
			return []string{repairScopeMine, repairScopeUnassigned}
		case staff:
			return []string{repairScopeAll, repairScopeUnassigned}
		}
		return []string{}
	}
	if s.hasSiteStaffCapability() {
		return []string{repairScopeAll, repairScopeMine}
	}
	return []string{}
}

func (s repairCallerScope) serviceScopes() []string {
	if !s.isMerchantContext() {
		return []string{}
	}
	staff := s.hasMerchantStaffCapability()
	tech := s.hasTechnicianCapability()
	switch {
	case staff && tech:
		return []string{repairScopeAll, repairScopeMine}
	case staff:
		return []string{repairScopeAll}
	case tech:
		return []string{repairScopeMine}
	}
	return []string{}
}

func (s repairCallerScope) defaultWorkScope() string {
	if len(s.workScopes()) == 0 {
		return ""
	}
	if s.isMerchantContext() && !s.hasMerchantStaffCapability() && s.hasTechnicianCapability() {
		return repairScopeMine
	}
	return repairScopeAll
}

func (s repairCallerScope) defaultServiceScope() string {
	if len(s.serviceScopes()) == 0 {
		return ""
	}
	if s.isMerchantContext() && !s.hasMerchantStaffCapability() && s.hasTechnicianCapability() {
		return repairScopeMine
	}
	return repairScopeAll
}

func (s repairCallerScope) tabs() []string {
	if s.isMerchantContext() && len(s.serviceScopes()) > 0 {
		return []string{"service", "warranty"}
	}
	if s.hasSiteStaffCapability() {
		return []string{"warranty"}
	}
	return []string{}
}

func (s repairCallerScope) defaultTab() string {
	tabs := s.tabs()
	if len(tabs) == 0 {
		return ""
	}
	return tabs[0]
}

func (s repairCallerScope) canClaim() bool {
	return s.hasTechnicianCapability()
}

func repairScopeEnumValid(raw string) bool {
	switch raw {
	case repairScopeAll, repairScopeMine, repairScopeUnassigned:
		return true
	}
	return false
}

// parseRepairScopeParam 解析/校验 scope：
//   - 空/缺省 → defaultScope
//   - 非枚举值 → 400 40002
//   - 合法枚举但不在 allowed → 403（work: 40300 / service: 40305）
func parseRepairScopeParam(raw string, allowed []string, defaultScope, kind, invalidMessage string) (string, int, int, string) {
	value := strings.TrimSpace(raw)
	if value == "" {
		return defaultScope, 0, 0, ""
	}
	if !repairScopeEnumValid(value) {
		if invalidMessage == "" {
			invalidMessage = "scope 仅支持 all、mine 或 unassigned"
		}
		return "", 400, 40002, invalidMessage
	}
	if !repairStringInList(allowed, value) {
		if kind == "service" {
			return "", 403, 40305, "当前账号无权执行此操作"
		}
		return "", 403, 40300, "当前账号无权查看该范围的维修工单"
	}
	return value, 0, 0, ""
}

// parseRepairPageSizeParam PC 列表接口 page_size 白名单（25/50，默认 25）。
func parseRepairPageSizeParam(raw string) (int, int, string) {
	value := strings.TrimSpace(raw)
	if value == "" {
		return 25, 0, ""
	}
	switch value {
	case "25":
		return 25, 0, ""
	case "50":
		return 50, 0, ""
	default:
		return 0, 400, "每页条数仅支持 25 或 50"
	}
}

func merchantRangeAllows(s repairCallerScope, req models.RepairRequest) bool {
	if len(s.MerchantAnchors) == 0 || req.TenantID == "" {
		return false
	}
	if !repairStringInList(s.MerchantAnchors, req.TenantID) {
		return false
	}
	if req.SiteID == "" {
		return true
	}
	return repairStringInList(s.MerchantSiteIDs, req.SiteID)
}

func applyMerchantRange(q *gorm.DB, s repairCallerScope) *gorm.DB {
	if len(s.MerchantAnchors) == 0 {
		return q.Where("1 = 0")
	}
	q = q.Where("tenant_id IN ?", s.MerchantAnchors)
	if len(s.MerchantSiteIDs) > 0 {
		return q.Where("(site_id IS NULL OR CAST(site_id AS TEXT) = '' OR site_id IN ?)", s.MerchantSiteIDs)
	}
	return q.Where("(site_id IS NULL OR CAST(site_id AS TEXT) = '')")
}

func repairIdentityIDSet(s repairCallerScope) []string {
	return scopeIdentityIDs(s)
}

// allowsWorkOrder 是工单列表 SQL 的单条同义判定（详情/鉴权复用）。
func (s repairCallerScope) allowsWorkOrder(req models.RepairRequest) bool {
	if !s.hasCapability() {
		return false
	}
	if req.Type == repairServiceTypeVal {
		return false
	}
	if s.isSiteContext() {
		if !s.hasSiteStaffCapability() {
			return false
		}
		if req.SiteID != s.SiteID || req.SiteID == "" {
			return false
		}
		return req.TenantID != "" && repairStringInList(s.SiteAnchors, req.TenantID)
	}
	if !s.isMerchantContext() {
		return false
	}
	if !merchantRangeAllows(s, req) {
		return false
	}
	if s.hasMerchantStaffCapability() {
		// staff/combined 的 all 覆盖本商户范围全部工单。
		return true
	}
	if !s.hasTechnicianCapability() {
		return false
	}
	ids := repairIdentityIDSet(s)
	worker := ""
	if req.WorkerID != nil {
		worker = strings.TrimSpace(*req.WorkerID)
	}
	terminal := req.Status == models.RepairReqStatusClosed || req.Status == models.RepairReqStatusCancelled
	own := worker != "" && repairStringInList(ids, worker)
	unassigned := worker == "" && !terminal
	return own || unassigned
}

func allowsServiceOrder(rr *models.RepairRequest, s repairCallerScope) bool {
	if rr == nil || !s.isMerchantContext() || !s.hasCapability() || rr.Type != repairServiceTypeVal {
		return false
	}
	if len(s.MerchantAnchors) == 0 || rr.TenantID == "" || !repairStringInList(s.MerchantAnchors, rr.TenantID) {
		return false
	}
	if s.hasMerchantStaffCapability() {
		return true
	}
	if !s.hasTechnicianCapability() || rr.TechnicianID == nil {
		return false
	}
	techID := strings.TrimSpace(*rr.TechnicianID)
	if techID == "" {
		return false
	}
	return repairStringInList(scopeIdentityIDs(s), techID)
}

// applyWorkOrderScope 为工单查询（调用方已限定 type <> 'service'）附加 scope 过滤。
func applyWorkOrderScope(q *gorm.DB, s repairCallerScope, scopeName string) *gorm.DB {
	if q == nil {
		return q
	}
	if !s.hasCapability() || !repairStringInList(s.workScopes(), scopeName) {
		return q.Where("1 = 0")
	}
	if s.isSiteContext() {
		if len(s.SiteAnchors) == 0 || s.SiteID == "" {
			return q.Where("1 = 0")
		}
		q = q.Where("site_id = ? AND tenant_id IN ?", s.SiteID, s.SiteAnchors)
		if scopeName == repairScopeMine {
			ids := repairIdentityIDSet(s)
			if len(ids) == 0 {
				return q.Where("1 = 0")
			}
			return q.Where("created_by IN ?", ids)
		}
		return q // all
	}
	if !s.isMerchantContext() {
		return q.Where("1 = 0")
	}
	switch scopeName {
	case repairScopeAll:
		if !s.hasMerchantStaffCapability() {
			return q.Where("1 = 0")
		}
		return applyMerchantRange(q, s)
	case repairScopeMine:
		if !s.hasTechnicianCapability() {
			return q.Where("1 = 0")
		}
		ids := repairIdentityIDSet(s)
		if len(ids) == 0 {
			return q.Where("1 = 0")
		}
		q = q.Where("worker_id IN ?", ids)
		return applyMerchantRange(q, s)
	case repairScopeUnassigned:
		if len(s.workScopes()) == 0 {
			return q.Where("1 = 0")
		}
		q = q.Where("(worker_id IS NULL OR CAST(worker_id AS TEXT) = '') AND status NOT IN ?",
			[]string{models.RepairReqStatusClosed, models.RepairReqStatusCancelled})
		return applyMerchantRange(q, s)
	default:
		return q.Where("1 = 0")
	}
}

// applyServiceOrderScope 为服务单查询（调用方已限定 type='service'）附加 scope 过滤。
func applyServiceOrderScope(q *gorm.DB, s repairCallerScope, scopeName string) *gorm.DB {
	if q == nil {
		return q
	}
	if !s.isMerchantContext() || !repairStringInList(s.serviceScopes(), scopeName) || len(s.MerchantAnchors) == 0 {
		return q.Where("1 = 0")
	}
	q = q.Where("tenant_id IN ?", s.MerchantAnchors)
	switch scopeName {
	case repairScopeAll:
		if !s.hasMerchantStaffCapability() {
			return q.Where("1 = 0")
		}
		return q
	case repairScopeMine:
		if !s.hasTechnicianCapability() {
			return q.Where("1 = 0")
		}
		ids := repairIdentityIDSet(s)
		if len(ids) == 0 {
			return q.Where("1 = 0")
		}
		return q.Where("CAST(technician_id AS TEXT) IN ?", ids)
	default:
		return q.Where("1 = 0")
	}
}

// repairAccessPayload 输出到 GET /api/site-members/me 的 data.repair_access。
func repairAccessPayload(scope repairCallerScope) map[string]interface{} {
	empty := func(v []string) []string {
		if v == nil {
			return []string{}
		}
		return v
	}
	payload := map[string]interface{}{
		"context":               repairContextNone,
		"roles":                 []string{},
		"tabs":                  []string{},
		"default_tab":           "",
		"work_scopes":           []string{},
		"default_work_scope":    "",
		"service_scopes":        []string{},
		"default_service_scope": "",
		"can_claim":             false,
	}
	if !scope.hasCapability() {
		return payload
	}
	payload["context"] = scope.ContextKind
	payload["roles"] = empty(scope.Roles)
	payload["tabs"] = empty(scope.tabs())
	payload["default_tab"] = scope.defaultTab()
	payload["work_scopes"] = empty(scope.workScopes())
	payload["default_work_scope"] = scope.defaultWorkScope()
	payload["service_scopes"] = empty(scope.serviceScopes())
	payload["default_service_scope"] = scope.defaultServiceScope()
	payload["can_claim"] = scope.canClaim()
	return payload
}
