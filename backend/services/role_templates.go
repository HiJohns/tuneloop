package services

import (
	"errors"
	"fmt"
	"strings"
)

type RoleTemplate struct {
	Name         string   `json:"name"`
	SysPermBits  []int    `json:"sys_perm_bits"`
	CusPermCodes []string `json:"cus_perm_codes"`
	Description  string   `json:"description"`
}

var AllRoleTemplates = map[string]RoleTemplate{
	"namespace_admin": {
		Name:         "命名空间管理员",
		SysPermBits:  []int{5, 6, 7, 8, 9, 15, 16, 17, 18, 19},
		CusPermCodes: []string{"category:manage", "attribute:manage", "banner:manage", "mall_image:manage", "rebate:manage", "promo:manage", "points:manage", "membership:manage"},
		Description:  "命名空间管理员，管理平台配置（分类/属性/轮播图/商城图片/返点/折扣/点数/会员等级）",
	},
	"sys_admin": {
		Name:         "系统管理员",
		SysPermBits:  []int{5, 6, 7, 8, 9, 15, 16, 17, 18, 19},
		CusPermCodes: []string{"category:manage", "attribute:manage", "banner:manage", "mall_image:manage", "rebate:manage", "promo:manage", "points:manage", "membership:manage"},
		Description:  "TuneLoop 系统管理员，管理商户、人员与商城图片",
	},
	"merchant_admin": {
		Name:        "商户管理员",
		SysPermBits: []int{10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29},
		CusPermCodes: []string{
			"instrument:create", "instrument:read", "instrument:update", "instrument:delete", "instrument:price", "instrument:price_config",
			"instrument:maintain",
			"repair:read", // #2129：PC 服务单列表（商户管理员）
			"repair:start", "repair:complete", "repair:accept",
			"instrument:media_upload", "instrument:media_display", "instrument:media_delete",
			"order:create", "order:read", "order:update", "order:cancel",
			"appeal:create", "appeal:read", "appeal:handle",
			"audit_log:read",
			"promo:manage", "points:manage",
			"member:invite", // #2114 邀请非本商户成员加入 + 审批网点申请
		},
		Description: "商户级管理权限，全部业务权限",
	},
	"site_admin": {
		Name:        "网点管理员",
		SysPermBits: []int{15, 16, 17},
		CusPermCodes: []string{
			"instrument:create", "instrument:read", "instrument:update", "instrument:delete", "instrument:price", "instrument:maintain",
			"repair:read", // #2229：网点管理员查看/转派本商户维修服务单（PC /repair/requests）
			"repair:start", "repair:complete", "repair:accept",
			"instrument:media_upload", "instrument:media_display", "instrument:media_delete",
			"order:create", "order:read", "order:update", "order:cancel", "order:amount_edit",
			"appeal:read", "appeal:handle",
			"audit_log:read",
			"promo:override", "points:manage",
		},
		Description: "网点管理权限",
	},
	"site_member": {
		Name:         "网点员工",
		SysPermBits:  []int{},
		CusPermCodes: []string{"instrument:create", "instrument:read", "instrument:update", "instrument:delete", "instrument:maintain", "repair:start", "repair:complete", "repair:accept", "instrument:media_upload", "instrument:media_delete", "order:create", "order:read", "order:update", "order:amount_edit", "audit_log:read"},
		Description:  "网点员工基础权限",
	},
	"merchant_staff": {
		Name:         "商户直属员工",
		SysPermBits:  []int{},
		CusPermCodes: []string{"instrument:create", "instrument:read", "instrument:update", "instrument:delete", "instrument:maintain", "repair:read", "repair:start", "repair:complete", "repair:accept", "instrument:media_upload", "instrument:media_delete", "order:create", "order:read", "order:update", "audit_log:read"},
		Description:  "商户直属员工（不挂靠网点；含看维修服务单 repair:read，#2129）",
	},
	"repair_technician": {
		Name:         "维修师傅",
		SysPermBits:  []int{},
		CusPermCodes: []string{"instrument:read", "instrument:maintain", "repair:start", "repair:complete"},
		Description:  "维修权限",
	},
	"customer": {
		Name:         "顾客",
		SysPermBits:  []int{},
		CusPermCodes: []string{},
		Description:  "顾客基础权限（所有权模型，不依赖 cus_perm）",
	},
}

var CustomRoleTemplates = map[string]RoleTemplate{
	"repair_technician": {
		Name:         "维修师傅",
		SysPermBits:  []int{},
		CusPermCodes: []string{"instrument:read", "instrument:maintain", "repair:start", "repair:complete"},
		Description:  "维修权限",
	},
}

func GetRoleTemplate(code string) (RoleTemplate, bool) {
	t, ok := AllRoleTemplates[code]
	return t, ok
}

func ValidateRoleTemplate(code string) error {
	if _, ok := AllRoleTemplates[code]; !ok {
		validNames := make([]string, 0, len(AllRoleTemplates))
		for _, v := range AllRoleTemplates {
			validNames = append(validNames, v.Name)
		}
		return fmt.Errorf("invalid role_template '%s', valid values: %s", code, strings.Join(validNames, ", "))
	}
	return nil
}

var BusinessRoleMapping = map[string]string{
	"merchant_admin":    "tenant_admin",
	"site_admin":        "organization_admin",
	"site_member":       "user",
	"repair_technician": "repair_technician",
}

// IAM 关系角色（organization relation role）。
//
// beaconiam 只识别 OWNER / ADMIN / STAFF（`roleToPermission` 映射到权限位）与 `member`
// （零权限影子：`resolveUserOrg` 跳过它、`permission_calc` 归零 cus_perm）。
// `staff` / `repair_technician` / `merchant_staff` / `site_member` 等属于**客户角色**
// （customer role / functional_roles），不得写入 `user_org_relations.role`（#3257）。
const (
	IAMRoleOwner = "OWNER"
	IAMRoleAdmin = "ADMIN"
	IAMRoleStaff = "STAFF"
	// IAMRoleMember 是合法的零权限影子关系角色（#3257 D1）：显式登记「在组织内、
	// 不产生组织权限、不可作为登录上下文」，因此也不承载技师等业务身份。
	IAMRoleMember = "member"
	// IAMRoleRepairTechnician 仅保留**存量读兼容**：历史数据里存在
	// `user_org_relations.role = 'repair_technician'` 的行，`role_derive.go` 仍需识别。
	// 它**不是**关系角色，禁止写入（写侧白名单已移除，#3257）。
	IAMRoleRepairTechnician = "repair_technician"
)

// IAMRelationRoles 是合法的 IAM 关系角色白名单——写侧唯一合法集合，恰好 4 个值。
// 写入 IAM 前必须落在集合内；判定唯一实现是 `ResolveIAMRelationRole`。
var IAMRelationRoles = map[string]struct{}{
	IAMRoleOwner:  {},
	IAMRoleAdmin:  {},
	IAMRoleStaff:  {},
	IAMRoleMember: {},
}

// ToIAMRole 把 tuneloop 的业务角色/角色模板码映射为 IAM 关系角色（#2467/#2466/#3257）。
//
// 注意：这是**映射**而非**校验**——未知码返回空串（fail-closed），由写入口
// `ResolveIAMRelationRole` 统一拒绝，因此调用点不要自行兜底默认值。
//
// #3257 D2：技师身份只写 `functional_roles`（`repair_technician`），关系角色取 `STAFF`
// ——技师链路依赖 JWT `tid`/`oid` 与 `cus_perm`，`member` 会跳过登录上下文并归零 cus_perm，
// 导致「接手/开始/完成维修」直接 404。
func ToIAMRole(tuneloopCode string) string {
	switch tuneloopCode {
	case "merchant_admin":
		return IAMRoleOwner
	case "site_admin":
		return IAMRoleAdmin
	case "site_member":
		return IAMRoleStaff
	case "merchant_staff":
		return IAMRoleStaff // #2129：商户直属员工 → 商户组织 STAFF 关系
	// 技师与各类「成员级」业务码（含商户默认邀请码 `member`/`merchant_member`/`user`
	// 与历史空值）只承载 STAFF 关系；业务身份由功能角色模板表达（#3257 D2）。
	case "repair_technician", "member", "merchant_member", "user", "":
		return IAMRoleStaff
	default:
		return ""
	}
}

// ErrInvalidIAMRelationRole 表示调用方给出的关系角色不在写侧白名单内（#3257 D3）。
var ErrInvalidIAMRelationRole = errors.New("invalid iam relation role")

// ResolveIAMRelationRole 校验并返回规范 IAM 关系角色（写侧唯一判定，fail-closed）。
//
// 与已删除的旧「归一化」helper 的差别（#3257）：白名单外的输入**不再**静默降级成
// STAFF——静默降级会把客户角色（`staff` / `repair_technician` / `site_member` …）当作
// 关系角色写进 `user_org_relations.role`，让该列的语义不可判定（#3054 存量 5 行）。
// 现在只接受规范形式（trim 后**逐字**匹配 OWNER / ADMIN / STAFF / member），大小写敏感；
// 其余（含空串、业务码）返回 `ErrInvalidIAMRelationRole`。
func ResolveIAMRelationRole(role string) (string, error) {
	code := strings.TrimSpace(role)
	if _, ok := IAMRelationRoles[code]; ok {
		return code, nil
	}
	return "", fmt.Errorf("%w: %q", ErrInvalidIAMRelationRole, role)
}

func GetBusinessRole(roleTemplate string) string {
	role, ok := BusinessRoleMapping[roleTemplate]
	if !ok {
		return ""
	}
	return role
}

func ComputeSysPermBitmap(bits []int) int64 {
	var result int64
	for _, b := range bits {
		if b >= 0 && b < 64 {
			result |= 1 << b
		}
	}
	return result
}

func ComputeCusPermBitmap(codes []string, registry *PermissionRegistry) int64 {
	var result int64
	for _, code := range codes {
		bit := registry.GetCusPermBit(code)
		if bit >= 0 {
			result |= 1 << bit
		}
	}
	return result
}

func ComputeCusPermBitmapExt(codes []string, getBit func(string) int) (int64, []byte) {
	var cusPerm int64
	var cusPermExt []byte
	for _, code := range codes {
		bit := getBit(code)
		if bit >= 0 && bit < 64 {
			cusPerm |= 1 << bit
		} else if bit >= 64 {
			extIndex := (bit - 64) / 8
			extOffset := (bit - 64) % 8
			for len(cusPermExt) <= extIndex {
				cusPermExt = append(cusPermExt, 0)
			}
			cusPermExt[extIndex] |= (1 << extOffset)
		}
	}
	return cusPerm, cusPermExt
}

func GetRoleTemplateSysPerm(roleCode string) int64 {
	t, ok := AllRoleTemplates[roleCode]
	if !ok {
		return 0
	}
	return ComputeSysPermBitmap(t.SysPermBits)
}

func GetRoleTemplateCusPerm(roleCode string, registry *PermissionRegistry) int64 {
	t, ok := AllRoleTemplates[roleCode]
	if !ok {
		return 0
	}
	return ComputeCusPermBitmap(t.CusPermCodes, registry)
}

func GetAllValidRoleTemplateCodes() []string {
	codes := make([]string, 0, len(AllRoleTemplates)+len(CustomRoleTemplates))
	for k := range AllRoleTemplates {
		codes = append(codes, k)
	}
	for k := range CustomRoleTemplates {
		codes = append(codes, k)
	}
	return codes
}
