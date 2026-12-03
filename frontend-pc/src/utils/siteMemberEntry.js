// #2934：`/staff` 人员管理入口的派生（单一出口，`node --test` 可覆盖）。
//
// Owner 裁定（#2934）：
//   - 网点管理员（site_admin）**不能直接创建员工/账户**，只能「申请加入」→ 商户管理员
//     审批并发邀请 → 用户接受 → 后台完成「绑定网点 + 分配角色」（O-06）；
//   - 商户管理员（merchant_admin）保留「直接创建员工」（商户直属员工 + 网点成员）。
//
// 因此 `/staff` 的卡片操作区必须按 business_role 派生三类入口：
//   canCreateStaff    「创建员工」「批量导入」（后端 POST /users、
//                     POST /admin/bulk-import/accounts 对 site_admin 返回 403/40301）
//   canManageOwnSite  「网点成员管理」（Modal 内嵌 SiteMemberManagement，归属网点锁定
//                     `/users/me.site_id`；不依赖 sys_perm bit10 / `/organization/sites`）
//   canApplyJoin      「申请加入」（提交 POST /sites/:id/members/apply → pending_approval）
//
// 本模块只做纯计算：不发请求、不读 localStorage、不 import 组件。

/** 申请加入的默认角色（与后端 `normalizeRole` 缺省一致）。 */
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
 * 组装 `POST /sites/:id/members/apply` 的请求体。
 *
 * 契约（backend/handlers/member_invite_2114.go::ApplySiteMembership）：
 * `{ identifier, role, note }`——**没有姓名/网点字段**（网点取自路径参数，姓名在后端
 * 无对应字段；申请人=当前登录的网点管理员）。
 *
 * @param {{ phone?: unknown, email?: unknown, role?: unknown, note?: unknown }} [values]
 * @returns {{ identifier: string, role: string, note?: string }}
 */
export function buildSiteApplyPayload(values = {}) {
  const phone = trimmedString(values.phone)
  const email = trimmedString(values.email)
  const identifierField = trimmedString(values.identifier)
  const role = trimmedString(values.role) || DEFAULT_APPLY_ROLE
  const note = trimmedString(values.note)

  // 弹窗用一个「手机号或邮箱」输入框（字段名 identifier）；纯函数同时接受
  // 拆分字段（phone / email），便于复用与测试。
  const payload = { identifier: identifierField || phone || email, role }
  if (note) payload.note = note
  return payload
}
