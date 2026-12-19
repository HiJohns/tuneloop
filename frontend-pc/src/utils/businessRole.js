// #2686 D1/D2：business_role 的唯一权威是后端 `middleware.GetBusinessRole`
// （经 `GET /api/users/me` 的 `data.business_role` 暴露）。
//
// 前端**不得**再用本地线索推导业务角色：
// - `tid === oid`：商户直属员工（IAM 角色 STAFF/WORKER）的 org_id 就是商户根
//   组织，该特征对他们恒成立 → 会被误升格为 merchant_admin（#2681 前科）；
// - `roles.includes('namespace_admin')`：JWT 只表达权限位与身份，不含业务角色。
//
// 本模块是「业务角色」的唯一判据：归一化、徽标文案、缓存读写、管理员判定。

/** localStorage key（与历史实现保持同一 key，避免升级后徽标闪断）。 */
export const BUSINESS_ROLE_STORAGE_KEY = 'user_business_role'

/** #3656：维修师功能角色码（JWT `fn_roles` / `user_info.roles` 中的值）。 */
export const REPAIR_TECHNICIAN_ROLE = 'repair_technician'

/** #3656：维修列表可见的店员功能角色码（JWT `fn_roles` / `user_info.roles`）。 */
export const REPAIR_STAFF_ROLE_CODES = Object.freeze([
  'site_member',
  'site_admin',
  'merchant_staff',
  'merchant_admin',
])

/** 后端可能返回的业务角色全集（`middleware` 常量 + 派生角色）。 */
export const BUSINESS_ROLES = Object.freeze([
  'system_admin',
  'merchant_admin',
  'site_admin',
  'site_member',
  'platform_staff',
  REPAIR_TECHNICIAN_ROLE,
  'customer',
])

const BUSINESS_ROLE_SET = new Set(BUSINESS_ROLES)

/** 最小权限兜底：缓存缺失/损坏或后端返回未知值时使用，永不升格为管理员。 */
export const DEFAULT_BUSINESS_ROLE = 'site_member'

/**
 * 归一化业务角色：仅接受 BUSINESS_ROLES 内的值，其余一律回落（默认 site_member）。
 * @param {unknown} raw 原始值（后端 business_role / localStorage 缓存）
 * @param {string} [fallback] 兜底值，必须是合法角色，否则仍取 DEFAULT_BUSINESS_ROLE
 * @returns {string} 合法业务角色
 */
export function normalizeBusinessRole(raw, fallback = DEFAULT_BUSINESS_ROLE) {
  const safeFallback = BUSINESS_ROLE_SET.has(fallback) ? fallback : DEFAULT_BUSINESS_ROLE
  if (typeof raw !== 'string') return safeFallback
  const value = raw.trim().toLowerCase()
  return BUSINESS_ROLE_SET.has(value) ? value : safeFallback
}

/**
 * 是否商户管理员。只有权威值 merchant_admin 为真；system_admin / site_admin
 * 都不等价于商户管理员（各自有独立语义）。
 * @param {unknown} role
 * @returns {boolean}
 */
export function isMerchantAdminRole(role) {
  return normalizeBusinessRole(role) === 'merchant_admin'
}

/**
 * 批量定价入口可见的业务角色白名单。
 *
 * 与后端 `PUT /api/instruments/batch-pricing` 的
 * `RequireRole("ADMIN", "OWNER", "site_admin")` 对偶（#2710 D2/D4）：
 * - `merchant_admin`（OWNER/ADMIN @ 商户根）与 `site_admin`（ADMIN @ 网点）可批量定价；
 * - `system_admin`（NAMESPACE_ADMIN）不在后端白名单内，且其 JWT 无租户作用域，
 *   放行按钮只会得到必 403 / 必 0 条更新的死路 → 一并隐藏（#2710 D3）。
 */
export const INVENTORY_MANAGER_ROLES = Object.freeze(['merchant_admin', 'site_admin'])

/**
 * businessRole 是否属于库存监控管理角色（前端展示面唯一判据，#3568）。
 *
 * 未知/空值一律回落 `site_member` → `false`（fail-closed，不得默认可见）。
 * @param {unknown} role
 * @returns {boolean}
 */
export function isInventoryManagerRole(role) {
  return INVENTORY_MANAGER_ROLES.includes(normalizeBusinessRole(role))
}

export const BATCH_PRICING_ROLES = INVENTORY_MANAGER_ROLES

/**
 * businessRole 是否可进入批量定价（前端展示面唯一判据）。
 *
 * 未知/空值一律回落 `site_member` → `false`（fail-closed，不得默认可见）。
 * @param {unknown} role
 * @returns {boolean}
 */
export function canBatchPriceRole(role) {
  return isInventoryManagerRole(role)
}

/**
 * 顶栏徽标文案（保持既有用户可见文案，不随本单改变）。
 * @param {unknown} role
 * @returns {string}
 */
export function businessRoleLabel(role) {
  switch (normalizeBusinessRole(role)) {
    case 'system_admin':
      return '命名空间管理员'
    case 'merchant_admin':
    case 'site_admin':
      return '管理员'
    case 'repair_technician':
      return '维修师傅'
    default:
      return '员工'
  }
}

/**
 * 读取缓存业务角色（缺省 site_member，最小权限）。
 * @returns {string}
 */
export function readCachedBusinessRole() {
  try {
    if (typeof localStorage === 'undefined') return DEFAULT_BUSINESS_ROLE
    return normalizeBusinessRole(localStorage.getItem(BUSINESS_ROLE_STORAGE_KEY))
  } catch (e) {
    // 隐私模式 / storage 被禁用：按最小权限处理，不阻断 bootstrap。
    return DEFAULT_BUSINESS_ROLE
  }
}

/**
 * 写入缓存业务角色（归一化后写入）；返回实际写入值供调用方同步 state。
 * @param {unknown} role
 * @returns {string}
 */
export function writeCachedBusinessRole(role) {
  const normalized = normalizeBusinessRole(role)
  try {
    if (typeof localStorage !== 'undefined') {
      localStorage.setItem(BUSINESS_ROLE_STORAGE_KEY, normalized)
    }
  } catch (e) {
    // 写入失败不阻断登录：调用方仍持有内存态。
  }
  return normalized
}
