package handlers

import (
	"context"
	"crypto/rand"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"math/big"
	mrand "math/rand"
	"net/http"
	"net/url"
	"os"
	"regexp"
	"strconv"
	"strings"
	"time"
	"tuneloop-backend/bindmsg"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"
	"unicode"
	"unicode/utf8"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"gorm.io/gorm"
)

// UserStaffHandler handles staff/user management
type UserStaffHandler struct{}

// ListStaff returns staff list with pagination and search
// GET /api/staff
func (h *UserStaffHandler) ListStaff(c *gin.Context) {
	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)

	db := database.GetDB().WithContext(ctx)

	// Pagination parameters
	page := 1
	pageSize := 20
	if p, err := strconv.Atoi(c.DefaultQuery("page", "1")); err == nil && p > 0 {
		page = p
	}
	if ps, err := strconv.Atoi(c.DefaultQuery("page_size", "20")); err == nil && ps > 0 {
		pageSize = ps
	}
	pageSize = clampPageSize(pageSize, 20, maxPageSize)
	offset := (page - 1) * pageSize

	// Build query
	query := db.Where("tenant_id = ? AND deleted_at IS NULL", tenantID)
	// #2567 D3：合并后废止（obsolete）的账户不得出现在成员列表。
	query = query.Where("status IN ?", visibleUserStatuses)

	if scopedDB, err := middleware.ApplyOrgScope(query, ctx); err == nil {
		query = scopedDB
	}

	// Optional filters
	if name := c.Query("name"); name != "" {
		query = query.Where("name ILIKE ?", "%"+name+"%")
	}
	if phone := c.Query("phone"); phone != "" {
		query = query.Where("phone = ?", phone)
	}
	if email := c.Query("email"); email != "" {
		query = query.Where("email = ?", email)
	}
	if siteID := c.Query("site_id"); siteID != "" {
		query = query.Where("site_id = ?", siteID)
	}

	var users []models.User
	var total int64

	// Count total
	if err := query.Model(&models.User{}).Count(&total).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to count users: " + err.Error()})
		return
	}

	// Query users with pagination
	if err := query.Offset(offset).Limit(pageSize).Order("created_at DESC").Find(&users).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to query users: " + err.Error()})
		return
	}

	// Load site info + role from site_members (canonical user-site relationship)
	type userSiteInfo struct {
		UserID    string
		SiteID    string
		SiteName  string
		Role      string
		SiteNames []string `gorm:"-"`
	}
	userSiteMap := make(map[string]userSiteInfo)
	if len(users) > 0 {
		var userIDs []string
		for _, u := range users {
			userIDs = append(userIDs, u.ID)
		}
		var memberSites []userSiteInfo
		db.Table("site_members").
			Select("site_members.user_id, site_members.site_id, sites.name as site_name, site_members.role").
			Joins("JOIN sites ON sites.id = site_members.site_id").
			Where("site_members.user_id IN ? AND sites.status = ?", userIDs, "active").
			Order("sites.created_at ASC").
			Find(&memberSites)
		for _, ms := range memberSites {
			if info, exists := userSiteMap[ms.UserID]; !exists {
				ms.SiteNames = []string{ms.SiteName}
				userSiteMap[ms.UserID] = ms
			} else {
				info.SiteNames = append(info.SiteNames, ms.SiteName)
				userSiteMap[ms.UserID] = info
			}
		}
	}

	// #2375：直属成员角色（merchant_members），作为 site_members 之后的第二优先级。
	merchantRoleByUser := map[string]string{}
	if len(users) > 0 {
		var mmRows []struct {
			UserID string
			Role   string
		}
		mmUserIDs := make([]string, 0, len(users))
		for _, u := range users {
			mmUserIDs = append(mmUserIDs, u.ID)
		}
		db.Table("merchant_members").
			Select("user_id, role").
			Where("user_id IN ? AND tenant_id = ?", mmUserIDs, tenantID).
			Scan(&mmRows)
		for _, r := range mmRows {
			merchantRoleByUser[r.UserID] = r.Role
		}
	}

	// #3778：工作场合展示名（组织昵称 → 个人姓名 → 用户名），只读字段；
	// name 保持 users.name 个人姓名。
	displayNames := staffDisplayNameMap(db, nil, tenantID, users)

	var result []gin.H
	for _, user := range users {
		item := gin.H{
			"id":           user.ID,
			"name":         user.Name,
			"display_name": displayNames[user.ID],
			"phone":        user.Phone,
			"email":        user.Email,
			"position":     user.Position,
			"role":         user.Role, // fallback if no site_member record
			"status":       user.Status,
			"iam_sub":      user.IAMSub,
			"org_id":       user.OrgID,
			"created_at":   user.CreatedAt,
			"updated_at":   user.UpdatedAt,
		}
		mmRole := merchantRoleByUser[user.ID]
		if usi, ok := userSiteMap[user.ID]; ok {
			item["site_id"] = usi.SiteID
			item["site_name"] = usi.SiteName
			item["site_names"] = usi.SiteNames
			item["role"] = usi.Role
		} else if mmRole != "" {
			// #2375：直属成员（无网点）→ merchant_members.role；否则保持 users.role。
			item["role"] = mmRole
		}
		result = append(result, item)
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "success",
		"data": gin.H{
			"list":      result,
			"total":     total,
			"page":      page,
			"page_size": pageSize,
		},
	})
}

// CreateUser creates a new user with uniqueness validation
// POST /api/users
func (h *UserStaffHandler) CreateUser(c *gin.Context) {
	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)

	// #2934：网点管理员不得直接建号（O-06「邀请一律由商户管理员发出」）。
	// 必须在 ShouldBindJSON / 任何 IAM 调用之前拦截：越界请求不得在 IAM 留下账号。
	if siteAdminDirectCreateDenied(ctx) {
		respondSiteAdminDirectCreateDenied(c)
		return
	}

	var req struct {
		// #2366 D3：后台创建只有 username 必填；phone/email 可选。
		Username            string    `json:"username" binding:"required"`
		Name                string    `json:"name" binding:"required"`
		Phone               string    `json:"phone"`
		Email               string    `json:"email"`
		Position            string    `json:"position"`
		SiteID              uuid.UUID `json:"site_id"`
		Role                string    `json:"role"`
		Password            string    `json:"password"`
		AutoGenerate        bool      `json:"auto_generate"`
		ForcePasswordChange bool      `json:"force_password_change"`
		// #2068: 用户类型与师傅简介。user_type 缺省 site_staff（保持既有行为）；
		// repair_technician → 直属商户（建师傅档案）；merchant_direct → 商户直属员工。
		UserType string `json:"user_type"`
		Bio      string `json:"bio"`
	}

	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err, bindmsg.ScopePerson)})
		return
	}
	// #2366 D3：username 为唯一必填登录标识；全空白视为缺失（前端已 trim，后端兜底）。
	req.Username = strings.TrimSpace(req.Username)
	req.Phone = strings.TrimSpace(req.Phone)
	req.Email = strings.TrimSpace(req.Email)
	if req.Username == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "username is required"})
		return
	}

	// #2068: 用户类型（缺省 site_staff 保持既有行为）
	userType := req.UserType
	if userType == "" {
		userType = "site_staff"
	}
	switch userType {
	case "site_staff", "repair_technician", "merchant_direct":
	default:
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "invalid user_type, must be one of: site_staff, repair_technician, merchant_direct"})
		return
	}

	// Check uniqueness constraints (phone OR email OR username)
	db := database.GetDB().WithContext(ctx)

	// #2247：平台/系统管理员禁止创建商户员工/维修师（仅可创建商户管理员，#1718）；
	// 商户/网点管理员按其商户 org 锚定。
	iamClientEarly := services.NewIAMClient()
	opOrgID := middleware.GetOrgID(ctx)
	if isPlatformOrg2247(iamClientEarly, opOrgID) {
		c.JSON(http.StatusForbidden, gin.H{"code": 40310, "message": "平台管理员仅可创建商户管理员，不能直接创建商户员工/维修师"})
		return
	}
	// #2367（父 #2364 A）：商户归属解析必须用 IdentityCtx 句柄——merchants.tenant_id 是
	// 命名空间 org，JWT tid 是商户 org；自动 tenant scope 会给 org 分支追加恒假的
	// `tenant_id = <JWT tid>`，导致 merchant_direct 落库守卫 500。仅本次解析放宽，其它查询
	// 保持自动 scope（D1）。
	merchant, hasMerchant := resolveOperatorMerchant2247(merchantConfigDB(ctx), opOrgID, tenantID)
	merchantOrg := tenantID
	if hasMerchant && merchant.OrgID != "" {
		merchantOrg = merchant.OrgID
	} else {
		log.Printf("[CreateUser] #2247: cannot resolve merchant for org=%s tenant=%s (fallback to tenant)", opOrgID, tenantID)
	}
	var conflicts []gin.H

	// Check username（#2366 D3：username 恒查）
	{
		var existingUser models.User
		if err := db.Where("tenant_id = ? AND username = ? AND deleted_at IS NULL", tenantID, req.Username).First(&existingUser).Error; err == nil {
			conflicts = append(conflicts, gin.H{
				"id":       existingUser.ID,
				"name":     existingUser.Name,
				"phone":    existingUser.Phone,
				"email":    existingUser.Email,
				"username": existingUser.Username,
			})
		}
	}

	// Check phone
	if req.Phone != "" {
		var existingUser models.User
		if err := db.Where("tenant_id = ? AND phone = ? AND deleted_at IS NULL", tenantID, req.Phone).First(&existingUser).Error; err == nil {
			conflicts = append(conflicts, gin.H{
				"id":    existingUser.ID,
				"name":  existingUser.Name,
				"phone": existingUser.Phone,
				"email": existingUser.Email,
			})
		}
	}

	// Check email if provided
	if req.Email != "" {
		var existingUser models.User
		if err := db.Where("tenant_id = ? AND email = ? AND deleted_at IS NULL", tenantID, req.Email).First(&existingUser).Error; err == nil {
			conflicts = append(conflicts, gin.H{
				"id":    existingUser.ID,
				"name":  existingUser.Name,
				"phone": existingUser.Phone,
				"email": existingUser.Email,
			})
		}
	}

	// Return conflicts if any
	if len(conflicts) > 0 {
		c.JSON(http.StatusConflict, gin.H{
			"code":    40900,
			"message": "该手机号/邮箱/用户名已在本平台注册，不能由管理员直接添加；请让本人登录后自助加入（作为员工加入 / 注册为顾客）",
			"data":    conflicts,
		})
		return
	}

	// Create user
	user := models.User{
		ID:        uuid.New().String(),
		TenantID:  merchantOrg,
		Username:  req.Username,
		Name:      req.Name,
		Phone:     req.Phone,
		Email:     req.Email,
		Position:  req.Position,
		Bio:       req.Bio, // #2073: 全员富文本简介（repair_technician 另行双写 profile.bio）
		CreatedAt: time.Now(),
		UpdatedAt: time.Now(),
	}

	var orgID string
	if userType != "site_staff" {
		// #2247：维修师傅/商户直属员工 绑定商户组织（org 锚），忽略网点归属
		orgID = merchantOrg
		if req.SiteID != uuid.Nil {
			req.SiteID = uuid.Nil
		}
	}
	if userType == "site_staff" && req.SiteID == uuid.Nil {
		// #2228 P2 同族：site_staff 缺 site_id 此前落入 uuid 空串 22P02——显式 40001
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "site_id is required for site_staff"})
		return
	}
	if userType == "site_staff" && req.SiteID != uuid.Nil {
		siteIDStr := req.SiteID.String()

		var site models.Site
		if err := db.Where("id = ? AND tenant_id = ?", siteIDStr, tenantID).First(&site).Error; err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "site not found"})
			return
		}
		orgID = site.OrgID
		if orgID == "" {
			orgID = tenantID
		}
	}
	// #2068: 统一回填 OrgID（非 site_staff 路径此前只设 orgID 未赋 user.OrgID → uuid 列空串报错）
	if orgID != "" {
		user.OrgID = orgID
	}

	// Resolve role with first-user default
	resolvedRole := req.Role
	if userType == "repair_technician" {
		resolvedRole = "repair_technician"
	} else if userType == "merchant_direct" {
		resolvedRole = "merchant_staff" // #2129：商户直属员工专用角色（含 repair:read）
	} else if resolvedRole == "" {
		if req.SiteID != uuid.Nil {
			var memberCount int64
			db.Model(&models.SiteMember{}).Where("site_id = ? AND tenant_id = ?", req.SiteID.String(), tenantID).Count(&memberCount)
			if memberCount == 0 {
				resolvedRole = "site_admin"
			} else {
				resolvedRole = "site_member"
			}
		} else {
			resolvedRole = "site_member"
		}
	}

	validRoles := map[string]bool{"site_member": true, "site_admin": true, "repair_technician": true, "merchant_staff": true}
	if !validRoles[resolvedRole] {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "invalid role, must be one of: site_member, site_admin, repair_technician, merchant_staff"})
		return
	}

	// #2849 D4/D7：网点域不得写入技师。site_staff 一律落网点组织，因此
	// 「site_staff + repair_technician」必须在任何 IAM 调用之前拒绝（不产生 IAM 账号），
	// 技师只能经 user_type=repair_technician 绑定商户根组织创建。
	if userType == "site_staff" && services.ContainsTechnicianRole(resolvedRole, nil) {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": services.SiteScopeTechnicianMessage})
		return
	}

	// #2626 D2：users.role = 派生主角色、users.roles = 多值镜像（功能角色 ∪ 主角色）。
	// 角色码本身仍是功能角色（site_admin / merchant_staff …），但写入必须先经
	// DeriveRoles 统一派生，避免各处再各自拼装 role 词汇（#2626 三写侧口径问题）。
	{
		orgLevel := services.OrgLevelSite
		if userType == "merchant_direct" {
			orgLevel = services.OrgLevelMerchant
		}
		mirror := services.DeriveRoles(orgLevel, services.ToIAMRole(resolvedRole), []string{resolvedRole})
		user.Role = mirror.Primary
		user.Roles = mirror.All
	}

	if resolvedRole == "site_admin" {
		callerRole := middleware.GetBusinessRole(c.Request.Context())
		if callerRole != middleware.BusinessRoleMerchantAdmin && callerRole != middleware.BusinessRoleSiteAdmin && callerRole != middleware.BusinessRoleSystemAdmin {
			c.JSON(http.StatusForbidden, gin.H{"code": 40301, "message": "only merchant_admin or site_admin can create site_admin users"})
			return
		}
	}

	// #2766：目标组织必须在操作者可见组织内，否则 IAM 以 404 拒绝 bind 并留下孤儿。
	// 必须在 iamClient.CreateUser 之前拦截：失败即 403，不产生 IAM 账号。
	if msg := createUserScopeViolation(c.Request.Context(), userType, orgID); msg != "" {
		c.JSON(http.StatusForbidden, gin.H{"code": 40301, "message": msg})
		return
	}

	iamClient := services.NewIAMClient()
	// #2366 D3：username 必填，删除「留空回退 email」的隐式分支。
	username := req.Username
	createReq := &services.CreateUserRequest{
		Username: username,
		Name:     req.Name,
		Email:    req.Email,
		Phone:    req.Phone,
	}

	var initialPassword string
	var hasPassword bool
	if req.AutoGenerate {
		initialPassword = generatePassword()
		createReq.Password = initialPassword
		createReq.SendNotificationEmail = req.Email != ""
		createReq.NotificationLang = middleware.GetCulture(c)
		hasPassword = true
	} else if req.Password != "" {
		if err := validatePassword(req.Password); err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": err.Error()})
			return
		}
		createReq.Password = req.Password
		hasPassword = true
	}

	if hasPassword {
		createReq.SkipActivation = true
		createReq.ForcePasswordChange = req.ForcePasswordChange
	}

	// #2228 P2：邀请模式（既未自动生成也未显式指定密码）——邮箱是邀请邮件的投递
	// 通道（IAM 生成 /confirm 链接），必填；手机必填由请求绑定保证（Q3）。
	if !hasPassword && req.Email == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "邀请模式需填写邮箱（邀请邮件投递通道）"})
		return
	}

	iamResp, err := iamClient.CreateUser(createReq)
	if err != nil {
		// #2243：IAM 409（已注册）→ 业务冲突 409 + 明确文案；不得统一 500
		if errors.Is(err, services.ErrIAMUserExists) {
			// #2290：按 IAM 返回的具体冲突字段给出可操作提示
			respondIAMCreateConflict(c, err, req.Username, req.Email, req.Phone)
			return
		}
		// #2243：非冲突类 IAM 4xx → 400 + 保留 IAM 原始 message（不再一律 500）
		if errors.Is(err, services.ErrIAMInvalidRequest) {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40010, "message": "创建用户失败（IAM）：" + iamErrorMessage(err)})
			return
		}
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "IAM user creation failed: " + err.Error()})
		return
	}
	user.IAMSub = iamResp.UserID
	if user.IAMSub == "" {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "IAM user creation failed: empty user_id returned"})
		return
	}
	if hasPassword {
		user.Status = "active"
	} else {
		user.Status = iamResp.Status
		if user.Status == "" {
			user.Status = "pending"
		}
	}
	user.ForcePasswordChange = req.ForcePasswordChange

	// #2375 D1：角色分配失败只警告、不回滚创建（data.role_errors）。
	roleErrors := make([]gin.H, 0)
	// #2800 D2：pending 账号的角色分配顺延（与三个成员端点同构），不塞进 roleErrors。
	deferredRoles := make([]gin.H, 0)
	if orgID != "" && user.IAMSub != "" {
		userToken := services.ExtractUserToken(c)
		operatorID := middleware.GetUserID(c.Request.Context())
		iamRole := toIAMRole(resolvedRole)
		// #2800 B1：bind 被排队（pending 账号）时 IAM 尚未建关系，此时分配功能角色模板
		// 必然 404；改用 *Detailed 拿到 `queued` 信号，改为顺延并记 WARN（与 #2788 D2 同口径）。
		queued, err := iamClient.BindUserToOrganizationWithTokenDetailed(userToken, user.IAMSub, orgID, iamRole, operatorID)
		if err != nil {
			// #2369：回滚 purge 用 service 身份，IAM 仅允许 namespace admin 清理他人 →
			// 失败时留下 pending 孤儿。响应必须显式标记，便于管理员在孤儿面板收尾。
			log.Printf("[CreateUser] bind failed for iam_user=%s org=%s: %v", user.IAMSub, orgID, err)
			orphan := false
			if purgeErr := iamClient.PurgeUser(user.IAMSub); purgeErr != nil {
				log.Printf("[CreateUser] rollback purge failed for %s: %v", user.IAMSub, purgeErr)
				log.Printf("[CreateUser] create_user_orphan iam_user_id=%s reason=bind_failed purge_error=%v", user.IAMSub, purgeErr)
				orphan = true
				// #2773 D2：这类账号是 active + 已带组织关系，IAM 扫描永远看不到，
				// 必须落台账（best effort，失败只日志）。
				recordIAMOrphanLedger(db, services.RecordIAMOrphanInput{
					IAMUserID:    user.IAMSub,
					Username:     user.Username,
					Email:        user.Email,
					Phone:        user.Phone,
					Name:         user.Name,
					Reason:       services.OrphanReasonBindFailed,
					TargetOrgID:  orgID,
					ErrorMessage: purgeErr.Error(),
				})
			}
			resp := gin.H{"code": 50000, "message": "创建员工失败：未能加入目标组织，请联系系统管理员核对 IAM 组织关系"}
			if orphan {
				resp["data"] = gin.H{
					"orphan":      true,
					"iam_user_id": user.IAMSub,
					"hint":        "IAM 账号未能自动回滚，请系统管理员在用户管理「IAM 孤儿账号」面板清理",
				}
			}
			c.JSON(http.StatusInternalServerError, resp)
			return
		}

		if queued {
			// IAM 只把 bind 入队（pending 账号），关系未建立 → 角色模板分配顺延，
			// 记 WARN 与 deferred_roles；账号激活后由 IAM 关系恢复补齐。
			log.Printf("[CreateUser] WARN role assignment deferred: pending activation user=%s org=%s code=%s", user.IAMSub, orgID, resolvedRole)
			deferredRoles = append(deferredRoles, gin.H{
				"user_id":       user.ID,
				"template_code": resolvedRole,
				"reason":        "pending_activation",
			})
		} else {
			nsID := middleware.GetNamespaceID(c.Request.Context())
			if templates, err := iamClient.ListRoleTemplates(nsID); err == nil {
				found := false
				for _, t := range templates {
					if t.Code == resolvedRole {
						found = true
						if err := iamClient.AssignRoleTemplateToUserWithToken(userToken, user.IAMSub, orgID, t.Code); err != nil {
							log.Printf("[CreateUser] AssignRoleTemplateToUserWithToken failed for user %s code %s: %v", user.IAMSub, resolvedRole, err)
							roleErrors = append(roleErrors, gin.H{"code": t.Code, "error": err.Error()})
						}
						break
					}
				}
				if !found {
					roleErrors = append(roleErrors, gin.H{"code": resolvedRole, "error": "role template not found in namespace"})
				}
			} else {
				log.Printf("[CreateUser] ListRoleTemplates failed: %v", err)
				roleErrors = append(roleErrors, gin.H{"code": resolvedRole, "error": "failed to list role templates: " + err.Error()})
			}
		}
	}

	// #2068: 本地落库（用户 + 归属记录）单事务，避免半态；失败回滚 IAM 侧
	var technicianProfileID string
	if err := db.Transaction(func(tx *gorm.DB) error {
		if err := tx.Create(&user).Error; err != nil {
			return err
		}
		// #3297 S2: 组织昵称初值 = 管理员建员工时设定的名字。
		// 与 users/成员行同一事务：写失败整笔回滚（调用方随后 purge IAM，不留半态）。
		// 落点 = tenant_user_profiles(tenant_id,user_id)；不写 users.name / users.nickname。
		if nickname := truncateRunes(strings.TrimSpace(user.Name), orgNicknameMaxRunes); nickname != "" {
			profileTenant := strings.TrimSpace(user.TenantID)
			if profileTenant == "" || profileTenant == zeroUUID {
				return fmt.Errorf("create user %s: empty tenant for org nickname", user.ID)
			}
			if profileTenant != strings.TrimSpace(tenantID) {
				log.Printf("[CreateUser] #3297 WARN: org nickname tenant differs from request tenant (user=%s user_tenant=%s request_tenant=%s)",
					user.ID, profileTenant, tenantID)
			}
			if err := upsertTenantNickname(tx, profileTenant, user.ID, nickname); err != nil {
				return fmt.Errorf("write initial org nickname for %s: %w", user.ID, err)
			}
		}
		// 网点员工：建 site_members（既有语义；事务内错误即回滚，消除原先 warn-only 半态）
		if userType == "site_staff" && req.SiteID != uuid.Nil {
			siteMember := models.SiteMember{
				TenantID: tenantID,
				SiteID:   req.SiteID.String(),
				UserID:   user.ID,
				Role:     resolvedRole,
				Roles:    []string{resolvedRole}, // #2034 多重角色（集）
			}
			if err := tx.Create(&siteMember).Error; err != nil {
				return err
			}
		}
		// 维修师傅：建 technician_profiles（直属商户，不挂网点）
		if userType == "repair_technician" {
			tp := models.TechnicianProfile{
				ID: uuid.New().String(), UserID: user.ID, TenantID: merchantOrg,
				Bio: req.Bio, Status: "active",
			}
			if err := tx.Create(&tp).Error; err != nil {
				return err
			}
			technicianProfileID = tp.ID
		}
		// 商户直属员工：建 merchant_members
		if userType == "merchant_direct" {
			merch := merchant
			if !hasMerchant {
				return errors.New("merchant not found for operator scope")
			}
			mm := models.MerchantMember{
				TenantID: merchantOrg, MerchantID: merch.ID, UserID: user.ID,
				// #2462 D2：直属域角色必须与 users.role 一致（此前硬编码 site_member
				// 使「直属员工」被持久化成网点角色）。
				Role: resolvedRole, Status: "active",
			}
			if err := tx.Create(&mm).Error; err != nil {
				return err
			}
		}
		return nil
	}); err != nil {
		// #2369：无论 orgID 是否为空都尝试回滚 IAM（否则无 org 分支直接留孤儿）；
		// purge 失败 → 显式 orphan 标记 + 结构化日志，供管理员在面板清理。
		orphan := false
		if user.IAMSub != "" {
			if orgID != "" {
				iamClient.UnbindUserFromOrganization(user.IAMSub, orgID, "")
			}
			if purgeErr := iamClient.PurgeUser(user.IAMSub); purgeErr != nil {
				log.Printf("[CreateUser] rollback purge failed for %s: %v", user.IAMSub, purgeErr)
				log.Printf("[CreateUser] create_user_orphan iam_user_id=%s reason=local_tx_failed purge_error=%v", user.IAMSub, purgeErr)
				orphan = true
				// #2773 D2：本地事务失败同样可能留下 active/带关系的 IAM 账号。
				recordIAMOrphanLedger(db, services.RecordIAMOrphanInput{
					IAMUserID:    user.IAMSub,
					Username:     user.Username,
					Email:        user.Email,
					Phone:        user.Phone,
					Name:         user.Name,
					Reason:       services.OrphanReasonLocalTxFailed,
					TargetOrgID:  orgID,
					ErrorMessage: purgeErr.Error(),
				})
			}
		}
		resp := gin.H{"code": 50000, "message": "failed to create user: " + err.Error()}
		if orphan {
			resp["data"] = gin.H{
				"orphan":      true,
				"iam_user_id": user.IAMSub,
				"hint":        "IAM 账号未能自动回滚，请系统管理员在用户管理「IAM 孤儿账号」面板清理",
			}
		}
		c.JSON(http.StatusInternalServerError, resp)
		return
	}

	respData := gin.H{
		"id":         user.ID,
		"username":   user.Username,
		"name":       user.Name,
		"phone":      user.Phone,
		"email":      user.Email,
		"position":   user.Position,
		"created_at": user.CreatedAt,
		"updated_at": user.UpdatedAt,
	}
	if initialPassword != "" {
		respData["initial_password"] = initialPassword
	}
	if technicianProfileID != "" {
		respData["technician_profile_id"] = technicianProfileID // #2068: 供前端创建后上传照片
	}
	if len(roleErrors) > 0 {
		respData["role_errors"] = roleErrors
	}
	// #2800 B2：pending 账号角色分配顺延（形状与三个成员端点逐字段一致）。
	if len(deferredRoles) > 0 {
		respData["deferred_roles"] = deferredRoles
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "success",
		"data":    respData,
	})
}

// activationRoleTemplates 是激活路径允许采纳的**员工级**角色模板（#2540 D2 / Rev.3）。
//
// 员工激活产出的 IAM 关系角色只有 OWNER/ADMIN/STAFF/repair_technician 四种语义，
// 因此模板必须同属员工层：平台级模板（`namespace_admin` / `sys_admin`）、商户级
// （`merchant_admin`）与顾客（`customer`）不参与员工激活——把平台模板与员工关系
// 角色混搭会让权限面与组织位置不一致。白名单是 `services.AllRoleTemplates` 的
// 真子集，未知码同样落空。
var activationRoleTemplates = map[string]struct{}{
	"site_admin":        {},
	"site_member":       {},
	"merchant_staff":    {},
	"repair_technician": {},
}

// resolveActivationRoleTemplate 返回激活时使用的业务角色模板码：
// 仅采用**员工级**白名单内的模板；空/非法/平台级/商户级/客户 → "site_member"
// （legacy 兜底）。纯函数，便于脱 DB 单测（#2540）。
func resolveActivationRoleTemplate(userRole string) string {
	role := strings.TrimSpace(userRole)
	if _, ok := activationRoleTemplates[role]; ok {
		return role
	}
	return "site_member"
}

// ActivateUser creates IAM user for an existing local user that has no iam_sub
// POST /api/users/:id/activate
func (h *UserStaffHandler) ActivateUser(c *gin.Context) {
	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)
	userID := c.Param("id")

	if userID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "user ID is required"})
		return
	}

	db := database.GetDB().WithContext(ctx)
	// #2526：激活同样是 by-id 行操作，可见性判定与列表/详情同源。
	user, lookup, lookupErr := loadVisibleStaffUser(db, ctx, userID)
	if lookupErr != nil {
		log.Printf("[ActivateUser] ERROR: %v", lookupErr)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to query user: " + lookupErr.Error()})
		return
	}
	switch lookup {
	case staffUserMissing:
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "user not found"})
		return
	case staffUserInvisible:
		log.Printf("[ActivateUser] WARN: invisible staff user=%s actor=%s role=%s tid=%s oid=%s user_role=%s user_tid=%s",
			userID, middleware.GetUserID(ctx), middleware.GetBusinessRole(ctx), tenantID,
			middleware.GetOrgID(ctx), user.Role, user.TenantID)
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "user not found"})
		return
	}

	if user.IAMSub != "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "user already activated"})
		return
	}

	// #2527 R10 / D7：激活同样要落在有效组织上。归属缺失（users.org_id 为 nil UUID）
	// 的行不能把该值当组织发给 IAM；能由 membership 派生就用派生值，派生不出则
	// 在创建 IAM 用户之前显式 40002 中止（否则会留下绑不上组织的孤儿账号）。
	orgID, orgErr := effectiveOrgID(db, ctx, user)
	if orgErr != nil {
		log.Printf("[ActivateUser] ERROR: derive attribution org user=%s: %v", user.ID, orgErr)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to resolve user attribution: " + orgErr.Error()})
		return
	}
	if orgID == "" {
		if strings.TrimSpace(user.OrgID) == nilUUIDLiteral {
			log.Printf("[ActivateUser] WARN: activation blocked user=%s actor=%s: attribution missing (users.org_id is nil UUID, no active site membership)",
				user.ID, middleware.GetUserID(ctx))
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "账号归属缺失，请先补全成员关系后再激活"})
			return
		}
		// 历史行为：users.org_id 为空（从未回填）时回落租户 ID。
		orgID = tenantID
	}

	iamClient := services.NewIAMClient()
	username := user.Email
	createReq := &services.CreateUserRequest{
		Username:         username,
		Name:             user.Name,
		Email:            user.Email,
		Phone:            user.Phone,
		NotificationLang: middleware.GetCulture(c),
	}
	iamResp, err := iamClient.CreateUser(createReq)
	if err != nil {
		// #2243：IAM 409（已注册）→ 业务冲突 409 + 明确文案；不得统一 500
		if errors.Is(err, services.ErrIAMUserExists) {
			// #2290：激活路径用户名固定取 email → 按邮箱冲突提示
			respondIAMCreateConflict(c, err, "", user.Email, user.Phone)
			return
		}
		// #2243：非冲突类 IAM 4xx → 400 + 保留 IAM 原始 message（不再一律 500）
		if errors.Is(err, services.ErrIAMInvalidRequest) {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40010, "message": "创建用户失败（IAM）：" + iamErrorMessage(err)})
			return
		}
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "IAM user creation failed: " + err.Error()})
		return
	}

	if iamResp.UserID == "" {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "IAM user creation failed: empty user_id returned"})
		return
	}

	// #2540：关系角色与客户权限模板必须同源取自 users.role。
	// 旧写法固定 GetBusinessRole("site_member") → IAM 关系角色被写成业务码 "user"
	// （beaconiam 不识别 → 权限 None），且权限模板硬编码 site_member，激活 site_admin 会实质降权。
	roleTemplate := resolveActivationRoleTemplate(user.Role)
	// #3257 D4：关系角色只经 ToIAMRole 映射（技师 → STAFF），校验由写入口统一执行。
	iamRole := toIAMRole(roleTemplate)
	if err := iamClient.BindUserToOrganization(iamResp.UserID, orgID, iamRole, ""); err != nil {
		if purgeErr := iamClient.PurgeUser(iamResp.UserID); purgeErr != nil {
			log.Printf("[ActivateUser] rollback purge failed for %s: %v", iamResp.UserID, purgeErr)
		}
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "IAM bind user to organization failed: " + err.Error()})
		return
	}

	template := services.AllRoleTemplates[roleTemplate]
	if len(template.CusPermCodes) > 0 {
		cusPerm, cusPermExt := services.ComputeCusPermBitmapExt(template.CusPermCodes, middleware.PermissionRegistry.GetCusPermBit)
		if err := iamClient.SetUserCustomerPermissions(orgID, iamResp.UserID, cusPerm, cusPermExt); err != nil {
			iamClient.UnbindUserFromOrganization(iamResp.UserID, orgID, "")
			if purgeErr := iamClient.PurgeUser(iamResp.UserID); purgeErr != nil {
				log.Printf("[ActivateUser] rollback purge failed for %s: %v", iamResp.UserID, purgeErr)
			}
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "IAM set user permissions failed: " + err.Error()})
			return
		}
	}

	// #2540（审计 Bug 1 修复）：功能角色模板必须与客户权限位同源取自同一个 roleTemplate。
	// 只写关系角色 + 客户权限位而不分配功能角色模板，IAM 侧 RoleTemplate.SysPermBits 不会落库，
	// JWT fn_roles 为空 → 依赖职能角色的入口（维修师工作台、员工入口）出现缺口；
	// CreateUser / MerchantAddMember 都会分配模板，激活路径必须与二者一致。
	templateCode := ""
	templates, listErr := iamClient.ListRoleTemplates(middleware.GetNamespaceID(ctx))
	if listErr == nil {
		for _, t := range templates {
			if t.Code == roleTemplate {
				templateCode = t.Code
				break
			}
		}
	}
	var assignErr error
	if listErr == nil && templateCode != "" {
		assignErr = iamClient.AssignRoleTemplateToUserWithToken(
			services.ExtractUserToken(c), iamResp.UserID, orgID, templateCode)
	}
	if listErr != nil || templateCode == "" || assignErr != nil {
		reason := ""
		switch {
		case listErr != nil:
			reason = "list role templates failed: " + listErr.Error()
		case templateCode == "":
			reason = "role template " + roleTemplate + " not found in namespace"
		default:
			reason = assignErr.Error()
		}
		log.Printf("[ActivateUser] assign role template %s failed for %s: %s", roleTemplate, iamResp.UserID, reason)
		if unbindErr := iamClient.UnbindUserFromOrganization(iamResp.UserID, orgID, ""); unbindErr != nil {
			log.Printf("[ActivateUser] rollback unbind failed for %s: %v", iamResp.UserID, unbindErr)
		}
		if purgeErr := iamClient.PurgeUser(iamResp.UserID); purgeErr != nil {
			log.Printf("[ActivateUser] rollback purge failed for %s: %v", iamResp.UserID, purgeErr)
		}
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "IAM assign role template failed: " + reason})
		return
	}

	status := iamResp.Status
	if status == "" {
		status = "active"
	}
	// #2526（同根路径对称扫描）：本地回写与详情/保存同源——显式作用域 + RowsAffected 校验。
	// 零租户存量行若仍按 users.tenant_id 过滤会静默 0 行（IAM 已创建、本地未回写 → 重复激活）。
	act := db.WithContext(database.ExplicitTenantScopeOnly(ctx)).
		Model(&models.User{}).
		Where("id = ? AND deleted_at IS NULL", user.ID).
		Updates(map[string]interface{}{
			"iam_sub": iamResp.UserID,
			"status":  status,
		})
	if act.Error != nil || act.RowsAffected == 0 {
		reason := "no row updated"
		if act.Error != nil {
			reason = act.Error.Error()
		}
		iamClient.UnbindUserFromOrganization(iamResp.UserID, orgID, "")
		if purgeErr := iamClient.PurgeUser(iamResp.UserID); purgeErr != nil {
			log.Printf("[ActivateUser] rollback purge failed for %s: %v", iamResp.UserID, purgeErr)
		}
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to update user iam_sub: " + reason})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "success",
		"data":    gin.H{"iam_sub": iamResp.UserID},
	})
}

// primarySiteMemberForUser 返回「主网点」行（与 ListStaff/GetStaffUser 口径一致：
// sites.created_at ASC, site_members.created_at ASC 首行）。
func primarySiteMemberForUser(db *gorm.DB, tenantID, userID string) (*models.SiteMember, *models.Site, error) {
	var row struct {
		models.SiteMember
		SiteCreatedAt time.Time
	}
	err := db.Table("site_members").
		Select("site_members.*, sites.created_at AS site_created_at").
		Joins("JOIN sites ON sites.id = site_members.site_id").
		Where("site_members.user_id = ? AND site_members.tenant_id = ?", userID, tenantID).
		Order("sites.created_at ASC, site_members.created_at ASC").
		Limit(1).Scan(&row).Error
	if err != nil {
		return nil, nil, err
	}
	if row.ID == "" {
		return nil, nil, nil
	}
	var site models.Site
	if err := db.Where("id = ?", row.SiteID).First(&site).Error; err != nil {
		return nil, nil, err
	}
	m := row.SiteMember
	return &m, &site, nil
}

// siteTransferRoles 返回主行角色集合（缺省 users.role → site_member）。
func siteTransferRoles(row *models.SiteMember, userRole string) (string, []string) {
	primary := ""
	if row != nil {
		primary = row.Role
		if len(row.Roles) > 0 {
			primary = row.Roles[0]
		}
	}
	if primary == "" {
		primary = userRole
	}
	if primary == "" {
		primary = "site_member"
	}
	roles := []string{}
	if row != nil && len(row.Roles) > 0 {
		for _, r := range row.Roles {
			if r != "" {
				roles = append(roles, r)
			}
		}
	}
	if len(roles) == 0 {
		roles = []string{primary}
	}
	return primary, roles
}

// compensateSiteTransfer 尽力把 IAM 恢复到旧组织（D6）；返回组合错误。
func compensateSiteTransfer(iam *services.IAMClient, sub, oldOrg, newOrg, oldPrimary string, oldRoles []string, token string) error {
	var errs []string
	if newOrg != "" && newOrg != oldOrg {
		if err := iam.UnbindUserFromOrganization(sub, newOrg, ""); err != nil {
			errs = append(errs, "unbind new: "+err.Error())
		}
	}
	if oldOrg != "" {
		if err := iam.BindUserToOrganization(sub, oldOrg, toIAMRole(oldPrimary), ""); err != nil {
			errs = append(errs, "rebind old: "+err.Error())
		}
		if tmpl, ok := services.AllRoleTemplates[oldPrimary]; ok && len(tmpl.CusPermCodes) > 0 {
			cusPerm, cusPermExt := services.ComputeCusPermBitmapExt(tmpl.CusPermCodes, middleware.PermissionRegistry.GetCusPermBit)
			if err := iam.SetUserCustomerPermissions(oldOrg, sub, cusPerm, cusPermExt); err != nil {
				errs = append(errs, "restore perms: "+err.Error())
			}
		}
		for _, r := range oldRoles {
			if err := iam.AssignRoleTemplateToUserWithToken(token, sub, oldOrg, r); err != nil {
				errs = append(errs, "restore template "+r+": "+err.Error())
			}
		}
	}
	if len(errs) > 0 {
		return fmt.Errorf("%s", strings.Join(errs, "; "))
	}
	return nil
}

// membershipAttributionOrg 返回归属权威组织（#2067/#2249：membership 是权威，
// `users.org_id` 只是缓存；#2527 R6 / #3180：调动与清空归属必须先看这里）。
//
// 派生顺序：
//  1. `site_members → sites.org_id`（#2508：sites.id ≠ sites.org_id），按
//     `sites.created_at ASC, site_members.created_at ASC` 取最早一条有 org 的
//     membership —— 与 `primarySiteMemberForUser`（调动迁移的那一行）**逐字同序**
//     （#3207 D2：调动迁移的是主行，unbind 必须打到同一网点的组织）；
//  2. `merchant_members` 的**直属角色**行（services.DirectMerchantRoles，D7/#2747：
//     影子行 `member`/`site_member`/`site_admin` 不算归属）→ `tenant_id`
//     （#2067/#2405：商户组织即其 tenant），同样按 created_at 取最早一条。
//
// 作用域（#3207 D1）：两段查询都以 tenantID（= 当前请求租户，即商户 org）为作用域。
// `ExplicitTenantScopeOnly` 只关闭自动作用域、不追加条件，因此必须显式写
// `tenant_id = ?`：同一 user 可以是多个商户的成员（#2405 F1），跨商户/跨租户的行
// 不得派生出他商户组织（否则 unbind 会摘掉用户仍应保留的 IAM 关系）。
// tenantID 为空/nil UUID → 直接 found=false（fail-closed，没有作用域就不猜）。
//
// found=false 表示「无任何（本租户）成员关系」= 归属缺失：调用方不得再用
// `users.org_id` 冒充组织（#3180 就是这种冒充绕过了 40002 守卫）。
//
// 查询错误必须上抛（调用方 500）：禁止把 DB 故障伪装成「归属缺失」的 40002。
func membershipAttributionOrg(db *gorm.DB, ctx context.Context, userID, tenantID string) (string, bool, error) {
	if isNilAttribution(userID) || isNilAttribution(tenantID) {
		return "", false, nil
	}
	type orgRow struct {
		OrgID string
	}

	var siteRows []orgRow
	if err := db.WithContext(database.ExplicitTenantScopeOnly(ctx)).
		Raw(`SELECT s.org_id AS org_id
		     FROM site_members sm
		     JOIN sites s ON s.id = sm.site_id
		     WHERE sm.user_id = ?
		       AND sm.tenant_id = ?
		       AND (sm.status = 'active' OR sm.status = '' OR sm.status IS NULL)
		     ORDER BY s.created_at ASC, sm.created_at ASC`, userID, tenantID).Scan(&siteRows).Error; err != nil {
		return "", false, fmt.Errorf("derive site attribution org for user %s: %w", userID, err)
	}
	for _, row := range siteRows {
		if org := strings.TrimSpace(row.OrgID); !isNilAttribution(org) {
			return org, true, nil
		}
	}

	directRoles := services.DirectMerchantRoles()
	for i := range directRoles {
		directRoles[i] = strings.ToLower(strings.TrimSpace(directRoles[i]))
	}
	var merchantRows []orgRow
	if err := db.WithContext(database.ExplicitTenantScopeOnly(ctx)).
		Raw(`SELECT mm.tenant_id AS org_id
		     FROM merchant_members mm
		     WHERE mm.user_id = ?
		       AND mm.tenant_id = ?
		       AND mm.status = 'active'
		       AND LOWER(mm.role) IN ?
		     ORDER BY mm.created_at ASC`, userID, tenantID, directRoles).Scan(&merchantRows).Error; err != nil {
		return "", false, fmt.Errorf("derive merchant attribution org for user %s: %w", userID, err)
	}
	for _, row := range merchantRows {
		if org := strings.TrimSpace(row.OrgID); !isNilAttribution(org) {
			return org, true, nil
		}
	}
	return "", false, nil
}

// effectiveOrgID 返回 IAM 调用应使用的组织 ID（#2527 D3 / #3180 D1）。
//
// 归属权威是 membership（#2067/#2249），`users.org_id` 只是缓存：归属缺失的存量行
// 该列为 nil UUID，直接当组织发给 IAM 会让调动/改角色必然失败。这里只做参数层派生，
// **不回写** users.org_id/tenant_id（回填需 Owner 授权，见 #2527 T3 / D4）。
//
// 作用域（#3207 D3）：解析顺序 = `middleware.GetTenantID(ctx)`（请求租户 = 商户 org）
// → `user.TenantID`（无 HTTP 上下文的存量/后台路径）→ 空串。空串由
// `membershipAttributionOrg` 变成 found=false（fail-closed，禁止跨租户猜），随后走
// 既有 `users.org_id` legacy 回退。作用域只在这一处解析，下游不再自拼。
//
// 顺序：membership 权威值（membershipAttributionOrg）→ `users.org_id` legacy 回退
// （激活 / 角色同步 / 技师域守卫仍需接受存量账号的缓存值，见 #3180 D1）→ 空串。
// 调动与清空归属网点**不**走这里的回退，它们直接用 membershipAttributionOrg 判定
// （#3180 D2/D4）。
func effectiveOrgID(db *gorm.DB, ctx context.Context, user *models.User) (string, error) {
	if user == nil {
		return "", nil
	}
	scope := strings.TrimSpace(middleware.GetTenantID(ctx))
	if isNilAttribution(scope) {
		scope = strings.TrimSpace(user.TenantID)
	}
	if org, found, err := membershipAttributionOrg(db, ctx, user.ID, scope); err != nil {
		return "", err
	} else if found {
		return org, nil
	}
	if org := strings.TrimSpace(user.OrgID); !isNilAttribution(org) {
		return org, nil
	}
	return "", nil
}

// performSiteTransfer 执行 #2466 的网点迁移：IAM 先行（仅跨 org），本地单事务，
// 失败按 D6 补偿并返回明确的 HTTP 状态（禁止半态）。
func performSiteTransfer(c *gin.Context, db *gorm.DB, tenantID, userID string, user *models.User, target models.Site) (int, gin.H) {
	targetOrg := target.OrgID
	if targetOrg == "" {
		targetOrg = tenantID
	}

	primaryRow, primarySite, err := primarySiteMemberForUser(db, tenantID, userID)
	if err != nil {
		return http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to load current site: " + err.Error()}
	}
	if primarySite != nil && primarySite.ID == target.ID {
		return 0, nil // 主网点未变
	}

	primaryRole, roles := siteTransferRoles(primaryRow, user.Role)

	// #2849 D4/D7：网点域不得接受 repair_technician —— performSiteTransfer 的派生行同样适用。
	// 请求级守卫（UpdateUser）只看请求体里的 role，「仅改 site_id」时 role 为空会整段跳过，
	// 于是商户级技师被落成网点级（IAM 绑定到网点 org + site_members 行）。这里按「派生主角色 +
	// 派生 roles 集合 + 账号镜像」判定，且必须在任何 IAM / 本地写入之前拒绝（禁止半成品状态）。
	hasTechRole := services.ContainsTechnicianRole(primaryRole, roles)
	if !hasTechRole && user != nil {
		hasTechRole = services.ContainsTechnicianRole(user.Role, user.Roles)
	}
	if hasTechRole {
		isSiteDomain, siteDomainErr := services.IsSiteDomainOrg(db, targetOrg)
		if siteDomainErr != nil {
			log.Printf("[UserStaff] switch site: resolve target domain failed user=%s org=%s: %v", userID, targetOrg, siteDomainErr)
			return http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to resolve target organization domain"}
		}
		if isSiteDomain {
			return http.StatusBadRequest, gin.H{"code": 40002, "message": services.SiteScopeTechnicianMessage}
		}
	}

	// #3180 D2：归属守卫必须以**成员关系**为唯一判据，不能用 `users.org_id` 是否为空
	// 来判断（缓存列非空会让守卫永不触发 → 对无关系组织做 IAM 迁移 → 500 + CRITICAL）。
	// 顺序固定：no-op（已返回）→ 技师域守卫（#2849 R7b 专有文案）→ 归属守卫。
	// 任何 IAM 调用 / 本地写入之前拒绝。
	derivedOrg, hasAttribution, orgErr := membershipAttributionOrg(db, c.Request.Context(), userID, tenantID)
	if orgErr != nil {
		log.Printf("[UserStaff] switch site: derive attribution failed user=%s: %v", userID, orgErr)
		return http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to derive current organization: " + orgErr.Error()}
	}
	oldOrg := ""
	if hasAttribution {
		oldOrg = derivedOrg
		if user != nil {
			if cachedOrg := strings.TrimSpace(user.OrgID); !isNilAttribution(cachedOrg) && cachedOrg != derivedOrg {
				log.Printf("[UserStaff] WARN: attribution drift user=%s users_org=%s membership_org=%s (membership wins)", userID, cachedOrg, derivedOrg)
			}
		}
	} else if user.IAMSub != "" {
		return http.StatusBadRequest, gin.H{"code": 40002, "message": "账号归属缺失，请先补全成员关系"}
	} else {
		// 未激活邀请行（无 IAM 账号）：不产生 IAM 调用，保留纯本地迁移与审计语义。
		oldOrg = tenantID
	}
	orgChanged := targetOrg != oldOrg

	token := services.ExtractUserToken(c)
	iam := services.NewIAMClient()
	iamDone := false
	sub := user.IAMSub

	if orgChanged && sub != "" {
		if err := iam.UnbindUserFromOrganization(sub, oldOrg, ""); err != nil {
			log.Printf("[UserStaff] switch site: unbind old org failed: %v", err)
			return http.StatusBadGateway, gin.H{"code": 50000, "message": "切换网点失败，请稍后再试"}
		}
		if err := iam.BindUserToOrganization(sub, targetOrg, toIAMRole(primaryRole), ""); err != nil {
			if compErr := compensateSiteTransfer(iam, sub, oldOrg, targetOrg, primaryRole, roles, token); compErr != nil {
				log.Printf("[CRITICAL] #2466 site transfer compensation failed user=%s old=%s new=%s: %v", userID, oldOrg, targetOrg, compErr)
				return http.StatusInternalServerError, gin.H{"code": 50000, "message": "切换网点失败且 IAM 回滚失败，请联系管理员人工核对 IAM 组织关系"}
			}
			log.Printf("[UserStaff] switch site: bind new org failed: %v", err)
			return http.StatusBadGateway, gin.H{"code": 50000, "message": "切换网点失败，请稍后再试"}
		}
		iamDone = true
		if tmpl, ok := services.AllRoleTemplates[primaryRole]; ok && len(tmpl.CusPermCodes) > 0 {
			cusPerm, cusPermExt := services.ComputeCusPermBitmapExt(tmpl.CusPermCodes, middleware.PermissionRegistry.GetCusPermBit)
			if err := iam.SetUserCustomerPermissions(targetOrg, sub, cusPerm, cusPermExt); err != nil {
				if compErr := compensateSiteTransfer(iam, sub, oldOrg, targetOrg, primaryRole, roles, token); compErr != nil {
					log.Printf("[CRITICAL] #2466 permission rollback failed user=%s: %v", userID, compErr)
					return http.StatusInternalServerError, gin.H{"code": 50000, "message": "切换网点失败且 IAM 回滚失败，请联系管理员人工核对 IAM 组织关系"}
				}
				log.Printf("[UserStaff] switch site: set permissions failed: %v", err)
				return http.StatusBadGateway, gin.H{"code": 50000, "message": "切换网点失败，请稍后再试"}
			}
		}
		for _, r := range roles {
			if err := iam.AssignRoleTemplateToUserWithToken(token, sub, targetOrg, r); err != nil {
				if compErr := compensateSiteTransfer(iam, sub, oldOrg, targetOrg, primaryRole, roles, token); compErr != nil {
					log.Printf("[CRITICAL] #2466 template rollback failed user=%s: %v", userID, compErr)
					return http.StatusInternalServerError, gin.H{"code": 50000, "message": "切换网点失败且 IAM 回滚失败，请联系管理员人工核对 IAM 组织关系"}
				}
				log.Printf("[UserStaff] switch site: sync role template failed: %v", err)
				return http.StatusBadGateway, gin.H{"code": 50000, "message": "切换网点失败，请稍后再试"}
			}
		}
	}

	tx := db.Begin()
	if tx.Error != nil {
		if iamDone {
			_ = compensateSiteTransfer(iam, sub, oldOrg, targetOrg, primaryRole, roles, token)
		}
		return http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to begin transaction: " + tx.Error.Error()}
	}
	fail := func(msg string) (int, gin.H) {
		tx.Rollback()
		if iamDone {
			if compErr := compensateSiteTransfer(iam, sub, oldOrg, targetOrg, primaryRole, roles, token); compErr != nil {
				log.Printf("[CRITICAL] #2466 local-failure rollback failed user=%s: %v", userID, compErr)
				return http.StatusInternalServerError, gin.H{"code": 50000, "message": "切换网点失败且 IAM 回滚失败，请联系管理员人工核对 IAM 组织关系"}
			}
		}
		return http.StatusInternalServerError, gin.H{"code": 50000, "message": msg}
	}

	if orgChanged {
		if err := tx.Model(&models.User{}).Where("id = ? AND tenant_id = ?", userID, tenantID).
			Updates(map[string]interface{}{"org_id": targetOrg, "updated_at": time.Now()}).Error; err != nil {
			return fail("failed to update user org: " + err.Error())
		}
	}

	if primaryRow == nil {
		// 异常/直属员工误设：按 users.role（缺省 site_member）插入目标网点行。
		row := models.SiteMember{
			ID:       uuid.New().String(),
			TenantID: tenantID,
			SiteID:   target.ID,
			UserID:   userID,
			Role:     primaryRole,
			Roles:    roles,
			Status:   "active",
		}
		if err := tx.Create(&row).Error; err != nil {
			return fail("failed to create site membership: " + err.Error())
		}
	} else {
		var existingTarget int64
		if err := tx.Model(&models.SiteMember{}).
			Where("tenant_id = ? AND site_id = ? AND user_id = ?", tenantID, target.ID, userID).
			Count(&existingTarget).Error; err != nil {
			return fail("failed to check target membership: " + err.Error())
		}
		if existingTarget > 0 {
			// 已隶属目标网点：删除旧主行（主网点切换，避免唯一键冲突）。
			if err := tx.Where("id = ?", primaryRow.ID).Delete(&models.SiteMember{}).Error; err != nil {
				return fail("failed to delete previous primary membership: " + err.Error())
			}
		} else {
			if err := tx.Model(&models.SiteMember{}).Where("id = ?", primaryRow.ID).
				Updates(map[string]interface{}{"site_id": target.ID, "updated_at": time.Now()}).Error; err != nil {
				return fail("failed to move site membership: " + err.Error())
			}
		}
	}

	if err := tx.Commit().Error; err != nil {
		if iamDone {
			if compErr := compensateSiteTransfer(iam, sub, oldOrg, targetOrg, primaryRole, roles, token); compErr != nil {
				log.Printf("[CRITICAL] #2466 commit-failure rollback failed user=%s: %v", userID, compErr)
			}
		}
		return http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to commit site transfer: " + err.Error()}
	}

	fromSiteID := ""
	if primaryRow != nil {
		fromSiteID = primaryRow.SiteID
	}
	writeAuditLog(db, tenantID, middleware.GetUserID(c.Request.Context()), "user.site_transfer", "user", userID, map[string]interface{}{
		"from_site": fromSiteID,
		"to_site":   target.ID,
		"from_org":  oldOrg,
		"to_org":    targetOrg,
		"iam_role":  toIAMRole(primaryRole),
	})
	if orgChanged {
		user.OrgID = targetOrg
	}
	return 0, nil
}

// UpdateUser updates existing user information
// PUT /api/users/:id
// staffMerchantMembership 是 GetStaffUser 读侧 `merchant_members` 的归属结果（只读上下文）。
//
// 区分「直属行」与「影子行」是 #2747 的唯一谓词（services.IsDirectMerchantRole）；
// 影子行（`site_member` / `member` / `site_admin`）只表示商户统计归属，不算员工。
type staffMerchantMembership struct {
	// MerchantID / Role 是**展示行**（有直属行时取首个直属行，否则取首个影子行，均不零化）。
	MerchantID string
	Role       string
	// IsDirect 表示展示行是真正的直属角色。
	IsDirect bool
	// HasAny 表示存在任一 active 行（影子也算）——用于区分「无商户关系」的兼容兜底。
	HasAny bool
}

// loadStaffMerchantMembership 读取用户的商户归属，并按 #2747 的唯一谓词分类（#2904）。
//
// 三条约束（Plan §2）：
//  1. 「直属」= 存在**直属角色**行（services.IsDirectMerchantRole），不是「存在任一行」；
//  2. 多行必须确定化：`ORDER BY created_at ASC, merchant_id ASC`，直属行优先作为展示行；
//  3. 查询错误必须上抛（调用方 500），不得静默按「无直属/无商户」渲染（#2427 R3 同类）。
//
// #3233 S3：读取必须限定在**本商户**（JWT tid = 商户 org）：跨商户的
// merchant_members 行不得显示为本商户归属。平台级角色沿用既有「无租户过滤」，
// tid 为空且非平台级 → 空集（fail-closed）。
func loadStaffMerchantMembership(db *gorm.DB, userID string) (staffMerchantMembership, error) {
	scopeTenant, platformWide := membershipScopeTenant(dbContext(db))
	var rows []struct {
		MerchantID string
		Role       string
	}
	query := db.Table("merchant_members").
		Select("merchant_id, role").
		Where("user_id = ? AND status = 'active'", userID)
	if !platformWide {
		if scopeTenant == "" {
			// fail-closed：空 tid 不得返回全量（也不得伪装成 DB 故障）。
			query = query.Where("1 = 0")
		} else {
			query = query.Where("tenant_id = ?", scopeTenant)
		}
	}
	if err := query.Order("created_at ASC, merchant_id ASC").Scan(&rows).Error; err != nil {
		return staffMerchantMembership{}, fmt.Errorf("query merchant memberships: %w", err)
	}

	out := staffMerchantMembership{HasAny: len(rows) > 0}
	if len(rows) == 0 {
		return out, nil
	}

	// 首个直属行优先作为展示行；没有直属行时保留首个影子行的归属（不零化，#2747 D2）。
	display := rows[0]
	for _, row := range rows {
		if services.IsDirectMerchantRole(row.Role) {
			display = row
			out.IsDirect = true
			break
		}
	}
	out.MerchantID = display.MerchantID
	out.Role = display.Role
	return out, nil
}

// GetStaffUser GET /admin/staff/:id（#2429）
// 编辑页按 id 加载用户，避免依赖前端 location.state（刷新/直达即「无法获取用户数据」）。
// 同时返回归属网点（site_members 权威）与直属商户/维修师傅标识，供前端按类型渲染字段。
func (h *UserStaffHandler) GetStaffUser(c *gin.Context) {
	ctx := c.Request.Context()
	userID := c.Param("id")

	db := database.GetDB().WithContext(ctx)

	// #2526：可见性交给人员列表同源判定（membership ∪ 员工角色旧口径）。
	// 零租户存量行（users.tenant_id 为 nil UUID）此前按 tenant 过滤查不到 → 列表可见、
	// 点开 404。不存在与不可见对外统一 404（不泄漏存在性），仅日志区分。
	user, lookup, err := loadVisibleStaffUser(db, ctx, userID)
	if err != nil {
		log.Printf("[GetStaffUser] ERROR: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to query user: " + err.Error()})
		return
	}
	switch lookup {
	case staffUserMissing:
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "user not found"})
		return
	case staffUserInvisible:
		log.Printf("[GetStaffUser] WARN: invisible staff user=%s actor=%s role=%s tid=%s oid=%s user_role=%s user_tid=%s",
			userID, middleware.GetUserID(ctx), middleware.GetBusinessRole(ctx),
			middleware.GetTenantID(ctx), middleware.GetOrgID(ctx), user.Role, user.TenantID)
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "user not found"})
		return
	}

	// 归属网点（site_members 为权威关系；users 表无 site_id 列）。
	// #2429 R5/R6：多行 membership 全量返回；主网点优先 users.org_id 匹配项，
	// 否则取最早一条；双身份（merchant_members + site_members）两者均为 true。
	type siteMembership struct {
		SiteID   string `json:"site_id"`
		SiteName string `json:"site_name"`
		Role     string `json:"role"`
		OrgID    string `json:"org_id"`
		// #2703：本地多角色事实在 site_members.roles（#2034/#2482 集合语义）。
		RolesJSON string `json:"-"`
	}
	var memberships []siteMembership
	if err := db.Table("site_members AS sm").
		Select("sm.site_id, s.name AS site_name, sm.role, s.org_id, sm.roles::text AS roles_json").
		Joins("JOIN sites s ON s.id = sm.site_id").
		Where("sm.user_id = ? AND sm.status = 'active'", user.ID).
		Order("s.created_at ASC, sm.site_id ASC").
		Scan(&memberships).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to query site memberships: " + err.Error()})
		return
	}
	var primary siteMembership
	for _, m := range memberships {
		if user.OrgID != "" && m.OrgID == user.OrgID {
			primary = m
			break
		}
	}
	if primary.SiteID == "" && len(memberships) > 0 {
		primary = memberships[0]
	}
	membershipList := make([]gin.H, 0, len(memberships))
	for _, m := range memberships {
		membershipList = append(membershipList, gin.H{
			"site_id": m.SiteID, "site_name": m.SiteName, "role": m.Role, "org_id": m.OrgID,
		})
	}

	// #2703：该用户所有 active membership 的 site_members.roles 并集（读侧兜底来源）。
	siteRolesAll := make([]string, 0, len(memberships))
	for _, m := range memberships {
		siteRolesAll = append(siteRolesAll, parseRolesList(m.RolesJSON)...)
	}

	// 直属商户（merchant_members）
	// #2904：单一谓词（services.IsDirectMerchantRole）+ 多行确定化 + 错误上抛。
	membership, err := loadStaffMerchantMembership(db, user.ID)
	if err != nil {
		log.Printf("[GetStaffUser] ERROR: user=%s %v", user.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询商户归属失败，请稍后重试"})
		return
	}

	var techCount int64
	db.Model(&models.TechnicianProfile{}).Where("user_id = ?", user.ID).Count(&techCount)
	isSiteStaff := len(memberships) > 0
	// #2904：直属 = 存在直属角色行；「无 site 且无任何商户行」保留 #2429 兼容兜底。
	isDirectStaff := membership.IsDirect || (!isSiteStaff && !membership.HasAny)
	// #2626 D1 / #2703 D1（过渡兜底，只读侧）：`roles[]` 由 resolveStaffRoleSet 解析——
	// 镜像 `users.roles` 非空即权威；镜像为空时按 active membership 的
	// `site_members.roles`（多值，仅规范码）→ `users.role` → 主 membership `site_role`
	// → `merchant_members.role` 回退，保证编辑页角色初值不为空。
	// 该回退**只用于读**，写侧禁止据此回写。

	// #3301：编辑页回显「本商户组织昵称」（与写入同源：调用方 tid → tenant_user_profiles）。
	// 未设返回空串；租户上下文缺失时不查库（不跨租户猜测）。读失败显式 50000，不静默吞错。
	orgNickname := ""
	readTenantID := strings.TrimSpace(middleware.GetTenantID(ctx))
	if !isNilAttribution(readTenantID) {
		var profileRows []struct {
			Nickname string
		}
		if err := db.WithContext(database.IdentityCtx(ctx)).
			Raw(`SELECT nickname FROM tenant_user_profiles WHERE tenant_id = ? AND user_id = ?`,
				readTenantID, user.ID).
			Scan(&profileRows).Error; err != nil {
			log.Printf("[GetStaffUser] ERROR: load org nickname user=%s tenant=%s: %v", user.ID, readTenantID, err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询组织昵称失败", "error": err.Error()})
			return
		}
		if len(profileRows) > 0 {
			orgNickname = profileRows[0].Nickname
		}
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "success",
		"data": gin.H{
			"id":               user.ID,
			"iam_sub":          user.IAMSub,
			"name":             user.Name,
			"org_nickname":     orgNickname,
			"username":         user.Username,
			"phone":            user.Phone,
			"email":            user.Email,
			"position":         user.Position,
			"role":             user.Role,
			"roles":            resolveStaffRoleSet(user.Roles, siteRolesAll, user.Role, primary.Role, membership.Role),
			"status":           user.Status,
			"tenant_id":        user.TenantID,
			"org_id":           user.OrgID,
			"site_id":          primary.SiteID,
			"site_name":        primary.SiteName,
			"site_role":        primary.Role,
			"site_memberships": membershipList,
			"is_site_staff":    isSiteStaff,
			"merchant_id":      membership.MerchantID,
			"merchant_role":    membership.Role,
			"is_technician":    techCount > 0,
			"is_direct_staff":  isDirectStaff,
		},
	})
}

// parseRolesList 解析 `roles::text` 形态的 jsonb 数组；空/`null`/损坏一律当空集合。
func parseRolesList(raw string) []string {
	raw = strings.TrimSpace(raw)
	if raw == "" || raw == "null" || raw == "[]" {
		return nil
	}
	trimmed := strings.TrimPrefix(strings.TrimSuffix(raw, "]"), "[")
	if strings.TrimSpace(trimmed) == "" {
		return nil
	}
	roles := make([]string, 0, 4)
	for _, part := range strings.Split(trimmed, ",") {
		code := strings.Trim(strings.TrimSpace(part), `"`)
		if code == "" {
			continue
		}
		roles = append(roles, code)
	}
	return roles
}

// isCustomerSentinelRole 判断是否为顾客哨兵角色（`USER`/`customer`）——
// 它们只是「无员工身份」的标记，绝不能进入角色集合（#2703 R3 负例）。
func isCustomerSentinelRole(code string) bool {
	switch strings.ToLower(strings.TrimSpace(code)) {
	case "user", "customer":
		return true
	default:
		return false
	}
}

// resolveStaffRoleSet 是 #2703 的读侧角色集合解析（唯一出口）：
//
//	users.roles（镜像，非空即权威 #2626 D1）
//	  → 主 membership 的 site_members.roles（多值，仅保留规范码）
//	  → 单值回退链（users.role → sm.role → merchant_members.role，顾客哨兵剔除）
//
// 只读：禁止据此回写镜像（写侧基线见 UpdateUser 的 FilterKnownRoleCodes 基线）。
func resolveStaffRoleSet(mirror []string, siteRoles []string, fallbacks ...string) []string {
	if cleaned := normalizeRoleList(mirror); len(cleaned) > 0 {
		return cleaned
	}
	if cleaned := services.FilterKnownRoleCodes(siteRoles); len(cleaned) > 0 {
		return cleaned
	}
	for _, raw := range fallbacks {
		code := strings.ToLower(strings.TrimSpace(raw))
		if code == "" || isCustomerSentinelRole(code) {
			continue
		}
		return []string{code}
	}
	return []string{}
}

// normalizeTechnicianComboRoles 校验并归一化维修师兼任角色集合（#3678）。
//
// 唯一合法集合（任意顺序输入均归一化为规范顺序，repair_technician 在前）：
//   - ["repair_technician"]
//   - ["repair_technician", "merchant_staff"]
//   - ["repair_technician", "merchant_admin"]
//
// 空集合/缺 repair_technician、merchant_staff 与 merchant_admin 同时出现、
// 含 site_admin/site_member 或未知码 → 返回中文错误串（纯函数，无 IO）。
func normalizeTechnicianComboRoles(roles []string) ([]string, string) {
	set := make(map[string]bool, len(roles))
	order := make([]string, 0, len(roles))
	for _, raw := range roles {
		code := strings.ToLower(strings.TrimSpace(raw))
		if code == "" {
			continue
		}
		if set[code] {
			continue
		}
		set[code] = true
		order = append(order, code)
	}
	if len(order) == 0 || !set[services.RoleRepairTechnician] {
		return nil, "维修师角色集合必须包含 repair_technician"
	}
	for _, code := range order {
		switch code {
		case services.RoleRepairTechnician, services.RoleMerchantStaff, services.RoleMerchantAdmin:
		default:
			return nil, "只允许维修师兼任商户直属员工或商户管理员"
		}
	}
	hasStaff := set[services.RoleMerchantStaff]
	hasAdmin := set[services.RoleMerchantAdmin]
	if hasStaff && hasAdmin {
		return nil, "商户直属员工与商户管理员不能同时兼任"
	}
	desired := []string{services.RoleRepairTechnician}
	if hasStaff {
		desired = append(desired, services.RoleMerchantStaff)
	}
	if hasAdmin {
		desired = append(desired, services.RoleMerchantAdmin)
	}
	return desired, ""
}

// sameRoleSet 比较两个角色码集合是否等价（忽略大小写、空白、顺序、重复）。
func sameRoleSet(a, b []string) bool {
	normalize := func(list []string) map[string]struct{} {
		out := make(map[string]struct{}, len(list))
		for _, raw := range list {
			code := strings.ToLower(strings.TrimSpace(raw))
			if code != "" {
				out[code] = struct{}{}
			}
		}
		return out
	}
	sa, sb := normalize(a), normalize(b)
	if len(sa) != len(sb) {
		return false
	}
	for code := range sa {
		if _, ok := sb[code]; !ok {
			return false
		}
	}
	return true
}

// technicianComboRelationRole 返回维修师兼任组合应写入的 IAM 关系角色（#3678 Rev2）。
//
// 单 OWNER 不变量（beaconiam）：merchant_admin 兼任组合只能写 ADMIN（#2546 D2），
// 除非目标当前已是 OWNER（保持 OWNER，绝不降级）；repair_technician 组合写 STAFF，
// 但目标当前是 OWNER 时不得经兼任通道降级（返回错误文案）。纯函数、无 IO。
func technicianComboRelationRole(primary, currentRelationRole string) (string, string) {
	primary = strings.ToLower(strings.TrimSpace(primary))
	current := strings.ToUpper(strings.TrimSpace(currentRelationRole))
	switch primary {
	case services.RoleMerchantAdmin:
		if current == services.IAMRoleOwner {
			return services.IAMRoleOwner, ""
		}
		return services.IAMRoleAdmin, ""
	case services.RoleRepairTechnician:
		if current == services.IAMRoleOwner {
			return "", "负责人不能通过兼任角色降级，请先使用转让所有权"
		}
		return services.IAMRoleStaff, ""
	default:
		return "", "仅维修师傅支持配置兼任角色"
	}
}

// technicianComboFuncsMatch 判定 IAM 当前功能角色集合是否已收敛到 desired（#3678）。
//
// desired 中每个码都必须存在（大小写不敏感）；当前集合中多余的
// merchant_staff / merchant_admin 视为漂移；其它历史功能角色码忽略、不删除。
func technicianComboFuncsMatch(current, desired []string) bool {
	currentSet := make(map[string]bool, len(current))
	for _, raw := range current {
		if code := strings.ToLower(strings.TrimSpace(raw)); code != "" {
			currentSet[code] = true
		}
	}
	desiredSet := make(map[string]bool, len(desired))
	for _, raw := range desired {
		code := strings.ToLower(strings.TrimSpace(raw))
		if code == "" {
			continue
		}
		desiredSet[code] = true
		if !currentSet[code] {
			return false
		}
	}
	for _, raw := range current {
		code := strings.ToLower(strings.TrimSpace(raw))
		if code != services.RoleMerchantStaff && code != services.RoleMerchantAdmin {
			continue
		}
		if !desiredSet[code] {
			return false
		}
	}
	return true
}

// technicianComboStaleFuncs 返回需要回收的旧兼任功能角色码（#3678）。
//
// 仅返回 current ∩ {merchant_staff, merchant_admin} 且不在 desired 的码；
// 永不返回 repair_technician / site_* / 平台码。
func technicianComboStaleFuncs(current, desired []string) []string {
	desiredSet := make(map[string]bool, len(desired))
	for _, raw := range desired {
		if code := strings.ToLower(strings.TrimSpace(raw)); code != "" {
			desiredSet[code] = true
		}
	}
	out := make([]string, 0, 2)
	seen := make(map[string]bool, 2)
	for _, raw := range current {
		code := strings.ToLower(strings.TrimSpace(raw))
		if code != services.RoleMerchantStaff && code != services.RoleMerchantAdmin {
			continue
		}
		if desiredSet[code] || seen[code] {
			continue
		}
		seen[code] = true
		out = append(out, code)
	}
	return out
}

// syncTechnicianComboIAM 把维修师兼任组合写入 IAM（#3678 Rev2）。
//
// 顺序：① 关系角色不同则更新关系角色；② 合并写功能角色（始终含
// repair_technician）；③ 逐码回收不再需要的旧兼任码。任一步失败尽力补偿回滚到
// 同步前快照，补偿自身失败只记日志；返回原始错误。
func syncTechnicianComboIAM(iamClient *services.IAMClient, token, sub, orgID, currentRole string, currentFuncs []string, desiredRole string, desiredFuncs []string) error {
	relationUpdated := false
	assignSucceeded := false
	removedCodes := make([]string, 0, 2)

	rollback := func() {
		originalSet := make(map[string]bool, len(currentFuncs))
		for _, raw := range currentFuncs {
			originalSet[strings.ToLower(strings.TrimSpace(raw))] = true
		}
		if len(removedCodes) > 0 {
			if err := services.AssignFunctionalRolesWithToken(token, sub, orgID, removedCodes); err != nil {
				log.Printf("[UpdateUser] WARN compensate restore removed functional roles sub=%s org=%s codes=%v: %v", sub, orgID, removedCodes, err)
			}
		}
		if assignSucceeded {
			for _, raw := range desiredFuncs {
				code := strings.ToLower(strings.TrimSpace(raw))
				if code == "" || originalSet[code] {
					continue
				}
				if err := services.RemoveFunctionalRoleWithToken(token, sub, orgID, code); err != nil {
					log.Printf("[UpdateUser] WARN compensate remove added functional role sub=%s org=%s code=%s: %v", sub, orgID, code, err)
				}
			}
		}
		if relationUpdated {
			if err := iamClient.UpdateUserRoleInOrgWithToken(token, orgID, sub, currentRole); err != nil {
				log.Printf("[UpdateUser] WARN compensate restore relation role sub=%s org=%s role=%s: %v", sub, orgID, currentRole, err)
			}
		}
	}

	if strings.TrimSpace(currentRole) != desiredRole {
		if err := iamClient.UpdateUserRoleInOrgWithToken(token, orgID, sub, desiredRole); err != nil {
			return err
		}
		relationUpdated = true
	}
	if err := services.AssignFunctionalRolesWithToken(token, sub, orgID, desiredFuncs); err != nil {
		rollback()
		return err
	}
	assignSucceeded = true
	for _, code := range technicianComboStaleFuncs(currentFuncs, desiredFuncs) {
		if err := services.RemoveFunctionalRoleWithToken(token, sub, orgID, code); err != nil {
			rollback()
			return err
		}
		removedCodes = append(removedCodes, code)
	}
	return nil
}

// normalizeRoleList 去空白 + 小写 + 去重保序（镜像原样保留，含历史码）。
func normalizeRoleList(roles []string) []string {
	cleaned := make([]string, 0, len(roles))
	seen := make(map[string]struct{}, len(roles))
	for _, raw := range roles {
		code := strings.ToLower(strings.TrimSpace(raw))
		if code == "" {
			continue
		}
		if _, ok := seen[code]; ok {
			continue
		}
		seen[code] = struct{}{}
		cleaned = append(cleaned, code)
	}
	return cleaned
}

func (h *UserStaffHandler) UpdateUser(c *gin.Context) {
	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)
	userID := c.Param("id")

	if userID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "user ID is required"})
		return
	}

	db := database.GetDB().WithContext(ctx)

	// #2526：存在性/可见性走人员列表同源判定（零租户存量行不再 404）。
	existingUser, lookup, lookupErr := loadVisibleStaffUser(db, ctx, userID)
	if lookupErr != nil {
		log.Printf("[UpdateUser] ERROR: %v", lookupErr)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to query user: " + lookupErr.Error()})
		return
	}
	switch lookup {
	case staffUserMissing:
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "user not found"})
		return
	case staffUserInvisible:
		log.Printf("[UpdateUser] WARN: invisible staff user=%s actor=%s role=%s tid=%s oid=%s user_role=%s user_tid=%s",
			userID, middleware.GetUserID(ctx), middleware.GetBusinessRole(ctx), tenantID,
			middleware.GetOrgID(ctx), existingUser.Role, existingUser.TenantID)
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "user not found"})
		return
	}

	var req struct {
		Name        string     `json:"name"`
		Phone       string     `json:"phone"`
		Email       string     `json:"email"`
		Position    string     `json:"position"`
		SiteID      *uuid.UUID `json:"site_id"`
		Role        string     `json:"role"`         // #2375：主角色变更（白名单）
		Roles       []string   `json:"roles"`        // #3678：维修师兼任完整集合（nil=未提交；[]=显式空集合→非法）
		OrgNickname *string    `json:"org_nickname"` // #3301：nil = 未提交（不改）；"" = 清除；非空 = 设置
	}

	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err, bindmsg.ScopePerson)})
		return
	}

	// #3301：组织昵称（本商户）校验——必须在任何写之前完成，400 时零写入。
	// 约束：调用方必须有商户租户上下文；≤64 rune；空串 = 清除；纯空白 / 控制字符 / 超长显式拒绝
	// （禁止静默截断）；不写 users.name / users.nickname，不调 IAM。
	orgNickname := ""
	orgNicknameProvided := req.OrgNickname != nil
	if req.OrgNickname != nil {
		if isNilAttribution(tenantID) {
			c.JSON(http.StatusBadRequest, gin.H{
				"code":    40001,
				"error":   "org_nickname_tenant_required",
				"message": "无法确定当前商户，不能设置组织昵称",
			})
			return
		}
		rawOrgNickname := *req.OrgNickname
		orgNickname = strings.TrimSpace(rawOrgNickname)
		hasControl := false
		for _, r := range rawOrgNickname {
			if unicode.IsControl(r) {
				hasControl = true
				break
			}
		}
		if hasControl || (rawOrgNickname != "" && orgNickname == "") {
			c.JSON(http.StatusBadRequest, gin.H{
				"code":    40002,
				"error":   "org_nickname_invalid",
				"message": "组织昵称包含非法字符",
			})
			return
		}
		if utf8.RuneCountInString(orgNickname) > 64 {
			c.JSON(http.StatusBadRequest, gin.H{
				"code":    40002,
				"error":   "org_nickname_too_long",
				"message": "组织昵称最多 64 个字符",
			})
			return
		}
	}

	// Check uniqueness constraints for updated fields
	var conflicts []gin.H

	// Check phone
	if req.Phone != "" && req.Phone != existingUser.Phone {
		var existingUserTemp models.User
		if err := db.Where("tenant_id = ? AND phone = ? AND deleted_at IS NULL AND id != ?", tenantID, req.Phone, userID).First(&existingUserTemp).Error; err == nil {
			conflicts = append(conflicts, gin.H{
				"id":    existingUserTemp.ID,
				"name":  existingUserTemp.Name,
				"phone": existingUserTemp.Phone,
				"email": existingUserTemp.Email,
			})
		}
	}

	// Check email
	if req.Email != "" && req.Email != existingUser.Email {
		var existingUserTemp models.User
		if err := db.Where("tenant_id = ? AND email = ? AND deleted_at IS NULL AND id != ?", tenantID, req.Email, userID).First(&existingUserTemp).Error; err == nil {
			conflicts = append(conflicts, gin.H{
				"id":    existingUserTemp.ID,
				"name":  existingUserTemp.Name,
				"phone": existingUserTemp.Phone,
				"email": existingUserTemp.Email,
			})
		}
	}

	// Return conflicts if any
	if len(conflicts) > 0 {
		c.JSON(http.StatusConflict, gin.H{
			"code":    40900,
			"message": "该手机号/邮箱/用户名已在本平台注册，不能由管理员直接添加；请让本人登录后自助加入（作为员工加入 / 注册为顾客）",
			"data":    conflicts,
		})
		return
	}

	// #2375：角色白名单（禁止提权到商户负责人/平台角色）。
	roleErrors := make([]gin.H, 0)
	// #2816 D1：pending（未激活）账号的角色写入顺延，不进 roleErrors。
	deferredRoles := make([]gin.H, 0)
	newRole := strings.TrimSpace(req.Role)
	if req.Role != "" && newRole == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "role must not be blank"})
		return
	}
	// #3678：roles（维修师兼任完整集合）与单值 role 互斥——必须在任何写入之前拒绝。
	if newRole != "" && req.Roles != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "role 与 roles 不能同时提交"})
		return
	}
	if newRole != "" {
		allowed := map[string]bool{"site_member": true, "site_admin": true, "merchant_staff": true, "repair_technician": true}
		if !allowed[newRole] {
			c.JSON(http.StatusForbidden, gin.H{"code": 40301, "message": "role not allowed: only site_member/site_admin/merchant_staff/repair_technician"})
			return
		}
	}

	// #3678：维修师兼任角色集合校验（全部在 IAM 调用 / DB 写入之前，失败 400 + 零写入）。
	var desiredComboRoles []string
	if req.Roles != nil {
		if req.SiteID != nil {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "维修师兼任角色不支持同时修改归属网点"})
			return
		}
		desired, errMsg := normalizeTechnicianComboRoles(req.Roles)
		if errMsg != "" {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": errMsg})
			return
		}
		isExistingTech := services.ContainsTechnicianRole(existingUser.Role, existingUser.Roles)
		if !isExistingTech {
			scopeTenant := tenantID
			if scopeTenant == "" {
				scopeTenant = existingUser.TenantID
			}
			var techProfileCount int64
			if err := db.Model(&models.TechnicianProfile{}).
				Where("user_id = ? AND tenant_id = ?", existingUser.ID, scopeTenant).
				Count(&techProfileCount).Error; err != nil {
				log.Printf("[UpdateUser] ERROR: technician profile lookup user=%s: %v", userID, err)
				c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "检查维修师傅档案失败，请稍后重试"})
				return
			}
			isExistingTech = techProfileCount > 0
		}
		if !isExistingTech {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "仅维修师傅支持配置兼任角色"})
			return
		}
		targetOrgID, orgErr := effectiveOrgID(db, ctx, existingUser)
		if orgErr != nil {
			log.Printf("[UpdateUser] ERROR: derive target org user=%s: %v", userID, orgErr)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to derive target organization: " + orgErr.Error()})
			return
		}
		isSiteDomain, siteErr := services.IsSiteDomainOrg(db, targetOrgID)
		if siteErr != nil {
			log.Printf("[UpdateUser] ERROR: site-domain check user=%s org=%s: %v", userID, targetOrgID, siteErr)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to resolve target organization domain: " + siteErr.Error()})
			return
		}
		if isSiteDomain {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": services.SiteScopeTechnicianMessage})
			return
		}
		desiredComboRoles = desired
	}

	// #2849 D4/D7：网点域归属的账号不得被改成技师（含 performSiteTransfer 派生行）。
	// 目标组织 = 请求显式网点，或账号当前派生归属；判定复用 services.IsSiteDomainOrg（D7 谓词唯一）。
	// 必须在任何 IAM / 本地写入之前拒绝：否则会先改用户/成员行再报错（半成品状态）。
	if services.ContainsTechnicianRole(newRole, nil) {
		targetOrgID := ""
		if req.SiteID != nil && *req.SiteID != uuid.Nil {
			var targetSite models.Site
			if err := db.Where("id = ? AND tenant_id = ?", req.SiteID.String(), tenantID).First(&targetSite).Error; err == nil {
				targetOrgID = targetSite.OrgID
			}
		} else {
			derivedOrgID, orgErr := effectiveOrgID(db, ctx, existingUser)
			if orgErr != nil {
				log.Printf("[UpdateUser] ERROR: derive target org user=%s: %v", userID, orgErr)
				c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to derive target organization: " + orgErr.Error()})
				return
			}
			targetOrgID = derivedOrgID
		}
		isSiteDomain, siteErr := services.IsSiteDomainOrg(db, targetOrgID)
		if siteErr != nil {
			log.Printf("[UpdateUser] ERROR: site-domain check user=%s org=%s: %v", userID, targetOrgID, siteErr)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to resolve target organization domain: " + siteErr.Error()})
			return
		}
		if isSiteDomain {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": services.SiteScopeTechnicianMessage})
			return
		}
	}

	// Update user
	updates := map[string]interface{}{
		"updated_at": time.Now(),
	}

	if req.Name != "" {
		updates["name"] = req.Name
	}
	if req.Phone != "" {
		updates["phone"] = req.Phone
	}
	if req.Email != "" {
		updates["email"] = req.Email
	}
	if req.Position != "" {
		updates["position"] = req.Position
	}
	if req.SiteID != nil {
		newSiteIDStr := req.SiteID.String()

		if *req.SiteID == uuid.Nil {
			updates["org_id"] = nil

			if existingUser.IAMSub != "" {
				// #3180 D4：清空归属网点与调动同源——以 membership 为唯一权威。
				// 归属缺失（无任何成员关系）时一律拒绝：缓存列可能仍有值，不能拿它去 unbind。
				derivedOrg, hasAttribution, orgErr := membershipAttributionOrg(db, ctx, existingUser.ID, tenantID)
				if orgErr != nil {
					c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to derive current organization: " + orgErr.Error()})
					return
				}
				if !hasAttribution {
					// #2527 R9 / D6：清空归属网点必然要解绑 IAM 组织；归属缺失时
					// 必须显式拒绝，禁止 200 静默跳过解绑（静默吞错是红线）。
					log.Printf("[UpdateUser] WARN: clear site blocked user=%s actor=%s: attribution missing (no active site/merchant membership)",
						userID, middleware.GetUserID(ctx))
					c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "账号归属缺失，请先补全成员关系后再清空归属网点"})
					return
				}
				if cachedOrg := strings.TrimSpace(existingUser.OrgID); !isNilAttribution(cachedOrg) && cachedOrg != derivedOrg {
					log.Printf("[UpdateUser] WARN: attribution drift user=%s users_org=%s membership_org=%s (membership wins)", userID, cachedOrg, derivedOrg)
				}
				iamClient := services.NewIAMClient()
				if err := iamClient.UnbindUserFromOrganization(existingUser.IAMSub, derivedOrg, ""); err != nil {
					c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to unbind user from organization: " + err.Error()})
					return
				}
			}
		} else {
			// #2466 D1/D2/D3/D4/D5/D6：归属网点 = site_members 主行；
			// 同 org 只迁移本地、跨 org 才重绑 IAM；任一 IAM 失败不写本地并尝试补偿。
			var newSite models.Site
			if err := db.Where("id = ? AND tenant_id = ?", newSiteIDStr, tenantID).First(&newSite).Error; err != nil {
				c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "site not found"})
				return
			}
			if newSite.Status != "" && newSite.Status != "active" {
				c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "target site is not active"})
				return
			}
			status, body := performSiteTransfer(c, db, tenantID, userID, existingUser, newSite)
			if status != 0 {
				c.JSON(status, body)
				return
			}
		}
	}

	// #2703：先把 site_members 行（id + roles 集合）读出来 —— 改角色基线必须包含
	// 既有本地集合，否则存量行（users.roles=[]）的镜像基线为空，会丢掉既有功能角色。
	type siteMemberRow struct {
		ID        string
		Role      string
		RolesJSON string
	}
	var siteMemberRows []siteMemberRow
	if err := db.Raw(
		"SELECT id, role, roles::text AS roles_json FROM site_members WHERE user_id = ? AND tenant_id = ? ORDER BY site_id",
		userID, tenantID,
	).Scan(&siteMemberRows).Error; err != nil {
		log.Printf("[UpdateUser] site_members roles load failed user=%s: %v", userID, err)
		roleErrors = append(roleErrors, gin.H{"code": newRole, "error": "load site_members roles: " + err.Error()})
		siteMemberRows = nil
	}

	// #2462 D3：角色未变化时一律视为未变更 —— 不写 users.role、不写域记录、
	// 不触发 IAM 角色同步（此前「只改职位」也会同步并失败）。
	roleChanged := newRole != "" && newRole != existingUser.Role

	// #3678 Rev2：维修师兼任角色集合写入（roles 通道）。校验已在所有写之前完成。
	// 本地镜像未变也要以 IAM 关系快照判定漂移（半同步存量自愈）；IAM 同步失败
	// 必须显式中断且零本地写入 / 零审计（无半同步状态）。
	var comboMirror services.DerivedRoles
	var comboCurrentKnown []string
	comboWriteLocal := false
	comboAudit := false
	if req.Roles != nil {
		comboCurrentKnown = services.FilterKnownRoleCodes(appendUniqueRoles(existingUser.Roles, existingUser.Role))
		localComboChanged := !sameRoleSet(comboCurrentKnown, desiredComboRoles)
		comboMirror = services.DeriveRoles(services.OrgLevelMerchant, "", desiredComboRoles)
		const comboPayloadMessage = "角色权限同步失败，未保存任何更改，请稍后重试"

		if existingUser.IAMSub == "" {
			comboWriteLocal = localComboChanged
			comboAudit = localComboChanged
		} else {
			userToken := services.ExtractUserToken(c)
			iamClient := services.NewIAMClient()
			if pendingActivationGuard(iamClient, existingUser.IAMSub) {
				log.Printf("[UpdateUser] WARN role assignment deferred: pending activation user=%s roles=%v", existingUser.IAMSub, desiredComboRoles)
				if localComboChanged {
					for _, code := range desiredComboRoles {
						deferredRoles = append(deferredRoles, deferredRoleEntry(userID, code))
					}
					comboWriteLocal = true
					comboAudit = true
				}
			} else {
				orgID, orgErr := effectiveOrgID(db, ctx, existingUser)
				if orgErr != nil || orgID == "" {
					if localComboChanged {
						if orgErr != nil {
							log.Printf("[UpdateUser] ERROR derive IAM org user=%s: %v", userID, orgErr)
						} else {
							log.Printf("[UpdateUser] ERROR derive IAM org user=%s: account attribution missing", userID)
						}
						c.JSON(http.StatusBadGateway, gin.H{"code": 50200, "message": comboPayloadMessage})
						return
					}
					log.Printf("[UpdateUser] WARN roles channel skipped user=%s: IAM org unavailable (local unchanged)", userID)
				} else {
					relations, relErr := iamClient.GetUserRelations(existingUser.IAMSub)
					var relation *services.UserOrgRelation
					if relErr == nil {
						for i := range relations {
							if strings.TrimSpace(relations[i].OrgID) == orgID {
								relation = &relations[i]
								break
							}
						}
					}
					if relErr != nil || relation == nil {
						if localComboChanged {
							if relErr != nil {
								log.Printf("[UpdateUser] ERROR load IAM relations user=%s sub=%s org=%s: %v", userID, existingUser.IAMSub, orgID, relErr)
							} else {
								log.Printf("[UpdateUser] ERROR missing IAM relation user=%s sub=%s org=%s", userID, existingUser.IAMSub, orgID)
							}
							c.JSON(http.StatusBadGateway, gin.H{"code": 50200, "message": comboPayloadMessage})
							return
						}
						log.Printf("[UpdateUser] WARN roles channel skipped user=%s: IAM relation unavailable (local unchanged)", userID)
					} else {
						desiredRelationRole, relMsg := technicianComboRelationRole(comboMirror.Primary, relation.Role)
						if relMsg != "" {
							if localComboChanged {
								c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": relMsg})
								return
							}
							log.Printf("[UpdateUser] WARN roles channel skipped user=%s: relation role %s cannot downgrade (local unchanged)", userID, relation.Role)
						} else {
							iamDrifted := !strings.EqualFold(strings.TrimSpace(relation.Role), desiredRelationRole) ||
								!technicianComboFuncsMatch(relation.FunctionalRoles, desiredComboRoles)
							if localComboChanged || iamDrifted {
								if err := syncTechnicianComboIAM(iamClient, userToken, existingUser.IAMSub, orgID,
									relation.Role, relation.FunctionalRoles, desiredRelationRole, desiredComboRoles); err != nil {
									log.Printf("[UpdateUser] ERROR IAM combo sync failed user=%s sub=%s org=%s roles=%v: %v",
										userID, existingUser.IAMSub, orgID, desiredComboRoles, err)
									c.JSON(http.StatusBadGateway, gin.H{"code": 50200, "message": comboPayloadMessage})
									return
								}
								comboWriteLocal = true
								comboAudit = true
							}
						}
					}
				}
			}
		}

		if comboWriteLocal {
			updates["role"] = comboMirror.Primary
			if err := setUserRolesMirror(updates, comboMirror.All); err != nil {
				c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to encode user roles: " + err.Error()})
				return
			}
		}
	}

	if roleChanged {
		// #2647 R8/D3：改角色必须同时刷新多值镜像。IAM 侧是 ADD-only 结果集
		// （UpdateUserRoleInOrgWithToken + AssignRoleTemplateToUserWithToken(newRole)），
		// 不会移除旧功能角色 → 镜像 = 既有镜像 ∪ 新角色；主角色按 D4 优先级派生，
		// 避免 users.role 与 users.roles 分叉（Round 2 失败项 1）。
		baseline := appendUniqueRoles(existingUser.Roles, existingUser.Role)
		for _, row := range siteMemberRows {
			if strings.TrimSpace(row.RolesJSON) == "" {
				continue
			}
			var siteRoles []string
			if err := json.Unmarshal([]byte(row.RolesJSON), &siteRoles); err != nil {
				log.Printf("[UpdateUser] site_members roles parse for baseline failed user=%s site_member=%s: %v", userID, row.ID, err)
				continue
			}
			baseline = appendUniqueRoles(baseline, siteRoles...)
		}
		baseline = appendUniqueRoles(baseline, newRole)
		// #2703：只用规范码入镜像（顾客哨兵 USER / 历史码 STAFF 等不得进集合）。
		union := services.FilterKnownRoleCodes(baseline)
		mirror := services.DeriveRoles("", services.ToIAMRole(newRole), union)
		updates["role"] = mirror.Primary
		// #2647 R7：map Update 绕过 serializer → users.roles 显式 ?::jsonb。
		if err := setUserRolesMirror(updates, mirror.All); err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to encode user roles: " + err.Error()})
			return
		}
		// IAM 同步：失败进 role_errors（不阻断本地更新，D3/#2375）。
		if existingUser.IAMSub != "" {
			// #2527 R5/R7：IAM org 由 membership 派生（users.org_id 缺失时为 nil UUID）。
			orgID, orgErr := effectiveOrgID(db, ctx, existingUser)
			if orgErr != nil {
				roleErrors = append(roleErrors, gin.H{"code": newRole, "error": "derive IAM org: " + orgErr.Error()})
			} else if orgID == "" {
				// 无归属：仍按 #2375 D3 非阻断，但必须可见，且不得把 nil UUID 发给 IAM。
				roleErrors = append(roleErrors, gin.H{"code": newRole, "error": "account attribution missing: IAM role not synced"})
			} else {
				userToken := services.ExtractUserToken(c)
				iamClient := services.NewIAMClient()
				// #2816 D1：pending 账号无 active 关系，update-role / assign 必 404
				// → 顺延（不写 IAM、不产生 role_errors），与成员改角色同口径（#2815）。
				if pendingActivationGuard(iamClient, existingUser.IAMSub) {
					log.Printf("[UpdateUser] WARN role assignment deferred: pending activation user=%s org=%s code=%s", existingUser.IAMSub, orgID, newRole)
					deferredRoles = append(deferredRoles, deferredRoleEntry(userID, newRole))
				} else {
					if err := iamClient.UpdateUserRoleInOrgWithToken(userToken, orgID, existingUser.IAMSub, toIAMRole(newRole)); err != nil {
						roleErrors = append(roleErrors, gin.H{"code": newRole, "error": "update IAM role: " + err.Error()})
					}
					if err := iamClient.AssignRoleTemplateToUserWithToken(userToken, existingUser.IAMSub, orgID, newRole); err != nil {
						roleErrors = append(roleErrors, gin.H{"code": newRole, "error": "assign role template: " + err.Error()})
					}
				}
			}
		}
	}

	// #2526 D4：写库与读路径同源——显式作用域（不按 users.tenant_id 过滤，零租户行
	// 否则会静默 0 行更新），并校验 RowsAffected：0 行必须 50000，禁止「保存成功但没写」。
	upd := db.WithContext(database.ExplicitTenantScopeOnly(ctx)).
		Model(&models.User{}).
		Where("id = ? AND deleted_at IS NULL", userID).
		Updates(updates)
	if upd.Error != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to update user: " + upd.Error.Error()})
		return
	}
	if upd.RowsAffected == 0 {
		log.Printf("[UpdateUser] ERROR: no row updated user=%s actor=%s (rows_affected=0)", userID, middleware.GetUserID(ctx))
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to update user: no row updated"})
		return
	}

	// #2375：本地目标域同步（网点/商户直属）；#2482：改主角色 = 合并角色全集。
	if roleChanged {
		// #2475：roles 是 jsonb，map Update 不走 serializer，必须显式序列化；
		// #2482：逐行合并（不同网点行可有不同 roles），保留其它身份，仅原位替换主角色。
		for _, row := range siteMemberRows {
			var existingRoles []string
			if row.RolesJSON != "" {
				if err := json.Unmarshal([]byte(row.RolesJSON), &existingRoles); err != nil {
					log.Printf("[UpdateUser] site_members roles parse failed user=%s site_member=%s: %v", userID, row.ID, err)
					roleErrors = append(roleErrors, gin.H{"code": newRole, "error": "parse site_members roles: " + err.Error()})
					continue
				}
			}
			// #2703 R4：逐行合并的 oldPrimary 取**该行**的 role —— 不同网点的本地主角色
			// 可能不同（users.role 只是派生全局主角色），用全局值替换会改写错行。
			merged := mergeSiteMemberRoles(existingRoles, row.Role, newRole)
			rolesExpr, rolesErr := siteMemberRolesExpr(merged)
			if rolesErr != nil {
				log.Printf("[UpdateUser] site_members roles encode failed user=%s site_member=%s: %v", userID, row.ID, rolesErr)
				roleErrors = append(roleErrors, gin.H{"code": newRole, "error": "encode site_members roles: " + rolesErr.Error()})
				continue
			}
			if err := db.Model(&models.SiteMember{}).
				Where("id = ?", row.ID).
				Updates(map[string]interface{}{"role": newRole, "roles": rolesExpr}).Error; err != nil {
				log.Printf("[UpdateUser] site_members role sync failed user=%s site_member=%s: %v", userID, row.ID, err)
				roleErrors = append(roleErrors, gin.H{"code": newRole, "error": "sync site_members: " + err.Error()})
			}
		}
		if err := db.Model(&models.MerchantMember{}).
			Where("user_id = ? AND tenant_id = ?", userID, tenantID).
			Update("role", newRole).Error; err != nil {
			log.Printf("[UpdateUser] merchant_members role sync failed user=%s: %v", userID, err)
			roleErrors = append(roleErrors, gin.H{"code": newRole, "error": "sync merchant_members: " + err.Error()})
		}
		writeAuditLog(db, tenantID, middleware.GetUserID(c.Request.Context()), "user.role_update", "user", userID, map[string]interface{}{
			"from": existingUser.Role,
			"to":   newRole,
		})
	}
	// #3678：维修师兼任角色集合审计（roles 通道；不改 site_members / merchant_members 行）。
	if comboAudit {
		writeAuditLog(db, tenantID, middleware.GetUserID(c.Request.Context()), "user.role_update", "user", userID, map[string]interface{}{
			"from":       existingUser.Role,
			"to":         comboMirror.Primary,
			"roles_from": comboCurrentKnown,
			"roles_to":   comboMirror.All,
		})
	}

	// #3301：组织昵称（本商户）写入 + 审计（单事务）。键 = (调用方 tid, userID)。
	// 只写 tenant_user_profiles；不写 users.name / users.nickname，不调 IAM。
	if orgNicknameProvided {
		profileErr := db.Transaction(func(tx *gorm.DB) error {
			var rows []struct {
				Nickname string
			}
			if err := tx.Raw(
				`SELECT nickname FROM tenant_user_profiles WHERE tenant_id = ? AND user_id = ?`,
				tenantID, userID,
			).Scan(&rows).Error; err != nil {
				return err
			}
			oldOrgNickname := ""
			if len(rows) > 0 {
				oldOrgNickname = rows[0].Nickname
			}
			if oldOrgNickname == orgNickname {
				return nil // 幂等：值未变化，不写、不审计
			}
			if orgNickname == "" {
				if err := tx.Exec(
					`DELETE FROM tenant_user_profiles WHERE tenant_id = ? AND user_id = ?`,
					tenantID, userID,
				).Error; err != nil {
					return err
				}
			} else {
				if err := tx.Exec(
					`INSERT INTO tenant_user_profiles (id, tenant_id, user_id, nickname, created_at, updated_at)
					 VALUES (?, ?, ?, ?, now(), now())
					 ON CONFLICT (tenant_id, user_id) DO UPDATE
					 SET nickname = EXCLUDED.nickname, updated_at = now()`,
					uuid.New().String(), tenantID, userID, orgNickname,
				).Error; err != nil {
					return err
				}
			}
			writeAuditLog(tx, tenantID, middleware.GetUserID(ctx), "user.org_nickname_update", "user", userID,
				map[string]interface{}{
					"tenant_id":      tenantID,
					"target_user_id": userID,
					"from":           oldOrgNickname,
					"to":             orgNickname,
				})
			return nil
		})
		if profileErr != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "更新组织昵称失败", "error": profileErr.Error()})
			return
		}
	}

	respData := gin.H{"id": userID}
	if newRole != "" {
		respData["role"] = newRole
	}
	if len(roleErrors) > 0 {
		respData["role_errors"] = roleErrors
	}
	// #2816 D1：pending 账号的角色分配顺延（与 data.role_errors 同层）。
	if len(deferredRoles) > 0 {
		respData["deferred_roles"] = deferredRoles
	}
	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "success",
		"data":    respData,
	})
}

// GetCurrentUser returns the current user's profile
// GET /api/users/me
func (h *UserStaffHandler) GetCurrentUser(c *gin.Context) {
	ctx := c.Request.Context()
	userID := middleware.GetUserID(ctx)

	if userID == "" {
		// Anonymous (#1681 regression): OptionalIAMInterceptor passes through
		// requests without a token; /users/me must not fabricate an empty user
		// object — the frontend relies on a non-20000 code to render the guest
		// state ("注册为会员" entry) instead of a hollow "路人" profile.
		c.JSON(http.StatusUnauthorized, gin.H{
			"code":    40104,
			"message": "not logged in",
		})
		return
	}

	// #2078 (Phase 2): identity lookup must be tenant-scope-immune —
	// self-registered users carry tenant_id=zero-UUID while a staff-context
	// JWT claims the org tenant; addTenantScope would filter the row out.
	db := database.GetDB().WithContext(database.IdentityCtx(ctx))

	var user models.User
	if err := db.Where("iam_sub = ? AND deleted_at IS NULL", userID).First(&user).Error; err != nil {
		// Fallback: try querying by local id (for users whose iam_sub doesn't match JWT sub)
		if err2 := db.Where("id = ? AND deleted_at IS NULL", userID).First(&user).Error; err2 != nil {
			result := gin.H{
				"id":                    userID,
				"needs_credentials":     false,
				"role":                  middleware.GetRole(ctx),
				"business_role":         middleware.GetBusinessRole(ctx),
				"gid":                   middleware.GetGid(ctx),
				"sys_perm":              middleware.GetSysPerm(ctx),
				"cus_perm":              middleware.GetCusPerm(ctx),
				"cus_perm_ext":          middleware.GetCusPermExt(ctx),
				"site_id":               nil,
				"has_unreturned_rental": false,
			}
			var shadowSiteTenant, shadowSiteOrg string
			if orgID := middleware.GetOrgID(ctx); orgID != "" {
				var site models.Site
				if err := db.Where("org_id = ? AND status = ?", orgID, "active").First(&site).Error; err == nil {
					result["site_id"] = site.ID
					result["site_name"] = site.Name
					shadowSiteTenant = site.TenantID
					shadowSiteOrg = site.OrgID
				}
			}
			// #2734：本地无 users 行的影子账号同样按锚集合解析商户名，避免同类症状复现。
			if middleware.GetBusinessRole(ctx) != middleware.BusinessRoleCustomer {
				result["tenant_name"] = resolveMerchantNameByScope(db,
					middleware.GetTenantID(ctx),
					shadowSiteTenant,
					shadowSiteOrg,
					middleware.GetOrgID(ctx),
				)
			}
			c.JSON(http.StatusOK, gin.H{
				"code":    20000,
				"message": "success",
				"data":    result,
			})
			return
		}
	}

	// #1983 阶段 2：余额 = 未过期批次 SUM（users.promo_points 快照已废弃）。
	promoBalance, _ := services.GetUserPointsBalance(db, user.ID)
	idVerifyStatus, idVerifyRejectReason := deriveIdVerifyStatusAndReason(db, &user)    // #3486: 同源派生状态+驳回原因
	secondDocStatus, secondDocRejectReason := deriveSecondDocStatusAndReason(db, &user) // #3518: 第二证件状态/原因（独立于五态）
	identityScenario, identitySubstate, identityScenarioCopy := deriveIdentityScenario(db, &user)

	result := gin.H{
		"id":                    user.ID,
		"username":              user.Username,
		"name":                  user.Name,
		"nickname":              user.Nickname,
		"phone":                 user.Phone,
		"email":                 user.Email,
		"avatar":                user.AvatarURL,
		"position":              user.Position,
		"force_password_change": user.ForcePasswordChange,
		"role":                  middleware.GetRole(ctx),
		"business_role":         middleware.GetBusinessRole(ctx),
		"gid":                   middleware.GetGid(ctx),
		"sys_perm":              middleware.GetSysPerm(ctx),
		"cus_perm":              middleware.GetCusPerm(ctx),
		"cus_perm_ext":          middleware.GetCusPermExt(ctx),
		"site_id":               nil,
		"membership_level_id":   user.MembershipLevelID,
		"total_spending":        user.TotalSpending,
		"promo_points":          promoBalance,
		"id_photo_front":        h.resolveIdPhotoURL(ctx, user.IdPhotoFront),
		"id_photo_back":         h.resolveIdPhotoURL(ctx, user.IdPhotoBack),
		"id_photo_other":        h.resolveIdPhotoURL(ctx, user.IdPhotoOther),
		"id_photo_other_type":   user.IdPhotoOtherType, // #1807: 第三证件类型
		// #2057 审计 H1（修复）：前端 EditProfile 预填依赖，须返回；
		// 返回原始存储键（与提交载荷一致）；审核端展示另行经 resolveSelfieURL 解析。
		"intro_letter_url":        user.IntroLetterURL,
		"id_photo_other_verified": user.IdPhotoOtherVerified, // #1924: 第二证件认证态（审计顺带补齐）
		"real_name":               user.RealName,
		"id_card_no":              maskIdCardNo(user.IdCardNo),
		"face_verified":           user.FaceVerified,
		"face_verified_at":        user.FaceVerifiedAt,
		"face_verify_method":      user.FaceVerifyMethod,
		"id_verify_status":        idVerifyStatus,       // #1789 T1: 五态派生
		"id_verify_reject_reason": idVerifyRejectReason, // #3486: 仅 rejected 非空
		// #3876: 2027-01-01 五场景（1..5）与 2a/2b/2c 子态 + 前端文案键。
		"identity_scenario":          identityScenario,
		"identity_scenario_substate": identitySubstate,
		"identity_scenario_copy":     identityScenarioCopy,
		// #3518: 第二证件独立状态（none/pending/approved/rejected/unverified）
		// 与驳回原因；不改变 id_verify_status 五态。
		"id_photo_other_status":        secondDocStatus,
		"id_photo_other_reject_reason": secondDocRejectReason,
	}
	// #3561: expose whether the user has an unreturned rental order so the
	// mobile EditProfile can warn/block deletion before sending DELETE. Read
	// failures degrade to false here (does not block profile reads); DELETE/PUT
	// handlers fail closed with the shared guard.
	hasUnreturnedRental, rentalErr := userHasUnreturnedRental(db, user.ID)
	if rentalErr != nil {
		log.Printf("[GetCurrentUser] check unreturned rental failed for %s: %v", user.ID, rentalErr)
		hasUnreturnedRental = false
	}
	result["has_unreturned_rental"] = hasUnreturnedRental
	// #3161: expose the latest primary-identity invalidation fact. Only query
	// for users who are not verified (verified users take zero extra queries).
	var identityInvalidatedAt interface{}
	var identityInvalidationReason interface{}
	if !user.FaceVerified {
		if invalidatedAt, reason, ok := latestIdentityInvalidation(db, user.ID); ok {
			identityInvalidatedAt = invalidatedAt.UTC().Format(time.RFC3339)
			identityInvalidationReason = reason
		}
	}
	result["identity_invalidated_at"] = identityInvalidatedAt
	result["identity_invalidation_reason"] = identityInvalidationReason

	// Resolve membership level name
	if user.MembershipLevelID != nil {
		var level models.MembershipLevel
		if err := db.Where("id = ?", *user.MembershipLevelID).First(&level).Error; err == nil {
			result["membership_level_name"] = level.Name
		}
	}

	// Sync shadow user data from IAM
	iamClient := services.NewIAMClient()
	if user.IsShadow {
		if iamUser, err := iamClient.GetUser(user.IAMSub); err == nil && iamUser != nil {
			updates := map[string]interface{}{}
			if iamUser.Name != "" {
				updates["name"] = iamUser.Name
				result["name"] = iamUser.Name
			}
			if iamUser.Email != "" {
				updates["email"] = iamUser.Email
				result["email"] = iamUser.Email
			}
			if iamUser.Phone != "" {
				updates["phone"] = iamUser.Phone
				result["phone"] = iamUser.Phone
			}
			if iamUser.Username != "" {
				updates["username"] = iamUser.Username
				result["username"] = iamUser.Username
				user.Username = iamUser.Username
			}
			if len(updates) > 0 {
				updates["is_shadow"] = false
				db.Model(&user).Updates(updates)
			}
		}
	}

	// #2449: resolve the current site by JWT org context (IAM login context).
	// Customer context (oid empty) => no site; do not fall back to the first row.
	var memberSite struct {
		SiteID       string
		SiteName     string
		SiteTenantID string
		SiteOrgID    string
	}
	loadSite := func(query *gorm.DB) bool {
		return query.Select("site_members.site_id, sites.name as site_name, sites.tenant_id as site_tenant_id, sites.org_id as site_org_id").
			Joins("JOIN sites ON sites.id = site_members.site_id").
			Where("site_members.user_id = ? AND sites.status = ?", user.ID, "active").
			Order("sites.created_at ASC").
			First(&memberSite).Error == nil && memberSite.SiteID != ""
	}
	if oid := middleware.GetOrgID(ctx); oid != "" {
		matched := loadSite(db.Table("site_members").Where("sites.org_id = ?", oid))
		if !matched {
			var activeCount int64
			db.Table("site_members").
				Joins("JOIN sites ON sites.id = site_members.site_id").
				Where("site_members.user_id = ? AND sites.status = ?", user.ID, "active").
				Count(&activeCount)
			if activeCount == 1 {
				matched = loadSite(db.Table("site_members"))
			} else if activeCount > 1 {
				log.Printf("[GetCurrentUser] site_context_unresolved user=%s oid=%s active_sites=%d", user.ID, oid, activeCount)
			}
		}
		if matched {
			result["site_id"] = memberSite.SiteID
			result["site_name"] = memberSite.SiteName
		}
	}

	// Merchant (tenant) name for staff org context (P-02): shown as a small
	// tag next to the nickname in the profile page.
	// #2734: 解析键曾是 merchants.tenant_id（平台级 IAM 租户，多商户共享），组织级登录
	// （JWT tid = 网点组织）恒查不到 → 徽标永远缺商户名段；共享租户还会取到他人商户名。
	// 现在按锚集合解析（JWT tid/oid + users.tenant_id + 站点 sites.tenant_id/org_id），
	// 解析器见 merchant_name_resolve.go（0 行/歧义 → ""）。
	merchantScopes := []string{
		middleware.GetTenantID(ctx),
		user.TenantID,
		memberSite.SiteTenantID,
		memberSite.SiteOrgID,
		middleware.GetOrgID(ctx),
	}
	merchantName := resolveMerchantNameByScope(db, merchantScopes...)
	// D2：员工上下文恒定输出该键（解析不到 = ""），顾客上下文不输出（保持既有契约）。
	if middleware.GetBusinessRole(ctx) != middleware.BusinessRoleCustomer {
		result["tenant_name"] = merchantName
	}

	// Fetch email confirmation timestamps from IAM
	if sentAt, confirmedAt, err := iamClient.GetUserEmailStatus(user.IAMSub); err == nil {
		result["email_sent_at"] = sentAt
		result["email_confirmed_at"] = confirmedAt
	}

	// #2446: P2 credential prompt (username auto = phone or missing).
	// #3546: expose the prompt only in staff contexts; pure customers always get false.
	result["needs_credentials"] = middleware.GetBusinessRole(ctx) != middleware.BusinessRoleCustomer &&
		needsCredentialsSetup(&user)

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "success",
		"data":    result,
	})
}

// resolveIdPhotoURL converts a stored storage key into an accessible URL.
// 统一走 resolveMediaURL（防历史双前缀脏值 404，#1807）。
func (h *UserStaffHandler) resolveIdPhotoURL(ctx context.Context, key *string) string {
	return resolveMediaURL(ctx, key)
}

// maskIdCardNo returns a masked version of the ID card number: first 3 + last 4 digits visible.
// e.g. "110101199001011234" → "110***********1234"
func maskIdCardNo(idCardNo *string) *string {
	if idCardNo == nil || len(*idCardNo) < 8 {
		return idCardNo
	}
	s := *idCardNo
	masked := s[:3] + "***********" + s[len(s)-4:]
	return &masked
}

// ResendEmailConfirmation POST /api/users/me/resend-email-confirmation
func (h *UserStaffHandler) ResendEmailConfirmation(c *gin.Context) {
	ctx := c.Request.Context()
	userID := middleware.GetUserID(ctx)

	iamClient := services.NewIAMClient()
	if err := iamClient.ResendEmailConfirmation(userID); err != nil {
		log.Printf("[ResendEmailConfirmation] Failed for %s: %v", userID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to resend confirmation email"})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "success",
	})
}

// UpdateCurrentUser PUT /api/users/me
func (h *UserStaffHandler) UpdateCurrentUser(c *gin.Context) {
	ctx := c.Request.Context()
	userID := middleware.GetUserID(ctx)
	tenantID := middleware.GetTenantID(ctx)

	var req struct {
		Name             string  `json:"name"`
		Nickname         string  `json:"nickname"`
		Username         string  `json:"username"`
		Phone            string  `json:"phone"`
		Email            string  `json:"email"`
		Password         string  `json:"password"`
		IdPhotoFront     *string `json:"id_photo_front"`
		IdPhotoBack      *string `json:"id_photo_back"`
		IdPhotoOther     *string `json:"id_photo_other"`
		IdPhotoOtherType *string `json:"id_photo_other_type"` // #3562: user-selected second-doc type
		RealName         *string `json:"real_name"`
		IdCardNo         *string `json:"id_card_no"`
		// #2992：可选的目标身份声明。写凭据（username/password）时与会话
		// sub 比对，不一致即拒绝；纯资料更新忽略该字段。
		ExpectIAMSub string `json:"expect_iam_sub"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}

	// #2992：凭据写入必须声明目标身份。合并成功后客户端可能残留**他人**的
	// token（事故：合并成功页「设置登录账号」把用户名/密码写进第三个账户）。
	// 约束：expect_iam_sub 非空且与会话 sub 不一致 → 403/40304，不调 IAM、
	// 不写本地，只落审计（Issue 期望 2「命中非目标账户应 403 且可观测」）。
	// 无声明（空）保持既有单会话语义，仅改资料时不校验（D3）。
	hasUsername := strings.TrimSpace(req.Username) != ""
	hasPassword := req.Password != ""
	expectSub := strings.TrimSpace(req.ExpectIAMSub)
	if (hasUsername || hasPassword) && expectSub != "" && !strings.EqualFold(expectSub, userID) {
		log.Printf("[UpdateCurrentUser] identity mismatch session_sub=%s expect_sub=%s has_username=%t has_password=%t",
			userID, expectSub, hasUsername, hasPassword)
		identityDB := database.GetDB().WithContext(database.IdentityCtx(ctx))
		auditTenantID := strings.TrimSpace(tenantID)
		if auditTenantID == "" {
			// 顾客上下文无 tid：回退本地缓存行（同一 iam_sub 唯一）。
			var row models.User
			if err := identityDB.Select("tenant_id").Where("iam_sub = ?", userID).First(&row).Error; err == nil {
				auditTenantID = strings.TrimSpace(row.TenantID)
			}
		}
		if auditTenantID == "" {
			// audit_logs.tenant_id 是 `uuid not null`：空串会 22P02 插入失败，
			// 审计静默丢失 → 可观测性落空。零 UUID 兜底。
			auditTenantID = uuid.Nil.String()
		}
		writeAuditLog(identityDB, auditTenantID, userID, "user.credentials_identity_mismatch", "user", userID,
			map[string]interface{}{
				"expect_iam_sub": expectSub,
				"has_username":   hasUsername,
				"has_password":   hasPassword,
			})
		c.JSON(http.StatusForbidden, gin.H{
			"code":    40304,
			"message": "当前登录的账号不是目标账号，请重新登录后再设置",
		})
		return
	}

	callbackURL := fmt.Sprintf("https://%s/api/iam/confirmation-callback", c.Request.Host)

	var nicknamePtr *string
	if req.Nickname != "" {
		nicknamePtr = &req.Nickname
	}
	var usernamePtr *string
	if trimmed := strings.TrimSpace(req.Username); trimmed != "" {
		if !reUsername.MatchString(trimmed) {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "用户名需为 4-32 位字母、数字或下划线"})
			return
		}
		usernamePtr = &trimmed
	}
	if req.Password != "" {
		if err := validatePassword(req.Password); err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": err.Error()})
			return
		}
	}
	db := database.GetDB().WithContext(database.IdentityCtx(ctx))

	// 当前用户现值（#1807：identityChanged 需与现值比较——顾客保存资料时
	// 会原样提交已上传的 id_photo_front/back，仅"值变化"才算身份信息变更，
	// 否则误作废 pending 核身批次）。
	// #3561: load before IAM UpdateUser so clearing an existing front/back can
	// be rejected with zero side effects (no IAM call, no local write).
	var currentUser models.User
	if err := db.Select("id, tenant_id, face_verified, face_verify_method, real_name, id_card_no, id_photo_front, id_photo_back, id_photo_other, id_photo_other_verified, id_photo_other_type").
		Where("iam_sub = ?", userID).First(&currentUser).Error; err != nil {
		log.Printf("[UpdateCurrentUser] load current user failed for %s: %v", userID, err)
	}
	if currentUser.ID != "" &&
		(nextClearsExistingPhoto(currentUser.IdPhotoFront, req.IdPhotoFront) ||
			nextClearsExistingPhoto(currentUser.IdPhotoBack, req.IdPhotoBack)) {
		if !guardUnreturnedRentalForDelete(c, db, currentUser.ID, "UpdateCurrentUser") {
			return
		}
	}
	// #3562/#2435: 第二证件类型校验（零副作用，先于 IAM 更新）。
	// - 非法枚举 → 40002；
	// - 已有第二证件照时不允许清空类型 → 40002；
	// - 已认证（id_photo_other_verified=true）且类型变化 → 40903（须替换照片重审）。
	if req.IdPhotoOtherType != nil {
		nextType := strings.TrimSpace(*req.IdPhotoOtherType)
		if nextType != "" && !validSecondDocType(nextType) {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "id_photo_other_type 需为 student/teacher/work/other"})
			return
		}
		currentType := ""
		if currentUser.IdPhotoOtherType != nil {
			currentType = strings.TrimSpace(*currentUser.IdPhotoOtherType)
		}
		hasOtherPhoto := currentUser.IdPhotoOther != nil && strings.TrimSpace(*currentUser.IdPhotoOther) != ""
		if req.IdPhotoOther != nil && normalizeMediaKey(*req.IdPhotoOther) == "" {
			hasOtherPhoto = false
		}
		if nextType == "" && hasOtherPhoto {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "id_photo_other_type 必填且需为 student/teacher/work/other"})
			return
		}
		if currentUser.IdPhotoOtherVerified && nextType != currentType {
			c.JSON(http.StatusConflict, gin.H{"code": 40903, "message": "第二证件类型已认证，用户不可修改"})
			return
		}
	}

	iamClient := services.NewIAMClient()
	iamReq := &services.UpdateUserRequest{
		Name:        req.Name,
		Nickname:    nicknamePtr,
		Username:    usernamePtr,
		Email:       req.Email,
		Phone:       req.Phone,
		Password:    req.Password,
		CallbackURL: callbackURL,
		OperatorID:  userID,
	}

	if err := iamClient.UpdateUser(userID, iamReq); err != nil {
		log.Printf("[UpdateCurrentUser] IAM UpdateUser failed for %s: %v", userID, err)
		// #2992 D4：冲突文案统一走 iamConflictField（"check the neighbors"：
		// 旧实现只把 username 冲突中文化，email/phone 会把 IAM 英文原文透传给用户）。
		// 仅 409 归一到三类中文冲突提示；其它 IAM 失败保留原始错误，避免掩盖真实原因。
		msg := err.Error()
		var httpErr *services.IAMClientHTTPError
		isConflict := errors.As(err, &httpErr) && httpErr.Status == http.StatusConflict
		if isConflict {
			switch iamConflictField(err) {
			case "username":
				msg = "用户名已被占用，请换一个"
			case "email":
				msg = "邮箱已被占用，请换一个"
			case "phone":
				msg = "手机号已被占用，请换一个"
			default:
				msg = "资料与已有账号冲突，请检查用户名/邮箱/手机号"
			}
		}
		c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": msg})
		return
	}
	localUpdates := map[string]interface{}{}
	if usernamePtr != nil {
		localUpdates["username"] = *usernamePtr
	}
	if req.Password != "" {
		localUpdates["force_password_change"] = false
	}
	if req.Name != "" {
		localUpdates["name"] = req.Name
	}
	if req.Phone != "" {
		localUpdates["phone"] = req.Phone
	}
	if req.Nickname != "" {
		localUpdates["nickname"] = req.Nickname
	}
	// #3562: 未认证时类型变化写入（归一化 trim）；已认证改类型已在 IAM 调用前拦截。
	if req.IdPhotoOtherType != nil {
		nextType := strings.TrimSpace(*req.IdPhotoOtherType)
		currentType := ""
		if currentUser.IdPhotoOtherType != nil {
			currentType = strings.TrimSpace(*currentUser.IdPhotoOtherType)
		}
		if nextType != currentType {
			localUpdates["id_photo_other_type"] = nextType
		}
	}
	// #1807: 证件照按归一化 key 比较（库值可能是 URL/双前缀脏数据，
	// users/me 返回的 URL 回传后同值重提交必须不算变更，否则误作废批次）。
	// 写入时归一化为纯 key。
	idPhotoFrontChanged := false
	idPhotoBackChanged := false
	frontHadValue := false
	backHadValue := false
	frontCleared := false
	backCleared := false
	if req.IdPhotoFront != nil {
		cur := ""
		if currentUser.IdPhotoFront != nil {
			cur = *currentUser.IdPhotoFront
		}
		next := normalizeMediaKey(*req.IdPhotoFront)
		if normalizeMediaKey(cur) != next {
			localUpdates["id_photo_front"] = next
			idPhotoFrontChanged = true
			if normalizeMediaKey(cur) != "" {
				frontHadValue = true
			}
			frontCleared = next == ""
		}
	}
	if req.IdPhotoBack != nil {
		cur := ""
		if currentUser.IdPhotoBack != nil {
			cur = *currentUser.IdPhotoBack
		}
		next := normalizeMediaKey(*req.IdPhotoBack)
		if normalizeMediaKey(cur) != next {
			localUpdates["id_photo_back"] = next
			idPhotoBackChanged = true
			if normalizeMediaKey(cur) != "" {
				backHadValue = true
			}
			backCleared = next == ""
		}
	}
	// #3876: second-document photo change/clear via PUT /api/users/me.
	idPhotoOtherChanged := false
	otherHadValue := false
	otherCleared := false
	if req.IdPhotoOther != nil {
		curOther := ""
		if currentUser.IdPhotoOther != nil {
			curOther = *currentUser.IdPhotoOther
		}
		nextOther := normalizeMediaKey(*req.IdPhotoOther)
		if normalizeMediaKey(curOther) != nextOther {
			localUpdates["id_photo_other"] = nextOther
			idPhotoOtherChanged = true
			if normalizeMediaKey(curOther) != "" {
				otherHadValue = true
			}
			otherCleared = nextOther == ""
		}
	}
	// #3161/#3887: replacing/removing a side that already had a photo, or
	// re-uploading while face_verified=true (old column empty), invalidates the
	// previous real-name verification.
	frontInvalidated := idPhotoFrontChanged && (frontHadValue || currentUser.FaceVerified)
	backInvalidated := idPhotoBackChanged && (backHadValue || currentUser.FaceVerified)
	if frontInvalidated || backInvalidated {
		localUpdates["face_verified"] = false
		localUpdates["face_verified_at"] = nil
		localUpdates["face_verify_method"] = nil
	}
	realNameChanged := req.RealName != nil && (currentUser.RealName == nil || *currentUser.RealName != *req.RealName)
	if realNameChanged {
		localUpdates["real_name"] = *req.RealName
		if currentUser.FaceVerified {
			localUpdates["face_verified"] = false
			localUpdates["face_verified_at"] = nil
			localUpdates["face_verify_method"] = nil
		}
	}
	idCardNoChanged := false
	if req.IdCardNo != nil {
		if !idCardRegex.MatchString(*req.IdCardNo) {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "invalid id_card_no format, must be 18 digits (last may be X)"})
			return
		}
		if currentUser.IdCardNo == nil || *currentUser.IdCardNo != *req.IdCardNo {
			localUpdates["id_card_no"] = *req.IdCardNo
			idCardNoChanged = true
			// If user was previously verified, changing id_card_no invalidates verification (#1787).
			if currentUser.FaceVerified {
				localUpdates["face_verified"] = false
				localUpdates["face_verified_at"] = nil
				localUpdates["face_verify_method"] = nil
			}
		}
	}
	// #1789 T1 R2 C4: 信息变更（real_name/id_card_no）作废 pending 人脸批次——
	// 防止员工审核基于旧身份信息提交的批次。事务内完成。
	// #1807: 仅"值实际变化"时判定变更（归一化比较，同值重提交不算，避免误作废）。
	// #3517: 证件照变化单独由 invalidatePrimaryIdentity 作废非 second_doc 人脸批次；
	// 信息变化只作废人脸批次（second_doc 独立保留），不再无条件拒绝全部 pending。
	identityChanged := realNameChanged || idCardNoChanged ||
		idPhotoFrontChanged || idPhotoBackChanged || idPhotoOtherChanged
	primaryInvalidated := false
	secondDocChanged := false
	if identityChanged {
		if len(localUpdates) > 0 {
			var purgeTaskIDs []string
			if err := db.Transaction(func(tx *gorm.DB) error {
				var localUser models.User
				if err := tx.Select("id").Where("iam_sub = ?", userID).First(&localUser).Error; err != nil {
					return err
				}
				frontArchived := false
				backArchived := false
				if idPhotoFrontChanged && frontHadValue {
					verb := "changed"
					if frontCleared {
						verb = "deleted"
					}
					if currentUser.IdPhotoFront != nil {
						if _, err := services.ArchiveIdentityPhotoTx(tx, localUser.ID, "front", *currentUser.IdPhotoFront, "id_photo_front_"+verb, time.Now()); err != nil {
							return err
						}
						frontArchived = true
					}
				}
				if idPhotoBackChanged && backHadValue {
					verb := "changed"
					if backCleared {
						verb = "deleted"
					}
					if currentUser.IdPhotoBack != nil {
						if _, err := services.ArchiveIdentityPhotoTx(tx, localUser.ID, "back", *currentUser.IdPhotoBack, "id_photo_back_"+verb, time.Now()); err != nil {
							return err
						}
						backArchived = true
					}
				}
				if idPhotoOtherChanged && otherHadValue && currentUser.IdPhotoOther != nil {
					verb := "changed"
					if otherCleared {
						verb = "deleted"
					}
					if _, err := services.ArchiveIdentityPhotoTx(tx, localUser.ID, "other", *currentUser.IdPhotoOther, "id_photo_other_"+verb, time.Now()); err != nil {
						return err
					}
				}
				if realNameChanged || idCardNoChanged {
					if !frontArchived && currentUser.IdPhotoFront != nil && strings.TrimSpace(*currentUser.IdPhotoFront) != "" {
						if _, err := services.ArchiveIdentityPhotoTx(tx, localUser.ID, "front", *currentUser.IdPhotoFront, "identity_info_changed", time.Now()); err != nil {
							return err
						}
					}
					if !backArchived && currentUser.IdPhotoBack != nil && strings.TrimSpace(*currentUser.IdPhotoBack) != "" {
						if _, err := services.ArchiveIdentityPhotoTx(tx, localUser.ID, "back", *currentUser.IdPhotoBack, "identity_info_changed", time.Now()); err != nil {
							return err
						}
					}
				}
				if err := tx.Model(&models.User{}).Where("iam_sub = ?", userID).Updates(localUpdates).Error; err != nil {
					return err
				}
				if frontInvalidated || backInvalidated {
					auditTenant := currentUser.TenantID
					if auditTenant == "" {
						auditTenant = middleware.GetTenantID(ctx)
					}
					if frontInvalidated {
						frontVerb := "changed"
						if frontCleared {
							frontVerb = "deleted"
						}
						ids, err := invalidatePrimaryIdentity(tx, localUser.ID, auditTenant, "front", frontVerb, currentUser.FaceVerified)
						if err != nil {
							return err
						}
						purgeTaskIDs = append(purgeTaskIDs, ids...)
					}
					if backInvalidated {
						backVerb := "changed"
						if backCleared {
							backVerb = "deleted"
						}
						ids, err := invalidatePrimaryIdentity(tx, localUser.ID, auditTenant, "back", backVerb, currentUser.FaceVerified)
						if err != nil {
							return err
						}
						purgeTaskIDs = append(purgeTaskIDs, ids...)
					}
					primaryInvalidated = true
				}
				if idPhotoOtherChanged {
					secondDocChanged = true
					auditTenant := currentUser.TenantID
					if auditTenant == "" {
						auditTenant = middleware.GetTenantID(ctx)
					}
					if otherCleared {
						if err := onSecondDocDeletedTx(tx, localUser.ID, auditTenant); err != nil {
							return err
						}
					} else {
						effType := ""
						if req.IdPhotoOtherType != nil {
							effType = strings.TrimSpace(*req.IdPhotoOtherType)
						} else if currentUser.IdPhotoOtherType != nil {
							effType = strings.TrimSpace(*currentUser.IdPhotoOtherType)
						}
						if err := onSecondDocReplacedTx(tx, localUser.ID, auditTenant, effType); err != nil {
							return err
						}
					}
				}
				if realNameChanged || idCardNoChanged {
					if err := rejectPendingFaceBatches(tx, localUser.ID, identityInfoInvalidatedBatchRejectReason); err != nil {
						return err
					}
				}
				if !primaryInvalidated && (idPhotoFrontChanged || idPhotoBackChanged) {
					if err := clearReviewTokenTx(tx, localUser.ID); err != nil {
						return err
					}
				}
				// #3836: no kind=identity requeue after a primary ID photo change;
				// a fresh face capture is required before re-verification.
				return nil
			}); err != nil {
				log.Printf("[UpdateCurrentUser] identity change transaction failed for %s: %v", userID, err)
				c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "资料保存失败，请重试"})
				return
			}
			purgeIdentityMediaTasks(purgeTaskIDs)
			if primaryInvalidated && currentUser.ID != "" {
				auditTenant := currentUser.TenantID
				if auditTenant == "" {
					auditTenant = middleware.GetTenantID(ctx)
				}
				notifyPrimaryIdentityInvalidated(db, auditTenant, currentUser.ID)
			}
			if secondDocChanged && otherHadValue && currentUser.ID != "" {
				auditTenant := currentUser.TenantID
				if auditTenant == "" {
					auditTenant = middleware.GetTenantID(ctx)
				}
				notifySecondDocInvalidated(db, auditTenant, currentUser.ID)
			}
			localUpdates = nil // 事务已提交全部更新
		}
	}
	if len(localUpdates) > 0 {
		// Customers (USER) carry no tenant in JWT (oid/tid empty). Filtering
		// by tenant_id = '' produces SQLSTATE 22P02 (empty string → uuid).
		// Match by iam_sub only; tenant_id is unique per iam_sub for the
		// local cache. Check the error — a swallowed update failure would
		// return success to the client while the cache keeps stale values.
		q := db.Model(&models.User{}).Where("iam_sub = ?", userID)
		if tenantID != "" {
			q = q.Where("tenant_id = ?", tenantID)
		}
		if err := q.Updates(localUpdates).Error; err != nil {
			log.Printf("[UpdateCurrentUser] local update failed for %s: %v", userID, err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "资料保存失败，请重试"})
			return
		}
	}

	emailChanged := req.Email != ""
	responseData := gin.H{
		"status": "success",
	}
	if req.Password != "" {
		// IAM bumps token_version on password change; client must re-login.
		responseData["relogin"] = true
	}
	if req.IdPhotoOtherType != nil {
		responseData["id_photo_other_type"] = strings.TrimSpace(*req.IdPhotoOtherType)
	}
	if usernamePtr != nil {
		responseData["username"] = *usernamePtr
		phoneForCheck := strings.TrimSpace(currentUser.Phone)
		if phoneForCheck == "" {
			phoneForCheck = strings.TrimSpace(req.Phone)
		}
		responseData["needs_credentials"] = strings.TrimSpace(*usernamePtr) == "" ||
			(phoneForCheck != "" && strings.TrimSpace(*usernamePtr) == phoneForCheck)
	}
	if emailChanged {
		responseData["email_confirmation"] = "pending"
		responseData["message"] = "Email change requires confirmation. IAM will send a confirmation email."
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "success",
		"data":    responseData,
	})
}

// CheckUserExists checks if a user exists by phone/email/username
// GET /api/users/check
func (h *UserStaffHandler) CheckUserExists(c *gin.Context) {
	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)

	phone := c.Query("phone")
	email := c.Query("email")
	username := c.Query("username")

	if phone == "" && email == "" && username == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "phone, email, or username is required"})
		return
	}

	db := database.GetDB().WithContext(ctx)
	// #3886：本接口按 #2428 为平台级全局查重。IAMInterceptor 会把请求租户写入
	// database.SetTenantID，GORM 的 addTenantScope 会据此追加 users.tenant_id =
	// 请求租户，导致跨租户/零租户（自注册 USER）用户被过滤成 0 行。查询必须显式
	// 关闭自动租户作用域；请求租户仍保留在 middleware.ContextKeyTenantID 用于
	// same_tenant 判定。
	scopeDB := db.WithContext(database.ExplicitTenantScopeOnly(ctx))
	var orClauses []string
	var args []interface{}
	if phone != "" {
		orClauses = append(orClauses, "phone = ?")
		args = append(args, phone)
	}
	if email != "" {
		orClauses = append(orClauses, "email = ?")
		args = append(args, email)
	}
	if username != "" {
		orClauses = append(orClauses, "username = ?")
		args = append(args, username)
	}
	query := "deleted_at IS NULL AND (" + strings.Join(orClauses, " OR ") + ")"

	var users []models.User
	if err := scopeDB.Where(query, args...).Find(&users).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to query user: " + err.Error()})
		return
	}

	conflictList := make([]gin.H, 0, len(users)+1)
	for _, u := range users {
		// #2734：商户名按组织锚解析（同一租户多商户时歧义 → ""），避免取到任意/他人商户名。
		merchantName := resolveMerchantNameByScope(scopeDB, u.TenantID, u.OrgID)
		conflictList = append(conflictList, gin.H{
			"id": u.ID, "name": u.Name,
			"username_masked": services.MaskUsername(u.Username),
			"phone_masked":    services.MaskPhone(u.Phone),
			"email_masked":    services.MaskEmail(u.Email),
			"same_tenant":     u.TenantID == tenantID,
			"merchant_name":   merchantName,
			"source":          "local",
			"matched_fields":  services.MatchIdentifier(u.Phone, u.Email, u.Username, phone, email, username),
		})
	}

	// 本地无命中 → IAM 命名空间兜底（active 用户；失败降级本地）。
	if len(conflictList) == 0 {
		if iamUsers, err := services.NewIAMClient().ListUsers(); err == nil {
			for _, u := range iamUsers {
				if u.Status == "inactive" || u.Status == "deleted" {
					continue
				}
				fields := services.MatchIdentifier(u.Phone, u.Email, u.Username, phone, email, username)
				if len(fields) == 0 {
					continue
				}
				conflictList = append(conflictList, gin.H{
					"id": u.ID, "name": u.Name,
					"username_masked": services.MaskUsername(u.Username),
					"phone_masked":    services.MaskPhone(u.Phone),
					"email_masked":    services.MaskEmail(u.Email),
					"same_tenant":     false,
					"merchant_name":   "",
					"source":          "iam",
					"matched_fields":  fields,
				})
			}
		} else {
			log.Printf("[CheckUserExists] IAM fallback failed: %v", err)
		}
	}

	if len(conflictList) == 0 {
		c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "user not found", "data": gin.H{"exists": false}})
		return
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "success", "data": gin.H{
		"exists": true, "user": conflictList[0], "users": conflictList,
	}})
}

// BatchDeleteUsers soft-deletes multiple users
// DELETE /api/users/batch
func (h *UserStaffHandler) BatchDeleteUsers(c *gin.Context) {
	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)

	var req struct {
		IDs []string `json:"ids" binding:"required"`
	}

	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.MessageScoped("user_batch", err)})
		return
	}
	if len(req.IDs) == 0 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "请至少选择一名用户"})
		return
	}

	db := database.GetDB().WithContext(ctx)

	var users []models.User
	if err := db.Where("id IN ? AND tenant_id = ? AND deleted_at IS NULL", req.IDs, tenantID).Find(&users).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to query users: " + err.Error()})
		return
	}

	now := time.Now()
	deleted := 0
	iamClient := services.NewIAMClient()
	// #2527 R10 / D7：归属缺失（nil UUID / 空）的行不得把该值当组织发给 IAM，
	// 跳过解绑并显式分类，禁止静默（响应里必须能看到哪些行被跳过）。
	skippedNoAttribution := make([]string, 0)

	for _, user := range users {
		if err := db.Model(&models.User{}).Where("id = ?", user.ID).Update("deleted_at", now).Error; err != nil {
			log.Printf("[BatchDeleteUsers] failed to soft-delete user %s: %v", user.ID, err)
			continue
		}
		deleted++

		if user.IAMSub != "" {
			if err := iamClient.DeleteUser(user.IAMSub); err != nil {
				log.Printf("[BatchDeleteUsers] IAM DeleteUser failed for %s: %v", user.IAMSub, err)
			}
			if isNilAttribution(user.OrgID) {
				log.Printf("[BatchDeleteUsers] WARN: skip IAM unbind user=%s actor=%s: attribution missing (users.org_id=%q)",
					user.ID, middleware.GetUserID(ctx), user.OrgID)
				skippedNoAttribution = append(skippedNoAttribution, user.ID)
			} else if err := iamClient.UnbindUserFromOrganization(user.IAMSub, user.OrgID, ""); err != nil {
				log.Printf("[BatchDeleteUsers] IAM UnbindUser failed for %s from org %s: %v", user.IAMSub, user.OrgID, err)
			}
		}
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "success",
		"data": gin.H{
			"deleted":                deleted,
			"failed":                 len(req.IDs) - deleted,
			"skipped_no_attribution": skippedNoAttribution,
		},
	})
}

// ResetPassword sends password reset emails to users
// POST /api/users/reset-password
func (h *UserStaffHandler) ResetPassword(c *gin.Context) {
	var req struct {
		UserIDs     []string `json:"user_ids" binding:"required"`
		RedirectURL string   `json:"redirect_url"`
	}

	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	if len(req.UserIDs) == 0 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "请至少选择一名待重置密码的用户"})
		return
	}

	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	// #2527 R1/R2/R3：取行不再用 users.tenant_id 过滤（归属缺失行的 tenant_id 是
	// nil UUID，会被静默丢弃），可见性交给 #2526 的唯一判定 personnelUserVisible，
	// 并把每一行显式分类——空操作必须是可见的（禁止静默吞错）。
	var users []models.User
	if err := db.WithContext(database.ExplicitTenantScopeOnly(ctx)).
		Where("id IN ? AND deleted_at IS NULL", req.UserIDs).Find(&users).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to query users: " + err.Error()})
		return
	}

	found := make(map[string]struct{}, len(users))
	for _, user := range users {
		found[user.ID] = struct{}{}
	}

	visibleUsers := make([]models.User, 0, len(users))
	skippedInvisible := make([]string, 0)
	skippedMissing := make([]string, 0)
	for i := range users {
		visible, err := personnelUserVisible(db, ctx, &users[i])
		if err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to check user visibility: " + err.Error()})
			return
		}
		if !visible {
			skippedInvisible = append(skippedInvisible, users[i].ID)
			continue
		}
		if strings.TrimSpace(users[i].IAMSub) == "" {
			skippedMissing = append(skippedMissing, users[i].ID)
			continue
		}
		visibleUsers = append(visibleUsers, users[i])
	}
	// 请求里不存在/已软删的 id 同样必须显式分类，不得静默丢弃。
	for _, id := range req.UserIDs {
		if _, ok := found[id]; !ok {
			skippedMissing = append(skippedMissing, id)
		}
	}

	// #2389：可见目标全部没有邮箱 → 邮件重置必然“假成功”，显式 400（D2）。
	if len(visibleUsers) > 0 {
		allWithoutEmail := true
		for _, user := range visibleUsers {
			if strings.TrimSpace(user.Email) != "" {
				allWithoutEmail = false
				break
			}
		}
		if allWithoutEmail {
			c.JSON(http.StatusBadRequest, gin.H{
				"code":    40002,
				"message": "该账号未配置邮箱，无法通过邮件重置，请使用管理员直设密码",
				"data": gin.H{
					"skipped_invisible": skippedInvisible,
					"skipped_missing":   skippedMissing,
				},
			})
			return
		}
	}

	// #2389 Rev.3：混合批量只对有邮箱的用户发邮件；无邮箱的进入 skipped_no_email。
	var iamSubs []string
	skippedNoEmail := make([]string, 0)
	for _, user := range visibleUsers {
		if strings.TrimSpace(user.Email) == "" {
			skippedNoEmail = append(skippedNoEmail, user.ID)
			continue
		}
		iamSubs = append(iamSubs, user.IAMSub)
	}
	if len(iamSubs) == 0 {
		c.JSON(http.StatusOK, gin.H{
			"code":    20000,
			"message": "success",
			"data": gin.H{
				"sent":              0,
				"skipped":           len(req.UserIDs),
				"skipped_no_email":  skippedNoEmail,
				"skipped_invisible": skippedInvisible,
				"skipped_missing":   skippedMissing,
			},
		})
		return
	}

	userToken := services.ExtractUserToken(c)
	if userToken == "" {
		c.JSON(http.StatusUnauthorized, gin.H{"code": 40100, "message": "user token is required"})
		return
	}

	redirectURL := req.RedirectURL
	if redirectURL == "" {
		redirectURL = getResetPasswordRedirectURL(c)
	}

	iamClient := services.NewIAMClient()
	result, err := iamClient.ResetPasswordWithToken(userToken, iamSubs, redirectURL, middleware.GetCulture(c))
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to reset password: " + err.Error()})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "success",
		"data": gin.H{
			"sent":              result.Sent,
			"skipped":           result.Skipped,
			"skipped_no_email":  skippedNoEmail,
			"skipped_invisible": skippedInvisible,
			"skipped_missing":   skippedMissing,
		},
	})
}

// getResetPasswordRedirectURL returns the Tuneloop public URL for IAM to redirect after password reset.
// Priority: TUNELOOP_WWW_URL > derived from IAM_PC_REDIRECT_URI (strip /callback) > default localhost
func getResetPasswordRedirectURL(c *gin.Context) string {
	// 1. Detect client type from Referer or User-Agent
	referer := c.GetHeader("Referer")
	ua := c.GetHeader("User-Agent")
	isWechat := strings.Contains(referer, ":5553") || strings.Contains(referer, ":5556") || strings.Contains(ua, "MicroMessenger")

	if isWechat {
		// WeChat end: use EXTERNAL_MOBILE_URL directly
		if redirectURI := os.Getenv("EXTERNAL_MOBILE_URL"); redirectURI != "" {
			if u, err := url.Parse(redirectURI); err == nil {
				return u.String()
			}
		}
	} else {
		// PC Web end: use EXTERNAL_WEB_URL directly
		if redirectURI := os.Getenv("EXTERNAL_WEB_URL"); redirectURI != "" {
			if u, err := url.Parse(redirectURI); err == nil {
				return u.String()
			}
		}
	}

	// 2. Explicit Tuneloop WWW URL
	if wwwURL := os.Getenv("TUNELOOP_WWW_URL"); wwwURL != "" {
		return strings.TrimSuffix(wwwURL, "/")
	}

	// 3. Fallback to legacy env var
	if redirectURI := os.Getenv("IAM_REDIRECT_URI"); redirectURI != "" {
		if u, err := url.Parse(redirectURI); err == nil {
			u.Path = ""
			u.RawQuery = ""
			u.Fragment = ""
			return u.String()
		}
	}

	// 4. Default (should not reach here in production)
	return "http://localhost:5554"
}

// getDescendantSiteIDs returns the given site ID and all recursive descendant site IDs.
func getDescendantSiteIDs(db *gorm.DB, tenantID string, siteID uuid.UUID) ([]uuid.UUID, error) {
	var allSites []models.Site
	if err := db.Where("tenant_id = ? AND deleted_at IS NULL", tenantID).Find(&allSites).Error; err != nil {
		return nil, err
	}
	children := make(map[uuid.UUID][]uuid.UUID)
	for _, s := range allSites {
		if s.ParentID != nil {
			children[*s.ParentID] = append(children[*s.ParentID], uuid.MustParse(s.ID))
		}
	}
	ids := []uuid.UUID{siteID}
	queue := []uuid.UUID{siteID}
	for len(queue) > 0 {
		current := queue[0]
		queue = queue[1:]
		for _, childID := range children[current] {
			ids = append(ids, childID)
			queue = append(queue, childID)
		}
	}
	return ids, nil
}

func generatePassword() string {
	const letters = "abcdefghijklmnopqrstuvwxyz"
	const uppers = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
	const digits = "0123456789"
	const all = letters + uppers + digits

	b := make([]byte, 12)
	charlen := big.NewInt(int64(len(all)))
	digitlen := big.NewInt(int64(len(digits)))
	upperlen := big.NewInt(int64(len(uppers)))
	letterlen := big.NewInt(int64(len(letters)))

	n1, _ := rand.Int(rand.Reader, digitlen)
	b[0] = digits[n1.Int64()]
	n2, _ := rand.Int(rand.Reader, upperlen)
	b[1] = uppers[n2.Int64()]
	n3, _ := rand.Int(rand.Reader, letterlen)
	b[2] = letters[n3.Int64()]
	for i := 3; i < 12; i++ {
		n, _ := rand.Int(rand.Reader, charlen)
		b[i] = all[n.Int64()]
	}
	mrand.Shuffle(12, func(i, j int) { b[i], b[j] = b[j], b[i] })
	return string(b)
}

var (
	reUpper = regexp.MustCompile(`[A-Z]`)
	reLower = regexp.MustCompile(`[a-z]`)
	reDigit = regexp.MustCompile(`[0-9]`)
	// #2446: 新用户名允许字母/数字/下划线；允许纯数字以兼容手机号预填。
	reUsername = regexp.MustCompile(`^[A-Za-z0-9_]{4,32}$`)
)

// needsCredentialsSetup (#2446): WeChat self-registration auto-sets username to
// the phone number and a random password. username empty or still equal to the
// phone is treated as "credentials never set by the user".
func needsCredentialsSetup(user *models.User) bool {
	if user == nil {
		return false
	}
	username := strings.TrimSpace(user.Username)
	phone := strings.TrimSpace(user.Phone)
	return username == "" || (phone != "" && username == phone)
}

func validatePassword(password string) error {
	if len(password) < 8 {
		return fmt.Errorf("密码长度不能少于 8 位")
	}
	if !reUpper.MatchString(password) {
		return fmt.Errorf("密码必须包含大写字母")
	}
	if !reLower.MatchString(password) {
		return fmt.Errorf("密码必须包含小写字母")
	}
	if !reDigit.MatchString(password) {
		return fmt.Errorf("密码必须包含数字")
	}
	return nil
}

// WxBindCurrentUser binds the current user's IAM account to the WeChat
// openid obtained from a wx.login() code (#1639 计划 §五：编辑资料页员工绑定微信).
// POST /api/users/me/wx-bind  { code }
func (h *UserStaffHandler) WxBindCurrentUser(c *gin.Context) {
	var req struct {
		Code string `json:"code" binding:"required"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err, bindmsg.ScopeWx)})
		return
	}

	ctx := c.Request.Context()
	userID := middleware.GetUserID(ctx)
	if userID == "" {
		c.JSON(http.StatusUnauthorized, gin.H{"code": 40100, "message": "unauthorized"})
		return
	}

	// Resolve the user's iam_sub (JWT sub IS the iam_sub in this system).
	iamService := services.NewIAMService()
	result, err := iamService.WxBind("", req.Code, userID)
	if err != nil {
		// #2228 P3：该微信已绑定其他存活账户 → 向前端透传 needs_merge（用户确认后合并）
		var nmErr *services.WxNeedsMergeError
		if errors.As(err, &nmErr) {
			c.JSON(http.StatusOK, gin.H{
				"code":    20000,
				"message": "needs_merge",
				"data": gin.H{
					"needs_merge":      true,
					"existing_user_id": nmErr.ExistingUserID,
					"target_user_id":   nmErr.TargetUserID,
					"openid":           nmErr.OpenID,
				},
			})
			return
		}
		log.Printf("[WxBindCurrentUser] bind failed for user %s: %v", userID, err)
		// #2598 项 2：旧实现把 WxBind 的**任何**错误（含 IAM 不可达/超时）都写成
		// 409/40900，于是瞬时故障被伪装成「数据冲突」（监控/重试策略全按冲突处理）。
		// 现按上游状态类分流：409 真冲突、400/422 需用户重做、401/403/404 需运维、
		// 传输层/429/5xx 才 502/50200。
		respondIAMFailure(c, err, iamFailureTexts{
			Transient:  "微信绑定失败，请稍后再试",
			Conflict:   "微信绑定失败：该微信已绑定其他账户，请确认合并后重试",
			UserAction: "微信授权已失效，请重新进入页面重试",
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "success",
		"data": gin.H{
			"wx_openid": result.WxOpenid,
		},
	})
}

// WxMergeCurrentUser（#2228 P3）：本人确认「将合并」后，把当前账户 X 合并到该微信
// 已绑定的账户 Y（IAM 侧完成关系迁移/密码随迁/X→obsolete）。鉴权：本人令牌透传
// （IAM 校验 claims.sub == from_user_id）；iam_sub = JWT sub。
func (h *UserStaffHandler) WxMergeCurrentUser(c *gin.Context) {
	var req struct {
		ToUserID string `json:"to_user_id" binding:"required"`
		OpenID   string `json:"openid" binding:"required"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	ctx := c.Request.Context()
	userID := middleware.GetUserID(ctx)
	if userID == "" {
		c.JSON(http.StatusUnauthorized, gin.H{"code": 40100, "message": "unauthorized"})
		return
	}
	if userID == req.ToUserID {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "cannot merge an account into itself"})
		return
	}
	userToken := services.ExtractUserToken(c)
	if userToken == "" {
		c.JSON(http.StatusUnauthorized, gin.H{"code": 40100, "message": "unauthorized"})
		return
	}
	if err := services.NewIAMService().WxMerge(userToken, userID, req.ToUserID, req.OpenID); err != nil {
		// #2497：detail 只进日志（单一来源，避免同一次失败打两遍）。
		log.Printf("[WxMergeCurrentUser] merge failed for user %s -> %s: %v", userID, req.ToUserID, err)
		// #2598 项 3：与项 2 同构——旧实现把任意失败（含 IAM 不可达）写成
		// 409/40900 +「请稍后再试」。现按上游状态类分流。
		respondIAMFailure(c, err, iamFailureTexts{
			Transient:  "账户合并失败，请稍后再试",
			Conflict:   "账户合并失败：微信绑定关系已变更，请重新发起绑定",
			UserAction: "账户合并失败：绑定信息已失效，请重新发起绑定",
		})
		return
	}

	// #2445: IAM moved org relations; mirror the local staff cache too. The
	// user.account_merged callback is the retry safety net.
	data := gin.H{"merged": true, "to_user_id": req.ToUserID}
	if syncErr := syncMergedAccountLocal(database.GetDB().WithContext(database.IdentityCtx(ctx)), userID, req.ToUserID); syncErr != nil {
		log.Printf("[WxMergeCurrentUser] local account sync failed (from=%s to=%s): %v", userID, req.ToUserID, syncErr)
		data["local_sync"] = false
		data["warning"] = "员工身份本地数据同步失败，系统将自动重试"
	}
	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "merged",
		"data":    data,
	})
}

// iamErrorMessage（#2243）提取 IAM 4xx 响应中的可读 message：
// 优先 json.message / json.error；无法解析时回退原始响应体（保留 IAM 原始文案）。
// iamErrorBody 提取 IAM 错误中包裹的 JSON body（409/4xx 均复用，#2290）。
func iamErrorBody(err error) string {
	raw := err.Error()
	for _, prefix := range []string{
		services.ErrIAMUserExists.Error() + ": ",
		services.ErrIAMInvalidRequest.Error() + ": ",
	} {
		if strings.HasPrefix(raw, prefix) {
			raw = strings.TrimPrefix(raw, prefix)
			break
		}
	}
	if i := strings.Index(raw, "{"); i >= 0 {
		raw = raw[i:]
	}
	return strings.TrimSpace(raw)
}

func iamErrorMessage(err error) string {
	raw := iamErrorBody(err)
	var payload struct {
		Message string `json:"message"`
		Error   string `json:"error"`
	}
	if json.Unmarshal([]byte(raw), &payload) == nil {
		if payload.Message != "" {
			return payload.Message
		}
		if payload.Error != "" {
			return payload.Error
		}
	}
	return raw
}

// iamConflictField 解析 IAM 409 body 的具体冲突字段（#2290）。
func iamConflictField(err error) string {
	var payload struct {
		Message string `json:"message"`
		Error   string `json:"error"`
	}
	if json.Unmarshal([]byte(iamErrorBody(err)), &payload) != nil {
		return ""
	}
	text := strings.ToLower(strings.TrimSpace(payload.Error + " " + payload.Message))
	switch {
	case strings.Contains(text, "username already exists"):
		return "username"
	case strings.Contains(text, "phone already exists"):
		return "phone"
	case strings.Contains(text, "email already exists"):
		return "email"
	default:
		return ""
	}
}

// respondIAMCreateConflict 统一 IAM 创建冲突响应（#2290）。
// username 留空（或等于 email）时 IAM 的 "username already exists" 归一化为邮箱冲突。
func respondIAMCreateConflict(c *gin.Context, err error, requestedUsername, email, phone string) {
	field := iamConflictField(err)
	if field == "username" &&
		(strings.TrimSpace(requestedUsername) == "" || (email != "" && strings.EqualFold(requestedUsername, email))) {
		field = "email"
	}
	switch field {
	case "username":
		c.JSON(http.StatusConflict, gin.H{
			"code":    40911,
			"message": fmt.Sprintf("用户名「%s」已被其他账号使用（登录名在平台内唯一）。请更换用户名，或留空自动使用邮箱。", requestedUsername),
			"data":    gin.H{"conflict_field": "username", "conflict_value": requestedUsername},
		})
	case "phone":
		c.JSON(http.StatusConflict, gin.H{
			"code":    40913,
			"message": fmt.Sprintf("手机号「%s」已被其他账号使用。请更换手机号，或让本人登录后自助加入。", phone),
			"data":    gin.H{"conflict_field": "phone", "conflict_value": phone},
		})
	case "email":
		value := email
		if value == "" {
			value = requestedUsername
		}
		c.JSON(http.StatusConflict, gin.H{
			"code":    40914,
			"message": fmt.Sprintf("邮箱「%s」已被其他账号使用。请更换邮箱，或让本人登录后自助加入。", value),
			"data":    gin.H{"conflict_field": "email", "conflict_value": value},
		})
	default:
		c.JSON(http.StatusConflict, gin.H{"code": 40910, "message": "该手机号/邮箱/用户名已在平台注册，请让本人登录后自助加入（作为员工加入 / 注册为顾客）"})
	}
}
