package handlers

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"slices"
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

// #2114 邀请与成员管理层级：申请 / 审批 / 邀请。
// 依赖 beaconiam#491（各级解绑 / customer 挂载 / bind 改角色 / 删用户收紧 / 登录上下文统一）。

const inviteTTL2114 = 72 * time.Hour // 3 天

func findUserByIdentifier(db *gorm.DB, identifier string) *models.User {
	if strings.TrimSpace(identifier) == "" {
		return nil
	}
	var u models.User
	if err := db.Where("phone = ? OR email = ?", identifier, identifier).First(&u).Error; err == nil {
		return &u
	}
	return nil
}

func localUserIDOrNil(c *gin.Context, db *gorm.DB) *string {
	if uid, err := middleware.LocalUserID(c.Request.Context(), db); err == nil && uid != "" {
		return &uid
	}
	return nil
}

// hasLocalTenantMembership 检查本地缓存表（site_members / merchant_members /
// technician_profiles）是否仍有该用户的成员行。**仅用于本地缓存行的软删决策**
// （§8.1：users 软删交叉污染）——不用于「是否本商户成员」业务判定（那以
// isIAMTenantMember 的 IAM 关系为准，计划 §2.2）。
func hasLocalTenantMembership(db *gorm.DB, tenantID, userID string) bool {
	var n int64
	db.Model(&models.SiteMember{}).Where("tenant_id = ? AND user_id = ?", tenantID, userID).Count(&n)
	if n > 0 {
		return true
	}
	db.Model(&models.MerchantMember{}).Where("tenant_id = ? AND user_id = ?", tenantID, userID).Count(&n)
	if n > 0 {
		return true
	}
	db.Model(&models.TechnicianProfile{}).Where("tenant_id = ? AND user_id = ?", tenantID, userID).Count(&n)
	return n > 0
}

// siteAncestorOrgs 返回网点组织（C）自身的祖先组织集合：{C, …, 商户根 B}，
// **排除** namespace 平台根（is_primary，所有用户级联持有 A:member，参与交集会全员命中）。
// #2114：判定「是否本商户成员」以 IAM 关系为准（计划 §2.2），本地表仅展示缓存。
func siteAncestorOrgs(iamClient *services.IAMClient, siteOrgID string) (map[string]bool, error) {
	out := map[string]bool{}
	cur := siteOrgID
	for i := 0; i < 16 && cur != ""; i++ {
		org, err := iamClient.GetOrganization(cur)
		if err != nil {
			return nil, err
		}
		if org.IsPrimary {
			break
		}
		out[cur] = true
		if org.ParentID == nil || *org.ParentID == "" {
			break
		}
		cur = *org.ParentID
	}
	return out, nil
}

// resolveIAMSub 将本地 users.id 解析为 IAM sub（#2114：管理员代建用户 local id == IAM id，
// 自注册用户不同）。查不到时兜底返回原值。
func resolveIAMSub(db *gorm.DB, localUserID string) string {
	var u models.User
	if err := db.Select("iam_sub").Where("id = ?", localUserID).First(&u).Error; err == nil && u.IAMSub != "" {
		return u.IAMSub
	}
	return localUserID
}

// hasPendingInvite（#2114 审计修复）：同 (tenant, site, 对象) 是否已有待处理邀请/申请。
// siteID 空串表示商户/平台级（site_id IS NULL）。
func hasPendingInvite(db *gorm.DB, tenantID, siteID, identifier string, inviteeUserID *string) bool {
	q := db.Model(&models.StaffInvite{}).
		Where("tenant_id = ? AND status IN ?", tenantID, []string{"pending_approval", "pending"})
	if siteID == "" {
		q = q.Where("site_id IS NULL")
	} else {
		q = q.Where("site_id = ?", siteID)
	}
	if inviteeUserID != nil && *inviteeUserID != "" {
		q = q.Where("invitee_user_id = ? OR invitee_identifier = ?", *inviteeUserID, identifier)
	} else {
		q = q.Where("invitee_identifier = ?", identifier)
	}
	var n int64
	q.Count(&n)
	return n > 0
}

// staffInviteApplyRoles 是网点域「添加成员」申请允许的角色（#3122 D4）。
// 技师是商户级角色（#2849 已在更早分支拒绝），不进网点申请表单。
var staffInviteApplyRoles = map[string]struct{}{
	"site_member": {},
	"site_admin":  {},
}

// staffInviteRequestMatches 判定存量/在途申请是否与本次申请指向同一人（#3122 去重）。
//
// 结构化申请按 request_payload 的 username / phone / email 比对；#3122 之前的存量
// 申请只有 invitee_identifier（身份标识），按三字段逐字比对。
func staffInviteRequestMatches(inv models.StaffInvite, username, phone, email string) bool {
	norm := func(s string) string { return strings.ToLower(strings.TrimSpace(s)) }
	same := func(a, b string) bool { return b != "" && norm(a) == norm(b) }

	if payload := strings.TrimSpace(inv.RequestPayload); payload != "" {
		var p models.StaffInviteRequestPayload
		if err := json.Unmarshal([]byte(payload), &p); err == nil {
			return same(p.Username, username) || same(p.Phone, phone) || same(p.Email, email)
		}
	}
	return same(inv.InviteeIdentifier, username) || same(inv.InviteeIdentifier, phone) || same(inv.InviteeIdentifier, email)
}

// ApplySiteMembership POST /api/sites/:id/members/apply（#2114 / #3122）
// 网点管理员为网点「添加成员」：填写完整员工信息提交申请，由商户管理员审批。
//
// #3122 语义变更：入参由 {identifier, role, note} 升级为完整员工信息
// {name, username, email, phone, position, bio, role, note}，落 staff_invites.request_payload；
// 审批通过（ApproveInvite）直接建号。**申请表不含密码**（D2）。
func ApplySiteMembership(c *gin.Context) {
	siteID := c.Param("id")
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	tenantID := middleware.GetTenantID(ctx)

	if !hasSiteAccess(db, tenantID, siteID, c) {
		return
	}

	var req struct {
		// Identifier 保留：bindmsg 的字段级类型报错（bind_scoped_2883）依赖它的存在。
		// 新客户端不再提交该字段（改为结构化字段），旧客户端仍可提交。
		Identifier string `json:"identifier"`
		Name       string `json:"name"`
		Username   string `json:"username"`
		Email      string `json:"email"`
		Phone      string `json:"phone"`
		Position   string `json:"position"`
		Bio        string `json:"bio"`
		Role       string `json:"role"`
		Note       string `json:"note"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.MessageScoped("member_invite", err)})
		return
	}

	// #2849 D4/D7：网点域加入申请不再接受技师角色（技师是商户级，由商户管理员创建）。
	// 保持在必填校验之前：否则 technician_scope_2849 的负例会改判成「缺姓名」。
	if services.ContainsTechnicianRole(normalizeRole(req.Role), nil) {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": services.SiteScopeTechnicianMessage})
		return
	}

	name := strings.TrimSpace(req.Name)
	username := strings.TrimSpace(req.Username)
	email := strings.TrimSpace(req.Email)
	phone := strings.TrimSpace(req.Phone)
	position := strings.TrimSpace(req.Position)
	note := strings.TrimSpace(req.Note)
	role := normalizeRole(strings.TrimSpace(req.Role))
	if role == "" {
		role = "site_member" // 与前端 DEFAULT_APPLY_ROLE 一致（未显式选择时按网点员工）
	}

	// 必填：姓名 / 登录名 / 手机号（#3122 Owner 决策）。逐字段文案，不静默丢弃字段。
	switch {
	case name == "":
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请填写成员姓名"})
		return
	case username == "":
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请填写登录名"})
		return
	case phone == "":
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请填写手机号"})
		return
	}
	if len(username) > 255 {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "登录名过长（最多 255 个字符）"})
		return
	}
	if strings.ContainsAny(username, " \t\r\n") {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "登录名不能包含空白字符"})
		return
	}
	if email != "" && !strings.Contains(email, "@") {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "邮箱格式不正确"})
		return
	}
	if _, ok := staffInviteApplyRoles[role]; !ok {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "角色只能选择网点员工或网点管理员"})
		return
	}

	var site models.Site
	if err := db.Where("id = ? AND tenant_id = ?", siteID, tenantID).First(&site).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "网点不存在"})
		return
	}
	if site.OrgID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40000, "message": "网点未绑定组织，无法申请"})
		return
	}

	// 全站唯一预检（IAM 为最终权威，这里只为提前给 40900）：
	// users 是全局账号缓存，**不加 tenant 过滤**（账号唯一性跨商户生效）。
	globalDB := database.GetDB().WithContext(database.ExplicitTenantScopeOnly(ctx))
	conflicts := make([]string, 0, 3)
	userExists := func(query string, args ...interface{}) bool {
		var n int64
		if err := globalDB.Model(&models.User{}).Where(query, args...).Where("deleted_at IS NULL").Count(&n).Error; err != nil {
			return false
		}
		return n > 0
	}
	if userExists("username = ?", username) {
		conflicts = append(conflicts, "username")
	}
	if userExists("phone = ?", phone) {
		conflicts = append(conflicts, "phone")
	}
	if email != "" && userExists("email = ?", email) {
		conflicts = append(conflicts, "email")
	}
	if len(conflicts) > 0 {
		c.JSON(http.StatusConflict, gin.H{
			"code":    40900,
			"message": "该登录名/手机号/邮箱已被使用，请让本人登录后自助加入或更换信息",
			"data":    gin.H{"conflicts": conflicts},
		})
		return
	}

	// 去重：同网点 + 同一人（username / phone / email）的待审批/待接受申请唯一。
	var pending []models.StaffInvite
	if err := db.Where("tenant_id = ? AND site_id = ? AND status IN ?", tenantID, siteID,
		[]string{"pending_approval", "pending"}).Find(&pending).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "提交申请失败"})
		return
	}
	for _, p := range pending {
		if staffInviteRequestMatches(p, username, phone, email) {
			c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "该用户已有待处理的邀请申请"})
			return
		}
	}

	payload := models.StaffInviteRequestPayload{
		Name:     name,
		Username: username,
		Email:    email,
		Phone:    phone,
		Position: position,
		Bio:      strings.TrimSpace(req.Bio),
		Role:     role,
		Note:     note,
	}
	payloadJSON, err := json.Marshal(payload)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "提交申请失败"})
		return
	}

	inv := models.StaffInvite{
		TenantID:          tenantID,
		OrgID:             site.OrgID,
		SiteID:            &siteID,
		Kind:              "site_member",
		Role:              role,
		Status:            "pending_approval",
		Code:              newInviteCode(),
		ExpiresAt:         time.Now().Add(inviteTTL2114),
		RequestedBy:       localUserIDOrNil(c, db),
		RequestNote:       note,
		InviteeIdentifier: phone,
		InviteeName:       name,
		RequestPayload:    string(payloadJSON),
	}
	if invitee := findUserByIdentifier(db, phone); invitee != nil {
		inv.InviteeUserID = &invitee.ID
	} else if email != "" {
		if invitee := findUserByIdentifier(db, email); invitee != nil {
			inv.InviteeUserID = &invitee.ID
		}
	}
	if err := db.Create(&inv).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "提交申请失败"})
		return
	}

	// #3061：正文角色走中文标签出口（唯一实现 inviteRoleLabel），不得透出 site_member 业务码。
	content := fmt.Sprintf("网点「%s」申请添加成员 %s（登录名 %s，角色：%s）",
		site.Name, name, username, inviteRoleLabel(inv.Kind, inv.Role))
	actionData := fmt.Sprintf(`{"invite_id":%q}`, inv.ID)
	services.NotifyMerchantAdmins(db, tenantID, "invite_application", "新的成员邀请申请",
		content, inv.ID, "staff_invite", "invite_manage", &actionData)

	c.JSON(http.StatusCreated, gin.H{"code": 20100, "data": gin.H{"invite_id": inv.ID, "status": inv.Status}})
}

// GetMyMerchant GET /api/admin/my-merchant（#2114）
// 当前商户管理员所属商户上下文（直属成员管理页邀请/创建用）。
func GetMyMerchant(c *gin.Context) {
	ctx := c.Request.Context()
	// #2262 B4：商户身份锚 = 商户 org（org 优先解析，禁止 OR 回退到共享 tenant）
	m, ok := resolveOperatorMerchantConfig(ctx)
	if !ok {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "未找到商户上下文"})
		return
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{
		"id": m.ID, "name": m.Name, "org_id": m.OrgID,
	}})
}

// decodeStaffInvitePayload 把 staff_invites.request_payload（jsonb 文本）解码为
// 结构化对象供前端审批弹窗只读展示（#3122）。空值/坏 JSON 返回 nil，不报错——
// 列表接口不得因为一行存量数据坏掉（审批时会再校验一次）。
func decodeStaffInvitePayload(raw string) interface{} {
	if strings.TrimSpace(raw) == "" {
		return nil
	}
	var payload models.StaffInviteRequestPayload
	if err := json.Unmarshal([]byte(raw), &payload); err != nil {
		return nil
	}
	return payload
}

// ListMerchantInvites GET /api/admin/invites（#2114）— 邀请管理列表（商户维度）。
func ListMerchantInvites(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	tenantID := middleware.GetTenantID(ctx)

	q := db.Model(&models.StaffInvite{}).Where("tenant_id = ?", tenantID)
	if s := c.Query("status"); s != "" {
		q = q.Where("status = ?", s)
	}
	if s := c.Query("site_id"); s != "" {
		q = q.Where("site_id = ?", s)
	}
	// #2157：服务端分页（page/page_size + total）
	page := parseInt(c.DefaultQuery("page", "1"), 1)
	pageSize := clampPageSize(parseInt(c.DefaultQuery("page_size", "20"), 20), 20, maxPageSize)
	var total int64
	q.Count(&total)
	var invites []models.StaffInvite
	if err := q.Order("created_at DESC").Offset((page - 1) * pageSize).Limit(pageSize).Find(&invites).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询失败"})
		return
	}

	siteNames := map[string]string{}
	// #3122：审批弹窗只读展示「提交人」。requested_by 是本地 users.id，按需解析姓名
	// （同一次列表请求内缓存，避免 N+1）。
	requesterNames := map[string]string{}
	out := make([]gin.H, 0, len(invites))
	for _, inv := range invites {
		siteName := ""
		if inv.SiteID != nil {
			if n, ok := siteNames[*inv.SiteID]; ok {
				siteName = n
			} else {
				var s models.Site
				if err := db.Select("name").First(&s, "id = ?", *inv.SiteID).Error; err == nil {
					siteName = s.Name
					siteNames[*inv.SiteID] = s.Name
				}
			}
		}
		requesterName := ""
		if inv.RequestedBy != nil && *inv.RequestedBy != "" {
			if n, ok := requesterNames[*inv.RequestedBy]; ok {
				requesterName = n
			} else {
				var u models.User
				if err := db.Select("name").First(&u, "id = ?", *inv.RequestedBy).Error; err == nil {
					requesterName = u.Name
					requesterNames[*inv.RequestedBy] = u.Name
				}
			}
		}
		out = append(out, gin.H{
			"id":                 inv.ID,
			"kind":               inv.Kind,
			"site_id":            inv.SiteID,
			"site_name":          siteName,
			"invitee_name":       inv.InviteeName,
			"invitee_identifier": inv.InviteeIdentifier,
			"role":               inv.Role,
			"status":             inv.Status,
			"request_note":       inv.RequestNote,
			"request_payload":    decodeStaffInvitePayload(inv.RequestPayload),
			"requested_by":       inv.RequestedBy,
			"requested_by_name":  requesterName,
			"result_user_id":     inv.ResultUserID,
			"reject_reason":      inv.RejectReason,
			"created_at":         inv.CreatedAt,
		})
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"invites": out, "total": total, "page": page, "page_size": pageSize}})
}

// MerchantInvitesPendingCount GET /api/admin/invites/pending-count（#2114）— 待审批数。
func MerchantInvitesPendingCount(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	tenantID := middleware.GetTenantID(ctx)

	var n int64
	if err := db.Model(&models.StaffInvite{}).
		Where("tenant_id = ? AND status = ?", tenantID, "pending_approval").
		Count(&n).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询失败"})
		return
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"count": n}})
}

// approveInviteRollback 把「审批即建号」失败时抢占的申请回滚为待审批（#3122）。
// 失败必须可恢复：商户管理员修正信息（如更换登录名）后应能重试，而不是卡在 approving。
func approveInviteRollback(db *gorm.DB, inviteID, tenantID string) error {
	return db.Model(&models.StaffInvite{}).
		Where("id = ? AND tenant_id = ? AND status = ?", inviteID, tenantID, "approving").
		Updates(map[string]interface{}{"status": "pending_approval", "approved_by": nil, "approved_at": nil}).Error
}

// ApproveInvite POST /api/admin/invites/:id/approve（#2114 / #3122）
//
// #3122：申请携带结构化字段（request_payload）时**审批即建号**——复用 addMembersCore
// （单一建号实现：IAM CreateOrGetUser + 本地 users + site_members + 角色模板 + 初始密码）；
// request_payload 为空的存量申请保持旧语义（pending_approval → pending，发邀请）。
func ApproveInvite(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	tenantID := middleware.GetTenantID(ctx)
	id := c.Param("id")

	var inv models.StaffInvite
	if err := db.Where("id = ? AND tenant_id = ?", id, tenantID).First(&inv).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40404, "message": "邀请不存在"})
		return
	}
	if inv.Status != "pending_approval" {
		c.JSON(http.StatusConflict, gin.H{"code": 40910, "message": "该申请已被处理"})
		return
	}

	// ── 存量申请（#3122 之前提交，无结构化字段）→ 保持旧行为：发邀请 ──────────
	if strings.TrimSpace(inv.RequestPayload) == "" {
		now := time.Now()
		updates := map[string]interface{}{
			"status":      "pending",
			"approved_by": localUserIDOrNil(c, db),
			"approved_at": now,
			"expires_at":  now.Add(inviteTTL2114),
		}
		if inv.Code == "" {
			updates["code"] = newInviteCode()
		}
		if err := db.Model(&models.StaffInvite{}).Where("id = ?", inv.ID).Updates(updates).Error; err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "审批失败"})
			return
		}

		if inv.InviteeUserID != nil {
			services.Notify(db, tenantID, *inv.InviteeUserID, "staff_invite", "加入邀请",
				"你收到一个加入邀请，是否接受？", inv.ID, "staff_invite", "staff_invite")
		}
		c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"status": "pending"}})
		return
	}

	// ── 结构化申请（#3122）→ 审批即建号 ───────────────────────────────────
	var payload models.StaffInviteRequestPayload
	if err := json.Unmarshal([]byte(inv.RequestPayload), &payload); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "申请信息不完整，请让申请人重新提交"})
		return
	}

	var req struct {
		AutoGenerate        bool   `json:"auto_generate"`
		Password            string `json:"password"`
		ForcePasswordChange bool   `json:"force_password_change"`
	}
	if err := c.ShouldBindJSON(&req); err != nil && !errors.Is(err, io.EOF) {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.MessageScoped("member_invite", err)})
		return
	}
	// #3122：审批即建号必须显式选择密码模式（自动生成 / 手动设置）。缺省时不得静默
	// 降级为「发邀请」——那会让商户管理员以为已建号，实际员工未激活且拿不到密码。
	if !req.AutoGenerate && strings.TrimSpace(req.Password) == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请选择密码设置方式（自动生成或手动设置）"})
		return
	}

	if inv.SiteID == nil || *inv.SiteID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "该申请缺少归属网点，无法创建成员"})
		return
	}
	siteID := *inv.SiteID
	var site models.Site
	if err := db.Where("id = ? AND tenant_id = ?", siteID, tenantID).First(&site).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "网点不存在"})
		return
	}

	// 原子抢占：pending_approval → approving。并发双击/双节点窗口下只有一次成功。
	now := time.Now()
	claim := db.Model(&models.StaffInvite{}).
		Where("id = ? AND tenant_id = ? AND status = ?", inv.ID, tenantID, "pending_approval").
		Updates(map[string]interface{}{
			"status":      "approving",
			"approved_by": localUserIDOrNil(c, db),
			"approved_at": now,
		})
	if claim.Error != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "审批失败"})
		return
	}
	if claim.RowsAffected == 0 {
		c.JSON(http.StatusConflict, gin.H{"code": 40910, "message": "该申请已被处理"})
		return
	}

	input := addMemberInput{
		NewUsers: []addMemberUser{{
			Username:            payload.Username,
			Name:                payload.Name,
			Email:               payload.Email,
			Phone:               payload.Phone,
			Position:            payload.Position,
			Bio:                 payload.Bio,
			Role:                inv.Role,
			Password:            req.Password,
			AutoGenerate:        req.AutoGenerate,
			ForcePasswordChange: req.ForcePasswordChange,
		}},
	}
	res, fail := addMembersCore(c, db, site, tenantID, siteID, input)
	if fail != nil {
		if err := approveInviteRollback(db, inv.ID, tenantID); err != nil {
			log.Printf("[ApproveInvite] WARN rollback failed invite=%s: %v", inv.ID, err)
		}
		c.JSON(fail.Status, fail.Body)
		return
	}
	if len(res.DirectlyAdded) == 0 {
		// 不得把「没有产出任何成员记录」当成成功（#3122 计划 §3.5）。
		if err := approveInviteRollback(db, inv.ID, tenantID); err != nil {
			log.Printf("[ApproveInvite] WARN rollback failed invite=%s: %v", inv.ID, err)
		}
		data := gin.H{}
		if len(res.BindErrors) > 0 {
			data["bind_errors"] = res.BindErrors
		}
		c.JSON(http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "创建员工失败，请稍后重试",
			"data":    data,
		})
		return
	}

	resultUserID, _ := res.DirectlyAdded[0]["user_id"].(string)
	if err := db.Model(&models.StaffInvite{}).Where("id = ? AND tenant_id = ?", inv.ID, tenantID).
		Updates(map[string]interface{}{
			"status":         "accepted",
			"result_user_id": resultUserID,
			"accepted_by":    localUserIDOrNil(c, db),
			"accepted_at":    time.Now(),
		}).Error; err != nil {
		log.Printf("[ApproveInvite] WARN failed to mark invite accepted invite=%s: %v", inv.ID, err)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "审批失败"})
		return
	}

	data := gin.H{
		"status":         "accepted",
		"site_id":        siteID,
		"user_id":        resultUserID,
		"directly_added": res.DirectlyAdded,
	}
	if len(res.InitialPasswords) > 0 {
		data["initial_passwords"] = res.InitialPasswords
	}
	if len(res.BindErrors) > 0 {
		data["bind_errors"] = res.BindErrors
	}
	if len(res.RoleErrors) > 0 {
		data["role_errors"] = res.RoleErrors
	}
	if len(res.DeferredRoles) > 0 {
		data["deferred_roles"] = res.DeferredRoles
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": data})
}

// RejectInvite POST /api/admin/invites/:id/reject（#2114）— 商户管理员拒绝申请。
func RejectInvite(c *gin.Context) {
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	tenantID := middleware.GetTenantID(ctx)
	id := c.Param("id")

	var req struct {
		Reason string `json:"reason"`
	}
	// #2879 D3: an absent body means "no reason given" and keeps the business
	// flow; a body that cannot be decoded must not be swallowed.
	if err := c.ShouldBindJSON(&req); err != nil && !errors.Is(err, io.EOF) {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}

	var inv models.StaffInvite
	if err := db.Where("id = ? AND tenant_id = ?", id, tenantID).First(&inv).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40404, "message": "邀请不存在"})
		return
	}
	if inv.Status != "pending_approval" {
		c.JSON(http.StatusConflict, gin.H{"code": 40910, "message": "该申请已被处理"})
		return
	}

	now := time.Now()
	if err := db.Model(&models.StaffInvite{}).Where("id = ?", inv.ID).Updates(map[string]interface{}{
		"status":        "rejected",
		"reject_reason": req.Reason,
		"approved_by":   localUserIDOrNil(c, db),
		"approved_at":   now,
	}).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "审批失败"})
		return
	}

	if inv.RequestedBy != nil {
		services.Notify(db, tenantID, *inv.RequestedBy, "invite_rejected", "邀请申请被拒绝",
			"你的成员邀请申请未获批准"+"："+req.Reason, inv.ID, "staff_invite", "info")
	}
	c.JSON(http.StatusOK, gin.H{"code": 20000, "data": gin.H{"status": "rejected"}})
}

// InviteToMerchant POST /api/admin/merchants/:id/invites（#2114）
// 商户管理员直接邀请用户加入商户（merchant_member）或作为商户直属员工（merchant_staff）。
func InviteToMerchant(c *gin.Context) {
	merchantID := c.Param("id")
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	tenantID := middleware.GetTenantID(ctx)

	var req struct {
		Identifier string `json:"identifier"`
		Kind       string `json:"kind"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.MessageScoped("member_invite", err)})
		return
	}
	if strings.TrimSpace(req.Identifier) == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请填写被邀请人的手机号或邮箱"})
		return
	}

	// 商户组织（target org）：merchants.org_id
	// #2403：merchants.tenant_id 是命名空间 org，而 JWT tid 是商户 org —— 用 tenant 过滤恒不匹配；
	// 改为按 id 查（merchantConfigDB 跳过自动 tenant scope），再用操作者**可见组织**授权，
	// 不可见一律 404（不泄露商户存在性）。invite 表相关查询仍走原 db scope。
	var merchant models.Merchant
	if err := merchantConfigDB(ctx).Where("id = ?", merchantID).First(&merchant).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "商户不存在"})
		return
	}
	visibleOrgs, visErr := middleware.GetVisibleOrgIDs(ctx)
	if visErr != nil {
		// #2497：内部诊断只进日志，用户只看固定文案（不得透传 err 细节）。
		log.Printf("[MerchantInvite] resolve visible orgs failed merchant=%s: %v", merchantID, visErr)
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "获取可见组织失败，请稍后重试"})
		return
	}
	if len(visibleOrgs) > 0 && !slices.Contains(visibleOrgs, merchant.OrgID) {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "商户不存在"})
		return
	}
	if merchant.OrgID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40000, "message": "商户未绑定组织，无法邀请"})
		return
	}

	kind := req.Kind
	role := "member"
	switch kind {
	case "merchant_staff":
		role = "merchant_staff" // #2129：直属员工专用角色（含 repair:read）
	case "repair_technician": // #2405：维修师邀请
		role = "repair_technician"
	default:
		kind = "merchant_member"
	}

	invitee := findUserByIdentifier(db, req.Identifier)
	// #2114 审计修复：直邀也须去重（此前无查重，重复邀请同一人）
	var inviteeID *string
	if invitee != nil {
		inviteeID = &invitee.ID
	}
	if hasPendingInvite(db, tenantID, "", req.Identifier, inviteeID) {
		c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "该用户已有待处理的邀请"})
		return
	}

	inv := models.StaffInvite{
		TenantID:          tenantID,
		OrgID:             merchant.OrgID,
		SiteID:            nil, // 商户级
		Kind:              kind,
		Role:              role,
		Status:            "pending",
		Code:              newInviteCode(),
		ExpiresAt:         time.Now().Add(inviteTTL2114),
		CreatedBy:         localUserIDOrNil(c, db),
		InviteeIdentifier: req.Identifier,
	}
	if invitee != nil {
		inv.InviteeUserID = &invitee.ID
		inv.InviteeName = invitee.Name
	}
	if err := db.Create(&inv).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "邀请失败"})
		return
	}
	if invitee != nil {
		services.Notify(db, tenantID, invitee.ID, "staff_invite", "加入商户邀请",
			fmt.Sprintf("邀请你加入「%s」，是否接受？", merchant.Name), inv.ID, "staff_invite", "staff_invite")
	}

	c.JSON(http.StatusCreated, gin.H{"code": 20100, "data": gin.H{
		"invite_id": inv.ID, "code": inv.Code, "kind": kind, "role": role, "status": inv.Status,
	}})
}

// InvitePlatformStaff POST /api/admin/platform-staff/invites（#2114）
// 平台管理员（system_admin）直接邀请既有用户成为平台直属成员。
func InvitePlatformStaff(c *gin.Context) {
	if !requireSystemAdmin(c) {
		return
	}
	ctx := c.Request.Context()
	db := database.GetDB().WithContext(ctx)
	rootOrgID := middleware.GetOrgID(ctx)
	if rootOrgID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40000, "message": "无法解析平台根组织"})
		return
	}
	var req struct {
		Identifier string `json:"identifier"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.MessageScoped("member_invite", err)})
		return
	}
	if strings.TrimSpace(req.Identifier) == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": "请填写被邀请人的手机号或邮箱"})
		return
	}

	tenantID := middleware.GetTenantID(ctx)
	if tenantID == "" {
		tenantID = "00000000-0000-0000-0000-000000000000" // 平台级：无租户，使用零 UUID 满足非空约束
	}

	invitee := findUserByIdentifier(db, req.Identifier)
	// #2114 审计修复：平台直邀去重
	var inviteeID *string
	if invitee != nil {
		inviteeID = &invitee.ID
	}
	if hasPendingInvite(db, tenantID, "", req.Identifier, inviteeID) {
		c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "该用户已有待处理的邀请"})
		return
	}
	inv := models.StaffInvite{
		TenantID:          tenantID,
		OrgID:             rootOrgID,
		SiteID:            nil,
		Kind:              "platform_staff",
		Role:              "site_member", // 结构角色 STAFF（O5 复用现有角色）
		Status:            "pending",
		Code:              newInviteCode(),
		ExpiresAt:         time.Now().Add(inviteTTL2114),
		CreatedBy:         localUserIDOrNil(c, db),
		InviteeIdentifier: req.Identifier,
	}
	if invitee != nil {
		inv.InviteeUserID = &invitee.ID
		inv.InviteeName = invitee.Name
	}
	if err := db.Create(&inv).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "邀请失败"})
		return
	}
	if invitee != nil {
		services.Notify(db, tenantID, invitee.ID, "staff_invite", "平台邀请",
			"邀请你加入平台，是否接受？", inv.ID, "staff_invite", "staff_invite")
	}

	c.JSON(http.StatusCreated, gin.H{"code": 20100, "data": gin.H{
		"invite_id": inv.ID, "code": inv.Code, "status": inv.Status,
	}})
}
