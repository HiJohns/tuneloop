// #3656：PC 消息中心动作 → 目标路由（纯函数，node --test 可测）。
// 维修服务通知：6 类 `repair_svc_*` action 与 `ref_type=repair_service`（含 info 的
// 顾客已寄出/商户管理员通知）统一直达 `/repair/requests?tab=service&order_id=<ref_id>`；
// `ref_id` 缺失时回退 `action_data.repair_id`，仍缺失则跳服务单列表（不得无响应）。

export const REPAIR_SERVICE_ACTIONS = Object.freeze([
  'repair_svc_quote',
  'repair_svc_receive',
  'repair_svc_review',
  'repair_svc_adjust',
  'repair_svc_declined',
  'repair_svc_reassign',
])

// #3724：转出申请审批结果/已提交通知为信息通知（前端不展示「去处理」、点击只标已读不跳转，
// 兼容修复前库中旧 action_type=invite_manage 行）；待审批的转出申请直达 /staff/invites?tab=transfer。
export const TRANSFER_INFO_TYPES = Object.freeze([
  'member_transfer_requested',
  'member_transfer_approved',
  'member_transfer_rejected',
])

export function parseActionData(raw) {
  if (!raw) return null
  if (typeof raw === 'object') return Array.isArray(raw) ? null : raw
  if (typeof raw !== 'string') return null
  try {
    const parsed = JSON.parse(raw)
    return parsed && typeof parsed === 'object' && !Array.isArray(parsed) ? parsed : null
  } catch {
    return null
  }
}

function nonEmptyId(value) {
  if (typeof value === 'string') return value.trim()
  if (typeof value === 'number' && Number.isFinite(value)) return String(value)
  return ''
}

export function resolveNotificationRoute(item) {
  if (!item || typeof item !== 'object') return null
  const type = typeof item.type === 'string' ? item.type.trim() : ''
  const actionType = typeof item.action_type === 'string' ? item.action_type.trim() : ''
  const refType = typeof item.ref_type === 'string' ? item.ref_type.trim() : ''

  if (type === 'member_transfer_application') return '/staff/invites?tab=transfer'
  if (TRANSFER_INFO_TYPES.includes(type)) return null

  if (actionType === 'invite_manage') return '/staff/invites'

  if (REPAIR_SERVICE_ACTIONS.includes(actionType) || refType === 'repair_service') {
    let repairId = nonEmptyId(item.ref_id)
    if (!repairId) {
      const actionData = parseActionData(item.action_data)
      repairId = nonEmptyId(actionData && actionData.repair_id)
    }
    const base = '/repair/requests?tab=service'
    return repairId ? `${base}&order_id=${encodeURIComponent(repairId)}` : base
  }

  return null
}
