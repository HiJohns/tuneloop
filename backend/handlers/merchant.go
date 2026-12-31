package handlers

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net/http"
	"os"
	"strings"
	"tuneloop-backend/bindmsg"
	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

type MerchantHandler struct{}

func NewMerchantHandler() *MerchantHandler {
	return &MerchantHandler{}
}

// createMerchantLocalWriteError 让事务内任一本地写失败映射回既有的 500/50000 文案，
// 同时保证「非 2xx ⇒ 整个本地写单元回滚」（#3318）：`users` 管理员镜像与
// `merchants` 插入必须整体提交或整体回滚，不得出现「已落库 + 报失败」。
type createMerchantLocalWriteError struct{ message string }

func (e *createMerchantLocalWriteError) Error() string { return e.message }

// ListMerchants GET /api/merchants - List merchants (system_admin only)
func (h *MerchantHandler) ListMerchants(c *gin.Context) {
	merchants := make([]models.Merchant, 0)
	db := database.GetDB().WithContext(c.Request.Context())
	tenantID := middleware.GetTenantID(c.Request.Context())

	query := db.Model(&models.Merchant{})
	if middleware.GetBusinessRole(c.Request.Context()) == middleware.BusinessRoleMerchantAdmin {
		if orgID := middleware.GetOrgID(c.Request.Context()); orgID != "" {
			// #2274/#2276：商户管理员按商户 org 锚（共享 tenant 下不得看其他商户）
			query = query.Where("org_id = ?", orgID)
		} else {
			query = query.Where("tenant_id = ?", tenantID)
		}
	} else {
		query = query.Where("tenant_id = ?", tenantID)
	}

	// Apply status filter if provided
	if status := c.Query("status"); status != "" {
		query = query.Where("status = ?", status)
	}

	// Pagination
	var total int64
	query.Count(&total)

	page := parseInt(c.DefaultQuery("page", "1"), 1)
	pageSize := parseInt(c.DefaultQuery("pageSize", "20"), 20)
	pageSize = clampPageSize(pageSize, 20, maxPageSize)
	offset := (page - 1) * pageSize

	query.Order("created_at DESC").Offset(offset).Limit(pageSize).Find(&merchants)

	// Batch load admin user info
	adminMap := make(map[string]models.User)
	var adminUIDs []string
	for _, m := range merchants {
		if m.AdminUID != "" {
			adminUIDs = append(adminUIDs, m.AdminUID)
		}
	}
	if len(adminUIDs) > 0 {
		// #2546 D1b：读取侧归一化 —— admin_uid 历史行可能是 IAM 用户 id
		// （users.iam_sub）；两种 ID 空间都要能解析到同一条 users 记录。
		var adminUsers []models.User
		database.GetDB().Where("(id IN ? OR iam_sub IN ?) AND deleted_at IS NULL", adminUIDs, adminUIDs).Find(&adminUsers)
		for _, u := range adminUsers {
			adminMap[u.ID] = u
			if u.IAMSub != "" {
				adminMap[u.IAMSub] = u
			}
		}
	}

	// Lazy confirm: check IAM for pending admins
	iamClient := services.NewIAMClient()
	nilUUID := "00000000-0000-0000-0000-000000000000"
	for i := range merchants {
		m := &merchants[i]
		if !m.AdminPending || m.AdminUID == "" || m.AdminUID == nilUUID || m.OrgID == "" {
			continue
		}
		if u, ok := adminMap[m.AdminUID]; ok && u.IAMSub != "" {
			if isBound, err := iamClient.CheckMembership(u.IAMSub, m.OrgID); err == nil && isBound {
				m.AdminPending = false
				database.GetDB().Model(m).Update("admin_pending", false)
			}
		}
	}

	// #3302：按商户目标租户批量解析管理员展示名（每租户一次 LoadTenantNicknames）。
	ctx := c.Request.Context()
	adminDisplayByTenant := map[string]map[string]string{}
	adminByTenant := map[string][]models.User{}
	seenAdmin := map[string]bool{}
	for _, m := range merchants {
		if u, ok := adminMap[m.AdminUID]; ok {
			tid := tenantForDisplayRow(m.TenantID, middleware.GetTenantID(ctx))
			key := tid + "|" + u.ID
			if !seenAdmin[key] {
				seenAdmin[key] = true
				adminByTenant[tid] = append(adminByTenant[tid], u)
			}
		}
	}
	for tid, us := range adminByTenant {
		adminDisplayByTenant[tid] = loadDisplayNames(ctx, db, tid, displayAudience(ctx), us)
	}

	// Build list with admin info
	var list []gin.H
	for _, m := range merchants {
		item := gin.H{
			"id":            m.ID,
			"tenant_id":     m.TenantID,
			"org_id":        m.OrgID,
			"name":          m.Name,
			"code":          m.Code,
			"contact_name":  m.ContactName,
			"contact_email": m.ContactEmail,
			"contact_phone": m.ContactPhone,
			"phone":         m.Phone,
			"address":       m.Address,
			"admin_uid":     m.AdminUID,
			"admin_pending": m.AdminPending,
			"status":        m.Status,
			"created_at":    m.CreatedAt,
			"updated_at":    m.UpdatedAt,
		}
		if u, ok := adminMap[m.AdminUID]; ok {
			tid := tenantForDisplayRow(m.TenantID, middleware.GetTenantID(ctx))
			adminName := adminDisplayByTenant[tid][u.ID]
			if adminName == "" {
				adminName = u.Name
			}
			item["admin_name"] = adminName
			item["admin_email"] = u.Email
			item["admin_phone"] = u.Phone
		}
		list = append(list, item)
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"list":     list,
			"total":    total,
			"page":     page,
			"pageSize": pageSize,
		},
	})
}

// GetMerchant GET /api/merchants/:id - Get merchant detail
func (h *MerchantHandler) GetMerchant(c *gin.Context) {
	id := c.Param("id")
	var merchant models.Merchant
	db := database.GetDB().WithContext(c.Request.Context())
	tenantID := middleware.GetTenantID(c.Request.Context())

	var q *gorm.DB
	if middleware.GetBusinessRole(c.Request.Context()) == middleware.BusinessRoleMerchantAdmin {
		if oid := middleware.GetOrgID(c.Request.Context()); oid != "" {
			q = db.Where("id = ? AND org_id = ?", id, oid)
		} else {
			q = db.Where("id = ? AND tenant_id = ?", id, tenantID)
		}
	} else {
		q = db.Where("id = ? AND tenant_id = ?", id, tenantID)
	}
	result := q.First(&merchant)
	if result.Error == gorm.ErrRecordNotFound {
		c.JSON(http.StatusNotFound, gin.H{
			"code":    40400,
			"message": "Merchant not found",
		})
		return
	}
	if result.Error != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "Database error: " + result.Error.Error(),
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": merchant,
	})
}

// CreateMerchant POST /api/merchants - Create a new merchant
func (h *MerchantHandler) CreateMerchant(c *gin.Context) {
	var input struct {
		Name               string                   `json:"name" binding:"required"`
		Phone              string                   `json:"phone"`
		Address            string                   `json:"address"`
		MerchantType       string                   `json:"merchant_type"`
		TransitAddress     string                   `json:"transit_address"`
		TransitPhone       string                   `json:"transit_phone"`
		TransitContactName string                   `json:"transit_contact_name"`
		AdminUID           string                   `json:"admin_uid"`
		AdminName          string                   `json:"admin_name"`
		AdminUsername      string                   `json:"admin_username"`
		AdminEmail         string                   `json:"admin_email"`
		AdminPhone         string                   `json:"admin_phone"`
		UserIDs            []map[string]interface{} `json:"user_ids"`
		SkipActivation     bool                     `json:"skip_activation"`
	}

	if err := c.ShouldBindJSON(&input); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": bindmsg.Message(err),
		})
		return
	}

	if input.MerchantType == "" {
		input.MerchantType = models.MerchantTypeFull
	}

	// #1924-era cleanup: transit address/phone are NOT mandatory for controlled
	// merchants — transit logistics are handled by transit SITES + TransitRoute
	// (cases/cases.md §4.1.5). The merchant-level fields remain OPTIONAL (retail
	// order/return display via GetMerchantTransitInfo, spec/features.md).

	db := database.GetDB().WithContext(c.Request.Context())
	tenantID := middleware.GetTenantID(c.Request.Context())

	var count int64
	db.Model(&models.Merchant{}).Where("tenant_id = ? AND name = ?", tenantID, input.Name).Count(&count)
	if count > 0 {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "商户名已存在",
		})
		return
	}

	iamClient := services.NewIAMClient()
	userToken := services.ExtractUserToken(c)

	callbackURL := os.Getenv("EXTERNAL_WEB_URL")
	if callbackURL == "" {
		callbackURL = fmt.Sprintf("http://%s", c.Request.Host)
	}

	var adminUserID string
	var adminIAMSub string
	// #2819 B4: IAM 建号返回的真实状态（邀请分支为 pending）。
	var adminIAMStatus string
	var userIDsToProcess []map[string]interface{}
	var initialPassword string

	if input.AdminUID != "" && len(input.UserIDs) == 0 {
		adminUserID = input.AdminUID
		userIDsToProcess = []map[string]interface{}{{"user_id": input.AdminUID, "action_type": "merchant_admin"}}
	} else if input.AdminName != "" && input.AdminEmail != "" && len(input.UserIDs) == 0 {
		// Scenario 2: create IAM user first, then use the returned ID
		createReq := &services.CreateUserRequest{
			Username:   input.AdminUsername,
			Name:       input.AdminName,
			Email:      input.AdminEmail,
			Phone:      input.AdminPhone,
			Reason:     "商户管理员 - " + input.Name,
			OperatorID: middleware.GetUserID(c.Request.Context()),
		}

		if input.SkipActivation {
			pwd := generatePassword()
			createReq.Password = pwd
			createReq.SkipActivation = true
			createReq.SendNotificationEmail = true
			createReq.NotificationLang = middleware.GetCulture(c)
			initialPassword = pwd
		} else {
			createReq.CallbackURL = callbackURL
		}

		userResult, err := iamClient.CreateOrGetUser(userToken, createReq)
		if err != nil {
			log.Printf("[CreateMerchant] CreateOrGetUser failed: %v", err)
			c.JSON(http.StatusInternalServerError, gin.H{
				"code":    50000,
				"message": "Failed to create admin user: " + err.Error(),
			})
			return
		}
		if userResult.Conflict {
			c.JSON(http.StatusConflict, gin.H{
				"code": 40901,
				"data": gin.H{
					"conflicts": userResult.ExistingUsers,
				},
			})
			return
		}
		adminUserID = userResult.UserID
		adminIAMSub = userResult.UserID
		adminIAMStatus = userResult.Status
		userIDsToProcess = []map[string]interface{}{{"user_id": userResult.UserID, "action_type": "merchant_admin"}}
	} else if len(input.UserIDs) > 0 {
		adminUserID = input.UserIDs[0]["user_id"].(string)
		userIDsToProcess = input.UserIDs
	}
	// Merchant may be created without an admin — members (including the
	// merchant admin) are added later via the merchant member management API.

	var adminName, adminEmail, adminPhone string
	var adminUser models.User
	if adminUserID != "" {
		if _, err := uuid.Parse(adminUserID); err == nil {
			// Use a DB without tenant scope to find users created via IAM proxy
			rawDB := database.GetDB().WithContext(context.Background())
			if err := rawDB.Where("id = ?", adminUserID).First(&adminUser).Error; err == nil {
				adminName = adminUser.Name
				adminEmail = adminUser.Email
				adminPhone = adminUser.Phone
				adminIAMSub = adminUser.IAMSub
			} else {
				log.Printf("[CreateMerchant] Warning: admin user %s not found in local DB: %v", adminUserID, err)
			}
		}
	}
	if adminName == "" && input.AdminName != "" && input.AdminEmail != "" {
		adminName = input.AdminName
		adminEmail = input.AdminEmail
		adminPhone = input.AdminPhone
	}

	var iamOrgID string
	adminUserName := adminName
	if input.AdminUsername != "" {
		adminUserName = input.AdminUsername
	}
	orgReq := &services.CreateOrganizationRequest{
		Name:             input.Name,
		Address:          input.Address,
		NamespaceID:      middleware.GetNamespaceID(c.Request.Context()),
		NotificationLang: middleware.GetCulture(c),
		AdminInfo: &services.OrganizationAdmin{
			Name:     adminName,
			Username: adminUserName,
			Email:    adminEmail,
			Phone:    adminPhone,
		},
		OperatorID: middleware.GetUserID(c.Request.Context()),
	}

	if input.SkipActivation {
		orgReq.SkipActivation = true
	} else {
		orgReq.CallbackURL = callbackURL
	}

	orgResp, err := iamClient.CreateOrganizationWithToken(userToken, orgReq)
	if err != nil {
		if strings.Contains(err.Error(), "name conflict") {
			orgs, listErr := iamClient.ListOrganizationsWithToken(userToken)
			if listErr == nil {
				for _, org := range orgs {
					if org.Name == input.Name {
						iamOrgID = org.ID
						break
					}
				}
			}
		}
		if iamOrgID == "" {
			log.Printf("[CreateMerchant] IAM CreateOrganization failed: %v", err)
			c.JSON(http.StatusConflict, gin.H{
				"code":    40900,
				"message": "Merchant name conflict: " + err.Error(),
			})
			return
		}
		// Name-conflict recovery: adminUserID is still client temp ID, clear it
		if _, parseErr := uuid.Parse(adminUserID); parseErr != nil {
			adminUserID = uuid.Nil.String()
		}
	} else {
		iamOrgID = orgResp.OrgID
		if _, parseErr := uuid.Parse(adminUserID); parseErr != nil && orgResp.AdminID != "" {
			adminUserID = orgResp.AdminID
		}
	}
	if iamOrgID == "" {
		log.Printf("[CreateMerchant] Error: iamOrgID is empty after create/recovery — cannot determine merchant org")
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "Failed to determine merchant organization ID",
		})
		return
	}

	merchant := models.Merchant{
		TenantID:           tenantID,
		OrgID:              iamOrgID,
		Name:               input.Name,
		Code:               input.Name,
		Phone:              input.Phone,
		Address:            input.Address,
		MerchantType:       input.MerchantType,
		TransitAddress:     input.TransitAddress,
		TransitPhone:       input.TransitPhone,
		TransitContactName: input.TransitContactName,
		AdminUID:           adminUserID,
		AdminPending:       !input.SkipActivation && adminUserID != "" && adminUserID != "00000000-0000-0000-0000-000000000000",
		Status:             "active",
	}

	// Create tenants record using IAM org ID as primary key
	tenantRecord := models.Tenant{
		ID:     iamOrgID,
		Name:   input.Name,
		Status: "active",
	}
	if err := db.Clauses(clause.OnConflict{DoNothing: true}).Create(&tenantRecord).Error; err != nil {
		log.Printf("[CreateMerchant] Warning: failed to create tenant record: %v", err)
	}

	// Explicitly bind admin user to the new organization in IAM
	// #2819 B1：bind 改用 *Detailed 拿到 `queued` 信号（pending 账号的绑定只入队，
	// IAM 侧组织关系尚未建立，见 #2788 D2 同口径）。bind 失败仍只 WARN、不中断创建。
	bindQueued := false
	if adminIAMSub != "" && iamOrgID != "" {
		queued, bindErr := iamClient.BindUserToOrganizationWithTokenDetailed(userToken, adminIAMSub, iamOrgID, "OWNER", middleware.GetUserID(c.Request.Context()))
		if bindErr != nil {
			log.Printf("[CreateMerchant] Warning: failed to bind admin to org: %v", bindErr)
		} else if queued {
			bindQueued = true
			log.Printf("[CreateMerchant] Bind admin %s to org %s queued (pending activation)", adminIAMSub, iamOrgID)
		} else {
			log.Printf("[CreateMerchant] Bound admin %s to org %s", adminIAMSub, iamOrgID)
		}
	}

	// #3318：本地写单元是一个事务 —— `users` 管理员镜像（org_id/tenant_id/role/
	// roles/status）与 `merchants` 插入必须整体提交或整体回滚。修复前 insert 先提交、
	// 镜像写失败仍返回 5xx，于是「非 2xx」与「商户行已落库」同时成立，用户重试被
	// 本地同名预检挡下（#2705 人工回执第 6 项 FAIL）。
	// IAM bind / initSystemRoles / 角色模板分配都留在事务之外：外部系统不可回滚，
	// 且 initSystemRoles 只 WARN，放进事务会在 Postgres 下把 WARN 变成 aborted。
	if err := db.Transaction(func(tx *gorm.DB) error {
		// Update local user record with org_id, tenant_id and role.
		// #2626 D1/D2：users.role / users.roles 只是 IAM 的派生镜像 —— 新建商户的
		// 管理员在 IAM 侧是「merchant 级组织的 OWNER + merchant_admin 功能角色」，
		// 必须经 DeriveRoles 统一派生后同时写主角色与多值镜像，禁止在此内联赋值。
		if adminIAMSub != "" && iamOrgID != "" {
			mirror := services.DeriveRoles(services.OrgLevelMerchant, services.IAMRoleOwner, []string{services.RoleMerchantAdmin})
			// #2819 B4：本地 status 取 IAM 真值（邀请分支 IAM 返回 pending），
			// bind 入队说明关系未建立 ⇒ 账号仍是 pending；直接激活路径保持 active。
			localStatus := "active"
			if adminIAMStatus != "" {
				localStatus = adminIAMStatus
			}
			if bindQueued {
				localStatus = "pending"
			}
			adminUpdates := map[string]interface{}{
				"org_id":    iamOrgID,
				"tenant_id": iamOrgID,
				"role":      mirror.Primary,
				"status":    localStatus,
			}
			// #2647 R7：map Update 绕过 serializer → users.roles 必须显式 ?::jsonb；
			// 并且不得静默吞错（Round 2 失败项 3）：编码或写入失败都要让调用方看到。
			if err := setUserRolesMirror(adminUpdates, mirror.All); err != nil {
				log.Printf("[CreateMerchant] encode admin roles failed iam_sub=%s: %v", adminIAMSub, err)
				return &createMerchantLocalWriteError{message: "failed to encode merchant admin roles: " + err.Error()}
			}
			if err := tx.Model(&models.User{}).Where("iam_sub = ?", adminIAMSub).Updates(adminUpdates).Error; err != nil {
				log.Printf("[CreateMerchant] update merchant admin mirror failed iam_sub=%s: %v", adminIAMSub, err)
				return &createMerchantLocalWriteError{message: "failed to persist merchant admin roles: " + err.Error()}
			}
		}
		if err := tx.Create(&merchant).Error; err != nil {
			return &createMerchantLocalWriteError{message: "Failed to create merchant: " + err.Error()}
		}
		return nil
	}); err != nil {
		var writeErr *createMerchantLocalWriteError
		if !errors.As(err, &writeErr) {
			writeErr = &createMerchantLocalWriteError{message: "Failed to create merchant: " + err.Error()}
		}
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": writeErr.message,
		})
		return
	}

	// Initialize system roles for the new tenant
	if iamOrgID != "" {
		nsID := middleware.GetNamespaceID(c.Request.Context())
		initSystemRoles(db, iamClient, iamOrgID, nsID)
	}

	// Assign merchant_admin role template to admin user in IAM
	// Cus_perm comes from the role template (created by system during bootstrap),
	// so namespace admin doesn't need to possess those bits directly.
	var roleErrors []gin.H
	// #2819 B3：pending 账号的角色分配顺延（与三成员端点 / 单用户创建同构），
	// 不塞进 roleErrors —— role_errors 只保留真实失败。
	var deferredRoles []gin.H
	if adminIAMSub != "" && iamOrgID != "" {
		if bindQueued {
			// #2819 B2：deferred_roles.user_id 语义 —— 本地 users.id 优先；邀请分支
			// 刚建的 IAM 账号在本地通常没有镜像行，此时按 iam_sub 反查本地镜像，
			// 仍无镜像行则回退 IAM 用户 id（与响应 admin_uid 同源）。
			deferredUserID := adminUser.ID
			if deferredUserID == "" {
				var mirrorUser models.User
				rawDB := database.GetDB().WithContext(context.Background())
				if err := rawDB.Where("iam_sub = ?", adminIAMSub).First(&mirrorUser).Error; err == nil {
					deferredUserID = mirrorUser.ID
				}
			}
			if deferredUserID == "" {
				deferredUserID = adminIAMSub
			}
			log.Printf("[CreateMerchant] WARN role assignment deferred: pending activation user=%s org=%s code=merchant_admin", adminIAMSub, iamOrgID)
			deferredRoles = append(deferredRoles, deferredRoleEntry(deferredUserID, "merchant_admin"))
		} else {
			nsID := middleware.GetNamespaceID(c.Request.Context())
			templates, err := iamClient.ListRoleTemplates(nsID)
			if err == nil {
				for _, t := range templates {
					if t.Code == "merchant_admin" {
						if err := iamClient.AssignRoleTemplateToUserWithToken(userToken, adminIAMSub, iamOrgID, t.Code); err != nil {
							log.Printf("[CreateMerchant] Warning: failed to assign merchant_admin role: %v", err)
							roleErrors = append(roleErrors, gin.H{
								"user_id":       adminIAMSub,
								"template_code": "merchant_admin",
								"error":         err.Error(),
							})
						} else {
							log.Printf("[CreateMerchant] Assigned merchant_admin role to %s", adminIAMSub)
						}
						break
					}
				}
			} else {
				log.Printf("[CreateMerchant] Warning: failed to list role templates: %v", err)
				roleErrors = append(roleErrors, gin.H{
					"error": "failed to list role templates: " + err.Error(),
				})
			}
		}
	}

	var directlyAdded []string
	for _, userEntry := range userIDsToProcess {
		if userID, ok := userEntry["user_id"].(string); ok && userID != "" {
			directlyAdded = append(directlyAdded, userID)
		}
	}

	pwd := initialPassword
	orgInitPass := ""
	if orgResp != nil {
		orgInitPass = orgResp.InitialPassword
	}
	if pwd == "" {
		pwd = orgInitPass
	}
	log.Printf("[CreateMerchant] skip_activation=%v initialPassword=%q orgResp.InitialPassword=%q finalPassword=%q respHasPassword=%v",
		input.SkipActivation, initialPassword, orgInitPass, pwd, pwd != "")

	responseData := gin.H{
		"id":             merchant.ID,
		"name":           merchant.Name,
		"code":           merchant.Code,
		"iam_org_id":     iamOrgID,
		"admin_uid":      adminUserID,
		"directly_added": directlyAdded,
		"callback_url":   callbackURL,
	}
	if orgResp != nil {
		responseData["iam_admin_id"] = orgResp.AdminID
	}
	if pwd != "" {
		responseData["initial_password"] = pwd
	}
	if len(roleErrors) > 0 {
		responseData["role_errors"] = roleErrors
	}
	// #2819 B3：pending 管理员角色分配顺延（形状与三成员端点 / 单用户创建逐字段一致）。
	if len(deferredRoles) > 0 {
		responseData["deferred_roles"] = deferredRoles
	}
	c.JSON(http.StatusCreated, gin.H{
		"code": 20100,
		"data": responseData,
	})
}

// findOrganizationNameConflict 在 IAM 同 namespace 的组织中查找与 newName 重名
// （lower + trim 归一）的其它组织，返回其 org_id；无冲突返回空串。
// #2459 D8：IAM 侧尚无 (namespace_id, lower(name)) 唯一索引，tuneloop 在改名前置预检；
// 必须用**服务凭据**（namespace 级可见性）读取列表 —— 调用者令牌会被 IAM 可见性裁剪
// （商户管理员只看到本商户子树），跨商户同名会被放行；SelfOnly 角色下用户令牌列表直接 403。
func findOrganizationNameConflict(client *services.IAMClient, ownOrgID, newName string) (string, error) {
	orgs, err := client.ListOrganizations()
	if err != nil {
		return "", err
	}
	target := strings.ToLower(strings.TrimSpace(newName))
	ownOrgID = strings.TrimSpace(ownOrgID)
	for _, org := range orgs {
		if strings.TrimSpace(org.ID) == ownOrgID {
			continue
		}
		if strings.ToLower(strings.TrimSpace(org.Name)) == target {
			return org.ID, nil
		}
	}
	return "", nil
}

// findLocalMerchantNameConflict 本地跨商户同名兜底（廉价、不依赖 IAM 可见性）。
func findLocalMerchantNameConflict(ctx context.Context, excludeMerchantID, newName string) (string, error) {
	target := strings.ToLower(strings.TrimSpace(newName))
	excludeMerchantID = strings.TrimSpace(excludeMerchantID)
	if target == "" || excludeMerchantID == "" {
		return "", nil
	}
	var hit models.Merchant
	err := database.GetDB().WithContext(database.ExplicitTenantScopeOnly(ctx)).
		Model(&models.Merchant{}).
		Select("id").
		Where("id <> ?", excludeMerchantID).
		Where("lower(btrim(name)) = ?", target).
		Order("created_at ASC").
		Limit(1).
		Find(&hit).Error
	if err != nil {
		return "", err
	}
	return strings.TrimSpace(hit.ID), nil
}

// renameMerchantOrgName 把商户改名收敛到一个出口（平台路由与 self 路由共用）：
// 预检（本地 + IAM namespace）→ IAM 改名（用户令牌优先，403 时按 sys_perm 升级服务凭据）
// → 错误映射。成功返回 nil，调用方负责写本地镜像（D1/D3/D14）。
func renameMerchantOrgName(c *gin.Context, db *gorm.DB, merchant *models.Merchant, newName string) *gin.H {
	if strings.TrimSpace(merchant.OrgID) == "" {
		return &gin.H{"code": 40002, "message": "该商户未绑定 IAM 组织，无法改名（禁止本地单边改名）"}
	}
	if conflictID, err := findLocalMerchantNameConflict(c.Request.Context(), merchant.ID, newName); err != nil {
		log.Printf("[MerchantRename] local conflict check failed merchant=%s: %v", merchant.ID, err)
		return &gin.H{"code": 50000, "message": "无法校验商户名唯一性（本地），请稍后重试"}
	} else if conflictID != "" {
		log.Printf("[MerchantRename] local name conflict merchant=%s conflict=%s", merchant.ID, conflictID)
		return &gin.H{"code": 40900, "message": "商户名已存在（同一租户内）"}
	}

	iamClient := services.NewIAMClient()
	conflictOrgID, listErr := findOrganizationNameConflict(iamClient, merchant.OrgID, newName)
	if listErr != nil {
		log.Printf("[MerchantRename] IAM name uniqueness check failed org=%s: %v", merchant.OrgID, listErr)
		return &gin.H{"code": 50000, "message": "无法校验商户名唯一性（IAM），请稍后重试"}
	}
	if conflictOrgID != "" {
		log.Printf("[MerchantRename] IAM name conflict org=%s conflict_org=%s", merchant.OrgID, conflictOrgID)
		return &gin.H{"code": 40900, "message": "商户名在命名空间内已存在"}
	}

	userToken := services.ExtractUserToken(c)
	var iamErr error
	if userToken == "" {
		_, iamErr = iamClient.UpdateOrganizationName(merchant.OrgID, newName)
	} else {
		_, iamErr = iamClient.UpdateOrganizationNameWithToken(userToken, merchant.OrgID, newName)
		if iamErr != nil && errors.Is(iamErr, services.ErrIAMForbidden) &&
			middleware.GetSysPerm(c.Request.Context())&(1<<middleware.SysPermTenantUpdate) != 0 {
			log.Printf("[MerchantRename] IAM rename escalated to service creds user=%s org=%s",
				middleware.GetUserID(c.Request.Context()), merchant.OrgID)
			_, iamErr = iamClient.UpdateOrganizationName(merchant.OrgID, newName)
		}
	}
	if iamErr != nil {
		log.Printf("[MerchantRename] IAM rename failed org=%s: %v", merchant.OrgID, iamErr)
		// #2707：端点缺失（上游未部署该路由）→ 500/50015（调用方按 code 映射 HTTP 状态）。
		if _, code, message, ok := iamEndpointMissingFailure(iamErr); ok {
			return &gin.H{"code": code, "message": message}
		}
		switch {
		case errors.Is(iamErr, services.ErrIAMForbidden):
			return &gin.H{"code": 40301, "message": "IAM 拒绝修改商户组织名（权限不足）"}
		case errors.Is(iamErr, services.ErrIAMOrgNotFound):
			return &gin.H{"code": 40400, "message": "IAM 组织不存在（org_id 失效）"}
		case errors.Is(iamErr, services.ErrIAMOrgNameConflict):
			return &gin.H{"code": 40900, "message": "商户名在命名空间内已存在（IAM 组织名冲突）"}
		default:
			// D11：上游 IAM 故障属于 bad gateway 语义（与 #2457 站点改名同构）。
			return &gin.H{"code": 50000, "message": "IAM 更新商户组织名失败"}
		}
	}
	log.Printf("[MerchantRename] IAM organization renamed org=%s name=%q", merchant.OrgID, newName)
	return nil
}

// respondMerchantLocalWriteFailure 收敛商户本地写入失败的唯一出口
// （#2459 R2 审计：平台通道与 self 通道必须同一状态码与固定文案；#2592：诊断只进日志）。
//
// nameRenamed=true 表示 IAM 组织名已按权威源改名成功、仅本地镜像未落库 ——
// 必须显式告知可重试（同名重试走幂等分支补写本地，D14）。
func respondMerchantLocalWriteFailure(c *gin.Context, merchantID string, nameRenamed bool, err error) {
	if nameRenamed {
		log.Printf("[MerchantRename] local mirror update failed merchant=%s after IAM rename: %v", merchantID, err)
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "IAM 已改名，本地同步失败，请重试",
		})
		return
	}
	log.Printf("[MerchantRename] local merchant update failed merchant=%s: %v", merchantID, err)
	c.JSON(http.StatusInternalServerError, gin.H{
		"code":    50000,
		"message": "更新商户信息失败，请稍后重试",
	})
}

// GetSelfMerchant GET /api/merchant/self —— 商户管理员读取自己所属商户（#2459 R22 页面数据源）。
func (h *MerchantHandler) GetSelfMerchant(c *gin.Context) {
	ctx := c.Request.Context()
	oid := strings.TrimSpace(middleware.GetOrgID(ctx))
	if oid == "" {
		c.JSON(http.StatusForbidden, gin.H{"code": 40301, "message": "当前账号未绑定商户组织"})
		return
	}
	db := database.GetDB().WithContext(ctx)
	var merchant models.Merchant
	if err := db.Where("org_id = ?", oid).First(&merchant).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "未找到当前账号所属商户"})
		return
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": merchant})
}

// UpdateSelfMerchant PUT /api/merchant/self —— 商户管理员自助改名（#2459 D13/D16）。
//
// 只按 `jwt.oid` 定位商户（`merchants.org_id = oid`），因此结构上不可能改到别人的商户；
// 若请求体显式指定 `org_id` 且与 `jwt.oid` 不一致，直接 403/40301（防"以为能指定"的越界用法）。
// 名称变更仍走与平台通道同一个出口（renameMerchantOrgName）：先 IAM、后本地、失败不落库。
func (h *MerchantHandler) UpdateSelfMerchant(c *gin.Context) {
	var input struct {
		Name  string `json:"name"`
		OrgID string `json:"org_id"`
	}
	if err := c.ShouldBindJSON(&input); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}

	ctx := c.Request.Context()
	if middleware.GetBusinessRole(ctx) != middleware.BusinessRoleMerchantAdmin {
		c.JSON(http.StatusForbidden, gin.H{"code": 40301, "message": "仅商户管理员可自助改名"})
		return
	}
	oid := strings.TrimSpace(middleware.GetOrgID(ctx))
	if oid == "" {
		c.JSON(http.StatusForbidden, gin.H{"code": 40301, "message": "当前账号未绑定商户组织"})
		return
	}
	newName := strings.TrimSpace(input.Name)
	if strings.TrimSpace(input.OrgID) != "" && strings.TrimSpace(input.OrgID) != oid {
		// 跨商户尝试：不查库、不调 IAM。
		c.JSON(http.StatusForbidden, gin.H{"code": 40301, "message": "只能修改自己所属商户"})
		return
	}
	if newName == "" {
		// 空名/空白名：幂等无操作（R7 语义），不调 IAM、不改本地。
		c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"name": ""}})
		return
	}

	db := database.GetDB().WithContext(ctx)
	var merchant models.Merchant
	if err := db.Where("org_id = ?", oid).First(&merchant).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "未找到当前账号所属商户"})
		return
	}
	if newName == merchant.Name {
		c.JSON(http.StatusOK, gin.H{"code": 20000, "data": merchant})
		return
	}
	if failBody := renameMerchantOrgName(c, db, &merchant, newName); failBody != nil {
		code, _ := (*failBody)["code"].(int)
		status := http.StatusInternalServerError
		switch code {
		case 40900:
			status = http.StatusConflict
		case 40400:
			status = http.StatusNotFound
		case 40301:
			status = http.StatusForbidden
		case 40002:
			status = http.StatusBadRequest
		case 50000:
			status = http.StatusBadGateway
		}
		c.JSON(status, *failBody)
		return
	}
	if err := db.Model(&models.Merchant{}).Where("id = ?", merchant.ID).Update("name", newName).Error; err != nil {
		respondMerchantLocalWriteFailure(c, merchant.ID, true, err)
		return
	}
	merchant.Name = newName
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": merchant})
}

// UpdateMerchant PUT /api/merchants/:id - Update merchant
func (h *MerchantHandler) UpdateMerchant(c *gin.Context) {
	id := c.Param("id")

	var input struct {
		Name               string          `json:"name"`
		Phone              string          `json:"phone"`
		Address            string          `json:"address"`
		MerchantType       string          `json:"merchant_type"`
		TransitAddress     string          `json:"transit_address"`
		TransitPhone       string          `json:"transit_phone"`
		TransitContactName string          `json:"transit_contact_name"`
		AdminUID           json.RawMessage `json:"admin_uid"`
	}

	if err := c.ShouldBindJSON(&input); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": bindmsg.Message(err),
		})
		return
	}

	db := database.GetDB().WithContext(c.Request.Context())
	tenantID := middleware.GetTenantID(c.Request.Context())

	// Check if merchant exists
	var merchant models.Merchant
	var q *gorm.DB
	if middleware.GetBusinessRole(c.Request.Context()) == middleware.BusinessRoleMerchantAdmin {
		if oid := middleware.GetOrgID(c.Request.Context()); oid != "" {
			q = db.Where("id = ? AND org_id = ?", id, oid)
		} else {
			q = db.Where("id = ? AND tenant_id = ?", id, tenantID)
		}
	} else {
		q = db.Where("id = ? AND tenant_id = ?", id, tenantID)
	}
	result := q.First(&merchant)
	if result.Error == gorm.ErrRecordNotFound {
		c.JSON(http.StatusNotFound, gin.H{
			"code":    40400,
			"message": "Merchant not found",
		})
		return
	}

	// #2546 D15：普通字段更新与所有权转让分离且有序。
	// 1) 先只写请求中出现的普通字段（map Updates，避免 Save 回写整行）。
	updates := map[string]interface{}{}
	// #2459（D1/D3/D7/D11）：IAM organizations.name 是权威源，merchants.name 只是镜像。
	// 本路由（平台/系统管理员通道）改名 = 先写 IAM，成功后才写本地；IAM 失败一律不落库。
	origName := merchant.Name
	newName := strings.TrimSpace(input.Name)
	nameChanged := newName != "" && newName != origName
	if nameChanged {
		role := middleware.GetBusinessRole(c.Request.Context())
		if role != middleware.BusinessRoleSystemAdmin && role != middleware.BusinessRolePlatformStaff {
			// D13/R12：商户管理员改自己的名字必须走自助通道 PUT /api/merchant/self。
			c.JSON(http.StatusForbidden, gin.H{"code": 40303, "message": "商户管理员请使用商户资料页自助改名"})
			return
		}
		if failBody := renameMerchantOrgName(c, db, &merchant, newName); failBody != nil {
			code, _ := (*failBody)["code"].(int)
			status := http.StatusInternalServerError
			switch code {
			case 40900:
				status = http.StatusConflict
			case 40400:
				status = http.StatusNotFound
			case 40301:
				status = http.StatusForbidden
			case 40002:
				status = http.StatusBadRequest
			case 50000:
				// IAM 上游故障（或本地校验失败）：与 #2457 同构取 502 语义
				status = http.StatusBadGateway
			}
			c.JSON(status, *failBody)
			return
		}
		updates["name"] = newName
	}
	if input.Phone != "" {
		updates["phone"] = input.Phone
	}
	if input.Address != "" {
		updates["address"] = input.Address
	}
	if input.MerchantType != "" {
		updates["merchant_type"] = input.MerchantType
	}
	if input.TransitAddress != "" {
		updates["transit_address"] = input.TransitAddress
	}
	if input.TransitPhone != "" {
		updates["transit_phone"] = input.TransitPhone
	}
	if input.TransitContactName != "" {
		updates["transit_contact_name"] = input.TransitContactName
	}
	if len(updates) > 0 {
		upd := db.Model(&models.Merchant{}).
			Where("id = ? AND tenant_id = ?", merchant.ID, merchant.TenantID).
			Updates(updates)
		if upd.Error != nil {
			// #2459 R2 审计：两条通道同一个本地写失败出口（500/50000 + 固定中文文案），
			// DB 原始错误只进日志（#2592）。
			respondMerchantLocalWriteFailure(c, merchant.ID, nameChanged, upd.Error)
			return
		}
	}

	// 2) 再转让所有权（唯一写入路径，见 transferMerchantOwnership）。
	// RawMessage 区分「字段缺省（不动所有权）」「显式 null（拒绝）」「有值」：
	// OWNER 不能删除也不能清空，只能转让（#2546 D4/Low-3，fail-fast 不静默）。
	if input.AdminUID != nil {
		if strings.TrimSpace(string(input.AdminUID)) == "null" {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "所有人不能置空，只能转让所有权"})
			return
		}
		var requestedOwner string
		if err := json.Unmarshal(input.AdminUID, &requestedOwner); err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "admin_uid 必须是字符串"})
			return
		}
		requestedOwner = strings.TrimSpace(requestedOwner)
		if requestedOwner == nilUUID2546 {
			requestedOwner = ""
		}
		if requestedOwner == "" {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "所有人不能清空，只能转让所有权"})
			return
		}
		// #2546 D1b/D14：所有权比较统一在本地 users.id 空间。
		oldOwner, _, ownerErr := merchantOwnerLocalUID(c.Request.Context(), db, merchant)
		if ownerErr != nil {
			// #2592：诊断只进日志，5xx 文案必须是固定字面量。
			log.Printf("[UpdateMerchant] owner resolution failed merchant=%s: %v", merchant.ID, ownerErr)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "读取商户所有人信息失败，请稍后重试"})
			return
		}
		if requestedOwner != oldOwner {
			previousOwnerID, transferErr := transferMerchantOwnership(c, db, merchant, requestedOwner)
			if transferErr != nil {
				var typed *ownershipTransferError
				if errors.As(transferErr, &typed) {
					msg := typed.Message
					if nameChanged {
						// D14/R21：名称已按 IAM 权威写入（本地镜像已落），失败只影响管理员变更。
						msg = "名称已更新，" + typed.Message
					}
					c.JSON(typed.Status, gin.H{"code": typed.Code, "message": msg})
					return
				}
				// #2592：非类型化转让错误（防御分支）同样只回固定文案。
				log.Printf("[UpdateMerchant] ownership transfer failed merchant=%s new_owner=%s: %v", merchant.ID, requestedOwner, transferErr)
				msg := "转让所有权失败（IAM），请稍后重试"
				if nameChanged {
					// D14/R21：名称已按 IAM 权威写入，失败只影响管理员变更 → 不回滚名称。
					msg = "名称已更新，管理员变更失败（IAM），请稍后重试"
				}
				c.JSON(http.StatusBadGateway, gin.H{"code": 50200, "message": msg})
				return
			}
			log.Printf("[UpdateMerchant] ownership transferred merchant=%s previous_owner=%s new_owner=%s", merchant.ID, previousOwnerID, requestedOwner)
		}
	}

	// 3) 转让已写库，仅重新读取用于响应快照（不再 Save，避免覆盖内存字段）。
	if err := db.Where("id = ?", merchant.ID).First(&merchant).Error; err != nil {
		log.Printf("[UpdateMerchant] reload after update failed merchant=%s: %v", merchant.ID, err)
	}

	resp := gin.H{
		"code": 20000,
		"data": merchant,
	}
	c.JSON(http.StatusOK, resp)
}

// DeleteMerchant DELETE /api/merchants/:id - Delete merchant
func (h *MerchantHandler) DeleteMerchant(c *gin.Context) {
	id := c.Param("id")
	db := database.GetDB().WithContext(c.Request.Context())
	tenantID := middleware.GetTenantID(c.Request.Context())

	// Check if merchant exists
	var merchant models.Merchant
	var q *gorm.DB
	if middleware.GetBusinessRole(c.Request.Context()) == middleware.BusinessRoleMerchantAdmin {
		if oid := middleware.GetOrgID(c.Request.Context()); oid != "" {
			q = db.Where("id = ? AND org_id = ?", id, oid)
		} else {
			q = db.Where("id = ? AND tenant_id = ?", id, tenantID)
		}
	} else {
		q = db.Where("id = ? AND tenant_id = ?", id, tenantID)
	}
	result := q.First(&merchant)
	if result.Error == gorm.ErrRecordNotFound {
		c.JSON(http.StatusNotFound, gin.H{
			"code":    40400,
			"message": "Merchant not found",
		})
		return
	}

	// Check for active sites
	var siteCount int64
	orgAnchor := merchant.OrgID
	if orgAnchor == "" {
		orgAnchor = merchant.TenantID
	}
	db.Model(&models.Site{}).Where("org_id = ? AND status = ?", orgAnchor, "active").Count(&siteCount)
	if siteCount > 0 {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "Cannot delete merchant with active sites",
		})
		return
	}

	// Check for incomplete orders (paid or in_lease status)
	var orderCount int64
	db.Model(&models.Order{}).Where("org_id = ? AND status IN (?)", orgAnchor, []string{models.OrderStatusPaid, models.OrderStatusInLease}).Count(&orderCount)
	if orderCount > 0 {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "Cannot delete merchant with incomplete orders",
		})
		return
	}

	// #2031 C（D4）：级联解除商户及其下属网点的成员 relation。
	// 用户记录保留（可重新加回）；失败显式返回，不静默吞错。
	iamClient := services.NewIAMClient()
	unbind := func(userID, orgID string) error {
		var u models.User
		if err := db.Where("id = ?", userID).First(&u).Error; err != nil || u.IAMSub == "" {
			return nil // 无 IAM 映射：仅清理本地 relation
		}
		return iamClient.UnbindUserFromOrganization(u.IAMSub, orgID, u.IAMSub)
	}
	var merchantMembers []models.MerchantMember
	db.Where("tenant_id = ?", tenantID).Find(&merchantMembers)
	for _, m := range merchantMembers {
		if err := unbind(m.UserID, merchant.OrgID); err != nil {
			log.Printf("[MerchantDelete] cascade unbind merchant member failed: %v", err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "级联解除商户成员失败，请稍后再试"})
			return
		}
	}
	var siteMembers []models.SiteMember
	db.Where("tenant_id = ?", tenantID).Find(&siteMembers)
	for _, m := range siteMembers {
		var site models.Site
		if err := db.Where("id = ?", m.SiteID).First(&site).Error; err != nil || site.OrgID == "" {
			continue
		}
		if err := unbind(m.UserID, site.OrgID); err != nil {
			log.Printf("[MerchantDelete] cascade unbind site member failed: %v", err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "级联解除网点成员失败，请稍后再试"})
			return
		}
	}
	db.Where("tenant_id = ?", tenantID).Delete(&models.MerchantMember{})
	db.Where("tenant_id = ?", tenantID).Delete(&models.SiteMember{})

	// Soft delete by setting status to inactive
	merchant.Status = "inactive"
	result = db.Save(&merchant)
	if result.Error != nil {
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "Failed to delete merchant: " + result.Error.Error(),
		})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "Merchant deleted successfully",
	})
}

// Helper function to parse integer with default
func parseInt(s string, defaultValue int) int {
	var result int
	_, err := fmt.Sscanf(s, "%d", &result)
	if err != nil {
		return defaultValue
	}
	return result
}

// initSystemRoles creates the 4 system roles in the local DB for a new tenant.
// Uses services.AllRoleTemplates for role definitions.
func initSystemRoles(db *gorm.DB, iamClient *services.IAMClient, tenantID, nsID string) {
	log.Printf("[initSystemRoles] Starting role init for tenant=%s ns=%s", tenantID, nsID)
	systemRoles := map[string][]string{
		"merchant_admin":    {"instrument:create", "instrument:read", "instrument:update", "instrument:delete", "instrument:price", "instrument:price_config", "instrument:maintain", "repair:start", "repair:complete", "repair:accept", "order:create", "order:read", "order:update", "order:cancel"},
		"site_admin":        {"instrument:create", "instrument:read", "instrument:update", "instrument:price", "instrument:maintain", "repair:start", "repair:complete", "repair:accept", "order:read", "order:update", "order:cancel"},
		"site_member":       {"instrument:create", "instrument:read", "instrument:update", "instrument:maintain", "repair:start", "repair:complete", "repair:accept", "order:create", "order:read", "order:update"},
		"repair_technician": {"instrument:read", "instrument:maintain", "repair:start", "repair:complete"},
	}
	for code, codes := range systemRoles {
		role := models.Role{
			TenantID:      tenantID,
			IAMTemplateID: "",
			Name:          services.AllRoleTemplates[code].Name,
			Code:          code,
			CusPermCodes:  codes,
			IsSystem:      true,
		}
		result := db.Clauses(clause.OnConflict{DoNothing: true}).Create(&role)
		if result.Error != nil {
			log.Printf("[initSystemRoles] Warning: failed to create role %s: %v", code, result.Error)
		} else if result.RowsAffected > 0 {
			log.Printf("[initSystemRoles] Created system role %s for tenant %s", code, tenantID)
		}
	}
	// Also sync role templates to IAM for the namespace (idempotent)
	for code := range systemRoles {
		if t, ok := services.AllRoleTemplates[code]; ok {
			if len(t.SysPermBits) > 0 {
				if err := iamClient.SyncRoleTemplateSysPerm(nsID, code, t.SysPermBits); err != nil {
					log.Printf("[initSystemRoles] Warning: failed to sync sys_perm for %s: %v", code, err)
				}
			}
			if len(t.CusPermCodes) > 0 {
				cusPerm, cusPermExt := services.ComputeCusPermBitmapExt(t.CusPermCodes, func(code string) int {
					return middleware.PermissionRegistry.GetCusPermBit(code)
				})
				if err := iamClient.SyncRoleTemplateCusPerm(nsID, code, cusPerm, cusPermExt); err != nil {
					log.Printf("[initSystemRoles] Warning: failed to sync cus_perm for %s: %v", code, err)
				}
			}
		}
	}
}

type MerchantTransitInfo struct {
	MerchantType string
	Address      string
	Phone        string
	ContactName  string
}

func GetMerchantTransitInfo(ctx context.Context, tenantID string) *MerchantTransitInfo {
	db := database.GetDB()
	var merchant models.Merchant
	if err := db.Where("tenant_id = ?", tenantID).First(&merchant).Error; err != nil {
		return nil
	}
	return &MerchantTransitInfo{
		MerchantType: merchant.MerchantType,
		Address:      merchant.TransitAddress,
		Phone:        merchant.TransitPhone,
		ContactName:  merchant.TransitContactName,
	}
}

// GetMerchantTransitInfos 批量版（#2451）：一次查询取回全部 tenant 的商户，
// 每个 tenant 取 id 最小的商户——复刻单条 helper 的 First() 语义（主键升序 LIMIT 1）。
// tenantIDs 为空 → 空 map 且不发查询；查询失败 → 空 map，调用方按「无商户」回退，
// 等价于单条 helper 返回 nil。GetMerchantTransitInfo 保持逐条版不动。
func GetMerchantTransitInfos(ctx context.Context, tenantIDs []string) map[string]*MerchantTransitInfo {
	out := make(map[string]*MerchantTransitInfo, len(tenantIDs))
	if len(tenantIDs) == 0 {
		return out
	}
	db := database.GetDB()
	var merchants []models.Merchant
	if err := db.Where("tenant_id IN ?", tenantIDs).Order("id ASC").Find(&merchants).Error; err != nil {
		return out
	}
	for _, merchant := range merchants {
		if _, ok := out[merchant.TenantID]; ok {
			continue
		}
		out[merchant.TenantID] = &MerchantTransitInfo{
			MerchantType: merchant.MerchantType,
			Address:      merchant.TransitAddress,
			Phone:        merchant.TransitPhone,
			ContactName:  merchant.TransitContactName,
		}
	}
	return out
}
