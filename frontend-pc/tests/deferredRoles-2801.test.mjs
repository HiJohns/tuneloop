// #2801 R1：pendingActivationNotice 纯函数（5 形态 + 损坏输入）。
//
// 语义来源：docs/spec/ui/ui.md §成员管理（deferred_roles 不产生失败告警，
// 只提示「已添加，激活后自动分配权限」）。文案逐字断言，不得改写。
//
// 输出 token（供 scripts/verify-2801.sh r1 断言）：
//   NOTICE_TEXT_OK=1 NOTICE_ABSENT_EMPTY=1 NOTICE_EMPTY_ARR_EMPTY=1
//   NOTICE_WITH_ROLE_ERRORS=1 NOTICE_GARBAGE_EMPTY=1
import test from 'node:test'
import assert from 'node:assert/strict'
import { pendingActivationNotice, PENDING_ACTIVATION_NOTICE } from '../src/utils/deferredRoles.js'

const EXPECTED = '已添加，激活后自动分配权限'

test('deferred_roles 命中时返回 ui.md 逐字文案', () => {
  const notice = pendingActivationNotice({
    deferred_roles: [{ user_id: 'u1', template_code: 'site_member', reason: 'pending_activation' }],
  })
  assert.equal(notice, EXPECTED)
  assert.equal(PENDING_ACTIVATION_NOTICE, EXPECTED)
  console.log('NOTICE_TEXT_OK=1')
})

test('字段缺失（无 deferred_roles）不提示', () => {
  const notice = pendingActivationNotice({ user_id: 'u1', role_errors: [] })
  assert.equal(notice, '')
  console.log('NOTICE_ABSENT_EMPTY=1')
})

test('空数组不提示', () => {
  assert.equal(pendingActivationNotice({ deferred_roles: [] }), '')
  console.log('NOTICE_EMPTY_ARR_EMPTY=1')
})

test('deferred_roles 与 role_errors 并存时仍提示（顺延 ≠ 失败）', () => {
  const notice = pendingActivationNotice({
    deferred_roles: [{ user_id: 'u1', template_code: 'site_member', reason: 'pending_activation' }],
    role_errors: [{ code: 'site_member', error: 'boom' }],
  })
  assert.equal(notice, EXPECTED)
  console.log('NOTICE_WITH_ROLE_ERRORS=1')
})

test('损坏输入（null / 非数组）不抛错且不提示', () => {
  assert.equal(pendingActivationNotice(null), '')
  assert.equal(pendingActivationNotice(undefined), '')
  assert.equal(pendingActivationNotice({ deferred_roles: 'oops' }), '')
  assert.equal(pendingActivationNotice({ deferred_roles: 42 }), '')
  console.log('NOTICE_GARBAGE_EMPTY=1')
})
