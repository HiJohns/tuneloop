// #2801：pending 账号「角色顺延」提示的唯一判定源。
//
// 契约（#2788 D2）：绑定既有 pending 账号时，后端在响应 data 里追加
// `deferred_roles: [{user_id, template_code, reason}]`，`reason` 恒为
// `pending_activation`。它表示「成员已绑定，角色等账号激活后再分配」——
// **不是失败**，因此只能走 `message.info`，不得用 warning/error。
//
// 单一来源约束（#2801 D2）：`deferred_roles` 的语义只在本文件解析；页面组件
// 不得自行判断该字段（守卫见 frontend-pc/tests/deferredRolesWiring-2801.test.mjs
// 的 DEFERRED_LITERAL_OUTSIDE_UTIL）。
export const PENDING_ACTIVATION_NOTICE = '已添加，激活后自动分配权限'

// pendingActivationNotice 返回应展示的提示文案；无需提示时返回空串。
//
// 容忍损坏输入：data 为 null/undefined、deferred_roles 缺失/非数组/空数组 → ''（不抛错）。
// 与 `role_errors`（真实失败）互不影响：两者并存时各自提示。
export function pendingActivationNotice(data) {
  const roles = Array.isArray(data?.deferred_roles) ? data.deferred_roles : []
  return roles.length > 0 ? PENDING_ACTIVATION_NOTICE : ''
}
