package services

import "strings"

// #2626：角色派生的唯一实现（Decision Lock D1/D2/D4）。
//
// 权威来源 = IAM `user_org_relations`（组织角色 `role` + 功能角色 `functional_roles[]`）；
// 本地 `users.roles` 是它的多值镜像，`users.role` 只是派生主角色（兼容旧读路径）。
//
// 派生优先级（D4）：
//
//	merchant_admin > site_admin > repair_technician > merchant_staff > site_member
//
// `namespace_admin` / `sys_admin` 是平台角色，直接保留，不参与业务角色优先级。
const (
	// OrgLevelNamespace 平台级组织。
	OrgLevelNamespace = "namespace"
	// OrgLevelMerchant 商户（tenant）级组织。
	OrgLevelMerchant = "merchant"
	// OrgLevelFranchise 加盟商级组织。
	OrgLevelFranchise = "franchise"
	// OrgLevelSite 网点（branch）级组织。
	OrgLevelSite = "site"
)

// 功能角色（functional role）码 —— 唯一字面量来源（D3/D4）。
//
// 写侧只允许经 DeriveRoles 产出的镜像落库，禁止在 handler 里内联这些字面量
// （#2626 R2 静态扫描：allowlist 之外出现内联角色字面量即失败）。
const (
	// RoleMerchantAdmin 商户管理员（组织级别 merchant 上的 OWNER）。
	RoleMerchantAdmin = "merchant_admin"
	// RoleSiteAdmin 网点管理员（组织级别 site 上的 ADMIN）。
	RoleSiteAdmin = "site_admin"
	// RoleRepairTechnician 维修师傅。
	RoleRepairTechnician = "repair_technician"
	// RoleMerchantStaff 商户直属员工。
	RoleMerchantStaff = "merchant_staff"
	// RoleSiteMember 网点员工。
	RoleSiteMember = "site_member"
	// RoleNamespaceAdmin 平台管理员（不参与业务优先级）。
	RoleNamespaceAdmin = "namespace_admin"
	// RoleSysAdmin 系统管理员（不参与业务优先级）。
	RoleSysAdmin = "sys_admin"
)

// directMerchantRoles 是 `merchant_members.role` 上**真正的商户直属角色**（#2747）。
//
// 口径（Issue #2747 Owner 2026-12-01 四类成员表）：`users.role` 是派生主角色（功能角色），
// 而 `member` / `site_member` / `site_admin` 出现在 `merchant_members.role` 上时只是
// 「商户能统计本商户 + 下属网点全部人员」的**影子归属**：不代表权限，也不算员工。
// 因此「直属」只有下面三种，其余一律按影子处理（fail-closed，不升权）。
var directMerchantRoles = []string{
	RoleMerchantAdmin,
	RoleMerchantStaff,
	RoleRepairTechnician,
}

// IsDirectMerchantRole 报告 `merchant_members.role` 是否为真正的商户直属角色（#2747）。
//
// 这是「直属 vs 影子」的唯一判定点：`resolveUserCache` / `personnel.go` /
// `user_management.go` / `user_roles_backfill.go` 必须复用它，禁止各自内联白名单。
// 空值/未知码一律返回 false（影子处理），调用方不得据此升权。
func IsDirectMerchantRole(role string) bool {
	code := normalizeRole(role)
	if code == "" {
		return false
	}
	for _, direct := range directMerchantRoles {
		if code == direct {
			return true
		}
	}
	return false
}

// DirectMerchantRoles 返回直属商户角色码集合的**副本**（供 SQL `IN` 使用）。
//
// 返回副本而非内部切片，避免调用方就地修改污染唯一判定点。
func DirectMerchantRoles() []string {
	out := make([]string, len(directMerchantRoles))
	copy(out, directMerchantRoles)
	return out
}

// businessRolePriority 是业务功能角色的固定优先级（D4），primary 取第一个命中。
var businessRolePriority = []string{
	RoleMerchantAdmin,
	RoleSiteAdmin,
	RoleRepairTechnician,
	RoleMerchantStaff,
	RoleSiteMember,
}

// knownRoleCodes 是 `users.roles` 镜像允许出现的规范码全集（#2703）。
//
// 与 businessRolePriority 的区别：规范集合还包含两个平台角色；它只描述
// 「哪些码是可信的功能角色码」，不参与优先级排序。
var knownRoleCodes = map[string]struct{}{
	RoleMerchantAdmin:    {},
	RoleSiteAdmin:        {},
	RoleRepairTechnician: {},
	RoleMerchantStaff:    {},
	RoleSiteMember:       {},
	RoleNamespaceAdmin:   {},
	RoleSysAdmin:         {},
}

// KnownRoleCode 判断 code 是否为规范功能角色码（#2703 R1）。
//
// 输入先 trim + 小写；顾客哨兵（`USER`/`customer`）与历史域角色
// （`STAFF`/`MANAGER`/`WORKER`）都不是规范码 —— 它们不得进入 `users.roles` 镜像。
func KnownRoleCode(code string) bool {
	_, ok := knownRoleCodes[normalizeRole(code)]
	return ok
}

// FilterKnownRoleCodes 返回只含规范码的保序去重集合（#2703）。
//
// 语义：trim + 小写 + 去重保序 + 丢弃未知码；nil/空输入返回空切片（非 nil）。
// 该函数只收敛**镜像**输入；DeriveRoles 本身保持原语义（仍保留全部输入码），
// 以免翻转 #2626 的表驱动断言。
func FilterKnownRoleCodes(roles []string) []string {
	filtered := make([]string, 0, len(roles))
	seen := make(map[string]struct{}, len(roles))
	for _, raw := range roles {
		code := normalizeRole(raw)
		if code == "" {
			continue
		}
		if !KnownRoleCode(code) {
			continue
		}
		if _, ok := seen[code]; ok {
			continue
		}
		seen[code] = struct{}{}
		filtered = append(filtered, code)
	}
	return filtered
}

// platformRoles 是平台角色（不参与业务优先级，出现即作为主角色保留）。
var platformRoles = []string{
	RoleNamespaceAdmin,
	RoleSysAdmin,
}

// DerivedRoles 是派生结果：Primary = 派生主角色（写入 users.role），
// All = 保序去重的多值镜像（写入 users.roles）。
type DerivedRoles struct {
	Primary string
	All     []string
}

func normalizeRole(code string) string {
	return strings.ToLower(strings.TrimSpace(code))
}

// NormalizeOrgLevel 把 IAM 组织类型（organization.type / type 字段）收敛到派生口径。
// 未识别的一律返回空串 —— 派生函数会退化为「只看功能角色 / 关系角色」。
func NormalizeOrgLevel(level string) string {
	switch normalizeRole(level) {
	case "namespace", "platform", "system":
		return OrgLevelNamespace
	case "merchant", "tenant":
		return OrgLevelMerchant
	case "franchise":
		return OrgLevelFranchise
	case "site", "branch", "organization":
		return OrgLevelSite
	default:
		return ""
	}
}

// DeriveRoles 由（组织级别, IAM 关系角色, 功能角色集合）派生主角色与多值镜像。
//
// 空输入不报错（历史数据允许 role=”）：返回 Primary=""、All 为清洗后的功能角色集合。
func DeriveRoles(orgLevel, relationRole string, functionalRoles []string) DerivedRoles {
	all := make([]string, 0, len(functionalRoles)+1)
	seen := make(map[string]struct{}, len(functionalRoles)+1)
	for _, raw := range functionalRoles {
		code := normalizeRole(raw)
		if code == "" {
			continue
		}
		if _, ok := seen[code]; ok {
			continue
		}
		seen[code] = struct{}{}
		all = append(all, code)
	}

	primary := ""
	for _, platform := range platformRoles {
		if _, ok := seen[platform]; ok {
			primary = platform
			break
		}
	}
	if primary == "" {
		for _, candidate := range businessRolePriority {
			if _, ok := seen[candidate]; ok {
				primary = candidate
				break
			}
		}
	}

	if primary == "" {
		primary = deriveByRelation(orgLevel, relationRole)
		if primary != "" {
			if _, ok := seen[primary]; !ok {
				all = append(all, primary)
			}
		}
	}

	return DerivedRoles{Primary: primary, All: all}
}

// deriveByRelation 在只有 IAM 关系角色时的回退映射（组织角色 × 组织级别 → 功能角色）。
func deriveByRelation(orgLevel, relationRole string) string {
	level := NormalizeOrgLevel(orgLevel)
	switch strings.ToUpper(strings.TrimSpace(relationRole)) {
	case IAMRoleOwner:
		// #3255 D5：OWNER 镜像按组织级别派生（owner ⊃ admin）——网点/加盟级
		// OWNER 不得被派生为 merchant_admin（越权面）；商户/平台保持现状。
		if level == OrgLevelSite || level == OrgLevelFranchise {
			return RoleSiteAdmin
		}
		return RoleMerchantAdmin
	case IAMRoleAdmin:
		if level == OrgLevelSite || level == OrgLevelFranchise {
			return RoleSiteAdmin
		}
		if level == OrgLevelNamespace {
			return RoleNamespaceAdmin
		}
		return RoleMerchantAdmin
	case IAMRoleStaff:
		if level == OrgLevelMerchant || level == OrgLevelNamespace {
			return RoleMerchantStaff
		}
		return RoleSiteMember
	case IAMRoleRepairTechnician:
		return RoleRepairTechnician
	default:
		return ""
	}
}
