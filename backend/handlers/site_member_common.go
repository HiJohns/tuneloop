package handlers

// #1938: 站点 / 中转网点共享的成员添加核心。
// 自 SiteMemberHandler.AddMember 提取，保持既有行为不变，供中转中心复用。
// 契约：user_id(+role) | user_ids:[{user_id,role}] |
//       new_users:[{username,name,email,phone,role,password,auto_generate,force_password_change}] + skip_activation。

import (
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net/http"
	"os"
	"strings"

	"tuneloop-backend/middleware"
	"tuneloop-backend/models"
	"tuneloop-backend/services"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

// errAlreadyRegistered is returned when adding a member whose phone/email
// already belongs to an account. #2025 D2 / #2028 Step 2（一人一号）：不允许
// 管理员把该身份挂接到既有账户（防误绑），改由本人登录后自助加入。
const errAlreadyRegistered = "该手机号/邮箱已在本平台注册，不能由管理员直接添加；请让本人登录后自助加入（作为员工加入 / 注册为顾客）"

type addMemberUser struct {
	Username string `json:"username"`
	Name     string `json:"name"`
	Email    string `json:"email"`
	Phone    string `json:"phone"`
	Role     string `json:"role"`
	// #2366 D1/D6：密码模式（缺省 = 邀请 / 旧 skip_activation 行为）。
	// password 与 auto_generate 互斥；force_password_change 缺省 false（保持旧行为）。
	Password            string `json:"password"`
	AutoGenerate        bool   `json:"auto_generate"`
	ForcePasswordChange bool   `json:"force_password_change"`
}

type addMemberInput struct {
	UserID         string                   `json:"user_id"`
	Role           string                   `json:"role"`
	UserIDs        []map[string]interface{} `json:"user_ids"`
	SkipActivation bool                     `json:"skip_activation"`
	NewUsers       []addMemberUser          `json:"new_users"`
}

type addMemberResult struct {
	DirectlyAdded    []gin.H
	BindErrors       []gin.H
	InitialPasswords []gin.H
	RoleErrors       []gin.H
	// #2788 D2：IAM bind 被排队（账号仍 pending）的用户 → 角色模板分配顺延，
	// 不计入 RoleErrors（账号状态导致，不是配置失败）。
	DeferredRoles []gin.H
}

type addMemberFail struct {
	Status int
	Body   gin.H
}

// deferredRoleEntry 组装「角色分配顺延」条目（#2815 D2）。
// 形状与成员创建端点（#2788）及单用户创建（#2800）逐字段一致：
// user_id 为本地 users.id，reason 恒为 pending_activation。
func deferredRoleEntry(userID, templateCode string) gin.H {
	return gin.H{
		"user_id":       userID,
		"template_code": templateCode,
		"reason":        "pending_activation",
	}
}

// alreadyMemberNotice 返回「已是成员」的中文提示（#3152）。
// 普通网点与中转网点共用本 core，文案按站点类型区分；该文案是响应契约的一部分
// （docs/spec/api/api.md §「成员创建失败语义与网点跨租户闸门」），不得随端点漂移。
func alreadyMemberNotice(site models.Site) string {
	if site.Type == "transit" {
		return "该用户已是本中转网点成员，无需重复添加"
	}
	return "该用户已是本网点成员，无需重复添加"
}

// pendingActivationGuard 判定 IAM 主体是否仍是 pending（未激活）账号（#2815 D2/D2'）。
//
// 返回 true = IAM 明确 status=pending：调用方必须**顺延**角色写入（不发 assign、
// 不发 update-role），改为回 deferredRoleEntry。
// 返回 false = 非 pending，**或无法判定**（IAM 查询失败 / 空主体）：调用方沿用既有
// 写路径。无法判定时打一条 WARN —— 既不能把「未知」当 pending（会静默漏同步），
// 也不能把「未知」当失败（会新增假告警）。
func pendingActivationGuard(iamClient *services.IAMClient, iamSub string) bool {
	if iamClient == nil || iamSub == "" {
		return false
	}
	pending, err := iamClient.IsUserPending(iamSub)
	if err != nil {
		log.Printf("[pendingActivationGuard] WARN pending check unavailable iam_sub=%s: %v", iamSub, err)
		return false
	}
	return pending
}

// newUserCreateReq 归一化 new_users 条目并构造 IAM 创建请求（#2366 D1/D6）。
// 网点成员（addMembersCore）与商户直属成员（merchant_member.AddMember）共用本函数，
// 避免「手动密码 / 自动生成 / 邀请」规则在两处漂移。
//
// 规则：
//  1. username 空且 email 空 → 400（无可用的登录标识）；
//  2. username 空且 email 非空 → username 显式取 email（旧行为，不再静默回退）；
//  3. password 与 auto_generate 同时出现 → 400（二选一）；
//  4. 手动密码 / 自动生成 / 旧 skip_activation → 直接激活并一次性回显密码；
//  5. 无密码模式 + 有邮箱 → 邀请（IAM 邮件流程，pending 账号）；
//  6. 无密码模式且无邮箱 → 400（邀请无投递通道）。
//
// #2788 D1：邮箱只是**通知通道**，不再改变激活方式 —— `auto_generate` 无论是否
// 填邮箱都走直接激活（与单用户创建 user_staff.go / platform_staff.go 同口径）。
// 旧口径（有邮箱 + 自动生成 → 邀请）与表单承诺「12 位随机密码，创建后仅展示一次」
// 相反，导致管理员拿不到初始密码、无法登录。
//
// 返回值 identifier 为实际登录名，用于 initial_passwords[].identifier 回显。
func newUserCreateReq(c *gin.Context, nu addMemberUser, reason, operatorID string, skipActivation bool) (*services.CreateUserRequest, string, *addMemberFail) {
	username := strings.TrimSpace(nu.Username)
	email := strings.TrimSpace(nu.Email)

	if username == "" {
		if email == "" {
			return nil, "", &addMemberFail{http.StatusBadRequest, gin.H{
				"code":    40001,
				"message": "username is required when email is empty",
			}}
		}
		username = email
	}

	if nu.Password != "" && nu.AutoGenerate {
		return nil, "", &addMemberFail{http.StatusBadRequest, gin.H{
			"code":    40001,
			"message": "password and auto_generate are mutually exclusive",
		}}
	}

	direct := false // true = 直接激活并一次性回显初始密码
	password := ""  // 仅 direct 时使用
	switch {
	case nu.Password != "":
		if err := validatePassword(nu.Password); err != nil {
			return nil, "", &addMemberFail{http.StatusBadRequest, gin.H{
				"code":    40001,
				"message": err.Error(),
			}}
		}
		direct, password = true, nu.Password
	case nu.AutoGenerate:
		// #2788 D1：邮箱不复位激活方式（旧实现要求 email=="" 才 direct）。
		direct, password = true, generatePassword()
	case skipActivation: // 保留旧 skip_activation 语义：服务端生成密码并一次性下发
		direct, password = true, generatePassword()
	case email == "":
		return nil, "", &addMemberFail{http.StatusBadRequest, gin.H{
			"code":    40001,
			"message": "email is required unless password or auto_generate is provided",
		}}
	}

	createReq := &services.CreateUserRequest{
		Username:            username,
		Name:                strings.TrimSpace(nu.Name),
		Email:               email,
		Phone:               strings.TrimSpace(nu.Phone),
		Reason:              reason,
		OperatorID:          operatorID,
		SkipActivation:      direct,
		ForcePasswordChange: nu.ForcePasswordChange,
	}
	if direct {
		createReq.Password = password
		// #2788 D1：邮箱仅作通知通道；空邮箱时不得尝试投递（旧实现恒为 true）。
		createReq.SendNotificationEmail = email != ""
		createReq.NotificationLang = middleware.GetCulture(c)
	} else {
		callbackURL := os.Getenv("EXTERNAL_WEB_URL")
		if callbackURL == "" {
			callbackURL = fmt.Sprintf("http://%s", c.Request.Host)
		}
		createReq.CallbackURL = callbackURL
	}
	return createReq, username, nil
}

// statusFromDirect 把「直接激活 / 邀请」映射为本地 users.status（#2788 D3）。
// 本地缓存不得谎报：邀请分支的 IAM 账号是 pending，本地也必须 pending。
func statusFromDirect(skipActivation bool) string {
	if skipActivation {
		return "active"
	}
	return "pending"
}

// addMembersCore 执行成员添加（新建用户 → IAM 绑定 → 角色模板 → 本地缓存）。
// 返回 fail 非 nil 时，调用方直接 `c.JSON(fail.Status, fail.Body)`。
func addMembersCore(c *gin.Context, db *gorm.DB, site models.Site, tenantID, siteID string, input addMemberInput) (addMemberResult, *addMemberFail) {
	res := addMemberResult{}

	// Determine user list to process
	var usersToProcess []map[string]interface{}
	if input.UserID != "" && len(input.UserIDs) == 0 {
		usersToProcess = []map[string]interface{}{{"user_id": input.UserID, "role": input.Role}}
	} else if len(input.UserIDs) > 0 {
		usersToProcess = input.UserIDs
	} else if len(input.NewUsers) == 0 {
		return res, &addMemberFail{http.StatusBadRequest, gin.H{
			"code":    40001,
			"message": "Either user_id (old format), user_ids (new format), or new_users must be provided",
		}}
	}

	iamClient := services.NewIAMClient()
	userToken := services.ExtractUserToken(c)
	operatorID := middleware.GetUserID(c.Request.Context())

	// #2114 P1/P2/P3 门控：网点级角色不得直接添加「非本商户成员」（P2 已注册 / P3 未注册），
	// 需经商户管理员审批（提交邀请申请）。商户管理员 / 系统管理员 / 平台员工不受限。
	callerRole := middleware.GetBusinessRole(c.Request.Context())
	adminLevel := callerRole == middleware.BusinessRoleMerchantAdmin ||
		callerRole == middleware.BusinessRoleSystemAdmin ||
		callerRole == middleware.BusinessRolePlatformStaff ||
		site.Type == "transit" // #1938 中转网点为管理侧维护，不适用 #2114 门控
	needApplyFail := func() *addMemberFail {
		return &addMemberFail{http.StatusForbidden, gin.H{
			"code":    40311,
			"message": "您没有权限邀请该用户，需商户管理员同意，是否提出申请？",
			"data":    gin.H{"need_apply": true},
		}}
	}

	// P3：网点级角色不得直接创建新账户加入网点（须由商户管理员创建/邀请）
	if len(input.NewUsers) > 0 && !adminLevel {
		return res, needApplyFail()
	}

	// Process new_users: create or get users first, then add to processing list
	if len(input.NewUsers) > 0 {
		for _, nu := range input.NewUsers {
			createReq, identifier, fail := newUserCreateReq(c, nu, "网点成员 - "+site.Name, operatorID, input.SkipActivation)
			if fail != nil {
				return res, fail
			}
			if createReq.Password != "" {
				log.Printf("[AddMember] direct activation with generated/initial password for %s", identifier)
			}
			userResult, err := iamClient.CreateOrGetUser(userToken, createReq)
			if err != nil {
				var conflictErr *services.UsernameConflictError
				if errors.As(err, &conflictErr) {
					// #2025 D2 / #2028 Step 2（一人一号）：该手机号/邮箱已有账户。
					// 不允许管理员从冲突清单里挑一个既有用户代为挂接（误绑风险），
					// 也不做静默复用。由本人登录后自助加入（作为员工加入 / 注册为顾客）。
					return res, &addMemberFail{http.StatusConflict, gin.H{
						"code":    40902,
						"message": errAlreadyRegistered,
						"data":    gin.H{"registered": true},
					}}
				}
				log.Printf("[AddMember] Failed to create user %s: %v", createReq.Email, err)
				res.BindErrors = append(res.BindErrors, gin.H{
					"email":      createReq.Email,
					"identifier": identifier,
					"error":      err.Error(),
				})
				continue
			}

			if userResult.Conflict {
				// #2025 D2 / #2028 Step 2：既有账户不得由管理员挂接（一人一号）。
				// 原实现会直接用冲突用户 + 绑定本地缓存，属「管理员代挂」，已移除。
				return res, &addMemberFail{http.StatusConflict, gin.H{
					"code":    40902,
					"message": errAlreadyRegistered,
					"data":    gin.H{"registered": true},
				}}
			}

			if createReq.Password != "" {
				// #2366：identifier = 实际登录名；email 保留兼容旧前端。
				res.InitialPasswords = append(res.InitialPasswords, gin.H{
					"identifier": identifier,
					"email":      createReq.Email,
					"password":   createReq.Password,
				})
			}

			localUser := models.User{
				ID:       userResult.UserID,
				IAMSub:   userResult.UserID,
				TenantID: tenantID,
				OrgID:    site.OrgID,
				// #2788 D3：本地缓存必须按请求写真值 —— username 供查重/展示，
				// status 反映 IAM 真值（direct→active / invite→pending），
				// force_password_change 触发首次登录强制改密。
				Username:            createReq.Username,
				Name:                createReq.Name,
				Email:               createReq.Email,
				Phone:               createReq.Phone,
				Role:                "site_member",
				Status:              statusFromDirect(createReq.SkipActivation),
				ForcePasswordChange: createReq.ForcePasswordChange,
			}
			if err := db.Create(&localUser).Error; err != nil {
				log.Printf("[AddMember] Failed to create local user %s: %v", userResult.UserID, err)
			}
			role := nu.Role
			if role == "" {
				role = "site_member"
			}
			usersToProcess = append(usersToProcess, map[string]interface{}{
				"user_id": userResult.UserID,
				"role":    role,
			})
		}
	}

	// #2114 P1 门控辅助：判定「是否本商户成员」以 IAM 关系为权威（计划 §2.2；本地表仅展示缓存）。
	// 祖先链（C→…→B，排除平台根 is_primary）整链只解析一次，避免循环内重复 IAM 调用。
	var ancestorOrgs map[string]bool
	var ancestorErr error
	loadAncestors := func() (map[string]bool, error) {
		if ancestorOrgs == nil && ancestorErr == nil {
			ancestorOrgs, ancestorErr = siteAncestorOrgs(iamClient, site.OrgID)
		}
		return ancestorOrgs, ancestorErr
	}
	p1IsTenantMember := func(userID string) (bool, error) {
		userOrgs, err := iamClient.GetUserOrgIDs(resolveIAMSub(db, userID))
		if err != nil {
			return false, err
		}
		ancestors, err := loadAncestors()
		if err != nil {
			return false, err
		}
		for _, o := range userOrgs {
			if ancestors[o] {
				return true, nil
			}
		}
		return false, nil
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

		// #2849 D4/D7：网点域成员新增不得写入技师（主角色或 roles 集合）。
		// 守卫放在 core 内 → 普通网点（site_member.go AddMember）与中转入入口都覆盖；
		// 中转侧既有 40001 口径由调用方在进入 core 前拦截，不改写其文案/错误码。
		if site.Type != "transit" && services.ContainsTechnicianRole(role, memberEntryRoles(userEntry)) {
			return res, &addMemberFail{http.StatusBadRequest, gin.H{
				"code":    40002,
				"message": services.SiteScopeTechnicianMessage,
			}}
		}

		// #3152（与 #3136 RC4 同口径）：已是本网点成员 = 幂等成功，不是「没有可添加的用户」。
		// 重复提交（表单双击 / 网关重放 / new_users 原样重放）必须 2xx，且不重复插行、
		// 不重复调 IAM 写。判定谓词与唯一约束 (tenant_id, site_id, user_id) 完全一致
		// （migration 026 idx_site_members_unique），不得只看 (site_id, user_id)。
		var existing models.SiteMember
		err := db.Where("tenant_id = ? AND site_id = ? AND user_id = ?", tenantID, siteID, userID).
			First(&existing).Error
		if err == nil {
			res.DirectlyAdded = append(res.DirectlyAdded, gin.H{
				"user_id":        userID,
				"role":           existing.Role, // 既有角色为准：本端点不改角色（PUT 负责）
				"already_member": true,
				"message":        alreadyMemberNotice(site),
			})
			continue
		}
		if !errors.Is(err, gorm.ErrRecordNotFound) {
			log.Printf("[AddMember] member lookup failed site=%s user=%s err=%v", siteID, userID, err)
			return res, &addMemberFail{http.StatusInternalServerError, gin.H{
				"code":    50000,
				"message": "无法校验成员关系，请重试",
			}}
		}

		// #3233 W1：跨商户身份禁止（唯一谓词）。守卫必须在**任何 IAM 调用之前**：
		// 命中即 409 + 40904，且不写 site_members、不调 IAM bind/角色模板。
		// 目标商户 org = 本网点的商户 org（sites.tenant_id = 商户 org）。
		if fail := rejectCrossMerchantAddMember(c, db, merchantOrgOfSite(site, tenantID), userID); fail != nil {
			return res, fail
		}

		// #2114 P1：网点级角色只能直接添加「已是本商户成员」的用户（P2/P3 → 申请）。
		// 判定以 IAM B 关系 active 为权威（计划 §2.2；本地表仅展示缓存）。
		// IAM 校验失败 → 显式 500（不静默吞错、不静默回退本地缓存）。
		if !adminLevel {
			isMember, err := p1IsTenantMember(userID)
			if err != nil {
				log.Printf("[AddMember] IAM membership check failed for user %s: %v", userID, err)
				return res, &addMemberFail{http.StatusInternalServerError, gin.H{
					"code":    50000,
					"message": "无法校验成员关系，请重试",
				}}
			}
			if !isMember {
				return res, needApplyFail()
			}
		}

		normalizedRole := normalizeRole(role)
		iamRole := toIAMRole(normalizedRole)
		templateCode := normalizedRole

		if site.OrgID != "" {
			// #2788 D2：bind 被排队（pending 账号）时 IAM 尚未建关系，
			// 此时分配功能角色模板必然 404，改为顺延并记 WARN。
			// #3175：IAM 主体必须取 users.iam_sub（本地 id 与 IAM id 不同的账号，
			// 直接传本地 id 会 502 user or organization not found）。
			iamUserID := resolveIAMSub(db, userID)
			queued, err := iamClient.BindUserToOrganizationWithTokenDetailed(userToken, iamUserID, site.OrgID, iamRole, operatorID)
			if err != nil {
				log.Printf("[AddMember] IAM BindUser failed for local=%s iam=%s to org %s: %v", userID, iamUserID, site.OrgID, err)
				res.BindErrors = append(res.BindErrors, gin.H{
					"user_id": userID,
					"error":   err.Error(),
				})
				continue
			}
			if queued {
				log.Printf("[AddMember] WARN role assignment deferred: pending activation user=%s org=%s code=%s", userID, site.OrgID, templateCode)
				res.DeferredRoles = append(res.DeferredRoles, deferredRoleEntry(userID, templateCode))
			} else {
				nsID := middleware.GetNamespaceID(c.Request.Context())
				if templates, err := iamClient.ListRoleTemplates(nsID); err == nil {
					for _, t := range templates {
						if t.Code == templateCode {
							if err := iamClient.AssignRoleTemplateToUserWithToken(userToken, userID, site.OrgID, t.Code); err != nil {
								log.Printf("[AddMember] AssignRoleTemplate failed for user %s code %s: %v", userID, templateCode, err)
								res.RoleErrors = append(res.RoleErrors, gin.H{
									"user_id":       userID,
									"template_code": templateCode,
									"error":         err.Error(),
								})
							}
							break
						}
					}
				} else {
					log.Printf("[AddMember] ListRoleTemplates failed: %v", err)
					res.RoleErrors = append(res.RoleErrors, gin.H{
						"error": "failed to list role templates: " + err.Error(),
					})
				}
			}
		}

		member := models.SiteMember{
			TenantID: tenantID,
			SiteID:   siteID,
			UserID:   userID,
			Role:     role,
			Roles:    []string{normalizedRole}, // #2034 多重角色（集）
		}

		result := db.Create(&member)
		if result.Error != nil {
			// #2887: 上游英文原文只进日志；用户侧只给中文可行动文案。
			log.Printf("[AddMember] create site member failed: user=%s err=%v", userID, result.Error)
			return res, &addMemberFail{http.StatusInternalServerError, gin.H{
				"code":    50000,
				"message": "添加成员失败，请稍后重试",
			}}
		}

		res.DirectlyAdded = append(res.DirectlyAdded, gin.H{
			"user_id": userID,
			"role":    role,
		})
	}

	return res, nil
}

// memberEntryRoles 提取 `POST /api/sites/:id/members` 的 user_ids 条目里的角色集合
// （#2849 D7）：请求既可给 `role`（主角色），也可给 `roles`（全集），两种形态都必须参与
// 「网点域禁止技师」判定。兼容 []interface{} 与 []string 两种 JSON 解码结果。
func memberEntryRoles(entry map[string]interface{}) []string {
	raw, ok := entry["roles"]
	if !ok || raw == nil {
		return nil
	}
	switch v := raw.(type) {
	case []string:
		return v
	case []interface{}:
		out := make([]string, 0, len(v))
		for _, item := range v {
			if s, ok := item.(string); ok {
				out = append(out, s)
			}
		}
		return out
	default:
		return nil
	}
}

// mergeSiteMemberRoles 计算改主角色后的角色全集（#2482）。
//
// `site_members.roles` 是身份全集（主角色 + 其它身份，如「员工 + 维修师傅」），
// 而授权门禁（hasSiteRole）以 `roles` 为准。改主角色时若整体替换为单值，会在
// 本地抹掉其它身份，而 IAM 侧旧功能角色模板并不会被移除（无 unassign API），
// 造成「本地拒维修 / IAM 仍授权」的双源不一致。
//
// 语义：去空白 + 去重保序；保留其它角色；旧主角色**原位**替换为 newPrimary；
// 结果必含 newPrimary；newPrimary 为空时原样返回（防御，不制造空主角色）。
func mergeSiteMemberRoles(existing []string, oldPrimary, newPrimary string) []string {
	oldPrimary = strings.TrimSpace(oldPrimary)
	newPrimary = strings.TrimSpace(newPrimary)

	normalized := make([]string, 0, len(existing)+1)
	seen := make(map[string]struct{}, len(existing)+1)
	for _, role := range existing {
		role = strings.TrimSpace(role)
		if role == "" {
			continue
		}
		if _, ok := seen[role]; ok {
			continue
		}
		seen[role] = struct{}{}
		normalized = append(normalized, role)
	}
	if newPrimary == "" {
		return normalized
	}

	replaced := false
	for i, role := range normalized {
		if oldPrimary != "" && role == oldPrimary {
			normalized[i] = newPrimary
			replaced = true
			break
		}
	}
	if replaced {
		// 原位替换后可能产生重复（newPrimary 原本已在集合内）→ 去重保序。
		out := make([]string, 0, len(normalized))
		seen = make(map[string]struct{}, len(normalized))
		for _, role := range normalized {
			if _, ok := seen[role]; ok {
				continue
			}
			seen[role] = struct{}{}
			out = append(out, role)
		}
		return out
	}
	if _, ok := seen[newPrimary]; ok {
		return normalized
	}
	return append(normalized, newPrimary)
}

// siteMemberRolesExpr 把角色集合序列化为 jsonb 表达式（#2475）。
//
// GORM 的 map Update 绕过 `serializer:json`，直接传 Go `[]string` 会被渲染成
// SQL 数组字面量 `('site_member')`，对 jsonb 列报 SQLSTATE 22P02。所有 map
// 写入 site_members.roles 的路径必须复用本 helper（与 site_member.go 的
// UpdateMemberRole 同口径），不得各自拼 SQL。
//
// 语义：去空白 + 去重保序；nil/空集合 → `[]`（roles 列 NOT NULL）。
func siteMemberRolesExpr(roles []string) (clause.Expr, error) {
	normalized := make([]string, 0, len(roles))
	seen := make(map[string]struct{}, len(roles))
	for _, role := range roles {
		role = strings.TrimSpace(role)
		if role == "" {
			continue
		}
		if _, ok := seen[role]; ok {
			continue
		}
		seen[role] = struct{}{}
		normalized = append(normalized, role)
	}
	encoded, err := json.Marshal(normalized)
	if err != nil {
		return clause.Expr{}, fmt.Errorf("encode site_member roles: %w", err)
	}
	return gorm.Expr("?::jsonb", string(encoded)), nil
}
