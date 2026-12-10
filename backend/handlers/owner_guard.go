package handlers

// #3255：Owner 与 Admin 拆分（owner ⊃ admin）—— target 侧 owner 判定收口。
//
// 规则（Issue #3255 目标规则 1/2）：
//   - OWNER 必须在 IAM 权限位上包含 ADMIN（beaconiam PermissionOwner=3 = 11b），
//     因此业务侧不变量是 `owner ⇒ admin`；
//   - 本文件是 tuneloop 侧 owner 判定的**唯一来源**：一律读 IAM 组织关系
//     （`services.IAMClient.GetUserRelations`），不新增本地 owner 列，也不复用
//     `sites.manager_id`（那是网点管理员，不是负责人，见 #3260 D-1）；
//   - 路由层 `RequireRole`/`RequireSysPermOrRole` 管 caller 门禁；本文件只负责
//     **target 侧**判定，所以只能落在 handler（与 #2546 商户 owner 守卫同口径）。
//
// D-7 短路判据：目标本地成员行不具备 admin 能力 → 直接放行且**零 IAM 查询**。
// 依据就是 `owner ⇒ admin`：不是 admin 的成员不可能是 OWNER。普通成员的改/删
// 路径因此保持零行为变化（不增加 IAM 依赖与延迟）。

import (
	"errors"
	"log"
	"net/http"
	"strings"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"

	"tuneloop-backend/models"
	"tuneloop-backend/services"
)

const (
	// siteOwnerGuardCode / siteOwnerGuardMessage 是网点改/删目标为 OWNER 时的
	// 固定响应（Issue #3255 正文验收口径）。
	siteOwnerGuardCode    = 40303
	siteOwnerGuardMessage = "该成员是本组织负责人，请先完成负责人移交"

	// memberRoleLookupCode / memberRoleLookupMessage 是守卫自身读不到目标身份时的
	// fail-closed 响应（D-3）：IAM 故障窗口内绝不放行，否则守卫静默失效。
	memberRoleLookupCode    = 50200
	memberRoleLookupMessage = "读取成员角色失败，请稍后重试"

	// merchantTransferTargetNotAdminMessage 是 `owner ⇒ admin` 不变量在商户转让
	// 前置校验上的固定文案（D3 / R1）。
	merchantTransferTargetNotAdminMessage = "目标用户必须已是商户管理员"
)

// siteMemberIsAdmin reports whether a site_members row already carries admin
// capability — the necessary condition of `owner ⇒ admin`.
//
// Legacy rows still hold "Manager" (#2035 renamed the codes but old rows were not
// rewritten), so the same normalizeRole the handlers use decides the answer.
func siteMemberIsAdmin(m models.SiteMember) bool {
	if normalizeRole(m.Role) == "site_admin" {
		return true
	}
	for _, role := range m.Roles {
		if normalizeRole(role) == "site_admin" {
			return true
		}
	}
	return false
}

// merchantMemberIsAdmin reports whether a merchant_members row already carries
// admin capability. merchant_members has a single role column (#3255 D3).
func merchantMemberIsAdmin(m models.MerchantMember) bool {
	return m.Role == "merchant_admin"
}

// orgRelationIsOwner reports whether localUserID holds the IAM relation role
// OWNER on orgID.
//
// IAM is the only authority (D-5): no local owner column exists and
// sites.manager_id means "site administrator", not owner. A user without an IAM
// identity can never be OWNER, so an empty sub short-circuits to false.
func orgRelationIsOwner(db *gorm.DB, localUserID, orgID string) (bool, error) {
	if strings.TrimSpace(localUserID) == "" || strings.TrimSpace(orgID) == "" {
		return false, nil
	}
	iamSub := resolveIAMSub(db, localUserID)
	if strings.TrimSpace(iamSub) == "" {
		return false, nil
	}
	relations, err := services.NewIAMClient().GetUserRelations(iamSub)
	if err != nil {
		return false, err
	}
	for _, relation := range relations {
		if relation.OrgID != orgID {
			continue
		}
		if strings.EqualFold(strings.TrimSpace(relation.Role), "OWNER") {
			return true, nil
		}
	}
	return false, nil
}

// guardSiteOwnerTarget is the target-side guard for site member update/remove.
//
// It writes the response itself and returns false when the caller must stop
// (the caller returns immediately, having made zero IAM writes and zero local
// writes). Order: local member row → non-admin short circuit (D-7, zero IAM
// lookups) → IAM relation → 403 when OWNER.
func guardSiteOwnerTarget(c *gin.Context, db *gorm.DB, site models.Site, userID string) bool {
	if strings.TrimSpace(userID) == "" {
		return true
	}

	var member models.SiteMember
	err := db.Where("site_id = ? AND user_id = ?", site.ID, userID).First(&member).Error
	if err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			// No local row: leave the downstream 404 contract untouched.
			return true
		}
		log.Printf("[SiteOwnerGuard] member lookup failed site=%s user=%s: %v", site.ID, userID, err)
		c.JSON(http.StatusBadGateway, gin.H{"code": memberRoleLookupCode, "message": memberRoleLookupMessage})
		return false
	}

	// D-7: a target without admin capability cannot be OWNER (owner ⇒ admin).
	if !siteMemberIsAdmin(member) {
		return true
	}
	if strings.TrimSpace(site.OrgID) == "" {
		// No IAM organization to look the relation up in — nothing can mark this
		// member as OWNER, so the guard has nothing to prove.
		return true
	}

	isOwner, err := orgRelationIsOwner(db, userID, site.OrgID)
	if err != nil {
		// D-3: fail closed. A silent pass-through here would disable the guard
		// exactly when IAM is unhealthy.
		log.Printf("[SiteOwnerGuard] owner relation lookup failed site=%s org=%s user=%s: %v", site.ID, site.OrgID, userID, err)
		c.JSON(http.StatusBadGateway, gin.H{"code": memberRoleLookupCode, "message": memberRoleLookupMessage})
		return false
	}
	if !isOwner {
		return true
	}

	c.JSON(http.StatusForbidden, gin.H{"code": siteOwnerGuardCode, "message": siteOwnerGuardMessage})
	return false
}
