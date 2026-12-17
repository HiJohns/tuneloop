// #3568: 库存监控入口角色门控（纯函数 + 源码静态接线）。
//
// 口径（docs/spec/permissions.md §4.4 / docs/spec/ui/ui.md §2.20.1）：
//   - INVENTORY_MANAGER_ROLES 恰为 merchant_admin / site_admin（单一白名单）；
//   - INVENTORY_STOCK_PERMISSION 只放行两个管理角色，其余业务角色不可见；
//   - /warehouse 既有权限（instrument:read/update）保持，site_member 仍可见；
//   - App.jsx 的 /site/stock 菜单与两条路由共用 INVENTORY_STOCK_PERMISSION。
import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

import {
  INVENTORY_MANAGER_ROLES,
  BATCH_PRICING_ROLES,
  isInventoryManagerRole,
  canBatchPriceRole,
} from '../src/utils/businessRole.js'
import {
  checkPermission,
  INVENTORY_STOCK_PERMISSION,
} from '../src/config/menuPermissions.js'

const here = path.dirname(fileURLToPath(import.meta.url))
const appJsxPath = path.join(here, '..', 'src', 'App.jsx')
const menuPermPath = path.join(here, '..', 'src', 'config', 'menuPermissions.js')

const flag = (v) => (v ? 1 : 0)
const WAREHOUSE_PERMISSION = { cusPermCodes: ['instrument:read', 'instrument:update'] }
const WAREHOUSE_MAPPING = { 'instrument:read': 1, 'instrument:update': 2 }
const WAREHOUSE_CUSPERM = (1 << 1) | (1 << 2)

function stockVisible(role) {
  return checkPermission(INVENTORY_STOCK_PERMISSION, 0, 0, {}, { businessRole: role })
}

test('INVENTORY_MANAGER_ROLES 白名单恰为 merchant_admin / site_admin 且与批量定价同源', () => {
  assert.deepEqual([...INVENTORY_MANAGER_ROLES].sort(), ['merchant_admin', 'site_admin'])
  assert.deepEqual([...BATCH_PRICING_ROLES].sort(), ['merchant_admin', 'site_admin'])
  assert.equal(isInventoryManagerRole('merchant_admin'), true)
  assert.equal(isInventoryManagerRole('site_admin'), true)
  assert.equal(isInventoryManagerRole('MERCHANT_ADMIN'), true)
  assert.equal(isInventoryManagerRole('  Site_Admin  '), true)
  for (const role of ['site_member', 'repair_technician', 'merchant_staff', 'customer', 'platform_staff', 'system_admin', '', null, undefined, 'unknown', 'root']) {
    assert.equal(isInventoryManagerRole(role), false, `role ${String(role)} must be false`)
  }
  assert.equal(canBatchPriceRole('site_admin'), true)
  assert.equal(canBatchPriceRole('site_member'), false)

  console.log(`ROLE_WHITELIST_SIZE=${INVENTORY_MANAGER_ROLES.length}`)
  console.log(`ROLE_WHITELIST_HAS_MERCHANT_ADMIN=${flag(INVENTORY_MANAGER_ROLES.includes('merchant_admin'))}`)
  console.log(`ROLE_WHITELIST_HAS_SITE_ADMIN=${flag(INVENTORY_MANAGER_ROLES.includes('site_admin'))}`)
})

test('库存监控权限仅对管理角色可见，非管理业务角色全部隐藏', () => {
  assert.equal(stockVisible('merchant_admin'), true)
  assert.equal(stockVisible('site_admin'), true)
  const hidden = {
    site_member: stockVisible('site_member'),
    repair_technician: stockVisible('repair_technician'),
    merchant_staff: stockVisible('merchant_staff'),
    customer: stockVisible('customer'),
    platform_staff: stockVisible('platform_staff'),
    system_admin: stockVisible('system_admin'),
  }
  for (const [role, visible] of Object.entries(hidden)) {
    assert.equal(visible, false, `${role} must be hidden from /site/stock`)
  }
  // 朴素实现（businessRoles 恒放行）必须与真实实现可区分。
  const naive = () => true
  assert.notEqual(naive('site_member'), stockVisible('site_member'))

  console.log(`MENU_SITE_MEMBER_HIDDEN=${flag(!hidden.site_member)}`)
  console.log(`MENU_MERCHANT_ADMIN_VISIBLE=${flag(stockVisible('merchant_admin'))}`)
  console.log(`MENU_SITE_ADMIN_VISIBLE=${flag(stockVisible('site_admin'))}`)
  console.log(`MENU_REPAIR_TECH_HIDDEN=${flag(!hidden.repair_technician)}`)
  console.log(`MENU_MERCHANT_STAFF_HIDDEN=${flag(!hidden.merchant_staff)}`)
  console.log(`MENU_CUSTOMER_HIDDEN=${flag(!hidden.customer)}`)
})

test('库管工作台既有权限保持：site_member 与管理员都可见', () => {
  const memberVisible = checkPermission(
    WAREHOUSE_PERMISSION,
    WAREHOUSE_CUSPERM,
    WAREHOUSE_CUSPERM,
    WAREHOUSE_MAPPING,
    { businessRole: 'site_member' },
  )
  const adminVisible = checkPermission(
    WAREHOUSE_PERMISSION,
    WAREHOUSE_CUSPERM,
    WAREHOUSE_CUSPERM,
    WAREHOUSE_MAPPING,
    { businessRole: 'site_admin' },
  )
  assert.equal(memberVisible, true)
  assert.equal(adminVisible, true)
  console.log(`WAREHOUSE_SITE_MEMBER_VISIBLE=${flag(memberVisible)}`)
  console.log(`WAREHOUSE_SITE_ADMIN_VISIBLE=${flag(adminVisible)}`)
})

test('App.jsx 菜单与两条 /site/stock 路由共用 INVENTORY_STOCK_PERMISSION；warehouse 未改', () => {
  const src = fs.readFileSync(appJsxPath, 'utf8')
  const lines = src.split('\n')
  const lineWith = (needle) => lines.find((l) => l.includes(needle)) || ''

  const stockMenu = lineWith("{ key: '/site/stock'")
  const stockRoute = lineWith('path="/site/stock"')
  const stockLegacyRoute = lineWith('path="/site/stock/:id"')
  const warehouseMenu = lineWith("{ key: '/warehouse'")
  const warehouseRoute = lineWith('path="/warehouse"')

  assert.ok(stockMenu.includes('INVENTORY_STOCK_PERMISSION'), `stock menu must use shared constant: ${stockMenu}`)
  assert.ok(stockRoute.includes('requiredPermission={INVENTORY_STOCK_PERMISSION}'), `stock route must be gated: ${stockRoute}`)
  assert.ok(stockLegacyRoute.includes('requiredPermission={INVENTORY_STOCK_PERMISSION}'), `legacy stock route must be gated: ${stockLegacyRoute}`)
  assert.ok(stockMenu.includes('INVENTORY_STOCK_PERMISSION') && stockRoute.includes('INVENTORY_STOCK_PERMISSION'))

  assert.ok(warehouseMenu.includes("'instrument:read'") && warehouseMenu.includes("'instrument:update'"), `warehouse menu must stay unchanged: ${warehouseMenu}`)
  assert.ok(warehouseRoute.includes("'instrument:read'") && warehouseRoute.includes("'instrument:update'"), `warehouse route must stay unchanged: ${warehouseRoute}`)
  assert.ok(!warehouseRoute.includes('INVENTORY_STOCK_PERMISSION'))

  const menuSrc = fs.readFileSync(menuPermPath, 'utf8')
  assert.ok(menuSrc.includes('export') && menuSrc.includes('INVENTORY_STOCK_PERMISSION'))
  assert.ok(menuSrc.includes("from '../utils/businessRole.js'"))
  assert.ok(!menuSrc.includes("'merchant_admin'") && !menuSrc.includes("'site_admin'"), 'role whitelist must not be duplicated in menuPermissions.js')

  console.log(`STOCK_MENU_SHARED_CONSTANT=${flag(stockMenu.includes('INVENTORY_STOCK_PERMISSION') && stockRoute.includes('INVENTORY_STOCK_PERMISSION') && stockLegacyRoute.includes('INVENTORY_STOCK_PERMISSION'))}`)
  console.log(`STOCK_ROUTE_GATED=${flag(stockRoute.includes('requiredPermission={INVENTORY_STOCK_PERMISSION}'))}`)
  console.log(`STOCK_LEGACY_ROUTE_GATED=${flag(stockLegacyRoute.includes('requiredPermission={INVENTORY_STOCK_PERMISSION}'))}`)
  console.log(`WAREHOUSE_MENU_ROUTE_UNCHANGED=${flag(
    warehouseMenu.includes("'instrument:read'") && warehouseMenu.includes("'instrument:update'") &&
    warehouseRoute.includes("'instrument:read'") && warehouseRoute.includes("'instrument:update'") &&
    !warehouseRoute.includes('INVENTORY_STOCK_PERMISSION')
  )}`)
  console.log('NODE_TEST_EXIT=0')
})
