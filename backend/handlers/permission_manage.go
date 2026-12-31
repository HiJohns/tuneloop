package handlers

import (
	"database/sql"
	"log"
	"net/http"
	"strings"

	"github.com/gin-gonic/gin"
	"github.com/lib/pq"
	"gorm.io/gorm"
	"tuneloop-backend/bindmsg"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
)

type PermissionManageHandler struct {
	db           *gorm.DB
	iamClient    *services.IAMClient
	permRegistry *services.PermissionRegistry
}

func NewPermissionManageHandler(db *gorm.DB, iamClient *services.IAMClient, permRegistry *services.PermissionRegistry) *PermissionManageHandler {
	return &PermissionManageHandler{db: db, iamClient: iamClient, permRegistry: permRegistry}
}

type MemberPermissionResp struct {
	UserID       string   `json:"user_id"`
	Name         string   `json:"name"`
	SiteID       string   `json:"site_id"`
	SiteName     string   `json:"site_name"`
	RoleCode     string   `json:"role_code"`
	RoleName     string   `json:"role_name"`
	CusPermCodes []string `json:"cus_perm_codes"`
}

// memberListFromSQL is the single FROM/JOIN clause shared by the member-list
// count and page queries (#3179 D4): the two statements used to carry a copy of
// the same join each, so fixing one left `total` drifting from `list`.
//
// The resolved user is the LOCAL users.id (#3179 D1/D2):
//   - every writer of site_members.user_id stores users.id (AddMember,
//     staff-invite accept, account merge);
//   - the sibling site_members → users joins in this package use users.id too;
//   - the API returns user_id as the path parameter of
//     PUT /admin/users/:id/permissions and /roles, which are local ids.
//
// A local-id match wins; the iam_sub subquery is only a fallback for historical
// rows that stored the IAM subject in user_id. Each site_members row resolves to
// exactly one user (users.iam_sub is unique), so a row whose user_id happens to
// equal another user's iam_sub is never duplicated (D2/D3).
const memberListFromSQL = `
		FROM site_members sm
		JOIN users u ON u.id = COALESCE(
			(SELECT x.id FROM users x WHERE x.id = sm.user_id),
			(SELECT x.id FROM users x WHERE x.iam_sub = sm.user_id::text)
		)
		JOIN sites s ON s.id = sm.site_id
		WHERE s.tenant_id = ?`

func (h *PermissionManageHandler) ListUsers(c *gin.Context) {
	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)
	if tenantID == "" {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "no tenant in context"})
		return
	}

	type MemberRow struct {
		UserID   string         `gorm:"column:user_id"`
		Name     string         `gorm:"column:name"`
		SiteID   string         `gorm:"column:site_id"`
		SiteName string         `gorm:"column:site_name"`
		Role     string         `gorm:"column:role"`
		Codes    sql.NullString `gorm:"column:cus_perm_codes"`
	}

	// #2161: 服务端分页 + 响应形态 {list,total}（原为裸数组）
	page := parseInt(c.DefaultQuery("page", "1"), 1)
	pageSize := clampPageSize(parseInt(c.DefaultQuery("page_size", "20"), 20), 20, maxPageSize)

	var total int64
	if err := h.db.Raw(`
		SELECT COUNT(*)`+memberListFromSQL, tenantID).Scan(&total).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to count users: " + err.Error()})
		return
	}

	var rows []MemberRow
	err := h.db.Raw(`
		SELECT u.id AS user_id, u.name, sm.site_id, s.name as site_name, sm.role, sm.cus_perm_codes`+
		memberListFromSQL+`
		ORDER BY s.name, u.name
		LIMIT ? OFFSET ?
	`, tenantID, pageSize, (page-1)*pageSize).Scan(&rows).Error
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to list users: " + err.Error()})
		return
	}

	// #3302 Bug 1：成员与权限列表是工作场景展示 —— Name 经唯一解析器解析组织昵称
	// （受众 staff；展示租户 = 本列表查询租户，每租户一次 LoadTenantNicknames）。
	// user_id 保持本地 users.id 不变（写接口路径参数依赖）。
	displayUsers := make([]models.User, 0, len(rows))
	tenantByUser := make(map[string]string, len(rows))
	for _, m := range rows {
		displayUsers = append(displayUsers, models.User{ID: m.UserID, Name: m.Name, TenantID: tenantID})
		tenantByUser[m.UserID] = tenantID
	}
	displayNames := loadDisplayNamesForRowTenants(ctx, h.db, tenantID, displayAudience(ctx), displayUsers, tenantByUser)

	result := make([]MemberPermissionResp, len(rows))
	for i, m := range rows {
		roleTpl, _ := services.GetRoleTemplate(m.Role)
		var codes []string
		if m.Codes.Valid {
			codes = parsePQArray(m.Codes.String)
		}
		name := strings.TrimSpace(displayNames[m.UserID])
		if name == "" {
			name = m.Name
		}
		result[i] = MemberPermissionResp{
			UserID:       m.UserID,
			Name:         name,
			SiteID:       m.SiteID,
			SiteName:     m.SiteName,
			RoleCode:     m.Role,
			RoleName:     roleTpl.Name,
			CusPermCodes: codes,
		}
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{"list": result, "total": total, "page": page, "page_size": pageSize},
	})
}

type setUserPermReq struct {
	CusPermCodes []string `json:"cus_perm_codes" binding:"required"`
}

func (h *PermissionManageHandler) SetUserPermissions(c *gin.Context) {
	userID := c.Param("id")
	tenantID := middleware.GetTenantID(c.Request.Context())
	orgID := middleware.GetOrgID(c.Request.Context())
	adminCusPerm := middleware.GetCusPerm(c.Request.Context())

	var req setUserPermReq
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}

	for _, code := range req.CusPermCodes {
		bit := h.permRegistry.GetCusPermBit(code)
		if bit < 0 {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40000, "message": "invalid permission code: " + code})
			return
		}
		if adminCusPerm&(1<<bit) == 0 {
			c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "cannot grant permission you don't have: " + code})
			return
		}
	}

	// #3178 D1：IAM 主体是 users.iam_sub（本地 users.id 只用于本地写入）。
	// 路径参数既可能是本地 users.id（新行），也可能是历史行里的 iam_sub；
	// resolveIAMSub 命中 users.id 即返回 iam_sub，未命中回退原值 → 两种形态都正确。
	iamUserID := resolveIAMSub(h.db, userID)

	// #3178 D2/D5：IAM 组织取**目标成员**的归属/登录组织，不用调用者 JWT 的 oid。
	// 唯一能调用本端点的 merchant_admin 的 oid 是商户根组织，而成员的登录组织是
	// 网点组织：写到调用者组织会 404，或落在 role=member 影子关系上静默无效。
	orgSrc := "admin"
	if target, matchedByIAMSub := h.permissionTargetUser(tenantID, userID); target.ID != "" {
		resolvedOrg, orgErr := effectiveOrgID(h.db, c.Request.Context(), &target)
		if orgErr == nil && resolvedOrg == "" && matchedByIAMSub {
			// 审计 Risk 1：历史形态的成员行以 iam_sub 为键
			// （site_members.user_id = iam_sub），effectiveOrgID 的 membership
			// 回退按 user.ID 查不到它；把路径参数（= iam_sub）一并当作成员键
			// 补一次派生，避免「有 membership 却报归属缺失」的假阴性。
			legacyTarget := target
			legacyTarget.ID = userID
			resolvedOrg, orgErr = effectiveOrgID(h.db, c.Request.Context(), &legacyTarget)
		}
		if orgErr != nil {
			log.Printf("[SetUserPermissions] ERROR: resolve org for user=%s: %v", userID, orgErr)
			// 文案沿用既有 50000 前缀（#2771：用户可见 message 不得新增纯 ASCII 文案）。
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to set permissions: " + orgErr.Error()})
			return
		}
		if resolvedOrg == "" {
			// #3178 D3：归属缺失不得退回调用者组织（影子关系上写成功但登录永不生效）。
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "账号归属缺失，请先补全成员关系"})
			return
		}
		orgID = resolvedOrg
		orgSrc = "target"
	}
	log.Printf("[SetUserPermissions] local=%s iam=%s org=%s org_src=%s", userID, iamUserID, orgID, orgSrc)

	cusPerm, cusPermExt := services.ComputeCusPermBitmapExt(req.CusPermCodes, h.permRegistry.GetCusPermBit)
	if err := h.iamClient.SetUserCustomerPermissions(orgID, iamUserID, cusPerm, cusPermExt); err != nil {
		log.Printf("[SetUserPermissions] SetUserCustomerPermissions failed: local=%s iam=%s org=%s err=%v", userID, iamUserID, orgID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to set permissions: " + err.Error()})
		return
	}

	if err := h.db.Exec("UPDATE site_members SET cus_perm_codes = ? FROM sites WHERE site_members.site_id = sites.id AND sites.tenant_id = ? AND site_members.user_id = ?", pq.Array(req.CusPermCodes), tenantID, userID).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to update local cache: " + err.Error()})
		return
	}

	c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "permissions updated, will take effect on next login"})
}

// permissionTargetUser 按路径参数取**调用者租户内**的目标成员行（#3178 D5）。
//
// 路径参数既可能是本地 users.id，也可能是历史数据里的 iam_sub（列表 join 按
// iam_sub 命中的那批）：两种形态都要能定位到目标行，才能派生该成员的归属组织。
//
// 必须先限定在调用者租户内（与 ListUsers / 本地 site_members 写入同一谓词：
// 该用户在本租户有 active membership + sites.tenant_id = 调用者）：h.db 是启动期
// 全局单例，tenantID 为空时自动租户作用域不会注入，未限定会命中**他租户**的
// users 行，并用它派生出的组织覆盖 IAM 写目标 —— IAM 服务令牌按 org 直写成功，
// 形成跨租户客户权限写，且本地写入被站点租户过滤而无痕迹。
// 不在本租户或未知 id 返回零值，调用方保持既有行为（组织仍取调用者 org，由 IAM 报错）。
//
// matchedByIAMSub 表示命中来自 iam_sub 反查（历史键形态）：调用方据此把 iam_sub
// 一并作为 membership 回退键（历史 site_members.user_id 存的是 iam_sub）。
func (h *PermissionManageHandler) permissionTargetUser(tenantID, userID string) (models.User, bool) {
	if tenantID == "" {
		return models.User{}, false
	}
	inCallerTenant := func(tx *gorm.DB) *gorm.DB {
		return tx.Where(`EXISTS (
			SELECT 1 FROM site_members sm
			JOIN sites s ON s.id = sm.site_id
			WHERE s.tenant_id = ?
			  AND (sm.user_id = users.id OR (users.iam_sub <> '' AND sm.user_id::text = users.iam_sub))
			  AND (sm.status = 'active' OR sm.status = '' OR sm.status IS NULL)
		)`, tenantID)
	}
	var target models.User
	if err := inCallerTenant(h.db.Where("id = ? AND deleted_at IS NULL", userID)).First(&target).Error; err == nil {
		return target, false
	}
	var byIAMSub models.User
	if err := inCallerTenant(h.db.Where("iam_sub = ? AND deleted_at IS NULL", userID)).First(&byIAMSub).Error; err == nil {
		return byIAMSub, true
	}
	return models.User{}, false
}

type setUserRoleReq struct {
	RoleCode string `json:"role_code" binding:"required"`
}

func (h *PermissionManageHandler) SetUserRole(c *gin.Context) {
	userID := c.Param("id")
	orgID := middleware.GetOrgID(c.Request.Context())
	log.Printf("[SetUserRole] Request: userID=%s orgID=%s", userID, orgID)

	// Override orgID with the target user's actual org from users table
	var targetUser models.User
	if err := h.db.Where("id = ? AND deleted_at IS NULL", userID).First(&targetUser).Error; err == nil && targetUser.OrgID != "" {
		orgID = targetUser.OrgID
		log.Printf("[SetUserRole] orgID overridden by users.OrgID: %s", orgID)
	}

	var req setUserRoleReq
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	log.Printf("[SetUserRole] request body: role_code=%s", req.RoleCode)

	// Look up IAMSub from local users table (IAM expects the IAM user ID, not local UUID)
	iamUserID := userID
	var iamUser models.User
	if err := h.db.Where("id = ? AND deleted_at IS NULL", userID).First(&iamUser).Error; err == nil && iamUser.IAMSub != "" {
		iamUserID = iamUser.IAMSub
		log.Printf("[SetUserRole] IAMSub found by users.id: iamUserID=%s", iamUserID)
	} else {
		// Fallback: the URL param "id" might be the IAMSub itself, try searching by iam_sub
		var userBySub models.User
		if err := h.db.Where("iam_sub = ? AND deleted_at IS NULL", userID).First(&userBySub).Error; err == nil {
			iamUserID = userBySub.IAMSub
			log.Printf("[SetUserRole] IAMSub found by users.iam_sub: iamUserID=%s", iamUserID)
		} else {
			// Fallback: look up via site_members → users join
			type userIDResult struct{ UserID string }
			var uidResult userIDResult
			if err := h.db.Table("site_members").
				Select("users.iam_sub").
				Joins("JOIN users ON users.id = site_members.user_id").
				Where("site_members.user_id = ? AND users.iam_sub IS NOT NULL AND users.iam_sub != ''", userID).
				First(&uidResult).Error; err == nil && uidResult.UserID != "" {
				iamUserID = uidResult.UserID
				log.Printf("[SetUserRole] IAMSub found via site_members join: iamUserID=%s", iamUserID)
			} else {
				log.Printf("[SetUserRole] WARNING: IAMSub not found for userID=%s, using local UUID", userID)
			}
		}
	}

	userToken := services.ExtractUserToken(c)
	log.Printf("[SetUserRole] Calling IAM: token_len=%d org=%s user=%s role=%s", len(userToken), orgID, iamUserID, toIAMRole(req.RoleCode))

	iamRole := toIAMRole(req.RoleCode)
	if len(userToken) == 0 {
		log.Printf("[SetUserRole] ERROR: empty user token")
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50002, "message": "user token not found"})
		return
	}

	// #2816 D2：pending（未激活）账号在 IAM 侧没有 active 关系 → update-role 必 404。
	// 命中门闩 → 顺延（不调 IAM、不再 500），本地缓存更新与响应文案保持不变。
	deferredRoles := make([]gin.H, 0)
	if pendingActivationGuard(h.iamClient, iamUserID) {
		log.Printf("[SetUserRole] WARN role assignment deferred: pending activation user=%s org=%s code=%s", iamUserID, orgID, req.RoleCode)
		deferredRoles = append(deferredRoles, deferredRoleEntry(userID, req.RoleCode))
	} else if err := h.iamClient.UpdateUserRoleInOrgWithToken(userToken, orgID, iamUserID, iamRole); err != nil {
		log.Printf("[SetUserRole] UpdateUserRoleInOrgWithToken failed: userID=%s iamUserID=%s orgID=%s role=%s err=%v", userID, iamUserID, orgID, iamRole, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to update role: " + err.Error()})
		return
	}

	tenantID := middleware.GetTenantID(c.Request.Context())
	// #2034: 同步多重角色列（此处设置单一角色 → 集合为单元素）
	if err := h.db.Exec("UPDATE site_members SET role = ?, roles = jsonb_build_array(?::text) FROM sites WHERE site_members.site_id = sites.id AND sites.tenant_id = ? AND site_members.user_id = ?", req.RoleCode, req.RoleCode, tenantID, userID).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to update local cache: " + err.Error()})
		return
	}

	resp := gin.H{"code": 20000, "message": "role updated, will take effect on next login"}
	if len(deferredRoles) > 0 {
		// #2816 D2：追加 data 字段（message 文案不变，避免影响既有前端提示）。
		resp["data"] = gin.H{
			"role_code":      req.RoleCode,
			"deferred_roles": deferredRoles,
		}
	}
	c.JSON(http.StatusOK, resp)
}

func parsePQArray(s string) []string {
	s = strings.Trim(s, "{}")
	if s == "" {
		return nil
	}
	parts := strings.Split(s, ",")
	for i := range parts {
		parts[i] = strings.TrimSpace(parts[i])
	}
	return parts
}

// toIAMRole maps a tuneloop role/role-template code to the IAM organization
// relation role. Thin wrapper over services.ToIAMRole so the mapping lives in one
// place (#2540 D1, #3257 D-4).
//
// #3257 D-4b：映射唯一实现是 `services.ToIAMRole`（未知码返回空串）；写侧校验
// 唯一实现是 `services.ResolveIAMRelationRole`（fail-closed，非 4 值规范角色即报错）。
// 本函数只做映射，不做兜底——调用点不得自造默认关系角色。
func toIAMRole(tuneloopCode string) string {
	return services.ToIAMRole(tuneloopCode)
}
