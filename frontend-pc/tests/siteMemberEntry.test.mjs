// #2934 R3：`/staff` 人员管理入口派生 + 「申请加入」payload 的纯函数用例（node --test）。
//
// frontend-pc 没有组件测试运行器（devDependencies 无 vitest/@testing-library，
// Accepted Plan Decision Lock D6 沿用 #2766 的 Owner 静态豁免），因此可判定逻辑收敛到
// `src/utils/siteMemberEntry.js`，页面接线由 R4 的只读结构断言锁定。
//
// 输出 token（供 scripts/verify-2934.sh r3 断言）：
//   ENTRY_SITE_ADMIN_CREATE=0 ENTRY_SITE_ADMIN_MANAGE=1 ENTRY_SITE_ADMIN_APPLY=1
//   ENTRY_MERCHANT_CREATE=1 ENTRY_SYSTEM_CREATE=1 ENTRY_SITE_MEMBER_NONE=1
//   ENTRY_UNKNOWN_CREATE=1 APPLY_IDENTIFIER_PHONE=1 APPLY_ROLE_DEFAULT=1
//   APPLY_NOTE_OMITTED=1
import test from 'node:test'
import assert from 'node:assert/strict'

import { buildSiteApplyPayload, resolveSiteMemberEntries } from '../src/utils/siteMemberEntry.js'

const b2i = (v) => (v ? 1 : 0)

test('site_admin loses create, keeps member management + apply', () => {
  const entries = resolveSiteMemberEntries('site_admin')
  assert.equal(entries.canCreateStaff, false)
  assert.equal(entries.canManageOwnSite, true)
  assert.equal(entries.canApplyJoin, true)

  // 后端 business_role 历史上有大写写入，必须归一化
  const upper = resolveSiteMemberEntries('SITE_ADMIN')
  assert.equal(upper.canCreateStaff, false)
  assert.equal(upper.canManageOwnSite, true)

  console.log(`ENTRY_SITE_ADMIN_CREATE=${b2i(entries.canCreateStaff)}`)
  console.log(`ENTRY_SITE_ADMIN_MANAGE=${b2i(entries.canManageOwnSite)}`)
  console.log(`ENTRY_SITE_ADMIN_APPLY=${b2i(entries.canApplyJoin)}`)
})

test('merchant_admin / system_admin keep create, no site entries', () => {
  for (const role of ['merchant_admin', 'system_admin', 'platform_staff']) {
    const entries = resolveSiteMemberEntries(role)
    assert.equal(entries.canCreateStaff, true, `${role} 必须保留创建入口`)
    assert.equal(entries.canManageOwnSite, false, `${role} 不得出现「网点成员管理」`)
    assert.equal(entries.canApplyJoin, false, `${role} 不得出现「申请加入」`)
  }
  console.log(`ENTRY_MERCHANT_CREATE=${b2i(resolveSiteMemberEntries('merchant_admin').canCreateStaff)}`)
  console.log(`ENTRY_SYSTEM_CREATE=${b2i(resolveSiteMemberEntries('system_admin').canCreateStaff)}`)
})

test('site_member sees no personnel entry at all', () => {
  const entries = resolveSiteMemberEntries('site_member')
  assert.equal(entries.canCreateStaff, false)
  assert.equal(entries.canManageOwnSite, false)
  assert.equal(entries.canApplyJoin, false)
  console.log(`ENTRY_SITE_MEMBER_NONE=${b2i(!entries.canCreateStaff && !entries.canManageOwnSite && !entries.canApplyJoin)}`)
})

test('unknown / empty role keeps create (D5: 后端守卫为权威，不劣化既有可用性)', () => {
  for (const value of [undefined, '', '   ', '???', null]) {
    const entries = resolveSiteMemberEntries(value)
    assert.equal(entries.canCreateStaff, true, `${String(value)} 必须保持可创建（#2934 D5）`)
    assert.equal(entries.canManageOwnSite, false)
    assert.equal(entries.canApplyJoin, false)
  }
  console.log('ENTRY_UNKNOWN_CREATE=1')
})

test('apply payload uses phone first, defaults the role, omits blank note', () => {
  const phonePayload = buildSiteApplyPayload({ phone: ' 13800000000 ', email: 'x@example.test', note: '' })
  assert.equal(phonePayload.identifier, '13800000000', '手机号优先于邮箱')
  assert.equal(phonePayload.role, 'site_member', '角色缺省 = site_member')
  assert.equal(Object.prototype.hasOwnProperty.call(phonePayload, 'note'), false, '空备注必须省略')

  const emailPayload = buildSiteApplyPayload({ email: 'y@example.test' })
  assert.equal(emailPayload.identifier, 'y@example.test', '无手机号时回落邮箱')

  const withNote = buildSiteApplyPayload({ phone: '13900000000', role: 'site_admin', note: ' 海淀门店补人 ' })
  assert.equal(withNote.role, 'site_admin')
  assert.equal(withNote.note, '海淀门店补人', '备注去空格')

  // 契约没有姓名/网点字段（后端 ApplySiteMembership 不接收）
  assert.equal(Object.prototype.hasOwnProperty.call(withNote, 'name'), false)
  assert.equal(Object.prototype.hasOwnProperty.call(withNote, 'site_id'), false)

  console.log(`APPLY_IDENTIFIER_PHONE=${b2i(phonePayload.identifier === '13800000000')}`)
  console.log(`APPLY_ROLE_DEFAULT=${b2i(phonePayload.role === 'site_member')}`)
  console.log(`APPLY_NOTE_OMITTED=${b2i(!Object.prototype.hasOwnProperty.call(phonePayload, 'note'))}`)
})
