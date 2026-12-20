// #3656 R4：PC 消息中心通知路由纯函数（node --test）。
// 输出合同 token：
//   T3656_NOTIF_ROUTE_REPAIR=1 T3656_NOTIF_ROUTE_MISSING_ID=1
//   T3656_NOTIF_ROUTE_INVITE=1 T3656_NOTIF_ROUTE_UNKNOWN=1
import test from 'node:test'
import assert from 'node:assert/strict'

import {
  REPAIR_SERVICE_ACTIONS,
  parseActionData,
  resolveNotificationRoute,
} from '../src/utils/notificationRoute.js'

const REPAIR_ID = '6016c22e-97e5-4e29-86ef-0ab32c84ac0e'

test('6 个 repair_svc_* action 与 ref_type=repair_service 均直达服务单详情', () => {
  assert.deepEqual(REPAIR_SERVICE_ACTIONS, [
    'repair_svc_quote',
    'repair_svc_receive',
    'repair_svc_review',
    'repair_svc_adjust',
    'repair_svc_declined',
    'repair_svc_reassign',
  ])
  for (const action of REPAIR_SERVICE_ACTIONS) {
    const route = resolveNotificationRoute({
      action_type: action,
      ref_type: 'repair_service',
      ref_id: REPAIR_ID,
    })
    assert.equal(route, `/repair/requests?tab=service&order_id=${REPAIR_ID}`)
  }
  // info + ref_type=repair_service（顾客已寄出/商户管理员通知）
  assert.equal(
    resolveNotificationRoute({ action_type: 'info', ref_type: 'repair_service', ref_id: REPAIR_ID }),
    `/repair/requests?tab=service&order_id=${REPAIR_ID}`,
  )
  // action_data JSON 含 repair_id 回退
  assert.equal(
    resolveNotificationRoute({
      action_type: 'repair_svc_quote',
      ref_id: '',
      action_data: JSON.stringify({ repair_id: REPAIR_ID }),
    }),
    `/repair/requests?tab=service&order_id=${REPAIR_ID}`,
  )
  // XSS 字符正确 encode
  assert.equal(
    resolveNotificationRoute({ action_type: 'repair_svc_quote', ref_id: 'a&b=c<d>' }),
    '/repair/requests?tab=service&order_id=a%26b%3Dc%3Cd%3E',
  )
  console.log('T3656_NOTIF_ROUTE=1')
  console.log('T3656_NOTIF_ROUTE_REPAIR=1')
})

test('缺 ref_id / action_data 缺失 → 回退服务单列表（不得无响应）', () => {
  assert.equal(
    resolveNotificationRoute({ action_type: 'repair_svc_quote', ref_id: '' }),
    '/repair/requests?tab=service',
  )
  assert.equal(
    resolveNotificationRoute({ action_type: 'repair_svc_quote' }),
    '/repair/requests?tab=service',
  )
  assert.equal(
    resolveNotificationRoute({ action_type: 'repair_svc_quote', ref_id: '  ', action_data: '{bad json' }),
    '/repair/requests?tab=service',
  )
  assert.equal(
    resolveNotificationRoute({ action_type: 'info', ref_type: 'repair_service' }),
    '/repair/requests?tab=service',
  )
  console.log('T3656_NOTIF_ROUTE_MISSING_ID=1')
})

test('invite_manage 保持 /staff/invites', () => {
  assert.equal(resolveNotificationRoute({ action_type: 'invite_manage' }), '/staff/invites')
  assert.equal(
    resolveNotificationRoute({ action_type: 'invite_manage', ref_id: REPAIR_ID, ref_type: 'repair_service' }),
    '/staff/invites',
  )
  console.log('T3656_NOTIF_ROUTE_INVITE=1')
})

test('未知/非字符串/空 item 返回 null（staff_invite 提示保持不变）', () => {
  assert.equal(resolveNotificationRoute({ action_type: 'staff_invite' }), null)
  assert.equal(resolveNotificationRoute({ action_type: 'unknown_action' }), null)
  assert.equal(resolveNotificationRoute({ action_type: 123, ref_type: null }), null)
  assert.equal(resolveNotificationRoute(null), null)
  assert.equal(resolveNotificationRoute(undefined), null)
  assert.equal(parseActionData('{bad'), null)
  assert.equal(parseActionData(''), null)
  assert.deepEqual(parseActionData('{"repair_id":"x"}'), { repair_id: 'x' })
  console.log('T3656_NOTIF_ROUTE_UNKNOWN=1')
})
