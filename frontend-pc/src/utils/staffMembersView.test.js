// #2391 / R1：`staffMembersView.js` 的纯函数单测（node --test，无 DOM）。
//
// 断言面 = Verification Matrix R1：5 类 businessRole × 合法/非法 scope × 空值筛选 × 多网点行。
// token 断言由 scripts/verify-2391.sh r1 从真实导出计算（本文件只负责语义正确性）。

import test from 'node:test'
import assert from 'node:assert/strict'

import {
  STAFF_SCOPE_ALL,
  STAFF_SCOPE_DIRECT,
  buildStaffMembersQuery,
  canCreateMemberOnStaffPage,
  canManageInvitesOnStaffPage,
  identityLabels,
  isPlatformAdminRole,
  resolveStaffScope,
  resolveStaffScopePolicy,
  toStaffMemberRow,
} from './staffMembersView.js'

test('resolveStaffScopePolicy：商户/平台两 Tab 默认 direct，网点无 Tab 恒 all', () => {
  const merchant = resolveStaffScopePolicy('merchant_admin')
  assert.deepEqual(merchant, { tabs: true, defaultScope: STAFF_SCOPE_DIRECT, canSwitch: true })

  assert.deepEqual(resolveStaffScopePolicy('system_admin'), merchant)
  assert.deepEqual(resolveStaffScopePolicy('platform_staff'), merchant)

  const siteAdmin = resolveStaffScopePolicy('site_admin')
  assert.deepEqual(siteAdmin, { tabs: false, defaultScope: STAFF_SCOPE_ALL, canSwitch: false })
  assert.deepEqual(resolveStaffScopePolicy('site_member'), siteAdmin)
})

test('resolveStaffScopePolicy：未知/空角色保持两 Tab + 直属（#2934 D5 不锁死）', () => {
  const unknown = resolveStaffScopePolicy('')
  assert.equal(unknown.tabs, true)
  assert.equal(unknown.defaultScope, STAFF_SCOPE_DIRECT)
  assert.deepEqual(resolveStaffScopePolicy('something_new'), unknown)
  assert.deepEqual(resolveStaffScopePolicy(undefined), unknown)
})

test('resolveStaffScope：合法值生效、非法/缺省回落、网点角色忽略参数', () => {
  const merchant = resolveStaffScopePolicy('merchant_admin')
  assert.equal(resolveStaffScope('all', merchant), STAFF_SCOPE_ALL)
  assert.equal(resolveStaffScope('direct', merchant), STAFF_SCOPE_DIRECT)
  assert.equal(resolveStaffScope('bogus', merchant), STAFF_SCOPE_DIRECT)
  assert.equal(resolveStaffScope(null, merchant), STAFF_SCOPE_DIRECT)
  assert.equal(resolveStaffScope('', merchant), STAFF_SCOPE_DIRECT)

  const siteAdmin = resolveStaffScopePolicy('site_admin')
  assert.equal(resolveStaffScope('direct', siteAdmin), STAFF_SCOPE_ALL, '网点角色不得被 URL 改到 direct')
  assert.equal(resolveStaffScope('all', siteAdmin), STAFF_SCOPE_ALL)
})

test('平台管理员判定与「创建成员」门控（D4）', () => {
  assert.equal(isPlatformAdminRole('system_admin'), true)
  assert.equal(isPlatformAdminRole('platform_staff'), true)
  assert.equal(isPlatformAdminRole('merchant_admin'), false)
  assert.equal(isPlatformAdminRole('site_admin'), false)

  assert.equal(canCreateMemberOnStaffPage('merchant_admin'), true)
  assert.equal(canCreateMemberOnStaffPage('system_admin'), false)
  assert.equal(canCreateMemberOnStaffPage('platform_staff'), false)
  assert.equal(canCreateMemberOnStaffPage('site_admin'), false)
  assert.equal(canCreateMemberOnStaffPage('site_member'), false)
  assert.equal(canCreateMemberOnStaffPage(''), true, '未知/空不锁死（后端守卫是权威）')

  // D4/D8：平台管理员只读——邀请/直属入口同样不下发（#3492 语义保留给商户管理员）。
  assert.equal(canManageInvitesOnStaffPage('merchant_admin'), true)
  assert.equal(canManageInvitesOnStaffPage('system_admin'), false)
  assert.equal(canManageInvitesOnStaffPage('platform_staff'), false)
  assert.equal(canManageInvitesOnStaffPage('site_admin'), false)
  assert.equal(canManageInvitesOnStaffPage('site_member'), false)
  assert.equal(canManageInvitesOnStaffPage(''), false)
})

test('buildStaffMembersQuery：scope 恒有值，空值筛选省略', () => {
  const blank = buildStaffMembersQuery({
    scope: STAFF_SCOPE_DIRECT,
    identity: '',
    siteId: null,
    keyword: '   ',
    page: 1,
    pageSize: 20,
  })
  assert.deepEqual(blank, { scope: STAFF_SCOPE_DIRECT, page: 1, page_size: 20 })
  assert.equal(Object.keys(blank).some((k) => k === 'identity'), false)
  assert.equal(Object.keys(blank).some((k) => k === 'site_id'), false)
  assert.equal(Object.keys(blank).some((k) => k === 'keyword'), false)

  const filtered = buildStaffMembersQuery({
    scope: STAFF_SCOPE_ALL,
    identity: 'technician',
    siteId: 'site-1',
    keyword: ' 张三 ',
    page: 2,
    pageSize: 50,
  })
  assert.deepEqual(filtered, {
    scope: STAFF_SCOPE_ALL,
    identity: 'technician',
    site_id: 'site-1',
    keyword: '张三',
    page: 2,
    page_size: 50,
  })

  // 非法 scope 归一为 direct（不得把垃圾串发给后端）
  assert.equal(buildStaffMembersQuery({ scope: 'bogus' }).scope, STAFF_SCOPE_DIRECT)
})

test('identityLabels：中文标签、去重保序、未知码保留', () => {
  assert.deepEqual(
    identityLabels(['merchant_admin', 'site_admin', 'repair_technician']),
    ['商户管理员', '网点管理员', '维修师傅'],
  )
  assert.deepEqual(identityLabels(['site_member', 'site_member', 'STAFF']), ['网点员工', '员工'])
  assert.deepEqual(identityLabels(['legacy_code']), ['legacy_code'])
  assert.deepEqual(identityLabels(null), [])
})

test('toStaffMemberRow：id ← user_id、多网点聚合、三个新字段透传', () => {
  const row = toStaffMemberRow({
    user_id: 'user-1',
    username: 'zhangsan',
    name: '张三',
    email: 'zhangsan@example.com',
    phone: '13800000000',
    status: 'active',
    role: 'merchant_staff',
    merchant_role: 'merchant_staff',
    identities: ['merchant_admin', 'site_admin', 'repair_technician'],
    sites: [
      { id: 's1', name: '东城网点', roles: ['site_member'] },
      { id: 's2', name: '西城网点', roles: ['site_admin'] },
    ],
    is_direct: true,
    has_iam: true,
    attribution_missing: true,
    position: '店长',
  })

  assert.equal(row.id, 'user-1')
  assert.equal(row.site_name, '东城网点、西城网点')
  assert.equal(row.site_count, 2)
  assert.equal(row.identity_labels.length, 3)
  assert.equal(row.has_iam, true)
  assert.equal(row.attribution_missing, true)
  assert.equal(row.position, '店长')
  assert.equal(row.is_technician, true)
})

test('toStaffMemberRow：缺省值安全（无 sites、无 has_iam、空对象输入）', () => {
  const row = toStaffMemberRow({ user_id: 'user-2', identities: [] })
  assert.equal(row.id, 'user-2')
  assert.equal(row.site_name, '')
  assert.equal(row.site_count, 0)
  assert.equal(row.has_iam, false)
  assert.equal(row.attribution_missing, false)
  assert.equal(row.position, '')
  assert.equal(row.is_technician, false)
  assert.equal(toStaffMemberRow(null), null)
})
