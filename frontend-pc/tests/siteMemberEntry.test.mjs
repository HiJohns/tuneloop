// #3492 R1：`/staff` 人员管理入口派生 + 审批指南常量的纯函数用例（node --test）。
//
// 输出 token（供 scripts/verify-3492.sh r1 断言）：
//   ENTRY_SITE_ADMIN_CREATE=0 ENTRY_SITE_ADMIN_MANAGE=1 ENTRY_SITE_ADMIN_ADD=1
//   ENTRY_SITE_ADMIN_INVITES=0 ENTRY_SITE_ADMIN_LEGACY_APPLY=0
//   ENTRY_MERCHANT_CREATE=1 ENTRY_MERCHANT_INVITES=1 ENTRY_MERCHANT_ADD=0
//   ENTRY_SYSTEM_CREATE=1 ENTRY_SYSTEM_INVITES=1 ENTRY_SITE_MEMBER_NONE=1
//   ENTRY_UNKNOWN_CREATE=1 ENTRY_UNKNOWN_INVITES=0
//   GUIDE_APPROVER_ROLE=1 GUIDE_ENTRY_LABEL=1 GUIDE_DIRECT_IMMEDIATE=1 GUIDE_APPLY_APPROVAL=1
import test from 'node:test'
import assert from 'node:assert/strict'

import * as util from '../src/utils/siteMemberEntry.js'
import {
  ADD_MEMBER_LABEL,
  APPROVAL_GUIDE,
  INVITE_MANAGE_LABEL,
  SITE_MEMBER_MANAGE_LABEL,
  resolveSiteMemberEntries,
} from '../src/utils/siteMemberEntry.js'

const b2i = (v) => (v ? 1 : 0)

test('site_admin has single add + own-site management, no create/invites/legacy apply', () => {
  const entries = resolveSiteMemberEntries('site_admin')
  assert.equal(entries.canCreateStaff, false)
  assert.equal(entries.canManageOwnSite, true)
  assert.equal(entries.canAddSiteMember, true)
  assert.equal(entries.canManageInvites, false)
  assert.equal(Object.prototype.hasOwnProperty.call(entries, 'canApplyJoin'), false,
    '旧 canApplyJoin 字段必须移除（否则旧入口可能继续渲染）')

  // 后端 business_role 历史上有大写写入，必须归一化
  const upper = resolveSiteMemberEntries('SITE_ADMIN')
  assert.equal(upper.canCreateStaff, false)
  assert.equal(upper.canManageOwnSite, true)
  assert.equal(upper.canAddSiteMember, true)
  assert.equal(upper.canManageInvites, false)

  console.log(`ENTRY_SITE_ADMIN_CREATE=${b2i(entries.canCreateStaff)}`)
  console.log(`ENTRY_SITE_ADMIN_MANAGE=${b2i(entries.canManageOwnSite)}`)
  console.log(`ENTRY_SITE_ADMIN_ADD=${b2i(entries.canAddSiteMember)}`)
  console.log(`ENTRY_SITE_ADMIN_INVITES=${b2i(entries.canManageInvites)}`)
  console.log(`ENTRY_SITE_ADMIN_LEGACY_APPLY=${b2i(Object.prototype.hasOwnProperty.call(entries, 'canApplyJoin'))}`)
})

test('merchant_admin / system_admin have create + invite management (approval entry), no site add', () => {
  for (const role of ['merchant_admin', 'system_admin']) {
    const entries = resolveSiteMemberEntries(role)
    assert.equal(entries.canCreateStaff, true, `${role} 必须保留创建入口`)
    assert.equal(entries.canManageOwnSite, false, `${role} 不得出现「网点成员管理」`)
    assert.equal(entries.canAddSiteMember, false, `${role} 不得出现网点「添加成员」`)
    assert.equal(entries.canManageInvites, true, `${role} 必须有「申请/邀请管理」审批入口`)
    assert.equal(Object.prototype.hasOwnProperty.call(entries, 'canApplyJoin'), false)
  }
  console.log(`ENTRY_MERCHANT_CREATE=${b2i(resolveSiteMemberEntries('merchant_admin').canCreateStaff)}`)
  console.log(`ENTRY_MERCHANT_INVITES=${b2i(resolveSiteMemberEntries('merchant_admin').canManageInvites)}`)
  console.log(`ENTRY_MERCHANT_ADD=${b2i(resolveSiteMemberEntries('merchant_admin').canAddSiteMember)}`)
  console.log(`ENTRY_SYSTEM_CREATE=${b2i(resolveSiteMemberEntries('system_admin').canCreateStaff)}`)
  console.log(`ENTRY_SYSTEM_INVITES=${b2i(resolveSiteMemberEntries('system_admin').canManageInvites)}`)
})

test('platform_staff keeps create, no invite management', () => {
  const entries = resolveSiteMemberEntries('platform_staff')
  assert.equal(entries.canCreateStaff, true)
  assert.equal(entries.canManageOwnSite, false)
  assert.equal(entries.canAddSiteMember, false)
  assert.equal(entries.canManageInvites, false)
})

test('site_member sees no personnel entry at all', () => {
  const entries = resolveSiteMemberEntries('site_member')
  assert.equal(entries.canCreateStaff, false)
  assert.equal(entries.canManageOwnSite, false)
  assert.equal(entries.canAddSiteMember, false)
  assert.equal(entries.canManageInvites, false)
  console.log(`ENTRY_SITE_MEMBER_NONE=${b2i(!entries.canCreateStaff && !entries.canManageOwnSite && !entries.canAddSiteMember && !entries.canManageInvites)}`)
})

test('unknown / empty role keeps create (D5: 后端守卫为权威，不劣化既有可用性)', () => {
  for (const value of [undefined, '', '   ', '???', null]) {
    const entries = resolveSiteMemberEntries(value)
    assert.equal(entries.canCreateStaff, true, `${String(value)} 必须保持可创建（#2934 D5）`)
    assert.equal(entries.canManageOwnSite, false)
    assert.equal(entries.canAddSiteMember, false)
    assert.equal(entries.canManageInvites, false)
  }
  console.log('ENTRY_UNKNOWN_CREATE=1')
  console.log(`ENTRY_UNKNOWN_INVITES=${b2i(resolveSiteMemberEntries('').canManageInvites)}`)
})

test('labels + approval guide are the single copy source', () => {
  assert.equal(ADD_MEMBER_LABEL, '添加成员')
  assert.equal(SITE_MEMBER_MANAGE_LABEL, '网点成员管理')
  assert.equal(INVITE_MANAGE_LABEL, '申请/邀请管理')
  assert.equal(APPROVAL_GUIDE.approverRole, '商户管理员')
  assert.equal(APPROVAL_GUIDE.approverCode, 'merchant_admin')
  assert.equal(APPROVAL_GUIDE.entryLabel, '人员管理 → 申请/邀请管理')
  assert.ok(APPROVAL_GUIDE.directSemantics.includes('立即生效'))
  assert.ok(APPROVAL_GUIDE.applySemantics.includes('商户管理员'))
  assert.ok(APPROVAL_GUIDE.applySemantics.includes('审批'))
  assert.ok(APPROVAL_GUIDE.submittedDetail.includes('商户管理员'))
  assert.ok(APPROVAL_GUIDE.submittedDetail.includes('人员管理 → 申请/邀请管理'))

  console.log(`GUIDE_APPROVER_ROLE=${b2i(APPROVAL_GUIDE.approverRole === '商户管理员')}`)
  console.log(`GUIDE_ENTRY_LABEL=${b2i(APPROVAL_GUIDE.entryLabel === '人员管理 → 申请/邀请管理')}`)
  console.log(`GUIDE_DIRECT_IMMEDIATE=${b2i(APPROVAL_GUIDE.directSemantics.includes('立即生效'))}`)
  console.log(`GUIDE_APPLY_APPROVAL=${b2i(APPROVAL_GUIDE.applySemantics.includes('审批'))}`)
})

test('legacy simplified apply-modal helpers are removed from siteMemberEntry', () => {
  assert.equal(Object.prototype.hasOwnProperty.call(util, 'buildSiteApplyPayload'), false)
  assert.equal(Object.prototype.hasOwnProperty.call(util, 'DEFAULT_APPLY_ROLE'), false)
})
