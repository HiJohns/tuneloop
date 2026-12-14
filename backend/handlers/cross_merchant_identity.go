package handlers

// #3233 —— 跨商户身份禁止（写侧唯一谓词 + 读侧 tenant 作用域）。
//
// 背景：一个账号在同一商户内可以有多条身份路径（`merchant_members` /
// `site_members` / `technician_profiles`，能力并集），但**不得同时在两个商户**
// 持有 active 身份。历史实现里 5 条授予入口各自只校验「是否本商户成员」，
// 从不校验「是否已是他商户成员」，同一账号可被第二个商户静默挂上。
//
// 判定键 = **商户 org**（三张身份表的 `tenant_id` 列存的都是商户 org =
// `merchants.org_id`），不是平台 tenant：预生产核对 `merchant_members.tenant_id
// == merchants.org_id` 17/17、`site_members.tenant_id == sites.tenant_id` 10/10，
// 而两家商户可以共享同一个平台 tenant。
//
// 唯一允许的写入是审计行；命中时 `merchant_members` / `site_members` /
// `technician_profiles` 与 IAM 关系**零写入**（守卫必须早于任何 IAM 调用）。

import (
	"context"
	"errors"
	"fmt"
	"log"
	"net/http"
	"sort"
	"strings"

	"tuneloop-backend/database"
	"tuneloop-backend/middleware"
	"tuneloop-backend/models"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
)

// CrossMerchantIdentityMessage 是跨商户授予被拒绝时对外的中文文案（409 + 40904）。
// `%s` 为命中的他商户名称（多个以「、」连接）。
const CrossMerchantIdentityMessage = "该账号已在其他商户（%s）拥有在职身份，不能同时加入本商户；请先退出其他商户，或使用独立账号"

// CrossMerchantIdentityRejectMessage 是「命中但无法给出商户名」时的兜底文案
// （邀请接受 / 回调 / 会话确认等无 hits 上下文的面使用，语义与
// CrossMerchantIdentityMessage 一致）。
const CrossMerchantIdentityRejectMessage = "该账号已在其他商户拥有在职身份，不能同时加入本商户；请先退出其他商户，或使用独立账号"

// crossMerchantIdentityAuditAction 是审计行 action（命中即写，唯一允许的写入）。
const crossMerchantIdentityAuditAction = "cross_merchant_identity_rejected"

// ErrCrossMerchantIdentity 是跨商户身份被拒绝的哨兵错误（与
// services.ErrSiteScopeTechnician 同形）：无 gin 上下文的入口（邀请接受、
// IAM 激活回调、会话确认）返回它，由调用方用 errors.Is 映射到各自的面
// （JSON 409 / 回调永久拒绝 / 失败回执）。
var ErrCrossMerchantIdentity = errors.New("cross merchant identity is not allowed")

// crossMerchantIdentity 描述一条「其他商户」的 active 身份事实。
type crossMerchantIdentity struct {
	Kind         string `json:"kind"`          // merchant_member / site_member / technician_profile
	MerchantOrg  string `json:"merchant_org"`  // 该身份所属商户 org（= 三张表的 tenant_id）
	MerchantName string `json:"merchant_name"` // 展示用（解析不到时回落 org id）
	Role         string `json:"role"`
}

// otherMerchantIdentities 返回 userID 在目标商户 org 集合**之外**的 active 身份
// （三表 UNION ALL）。
//
// 语义边界：
//   - `merchantOrgs` 是本次授予的**目标商户 org 集合**（通常一个；邀请接受传
//     `{tenant_id}` + 商户级邀请的 `org_id`，避免历史 tenant/org 漂移造成误拦），
//     不是调用者 JWT 的 tid（两者在共享平台 tenant 的商户间可能不同）；
//   - `site_members.status` 允许为空（存量行），空值按 active 处理（宁可多拦，
//     不静默放行）；`merchant_members` / `technician_profiles` 只认 'active'；
//   - userID 为空（`new_users` 新建账号）→ 谓词不适用，返回空集；
//   - **查询失败必须上抛**（调用方 500），禁止当作「没有跨商户身份」放行。
func otherMerchantIdentities(db *gorm.DB, merchantOrgs []string, userID string) ([]crossMerchantIdentity, error) {
	orgs := make([]string, 0, len(merchantOrgs))
	seenOrg := map[string]bool{}
	for _, org := range merchantOrgs {
		if org == "" || seenOrg[org] {
			continue
		}
		seenOrg[org] = true
		orgs = append(orgs, org)
	}
	if db == nil || userID == "" || len(orgs) == 0 {
		return nil, nil
	}

	var rows []crossMerchantIdentity
	err := db.Raw(`
SELECT 'merchant_member' AS kind, mm.tenant_id::text AS merchant_org, COALESCE(mm.role, '') AS role
FROM merchant_members mm
WHERE mm.user_id = ? AND mm.tenant_id NOT IN ? AND mm.status = 'active'
UNION ALL
SELECT 'site_member' AS kind, sm.tenant_id::text AS merchant_org, COALESCE(sm.role, '') AS role
FROM site_members sm
WHERE sm.user_id = ? AND sm.tenant_id NOT IN ? AND (sm.status IS NULL OR sm.status = '' OR sm.status = 'active')
UNION ALL
SELECT 'technician_profile' AS kind, tp.tenant_id::text AS merchant_org, '' AS role
FROM technician_profiles tp
WHERE tp.user_id = ? AND tp.tenant_id NOT IN ? AND tp.status = 'active'
`, userID, orgs, userID, orgs, userID, orgs).Scan(&rows).Error
	if err != nil {
		return nil, fmt.Errorf("query cross merchant identities: %w", err)
	}
	if len(rows) == 0 {
		return nil, nil
	}

	names := crossMerchantNames(db, rows)
	for i := range rows {
		rows[i].MerchantName = names[rows[i].MerchantOrg]
		if rows[i].MerchantName == "" {
			// 商户名解析失败不影响拦截（只影响文案可读性）：回落 org id。
			rows[i].MerchantName = rows[i].MerchantOrg
		}
	}
	sort.SliceStable(rows, func(i, j int) bool {
		if rows[i].MerchantOrg != rows[j].MerchantOrg {
			return rows[i].MerchantOrg < rows[j].MerchantOrg
		}
		return rows[i].Kind < rows[j].Kind
	})
	return rows, nil
}

// localUserIDsByIdentity 按管理员标识（username / email / phone）查找本地既有账号。
//
// 用于 CreateSite 的 manager_name/manager_username/manager_email 绑定路径：该路径
// 不传 manager_id，IAM 可能按 admin_info 复用既有账号，随后 handler 会为该
// admin_id 写本地 users/site_members。这里在调用 IAM 之前用同一组标识解析本地账号
// （跨租户：清除自动 tenant 作用域，否则看不到他商户账号），以便命中跨商户谓词时
// 在 CreateOrganization 之前 409，做到本地/远程零写入。
func localUserIDsByIdentity(ctx context.Context, db *gorm.DB, username, email, phone string) ([]string, error) {
	username = strings.TrimSpace(username)
	email = strings.TrimSpace(email)
	phone = strings.TrimSpace(phone)
	clauses := make([]string, 0, 3)
	args := make([]interface{}, 0, 3)
	if username != "" {
		clauses = append(clauses, "username = ?")
		args = append(args, username)
	}
	if email != "" {
		clauses = append(clauses, "email = ?")
		args = append(args, email)
	}
	if phone != "" {
		clauses = append(clauses, "phone = ?")
		args = append(args, phone)
	}
	if len(clauses) == 0 {
		return nil, nil
	}
	var users []models.User
	lookup := db.WithContext(database.IdentityCtx(ctx))
	if err := lookup.Select("id").
		Where("deleted_at IS NULL AND ("+strings.Join(clauses, " OR ")+")", args...).
		Find(&users).Error; err != nil {
		return nil, fmt.Errorf("query local users by admin identity: %w", err)
	}
	ids := make([]string, 0, len(users))
	for _, u := range users {
		if u.ID != "" {
			ids = append(ids, u.ID)
		}
	}
	sort.Strings(ids)
	return ids, nil
}

// crossMerchantNames 解析商户展示名（best effort：解析失败只回落 org id，
// 不改变拦截判定）。查询用 Table + 无 TenantID 的落地结构，避免被
// GORM 自动 tenant 作用域二次过滤（商户 org 与平台 tenant 不是一个键）。
func crossMerchantNames(db *gorm.DB, rows []crossMerchantIdentity) map[string]string {
	out := map[string]string{}
	orgs := make([]string, 0, len(rows))
	seen := map[string]bool{}
	for _, r := range rows {
		if r.MerchantOrg == "" || seen[r.MerchantOrg] {
			continue
		}
		seen[r.MerchantOrg] = true
		orgs = append(orgs, r.MerchantOrg)
	}
	if len(orgs) == 0 {
		return out
	}
	var merchants []struct {
		OrgID string
		Name  string
	}
	if err := db.Table("merchants").
		Select("org_id, name").
		Where("org_id IN ?", orgs).
		Order("created_at ASC").
		Scan(&merchants).Error; err != nil {
		log.Printf("[CrossMerchantIdentity] merchant name lookup failed orgs=%v: %v", orgs, err)
		return out
	}
	for _, m := range merchants {
		out[m.OrgID] = m.Name
	}
	return out
}

// crossMerchantIdentityMessage 生成对外中文文案（去重后的他商户名称）。
func crossMerchantIdentityMessage(hits []crossMerchantIdentity) string {
	names := make([]string, 0, len(hits))
	seen := map[string]bool{}
	for _, h := range hits {
		if h.MerchantName == "" || seen[h.MerchantName] {
			continue
		}
		seen[h.MerchantName] = true
		names = append(names, h.MerchantName)
	}
	label := strings.Join(names, "、")
	if label == "" {
		label = "其他商户"
	}
	return fmt.Sprintf(CrossMerchantIdentityMessage, label)
}

// auditCrossMerchantRejection 写审计行（fire-and-forget，唯一允许的写入）。
func auditCrossMerchantRejection(db *gorm.DB, merchantOrgID, actorID, userID string, hits []crossMerchantIdentity, extra map[string]interface{}) {
	details := map[string]interface{}{
		"event":               "cross_merchant_identity_rejected",
		"target_merchant_org": merchantOrgID,
		"cross_merchant":      hits,
	}
	for k, v := range extra {
		details[k] = v
	}
	writeAuditLog(db, merchantOrgID, actorID, crossMerchantIdentityAuditAction, "user", userID, details)
}

// crossMerchantRejection 是授予入口的共享守卫（一个实现，多个面）：
//   - 未命中 → blocked=false，调用方继续；
//   - 命中 → 写审计 + 409/40904，返回 status/body；
//   - 谓词查询失败 → **500，不降级为放行**（故障期不得静默授予跨商户身份）。
//
// extraDetails 是可选的审计附加字段（例如 W6 的 `entry`），只影响审计行，不影响判定。
func crossMerchantRejection(c *gin.Context, db *gorm.DB, merchantOrgID, userID string, extraDetails ...map[string]interface{}) (status int, body gin.H, blocked bool) {
	hits, err := otherMerchantIdentities(db, []string{merchantOrgID}, userID)
	if err != nil {
		log.Printf("[CrossMerchantIdentity] predicate failed org=%s user=%s: %v", merchantOrgID, userID, err)
		return http.StatusInternalServerError, gin.H{
			"code":    50000,
			"message": "无法校验账号的商户归属，请稍后重试",
		}, true
	}
	if len(hits) == 0 {
		return 0, nil, false
	}
	var extra map[string]interface{}
	for _, e := range extraDetails {
		for k, v := range e {
			if extra == nil {
				extra = map[string]interface{}{}
			}
			extra[k] = v
		}
	}
	auditCrossMerchantRejection(db, merchantOrgID, middleware.GetUserID(c.Request.Context()), userID, hits, extra)
	return http.StatusConflict, gin.H{
		"code":    40904,
		"message": crossMerchantIdentityMessage(hits),
		"data":    gin.H{"cross_merchant": hits},
	}, true
}

// rejectCrossMerchantIdentity 直接写响应的入口（W2 商户成员 / W4 技师档案 / W6 建网点负责人）。
// 返回 true 表示响应已写出，调用方必须立即 return。
func rejectCrossMerchantIdentity(c *gin.Context, db *gorm.DB, merchantOrgID, userID string, extraDetails ...map[string]interface{}) bool {
	status, body, blocked := crossMerchantRejection(c, db, merchantOrgID, userID, extraDetails...)
	if !blocked {
		return false
	}
	c.JSON(status, body)
	return true
}

// rejectCrossMerchantAddMember 是 addMembersCore 的 fail 形态（W1）：
// 该函数不直接写响应，而是把状态/响应体交回调用方统一写。
func rejectCrossMerchantAddMember(c *gin.Context, db *gorm.DB, merchantOrgID, userID string) *addMemberFail {
	status, body, blocked := crossMerchantRejection(c, db, merchantOrgID, userID)
	if !blocked {
		return nil
	}
	return &addMemberFail{Status: status, Body: body}
}

// inviteMerchantOrgs 返回邀请的目标商户 org 集合（= 三张身份表的 tenant_id）。
// 邀请创建时 `tenant_id` 写的是商户 org（member_invite_2114 的商户/网点邀请、
// staff_invite 的网点邀请同口径）；商户级邀请的 `org_id` 也是商户 org，一并作为
// 豁免锚点（历史 tenant/org 漂移时不误拦「同一商户」的既有行）。网点级邀请的
// `org_id` 是网点 org，不作锚点（避免放宽）。
func inviteMerchantOrgs(invite *models.StaffInvite) []string {
	if invite == nil {
		return nil
	}
	orgs := make([]string, 0, 2)
	if invite.TenantID != "" {
		orgs = append(orgs, invite.TenantID)
	}
	if invite.SiteID == nil && invite.OrgID != "" {
		orgs = append(orgs, invite.OrgID)
	}
	if len(orgs) == 0 && invite.OrgID != "" {
		orgs = append(orgs, invite.OrgID)
	}
	return orgs
}

// merchantOrgOfSite 取网点所属商户 org（sites.tenant_id = 商户 org，
// 见 #3233 预生产核对）；极端情况下回落调用者 JWT tenant（保持原有行为）。
func merchantOrgOfSite(site models.Site, jwtTenant string) string {
	if site.TenantID != "" {
		return site.TenantID
	}
	return jwtTenant
}

// crossMerchantIdentityError 是非 HTTP 面（邀请接受 / IAM 激活回调 / 会话确认）
// 的同一谓词：命中时写审计并返回包裹了 ErrCrossMerchantIdentity 的错误；
// 查询失败返回不可判定错误（调用方按 500 / 重试处理，不得当作放行）。
func crossMerchantIdentityError(db *gorm.DB, merchantOrgs []string, userID, actorID string, extra map[string]interface{}) error {
	merchantOrgID := ""
	if len(merchantOrgs) > 0 {
		merchantOrgID = merchantOrgs[0]
	}
	hits, err := otherMerchantIdentities(db, merchantOrgs, userID)
	if err != nil {
		log.Printf("[CrossMerchantIdentity] predicate failed org=%s user=%s: %v", merchantOrgID, userID, err)
		return fmt.Errorf("cross merchant identity check failed: %w", err)
	}
	if len(hits) == 0 {
		return nil
	}
	auditCrossMerchantRejection(db, merchantOrgID, actorID, userID, hits, extra)
	return fmt.Errorf("%s: %w", crossMerchantIdentityMessage(hits), ErrCrossMerchantIdentity)
}

// membershipScopeTenant 返回成员关系读取必须限定的商户 org。
//
// 平台级角色（system_admin / platform_staff）沿用既有「无租户过滤」语义
// （与 middleware.GetVisibleOrgIDs 的平台可见口径同源，不新增第二套判定）；
// 其余角色一律按 JWT tid（= 商户 org）限定；tid 为空时 fail-closed：
// 返回空串且 platformWide=false，调用方必须返回空集（不是全量）。
func membershipScopeTenant(ctx context.Context) (tenantID string, platformWide bool) {
	if ctx == nil {
		return "", false
	}
	switch middleware.GetBusinessRole(ctx) {
	case middleware.BusinessRoleSystemAdmin, middleware.BusinessRolePlatformStaff:
		return "", true
	default:
		return middleware.GetTenantID(ctx), false
	}
}

// dbContext 取 GORM 语句上下文（读侧函数没有 gin 上下文，签名保持不变）。
// 无上下文时返回 context.Background()；此时 membershipScopeTenant 会按
// 「空 tid + 非平台」fail-closed。
func dbContext(db *gorm.DB) context.Context {
	if db != nil && db.Statement != nil && db.Statement.Context != nil {
		return db.Statement.Context
	}
	return context.Background()
}
