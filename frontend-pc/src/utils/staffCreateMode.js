// #2766：人员管理「创建员工」的创建类型 / 归属派生（单一出口，node --test 可覆盖）。
//
// 背景：`/staff` 的创建表单在 #2390/#2401 之后只剩「商户直属员工」一种口径
// （payload 硬编码 `user_type: 'merchant_direct'`）。商户管理员（oid = 商户根组织）
// 走这条路没问题；但网点管理员（oid = 网点组织）绑定商户根组织会被 IAM 的可见
// 范围过滤以 404 拒绝（父组织不在 `oid + 子孙` 内）→ 500 + 孤儿账号。
//
// 因此创建类型必须按后端权威的 `business_role` 派生，而不是写死：
//   - site_admin  → 本网点员工（`site_staff`），归属网点锁定为 `/users/me.site_id`
//   - site_member → 同上，但该角色没有创建权限，前端直接阻断（fail-closed）
//   - 其余/未知   → 商户直属员工（`merchant_direct`），保持 #2390 既有口径
//
// 本模块只做纯计算：不发请求、不读 localStorage（角色由调用方传入）。

/** 无归属网点：`site_admin` 的 `site_id` 为空时阻断提交（Decision Lock D5）。 */
export const STAFF_CREATE_BLOCKED_NO_SITE = 'no-site'

/** 角色无创建权限：`site_member` 不得创建员工（与后端 sys_perm bit17 门控对齐）。 */
export const STAFF_CREATE_BLOCKED_ROLE = 'role'

const SITE_STAFF = 'site_staff'
const MERCHANT_DIRECT = 'merchant_direct'

function trimmedString(value) {
  return typeof value === 'string' ? value.trim() : ''
}

// 只把「明确的网点角色」判为网点路径；空值/未知值保持 #2390 的商户直属员工
// 口径（Plan §3.3「其它/未知 → merchant_direct」）。
// 注意：这里刻意不用 `normalizeBusinessRole` 的默认回落值——它对未知值回落
// `site_member`（最小权限），会把「角色未知」误判成网点路径并在页面上直接阻断
// 提交，与 #2390 的既有可用性冲突；越权面由后端可见组织守卫兜底（#2766 D1）。
function normalizedRole(raw) {
  if (typeof raw !== 'string') return ''
  return raw.trim().toLowerCase()
}

/**
 * 派生当前操作者的「创建员工」模式。
 *
 * @param {{ businessRole?: unknown, siteId?: unknown }} [input]
 * @returns {{ userType: 'site_staff'|'merchant_direct', requiresSite: boolean, siteId: string, blockedReason: ''|'no-site'|'role' }}
 */
export function resolveStaffCreateMode({ businessRole, siteId } = {}) {
  const role = normalizedRole(businessRole)
  const normalizedSiteId = trimmedString(siteId)

  if (role === 'site_member') {
    return {
      userType: SITE_STAFF,
      requiresSite: true,
      siteId: normalizedSiteId,
      blockedReason: STAFF_CREATE_BLOCKED_ROLE,
    }
  }

  if (role === 'site_admin') {
    return {
      userType: SITE_STAFF,
      requiresSite: true,
      siteId: normalizedSiteId,
      blockedReason: normalizedSiteId ? '' : STAFF_CREATE_BLOCKED_NO_SITE,
    }
  }

  return { userType: MERCHANT_DIRECT, requiresSite: false, siteId: '', blockedReason: '' }
}

/**
 * 组装 `POST /users` 的请求体。
 *
 * 契约（#2766）：
 * - `user_type` 只由 `mode.userType` 决定，调用方不得覆盖；
 * - `requiresSite` 时带上 `site_id`（优先 mode 的锁定网点，其次表单值），否则删除；
 * - `username` / `email` 去空格，`email` 为空则删除（不得发空串）；
 * - `autoGenerate` 时删除 `password`（后端生成一次性密码）。
 *
 * @param {Record<string, unknown>} [values] 表单值
 * @param {{ userType?: string, requiresSite?: boolean, siteId?: string }} [mode]
 * @param {{ autoGenerate?: boolean, forcePasswordChange?: boolean }} [options]
 * @returns {Record<string, unknown>}
 */
export function buildStaffCreatePayload(values = {}, mode = {}, options = {}) {
  const { autoGenerate = true, forcePasswordChange = true } = options
  const userType = mode.userType === SITE_STAFF ? SITE_STAFF : MERCHANT_DIRECT
  const payload = {
    ...values,
    user_type: userType,
    auto_generate: autoGenerate === true,
    force_password_change: forcePasswordChange === true,
  }

  const username = trimmedString(values.username)
  if (username) payload.username = username

  const email = trimmedString(values.email)
  if (email) payload.email = email
  else delete payload.email

  if (autoGenerate) delete payload.password

  if (userType === SITE_STAFF) {
    const siteId = trimmedString(mode.siteId) || trimmedString(values.site_id)
    if (siteId) payload.site_id = siteId
  } else {
    delete payload.site_id
  }

  return payload
}
