// #2393：成员详情承载维修师档案的纯函数出口（node --test 可覆盖）。
//
// 四件事各有唯一判定：
//   1. 经验 JSON 解析（数组/JSON 字符串/坏输入）；
//   2. 专长提交结构（过滤空 craft、年限归一）；
//   3. 按 user_id 选中 1:1 档案（兼容历史档案，不做迁移）；
//   4. 成员详情页的查看/编辑权限矩阵（角色 × 成员状态 × 档案状态）。
//
// 本模块只做纯计算：不发请求、不读 localStorage、不 import 组件。

function normalizedRole(raw) {
  return typeof raw === 'string' ? raw.trim().toLowerCase() : ''
}

/**
 * 解析 `technician_profiles.experience`（数组 / JSON 字符串 / 非法输入）。
 * @param {unknown} raw
 * @returns {Array<Record<string, unknown>>}
 */
export function parseExperience(raw) {
  if (!raw) return []
  if (Array.isArray(raw)) return raw
  if (typeof raw !== 'string') return []
  try {
    const parsed = JSON.parse(raw)
    return Array.isArray(parsed) ? parsed : []
  } catch {
    return []
  }
}

/**
 * 表单专长行 → 提交给后端的 `experience` 数组。
 * @param {unknown} items
 * @returns {Array<{ craft: string, years: number }>}
 */
export function buildExperiencePayload(items) {
  if (!Array.isArray(items)) return []
  return items
    .filter((item) => item && typeof item.craft === 'string' && item.craft.trim() !== '')
    .map((item) => ({ craft: item.craft.trim(), years: Number(item.years) || 0 }))
}

/**
 * 从列表中按 user_id 选中 1:1 档案；无匹配返回 null。
 * @param {unknown} rows
 * @param {unknown} userId
 * @returns {Record<string, unknown>|null}
 */
export function pickTechnicianProfile(rows, userId) {
  if (!Array.isArray(rows) || userId === undefined || userId === null || userId === '') return null
  const target = String(userId)
  const found = rows.find((row) => row && String(row.user_id) === target)
  return found || null
}

/**
 * 成员详情页是否允许查看/读取维修师档案（避免 site_admin/site_member 触发 403 噪音）。
 * merchant_admin 与平台只读角色（system_admin/platform_staff）为真。
 * @param {unknown} role
 * @returns {boolean}
 */
export function canViewTechnicianProfileOnStaffPage(role) {
  const r = normalizedRole(role)
  return r === 'merchant_admin' || r === 'system_admin' || r === 'platform_staff'
}

/**
 * 成员详情页是否允许编辑/补录维修师档案。
 * 仅 merchant_admin 且成员 active 且档案（如存在）active。
 * @param {unknown} role
 * @param {unknown} memberStatus
 * @param {unknown} profileStatus
 * @returns {boolean}
 */
export function canEditTechnicianProfileOnStaffPage(role, memberStatus, profileStatus) {
  if (normalizedRole(role) !== 'merchant_admin') return false
  if (normalizedRole(memberStatus) !== 'active') return false
  if (profileStatus !== undefined && profileStatus !== null && profileStatus !== '') {
    return normalizedRole(profileStatus) === 'active'
  }
  return true
}
