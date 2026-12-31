package handlers

import (
	"context"
	"crypto/rand"
	"encoding/hex"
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

const inviteTTL = 7 * 24 * time.Hour

func newInviteCode() string {
	b := make([]byte, 8)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b) // 16 hex chars
}

// inviteRoleLabels / inviteKindLabels — 邀请业务码 → 用户可见中文标签的**唯一码表**
// （#3061）。新增邀请类型时只在这里补键；禁止在其它文件或前端再写第二份映射。
var inviteRoleLabels = map[string]string{
	"site_member":       "网点员工",
	"site_admin":        "网点管理员",
	"member":            "商户成员",
	"merchant_member":   "商户成员",
	"merchant_admin":    "商户管理员",
	"merchant_staff":    "商户员工",
	"platform_staff":    "平台员工",
	"repair_technician": "维修师傅",
}

var inviteKindLabels = map[string]string{
	"site_member":       "网点员工",
	"merchant_member":   "商户成员",
	"merchant_staff":    "商户员工",
	"platform_staff":    "平台员工",
	"repair_technician": "维修师傅",
}

// inviteRoleLabel 是邀请角色 → 用户可见中文标签的**唯一出口**（#3061）。
//
//  1. kind=platform_staff 优先：该 kind 的 role 被结构性复用为 site_member（O5），
//     按 role 解析会得到「网点员工」（错标签）；
//  2. 其余按 role 业务码解析（SendStaffInvite 不写 kind，只有 role）；
//  3. role 未命中时用 kind 兜底（ApplySiteMembership 的 role 可能为空）；
//  4. 仍未命中返回「成员」——**禁止**回显业务码（#3061 的缺陷形态就是直接把 role
//     原样透给用户，前端 `role_label || role` 于是渲染出英文 `member`）。
func inviteRoleLabel(kind, role string) string {
	k := strings.ToLower(strings.TrimSpace(kind))
	r := strings.ToLower(strings.TrimSpace(role))

	if k == "platform_staff" {
		return inviteKindLabels["platform_staff"]
	}
	if label, ok := inviteRoleLabels[r]; ok {
		return label
	}
	if label, ok := inviteKindLabels[k]; ok {
		return label
	}
	return "成员"
}

// ListMyPendingInvitations GET /api/user/invitations/pending — 我的待接受「定向」邀请（#2216）。
// 匹配口径与 member_invite_2114 一致：invitee_user_id = 我，或（invitee_user_id IS NULL
// 且 invitee_identifier ∈ {我的手机, 我的邮箱}）。不含邀请码；未登录/解析失败返回空列表。
func ListMyPendingInvitations(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)

	emptyList := gin.H{"code": 20000, "data": gin.H{"list": []gin.H{}, "count": 0}}

	if middleware.GetUserID(ctx) == "" {
		c.JSON(http.StatusOK, emptyList)
		return
	}
	localUserID, err := middleware.LocalUserID(ctx, db)
	if err != nil || localUserID == "" {
		c.JSON(http.StatusOK, emptyList)
		return
	}
	var me models.User
	if err := db.Select("id", "phone", "email").Where("id = ?", localUserID).First(&me).Error; err != nil {
		c.JSON(http.StatusOK, emptyList)
		return
	}

	identifiers := []string{}
	for _, v := range []string{me.Phone, me.Email} {
		if strings.TrimSpace(v) != "" {
			identifiers = append(identifiers, v)
		}
	}

	q := db.Model(&models.StaffInvite{}).
		Where("status = ? AND expires_at > ?", "pending", time.Now())
	if len(identifiers) > 0 {
		q = q.Where("invitee_user_id = ? OR (invitee_user_id IS NULL AND invitee_identifier IN ?)", localUserID, identifiers)
	} else {
		q = q.Where("invitee_user_id = ?", localUserID)
	}

	var invites []models.StaffInvite
	if err := q.Order("created_at DESC").Find(&invites).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询失败"})
		return
	}

	type siteMeta struct{ name, orgID, tenantID string }
	siteCache := map[string]siteMeta{}
	siteMetaOf := func(id string) siteMeta {
		if s, ok := siteCache[id]; ok {
			return s
		}
		var s models.Site
		meta := siteMeta{}
		if err := db.Select("name", "org_id", "tenant_id").First(&s, "id = ?", id).Error; err == nil {
			meta = siteMeta{name: s.Name, orgID: s.OrgID, tenantID: s.TenantID}
		}
		siteCache[id] = meta
		return meta
	}
	// #3087：商户行解析缓存（含 miss）——同一网点/商户锚只查一次。
	type merchantLookup struct {
		row merchantRow
		ok  bool
	}
	merchantCache := map[string]merchantLookup{}
	merchantOf := func(key string, resolve func() (merchantRow, bool)) (merchantRow, bool) {
		if cached, hit := merchantCache[key]; hit {
			return cached.row, cached.ok
		}
		row, ok := resolve()
		merchantCache[key] = merchantLookup{row: row, ok: ok}
		return row, ok
	}

	// #3087 D1/D3：逐邀请解析商户行 → 组键（merchant_id，未解析回落 invite:<id>）。
	type pendingEntry struct {
		inv          models.StaffInvite
		name         string
		merchantName string
		merchantID   string
		groupKey     string
	}
	entries := make([]pendingEntry, 0, len(invites))
	for _, inv := range invites {
		e := pendingEntry{inv: inv}
		if inv.SiteID != nil {
			meta := siteMetaOf(*inv.SiteID)
			e.name = meta.name
			// #2222 D2 + #3087：#2734 的唯一实现（org 锚 + 歧义守卫）同时给出 id/org/name。
			if row, ok := merchantOf("site:"+*inv.SiteID, func() (merchantRow, bool) {
				return merchantForSite(db, meta.orgID, meta.tenantID)
			}); ok {
				e.merchantID, e.merchantName = row.ID, row.Name
			}
		} else {
			// 商户/平台级（site_id 为 NULL）：按邀请自身的 OrgID 锚解析商户。
			if row, ok := merchantOf("anchor:"+inv.OrgID, func() (merchantRow, bool) {
				return merchantForOrgAnchor(db, inv.OrgID)
			}); ok {
				e.merchantID, e.merchantName = row.ID, row.Name
			}
			e.name = e.merchantName
		}
		if e.merchantID != "" {
			e.groupKey = e.merchantID
		} else {
			e.groupKey = "invite:" + inv.ID
		}
		entries = append(entries, e)
	}

	// #3087 D2/D4：同商户合并——存在网点级条目时抑制从属的 merchant_member；
	// 仅商户级时同组只保留最新一条（查询已按 created_at DESC）。计数按**保留条目数**。
	groupHasSite := map[string]bool{}
	for _, e := range entries {
		if e.inv.SiteID != nil {
			groupHasSite[e.groupKey] = true
		}
	}
	groupInviteIDs := map[string][]string{}
	groupCount := map[string]int{}
	subordinateKept := map[string]bool{}
	kept := make([]pendingEntry, 0, len(entries))
	for _, e := range entries {
		groupInviteIDs[e.groupKey] = append(groupInviteIDs[e.groupKey], e.inv.ID)
		if e.inv.SiteID == nil && IsSubordinateMerchantInvite(e.inv.Kind, e.inv.Role) {
			if groupHasSite[e.groupKey] {
				continue
			}
			if subordinateKept[e.groupKey] {
				continue
			}
			subordinateKept[e.groupKey] = true
		}
		groupCount[e.groupKey]++
		kept = append(kept, e)
	}

	out := make([]gin.H, 0, len(kept))
	for _, e := range kept {
		// #3061：标签只能经 inviteRoleLabel 解析，禁止回显业务码（英文 member 曾由此透给用户）。
		out = append(out, gin.H{
			"id":               e.inv.ID,
			"kind":             e.inv.Kind,
			"site_id":          e.inv.SiteID,
			"name":             e.name,
			"merchant_name":    e.merchantName,
			"merchant_id":      e.merchantID,
			"group_key":        e.groupKey,
			"group_count":      groupCount[e.groupKey],
			"group_invite_ids": groupInviteIDs[e.groupKey],
			"role":             e.inv.Role,
			"role_label":       inviteRoleLabel(e.inv.Kind, e.inv.Role),
			"created_at":       e.inv.CreatedAt,
		})
	}

	// #3087 D4：count = 合并后的展示条目数（不是 staff_invites 行数）。
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"list": out, "count": len(out)}})
}

// resolveMerchantNameForSite（#2222 D2）：网点 → 商户名解析（展示用，非授权）。
// 实测数据形态为 **site.tenant_id = merchants.org_id**（卡丹萨：site tenant=bfce=cadenza org），
// 依次回退 org_id=site.tenant → tenant_id=site.tenant → org_id=site.org；
// 全部未命中返回 ""（前端回退仅展示网点名）。
//
// #2734：查询与歧义守卫统一委托 uniqueMerchantName（唯一实现），保留既有顺序语义；
// 同一 tenant_id 挂多商户时返回 ""（不再取任意一行）。
// #3087：改为 merchantForSite 的薄包装——id/name 必须与分组合并同源同序，禁止第二份查询。
func resolveMerchantNameForSite(db *gorm.DB, siteOrgID, siteTenantID string) string {
	if row, ok := merchantForSite(db, siteOrgID, siteTenantID); ok {
		return row.Name
	}
	return ""
}

// AcceptInvite POST /api/user/accept-invite — 本人用邀请码加入（userOptionalAuth）。
// 关系绑定到**调用者自己的账户**（一人一号），管理员不得代挂。
func AcceptInvite(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	if middleware.GetUserID(ctx) == "" {
		c.JSON(http.StatusUnauthorized, gin.H{"code": 40100, "message": "请先登录"})
		return
	}
	// #2052/#1742：JWT sub 是 IAM 侧 id，须解析为本地 users.id 再与 invitee_user_id 比对
	localUserID, err := middleware.LocalUserID(ctx, db)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "账户解析失败，请稍后重试"})
		return
	}
	if localUserID == "" {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "用户不存在"})
		return
	}

	var req struct {
		Code string `json:"code" binding:"required"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.MessageScoped("staff_invite", err)})
		return
	}

	var invite models.StaffInvite
	if err := db.Where("code = ?", req.Code).First(&invite).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40404, "message": "邀请码无效"})
		return
	}
	if invite.Status != "pending" {
		c.JSON(http.StatusConflict, gin.H{"code": 40910, "message": "邀请码已被使用或已失效"})
		return
	}
	if time.Now().After(invite.ExpiresAt) {
		c.JSON(http.StatusGone, gin.H{"code": 41000, "message": "邀请码已过期"})
		return
	}

	var user models.User
	if err := db.Where("id = ?", localUserID).First(&user).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "用户不存在"})
		return
	}
	if user.IAMSub == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40000, "message": "账户未与 IAM 同步，请重新登录后再试"})
		return
	}

	// #2405：与 AcceptInvitation 共用 bindInvitee（网点/商户/维修师三路统一落库，幂等）。
	if err := bindInvitee(db, &invite, &user, inviteBindOpts{
		nsID:      middleware.GetNamespaceID(ctx),
		userToken: services.ExtractUserToken(c),
	}); err != nil {
		log.Printf("[AcceptInvite] bindInvitee failed user=%s org=%s: %v", user.ID, invite.OrgID, err)
		// #2849 D7/R8：网点级技师邀请 = 400 + 40002（哨兵），其余依赖故障仍 500。
		if errors.Is(err, services.ErrSiteScopeTechnician) {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": services.SiteScopeTechnicianMessage})
			return
		}
		// #3233 W3：跨商户身份 = 409 + 40904（不静默、不半成品；邀请保持 pending）。
		if errors.Is(err, ErrCrossMerchantIdentity) {
			c.JSON(http.StatusConflict, gin.H{"code": 40904, "message": CrossMerchantIdentityRejectMessage})
			return
		}
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "加入失败，请稍后重试"})
		return
	}

	now := time.Now()
	db.Model(&models.StaffInvite{}).Where("id = ?", invite.ID).Updates(map[string]interface{}{
		"status":      "accepted",
		"accepted_by": user.ID,
		"accepted_at": now,
	})

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{"site_id": invite.SiteID, "role": invite.Role, "is_member": true},
	})
}

// bindInvitee 将 user 绑定到 invite 对应网点（IAM BindUserToOrganization + 本地 site_members），幂等。
// 本人账户绑定（一人一号），管理员不得代挂（#2031/#2052）。
// inviteBindOpts（#2228 P1）：邀请绑定可选上下文。
//   - nsID：命名空间 id（为空则用 IAM client 配置解析）；
//   - userToken：接受人本人令牌（系统消息接受路径）——回调路径无 token 时走
//     客户端凭据变体（ListRoleTemplates + AssignRoleTemplateToUser）。
type inviteBindOpts struct {
	nsID      string
	userToken string
}

// ensureMerchantInviteRows（#2405 / #3258）：商户级邀请接受后落本地行，幂等且不覆盖已有档案。
//   - merchant_member / merchant_staff → merchant_members（role=invite.Role）
//   - repair_technician → **只建** technician_profiles（空档案，status=active）
//
// #3258 D-3：技师不写 merchant_members —— 技师不必然是员工，两者是**能力并集**
// （见 docs/spec/permissions.md:254）。把技师写成 `merchant_staff` 会让纯技师在
// 人员视图里变成员工，也和「员工 + 技师」并存口径相反。
func ensureMerchantInviteRows(db *gorm.DB, invite *models.StaffInvite, user *models.User) error {
	kind := invite.Kind
	if kind == "" {
		kind = "merchant_member"
	}
	switch kind {
	case "merchant_member", "merchant_staff", "repair_technician":
	default:
		return nil
	}
	ctx := context.Background()
	if db != nil && db.Statement != nil && db.Statement.Context != nil {
		ctx = db.Statement.Context
	}
	var merchant models.Merchant
	if err := merchantConfigDB(ctx).Where("org_id = ?", invite.OrgID).First(&merchant).Error; err != nil {
		return fmt.Errorf("merchant not found for org %s: %w", invite.OrgID, err)
	}
	tenantID := merchant.OrgID
	if tenantID == "" {
		tenantID = invite.TenantID
	}

	// 技师：只落 technician_profiles（幂等键 = user_id + tenant_id）。#3233 F3：
	// 跨商户授予已在 bindInvitee 被 ErrCrossMerchantIdentity 拦下，幂等键本身不变。
	if kind == "repair_technician" {
		var tp models.TechnicianProfile
		if err := db.Where("user_id = ? AND tenant_id = ?", user.ID, tenantID).First(&tp).Error; err == gorm.ErrRecordNotFound {
			if e := db.Create(&models.TechnicianProfile{
				ID: uuid.New().String(), UserID: user.ID, TenantID: tenantID, Status: "active",
			}).Error; e != nil {
				return fmt.Errorf("technician_profile create: %w", e)
			}
		} else if err != nil {
			return fmt.Errorf("technician_profile lookup: %w", err)
		}
		return nil
	}

	var existing models.MerchantMember
	// #2405 F1：幂等键必须是 (user_id, merchant_id)，否则跨商户受邀会被静默丢弃。
	err := db.Where("user_id = ? AND merchant_id = ?", user.ID, merchant.ID).First(&existing).Error
	if err == gorm.ErrRecordNotFound {
		role := invite.Role
		if role == "" || role == "member" {
			role = "site_member"
		}
		if e := db.Create(&models.MerchantMember{
			ID: uuid.New().String(), TenantID: tenantID, MerchantID: merchant.ID,
			UserID: user.ID, Role: role, Status: "active",
		}).Error; e != nil {
			return fmt.Errorf("merchant_member create: %w", e)
		}
	} else if err != nil {
		return fmt.Errorf("merchant_member lookup: %w", err)
	}
	return nil
}

// bindInvitee 完成邀请的「组织绑定 + 职能角色模板（#2032）」，幂等。
//   - 网点级邀请（SiteID 非空）→ IAM bind + site_members 行（已存在则跳过建行）；
//   - 商户/平台级邀请（SiteID 为空，#2228 P1 修复）→ IAM bind 到 invite.OrgID
//     （原实现提前 return **不绑定任何关系**，与「接受即完成组织绑定」矛盾）；
//   - 两个路径均补授职能角色模板，消除「能登录但无权限」半成品（#2032）。
func bindInvitee(db *gorm.DB, invite *models.StaffInvite, user *models.User, opts inviteBindOpts) error {
	// #2849 D7/R8：网点级技师邀请一律拒绝（哨兵错误，必须早于任何 IAM 调用）。
	// 商户级技师邀请（SiteID == nil）保持合法 —— 那是 #2405 的正向目标。
	if invite.SiteID != nil && services.ContainsTechnicianRole(invite.Role, nil) {
		return services.ErrSiteScopeTechnician
	}
	// #3233 W3：跨商户身份禁止（唯一谓词），与上一条守卫同位置——必须早于任何
	// IAM 调用；命中即返回哨兵错误，邀请保持 pending、零身份写入、零 IAM 调用。
	// 目标商户 org：邀请的 tenant_id（= 商户 org）；为空时回落 org_id
	// （站点级邀请的 org_id 是网点 org，故不能用它作主键）。
	if merchantOrgs := inviteMerchantOrgs(invite); len(merchantOrgs) > 0 {
		if err := crossMerchantIdentityError(db, merchantOrgs, user.ID, user.ID, map[string]interface{}{
			"invite_id": invite.ID,
			"kind":      invite.Kind,
		}); err != nil {
			return err
		}
	}
	if user.IAMSub == "" {
		return fmt.Errorf("user %s has no iam_sub", user.ID)
	}
	iamClient := services.NewIAMClient()
	// #3257 D4：关系角色只由 ToIAMRole 映射（技师等客户角色 → STAFF，身份写 functional_roles），
	// 非法码由写入口 ResolveIAMRelationRole 拒绝。商户级与网点级两条 bind 路径共用本变量。
	iamRole := toIAMRole(invite.Role)

	if invite.SiteID == nil {
		// 商户/平台级：接受即绑定到邀请组织（幂等由 IAM 侧 bind 语义保证）
		if invite.OrgID != "" {
			if err := iamClient.BindUserToOrganization(user.IAMSub, invite.OrgID, iamRole, user.IAMSub); err != nil {
				return fmt.Errorf("iam bind (merchant): %w", err)
			}
		}
		// #3258 D-4：技师邀请的能力由**服务身份**写 fn repair_technician（受邀人本人
		// token 无 AssignRoles 权限；beaconiam#526 放开本命名空间的 CLIENT）。
		//
		// audit R1 Bug 1：顺序必须是**先 IAM 能力、后本地档案**（与 D-2 同构）。
		// 旧顺序先建 `technician_profiles(active)` 再写 fn，fn 失败时留下
		// 「有档案无能力」半态：人员列表显示技师、镜像派生 users.role=repair_technician，
		// 而 IAM 无任何技师能力（用户是技师但什么都做不了），且邀请仍 pending。
		// 写入失败必须返回错误 → 接受端点 500、邀请保持 pending。
		if services.ContainsTechnicianRole(normalizeRole(invite.Role), nil) {
			added, gerr := grantTechnicianCapabilityByService(user.IAMSub, invite.OrgID)
			if gerr != nil {
				return fmt.Errorf("assign technician functional role: %w", gerr)
			}
			if err := ensureMerchantInviteRows(db, invite, user); err != nil {
				// 本地落行失败 → 反向回收**本次**写入的能力，不留「有能力无档案」半态。
				// added=false（此前已具备）时不回收，避免误删跨路径预置能力（audit R1 L1）。
				if added {
					if rerr := services.RemoveFunctionalRole(user.IAMSub, invite.OrgID, services.RoleRepairTechnician); rerr != nil {
						log.Printf("[bindInvitee] technician capability rollback failed user=%s org=%s: %v", user.IAMSub, invite.OrgID, rerr)
					}
				}
				return err
			}
			return nil
		}
		if err := ensureMerchantInviteRows(db, invite, user); err != nil {
			return err
		}
		return assignInviteRoleTemplate(iamClient, invite, user, opts)
	}

	var existing int64
	db.Model(&models.SiteMember{}).
		Where("tenant_id = ? AND site_id = ? AND user_id = ?", invite.TenantID, invite.SiteID, user.ID).
		Count(&existing)
	if existing == 0 {
		if err := iamClient.BindUserToOrganization(user.IAMSub, invite.OrgID, iamRole, user.IAMSub); err != nil {
			return fmt.Errorf("iam bind: %w", err)
		}
		if err := db.Create(&models.SiteMember{
			TenantID: invite.TenantID,
			SiteID:   *invite.SiteID,
			UserID:   user.ID,
			Role:     invite.Role,
			Roles:    []string{invite.Role}, // #2034
		}).Error; err != nil {
			return fmt.Errorf("site_member create: %w", err)
		}
	}
	return assignInviteRoleTemplate(iamClient, invite, user, opts)
}

// assignInviteRoleTemplate（#2032 / #2228 P1）：受邀人接受/激活后补授职能角色模板。
// 模板不存在（如 merchant_member 零权限影子）→ 跳过（返回 nil）；
// 模板列表/赋值失败 → 返回错误（不静默吞错——避免「有绑定无权限」的半成品）。
func assignInviteRoleTemplate(iamClient *services.IAMClient, invite *models.StaffInvite, user *models.User, opts inviteBindOpts) error {
	code := normalizeRole(invite.Role)
	nsID := opts.nsID
	if nsID == "" {
		if id, err := iamClient.GetNamespaceID(); err == nil {
			nsID = id
		}
	}
	templates, err := iamClient.ListRoleTemplates(nsID)
	if err != nil {
		return fmt.Errorf("list role templates: %w", err)
	}
	tmplID := ""
	for _, t := range templates {
		if t.Code == code {
			tmplID = t.ID
			break
		}
	}
	if tmplID == "" {
		return nil // 无对应模板（零权限影子角色）——跳过
	}
	if opts.userToken != "" {
		if err := iamClient.AssignRoleTemplateToUserWithToken(opts.userToken, user.IAMSub, invite.OrgID, code); err != nil {
			return fmt.Errorf("assign role template (token): %w", err)
		}
		return nil
	}
	// #3258 D-1：无调用者 token（回调/系统消息路径）→ 服务身份写**功能角色**。
	// 旧的 `role_template_id` 契约与 beaconiam 不符（该端点要求 {role_ids, org_id}），已删除。
	// 模板存在但 code 不是规范功能角色码 → 保持既有「零权限影子角色跳过」语义。
	if !services.KnownRoleCode(code) {
		log.Printf("[assignInviteRoleTemplate] skip non-functional role code %q (invite %s)", code, invite.ID)
		return nil
	}
	if err := services.AssignFunctionalRoles(user.IAMSub, invite.OrgID, []string{code}); err != nil {
		return fmt.Errorf("assign functional role: %w", err)
	}
	return nil
}

// bearerTokenOf 提取请求头中的 Bearer 令牌（#2228：接受路径补授角色模板用本人令牌）。
func bearerTokenOf(c *gin.Context) string {
	h := c.GetHeader("Authorization")
	if strings.HasPrefix(h, "Bearer ") {
		return strings.TrimPrefix(h, "Bearer ")
	}
	return ""
}

// loadInvitationForUser 加载邀请并校验「处理人 = 被邀请人」+ 状态/有效期（#2052）。
func loadInvitationForUser(db *gorm.DB, id, localUserID string, c *gin.Context) (*models.StaffInvite, bool) {
	var invite models.StaffInvite
	if err := db.Where("id = ?", id).First(&invite).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40404, "message": "邀请不存在"})
		return nil, false
	}
	// #2216: 匹配口径与「我的待接受邀请」查询/ member_invite_2114 一致——
	// 指向我（invitee_user_id）或（未认领且 identifier ∈ {我的手机, 我的邮箱}）。
	match := invite.InviteeUserID != nil && *invite.InviteeUserID == localUserID
	if !match && invite.InviteeUserID == nil && invite.InviteeIdentifier != "" {
		var me models.User
		if err := db.Select("phone", "email").Where("id = ?", localUserID).First(&me).Error; err == nil {
			match = invite.InviteeIdentifier == me.Phone || (me.Email != "" && invite.InviteeIdentifier == me.Email)
		}
	}
	if !match {
		c.JSON(http.StatusForbidden, gin.H{"code": 40300, "message": "无权处理该邀请"})
		return nil, false
	}
	if invite.Status != "pending" {
		c.JSON(http.StatusConflict, gin.H{"code": 40910, "message": "邀请已处理或已失效"})
		return nil, false
	}
	if time.Now().After(invite.ExpiresAt) {
		c.JSON(http.StatusGone, gin.H{"code": 41000, "message": "邀请已过期"})
		return nil, false
	}
	return &invite, true
}

// SendStaffInvite POST /api/sites/:id/invites/send — #2052 撞库邀请：
// 管理员对**既有用户**发起加入邀请（不发码），被邀请人在「系统消息」接受/拒绝。
func SendStaffInvite(c *gin.Context) {
	siteID := c.Param("id")
	ctx := c.Request.Context()

	// #2934：网点管理员不得直发邀请（O-06「邀请一律由商户管理员发出」）。
	// 放在 hasSiteAccess / 任何 IAM、DB 写入之前。
	if siteAdminDirectCreateDenied(ctx) {
		respondSiteAdminDirectCreateDenied(c)
		return
	}

	db := database.GetDB().WithContext(ctx)
	tenantID := middleware.GetTenantID(ctx)

	if !hasSiteAccess(db, tenantID, siteID, c) {
		return
	}

	var req struct {
		Identifier string `json:"identifier"` // 手机号或邮箱
		Role       string `json:"role"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.MessageScoped("staff_invite", err)})
		return
	}
	if strings.TrimSpace(req.Identifier) == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请填写被邀请人的手机号或邮箱"})
		return
	}
	identifier := strings.TrimSpace(req.Identifier)
	if req.Role == "" {
		req.Role = "site_member"
	}
	role := normalizeRole(req.Role)

	// #2849 D4/D7：网点级邀请不再创建技师邀请（技师是商户级角色）。
	// 在查户/落库/通知之前拒绝：不产生 staff_invites 行、不触达 IAM。
	if services.ContainsTechnicianRole(role, nil) {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": services.SiteScopeTechnicianMessage})
		return
	}

	var site models.Site
	if err := db.Where("id = ? AND tenant_id = ?", siteID, tenantID).First(&site).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "网点不存在"})
		return
	}
	if site.OrgID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40000, "message": "网点未绑定组织，无法邀请"})
		return
	}

	invitee := findUserByIdentifier(db, identifier)
	if invitee == nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40404, "message": "未找到该手机号/邮箱对应的账户"})
		return
	}

	var existing int64
	db.Model(&models.SiteMember{}).
		Where("tenant_id = ? AND site_id = ? AND user_id = ?", tenantID, siteID, invitee.ID).Count(&existing)
	if existing > 0 {
		c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "该用户已是本网点成员"})
		return
	}

	var createdBy *string
	if uid := middleware.GetUserID(ctx); uid != "" {
		createdBy = &uid
	}

	invite := models.StaffInvite{
		TenantID:      tenantID,
		OrgID:         site.OrgID,
		SiteID:        &siteID,
		InviteeUserID: &invitee.ID,
		Role:          role,
		Code:          newInviteCode(),
		CreatedBy:     createdBy,
		ExpiresAt:     time.Now().Add(inviteTTL),
		Status:        "pending",
	}
	if err := db.Create(&invite).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "发送邀请失败"})
		return
	}

	services.NotifyStaff(db, tenantID, site.OrgID, invitee.ID, "staff_invite",
		"网点加入邀请",
		// #3061：正文角色必须走中文标签出口，不得透出 site_member 等业务码。
		fmt.Sprintf("邀请你加入网点「%s」（角色：%s），是否接受？", site.Name, inviteRoleLabel("", role)),
		invite.ID, "staff_invite", "staff_invite")

	// #3302 Bug 1：邀请发送响应是工作场景展示 —— invitee_name 走唯一解析器
	// （受众 staff，展示租户 = 网点/邀请租户），不直接用个人姓名快照。
	inviteeName := strings.TrimSpace(invitee.Name)
	if names := loadDisplayNamesForRowTenants(ctx, db, tenantID, displayAudience(ctx),
		[]models.User{*invitee}, map[string]string{invitee.ID: tenantID}); strings.TrimSpace(names[invitee.ID]) != "" {
		inviteeName = strings.TrimSpace(names[invitee.ID])
	}

	c.JSON(http.StatusCreated, gin.H{
		"code": 20100,
		"data": gin.H{
			"invite_id":    invite.ID,
			"invitee_name": inviteeName,
			"site_id":      siteID,
			"role":         role,
		},
	})
}

// AcceptInvitation POST /api/user/invitations/:id/accept — 被邀请人本人接受（#2052）。
func AcceptInvitation(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	if middleware.GetUserID(ctx) == "" {
		c.JSON(http.StatusUnauthorized, gin.H{"code": 40100, "message": "请先登录"})
		return
	}
	// #2052/#1742：JWT sub 是 IAM 侧 id，须解析为本地 users.id 再与 invitee_user_id 比对
	localUserID, err := middleware.LocalUserID(ctx, db)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "账户解析失败，请稍后重试"})
		return
	}
	if localUserID == "" {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "用户不存在"})
		return
	}

	invite, ok := loadInvitationForUser(db, c.Param("id"), localUserID, c)
	if !ok {
		return
	}

	// #2216: identifier 定向邀请在接受时认领（invitee_user_id ← 本人），与一键接受口径一致。
	if invite.InviteeUserID == nil {
		db.Model(&models.StaffInvite{}).Where("id = ?", invite.ID).Update("invitee_user_id", localUserID)
	}

	var user models.User
	if err := db.Where("id = ?", localUserID).First(&user).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "用户不存在"})
		return
	}
	if user.IAMSub == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40000, "message": "账户未与 IAM 同步，请重新登录后再试"})
		return
	}
	if err := bindInvitee(db, invite, &user, inviteBindOpts{
		nsID:      middleware.GetNamespaceID(ctx),
		userToken: bearerTokenOf(c),
	}); err != nil {
		log.Printf("[AcceptInvitation] bind failed user=%s site=%s: %v", user.ID, strOrEmpty(invite.SiteID), err)
		// #2849 D7/R8：网点级技师邀请 = 400 + 40002（哨兵），其余依赖故障仍 500。
		if errors.Is(err, services.ErrSiteScopeTechnician) {
			c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": services.SiteScopeTechnicianMessage})
			return
		}
		// #3233 W3：跨商户身份 = 409 + 40904（邀请保持 pending，零身份写入）。
		if errors.Is(err, ErrCrossMerchantIdentity) {
			c.JSON(http.StatusConflict, gin.H{"code": 40904, "message": CrossMerchantIdentityRejectMessage})
			return
		}
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "加入失败，请稍后重试"})
		return
	}

	now := time.Now()
	db.Model(&models.StaffInvite{}).Where("id = ?", invite.ID).Updates(map[string]interface{}{
		"status":      "accepted",
		"accepted_by": user.ID,
		"accepted_at": now,
	})

	c.JSON(http.StatusOK, gin.H{
		"code": 20000,
		"data": gin.H{"site_id": invite.SiteID, "role": invite.Role, "is_member": true},
	})
}

// RejectInvitation POST /api/user/invitations/:id/reject — 被邀请人本人拒绝（#2052）。
func RejectInvitation(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	if middleware.GetUserID(ctx) == "" {
		c.JSON(http.StatusUnauthorized, gin.H{"code": 40100, "message": "请先登录"})
		return
	}
	// #2052/#1742：JWT sub 是 IAM 侧 id，须解析为本地 users.id 再与 invitee_user_id 比对
	localUserID, err := middleware.LocalUserID(ctx, db)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "账户解析失败，请稍后重试"})
		return
	}
	if localUserID == "" {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "用户不存在"})
		return
	}

	invite, ok := loadInvitationForUser(db, c.Param("id"), localUserID, c)
	if !ok {
		return
	}

	db.Model(&models.StaffInvite{}).Where("id = ?", invite.ID).Update("status", "rejected")
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"status": "rejected"}})
}

// strOrEmpty 安全打印可空 site_id（#2114：商户/平台级邀请 site_id 为 NULL）
func strOrEmpty(s *string) string {
	if s == nil {
		return ""
	}
	return *s
}
