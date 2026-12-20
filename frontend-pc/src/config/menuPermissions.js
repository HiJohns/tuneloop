// MenuPermission: standardized menu visibility rules
// sys_perm bits (0-24) defined by BeaconIAM, see backend/middleware/permissions.go
// cus_perm codes registered by TuneLoop with IAM
import { INVENTORY_MANAGER_ROLES, REPAIR_TECHNICIAN_ROLE, REPAIR_STAFF_ROLE_CODES } from '../utils/businessRole.js'

const SysPermBits = {
  Admin: 0,	// namespace_admin super-admin bit
  namespace_view: 0,
  namespace_list: 1,
  namespace_create: 2,
  namespace_update: 3,
  namespace_delete: 4,
  tenant_view: 5,
  tenant_list: 6,
  tenant_create: 7,
  tenant_update: 8,
  tenant_delete: 9,
  organization_view: 10,
  organization_list: 11,
  organization_create: 12,
  organization_update: 13,
  organization_delete: 14,
  user_view: 15,
  user_list: 16,
  user_create: 17,
  user_update: 18,
  user_delete: 19,
  role_view: 20,
  role_list: 21,
  role_create: 22,
  role_update: 23,
  role_delete: 24,
  'permission:view': 25,
  'permission:list': 26,
  'permission:create': 27,
  'permission:update': 28,
  'permission:delete': 29,
}

// #3516: permission bitmaps use bits up to 63. JS bitwise operators are 32-bit
// and shift counts are taken mod 32, so `1 << 32 === 1` would alias bit 32 to
// bit 0. Use arithmetic (or BigInt) for bit >= 31.
function hasPermissionBit(permValue, bit) {
  if (!Number.isFinite(permValue) || !Number.isFinite(bit) || bit < 0 || bit > 52) return false
  const value = Math.trunc(permValue)
  if (bit < 31) return (value & (1 << bit)) !== 0
  return Math.floor(value / Math.pow(2, bit)) % 2 === 1
}

function checkPermission(perm, sysPerm, cusPerm, cusPermMapping, userInfo) {
  if (!perm) return true
  const { sysPermBits, cusPermCodes, requireAll, requireAllGroups, businessRoles, functionalRoles, excludeSystemRoles } = perm
  if (excludeSystemRoles === true) {
    const info = userInfo && typeof userInfo === 'object' ? userInfo : {}
    const rawRoles = Array.isArray(info.roles)
      ? info.roles
      : (Array.isArray(info.fn_roles) ? info.fn_roles : [])
    const roleCodes = rawRoles
      .filter(item => typeof item === 'string')
      .map(item => item.trim().toLowerCase())
    if (isSystemLevelRole(info) || roleCodes.includes('namespace_admin') || roleCodes.includes('sys_admin')) {
      return false
    }
  }
  const hasSysBits = Array.isArray(sysPermBits) && sysPermBits.length > 0
  const hasCusCodes = Array.isArray(cusPermCodes) && cusPermCodes.length > 0
  const hasBusinessRoles = Array.isArray(businessRoles) && businessRoles.length > 0
  const hasFunctionalRoles = Array.isArray(functionalRoles) && functionalRoles.length > 0
  if (!hasSysBits && !hasCusCodes && !hasBusinessRoles && !hasFunctionalRoles) return true

  let sysMatch = false
  let cusMatch = false

  if (hasSysBits) {
    sysMatch = sysPermBits.some(bit => hasPermissionBit(sysPerm, bit))
  }

  if (hasCusCodes) {
    cusMatch = cusPermCodes.some(code => {
      const bit = cusPermMapping[code]
      if (bit === undefined || bit < 0) return false
      return hasPermissionBit(cusPerm, bit)
    })
  }

  // #2546 D13：业务角色（如商户管理员）命中即放行，与 sys/cus 为 OR 关系。
  // 仅写 businessRoles 的条目不会再「无条件放行」给所有登录用户。
  if (hasBusinessRoles) {
    const businessRole = userInfo && userInfo.businessRole
    if (businessRole && businessRoles.includes(businessRole)) return true
  }

  // #3656：JWT 功能角色（user_info.roles，后端 fn_roles）命中即放行，OR 语义；
  // 仅写 functionalRoles 且未命中仍 fail-closed。
  if (hasFunctionalRoles) {
    const rawRoles = userInfo && Array.isArray(userInfo.roles)
      ? userInfo.roles
      : (userInfo && Array.isArray(userInfo.fn_roles) ? userInfo.fn_roles : [])
    const roleCodes = rawRoles
      .filter(item => typeof item === 'string')
      .map(item => item.trim().toLowerCase())
    if (roleCodes.some(code => functionalRoles.map(r => String(r).trim().toLowerCase()).includes(code))) {
      return true
    }
  }

  if (!hasSysBits && !hasCusCodes) return false // 只有 businessRoles/functionalRoles，且未命中
  if (requireAll || requireAllGroups) return sysMatch && cusMatch
  if (hasSysBits && hasCusCodes) return sysMatch || cusMatch
  if (hasSysBits) return sysMatch
  return cusMatch
}

function isNamespaceAdmin(roles) {
  return Array.isArray(roles) && (roles.includes('namespace_admin') || roles.includes('sys_admin'))
}

// #3123：维修师档案 = **商户级人员管理**（technician_profiles.tenant_id = 商户 org），
// 权限码为人员域 `member:invite`（bit 30；商户管理员默认持有，site_admin/site_member 不含）。
// 菜单项（App.jsx 的 menuConfig）与路由守卫（ProtectedRoute）**共用**该常量，
// 禁止两处各写一份字面量（否则日后必然漂移：菜单隐藏了但 URL 直输仍能进）。
const TECHNICIAN_PROFILES_PERMISSION = { cusPermCodes: ['member:invite'] }

// #3428 担保协议审核：权限位 `order:update`（与后端 authRequired 组的
// RequireCusPerm("order:update") 一致）。菜单项与路由守卫共用该常量。
const AGREEMENT_REVIEW_PERMISSION = { cusPermCodes: ['order:update'] }

// #3427 担保协议模板管理：平台级配置位 `banner:manage`（与后端
// RequireCusPerm("banner:manage") 一致）。菜单项与路由守卫共用该常量。
const AGREEMENT_TEMPLATE_PERMISSION = { cusPermCodes: ['banner:manage'] }

// #3568 库存监控：仅库存管理角色（merchant_admin / site_admin）可见/可进入。
// 菜单项与路由守卫共用该常量，角色白名单只在 businessRole.js 定义一次。
const INVENTORY_STOCK_PERMISSION = { businessRoles: [...INVENTORY_MANAGER_ROLES] }

// #3516 待支付订单金额修改：权限位 `order:amount_edit`（与后端
// RequireCusPermStrict("order:amount_edit") 一致）。组件不得散写字面量。
const ORDER_AMOUNT_EDIT_PERMISSION = { cusPermCodes: ['order:amount_edit'] }

// #3656 Rev3 维修管理 `/repair/requests`：菜单/面包屑唯一常量（Owner 2026-12-20 口径）。
const REPAIR_MENU_LABEL = '维修管理'
const REPAIR_ROUTE_TITLE = '维修管理'

// #3656 Rev3：菜单项与路由守卫共用同一常量；角色矩阵唯一判据为当前组织功能角色
// / 业务角色；平台/系统管理员显式排除（excludeSystemRoles）。
const REPAIR_LIST_PERMISSION = {
  functionalRoles: [REPAIR_TECHNICIAN_ROLE, ...REPAIR_STAFF_ROLE_CODES],
  businessRoles: ['merchant_admin', 'site_admin'],
  excludeSystemRoles: true,
}

// #2008: 系统级角色判定（与后端 middleware.isSystemLevelRole 对齐）——
// system_admin / platform_staff 对 cus_perm 门控路由全量放行。
function isSystemLevelRole(userInfo) {
  const br = userInfo && userInfo.businessRole
  return br === 'system_admin' || br === 'platform_staff'
}

function getNamespaceAdminMenuKeys() {
  // system_admin 的「治理菜单」（不灌入经营菜单）；#2008 增补 /appeals（治理视图「待处理申诉」入口）
  return ['/', '/merchants', '/system/audit-logs', '/appeals',
    '/instruments/categories', '/instruments/properties',
    '/system/banners', '/system/content-edit', '/system/membership-levels', '/system/membership-handbook']
}

export {
  SysPermBits,
  TECHNICIAN_PROFILES_PERMISSION,
  AGREEMENT_REVIEW_PERMISSION,
  AGREEMENT_TEMPLATE_PERMISSION,
  INVENTORY_STOCK_PERMISSION,
  ORDER_AMOUNT_EDIT_PERMISSION,
  REPAIR_MENU_LABEL,
  REPAIR_ROUTE_TITLE,
  REPAIR_LIST_PERMISSION,
  checkPermission,
  isNamespaceAdmin,
  isSystemLevelRole,
  getNamespaceAdminMenuKeys,
}
