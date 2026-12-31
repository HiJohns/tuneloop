package handlers

import (
	"context"
	"errors"
	"fmt"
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
	"github.com/google/uuid"
	"gorm.io/gorm"
)

type MerchantMemberHandler struct{}

func NewMerchantMemberHandler() *MerchantMemberHandler {
	return &MerchantMemberHandler{}
}

// ListMembers GET /admin/merchants/:id/members - List merchant members
func (h *MerchantMemberHandler) ListMembers(c *gin.Context) {
	merchantID := c.Param("id")
	db := database.GetDB().WithContext(c.Request.Context())
	tenantID := middleware.GetTenantID(c.Request.Context())

	// #2274：读取锚 = 商户 org（与 #2250 写入锚一致）
	merchant, ok := loadMerchantForAccess(db, tenantID, merchantID, c)
	if !ok {
		return
	}
	anchor := merchant.OrgID
	if anchor == "" {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "商户 org 缺失"})
		return
	}

	// #2164: 服务端分页 + total
	page := parseInt(c.DefaultQuery("page", "1"), 1)
	pageSize := clampPageSize(parseInt(c.DefaultQuery("page_size", "20"), 20), 20, maxPageSize)

	// #2546 D1/D3：默认口径仍是「商户管理员」（既有调用方行为不变）；
	// include=all 返回本商户全部 active 成员，供「转让所有权」候选使用。
	includeAll := strings.EqualFold(strings.TrimSpace(c.Query("include")), "all")
	// #2546 D1b：admin_uid 读取侧归一化到本地 users.id（历史行写的是 IAM 用户 id）。
	ownerUID, ownerAnchorPresent, ownerErr := merchantOwnerLocalUID(c.Request.Context(), db, merchant)
	if ownerErr != nil {
		// #2592：诊断只进日志，5xx 文案必须是固定字面量。
		log.Printf("[MerchantMemberList] owner resolution failed merchant=%s: %v", merchant.ID, ownerErr)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "读取商户所有人信息失败，请稍后重试"})
		return
	}
	// #2546 D14：转让门控真值 = 本商户 admin_uid 是否等于当前登录账号（同一本地 id 空间）。
	// 平台级 users.is_owner（JWT is_owner）与组织 OWNER 无关，禁止作为门控。
	viewerUID, viewerErr := viewerLocalUserID(c, db)
	if viewerErr != nil {
		log.Printf("[MerchantMemberList] viewer resolution failed merchant=%s: %v", merchant.ID, viewerErr)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "读取当前登录账号失败，请稍后重试"})
		return
	}
	viewerIsOwner := ownerUID != "" && viewerUID == ownerUID

	applyFilters := func(q *gorm.DB) *gorm.DB {
		q = q.Where("merchant_members.merchant_id = ? AND merchant_members.tenant_id = ?", merchantID, anchor)
		if includeAll {
			return q.Where("(merchant_members.status = ? OR merchant_members.status = ? OR merchant_members.status IS NULL)", "active", "")
		}
		return q.Where("merchant_members.role = ?", "merchant_admin")
	}

	// #2274：显式锚查询 → 关闭自动租户范围（平台管理员 tid 为共享 tenant）
	qdb := db.WithContext(database.IdentityCtx(c.Request.Context()))
	var total int64
	applyFilters(qdb.Table("merchant_members").
		Joins("JOIN users ON users.id = merchant_members.user_id")).
		Count(&total)

	var members []struct {
		UserID       string    `json:"user_id"`
		UserName     string    `json:"user_name"`
		PersonalName string    `gorm:"column:personal_name" json:"-"`
		UserEmail    string    `json:"user_email"`
		Role         string    `json:"role"`
		Status       string    `json:"status"`
		IsOwner      bool      `json:"is_owner"`
		CreatedAt    time.Time `json:"created_at"`
	}

	applyFilters(qdb.Table("merchant_members").
		Select("merchant_members.user_id, users.name as personal_name, users.email as user_email, merchant_members.role, merchant_members.status, merchant_members.created_at").
		Joins("JOIN users ON users.id = merchant_members.user_id")).
		Order("merchant_members.created_at DESC").
		Offset((page - 1) * pageSize).Limit(pageSize).
		Scan(&members)

	// #3302：工作场景展示名经唯一解析器（组织昵称 → 个人姓名）。
	memberIDs := make([]string, 0, len(members))
	for _, m := range members {
		memberIDs = append(memberIDs, m.UserID)
	}
	memberNames := loadTenantDisplayNamesByIDs(c.Request.Context(), qdb, merchant.TenantID, displayAudience(c.Request.Context()), memberIDs)
	for i := range members {
		members[i].UserName = memberNames[members[i].UserID]
		if members[i].UserName == "" {
			members[i].UserName = members[i].PersonalName
		}
		// #2546 D1：is_owner 只是响应级计算字段（不落库），本地权威是 merchants.admin_uid。
		members[i].IsOwner = ownerUID != "" && members[i].UserID == ownerUID
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"list":      members,
			"total":     total,
			"page":      page,
			"page_size": pageSize,
			"owner_uid": ownerUID,
			// #2546 D1b：admin_uid 是否有值（区分「未锚定所有人」与「成员记录缺失」）。
			"owner_anchor_present": ownerAnchorPresent,
			// #2546 D14：前端「转让所有权」入口的唯一门控真值（本地 users.id 空间）。
			"viewer_uid":      viewerUID,
			"viewer_is_owner": viewerIsOwner,
		},
	})
}

// AddMember POST /admin/merchants/:id/members - Add member to merchant.
// The IAM binding org for a merchant is its own tenant_id.
func (h *MerchantMemberHandler) AddMember(c *gin.Context) {
	merchantID := c.Param("id")
	db := database.GetDB().WithContext(c.Request.Context())
	tenantID := middleware.GetTenantID(c.Request.Context())

	if !hasMerchantAccess(db, tenantID, merchantID, c) {
		return
	}

	var input struct {
		UserID         string                   `json:"user_id"`
		Role           string                   `json:"role"`
		UserIDs        []map[string]interface{} `json:"user_ids"`
		SkipActivation bool                     `json:"skip_activation"`
		// #2366：与网点成员共用 addMemberUser（密码模式字段同步，避免规则漂移）。
		NewUsers []addMemberUser `json:"new_users"`
	}

	if err := c.ShouldBindJSON(&input); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": bindmsg.Message(err),
		})
		return
	}

	var usersToProcess []map[string]interface{}

	if input.UserID != "" && len(input.UserIDs) == 0 {
		usersToProcess = []map[string]interface{}{
			{"user_id": input.UserID, "role": input.Role},
		}
	} else if len(input.UserIDs) > 0 {
		usersToProcess = input.UserIDs
	} else if len(input.NewUsers) == 0 {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40001,
			"message": "Either user_id, user_ids, or new_users must be provided",
		})
		return
	}

	// #2250/#2274：商户归属锚 = org（显式范围查询，避免共享 tenant 下 404）
	merchant, ok := loadMerchantForAccess(db, tenantID, merchantID, c)
	if !ok {
		return
	}
	merchantAnchor := merchant.OrgID
	if merchantAnchor == "" {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "商户 org 缺失"})
		return
	}

	iamClient := services.NewIAMClient()
	userToken := services.ExtractUserToken(c)
	operatorID := middleware.GetUserID(c.Request.Context())

	var directlyAdded []gin.H
	var bindErrors []gin.H
	var initialPasswords []gin.H
	var roleErrors []gin.H
	// #2788 D2/D4：pending 账号（bind 被排队）的角色模板分配顺延。
	var deferredRoles []gin.H

	if len(input.NewUsers) > 0 {
		for _, nu := range input.NewUsers {
			// #2366：统一走共享构造函数（与网点成员同一套密码模式规则）。
			createReq, identifier, fail := newUserCreateReq(c, nu, "商户成员 - "+merchant.Name, operatorID, input.SkipActivation)
			if fail != nil {
				c.JSON(fail.Status, fail.Body)
				return
			}
			if createReq.Password != "" {
				log.Printf("[MerchantAddMember] direct activation with generated/initial password for %s", identifier)
			}
			userResult, err := iamClient.CreateOrGetUser(userToken, createReq)
			if err != nil {
				var conflictErr *services.UsernameConflictError
				if errors.As(err, &conflictErr) {
					// #3136 RC4：同商户范围的用户名冲突不是「别人的账号」。
					// 本地已有该行（写锚 = 商户 org，见 §D7）且未建成员时按
					// 「续做」继续，而不是 409；归属无法解析时给可行动的中文提示。
					// R1 审计 Bug 1：续做只认商户 org 锚，不能用直绑闸门的
					// 「JWT tenant」锚 —— 同租户里的网点员工缓存行正是 tenant 锚，
					// 放行会把别人的账号静默代挂成本商户成员。
					if conflictErr.UserID == "" {
						log.Printf("[MerchantAddMember] unresolved username conflict identifier=%s", identifier)
						c.JSON(http.StatusConflict, gin.H{
							"code":    40900,
							"message": "该登录名已被占用，请换一个登录名",
						})
						return
					}

					var localConflict models.User
					lookupErr := db.Where("id = ? OR iam_sub = ?", conflictErr.UserID, conflictErr.UserID).
						First(&localConflict).Error
					if lookupErr == nil && merchantResumeScopeAllowed(localConflict, merchant) {
						// #3808: cross-merchant guard (#3233) must run before any
						// local cache refresh / IAM bind / membership write.
						if rejectCrossMerchantIdentity(c, db, merchant.OrgID, localConflict.ID) {
							return
						}
						// 本地缓存刷新：org 锚行不得用 `tenant_id = <JWT tenant>`
						// 过滤（恒 0 行），只按主键更新。
						updates := map[string]interface{}{
							"deleted_at": nil,
							"status":     "active",
						}
						if strings.TrimSpace(localConflict.Email) == "" && conflictErr.Email != "" {
							updates["email"] = conflictErr.Email
						}
						if strings.TrimSpace(localConflict.Name) == "" && conflictErr.Name != "" {
							updates["name"] = conflictErr.Name
						}
						if err := db.Model(&models.User{}).
							Where("id = ?", localConflict.ID).Updates(updates).Error; err != nil {
							log.Printf("[MerchantAddMember] Failed to refresh local user cache %s: %v", localConflict.ID, err)
						}
						role := nu.Role
						if role == "" {
							role = services.RoleSiteMember
						}
						log.Printf("[MerchantAddMember] resuming same-merchant account username=%s user=%s", conflictErr.Username, localConflict.ID)
						usersToProcess = append(usersToProcess, map[string]interface{}{
							"user_id": localConflict.ID,
							"role":    role,
						})
						continue
					}

					var memberCount int64
					db.Model(&models.MerchantMember{}).
						Where("user_id = ? AND tenant_id = ?", conflictErr.UserID, merchantAnchor).
						Count(&memberCount)

					type merchantInfo struct {
						MerchantName string `json:"merchant_name"`
						Role         string `json:"role"`
					}
					var merchants []merchantInfo
					db.Table("merchant_members").
						Select("merchants.name AS merchant_name, merchant_members.role").
						Joins("JOIN merchants ON merchants.id = merchant_members.merchant_id").
						Where("merchant_members.user_id = ? AND merchant_members.tenant_id = ?", conflictErr.UserID, merchantAnchor).
						Scan(&merchants)

					// #3302：冲突提示是工作场景人员展示；命中本地用户行时按该行租户
					// 解析组织昵称（name 保持个人姓名），仅 IAM 用户保留 IAM 姓名兜底。
					conflictName := conflictErr.Name
					conflictDisplay := conflictErr.Name
					if lookupErr == nil {
						if strings.TrimSpace(localConflict.Name) != "" {
							conflictName = localConflict.Name
						}
						conflictDisplay = conflictName
						ctx := c.Request.Context()
						resolved := loadDisplayNamesForUsers(ctx, db.WithContext(database.IdentityCtx(ctx)),
							merchant.OrgID, displayAudience(ctx), []models.User{localConflict})
						if name := strings.TrimSpace(resolved[localConflict.ID]); name != "" {
							conflictDisplay = name
						}
					}
					c.JSON(http.StatusConflict, gin.H{
						"code": 40901,
						"data": gin.H{
							"conflicts": []gin.H{{
								"user_id":         conflictErr.UserID,
								"name":            conflictName,
								"display_name":    conflictDisplay,
								"email_masked":    services.MaskEmail(conflictErr.Email),
								"phone_masked":    services.MaskPhone(conflictErr.Phone),
								"username_masked": services.MaskUsername(conflictErr.Username),
								"matched_fields":  services.MatchIdentifier(conflictErr.Phone, conflictErr.Email, conflictErr.Username, "", conflictErr.Email, ""),
								"same_merchant":   memberCount > 0,
								"merchants":       merchants,
								"error":           conflictErr.Error(),
							}},
						},
					})
					return
				}
				log.Printf("[MerchantAddMember] Failed to create user %s: %v", createReq.Email, err)
				bindErrors = append(bindErrors, gin.H{
					"email":      createReq.Email,
					"identifier": identifier,
					"error":      err.Error(),
				})
				continue
			}
			if userResult.Conflict {
				// #3808: an existing IAM account must never be silently bound from
				// the new_users branch. Resolve the local user row first; without a
				// local row the account is rejected (40902) with zero IAM/local
				// business writes, and cross-merchant hits are rejected by the
				// #3233 predicate before any write.
				var existingLocal models.User
				lookupErr := db.Where("iam_sub = ? OR id = ?", userResult.UserID, userResult.UserID).
					First(&existingLocal).Error
				if lookupErr != nil {
					if errors.Is(lookupErr, gorm.ErrRecordNotFound) {
						log.Printf("[MerchantAddMember] rejecting existing IAM user without local row iam_sub=%s", userResult.UserID)
						c.JSON(http.StatusConflict, gin.H{
							"code":    40902,
							"message": errAlreadyRegistered,
							"data":    gin.H{"registered": true},
						})
						return
					}
					log.Printf("[MerchantAddMember] Failed to look up local user for IAM user %s: %v", userResult.UserID, lookupErr)
					c.JSON(http.StatusInternalServerError, gin.H{
						"code":    50000,
						"message": "无法校验账号归属，请稍后重试",
					})
					return
				}

				if rejectCrossMerchantIdentity(c, db, merchant.OrgID, existingLocal.ID) {
					return
				}
				if !merchantResumeScopeAllowed(existingLocal, merchant) {
					log.Printf("[MerchantAddMember] rejecting existing IAM user outside merchant scope local=%s", existingLocal.ID)
					c.JSON(http.StatusConflict, gin.H{
						"code":    40902,
						"message": errAlreadyRegistered,
						"data":    gin.H{"registered": true},
					})
					return
				}

				updates := map[string]interface{}{
					"deleted_at": nil,
					"status":     "active",
				}
				if len(userResult.ExistingUsers) > 0 {
					existingUser := userResult.ExistingUsers[0]
					updates["name"] = existingUser.Name
					updates["email"] = existingUser.Email
				}
				if existingLocal.Phone == "" {
					updates["phone"] = createReq.Phone
				}
				// #3149：本地缓存行的写锚是商户 org（#2274），JWT tenant 可能与之不同
				// （新商户 org_id != tenant_id）。恢复写只按主键定位（与 #3136 续做分支同口径），
				// 不得再叠 `tenant_id = <JWT tenant>` —— 对 org 锚行恒 0 行且 err == nil，
				// 表现为「201 但缓存不刷新」的静默失败。
				res := db.Model(&models.User{}).
					Where("id = ?", existingLocal.ID).
					Updates(updates)
				if res.Error != nil {
					log.Printf("[MerchantAddMember] Failed to restore local user cache %s: %v", existingLocal.ID, res.Error)
				} else if res.RowsAffected == 0 {
					// 观察项（计划 D3）：行在 First 与 Updates 之间被并发硬删。
					// 不改响应语义，只保证不再静默。
					log.Printf("[MerchantAddMember] WARN local user cache row vanished during restore %s", existingLocal.ID)
				}

				// #2626 观察项：这里的 role 是**功能角色模板码**，仅用于 IAM 关系绑定
				// 与模板分配（BindUserToOrganization / AssignRoleTemplate），
				// **不写入 `users.role` / `users.roles`** —— 本地镜像另由上方
				// DeriveRoles 产出（D1/D2）。
				role := nu.Role
				if role == "" {
					role = services.RoleSiteMember
				}
				log.Printf("[MerchantAddMember] resuming existing IAM account by local user id=%s", existingLocal.ID)
				usersToProcess = append(usersToProcess, map[string]interface{}{
					"user_id": existingLocal.ID,
					"role":    role,
				})
				continue
			}

			if createReq.Password != "" {
				// #2366：identifier = 实际登录名；email 保留兼容旧前端。
				initialPasswords = append(initialPasswords, gin.H{
					"identifier": identifier,
					"email":      createReq.Email,
					"password":   createReq.Password,
				})
			}

			// #2626 D2：商户直属成员的功能角色 = merchant_staff（STAFF 关系），
			// 由派生函数产出 users.role（主角色）+ users.roles（多值镜像）。
			mirror := services.DeriveRoles(services.OrgLevelMerchant, services.IAMRoleStaff, nil)
			localUser := models.User{
				ID:       userResult.UserID,
				IAMSub:   userResult.UserID,
				TenantID: merchantAnchor,
				OrgID:    merchantAnchor,
				// #2788 D3：本地缓存写请求真值（username / status / 强制改密）。
				Username:            createReq.Username,
				Name:                createReq.Name,
				Email:               createReq.Email,
				Phone:               createReq.Phone,
				Role:                mirror.Primary,
				Roles:               mirror.All,
				Status:              statusFromDirect(createReq.SkipActivation),
				ForcePasswordChange: createReq.ForcePasswordChange,
			}
			if err := db.Create(&localUser).Error; err != nil {
				log.Printf("[MerchantAddMember] Failed to create local user %s: %v", userResult.UserID, err)
			}
			// #2626 观察项：同上，功能角色模板码仅用于 IAM 绑定，不写本地镜像列。
			role := nu.Role
			if role == "" {
				role = services.RoleSiteMember
			}
			usersToProcess = append(usersToProcess, map[string]interface{}{
				"user_id": userResult.UserID,
				"role":    role,
			})
		}
	}

	for _, userEntry := range usersToProcess {
		userID, ok := userEntry["user_id"].(string)
		if !ok || userID == "" {
			continue
		}

		role := input.Role
		if r, ok := userEntry["role"].(string); ok && r != "" {
			role = r
		}

		// #2546 D2：所有权只能转让，不能追加 —— 显式 OWNER 请求直接拒绝（不调 IAM、
		// 不写本地），否则 IAM 侧必然 400（组织已有 OWNER）。
		if isOwnerRoleRequest(role) {
			c.JSON(http.StatusBadRequest, gin.H{
				"code":    40002,
				"message": "所有人不能通过添加成员设置，请使用转让所有权",
			})
			return
		}

		// #3808 D3: resolve the local users row first (by local id OR IAM sub)
		// and fail closed when it does not exist. Every binding path writes
		// merchant_members.user_id = local users.id and runs the guards below
		// against that local id.
		var targetUser models.User
		if err := db.Where("id = ? OR iam_sub = ?", userID, userID).First(&targetUser).Error; err != nil {
			if errors.Is(err, gorm.ErrRecordNotFound) {
				log.Printf("[MerchantAddMember] local user not found for binding id=%s", userID)
				c.JSON(http.StatusConflict, gin.H{
					"code":    40911,
					"message": "该用户属于其他商户，请发送加入邀请，由本人确认加入",
					"data":    gin.H{"need_invite": true},
				})
				return
			}
			log.Printf("[MerchantAddMember] failed to resolve local user id=%s: %v", userID, err)
			c.JSON(http.StatusInternalServerError, gin.H{
				"code":    50000,
				"message": "无法校验账号归属，请稍后重试",
			})
			return
		}
		localUserID := targetUser.ID

		var existingMember models.MerchantMember
		// #3136 RC4：「已是本商户成员」是幂等成功，不是「没有可添加的用户」。
		// 重复提交（user_ids 重复点击 / new_users 原样重试）必须 201/20100 且
		// 不重复插入、不重复调 IAM 写。
		if err := db.Where("merchant_id = ? AND user_id = ?", merchantID, localUserID).
			First(&existingMember).Error; err == nil {
			directlyAdded = append(directlyAdded, gin.H{
				"user_id":        localUserID,
				"role":           existingMember.Role,
				"already_member": true,
				// #3152：与 site/transit 条目同形（已是成员时带中文提示）。
				"message": "该用户已是本商户成员，无需重复添加",
			})
			continue
		}

		// #3233 W2：跨商户身份禁止（唯一谓词）。同一账号不得在两个商户各持
		// active 身份；守卫放在绑定与任何 IAM 调用之前，命中即 409 + 40904。
		// 目标商户 org = merchants.org_id（= merchant_members.tenant_id）。
		if rejectCrossMerchantIdentity(c, db, merchant.OrgID, localUserID) {
			return
		}

		// #2428 D3：跨租户禁止 direct bind；只能走加入邀请。
		// #3136 RC1：可信归属 = {JWT tenant, merchants.tenant_id, merchants.org_id}，
		// 否则新商户（org_id != tenant_id）会把同一请求刚建出来的自家人判成跨商户。
		if !merchantMemberScopeAllowed(targetUser, merchant, tenantID) {
			c.JSON(http.StatusConflict, gin.H{
				"code":    40911,
				"message": "该用户属于其他商户，请发送加入邀请，由本人确认加入",
				"data":    gin.H{"need_invite": true},
			})
			return
		}

		normalizedRole := normalizeRole(role)
		iamRole := merchantMemberIAMRole(normalizedRole)
		templateCode := normalizedRole

		// Bind to the merchant's own org (merchant.OrgID) — NOT the namespace
		// tenant id. site_member.go binds site members to site.OrgID; the
		// equivalent here is merchant.OrgID, so IAM org bindings stay
		// consistent with existing members (#1718/#1715 backfill).
		bindOrg := merchant.OrgID
		if bindOrg == "" {
			bindOrg = tenantID
		}
		// #2788 D2：bind 被排队（pending 账号）时 IAM 未建关系，模板分配必然 404
		// → 顺延为 deferred_roles + WARN，不计入 role_errors。
		// #3175：IAM 主体取 users.iam_sub（本地 id ≠ IAM id 的账号直接传本地 id 会 502）。
		iamUserID := resolveIAMSub(db, localUserID)
		queued, err := iamClient.BindUserToOrganizationWithTokenDetailed(userToken, iamUserID, bindOrg, iamRole, operatorID)
		if err != nil {
			log.Printf("[MerchantAddMember] IAM BindUser failed for local=%s iam=%s to org %s: %v", localUserID, iamUserID, bindOrg, err)
			bindErrors = append(bindErrors, gin.H{
				"user_id": localUserID,
				"error":   err.Error(),
			})
			continue
		}
		if queued {
			log.Printf("[MerchantAddMember] WARN role assignment deferred: pending activation user=%s org=%s code=%s", localUserID, bindOrg, templateCode)
			deferredRoles = append(deferredRoles, deferredRoleEntry(localUserID, templateCode))
		} else {
			nsID := middleware.GetNamespaceID(c.Request.Context())
			if templates, err := iamClient.ListRoleTemplates(nsID); err == nil {
				for _, t := range templates {
					if t.Code == templateCode {
						if err := iamClient.AssignRoleTemplateToUserWithToken(userToken, iamUserID, bindOrg, t.Code); err != nil {
							log.Printf("[MerchantAddMember] AssignRoleTemplate failed for user local=%s iam=%s code %s: %v", localUserID, iamUserID, templateCode, err)
							roleErrors = append(roleErrors, gin.H{
								"user_id":       localUserID,
								"template_code": templateCode,
								"error":         err.Error(),
							})
						}
						break
					}
				}
			} else {
				log.Printf("[MerchantAddMember] ListRoleTemplates failed: %v", err)
				roleErrors = append(roleErrors, gin.H{
					"error": "failed to list role templates: " + err.Error(),
				})
			}
		}

		member := models.MerchantMember{
			TenantID:   merchantAnchor,
			MerchantID: merchantID,
			UserID:     localUserID,
			Role:       role,
		}
		result := db.Create(&member)
		if result.Error != nil {
			// #2887: 上游英文原文只进日志；用户侧只给中文可行动文案。
			log.Printf("[MerchantAddMember] create merchant member failed: user=%s err=%v", localUserID, result.Error)
			c.JSON(http.StatusInternalServerError, gin.H{
				"code":    50000,
				"message": "添加成员失败，请稍后重试",
			})
			return
		}

		directlyAdded = append(directlyAdded, gin.H{
			"user_id": localUserID,
			"role":    role,
		})
	}

	// #3136 RC3：全部失败不得伪装成功（directly_added 为空 + bind_errors 非空
	// 旧实现仍返回 201/20100，调用方按成功处理，成员却没加上）。
	// 上游英文原文只进日志；用户侧固定中文（#2887/#2729 口径）。
	if len(directlyAdded) == 0 {
		if len(bindErrors) > 0 {
			log.Printf("[MerchantAddMember] all bind failed merchant=%s errors=%d", merchantID, len(bindErrors))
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
		"merchant_id":    merchantID,
		"directly_added": directlyAdded,
	}
	if len(bindErrors) > 0 {
		responseData["bind_errors"] = bindErrors
	}
	if len(initialPasswords) > 0 {
		responseData["initial_passwords"] = initialPasswords
	}
	if len(roleErrors) > 0 {
		responseData["role_errors"] = roleErrors
	}
	// #2788 D4：与 sites / transit-sites 端点对称。
	if len(deferredRoles) > 0 {
		responseData["deferred_roles"] = deferredRoles
	}

	c.JSON(http.StatusCreated, gin.H{
		"code": 20100,
		"data": responseData,
	})
}

// UpdateMemberRole PUT /admin/merchants/:id/members/:uid - Update member role
func (h *MerchantMemberHandler) UpdateMemberRole(c *gin.Context) {
	merchantID := c.Param("id")
	userID := c.Param("uid")
	db := database.GetDB().WithContext(c.Request.Context())
	tenantID := middleware.GetTenantID(c.Request.Context())

	var input struct {
		Role string `json:"role" binding:"required"`
	}
	if err := c.ShouldBindJSON(&input); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": bindmsg.Message(err),
		})
		return
	}

	// #2250（返工）：成员与 IAM 组织统一锚定商户 org（共享 tenant 不得当组织用）
	merchant, ok := loadMerchantForAccess(db, tenantID, merchantID, c)
	if !ok {
		return
	}
	anchor := merchant.OrgID
	if anchor == "" {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "merchant org anchor is missing"})
		return
	}

	// #2546 D2：所有权只能转让 —— 显式 OWNER 请求、以及改当前所有人角色都必须拒绝，
	// 且不调 IAM（IAM 侧会 400/403，本地不得先行写入）。
	if isOwnerRoleRequest(input.Role) || isOwnerRoleRequest(normalizeRole(input.Role)) {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "所有人不能通过改角色设置，请使用转让所有权",
		})
		return
	}
	// #2546 D1b/D14：owner 比较统一在本地 users.id 空间（历史 admin_uid 可能是 IAM id）。
	ownerUID, _, ownerErr := merchantOwnerLocalUID(c.Request.Context(), db, merchant)
	if ownerErr != nil {
		// #2592：诊断只进日志，5xx 文案必须是固定字面量。
		log.Printf("[MerchantMemberUpdateRole] owner resolution failed merchant=%s user=%s: %v", merchant.ID, userID, ownerErr)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "读取商户所有人信息失败，请稍后重试"})
		return
	}
	if ownerUID != "" && userID == ownerUID {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "所有人不能改角色，请使用转让所有权",
		})
		return
	}

	// #2815 D4：pending（未激活）成员在 IAM 侧没有 active 关系 —— 角色写入必然 404。
	//   merchant_admin 分支以 bind 的 `queued` 判定；其余分支以 IAM status 判定；
	//   命中 → 顺延（deferred_roles + WARN），不写 IAM、不返回 500。
	var deferredRoles []gin.H
	var iamUser models.User
	if err := db.Where("id = ?", userID).First(&iamUser).Error; err == nil && iamUser.IAMSub != "" {
		normalizedRole := normalizeRole(input.Role)
		iamRole := merchantMemberIAMRole(normalizedRole)
		templateCode := normalizedRole

		iamClient := services.NewIAMClient()
		userToken := services.ExtractUserToken(c)

		deferred := false
		// #2250（返工）：IAM 调用失败必须显式返回（不得本地改角色而 IAM 漂移）
		if normalizedRole == "merchant_admin" {
			queued, bindErr := iamClient.BindUserToOrganizationWithTokenDetailed(userToken, iamUser.IAMSub, anchor, iamRole, middleware.GetUserID(c.Request.Context()))
			if bindErr != nil {
				log.Printf("[MerchantUpdateRole] BindUser failed for %s: %v", iamUser.IAMSub, bindErr)
				c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "更新成员角色失败，请稍后重试"})
				return
			}
			deferred = queued
		} else if pendingActivationGuard(iamClient, iamUser.IAMSub) {
			deferred = true
		} else if demoteErr := iamClient.UpdateUserRoleInOrgWithToken(userToken, anchor, iamUser.IAMSub, iamRole); demoteErr != nil {
			log.Printf("[MerchantUpdateRole] UpdateRole failed for %s: %v", iamUser.IAMSub, demoteErr)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "更新成员角色失败，请稍后重试"})
			return
		}

		if deferred {
			log.Printf("[MerchantUpdateRole] WARN role assignment deferred: pending activation user=%s org=%s code=%s", iamUser.IAMSub, anchor, templateCode)
			deferredRoles = append(deferredRoles, deferredRoleEntry(userID, templateCode))
		} else {
			nsID := middleware.GetNamespaceID(c.Request.Context())
			templates, err := iamClient.ListRoleTemplates(nsID)
			if err != nil {
				log.Printf("[MerchantUpdateRole] ListRoleTemplates failed: %v", err)
				c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "更新成员角色失败，请稍后再试"})
				return
			}
			for _, t := range templates {
				if t.Code == templateCode {
					if err := iamClient.AssignRoleTemplateToUserWithToken(userToken, iamUser.IAMSub, anchor, t.Code); err != nil {
						log.Printf("[MerchantUpdateRole] AssignRoleTemplate failed: %v", err)
						c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "更新成员角色失败，请稍后再试"})
						return
					}
					break
				}
			}
		}
	}

	result := db.Model(&models.MerchantMember{}).
		Where("tenant_id = ? AND merchant_id = ? AND user_id = ?", anchor, merchantID, userID).
		Update("role", input.Role)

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
		"merchant_id": merchantID,
		"user_id":     userID,
		"new_role":    input.Role,
	}
	// #2815 D4：pending 账号的角色分配顺延（形状与成员创建端点一致）。
	if len(deferredRoles) > 0 {
		respData["deferred_roles"] = deferredRoles
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": respData,
	})
}

// RemoveMember DELETE /admin/merchants/:id/members/:uid - Remove member from merchant
func (h *MerchantMemberHandler) RemoveMember(c *gin.Context) {
	merchantID := c.Param("id")
	userID := c.Param("uid")
	db := database.GetDB().WithContext(c.Request.Context())
	tenantID := middleware.GetTenantID(c.Request.Context())

	// #2250（返工）：成员行与 IAM 解绑统一锚定商户 org（与 AddMember/门控同口径）
	merchant, ok := loadMerchantForAccess(db, tenantID, merchantID, c)
	if !ok {
		return
	}
	anchor := merchant.OrgID
	if anchor == "" {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "merchant org anchor is missing"})
		return
	}

	// Last-admin protection (#1718): a merchant must keep at least one
	// responsible person (merchant_admin). Refuse removal when the target is a
	// merchant_admin and it is the last one — server-side authority, the
	// frontend disable is only UX.
	var target models.MerchantMember
	if err := db.Where("tenant_id = ? AND merchant_id = ? AND user_id = ?", anchor, merchantID, userID).
		First(&target).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "Member not found"})
		return
	}
	// #2546：所有人（OWNER）不能移除，只能转让所有权 —— 排在既有「最后负责人」
	// 兜底之前，且不调 IAM（IAM 侧同样会 403）。
	// #2546 D1b/D14：owner 比较统一在本地 users.id 空间（历史 admin_uid 可能是 IAM id）。
	ownerUID, _, ownerErr := merchantOwnerLocalUID(c.Request.Context(), db, merchant)
	if ownerErr != nil {
		// #2592：诊断只进日志，5xx 文案必须是固定字面量。
		log.Printf("[MerchantMemberRemove] owner resolution failed merchant=%s user=%s: %v", merchant.ID, userID, ownerErr)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "读取商户所有人信息失败，请稍后重试"})
		return
	}
	if ownerUID != "" && userID == ownerUID {
		c.JSON(http.StatusForbidden, gin.H{"code": 40303, "message": "所有人不能移除，只能转让所有权"})
		return
	}
	if target.Role == "merchant_admin" {
		var adminCount int64
		db.Model(&models.MerchantMember{}).
			Where("tenant_id = ? AND merchant_id = ? AND role = ?", anchor, merchantID, "merchant_admin").
			Count(&adminCount)
		if adminCount <= 1 {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40009, "message": "不能删除最后一个负责人"})
			return
		}
	}

	// #3623：商户开除统一走 dismissMerchantMember（级联全部网点 org + 技师回收 +
	// 保留 users 为顾客 + OFFBOARD_MEMBER 审计），与单身份转出审批同源。
	ctx := c.Request.Context()
	idb := db.WithContext(database.IdentityCtx(ctx))
	identities, _ := loadMerchantMemberIdentities(idb, anchor, merchant.ID, "", userID)
	operatorID := middleware.GetUserID(ctx)
	memberToken := services.ExtractUserToken(c)
	iamSub := resolveIAMSub(idb, userID)
	if _, err := dismissMerchantMember(ctx, db, merchant, userID, dismissMerchantMemberOptions{
		Source:         transferSourceMerchantRemove,
		OperatorID:     operatorID,
		IAMSub:         iamSub,
		Token:          memberToken,
		Identities:     identities,
		IdentityResult: transferIdentityResult(identities),
	}); err != nil {
		if errors.Is(err, errDismissRevokeFailed) {
			log.Printf("[MerchantMemberRemove] revoke technician capability failed merchant=%s user=%s: %v",
				merchant.ID, userID, err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "解除维修师能力失败，请稍后重试"})
			return
		}
		if errors.Is(err, errDismissUnbindFailed) {
			log.Printf("[MerchantMemberRemove] IAM unbind failed merchant=%s user=%s: %v", merchant.ID, userID, err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "解除成员失败，请稍后再试"})
			return
		}
		log.Printf("[MerchantMemberRemove] dismiss failed merchant=%s user=%s: %v", merchant.ID, userID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "解除成员失败，请稍后重试"})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code":    20000,
		"message": "Member removed successfully",
	})
}

// nilUUID2546 is the all-zero UUID Postgres/GORM uses for "no user".
const nilUUID2546 = "00000000-0000-0000-0000-000000000000"

// merchantOwnerUID returns the merchant's single OWNER pointer as stored in
// merchants.admin_uid (#2546 D1). An empty or all-zero UUID means the merchant
// is not anchored locally (see #2553 for stored-data reconciliation), and
// callers must not guess an owner.
//
// The returned value is in the *stored* ID space; use merchantOwnerLocalUID for
// anything that compares against local users.id (D1b/D14).
func merchantOwnerUID(merchant models.Merchant) string {
	uid := strings.TrimSpace(merchant.AdminUID)
	if uid == "" || uid == nilUUID2546 {
		return ""
	}
	return uid
}

// merchantOwnerLocalUID normalizes merchants.admin_uid into the local users.id
// space (#2546 D1b/D14).
//
// Stored rows have two historical shapes: the local users.id (written by
// CreateMerchant and by ownership transfers) and the IAM user id (old rows
// written before #2250 anchored writes). Read paths must accept both:
//   - admin_uid matches users.id       -> use it directly
//   - admin_uid matches users.iam_sub  -> resolve to that row's local id
//
// Returns (localUID, anchorPresent). localUID is "" when the pointer holds a
// value but does not resolve; anchorPresent reports whether admin_uid holds a
// value at all, so callers can distinguish "未锚定所有人" (no pointer) from
// "成员记录缺失" (pointer present but unresolvable → contact the platform).
// Stored-data convergence stays in #2553 (read-only ops checklist).
func merchantOwnerLocalUID(ctx context.Context, db *gorm.DB, merchant models.Merchant) (string, bool, error) {
	stored := merchantOwnerUID(merchant)
	if stored == "" {
		return "", false, nil
	}
	idb := db.WithContext(database.IdentityCtx(ctx))
	// Find (not First) keeps a "no such row" from being logged as an error: both
	// shapes are expected during the #2553 convergence window.
	var byID []models.User
	if err := idb.Select("id").Where("id = ?", stored).Limit(1).Find(&byID).Error; err != nil {
		return "", true, fmt.Errorf("查询 users.id=%s: %w", stored, err)
	}
	if len(byID) == 1 && byID[0].ID != "" {
		return byID[0].ID, true, nil
	}
	var bySub []models.User
	if err := idb.Select("id").Where("iam_sub = ?", stored).Limit(1).Find(&bySub).Error; err != nil {
		return "", true, fmt.Errorf("查询 users.iam_sub=%s: %w", stored, err)
	}
	if len(bySub) == 1 && bySub[0].ID != "" {
		return bySub[0].ID, true, nil
	}
	return "", true, nil
}

// viewerLocalUserID resolves the logged-in account's local users.id (#2546
// D14). Both the ownership pointer and the viewer gate must live in the same
// ID space, otherwise a real OWNER can never match. iam_sub is globally unique,
// so the lookup runs without tenant scoping (a platform admin's cached row may
// live under the platform tenant while the request is scoped to a merchant).
func viewerLocalUserID(c *gin.Context, db *gorm.DB) (string, error) {
	ctx := c.Request.Context()
	return middleware.LocalUserID(ctx, db.WithContext(database.IdentityCtx(ctx)))
}

// merchantMemberIAMRole maps a tuneloop business role to the IAM relation role
// used when binding a merchant member.
//
// merchant_admin binds ADMIN: IAM allows at most one OWNER per organization and
// ownership only moves through transfer-ownership (#2546 D2). toIAMRole keeps its
// merchant_admin -> OWNER mapping for the creation/activation paths (#2540).
func merchantMemberIAMRole(businessRole string) string {
	if businessRole == "merchant_admin" {
		return "ADMIN"
	}
	return toIAMRole(businessRole)
}

// isOwnerRoleRequest reports whether the caller explicitly asked for OWNER,
// either with the IAM role code or the business code (case-insensitive).
func isOwnerRoleRequest(role string) bool {
	return strings.EqualFold(strings.TrimSpace(role), "owner")
}

// ownershipTransferError carries the HTTP status/code/message a caller must
// return for a rejected ownership transfer.
type ownershipTransferError struct {
	Status  int
	Code    int
	Message string
}

func (e *ownershipTransferError) Error() string { return e.Message }

// mapTransferOwnershipIAMError maps beaconiam's transfer-ownership status codes
// to tuneloop's contract (#2546 D5). IAM failures are never downgraded to 200.
//
// A 404 is split by response envelope (#2706): a *business* 404 (beaconiam
// answers `{"error":"<reason>"}`) stays 404/40400 so "target is not a member"
// keeps its actionable meaning, while a *transport-level* 404 (the upstream build
// does not deploy the route) is a persistent configuration problem →
// 500/50015 with the canonical message, never "the user does not exist".
func mapTransferOwnershipIAMError(iamErr *services.IAMTransferOwnershipError) (int, int, string) {
	switch iamErr.StatusCode {
	case http.StatusForbidden:
		return http.StatusForbidden, 40303, "仅当前所有人可转让所有权：" + iamErr.Message
	case http.StatusNotFound:
		if iamErr.IsEndpointMissing() {
			return http.StatusInternalServerError, 50015, iamConfigErrorMessage
		}
		return http.StatusNotFound, 40400, "转让所有权失败（IAM）：" + iamErr.Message
	case http.StatusConflict:
		return http.StatusConflict, 40900, "该商户当前没有所有人，请走修复流程：" + iamErr.Message
	case http.StatusBadRequest:
		return http.StatusBadRequest, 40002, "转让所有权失败（IAM）：" + iamErr.Message
	default:
		return http.StatusBadGateway, 50200, "转让所有权失败（IAM）：" + iamErr.Message
	}
}

// transferMerchantOwnership performs the only allowed ownership change: move the
// single OWNER to another active member of the same merchant.
//
// Order (#2546 D1/D5): local preflight (target must be an active member, not the
// current owner, and must have an IAM account) -> IAM transfer-ownership -> local
// pointer move (merchants.admin_uid + admin_pending=false) and business role
// promotion. IAM is the authority, so a failed transfer leaves the local pointer
// untouched and is surfaced to the caller verbatim.
//
// Returns the previous owner's local user id ("" when the merchant was not
// anchored locally).
func transferMerchantOwnership(c *gin.Context, db *gorm.DB, merchant models.Merchant, targetUserID string) (string, error) {
	// #2546 D1b/D14：previous owner 归一化到本地 users.id —— 与目标（members.user_id）
	// 以及 viewer 门控使用同一 ID 空间；历史行把 admin_uid 存成 IAM id 也能正确判重。
	previousOwnerID, _, ownerErr := merchantOwnerLocalUID(c.Request.Context(), db, merchant)
	if ownerErr != nil {
		// #2592：诊断只进日志，5xx 文案必须是固定字面量。
		log.Printf("[MerchantTransferOwnership] owner resolution failed merchant=%s target_user=%s: %v", merchant.ID, targetUserID, ownerErr)
		return "", &ownershipTransferError{
			Status:  http.StatusInternalServerError,
			Code:    50000,
			Message: "读取商户所有人信息失败，请稍后重试",
		}
	}

	if targetUserID == "" || targetUserID == nilUUID2546 {
		return previousOwnerID, &ownershipTransferError{
			Status:  http.StatusBadRequest,
			Code:    40002,
			Message: "所有人不能清空，只能转让所有权",
		}
	}
	if merchant.OrgID == "" {
		return previousOwnerID, &ownershipTransferError{
			Status:  http.StatusInternalServerError,
			Code:    50000,
			Message: "商户 org 缺失",
		}
	}
	if previousOwnerID != "" && targetUserID == previousOwnerID {
		return previousOwnerID, &ownershipTransferError{
			Status:  http.StatusBadRequest,
			Code:    40002,
			Message: "目标用户已是本商户所有人",
		}
	}

	// Target must be an active member of THIS merchant (no cross-merchant or
	// platform-user leakage: non-members get the same 404).
	var target models.MerchantMember
	err := db.Where("tenant_id = ? AND merchant_id = ? AND user_id = ? AND (status = ? OR status = ? OR status IS NULL)",
		merchant.OrgID, merchant.ID, targetUserID, "active", "").
		First(&target).Error
	if err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			return previousOwnerID, &ownershipTransferError{
				Status:  http.StatusNotFound,
				Code:    40400,
				Message: "目标用户不是本商户的成员",
			}
		}
		log.Printf("[MerchantTransferOwnership] target member lookup failed merchant=%s target_user=%s: %v", merchant.ID, targetUserID, err)
		return previousOwnerID, &ownershipTransferError{
			Status:  http.StatusInternalServerError,
			Code:    50000,
			Message: "查询目标成员失败，请稍后重试",
		}
	}

	// #3255 D3：`owner ⇒ admin` 不变量。OWNER 在 IAM 权限位上包含 ADMIN，
	// 因此被提升为 OWNER 的目标必须**已经**是商户管理员；否则拒绝且不调 IAM
	// （0 次 IAM 调用、本地 admin_uid 不变），避免把 merchant_staff 直接升格为 OWNER。
	if !merchantMemberIsAdmin(target) {
		return previousOwnerID, &ownershipTransferError{
			Status:  http.StatusBadRequest,
			Code:    40002,
			Message: merchantTransferTargetNotAdminMessage,
		}
	}

	var targetUser models.User
	if err := db.Where("id = ?", targetUserID).First(&targetUser).Error; err != nil || targetUser.IAMSub == "" {
		return previousOwnerID, &ownershipTransferError{
			Status:  http.StatusBadRequest,
			Code:    40002,
			Message: "目标用户缺少 IAM 账号，无法转让所有权",
		}
	}

	iamClient := services.NewIAMClient()
	userToken := services.ExtractUserToken(c)
	if err := iamClient.TransferOwnershipWithToken(userToken, merchant.OrgID, targetUser.IAMSub); err != nil {
		var iamErr *services.IAMTransferOwnershipError
		if errors.As(err, &iamErr) {
			// #2706 D5: a missing upstream route is diagnosed in the log only; the
			// response keeps the canonical persistent-config triple below.
			if iamErr.IsEndpointMissing() {
				log.Printf("[MerchantTransferOwnership] upstream IAM endpoint missing merchant=%s org=%s status=%d message=%s",
					merchant.ID, merchant.OrgID, iamErr.StatusCode, iamErr.Message)
			}
			status, code, message := mapTransferOwnershipIAMError(iamErr)
			return previousOwnerID, &ownershipTransferError{Status: status, Code: code, Message: message}
		}
		log.Printf("[MerchantTransferOwnership] IAM transfer failed for merchant %s org %s: %v", merchant.ID, merchant.OrgID, err)
		return previousOwnerID, &ownershipTransferError{
			Status:  http.StatusBadGateway,
			Code:    50200,
			Message: "转让所有权失败（IAM），请稍后重试",
		}
	}

	// IAM committed the transfer: mirror it locally in ONE transaction (#2546 D16).
	// admin_uid and the target's business role must both land, otherwise roll back
	// and surface 500/50000. A log-only half-sync would leave the local pointer on a
	// member row that is not merchant_admin (owner card would read "未锚定所有人").
	syncErr := db.Transaction(func(tx *gorm.DB) error {
		sync := tx.Model(&models.Merchant{}).
			Where("id = ? AND tenant_id = ?", merchant.ID, merchant.TenantID).
			Updates(map[string]interface{}{"admin_uid": targetUserID, "admin_pending": false})
		if sync.Error != nil {
			return fmt.Errorf("商户所有人指针更新失败: %w", sync.Error)
		}
		if sync.RowsAffected != 1 {
			return fmt.Errorf("商户所有人指针未更新（rows=%d）", sync.RowsAffected)
		}
		// Business role stays merchant_admin for both OWNER and ADMIN (#2546 D1); the
		// target may have been a direct staff member, so promote its row explicitly.
		promote := tx.Model(&models.MerchantMember{}).
			Where("tenant_id = ? AND merchant_id = ? AND user_id = ?", merchant.OrgID, merchant.ID, targetUserID).
			Update("role", "merchant_admin")
		if promote.Error != nil {
			return fmt.Errorf("目标成员业务角色提升失败: %w", promote.Error)
		}
		if promote.RowsAffected != 1 {
			return fmt.Errorf("目标成员业务角色未提升（rows=%d）", promote.RowsAffected)
		}
		return nil
	})
	if syncErr != nil {
		log.Printf("[MerchantTransferOwnership] ERROR: IAM transferred merchant %s org %s (previous owner %s -> target user %s) but the local transaction rolled back: %v",
			merchant.ID, merchant.OrgID, previousOwnerID, targetUserID, syncErr)
		return previousOwnerID, &ownershipTransferError{
			Status:  http.StatusInternalServerError,
			Code:    50000,
			Message: "IAM 已转让，但本地同步失败，请联系平台人工核对",
		}
	}

	return previousOwnerID, nil
}

// TransferOwnership POST /merchants/:id/transfer-ownership - transfer the single
// merchant OWNER to another active member (#2546).
func (h *MerchantMemberHandler) TransferOwnership(c *gin.Context) {
	merchantID := c.Param("id")
	db := database.GetDB().WithContext(c.Request.Context())
	tenantID := middleware.GetTenantID(c.Request.Context())

	var input struct {
		UserID string `json:"user_id"`
	}
	if err := c.ShouldBindJSON(&input); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	targetUserID := strings.TrimSpace(input.UserID)
	if targetUserID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "user_id 不能为空"})
		return
	}
	if _, err := uuid.Parse(targetUserID); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "user_id 必须是合法的 UUID"})
		return
	}

	merchant, ok := loadMerchantForAccess(db, tenantID, merchantID, c)
	if !ok {
		return
	}

	previousOwnerID, err := transferMerchantOwnership(c, db, merchant, targetUserID)
	if err != nil {
		var transferErr *ownershipTransferError
		if errors.As(err, &transferErr) {
			c.JSON(transferErr.Status, gin.H{"code": transferErr.Code, "message": transferErr.Message})
			return
		}
		// #2592：非类型化转让错误（防御分支）同样只回固定文案。
		log.Printf("[MerchantTransferOwnership] transfer failed merchant=%s target_user=%s: %v", merchantID, targetUserID, err)
		c.JSON(http.StatusBadGateway, gin.H{"code": 50200, "message": "转让所有权失败（IAM），请稍后重试"})
		return
	}

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{
			"merchant_id":       merchantID,
			"previous_owner_id": previousOwnerID,
			"new_owner_id":      targetUserID,
		},
	})
}

// merchantMemberScopeAllowed reports whether a local user row may be attached
// to this merchant without an invitation.
//
// #3136: merchant-direct members are cached locally with their write anchor set
// to the merchant org (`TenantID: merchantAnchor`, #2274), while the gate used
// to compare against the JWT tenant only (`users.tenant_id != tenantID`). For a
// fresh merchant whose `org_id != tenant_id` that made the account created by
// the *same request* look like it belonged to another merchant → guaranteed 409.
//
// The trusted anchor set is {JWT tenant, merchants.tenant_id, merchants.org_id}
// (Decision Lock D2). A user anchored to any *other* org/tenant is still
// rejected (40911 + need_invite), and zero/empty anchors keep the previous
// blocking semantics.
func merchantMemberScopeAllowed(u models.User, merchant models.Merchant, tenantID string) bool {
	anchors := []string{tenantID, merchant.TenantID, merchant.OrgID}
	for _, anchor := range anchors {
		if anchor == "" {
			continue
		}
		if u.TenantID == anchor {
			return true
		}
	}
	return false
}

// merchantResumeScopeAllowed reports whether an existing local row may be
// silently resumed (cache refreshed + membership created) when the requested
// login name already exists in IAM.
//
// #3136 R1 audit Bug 1: the direct-bind anchor set above deliberately includes
// the JWT tenant, because the operator's own tenant proves the account is not
// foreign. That is NOT enough for a silent resume: the namespace tenant is
// shared by every org in it, and the local cache row of a site member is
// anchored to the namespace tenant (`site_member_common.go`), so a same-name /
// different-email account of *another* org would be attached to this merchant
// under the requested role (possibly `merchant_admin`) with the requested
// email silently dropped — the behaviour #2025/#2028 forbid ("admins must not
// graft accounts from the conflict list; one person, one account").
//
// Only rows anchored to THIS merchant's org (the account created by the same
// request, or a member still pending completion) may be resumed; everything
// else keeps the 409/40901 conflict response.
func merchantResumeScopeAllowed(u models.User, merchant models.Merchant) bool {
	if merchant.OrgID == "" {
		return false
	}
	return u.TenantID == merchant.OrgID || u.OrgID == merchant.OrgID
}

// hasMerchantAccess checks the merchant belongs to the requesting tenant.
func hasMerchantAccess(db *gorm.DB, tenantID, merchantID string, c *gin.Context) bool {
	var count int64
	idb := db.WithContext(database.IdentityCtx(c.Request.Context()))
	// #2250：商户归属以 org 为准（tenant_id 可能为多商户共享值）
	result := idb.Model(&models.Merchant{}).
		Where("id = ? AND (tenant_id = ? OR org_id = ?)", merchantID, tenantID, tenantID).
		Count(&count)

	// #2274：平台管理员（命名空间主组织）按 id 放行；IAM 不可用时不放权
	if (result.Error != nil || count == 0) && isPlatformOrg2247(services.NewIAMClient(), middleware.GetOrgID(c.Request.Context())) {
		result = idb.Model(&models.Merchant{}).Where("id = ?", merchantID).Count(&count)
	}

	if result.Error != nil || count == 0 {
		c.JSON(http.StatusNotFound, gin.H{
			"code":    40400,
			"message": "Merchant not found",
		})
		return false
	}
	return true
}

// loadMerchantForAccess performs the same org-or-tenant access check as
// hasMerchantAccess and returns the merchant row so callers can use the
// merchant org as the single anchor (#2250). Writes the 403 response itself.
func loadMerchantForAccess(db *gorm.DB, tenantID, merchantID string, c *gin.Context) (models.Merchant, bool) {
	var merchant models.Merchant
	idb := db.WithContext(database.IdentityCtx(c.Request.Context()))
	err := idb.Where("id = ? AND (tenant_id = ? OR org_id = ?)", merchantID, tenantID, tenantID).
		First(&merchant).Error
	// #2274：平台管理员按 id 放行；IAM 不可用时不放权
	if err != nil && isPlatformOrg2247(services.NewIAMClient(), middleware.GetOrgID(c.Request.Context())) {
		err = idb.Where("id = ?", merchantID).First(&merchant).Error
	}
	if err != nil {
		// #2276：不同租户 → 404（不泄漏）；同一 shared tenant 的其他商户 org → 403（#2274 契约）
		var target models.Merchant
		if idb.Where("id = ?", merchantID).First(&target).Error == nil {
			var sameTenantMerchant int64
			idb.Model(&models.Merchant{}).
				Where("tenant_id = ? AND org_id = ?", target.TenantID, tenantID).
				Count(&sameTenantMerchant)
			if target.TenantID == tenantID || sameTenantMerchant > 0 {
				c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "access denied"})
				return models.Merchant{}, false
			}
		}
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "merchant not found"})
		return models.Merchant{}, false
	}
	return merchant, true
}
