// #2934 / #3122：`/staff` 人员管理入口的派生 + 「添加成员」申请 payload（单一出口，
// `node --test` 可覆盖）。
//
// Owner 裁定（#2934 / #3122）：
//   - 网点管理员（site_admin）**不能直接创建员工/账户**，只能「添加成员」（填写成员
//     基本信息 + 角色）→ 商户管理员审批 → 审批通过即建号（O-06）；
//   - 商户管理员（merchant_admin）保留「直接创建员工」（商户直属员工 + 网点成员）。
//
// 因此 `/staff` 的卡片操作区必须按 business_role 派生三类入口：
//   canCreateStaff    「创建员工」「批量导入」（后端 POST /users、
//                     POST /admin/bulk-import/accounts 对 site_admin 返回 403/40301）
//   canManageOwnSite  「网点成员管理」（Modal 内嵌 SiteMemberManagement，归属网点锁定
//                     `/users/me.site_id`；不依赖 sys_perm bit10 / `/organization/sites`）
//   canApplyJoin      「添加成员（原「申请加入」）」（提交 POST /sites/:id/members/apply
//                     → pending_approval → 商户管理员审批即建号）
//
// 本模块只做纯计算：不发请求、不读 localStorage、不 import 组件。

/** 添加成员的默认角色（与后端 `normalizeRole` 缺省一致）。 */
export const DEFAULT_APPLY_ROLE = 'site_member'

const NO_ENTRIES = Object.freeze({ canCreateStaff: false, canManageOwnSite: false, canApplyJoin: false })

function normalizedRole(raw) {
  if (typeof raw !== 'string') return ''
  return raw.trim().toLowerCase()
}

function trimmedString(value) {
  return typeof value === 'string' ? value.trim() : ''
}

/**
 * 派生当前操作者可见的人员管理入口。
 *
 * | business_role | canCreateStaff | canManageOwnSite | canApplyJoin |
 * |---------------|:--:|:--:|:--:|
 * | merchant_admin / system_admin / platform_staff | ✅ | ❌ | ❌ |
 * | site_admin | ❌ | ✅ | ✅ |
 * | site_member | ❌ | ❌ | ❌ |
 * | 未知 / 空 | ✅ | ❌ | ❌ |
 *
 * 未知/空保持「可创建」是 Decision Lock D5：`/users/me` 抖动时不得把商户管理员一并
 * 锁死；后端角色守卫（403/40301）是权威，前端只负责入口可见性。
 *
 * @param {unknown} businessRole
 * @returns {{ canCreateStaff: boolean, canManageOwnSite: boolean, canApplyJoin: boolean }}
 */
export function resolveSiteMemberEntries(businessRole) {
  const role = normalizedRole(businessRole)

  if (role === 'site_admin') {
    return { canCreateStaff: false, canManageOwnSite: true, canApplyJoin: true }
  }
  if (role === 'site_member') {
    return { ...NO_ENTRIES }
  }
  // merchant_admin / system_admin / platform_staff / 未知 / 空
  return { canCreateStaff: true, canManageOwnSite: false, canApplyJoin: false }
}

/**
 * 组装 `POST /sites/:id/members/apply` 的请求体（#3122 结构化口径）。
 *
 * 契约（backend/handlers/member_invite_2114.go::ApplySiteMembership）：
 * `{ name, username, email?, phone, position?, bio?, role, note? }`——姓名 / 登录名 /
 * 手机号必填；可选字段空串**省略**（不提交空串）；角色缺省 `DEFAULT_APPLY_ROLE`。
 * 不再产出 `identifier`（#3122：账户唯一性改由 username / phone / email 三字段预检）。
 * 申请表不含密码（Decision Lock D2：密码在审批阶段由商户管理员设置）。
 *
 * @param {{ name?: unknown, username?: unknown, email?: unknown, phone?: unknown,
 *           position?: unknown, bio?: unknown, role?: unknown, note?: unknown }} [values]
 * @returns {{ name: string, username: string, email?: string, phone: string,
 *             position?: string, bio?: string, role: string, note?: string }}
 */
export function buildSiteApplyPayload(values = {}) {
  const name = trimmedString(values.name)
  const username = trimmedString(values.username)
  const email = trimmedString(values.email)
  const phone = trimmedString(values.phone)
  const position = trimmedString(values.position)
  const bio = trimmedString(values.bio)
  const role = trimmedString(values.role) || DEFAULT_APPLY_ROLE
  const note = trimmedString(values.note)

  const payload = { name, username }
  if (email) payload.email = email
  payload.phone = phone
  if (position) payload.position = position
  if (bio) payload.bio = bio
  payload.role = role
  if (note) payload.note = note
  return payload
}
