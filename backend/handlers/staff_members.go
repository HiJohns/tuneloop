package handlers

// #2386（#2384 前置）：全体成员聚合视图（只读）。
//
// 数据来源：merchant_members（直属/负责人）、site_members（网点，roles jsonb）、
// users.role；去重键 = user_id。权限：
//   - 商户管理员：直属 + 本商户全部网点；
//   - 网点管理员/员工：`scope=all` 自动降级为本人所在网点；
//   - 系统/平台管理员：只读（本接口无任何写动作）；
//   - 跨商户不可见。
//
// 本接口不改变既有 GET /api/users（ListStaff）行为（#2372/#2373 依赖）。

import (
	"encoding/json"
	"net/http"
	"strings"
	"time"

	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/gin-gonic/gin"
	"github.com/lib/pq"
)

type StaffMembersHandler struct{}

func NewStaffMembersHandler() *StaffMembersHandler { return &StaffMembersHandler{} }

type staffMemberSiteRef struct {
	ID    string   `json:"id"`
	Name  string   `json:"name"`
	Roles []string `json:"roles"`
}

type staffMemberRow struct {
	UserID       string               `json:"user_id"`
	Username     string               `json:"username"`
	Name         string               `json:"name"`
	DisplayName  string               `json:"display_name"`
	Phone        string               `json:"phone"`
	Email        string               `json:"email"`
	Status       string               `json:"status"`
	Role         string               `json:"role"`
	MerchantRole *string              `json:"merchant_role"`
	Identities   []string             `json:"identities"`
	Sites        []staffMemberSiteRef `json:"sites"`
	IsDirect     bool                 `json:"is_direct"`
	JoinedAt     time.Time            `json:"joined_at"`
	// #2391 D5：三个只读派生展示字段（无 DDL，全部来自既有 `users` 列）。
	HasIAM             bool   `json:"has_iam"`
	AttributionMissing bool   `json:"attribution_missing"`
	Position           string `json:"position"`
}

type staffMemberBaseRow struct {
	ID        string    `gorm:"column:id"`
	Username  string    `gorm:"column:username"`
	Name      string    `gorm:"column:name"`
	Phone     string    `gorm:"column:phone"`
	Email     string    `gorm:"column:email"`
	Status    string    `gorm:"column:status"`
	Role      string    `gorm:"column:role"`
	IAMSub    string    `gorm:"column:iam_sub"`
	TenantID  string    `gorm:"column:tenant_id"`
	OrgID     string    `gorm:"column:org_id"`
	Position  string    `gorm:"column:position"`
	CreatedAt time.Time `gorm:"column:created_at"`
}

type staffMemberDirectRow struct {
	UserID    string    `gorm:"column:user_id"`
	Role      string    `gorm:"column:role"`
	TenantID  string    `gorm:"column:tenant_id"`
	CreatedAt time.Time `gorm:"column:created_at"`
}

// #2391 D6.2：商户级维修师傅只建 `technician_profiles`（没有 `merchant_members` 行），
// 因此必须并入 membership 谓词，否则他们在 direct 与 all 两侧都不出现。
type staffMemberTechRow struct {
	UserID    string    `gorm:"column:user_id"`
	TenantID  string    `gorm:"column:tenant_id"`
	CreatedAt time.Time `gorm:"column:created_at"`
}

type staffMemberSiteRow struct {
	UserID    string    `gorm:"column:user_id"`
	SiteID    string    `gorm:"column:site_id"`
	SiteName  string    `gorm:"column:site_name"`
	Role      string    `gorm:"column:role"`
	Roles     string    `gorm:"column:roles"`
	TenantID  string    `gorm:"column:tenant_id"`
	CreatedAt time.Time `gorm:"column:created_at"`
}

func identityRoles(filter string) []string {
	switch filter {
	case "admin":
		return []string{"site_admin", "merchant_admin", "admin", "ADMIN"}
	case "staff":
		return []string{"site_member", "merchant_staff", "staff", "STAFF", "WORKER"}
	case "technician":
		return []string{"repair_technician"}
	default:
		return nil
	}
}

// List handles GET /api/staff/members (read-only aggregate view).
func (h *StaffMembersHandler) List(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	role := middleware.GetBusinessRole(ctx)
	tid := middleware.GetTenantID(ctx)
	oid := middleware.GetOrgID(ctx)
	callerID := middleware.GetUserID(ctx)

	// #2386 F1：Issue 契约默认 direct（只列本商户直属）。
	scope := c.DefaultQuery("scope", "direct")
	if scope != "all" && scope != "direct" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "scope must be all|direct"})
		return
	}
	identity := c.Query("identity")
	if identity != "" && len(identityRoles(identity)) == 0 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "identity must be admin|staff|technician"})
		return
	}
	page := parseInt(c.DefaultQuery("page", "1"), 1)
	pageSize := clampPageSize(parseInt(c.DefaultQuery("page_size", "20"), 20), 20, maxPageSize)

	// 权限范围
	var anchors []string
	var scopedSiteIDs []string
	switch role {
	case middleware.BusinessRoleMerchantAdmin:
		anchor := tid
		if anchor == "" {
			anchor = oid
		}
		anchors = append(anchors, anchor)
		if m, ok := resolveOperatorMerchant2247(merchantConfigDB(ctx), oid, tid); ok && m.OrgID != "" && m.OrgID != anchor {
			anchors = append(anchors, m.OrgID)
		}
	case middleware.BusinessRoleSiteAdmin, middleware.BusinessRoleSiteMember:
		if callerID == "" {
			c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "no caller identity"})
			return
		}
		// #3685：JWT sub 是 IAM 主体，site_members.user_id 存本地 users.id；
		// 复用统一 helper 先按 users.iam_sub 解析，再回退 users.id。
		localUserID := resolveLocalUserIDForScope(ctx, db, callerID)
		if localUserID == "" {
			c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "你不在任何网点中"})
			return
		}
		db.Table("site_members").Where("user_id = ?", localUserID).Pluck("site_id", &scopedSiteIDs)
		if len(scopedSiteIDs) == 0 {
			c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "你不在任何网点中"})
			return
		}
	case middleware.BusinessRoleSystemAdmin, middleware.BusinessRolePlatformStaff:
		// 只读、全量可见（A2：跨商户明细需显式 merchant_id，本期不做筛选）
	default:
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "仅管理端可查看成员视图"})
		return
	}

	// #2386 F4 + #2391 D6.1：直属 JOIN 必须按邀请商户锚定 tenant，避免「B 商户直属」混入 A 的 direct；
	// 且 `merchant_members.role` 只认 `services.DirectMerchantRoles()`（#2747 唯一判定）——`member` /
	// `site_member` / `site_admin` 影子行不算直属（fail-closed，不升权）。
	directRoles := services.DirectMerchantRoles()
	mmJoin := "LEFT JOIN merchant_members mm ON mm.user_id = users.id AND LOWER(mm.role) IN ?"
	joinArgs := []interface{}{directRoles}
	if len(anchors) > 0 {
		mmJoin += " AND mm.tenant_id IN ?"
		joinArgs = append(joinArgs, anchors)
	}
	// #2391 D6.2：维修师档案并入 membership 谓词（与 `/admin/personnel` 同口径：只列启用档案）。
	tpJoin := "LEFT JOIN technician_profiles tp ON tp.user_id = users.id AND tp.status = 'active'"
	tpArgs := []interface{}{}
	if len(anchors) > 0 {
		tpJoin += " AND tp.tenant_id IN ?"
		tpArgs = append(tpArgs, anchors)
	}
	q := db.Table("users").
		Joins(mmJoin, joinArgs...).
		Joins("LEFT JOIN site_members sm ON sm.user_id = users.id").
		Joins(tpJoin, tpArgs...)
	switch role {
	case middleware.BusinessRoleMerchantAdmin:
		// #2391 D6.2：师傅只有 technician_profiles，必须让 `tp` 也参与商户范围判定，
		// 否则 `mm`/`sm` 皆空的商户级师傅会被范围 WHERE 提前排除。
		q = q.Where("(mm.tenant_id IN ? OR sm.tenant_id IN ? OR tp.tenant_id IN ?)", anchors, anchors, anchors)
	case middleware.BusinessRoleSiteAdmin, middleware.BusinessRoleSiteMember:
		q = q.Where("sm.site_id IN ?", scopedSiteIDs)
	}
	if scope == "direct" {
		// 真直属 ∪ 商户级师傅
		q = q.Where("(mm.user_id IS NOT NULL OR tp.user_id IS NOT NULL)")
	} else {
		// 真直属 ∪ 网点 ∪ 商户级师傅
		q = q.Where("(mm.user_id IS NOT NULL OR sm.user_id IS NOT NULL OR tp.user_id IS NOT NULL)")
	}
	// #2391 D6.3：与 `/admin/personnel` 同口径的可见性过滤——停用/废止/已删账号不得出现
	// （`models.User.DeletedAt` 是普通 `*time.Time`，GORM 软删不生效，必须显式过滤）。
	q = q.Where("users.deleted_at IS NULL").
		Where("users.status IN ?", visibleUserStatuses)
	if siteID := strings.TrimSpace(c.Query("site_id")); siteID != "" {
		q = q.Where("sm.site_id = ?", siteID)
	}
	if status := strings.TrimSpace(c.Query("status")); status != "" {
		q = q.Where("users.status = ?", status)
	}
	if kw := strings.TrimSpace(c.Query("keyword")); kw != "" {
		like := "%" + kw + "%"
		q = q.Where("(users.username ILIKE ? OR users.name ILIKE ? OR users.email ILIKE ? OR users.phone ILIKE ?)", like, like, like, like)
	}
	if roles := identityRoles(identity); len(roles) > 0 {
		// #2386 F3：site_members.roles 是 jsonb 多角色，必须参与筛选（与 identities 展示一致）。
		// 用 jsonb_exists_any（?| 的函数形式）避免 GORM 把操作符里的 ? 当成占位符。
		// #2391 D6.2：`identity=technician` 还要认「仅档案」的商户级师傅。
		if identity == "technician" {
			q = q.Where("(mm.role IN ? OR sm.role IN ? OR users.role IN ? OR jsonb_exists_any(sm.roles, ?::text[]) OR tp.user_id IS NOT NULL)",
				roles, roles, roles, pq.Array(roles))
		} else {
			q = q.Where("(mm.role IN ? OR sm.role IN ? OR users.role IN ? OR jsonb_exists_any(sm.roles, ?::text[]))",
				roles, roles, roles, pq.Array(roles))
		}
	}

	var total int64
	if err := q.Distinct("users.id").Count(&total).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to count members"})
		return
	}

	var base []staffMemberBaseRow
	if err := q.Distinct().
		Select("users.id, users.username, users.name, users.phone, users.email, users.status, users.role, users.created_at, users.iam_sub, users.tenant_id, users.org_id, users.position").
		Order("users.created_at DESC").
		Offset((page - 1) * pageSize).Limit(pageSize).
		Scan(&base).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to list members"})
		return
	}
	ids := make([]string, 0, len(base))
	for _, u := range base {
		ids = append(ids, u.ID)
	}
	if len(ids) == 0 {
		c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "success", "data": gin.H{"list": []staffMemberRow{}, "total": total, "page": page, "page_size": pageSize}})
		return
	}

	// 批量取关系（三条查询 + JOIN 站点，无逐用户查询）
	var directs []staffMemberDirectRow
	dq := db.Table("merchant_members").
		Select("user_id, role, tenant_id, created_at").
		Where("user_id IN ?", ids).
		Where("LOWER(role) IN ?", directRoles) // #2391 D6.1：影子角色不得标成「直属」
	if len(anchors) > 0 {
		dq = dq.Where("tenant_id IN ?", anchors)
	}
	if err := dq.Scan(&directs).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to load direct memberships"})
		return
	}

	// #2391 D6.2：商户级师傅（只有 technician_profiles，没有 merchant_members 行）。
	var techs []staffMemberTechRow
	tq := db.Table("technician_profiles").
		Select("user_id, tenant_id, created_at").
		Where("user_id IN ?", ids).
		Where("status = ?", "active")
	if len(anchors) > 0 {
		tq = tq.Where("tenant_id IN ?", anchors)
	}
	if err := tq.Scan(&techs).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "加载维修师档案失败"})
		return
	}

	var siteRows []staffMemberSiteRow
	sq := db.Table("site_members sm").
		Select("sm.user_id, sm.site_id, sm.role, sm.roles, sm.tenant_id, sm.created_at, s.name AS site_name").
		Joins("JOIN sites s ON s.id = sm.site_id").
		Where("sm.user_id IN ?", ids)
	if len(anchors) > 0 {
		sq = sq.Where("sm.tenant_id IN ?", anchors)
	}
	if len(scopedSiteIDs) > 0 {
		sq = sq.Where("sm.site_id IN ?", scopedSiteIDs)
	}
	if siteID := strings.TrimSpace(c.Query("site_id")); siteID != "" {
		sq = sq.Where("sm.site_id = ?", siteID)
	}
	if err := sq.Scan(&siteRows).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to load site memberships"})
		return
	}

	directByUser := map[string]staffMemberDirectRow{}
	for _, d := range directs {
		directByUser[d.UserID] = d
	}
	techByUser := map[string]staffMemberTechRow{}
	for _, tp := range techs {
		techByUser[tp.UserID] = tp
	}
	sitesByUser := map[string][]staffMemberSiteRow{}
	for _, s := range siteRows {
		sitesByUser[s.UserID] = append(sitesByUser[s.UserID], s)
	}

	// #3778：按行组装目标租户，交给共享 helper 批量解析工作场合展示名。
	requestTenant := tid
	if isNilAttribution(requestTenant) {
		requestTenant = oid
	}
	tenantForUser := make(map[string]string, len(base))
	usersFromBase := make([]models.User, 0, len(base))
	for _, u := range base {
		usersFromBase = append(usersFromBase, models.User{
			ID:       u.ID,
			Username: u.Username,
			Name:     u.Name,
		})
		var membershipTenant string
		if d, ok := directByUser[u.ID]; ok && !isNilAttribution(d.TenantID) {
			membershipTenant = strings.TrimSpace(d.TenantID)
		} else if s := sitesByUser[u.ID]; len(s) > 0 && !isNilAttribution(s[0].TenantID) {
			membershipTenant = strings.TrimSpace(s[0].TenantID)
		} else if tp, ok := techByUser[u.ID]; ok && !isNilAttribution(tp.TenantID) {
			membershipTenant = strings.TrimSpace(tp.TenantID)
		}
		switch role {
		case middleware.BusinessRoleMerchantAdmin, middleware.BusinessRoleSiteAdmin, middleware.BusinessRoleSiteMember:
			// 商户/网点角色：统一请求租户，不采信其它租户的 users.tenant_id（防跨商户串号）。
			t := requestTenant
			if isNilAttribution(t) {
				t = membershipTenant
			}
			tenantForUser[u.ID] = t
		case middleware.BusinessRoleSystemAdmin, middleware.BusinessRolePlatformStaff:
			// 平台/系统管理员：按行目标租户 users.tenant_id → membership；缺失回退请求租户。
			t := ""
			if !isNilAttribution(u.TenantID) {
				t = strings.TrimSpace(u.TenantID)
			}
			if t == "" {
				t = membershipTenant
			}
			tenantForUser[u.ID] = t
		default:
			tenantForUser[u.ID] = ""
		}
	}
	displayNames := staffDisplayNameMap(db, tenantForUser, requestTenant, usersFromBase)

	list := make([]staffMemberRow, 0, len(base))
	for _, u := range base {
		row := staffMemberRow{
			UserID: u.ID, Username: u.Username, Name: u.Name, DisplayName: displayNames[u.ID], Phone: u.Phone,
			Email: u.Email, Status: u.Status, Role: u.Role, JoinedAt: u.CreatedAt,
			// #2391 D5：三个只读派生字段。
			HasIAM:             strings.TrimSpace(u.IAMSub) != "",
			AttributionMissing: isNilAttribution(u.TenantID) || isNilAttribution(u.OrgID),
			Position:           u.Position,
		}
		seenIdentity := map[string]bool{}
		addIdentity := func(v string) {
			v = strings.TrimSpace(v)
			if v == "" || seenIdentity[v] {
				return
			}
			seenIdentity[v] = true
			row.Identities = append(row.Identities, v)
		}
		if d, ok := directByUser[u.ID]; ok {
			row.IsDirect = true
			role := d.Role
			row.MerchantRole = &role
			addIdentity(d.Role)
			if !d.CreatedAt.IsZero() && d.CreatedAt.Before(row.JoinedAt) {
				row.JoinedAt = d.CreatedAt
			}
		}
		// #2391 D6.2：只有档案的商户级师傅按「直属 + 维修师傅」展示（与 `/admin/personnel` 一致）。
		if tp, ok := techByUser[u.ID]; ok {
			row.IsDirect = true
			if row.MerchantRole == nil {
				role := services.RoleRepairTechnician
				row.MerchantRole = &role
			}
			addIdentity(services.RoleRepairTechnician)
			if !tp.CreatedAt.IsZero() && tp.CreatedAt.Before(row.JoinedAt) {
				row.JoinedAt = tp.CreatedAt
			}
		}
		siteSeen := map[string]int{}
		for _, s := range sitesByUser[u.ID] {
			roles := parseSiteMemberRoles(s.Roles)
			if len(roles) == 0 && s.Role != "" {
				roles = []string{s.Role}
			}
			for _, r := range roles {
				addIdentity(r)
			}
			if idx, ok := siteSeen[s.SiteID]; ok {
				row.Sites[idx].Roles = mergeStrings(row.Sites[idx].Roles, roles)
			} else {
				siteSeen[s.SiteID] = len(row.Sites)
				row.Sites = append(row.Sites, staffMemberSiteRef{ID: s.SiteID, Name: s.SiteName, Roles: roles})
			}
			if !s.CreatedAt.IsZero() && s.CreatedAt.Before(row.JoinedAt) {
				row.JoinedAt = s.CreatedAt
			}
		}
		addIdentity(u.Role)
		list = append(list, row)
	}

	c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "success", "data": gin.H{
		"list": list, "total": total, "page": page, "page_size": pageSize,
	}})
}

func parseSiteMemberRoles(raw string) []string {
	if strings.TrimSpace(raw) == "" {
		return nil
	}
	var roles []string
	if err := json.Unmarshal([]byte(raw), &roles); err != nil {
		return nil
	}
	return roles
}

func mergeStrings(base, extra []string) []string {
	seen := map[string]bool{}
	out := make([]string, 0, len(base)+len(extra))
	for _, v := range append(append([]string{}, base...), extra...) {
		if v == "" || seen[v] {
			continue
		}
		seen[v] = true
		out = append(out, v)
	}
	return out
}
