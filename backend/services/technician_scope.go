package services

import (
	"errors"
	"strings"

	"gorm.io/gorm"

	"tuneloop-backend/models"
)

// #2849 D7：维修师傅是**商户级**角色（方案 A 数据落位）。
//
// 本文件是所有「技师域」判定的唯一实现点：
//   - 身份侧：IsMerchantLevelTechnician（JWT：fn 含 repair_technician 且 oid==tid==商户根）
//   - 组织侧：IsSiteDomainOrg（sites 表存在 org_id = orgID 的记录 = 网点域）
//   - 角色集合：ContainsTechnicianRole（主角色或 roles 集合任一项）
//
// 禁止在 handler/middleware 里各自比较 `"repair_technician"`：网点域写入拒绝、
// 邀请接受拒绝与可见范围扩展都必须复用这里（D7 谓词唯一）。

// SiteScopeTechnicianMessage 是网点域写入/接受技师时对外的中文文案（#2849 D7）。
const SiteScopeTechnicianMessage = "维修师傅为商户级角色，请由商户管理员创建"

// ErrSiteScopeTechnician 是「网点域技师」哨兵错误（#2849 D7/R8）：
// 邀请接受链路（accept-invite / invitations/:id/accept / IAM user.activated）
// 用 errors.Is 映射为 400 + 40002；其它 bind 依赖故障仍为 500（保留 #2228 重试语义）。
var ErrSiteScopeTechnician = errors.New("repair technician is a merchant-level role")

// IsMerchantLevelTechnician reports whether the JWT identity is a merchant-level
// technician: the functional roles contain repair_technician AND the org is the
// tenant root (oid == tid == merchants.org_id). A legacy site-level technician has
// tid=merchant and oid=site, so it is NOT merchant-level (存量路径保持不变).
//
// #3257 D-12：技师能力只由**功能角色**承载。关系角色（OWNER/ADMIN/STAFF/member）
// 只表达「能否登录 / 属于哪个组织」，`user_org_relations.role` 不再允许
// `repair_technician`（存量行迁移为 STAFF）。若此处继续按关系角色判定，迁移后
// 谓词恒假 → 跨网点接手与商户子树可见范围同时静默回归。
func IsMerchantLevelTechnician(funcRoles []string, orgID, tenantID string) bool {
	if !ContainsTechnicianRole("", funcRoles) {
		return false
	}
	orgID = strings.TrimSpace(orgID)
	tenantID = strings.TrimSpace(tenantID)
	return orgID != "" && tenantID != "" && orgID == tenantID
}

// ContainsTechnicianRole reports whether the primary role or any of the extra
// roles carries the technician capability. 保留 roles 集合项 = 保留能力
// （hasSiteRole 按集合判定），所以网点域写入必须两种形态都拒。
func ContainsTechnicianRole(primary string, roles []string) bool {
	if strings.EqualFold(strings.TrimSpace(primary), RoleRepairTechnician) {
		return true
	}
	for _, r := range roles {
		if strings.EqualFold(strings.TrimSpace(r), RoleRepairTechnician) {
			return true
		}
	}
	return false
}

// IsSiteDomainOrg reports whether orgID is a site organization (a rows exist in
// `sites` with org_id = orgID). 商户根组织 / 命名空间 org 没有 sites 行，因此
// 判定结果就是「网点域 / 商户域」的唯一分界（D7）。
func IsSiteDomainOrg(db *gorm.DB, orgID string) (bool, error) {
	orgID = strings.TrimSpace(orgID)
	if db == nil || orgID == "" {
		return false, nil
	}
	var count int64
	err := db.Model(&models.Site{}).
		Where("org_id = ? AND deleted_at IS NULL", orgID).
		Count(&count).Error
	if err != nil {
		return false, err
	}
	return count > 0, nil
}
