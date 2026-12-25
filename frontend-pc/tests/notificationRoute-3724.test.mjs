// #3724：PC 消息中心转出通知路由纯函数（node --test）。
// 输出合同 token：T3724_ROUTE_APP_TRANSFER T3724_ROUTE_INFO_NULL
//   T3724_ROUTE_INVITE_LEGACY T3724_ROUTE_REPAIR_REGRESSION
import test from 'node:test'
import assert from 'node:assert/strict'

import {
  REPAIR_SERVICE_ACTIONS,
  TRANSFER_INFO_TYPES,
  resolveNotificationRoute,
} from '../src/utils/notificationRoute.js'

const REPAIR_ID = '6016c22e-97e5-4e29-86ef-0ab32c84ac0e'

test('member_transfer_application 直达 /staff/invites?tab=transfer', () => {
  assert.equal(
    resolveNotificationRoute({
      type: 'member_transfer_application',
      action_type: 'invite_manage',
      ref_type: 'site_member_transfer_request',
      ref_id: 'req-1',
    }),
    '/staff/invites?tab=transfer',
  )
  assert.equal(
    resolveNotificationRoute({
      type: 'member_transfer_application',
      action_type: 'info',
      ref_type: 'site_member_transfer_request',
      ref_id: 'req-1',
    }),
    '/staff/invites?tab=transfer',
  )
  console.log('T3724_ROUTE_APP_TRANSFER=1')
})

test('TRANSFER_INFO_TYPES 精确三类；审批结果/已提交通知新旧 action_type 均返回 null', () => {
  assert.deepEqual([...TRANSFER_INFO_TYPES], [
    'member_transfer_requested',
    'member_transfer_approved',
    'member_transfer_rejected',
  ])
  for (const type of TRANSFER_INFO_TYPES) {
    for (const actionType of ['invite_manage', 'info']) {
      assert.equal(
        resolveNotificationRoute({
          type,
          action_type: actionType,
          ref_type: 'site_member_transfer_request',
          ref_id: 'req-1',
        }),
        null,
        `${type} with action_type=${actionType} must not navigate`,
      )
    }
  }
  console.log('T3724_ROUTE_INFO_NULL=1')
})

test('invite_manage 邀请申请保持 /staff/invites（#2114/#3656 回归）', () => {
  assert.equal(resolveNotificationRoute({ type: 'invite_application', action_type: 'invite_manage' }), '/staff/invites')
  assert.equal(resolveNotificationRoute({ action_type: 'invite_manage' }), '/staff/invites')
  assert.equal(
    resolveNotificationRoute({ type: 'invite_application', action_type: 'invite_manage', ref_id: REPAIR_ID, ref_type: 'site_member_transfer_request' }),
    '/staff/invites',
  )
  console.log('T3724_ROUTE_INVITE_LEGACY=1')
})

test('repair 通知路由保持（#3656 回归）与未知 action 返回 null', () => {
  for (const action of REPAIR_SERVICE_ACTIONS) {
    assert.equal(
      resolveNotificationRoute({ action_type: action, ref_type: 'repair_service', ref_id: REPAIR_ID }),
      `/repair/requests?tab=service&order_id=${REPAIR_ID}`,
    )
  }
  assert.equal(
    resolveNotificationRoute({ action_type: 'info', ref_type: 'repair_service', ref_id: REPAIR_ID }),
    `/repair/requests?tab=service&order_id=${REPAIR_ID}`,
  )
  assert.equal(resolveNotificationRoute({ action_type: 'unknown_action' }), null)
  assert.equal(resolveNotificationRoute({ type: 'unknown_type', action_type: 'info' }), null)
  console.log('T3724_ROUTE_REPAIR_REGRESSION=1')
})
