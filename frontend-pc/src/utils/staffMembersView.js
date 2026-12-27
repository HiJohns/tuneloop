// #2391（#2384 S1）：人员管理 IA 壳的纯函数出口（`node --test` 可覆盖）。
//
// 背景：`/staff` 从 `GET /api/admin/personnel` 切到聚合端点 `GET /api/staff/members`
// 后，四件事必须有**唯一判定**，否则页面/tab/URL/门控会各写一份：
//   1. 角色 → Tab 策略（D2：谁能切 Tab、默认 scope 是什么）；
//   2. `?scope=` 与策略的合并（D3：非法值回落默认，网点角色忽略该参数）；
//   3. 「创建成员」门控（D4：平台管理员在本页只读，不下发创建/批量导入/创建维修师）；
//   4. 查询参数与响应行适配（D5：`id ← user_id`、`sites[] → site_name`、身份中文标签）。
//
// 本模块只做纯计算：不发请求、不读 localStorage、不 import 组件。

import { resolveSiteMemberEntries } from './siteMemberEntry.js'

/** 直属成员（默认 Tab）。 */
export const STAFF_SCOPE_DIRECT = 'direct'
/** 全体成员。 */
export const STAFF_SCOPE_ALL = 'all'

/** 身份筛选选项（与后端 `identity=admin|staff|technician` 对齐）。 */
export const STAFF_IDENTITY_OPTIONS = Object.freeze([
  { value: 'admin', label: '管理员' },
  { value: 'staff', label: '员工' },
  { value: 'technician', label: '维修师' },
])

/** 身份码 → 中文标签（D5：`identities[]` 映射中文且去重保序）。 */
const IDENTITY_LABELS = Object.freeze({
  merchant_admin: '商户管理员',
  merchant_staff: '商户员工',
  site_admin: '网点管理员',
  site_member: '网点员工',
  repair_technician: '维修师傅',
  admin: '管理员',
  staff: '员工',
  member: '成员',
  worker: '员工',
})

function normalizedRole(raw) {
  return typeof raw === 'string' ? raw.trim().toLowerCase() : ''
}/**
 * 平台级只读角色（D4）：在本页不得下发任何创建入口。
 * @param {unknown} businessRole
 * @returns {boolean}
 */
export function isPlatformAdminRole(businessRole) {
  const role = normalizedRole(businessRole)
  return role === 'system_admin' || role === 'platform_staff'
}

/**
 * 角色 → Tab 策略（D2 表，唯一判定）。
 *
 * | business_role | tabs | defaultScope | canSwitch |
 * |---|---|---|---|
 * | merchant_admin | ✅ | direct | ✅ |
 * | system_admin / platform_staff | ✅ | direct | ✅ |
 * | site_admin / site_member | ❌ | all | ❌ |
 * | 未知 / 空 | ✅ | direct | ✅ |
 *
 * 未知/空保持「两 Tab + 直属」是 #2934 D5 的延续：`/users/me` 抖动时不得把
 * 商户管理员一并锁死成网点视图；后端可见范围守卫是权威。
 *
 * @param {unknown} businessRole
 * @returns {{ tabs: boolean, defaultScope: string, canSwitch: boolean }}
 */
export function resolveStaffScopePolicy(businessRole) {
  const role = normalizedRole(businessRole)
  if (role === 'site_admin' || role === 'site_member') {
    // 网点角色：`scope=direct` 近乎空（#2391 F7），后端已把 all 收敛到本人网点。
    return { tabs: false, defaultScope: STAFF_SCOPE_ALL, canSwitch: false }
  }
  return { tabs: true, defaultScope: STAFF_SCOPE_DIRECT, canSwitch: true }
}

/**
 * `?scope=` → 实际生效的 Tab（D3）。
 *
 * - 无 Tab 的角色忽略该参数，恒取策略默认值（`all`）；
 * - 有 Tab 的角色只接受 `direct` / `all`，缺省/非法值回落策略默认（`direct`）。
 *
 * @param {unknown} rawScope URL 上的原始值（可能是 null/''/非法串）
 * @param {{ tabs?: boolean, defaultScope?: string }} policy
 * @returns {string}
 */
export function resolveStaffScope(rawScope, policy = {}) {
  const fallback = policy.defaultScope === STAFF_SCOPE_ALL ? STAFF_SCOPE_ALL : STAFF_SCOPE_DIRECT
  if (!policy.tabs) return fallback
  const value = normalizedRole(rawScope)
  if (value === STAFF_SCOPE_DIRECT || value === STAFF_SCOPE_ALL) return value
  return fallback
}

/**
 * 「创建成员」入口门控（D4）。
 *
 * 平台管理员在本页只读（`POST /api/users` 对 `system_admin` 恒 40310）；
 * 其余角色沿用 `resolveSiteMemberEntries` 的既有判定（#2934）。
 *
 * @param {unknown} businessRole
 * @returns {boolean}
 */
export function canCreateMemberOnStaffPage(businessRole) {
  if (isPlatformAdminRole(businessRole)) return false
  // 其余角色沿用 #2934 的既有判定（`site_admin` / `site_member` 只能「申请加入」）。
  return resolveSiteMemberEntries(businessRole).canCreateStaff
}

/**
 * 「申请/邀请管理 / 直属成员管理」入口门控（D4/D8）。
 *
 * 平台管理员在本页只读（无邀请入口）；其余角色沿用 #3492 的
 * `resolveSiteMemberEntries(...).canManageInvites` 判定。
 *
 * @param {unknown} businessRole
 * @returns {boolean}
 */
export function canManageInvitesOnStaffPage(businessRole) {
  if (isPlatformAdminRole(businessRole)) return false
  return resolveSiteMemberEntries(businessRole).canManageInvites
}

function isBlank(value) {
  return value === undefined || value === null || value === ''
}

/**
 * 构造 `GET /api/staff/members` 的查询参数（唯一出口）。
 *
 * 规则：`scope` 恒有值；`identity` / `site_id` / `keyword` 空值省略；
 * `page` / `page_size` 原样保留（缺省交给后端默认值）。
 *
 * @param {{ scope?: unknown, identity?: unknown, siteId?: unknown, keyword?: unknown, page?: unknown, pageSize?: unknown }} [input]
 * @returns {Record<string, unknown>}
 */
export function buildStaffMembersQuery({
  scope,
  identity,
  siteId,
  keyword,
  page,
  pageSize,
} = {}) {
  const params = { scope: scope === STAFF_SCOPE_ALL ? STAFF_SCOPE_ALL : STAFF_SCOPE_DIRECT }

  const identityValue = normalizedRole(identity)
  if (!isBlank(identityValue)) params.identity = identityValue

  if (!isBlank(siteId)) params.site_id = siteId

  const keywordValue = typeof keyword === 'string' ? keyword.trim() : keyword
  if (!isBlank(keywordValue)) params.keyword = keywordValue

  if (!isBlank(page)) params.page = page
  if (!isBlank(pageSize)) params.page_size = pageSize

  return params
}

/**
 * `identities[]` → 中文标签（去重保序，未知码保留原值便于排查）。
 * @param {unknown} identities
 * @returns {string[]}
 */
export function identityLabels(identities) {
  const out = []
  const seen = new Set()
  const list = Array.isArray(identities) ? identities : []
  list.forEach((raw) => {
    const code = normalizedRole(raw)
    if (!code) return
    const label = IDENTITY_LABELS[code] || raw
    if (seen.has(label)) return
    seen.add(label)
    out.push(label)
  })
  return out
}

/**
 * 聚合端点行 → 页面行（D5 适配，唯一出口）。
 *
 * 关键映射：`id ← user_id`（rowKey / 编辑 / 重置密码 / 删除 / 激活全部沿用 `id`）；
 * `sites[].name` 聚合为「A、B」；`identities[]` → 中文标签；
 * `has_iam` / `attribution_missing` / `position` 透传。
 *
 * @param {Record<string, unknown>} row
 * @returns {Record<string, unknown>|null}
 */
export function toStaffMemberRow(row) {
  if (!row || typeof row !== 'object') return null
  const sites = Array.isArray(row.sites) ? row.sites : []
  const siteNames = sites
    .map((site) => (site && typeof site.name === 'string' ? site.name.trim() : ''))
    .filter(Boolean)
  const identities = Array.isArray(row.identities) ? row.identities : []
  const labels = identityLabels(identities)

  return {
    ...row,
    id: row.user_id,
    site_name: siteNames.join('、'),
    site_count: siteNames.length,
    identity_labels: labels,
    // 「未激活」/行高亮/激活按钮的唯一判据（旧数据源的 iam_sub 在新端点不存在）。
    has_iam: row.has_iam === true,
    attribution_missing: row.attribution_missing === true,
    position: typeof row.position === 'string' ? row.position : '',
    display_name: typeof row.display_name === 'string' ? row.display_name.trim() : '',
    is_technician: identities.some((code) => normalizedRole(code) === 'repair_technician'),
  }
}
