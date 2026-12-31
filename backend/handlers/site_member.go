package handlers

import (
	"encoding/json"
	"github.com/google/uuid"
	"log"
	"net/http"
	"strings"
	"time"
	"tuneloop-backend/bindmsg"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
)

type SiteMemberHandler struct{}

func NewSiteMemberHandler() *SiteMemberHandler {
	return &SiteMemberHandler{}
}

// ListMembers GET /api/sites/:id/members - List site members
func (h *SiteMemberHandler) ListMembers(c *gin.Context) {
	siteID := c.Param("id")
	db := database.GetDB().WithContext(c.Request.Context())
	tenantID := middleware.GetTenantID(c.Request.Context())

	// Check site existence and permission
	if !hasSiteAccess(db, tenantID, siteID, c) {
		return
	}

	// Get members with user details
	var members []struct {
		UserID               string     `json:"user_id"`
		UserName             string     `json:"user_name"`
		PersonalName         string     `gorm:"column:personal_name" json:"-"`
		UserEmail            string     `json:"user_email"`
		Role                 string     `json:"role"`
		Roles                []string   `gorm:"serializer:json" json:"roles"` // #2034 多重角色
		CreatedAt            time.Time  `json:"created_at"`
		TransferStatus       string     `json:"transfer_status"`
		TransferRequestID    string     `json:"transfer_request_id"`
		TransferRejectReason string     `json:"transfer_reject_reason"`
		TransferRequestedAt  *time.Time `json:"transfer_requested_at"`
	}

	// #2165: 服务端分页 + total
	page := parseInt(c.DefaultQuery("page", "1"), 1)
	pageSize := clampPageSize(parseInt(c.DefaultQuery("page_size", "20"), 20), 20, maxPageSize)

	var total int64
	db.Table("site_members").
		Joins("JOIN users ON users.id = site_members.user_id").
		Where("site_members.site_id = ? AND site_members.tenant_id = ?", siteID, tenantID).
		Count(&total)

	db.Table("site_members").
		Select("site_members.user_id, users.name as personal_name, users.email as user_email, site_members.role, site_members.roles, site_members.created_at").
		Joins("JOIN users ON users.id = site_members.user_id").
		Where("site_members.site_id = ? AND site_members.tenant_id = ?", siteID, tenantID).
		Order("site_members.created_at DESC").
		Offset((page - 1) * pageSize).Limit(pageSize).
		Scan(&members)

	// #3302：工作场景展示名经唯一解析器（组织昵称 → 个人姓名）。
	memberIDs := make([]string, 0, len(members))
	for _, m := range members {
		memberIDs = append(memberIDs, m.UserID)
	}
	memberNames := loadTenantDisplayNamesByIDs(c.Request.Context(), db, tenantID, displayAudience(c.Request.Context()), memberIDs)
	for i := range members {
		members[i].UserName = memberNames[members[i].UserID]
		if members[i].UserName == "" {
			members[i].UserName = members[i].PersonalName
		}
	}

	// #3623：成员列表附带该用户在本网点最新一条转出申请状态（审批中/被拒/已通过）。
	if len(members) > 0 {
		userIDs := memberIDs
		var transferRows []models.SiteMemberTransferRequest
		db.WithContext(database.IdentityCtx(c.Request.Context())).
			Where("site_id = ? AND user_id IN ?", siteID, userIDs).
			Order("requested_at DESC, created_at DESC").Find(&transferRows)
		latest := make(map[string]models.SiteMemberTransferRequest, len(transferRows))
		for _, row := range transferRows {
			if _, exists := latest[row.UserID]; !exists {
				latest[row.UserID] = row
			}
		}
		for i := range members {
			if row, ok := latest[members[i].UserID]; ok {
				members[i].TransferStatus = row.Status
				members[i].TransferRequestID = row.ID
				members[i].TransferRejectReason = row.RejectReason
				t := row.RequestedAt
				members[i].TransferRequestedAt = &t
			}
		}
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"list":      members,
			"total":     total,
			"page":      page,
			"page_size": pageSize,
		},
	})
}

// AddMember POST /api/sites/:id/members - Add member to site
// AddMember POST /api/sites/:id/members - Add member to site
func (h *SiteMemberHandler) AddMember(c *gin.Context) {
	siteID := c.Param("id")
	db := database.GetDB().WithContext(c.Request.Context())
	tenantID := middleware.GetTenantID(c.Request.Context())

	// Check site access
	if !hasSiteAccess(db, tenantID, siteID, c) {
		return
	}

	var input addMemberInput
	if err := c.ShouldBindJSON(&input); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": bindmsg.Message(err),
		})
		return
	}

	// #3139 D5：先载入网点，闸门要用它的 tenant/org 装配锚点集合
	//（站点不存在时 404 优先于 409，与 hasSiteAccess 同口径）。
	var site models.Site
	if err := db.Where("id = ?", siteID).First(&site).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{
			"code":    40400,
			"message": "Site not found",
		})
		return
	}

	// #2428 D3：跨租户禁止 direct bind（在进入 core 前拦截，返回 40911）。
	// #3139 D2/D3：判定改用锚点集合（siteUserScopeAllowed 复用 #3136 的
	// merchantMemberScopeAllowed），单值比较会把自家人判成跨商户。
	checkIDs := make([]string, 0, len(input.UserIDs)+1)
	if input.UserID != "" {
		checkIDs = append(checkIDs, input.UserID)
	}
	for _, u := range input.UserIDs {
		if uid, ok := u["user_id"].(string); ok && uid != "" {
			checkIDs = append(checkIDs, uid)
		}
	}
	for _, uid := range checkIDs {
		var target models.User
		if err := db.Where("id = ? AND deleted_at IS NULL", uid).First(&target).Error; err == nil &&
			!siteUserScopeAllowed(db, site, target, tenantID) {
			c.JSON(http.StatusConflict, gin.H{
				"code":    40911,
				"message": "该用户属于其他商户，请发送加入邀请，由本人确认加入",
				"data":    gin.H{"need_invite": true},
			})
			return
		}
	}

	res, fail := addMembersCore(c, db, site, tenantID, siteID, input)
	if fail != nil {
		c.JSON(fail.Status, fail.Body)
		return
	}

	// #3139（与 #3136 D3 同口径）：全部失败不得伪装成成功；
	// 上游原文只进日志（#2887/#2729 口径），用户侧只给中文可行动文案。
	if len(res.DirectlyAdded) == 0 {
		if len(res.BindErrors) > 0 {
			log.Printf("[SiteAddMember] all bind failed site=%s tenant=%s errors=%d", siteID, tenantID, len(res.BindErrors))
			c.JSON(http.StatusBadGateway, gin.H{
				"code":    50000,
				"message": "添加成员失败：身份服务暂时不可用，请稍后重试",
			})
			return
		}
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40001,
			"message": "No valid users to add",
		})
		return
	}

	responseData := gin.H{
		"site_id":        siteID,
		"directly_added": res.DirectlyAdded,
	}
	if len(res.BindErrors) > 0 {
		responseData["bind_errors"] = res.BindErrors
	}
	if len(res.InitialPasswords) > 0 {
		responseData["initial_passwords"] = res.InitialPasswords
	}
	if len(res.RoleErrors) > 0 {
		responseData["role_errors"] = res.RoleErrors
	}
	// #2788 D4：pending 账号的角色分配顺延，与 role_errors（真实失败）区分。
	if len(res.DeferredRoles) > 0 {
		responseData["deferred_roles"] = res.DeferredRoles
	}

	c.JSON(http.StatusCreated, gin.H{
		"code": 20100,
		"data": responseData,
	})
}

// UpdateMemberRole PUT /api/sites/:id/members/:uid - Update member role
func (h *SiteMemberHandler) UpdateMemberRole(c *gin.Context) {
	siteID := c.Param("id")
	userID := c.Param("uid")
	db := database.GetDB().WithContext(c.Request.Context())
	tenantID := middleware.GetTenantID(c.Request.Context())

	// Check site access
	if !hasSiteAccess(db, tenantID, siteID, c) {
		return
	}

	var input struct {
		Role  string   `json:"role"`
		Roles []string `json:"roles"` // #2035 多角色（可选）
	}

	if err := c.ShouldBindJSON(&input); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": bindmsg.Message(err),
		})
		return
	}

	// #2035: 归一化角色集合（role 为主，roles 为全集）；去重，主角色置首
	seen := map[string]bool{}
	allRoles := make([]string, 0, len(input.Roles)+1)
	addRole := func(r string) {
		if n := normalizeRole(r); n != "" && !seen[n] {
			seen[n] = true
			allRoles = append(allRoles, n)
		}
	}
	if input.Role != "" {
		addRole(input.Role)
	}
	for _, r := range input.Roles {
		addRole(r)
	}
	if len(allRoles) == 0 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "role or roles is required"})
		return
	}
	primaryRole := allRoles[0]

	// #2849 D4/D7：网点域不得写入技师（主角色或 roles 集合任一形态）。
	// 在任何 IAM 调用之前拒绝：拒绝路径不得改本地行、不得调 IAM。
	if services.ContainsTechnicianRole(primaryRole, allRoles) {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": services.SiteScopeTechnicianMessage})
		return
	}

	// #3255 D2：目标侧 owner 守卫（owner ⊃ admin）。必须在任何 IAM 写调用之前：
	// 命中 → 403/40303 + 固定中文，0 次 IAM 写、0 次本地写。
	var site models.Site
	if err := db.Where("id = ? AND tenant_id = ?", siteID, tenantID).First(&site).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "Site not found"})
		return
	}
	if !guardSiteOwnerTarget(c, db, site, userID) {
		return
	}

	// Update IAM binding to match new role
	// #2461 D2：主角色同步失败 = fail-fast（502，本地不写）；模板分配失败 = role_errors 可见。
	// #2815 D3：pending（未激活）成员在 IAM 侧没有 active 关系 —— 角色写入必然 404。
	//   site_admin 分支以 bind 的 `queued` 判定；其余分支以 IAM status 判定；
	//   两者命中 → 顺延（deferred_roles + WARN），不写 IAM、不产生 role_errors。
	var roleErrors []gin.H
	var deferredRoles []gin.H
	if strings.TrimSpace(site.OrgID) != "" {
		iamClient := services.NewIAMClient()
		userToken := services.ExtractUserToken(c)
		var iamUser models.User
		if err := database.GetDB().Where("id = ?", userID).First(&iamUser).Error; err == nil && iamUser.IAMSub != "" {
			iamRole := toIAMRole(primaryRole)

			deferred := false
			// Update org role in IAM — 失败必须显式返回，禁止只 log 后继续写本地（主线：权限漂移）
			if primaryRole == "site_admin" {
				queued, bindErr := iamClient.BindUserToOrganizationWithTokenDetailed(userToken, iamUser.IAMSub, site.OrgID, iamRole, middleware.GetUserID(c.Request.Context()))
				if bindErr != nil {
					log.Printf("[UpdateMemberRole] BindUser failed for %s: %v", iamUser.IAMSub, bindErr)
					c.JSON(http.StatusBadGateway, gin.H{
						"code":    50000,
						"message": "Failed to sync member role to IAM: " + bindErr.Error(),
					})
					return
				}
				// #2815：bind 只入队 = pending 账号，关系未建立。
				deferred = queued
			} else if pendingActivationGuard(iamClient, iamUser.IAMSub) {
				// #2815：pending 账号无 active 关系，update-role 必 404 → 顺延。
				deferred = true
			} else if demoteErr := iamClient.UpdateUserRoleInOrgWithToken(userToken, site.OrgID, iamUser.IAMSub, iamRole); demoteErr != nil {
				log.Printf("[UpdateMemberRole] UpdateRole failed for %s: %v", iamUser.IAMSub, demoteErr)
				c.JSON(http.StatusBadGateway, gin.H{
					"code":    50000,
					"message": "Failed to sync member role to IAM: " + demoteErr.Error(),
				})
				return
			}

			if deferred {
				for _, rc := range allRoles {
					log.Printf("[UpdateMemberRole] WARN role assignment deferred: pending activation user=%s org=%s code=%s", iamUser.IAMSub, site.OrgID, rc)
					deferredRoles = append(deferredRoles, deferredRoleEntry(userID, rc))
				}
			} else {
				// #2035: 为集合中每个角色分配对应模板（IAM functional_roles 全集）
				// #2461 D2：模板/附加权限失败不阻断本地更新，但必须随响应可见（role_errors）。
				nsID := middleware.GetNamespaceID(c.Request.Context())
				if templates, err := iamClient.ListRoleTemplates(nsID); err == nil {
					for _, t := range templates {
						for _, rc := range allRoles {
							if t.Code == rc {
								if err := iamClient.AssignRoleTemplateToUserWithToken(userToken, iamUser.IAMSub, site.OrgID, t.Code); err != nil {
									log.Printf("[UpdateMemberRole] AssignRoleTemplate failed code=%s: %v", t.Code, err)
									roleErrors = append(roleErrors, gin.H{"code": t.Code, "error": "assign role template: " + err.Error()})
								}
								break
							}
						}
					}
				} else {
					log.Printf("[UpdateMemberRole] ListRoleTemplates failed: %v", err)
					roleErrors = append(roleErrors, gin.H{"error": "failed to list role templates: " + err.Error()})
				}
			}
		}
	}

	// Update member roles（#2035：role=主，roles=全集）
	// map 更新不经 serializer，需显式序列化为 jsonb（否则 pq 按 record 传参报 42804）
	rolesJSON, jsonErr := json.Marshal(allRoles)
	if jsonErr != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to encode roles"})
		return
	}
	result := db.Model(&models.SiteMember{}).
		Where("tenant_id = ? AND site_id = ? AND user_id = ?", tenantID, siteID, userID).
		Updates(map[string]interface{}{"role": primaryRole, "roles": gorm.Expr("?::jsonb", string(rolesJSON))})

	if result.Error != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "Failed to update member role: " + result.Error.Error(),
		})
		return
	}

	if result.RowsAffected == 0 {
		c.JSON(http.StatusNotFound, gin.H{
			"code":    40400,
			"message": "Member not found",
		})
		return
	}

	respData := gin.H{
		"site_id":  siteID,
		"user_id":  userID,
		"new_role": input.Role,
	}
	// #2461 D2：模板/附加权限同步失败不阻断，但必须可见（沿用 #2375 role_errors 契约）。
	if len(roleErrors) > 0 {
		respData["role_errors"] = roleErrors
	}
	// #2815 D3：pending 账号的角色分配顺延（形状与成员创建端点一致）。
	if len(deferredRoles) > 0 {
		respData["deferred_roles"] = deferredRoles
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": respData,
	})
}

// RemoveMember DELETE /api/sites/:id/members/:uid - Remove member from site
func (h *SiteMemberHandler) RemoveMember(c *gin.Context) {
	siteID := c.Param("id")
	userID := c.Param("uid")
	db := database.GetDB().WithContext(c.Request.Context())
	tenantID := middleware.GetTenantID(c.Request.Context())

	// Check site access
	if !hasSiteAccess(db, tenantID, siteID, c) {
		return
	}

	// #3255 D2：目标侧 owner 守卫（owner ⊃ admin）。排在 IAM 解绑之前：
	// 命中 → 403/40303 + 固定中文，0 次 IAM 写、0 次本地写。
	var site models.Site
	if err := db.Where("id = ? AND tenant_id = ?", siteID, tenantID).First(&site).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "Site not found"})
		return
	}
	if !guardSiteOwnerTarget(c, db, site, userID) {
		return
	}

	// #3623：网点管理员不得直接移除成员，必须走转出申请审批；零 IAM、零删除。
	if middleware.GetBusinessRole(c.Request.Context()) == middleware.BusinessRoleSiteAdmin {
		c.JSON(http.StatusForbidden, gin.H{"code": 40301, "message": "网点管理员不能直接移除成员，请提交转出申请"})
		return
	}

	// Protection: Cannot remove the last Manager
	// Removed per #633 — sites can have 0 admins

	if strings.TrimSpace(site.OrgID) != "" {
		iamClient := services.NewIAMClient()
		operatorID := middleware.GetUserID(c.Request.Context())
		memberToken := services.ExtractUserToken(c)
		// #2114：解绑传 IAM sub（而非本地 users.id）；失败显式返回（不静默吞错）
		iamSub := resolveIAMSub(db, userID)
		if err := iamClient.UnbindUserFromOrganizationWithToken(memberToken, iamSub, site.OrgID, operatorID); err != nil {
			log.Printf("[SiteMemberRemove] IAM unbind failed: %v", err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "解除成员失败，请稍后再试"})
			return
		}
	}

	result := db.Where("tenant_id = ? AND site_id = ? AND user_id = ?", tenantID, siteID, userID).
		Delete(&models.SiteMember{})

	if result.Error != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "Failed to remove member: " + result.Error.Error(),
		})
		return
	}

	if result.RowsAffected == 0 {
		c.JSON(http.StatusNotFound, gin.H{
			"code":    40400,
			"message": "Member not found",
		})
		return
	}

	// #2114 各级管各级：仅当该用户在本商户「无任何成员身份」（网点/商户/师傅）
	// 时才软删缓存 users 行，避免网点解绑误删仍有商户身份的用户的 users 行。
	if !hasLocalTenantMembership(db, tenantID, userID) {
		now := time.Now()
		if err := db.Model(&models.User{}).
			Where("id = ? AND tenant_id = ?", userID, tenantID).
			Update("deleted_at", now).Error; err != nil {
			log.Printf("[RemoveMember] Failed to soft-delete cached user %s: %v", userID, err)
		}
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "Member removed successfully",
	})
}

// Helper Functions

// siteUserScopeAllowed 是网点域跨租户闸门的锚点集合判定（#3139 D2/D3）。
//
// `users.tenant_id` 的写入锚有两类：商户 org（#2274 直属成员 / CreateSite 经理）
// 与平台租户（中转 addMembersCore 传 site.TenantID）。旧的单值比较
// （`target.TenantID != tenantID`）会把自家人判成跨商户。
//
// 判定实现复用 #3136 的 merchantMemberScopeAllowed（锚集合
// {JWT tenant, merchants.tenant_id, merchants.org_id}），本函数只负责装配网点侧锚点
// （sites.tenant_id 兜底）与零锚拦截，不写第二份等价谓词。
// 商户解析沿用唯一实现 merchantForSite：0 行/歧义（共享租户 ≥2 商户）不装配商户锚，
// 只保留 {JWT tenant, sites.tenant_id} → fail-closed（#2248/#2338 纪律）。
func siteUserScopeAllowed(db *gorm.DB, site models.Site, target models.User, tenantID string) bool {
	if strings.TrimSpace(target.TenantID) == "" {
		return false // 零/空锚恒拦截（不放宽）
	}
	if row, ok := merchantForSite(db, site.OrgID, site.TenantID); ok {
		var merchant models.Merchant
		if err := db.Where("id = ?", row.ID).First(&merchant).Error; err == nil &&
			merchantMemberScopeAllowed(target, merchant, tenantID) {
			return true
		}
	}
	return target.TenantID == tenantID || (site.TenantID != "" && target.TenantID == site.TenantID)
}

// hasSiteAccess checks if user has access to site
func hasSiteAccess(db *gorm.DB, tenantID, siteID string, c *gin.Context) bool {
	// #2402 D4：路径 id 非 UUID 时直接 400，禁止把原始值拼进 uuid 查询（SQLSTATE 22P02）。
	if _, err := uuid.Parse(siteID); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "site_id is invalid"})
		return false
	}
	var count int64
	result := db.Model(&models.Site{}).
		Where("id = ? AND tenant_id = ?", siteID, tenantID).
		Count(&count)

	if result.Error != nil || count == 0 {
		c.JSON(http.StatusNotFound, gin.H{
			"code":    40400,
			"message": "Site not found",
		})
		return false
	}
	return true
}

// isLastManager checks if user is the last Manager in site
func isLastManager(db *gorm.DB, tenantID, siteID, userID string) bool {
	var managerCount int64
	db.Model(&models.SiteMember{}).
		Where("tenant_id = ? AND site_id = ? AND role = ?", tenantID, siteID, "Manager").
		Count(&managerCount)

	if managerCount == 0 {
		return false
	}

	// Check if this user is a Manager
	var userRole string
	db.Model(&models.SiteMember{}).
		Select("role").
		Where("tenant_id = ? AND site_id = ? AND user_id = ?", tenantID, siteID, userID).
		Scan(&userRole)

	return userRole == "Manager" && managerCount == 1
}

// normalizeRole converts old role format ("Manager"/"Staff") to new format ("site_admin"/"site_member")
func normalizeRole(role string) string {
	switch role {
	case "Manager":
		return "site_admin"
	case "Staff":
		return "site_member"
	default:
		return role
	}
}
