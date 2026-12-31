package handlers

// #1935: 平台级「中转网点」管理（Platform-direct transit sites）
// — 归属平台顶层组织（创建者上下文的租户），与商户 SiteManagement 租户作用域分离。
// — 成员管理复用 site_members，角色收敛为中转网点管理员/成员两类。
// — 被 TransitRoute 引用的中转网点禁止停用/删除（需先解绑路由）。

import (
	"errors"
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

const transitSiteType = "transit"

// ListAdminTransitSites returns platform-owned transit sites with route usage counts.
// (#1935 audit Bug6: 停用站点不再被过滤，前端状态列可展示「停用」)
func ListAdminTransitSites(c *gin.Context) {
	db := database.GetDB()
	var sites []models.Site
	if err := db.Where("type = ?", transitSiteType).
		Order("created_at DESC").Find(&sites).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to list transit sites"})
		return
	}

	type item struct {
		models.Site
		RouteCount  int64 `json:"route_count"`
		MemberCount int64 `json:"member_count"`
	}
	list := make([]item, 0, len(sites))
	for _, s := range sites {
		var routeCount, memberCount int64
		db.Model(&models.TransitRoute{}).Where("transit_site_id = ?", s.ID).Count(&routeCount)
		db.Model(&models.SiteMember{}).Where("site_id = ?", s.ID).Count(&memberCount)
		list = append(list, item{Site: s, RouteCount: routeCount, MemberCount: memberCount})
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"list": list}})
}

// ListControlledSites returns candidate controlled sites for transit route
// creation (#1936 audit Bug1: no GET /api/sites endpoint existed, leaving the
// frontend route-creation dropdown permanently empty) — sites owned by
// controlled-type merchants, excluding transit-type sites.
func ListControlledSites(c *gin.Context) {
	db := database.GetDB()
	var sites []models.Site
	if err := db.
		Joins("JOIN merchants m ON m.tenant_id = sites.tenant_id AND m.merchant_type = ?", models.MerchantTypeControlled).
		Where("sites.type <> ? AND sites.status = ?", transitSiteType, "active").
		Order("sites.created_at DESC").
		Find(&sites).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to list controlled sites"})
		return
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"list": sites}})
}

// CreateAdminTransitSite creates a platform-direct transit site.
func CreateAdminTransitSite(c *gin.Context) {
	var req struct {
		Name        string `json:"name" binding:"required"`
		Address     string `json:"address" binding:"required"`
		Phone       string `json:"phone" binding:"required"`
		ContactName string `json:"contact_name"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}

	// #2674（D5）：名称归一化唯一入口 = NormalizeSiteName（#2477 D1，本单只调用）。
	// 归一化后为空 → 400/40002，且在**租户校验与任何 IAM 调用之前**返回：纯空白名
	// 若先建组织再落库，会留下一个名字为空白变体的孤儿组织。
	// 旧实现的「空则回落『中转网点』」兜底已删除——它把空白变体静默改写成同一个名字，
	// 但 IAM 判定重名用的是请求串，兜底反而掩盖了「空白变体」输入。
	siteName := NormalizeSiteName(req.Name)
	if siteName == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "中转网点名称不能为空"})
		return
	}

	db := database.GetDB()
	ctx := c.Request.Context()
	tenantID := middleware.GetTenantID(ctx)

	// #2552 B5：平台租户为空时必须在**调用 IAM 之前**拒绝。
	// 旧实现先建组织、随后 `sites.tenant_id`（NOT NULL）落库失败 → 500，
	// 且留下一个没有任何站点引用的孤儿组织。
	if strings.TrimSpace(tenantID) == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "当前上下文缺少租户信息，无法创建中转网点"})
		return
	}

	// #2552 B3/B5：中转网点是平台直属直营分支，必须有自己的一级组织——
	// 在命名空间主组织（`is_primary=true`，恰好 1 个）下建 `type=branch` 子组织（无 OWNER）。
	// 父组织不可解析 / 建组织失败 → 整站创建失败，禁止留下「无 IAM 组织」的站点。
	//
	// #2674（D3）：IAM 组织名与本地 `sites.name` 必须写同一个归一化串（siteName），
	// 否则两侧真值分裂 → 视觉重名。
	orgName := siteName
	iamClient := services.NewIAMClient()
	parentOrgID, err := services.ResolveNamespacePrimaryOrg(iamClient)
	if err != nil {
		// #2597：把「持久配置不变量违反」与「瞬时故障」拆成两条可区分路径。
		// 配置类（0 个 / ≥2 个 / 唯一主组织 id 为空）重试永不成功 → 专用码 50014 +
		// 可行动文案（不含「请稍后再试」）；计数与组织 id 只进日志。
		var cfgErr *services.PrimaryOrgConfigError
		if errors.As(err, &cfgErr) {
			log.Printf("[CreateAdminTransitSite] namespace primary org misconfigured detail=%s count=%d expected=1 org_ids=[%s]: %v",
				cfgErr.Detail, cfgErr.Count, strings.Join(cfgErr.OrgIDs, ","), err)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50014,
				"message": "命名空间主组织配置异常（应为 1 个），请联系平台管理员处理"})
			return
		}
		log.Printf("[CreateAdminTransitSite] resolve namespace primary org transient failure: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "身份服务暂时不可用，请稍后再试"})
		return
	}
	createdOrg, err := iamClient.CreateOrganization(&services.CreateOrganizationRequest{
		Name:             orgName,
		Type:             "branch",
		ParentID:         parentOrgID,
		Address:          req.Address,
		ContactPhone:     req.Phone,
		NotificationLang: middleware.GetCulture(c),
		OperatorID:       middleware.GetUserID(ctx),
		// AdminInfo 保持 nil：中转网点没有 owner，成员由平台管理员显式添加。
		AdminInfo: nil,
	})
	if err != nil {
		// #2552 B4/D5：名冲突映射为 409/40900（旧实现一律 502/50200）。
		if errors.Is(err, services.ErrOrganizationNameConflict) {
			c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "同名组织已存在，请更换名称后重试"})
			return
		}
		log.Printf("[CreateAdminTransitSite] create org failed name=%s: %v", orgName, err)
		// #2598 项 1：上游 4xx（父组织非法 / 权限模板缺失 / 命名空间不存在）是**持久**
		// 配置问题，必须 500/50015 +「联系平台管理员」；只有网络/超时/5xx 才是
		// 502/50200 +「请稍后再试」（旧实现把两者压平成一个码）。
		// 中转建组织是服务端代发起，上游 400/422 只能是我们的请求/配置缺陷
		// （UserActionAsConfig），因此同样归持久配置。
		respondIAMFailure(c, err, iamFailureTexts{
			Transient:          "中转网点组织创建失败，请稍后再试",
			UserActionAsConfig: true,
		})
		return
	}

	// #1935 audit Bug4: contact_name 持久化（此前被静默丢弃）
	site := models.Site{
		ID:          uuid.New().String(),
		TenantID:    tenantID,
		OrgID:       createdOrg.OrgID,
		Name:        siteName,
		Address:     req.Address,
		Phone:       req.Phone,
		ContactName: req.ContactName,
		Type:        transitSiteType,
		Status:      "active",
		CreatedAt:   time.Now(),
		UpdatedAt:   time.Now(),
	}
	if err := db.Create(&site).Error; err != nil {
		// #2552 D5：本地落库失败必须补偿已建的 IAM 组织（best-effort），
		// 不得留下孤儿组织；补偿失败只记录，不改变对外的 500 语义。
		if delErr := iamClient.DeleteOrganization(createdOrg.OrgID); delErr != nil {
			log.Printf("[CreateAdminTransitSite] CRITICAL: orphan org compensation failed site=%s org=%s: %v",
				site.ID, createdOrg.OrgID, delErr)
		} else {
			log.Printf("[CreateAdminTransitSite] compensated orphan org=%s after local create failure", createdOrg.OrgID)
		}
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to create transit site"})
		return
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": site})
}

// UpdateAdminTransitSite edits a transit site (name/address/phone/contact).
//
// #2674：改名走「IAM-first」口径（与 #2457 的 UpdateSite 同构）——IAM
// `organizations.name` 是名称权威源，本地 `sites.name` 只是镜像：
//   - 归一化唯一入口 = NormalizeSiteName（#2477 D1，本单只调用不复制）；
//   - 归一化后为空 / 未绑 IAM 组织 / 平台锚点组织 → 400·40002，全部在 IAM 调用之前拒绝（D4/D5）；
//   - 归一化后与现值相同（仅空白变体）→ 视为未改名，不调 IAM 也不写 name 列（幂等）；
//   - 真正改名 → 先写 IAM，失败按哨兵映射 403/404/409/502 并**不写本地**（D7）；
//     本地写失败且 IAM 已改名 → 500/50000「IAM 已改名，本地同步失败，请重试」。
//
// 站点不存在 → 404/40400（旧实现 `Updates` 未检查 RowsAffected，静默返回 200）。
func UpdateAdminTransitSite(c *gin.Context) {
	id := c.Param("id")
	var req struct {
		Name        *string `json:"name"`
		Address     *string `json:"address"`
		Phone       *string `json:"phone"`
		ContactName *string `json:"contact_name"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	if (req.Address != nil && *req.Address == "") || (req.Phone != nil && *req.Phone == "") {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "address/phone 不可为空"})
		return
	}

	db := database.GetDB()

	// #2674：rawChanged/nameChanged 都以现值为基准判定，因此必须先载入当前行。
	var site models.Site
	if err := db.Where("id = ? AND type = ?", id, transitSiteType).First(&site).Error; err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "transit site not found"})
			return
		}
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to load transit site"})
		return
	}

	updates := map[string]interface{}{"updated_at": time.Now()}
	if req.Name != nil {
		newName := NormalizeSiteName(*req.Name)
		rawChanged := *req.Name != site.Name
		nameChanged := newName != site.Name
		if rawChanged {
			// 改名守卫（D4/D5）：全部在 IAM 调用之前，防止「加空格/全角空白绕过守卫」。
			if newName == "" {
				c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "中转网点名称不能为空"})
				return
			}
			if strings.TrimSpace(site.OrgID) == "" {
				c.JSON(http.StatusBadRequest, gin.H{
					"code":    40002,
					"message": "该中转网点未绑定 IAM 组织，无法改名（禁止本地单边改名）",
				})
				return
			}
			if strings.TrimSpace(site.OrgID) == strings.TrimSpace(site.TenantID) {
				c.JSON(http.StatusBadRequest, gin.H{
					"code":    40002,
					"message": "该中转网点是平台锚点组织，禁止改名",
				})
				return
			}
		}
		if nameChanged {
			iamClient := services.NewIAMClient()
			userToken := services.ExtractUserToken(c)
			var iamErr error
			if userToken == "" {
				// 无调用者令牌（内部调用/测试）：直接使用服务凭据。
				_, iamErr = iamClient.UpdateOrganizationName(site.OrgID, newName)
			} else {
				_, iamErr = iamClient.UpdateOrganizationNameWithToken(userToken, site.OrgID, newName)
				if iamErr != nil && errors.Is(iamErr, services.ErrIAMForbidden) &&
					middleware.GetSysPerm(c.Request.Context())&(1<<middleware.SysPermOrganizationUpdate) != 0 {
					// 与 #2457 D3 同口径：用户令牌被 IAM 拒绝但本地已通过 organization_update 位图
					// → 用服务凭据重试一次（不静默只改本地），并留审计日志。
					log.Printf("[UpdateAdminTransitSite] IAM rename escalated to service credentials user=%s org=%s",
						middleware.GetUserID(c.Request.Context()), site.OrgID)
					_, iamErr = iamClient.UpdateOrganizationName(site.OrgID, newName)
				}
			}
			if iamErr != nil {
				log.Printf("[UpdateAdminTransitSite] IAM organization rename failed org_id=%s: %v", site.OrgID, iamErr)
				// #2707：端点缺失（上游未部署该路由）先于 ErrIAMOrgNotFound 分流。
				if status, code, message, ok := iamEndpointMissingFailure(iamErr); ok {
					c.JSON(status, gin.H{"code": code, "message": message})
					return
				}
				switch {
				case errors.Is(iamErr, services.ErrIAMForbidden):
					c.JSON(http.StatusForbidden, gin.H{"code": 40301, "message": "IAM 拒绝修改组织名（权限不足）"})
				case errors.Is(iamErr, services.ErrIAMOrgNotFound):
					c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "IAM 组织不存在（org_id 失效）"})
				case errors.Is(iamErr, services.ErrIAMOrgNameConflict):
					c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "中转网点名已存在（IAM 组织名冲突）"})
				default:
					c.JSON(http.StatusBadGateway, gin.H{"code": 50000, "message": "IAM 更新组织名失败，请稍后重试"})
				}
				// IAM 失败 → 不写本地（D7），避免制造 sites.name ≠ organizations.name 漂移。
				return
			}
			log.Printf("[UpdateAdminTransitSite] IAM organization renamed org_id=%s name=%q", site.OrgID, newName)
			// 本地写入值恒为归一化名（与 IAM body 同一真值，D3）。
			updates["name"] = newName
		}
	}
	if req.Address != nil {
		updates["address"] = *req.Address
	}
	if req.Phone != nil {
		updates["phone"] = *req.Phone
	}
	if req.ContactName != nil {
		updates["contact_name"] = *req.ContactName
	}
	result := db.Model(&models.Site{}).Where("id = ? AND type = ?", id, transitSiteType).Updates(updates)
	if result.Error != nil {
		if _, renamed := updates["name"]; renamed {
			// IAM 已改名、本地失败：显式告知可重试（重试走同名分支补本地）。
			log.Printf("[UpdateAdminTransitSite] local sync after IAM rename failed site=%s: %v", id, result.Error)
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "IAM 已改名，本地同步失败，请重试"})
			return
		}
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to update transit site"})
		return
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "updated"})
}

// DeleteAdminTransitSite deactivates a transit site — rejected when routes reference it.
func DeleteAdminTransitSite(c *gin.Context) {
	id := c.Param("id")
	db := database.GetDB()

	var routeCount int64
	db.Model(&models.TransitRoute{}).Where("transit_site_id = ?", id).Count(&routeCount)
	if routeCount > 0 {
		c.JSON(http.StatusBadRequest, gin.H{
			"code":    40002,
			"message": "该中转网点仍被路由引用，请先解除相关路由",
		})
		return
	}
	if err := db.Model(&models.Site{}).Where("id = ? AND type = ?", id, transitSiteType).
		Update("status", "inactive").Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to deactivate"})
		return
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "deactivated"})
}

// ListTransitSiteMembers returns site members of a transit site (admin/member roles only).
// #1938: enrich user_name/user_email/created_at（对齐网点 ListMembers，供共享组件渲染）。
func ListTransitSiteMembers(c *gin.Context) {
	siteID := c.Param("id")
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	// #1935 audit Bug6: 仅作用于中转类型站点
	var site models.Site
	if err := db.Where("id = ? AND type = ?", siteID, transitSiteType).First(&site).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "transit site not found"})
		return
	}
	var members []struct {
		UserID       string    `json:"user_id"`
		UserName     string    `json:"user_name"`
		PersonalName string    `gorm:"column:personal_name" json:"-"`
		UserEmail    string    `json:"user_email"`
		Role         string    `json:"role"`
		CreatedAt    time.Time `json:"created_at"`
	}
	// #2165: 服务端分页 + total
	page := parseInt(c.DefaultQuery("page", "1"), 1)
	pageSize := clampPageSize(parseInt(c.DefaultQuery("page_size", "20"), 20), 20, maxPageSize)

	var total int64
	db.Table("site_members").
		Joins("JOIN users ON users.id = site_members.user_id").
		Where("site_members.site_id = ?", siteID).
		Count(&total)

	if err := db.Table("site_members").
		Select("site_members.user_id, users.name as personal_name, users.email as user_email, site_members.role, site_members.created_at").
		Joins("JOIN users ON users.id = site_members.user_id").
		Where("site_members.site_id = ?", siteID).
		Order("site_members.created_at DESC").
		Offset((page - 1) * pageSize).Limit(pageSize).
		Scan(&members).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to list members"})
		return
	}
	// #3302：工作场景展示名经唯一解析器（组织昵称 → 个人姓名）。
	memberIDs := make([]string, 0, len(members))
	for _, m := range members {
		memberIDs = append(memberIDs, m.UserID)
	}
	memberNames := loadTenantDisplayNamesByIDs(ctx, db, site.TenantID, displayAudience(ctx), memberIDs)
	for i := range members {
		members[i].UserName = memberNames[members[i].UserID]
		if members[i].UserName == "" {
			members[i].UserName = members[i].PersonalName
		}
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"list": members, "total": total, "page": page, "page_size": pageSize}})
}

// assignTransitRoleTemplate best-effort assigns the role template that feeds
// JWT roles/sys_perm — audit #1935 Bug A（红线）：IAM 错误不得静默吞没，失败
// 必须透出到响应体（role_errors，与 site_member.go 同构），由调用方随响应返回。
func assignTransitRoleTemplate(c *gin.Context, iamClient *services.IAMClient, userToken, userID, orgID, templateCode string) []gin.H {
	roleErrors := []gin.H{}
	nsID := middleware.GetNamespaceID(c.Request.Context())
	templates, err := iamClient.ListRoleTemplates(nsID)
	if err != nil {
		log.Printf("[TransitSiteMember] ListRoleTemplates failed: %v", err)
		return []gin.H{{"error": "failed to list role templates: " + err.Error()}}
	}
	for _, t := range templates {
		if t.Code == templateCode {
			if err := iamClient.AssignRoleTemplateToUserWithToken(userToken, userID, orgID, t.Code); err != nil {
				log.Printf("[TransitSiteMember] AssignRoleTemplate failed for user %s code %s: %v", userID, templateCode, err)
				roleErrors = append(roleErrors, gin.H{
					"user_id":       userID,
					"template_code": templateCode,
					"error":         err.Error(),
				})
			}
			break
		}
	}
	return roleErrors
}

// AddTransitSiteMember adds member(s) to a transit site.
// #1938: 契约与网点 AddMember 同构（user_id / user_ids / new_users / skip_activation），
// 复用 addMembersCore；保持 #1935 红线（IAM 绑定失败不写本地缓存由 core 保证）。
// 角色收敛为中转网点管理员/员工（site_admin / site_member）。
func AddTransitSiteMember(c *gin.Context) {
	siteID := c.Param("id")
	db := database.GetDB()
	var site models.Site
	if err := db.Where("id = ? AND type = ?", siteID, transitSiteType).First(&site).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "transit site not found"})
		return
	}

	var input addMemberInput
	if err := c.ShouldBindJSON(&input); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
	// 角色收敛：中转仅两类
	if input.Role != "" && input.Role != "site_admin" && input.Role != "site_member" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "role 仅支持 site_admin|site_member"})
		return
	}
	for _, u := range input.NewUsers {
		if u.Role != "" && u.Role != "site_admin" && u.Role != "site_member" {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "role 仅支持 site_admin|site_member"})
			return
		}
	}
	for _, u := range input.UserIDs {
		if r, ok := u["role"].(string); ok && r != "" && r != "site_admin" && r != "site_member" {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "role 仅支持 site_admin|site_member"})
			return
		}
	}

	// #2552 D1（#2547 D2）：addMembersCore 的第 4 参数只作**本地租户作用域**
	// （写 `site_members.tenant_id` / `users.tenant_id`，并作幂等判定的 tenant 条件）；
	// IAM 绑定/角色/解绑目标由 core 固定取 `site.OrgID`，与本地租户列无关。
	//
	// 此处若传 `site.OrgID`（中转网点的分支组织 ID），会把组织 ID 写进租户列：
	// ① 本地租户作用域分裂（按 tenant 过滤的路径读不到这些行）；
	// ② 幂等判定按 org 计数，而唯一键 `(tenant_id, site_id, user_id)` 含 tenant →
	//    同一用户可被重复插入第二条成员行。
	res, fail := addMembersCore(c, db, site, site.TenantID, siteID, input)
	if fail != nil {
		c.JSON(fail.Status, fail.Body)
		return
	}
	// #3139（与 #3136 D3 同口径）：全部失败不得伪装成成功；中转成功码仍是 200/20000，
	// 失败统一 502/50000 + 中文（上游原文只进日志）。
	if len(res.DirectlyAdded) == 0 {
		if len(res.BindErrors) > 0 {
			log.Printf("[TransitSiteAddMember] all bind failed site=%s errors=%d", siteID, len(res.BindErrors))
			c.JSON(http.StatusBadGateway, gin.H{
				"code":    50000,
				"message": "添加成员失败：身份服务暂时不可用，请稍后重试",
			})
			return
		}
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "该用户已是本中转网点成员或无可添加用户"})
		return
	}

	data := gin.H{"site_id": siteID, "directly_added": res.DirectlyAdded}
	if len(res.BindErrors) > 0 {
		data["bind_errors"] = res.BindErrors
	}
	if len(res.InitialPasswords) > 0 {
		data["initial_passwords"] = res.InitialPasswords
	}
	if len(res.RoleErrors) > 0 {
		data["role_errors"] = res.RoleErrors
	}
	// #2788 D4：与 sites 端点对称透出 pending 账号的顺延角色分配。
	if len(res.DeferredRoles) > 0 {
		data["deferred_roles"] = res.DeferredRoles
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": data})
}

// UpdateTransitSiteMemberRole changes a member's role (#1935 audit Bug5:
// 计划「增删改查」缺「改」) — IAM role update first, then the local cache row.
func UpdateTransitSiteMemberRole(c *gin.Context) {
	siteID := c.Param("id")
	userID := c.Param("user_id")
	var req struct {
		Role string `json:"role" binding:"required,oneof=site_admin site_member"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}

	db := database.GetDB()
	var site models.Site
	if err := db.Where("id = ? AND type = ?", siteID, transitSiteType).First(&site).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "transit site not found"})
		return
	}
	var member models.SiteMember
	if err := db.Where("user_id = ? AND site_id = ?", userID, siteID).First(&member).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "member not found"})
		return
	}

	var roleErrors []gin.H
	var deferredRoles []gin.H
	if site.OrgID != "" && member.UserID != "" {
		iamClient := services.NewIAMClient()
		userToken := services.ExtractUserToken(c)
		// #2815 D5/D6：IAM 主体取 users.iam_sub（与 RemoveTransitSiteMember 同口径）。
		// 此前把本地 users.id 当 IAM 主体传，自注册成员改角色会被 IAM 判 404。
		iamSub := resolveIAMSub(db, member.UserID)
		if pendingActivationGuard(iamClient, iamSub) {
			// #2815 D5：pending 成员无 active 关系 → 顺延，不写 IAM、不产生 role_errors。
			log.Printf("[TransitSiteAdmin] WARN role assignment deferred: pending activation user=%s org=%s code=%s", iamSub, site.OrgID, req.Role)
			deferredRoles = append(deferredRoles, deferredRoleEntry(member.UserID, req.Role))
		} else {
			if err := iamClient.UpdateUserRoleInOrgWithToken(userToken, site.OrgID, iamSub, toIAMRole(req.Role)); err != nil {
				log.Printf("[TransitSiteAdmin] IAM role update failed: %v", err)
				c.JSON(http.StatusBadGateway, gin.H{"code": 50000, "message": "角色更新失败，请稍后再试"})
				return
			}
			roleErrors = assignTransitRoleTemplate(c, iamClient, userToken, iamSub, site.OrgID, req.Role)
		}
	}

	if err := db.Model(&member).Update("role", req.Role).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to update member role"})
		return
	}
	member.Role = req.Role
	resp := gin.H{"code": 20000, "message": "updated", "data": member}
	if len(roleErrors) > 0 {
		// audit #1935 Bug A（红线）：IAM 角色模板失败必须透出，不得静默 200
		resp["role_errors"] = roleErrors
	}
	if len(deferredRoles) > 0 {
		// #2815 D3：与同 handler 既有顶层 role_errors 同层（data 仍是 member 对象）。
		resp["deferred_roles"] = deferredRoles
	}
	c.JSON(http.StatusOK, resp)
}

// RemoveTransitSiteMember removes a member from a transit site.
// #1935 audit Bug2: 删除条件必须限定站点归属（此前仅按 member_id 全表删除，
// 可越站删除任意网点成员）；unbind 失败按 site_member.go 同构策略 log 后继续。
// #3177：IAM 主体取 users.iam_sub（与同文件改角色同口径）；本地 id ≠ iam_sub 时
// 旧实现把本地 UUID 当 IAM 主体 → IAM 404 → 静默残留组织关系。
func RemoveTransitSiteMember(c *gin.Context) {
	siteID := c.Param("id")
	userID := c.Param("user_id")
	db := database.GetDB()

	var site models.Site
	if err := db.Where("id = ? AND type = ?", siteID, transitSiteType).First(&site).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "transit site not found"})
		return
	}
	var member models.SiteMember
	if err := db.Where("user_id = ? AND site_id = ?", userID, siteID).First(&member).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "member not found"})
		return
	}

	if site.OrgID != "" && member.UserID != "" {
		iamClient := services.NewIAMClient()
		memberToken := services.ExtractUserToken(c)
		operatorID := middleware.GetUserID(c.Request.Context())
		// #3177 D2：unbind 主体必须是 IAM sub（本地删除条件仍用路径参数 user_id）。
		iamSubject := resolveIAMSub(db, member.UserID)
		log.Printf("[RemoveTransitSiteMember] IAM unbind: local=%s iam=%s org=%s", member.UserID, iamSubject, site.OrgID)
		if err := iamClient.UnbindUserFromOrganizationWithToken(memberToken, iamSubject, site.OrgID, operatorID); err != nil {
			// #3177 D3：best-effort 保持（#1935 口径），但日志必须带解析前后两个 id。
			log.Printf("[RemoveTransitSiteMember] IAM UnbindUser failed: local=%s iam=%s org=%s: %v", member.UserID, iamSubject, site.OrgID, err)
		}
	}

	if err := db.Where("user_id = ? AND site_id = ?", userID, siteID).Delete(&models.SiteMember{}).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "failed to remove member"})
		return
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "removed"})
}
