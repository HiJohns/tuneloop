// #2766 R3：人员管理「创建员工」类型派生 + payload 组装的纯函数用例（node --test）。
//
// frontend-pc 没有组件测试运行器（devDependencies 无 vitest/@testing-library，
// Decision Lock D6 Owner 豁免），因此把可判定逻辑收敛到 utils/staffCreateMode.js，
// 用 Node 内置测试运行器覆盖；页面接线由 R4 的静态结构断言锁定。
//
// 输出 token（供 scripts/verify-2766.sh r3 断言）：
//   MODE_SITE_ADMIN_TYPE=site_staff MODE_SITE_ADMIN_LOCKED=1
//   MODE_SITE_ADMIN_NO_SITE_BLOCKED=no-site MODE_SITE_MEMBER_BLOCKED=role
//   MODE_MERCHANT_ADMIN_TYPE=merchant_direct MODE_SYSTEM_ADMIN_TYPE=merchant_direct
//   MODE_UNKNOWN_DEFAULT=merchant_direct PAYLOAD_SITE_TYPE=site_staff
//   PAYLOAD_SITE_KEEPS_SITE=1 PAYLOAD_DIRECT_DROPS_SITE=1
//   PAYLOAD_AUTOGEN_DROPS_PASSWORD=1 PAYLOAD_MANUAL_KEEPS_PASSWORD=1
//   PAYLOAD_EMAIL_TRIMMED=1 PAYLOAD_EMPTY_EMAIL_DROPPED=1
import test from 'node:test'
import assert from 'node:assert/strict'

import {
  STAFF_CREATE_BLOCKED_NO_SITE,
  STAFF_CREATE_BLOCKED_ROLE,
  buildStaffCreatePayload,
  resolveStaffCreateMode,
} from '../src/utils/staffCreateMode.js'

test('site_admin derives site_staff with the locked own site', () => {
  const mode = resolveStaffCreateMode({ businessRole: 'site_admin', siteId: 's1' })
  assert.equal(mode.userType, 'site_staff')
  assert.equal(mode.requiresSite, true)
  assert.equal(mode.siteId, 's1')
  assert.equal(mode.blockedReason, '')

  // 大写角色也必须归一化（后端 business_role 历史上有大写写入）
  const upper = resolveStaffCreateMode({ businessRole: 'SITE_ADMIN', siteId: 's1' })
  assert.equal(upper.userType, 'site_staff')
  assert.equal(upper.blockedReason, '')

  console.log('MODE_SITE_ADMIN_TYPE=site_staff')
  console.log('MODE_SITE_ADMIN_LOCKED=1')
})

test('site_admin without own site is blocked with no-site (never falls back to merchant_direct)', () => {
  const mode = resolveStaffCreateMode({ businessRole: 'site_admin' })
  assert.equal(mode.userType, 'site_staff')
  assert.equal(mode.blockedReason, STAFF_CREATE_BLOCKED_NO_SITE)
  console.log('MODE_SITE_ADMIN_NO_SITE_BLOCKED=no-site')
})

test('site_member is blocked by role', () => {
  const mode = resolveStaffCreateMode({ businessRole: 'site_member', siteId: 's1' })
  assert.equal(mode.blockedReason, STAFF_CREATE_BLOCKED_ROLE)
  console.log('MODE_SITE_MEMBER_BLOCKED=role')
})

test('merchant_admin / system_admin keep merchant_direct', () => {
  assert.equal(resolveStaffCreateMode({ businessRole: 'merchant_admin' }).userType, 'merchant_direct')
  assert.equal(resolveStaffCreateMode({ businessRole: 'system_admin' }).userType, 'merchant_direct')
  console.log('MODE_MERCHANT_ADMIN_TYPE=merchant_direct')
  console.log('MODE_SYSTEM_ADMIN_TYPE=merchant_direct')
})

test('unknown role defaults to merchant_direct (no accidental site path)', () => {
  assert.equal(resolveStaffCreateMode({}).userType, 'merchant_direct')
  assert.equal(resolveStaffCreateMode().userType, 'merchant_direct')
  assert.equal(resolveStaffCreateMode({ businessRole: '???' }).userType, 'merchant_direct')
  console.log('MODE_UNKNOWN_DEFAULT=merchant_direct')
})

test('payload for site_staff keeps site_id / role from the form', () => {
  const mode = resolveStaffCreateMode({ businessRole: 'site_admin', siteId: 's1' })
  const payload = buildStaffCreatePayload(
    { name: '网点员工', username: ' staff1 ', phone: '13900000001', site_id: 's1', role: 'site_member', position: '店员' },
    mode,
    { autoGenerate: true, forcePasswordChange: true },
  )
  assert.equal(payload.user_type, 'site_staff')
  assert.equal(payload.site_id, 's1')
  assert.equal(payload.role, 'site_member')
  assert.equal(payload.username, 'staff1')
  assert.equal(payload.auto_generate, true)
  assert.equal(payload.force_password_change, true)
  console.log('PAYLOAD_SITE_TYPE=site_staff')
  console.log('PAYLOAD_SITE_KEEPS_SITE=1')
})

test('payload for merchant_direct drops a stale site_id from the form', () => {
  const mode = resolveStaffCreateMode({ businessRole: 'merchant_admin' })
  const payload = buildStaffCreatePayload(
    { name: '直属员工', username: 'direct1', phone: '13900000002', site_id: 'stale-site', position: '客服' },
    mode,
    { autoGenerate: true },
  )
  assert.equal(payload.user_type, 'merchant_direct')
  assert.equal(Object.prototype.hasOwnProperty.call(payload, 'site_id'), false)
  assert.equal(payload.position, '客服')
  console.log('PAYLOAD_DIRECT_DROPS_SITE=1')
})

test('autoGenerate drops password, manual keeps it', () => {
  const mode = resolveStaffCreateMode({ businessRole: 'merchant_admin' })
  const auto = buildStaffCreatePayload(
    { name: 'a', username: 'a1', phone: '13900000003', password: 'Debug@2026' },
    mode,
    { autoGenerate: true },
  )
  assert.equal(Object.prototype.hasOwnProperty.call(auto, 'password'), false)

  const manual = buildStaffCreatePayload(
    { name: 'b', username: 'b1', phone: '13900000004', password: 'Debug@2026' },
    mode,
    { autoGenerate: false, forcePasswordChange: false },
  )
  assert.equal(manual.password, 'Debug@2026')
  assert.equal(manual.auto_generate, false)
  assert.equal(manual.force_password_change, false)
  console.log('PAYLOAD_AUTOGEN_DROPS_PASSWORD=1')
  console.log('PAYLOAD_MANUAL_KEEPS_PASSWORD=1')
})

test('email is trimmed and dropped when blank', () => {
  const mode = resolveStaffCreateMode({ businessRole: 'merchant_admin' })
  const trimmed = buildStaffCreatePayload(
    { name: 'c', username: 'c1', phone: '13900000005', email: '  c1@example.test  ' },
    mode,
    { autoGenerate: true },
  )
  assert.equal(trimmed.email, 'c1@example.test')

  const dropped = buildStaffCreatePayload(
    { name: 'd', username: 'd1', phone: '13900000006', email: '   ' },
    mode,
    { autoGenerate: true },
  )
  assert.equal(Object.prototype.hasOwnProperty.call(dropped, 'email'), false)
  console.log('PAYLOAD_EMAIL_TRIMMED=1')
  console.log('PAYLOAD_EMPTY_EMAIL_DROPPED=1')
})
