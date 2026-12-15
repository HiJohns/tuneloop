// #2934 / #3492：`/staff` 人员管理入口的派生（单一出口，`node --test` 可覆盖）。
//
// Owner 裁定（#2934）：
//   - 网点管理员（site_admin）**不能直接创建员工/账户**，只能走「网点成员管理 / 添加成员」；
//   - 商户管理员（merchant_admin）保留「直接创建员工」（商户直属员工 + 网点成员）。
//
// #3492：入口收口为单一「添加成员」+「申请/邀请管理」审批去向提示：
//   canCreateStaff     「创建员工」「批量导入」（后端 POST /users、
//                      POST /admin/bulk-import/accounts 对 site_admin 返回 403/40301）
//   canManageOwnSite   「网点成员管理」（Modal 内嵌 SiteMemberManagement，归属网点锁定
//                      `/users/me.site_id`；不依赖 sys_perm bit10 / `/organization/sites`）
//   canAddSiteMember   「添加成员」（统一弹窗：本商户成员直接添加立即生效；非本商户/
//                      新用户提交 POST /sites/:id/members/apply → 商户管理员审批）
//   canManageInvites   「申请/邀请管理」（merchant_admin / system_admin 审批入口）
//
// 本模块只做纯计算：不发请求、不读 localStorage、不 import 组件。

export const ADD_MEMBER_LABEL = '添加成员'
export const SITE_MEMBER_MANAGE_LABEL = '网点成员管理'
export const INVITE_MANAGE_LABEL = '申请/邀请管理'

/** 审批去向/双路径语义的唯一文案 owner（组件与测试共用，禁止组件内散落副本）。 */
export const APPROVAL_GUIDE = Object.freeze({
  approverRole: '商户管理员',
  approverCode: 'merchant_admin',
  entryLabel: '人员管理 → 申请/邀请管理',
  submittedTitle: '申请已提交，等待商户管理员审批',
  submittedDetail: '审批人：本商户的商户管理员（merchant_admin）。审批入口：人员管理 → 申请/邀请管理（待审批列表）。',
  directSemantics: '已是本商户成员：选择「绑定现有用户」直接添加，立即生效，无需审批。',
  applySemantics: '新用户或非本商户成员：提交申请，由本商户的商户管理员审批后生效；审批入口：人员管理 → 申请/邀请管理。',
})

const NO_ENTRIES = Object.freeze({
  canCreateStaff: false,
  canManageOwnSite: false,
  canAddSiteMember: false,
  canManageInvites: false,
})

function normalizedRole(raw) {
  if (typeof raw !== 'string') return ''
  return raw.trim().toLowerCase()
}

/**
 * 派生当前操作者可见的人员管理入口。
 *
 * | business_role | canCreateStaff | canManageOwnSite | canAddSiteMember | canManageInvites |
 * |---------------|:--:|:--:|:--:|:--:|
 * | merchant_admin / system_admin | ✅ | ❌ | ❌ | ✅ |
 * | platform_staff | ✅ | ❌ | ❌ | ❌ |
 * | site_admin | ❌ | ✅ | ✅ | ❌ |
 * | site_member | ❌ | ❌ | ❌ | ❌ |
 * | 未知 / 空 | ✅ | ❌ | ❌ | ❌ |
 *
 * 未知/空保持「可创建」是 Decision Lock D5：`/users/me` 抖动时不得把商户管理员一并
 * 锁死；后端角色守卫（403/40301）是权威，前端只负责入口可见性。
 *
 * @param {unknown} businessRole
 * @returns {{ canCreateStaff: boolean, canManageOwnSite: boolean, canAddSiteMember: boolean, canManageInvites: boolean }}
 */
export function resolveSiteMemberEntries(businessRole) {
  const role = normalizedRole(businessRole)

  if (role === 'site_admin') {
    return { canCreateStaff: false, canManageOwnSite: true, canAddSiteMember: true, canManageInvites: false }
  }
  if (role === 'site_member') {
    return { ...NO_ENTRIES }
  }
  if (role === 'merchant_admin' || role === 'system_admin') {
    return { canCreateStaff: true, canManageOwnSite: false, canAddSiteMember: false, canManageInvites: true }
  }
  // platform_staff / 未知 / 空
  return { canCreateStaff: true, canManageOwnSite: false, canAddSiteMember: false, canManageInvites: false }
}
