// #2710 R1：批量定价入口的业务角色门控（纯函数表驱动，node --test）。
//
// PC 无组件测试运行器（`frontend-pc/package.json` 只有 dev/build/lint/preview），
// 因此「谁能看到批量改价 / 批量设价」收敛到 `utils/businessRole.js` 的纯函数
// `canBatchPriceRole`，用表驱动覆盖（Accepted Plan D6：evidence_type=static）。
// 两页的实际接线（列表页移除入口 + 工具条门控 + 库存页改角色判据）由
// `scripts/verify-2710.sh r2` 的静态断言承担。
//
// 覆盖点（与 Accepted Plan R1 行一一对应）：
//   1. 白名单内：merchant_admin / site_admin → 可见；
//   2. 白名单外：site_member / repair_technician / customer / platform_staff /
//      system_admin（D3 裁定）→ 不可见；
//   3. 损坏输入 fail-closed：'' / null / undefined / 未知名 → 不可见；
//   4. 大小写与空白归一化：'MERCHANT_ADMIN' / ' site_admin ' → 可见；
//   5. 朴素实现对照（`() => true`，即修复前「全员可见」）必须与本实现可区分。

import test from 'node:test'
import assert from 'node:assert/strict'

import {
  BATCH_PRICING_ROLES,
  canBatchPriceRole,
  normalizeBusinessRole,
} from '../src/utils/businessRole.js'

// 白名单：后端 `RequireRole("ADMIN","OWNER","site_admin")` 的业务角色对偶。
const VISIBLE = ['merchant_admin', 'site_admin']

// 不可见：员工 / 维修师傅 / 顾客 / 平台员工 / 命名空间管理员（D3）。
const HIDDEN = ['site_member', 'repair_technician', 'customer', 'platform_staff', 'system_admin']

// 损坏/边界输入：必须 fail-closed（不得默认可见）。
const MALFORMED = ['', '   ', null, undefined, 'unknown_role', 'root', 0, {}, []]

const NAIVE = () => true // 修复前实现：所有角色都能看到按钮

test('白名单常量恰为 merchant_admin / site_admin（与后端 RequireRole 对偶）', () => {
  assert.deepEqual([...BATCH_PRICING_ROLES].sort(), [...VISIBLE].sort())
})

test('白名单内角色可见', () => {
  for (const role of VISIBLE) {
    assert.equal(canBatchPriceRole(role), true, `role=${role} 应可见批量定价`)
  }
})

test('白名单外角色不可见（含 D3 裁定的 system_admin）', () => {
  for (const role of HIDDEN) {
    assert.equal(canBatchPriceRole(role), false, `role=${role} 不得看到批量定价入口`)
  }
})

test('损坏/边界输入 fail-closed（空值、未知名、非字符串一律不可见）', () => {
  for (const role of MALFORMED) {
    assert.equal(
      canBatchPriceRole(role),
      false,
      `role=${JSON.stringify(role)} 不得被放行（fail-closed）`,
    )
  }
})

test('大小写与首尾空白归一化后判定（不得因大小写漏判）', () => {
  assert.equal(canBatchPriceRole('MERCHANT_ADMIN'), true)
  assert.equal(canBatchPriceRole('  site_admin  '), true)
  assert.equal(canBatchPriceRole('Site_Member'), false)
  // 归一化本身的行为也锁住：未知值回落 site_member，永不升格为管理员。
  assert.equal(normalizeBusinessRole('unknown_role'), 'site_member')
  assert.equal(normalizeBusinessRole(null), 'site_member')
})

test('朴素实现（全员可见）能被本实现区分——fixture 有效', () => {
  const leak = VISIBLE.concat(HIDDEN).some((role) => NAIVE(role) !== canBatchPriceRole(role))
  assert.equal(leak, true, '朴素实现与真实实现不可区分 → fixture 无效')
  // 具体到缺陷场景：修复前 site_member 也可见。
  assert.notEqual(NAIVE('site_member'), canBatchPriceRole('site_member'))
})
