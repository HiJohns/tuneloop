// #2686 R5：businessRole 纯函数（node --test，无 DOM）。
// 覆盖归一化兜底、未知值不升格管理员、徽标映射、管理员判定、缓存读写。
import test from 'node:test'
import assert from 'node:assert/strict'

import {
  BUSINESS_ROLES,
  BUSINESS_ROLE_STORAGE_KEY,
  DEFAULT_BUSINESS_ROLE,
  businessRoleLabel,
  isMerchantAdminRole,
  normalizeBusinessRole,
  readCachedBusinessRole,
  writeCachedBusinessRole,
} from './businessRole.js'

const withFakeStorage = (initial) => {
  const store = new Map(Object.entries(initial || {}))
  const previous = globalThis.localStorage
  globalThis.localStorage = {
    getItem: (k) => (store.has(k) ? store.get(k) : null),
    setItem: (k, v) => { store.set(k, String(v)) },
    removeItem: (k) => { store.delete(k) },
  }
  return {
    store,
    restore: () => {
      if (previous === undefined) delete globalThis.localStorage
      else globalThis.localStorage = previous
    },
  }
}

test('R5-1: normalize 合法值归一化（trim + 小写），非法/缺失回落 site_member', () => {
  assert.equal(normalizeBusinessRole('merchant_admin'), 'merchant_admin')
  assert.equal(normalizeBusinessRole('  Merchant_Admin '), 'merchant_admin')
  assert.equal(normalizeBusinessRole('SYSTEM_ADMIN'), 'system_admin')
  // 缺失 / 非字符串 / 空串 → 最小权限兜底
  assert.equal(normalizeBusinessRole(null), DEFAULT_BUSINESS_ROLE)
  assert.equal(normalizeBusinessRole(undefined), DEFAULT_BUSINESS_ROLE)
  assert.equal(normalizeBusinessRole(''), DEFAULT_BUSINESS_ROLE)
  assert.equal(normalizeBusinessRole(42), DEFAULT_BUSINESS_ROLE)
  assert.equal(DEFAULT_BUSINESS_ROLE, 'site_member')
  // 显式 fallback 仅在合法时生效
  assert.equal(normalizeBusinessRole(null, 'site_admin'), 'site_admin')
  assert.equal(normalizeBusinessRole(null, 'bogus_role'), DEFAULT_BUSINESS_ROLE)
})

test('R5-2: 未知值不得升格为管理员（旧本地推断的输入全部落到 site_member）', () => {
  // 旧实现用 IAM 关系角色/结构特征推导：admin/owner/manager/namespace_admin 等
  // 都是历史线索，前端不再据此升格。
  for (const raw of ['admin', 'owner', 'manager', 'namespace_admin', 'merchant-admin', 'merchantadmin', 'root', 'true']) {
    assert.notEqual(normalizeBusinessRole(raw), 'merchant_admin', `raw=${raw} 不得升格为 merchant_admin`)
    assert.equal(normalizeBusinessRole(raw), 'site_member', `raw=${raw} 应落最小权限`)
  }
  // 只接受后端全集内的值
  for (const role of BUSINESS_ROLES) {
    assert.equal(normalizeBusinessRole(role), role)
  }
})

test('R5-3: 徽标文案 5 类映射保持不变（含兜底员工）', () => {
  assert.equal(businessRoleLabel('system_admin'), '命名空间管理员')
  assert.equal(businessRoleLabel('merchant_admin'), '管理员')
  assert.equal(businessRoleLabel('site_admin'), '管理员')
  assert.equal(businessRoleLabel('repair_technician'), '维修师傅')
  assert.equal(businessRoleLabel('site_member'), '员工')
  // 平台员工/顾客/缺失都落到「员工」，不显示管理员
  assert.equal(businessRoleLabel('platform_staff'), '员工')
  assert.equal(businessRoleLabel('customer'), '员工')
  assert.equal(businessRoleLabel(undefined), '员工')
})

test('R5-4: isMerchantAdminRole 仅对 merchant_admin 为真', () => {
  assert.equal(isMerchantAdminRole('merchant_admin'), true)
  assert.equal(isMerchantAdminRole(' MERCHANT_ADMIN '), true)
  for (const role of ['system_admin', 'site_admin', 'site_member', 'platform_staff', 'repair_technician', 'customer', '', null, undefined]) {
    assert.equal(isMerchantAdminRole(role), false, `role=${String(role)} 不得视为商户管理员`)
  }
})

test('R5-5: readCachedBusinessRole 无缓存/storage 不可用 → site_member，且归一化缓存值', () => {
  // 无 localStorage（node 环境默认）：最小权限
  assert.equal(typeof globalThis.localStorage, 'undefined')
  assert.equal(readCachedBusinessRole(), 'site_member')

  const fake = withFakeStorage({})
  try {
    // 空缓存
    assert.equal(readCachedBusinessRole(), 'site_member')
    // 合法缓存
    fake.store.set(BUSINESS_ROLE_STORAGE_KEY, 'merchant_admin')
    assert.equal(readCachedBusinessRole(), 'merchant_admin')
    // 脏缓存（大写/空白）归一化
    fake.store.set(BUSINESS_ROLE_STORAGE_KEY, ' SITE_ADMIN ')
    assert.equal(readCachedBusinessRole(), 'site_admin')
    // 损坏缓存 → 最小权限，不升格
    fake.store.set(BUSINESS_ROLE_STORAGE_KEY, 'owner')
    assert.equal(readCachedBusinessRole(), 'site_member')
  } finally {
    fake.restore()
  }
})

test('R5-6: writeCachedBusinessRole 归一化写入并返回实际值', () => {
  const fake = withFakeStorage({})
  try {
    assert.equal(writeCachedBusinessRole('Merchant_Admin'), 'merchant_admin')
    assert.equal(fake.store.get(BUSINESS_ROLE_STORAGE_KEY), 'merchant_admin')
    // 未知值写最小权限（不得把脏值灌进缓存）
    assert.equal(writeCachedBusinessRole('admin'), 'site_member')
    assert.equal(fake.store.get(BUSINESS_ROLE_STORAGE_KEY), 'site_member')
    assert.equal(writeCachedBusinessRole(undefined), 'site_member')
  } finally {
    fake.restore()
  }
  // storage 不可用时仍返回归一化值，不抛错（登录 bootstrap 不得因缓存失败中断）
  assert.equal(writeCachedBusinessRole('site_admin'), 'site_admin')
})
