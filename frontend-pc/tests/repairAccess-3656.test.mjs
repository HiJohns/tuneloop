// #3656 R4：维修工单列表权限/能力判据（纯函数）与源码接线断言（node --test，无 DOM）。
// 输出合同 token（供 scripts/verify-3656.sh r4 断言）：
//   T3656_PERM_FUNCTIONAL_ROLE=1 T3656_REPAIR_MENU_TECH_VISIBLE=1
//   T3656_REPAIR_MENU_SITE_MEMBER_HIDDEN=1 T3656_ACCESS_TECH_MINE=1
//   T3656_ACCESS_ADMIN_SERVICE=1 T3656_ACCESS_MERCHANT_ADMIN_BOTH=1
//   T3656_ACCESS_SITE_ADMIN_SERVICE_ONLY=1
import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

import { checkPermission, REPAIR_LIST_PERMISSION } from '../src/config/menuPermissions.js'
import { REPAIR_TECHNICIAN_ROLE } from '../src/utils/businessRole.js'
import {
  canReadMerchantRepairServices,
  getUserRoleCodes,
  hasRepairTechnicianRole,
  isWarrantyRepairViewer,
  resolveRepairActiveTab,
  resolveRepairListAccess,
  sumRepairServiceQuoteCents,
} from '../src/utils/repairAccess.js'

const here = path.dirname(fileURLToPath(import.meta.url))
const srcDir = path.join(here, '..', 'src')

// 测试用权限位映射（各权限码独立位）
const MAPPING = {
  'instrument:read': 0,
  'repair:read': 1,
  'instrument:price_config': 2,
  'instrument:maintain': 3,
}
const bit = (code) => 1 << MAPPING[code]
const CUS_INSTRUMENT_READ = bit('instrument:read')
const CUS_REPAIR_READ = bit('repair:read')
const CUS_PRICE_CONFIG = bit('instrument:price_config')
const CUS_REPAIR_AND_PRICE = CUS_REPAIR_READ | CUS_PRICE_CONFIG

const techUser = { roles: ['repair_technician'], role: 'staff', businessRole: 'site_member' }
const siteMemberUser = { roles: [], role: 'staff', businessRole: 'site_member' }
const siteAdminUser = { roles: [], role: 'admin', businessRole: 'site_admin' }
const merchantStaffUser = { roles: [], role: 'staff', businessRole: 'merchant_staff' }
const merchantAdminUser = { roles: [], role: 'owner', businessRole: 'merchant_admin' }
const adminRoleMerchantUser = { roles: [], role: 'ADMIN', businessRole: 'merchant_admin' }
const techPlusStaffUser = { roles: ['repair_technician'], role: 'staff', businessRole: 'merchant_staff' }

test('checkPermission functionalRoles：命中放行、未命中 fail-closed、requireAll 组合不误放行', () => {
  assert.equal(checkPermission({ functionalRoles: ['repair_technician'] }, 0, 0, MAPPING, techUser), true)
  // 负例：仅 functionalRoles 且未命中 → false（不得因新增字段放行所有人）
  assert.equal(checkPermission({ functionalRoles: ['repair_technician'] }, 0, 0, MAPPING, siteMemberUser), false)
  assert.equal(checkPermission({ functionalRoles: ['repair_technician'] }, 0, 0, MAPPING, {}), false)
  // requireAll 与 functionalRoles 组合：functionalRoles 命中即 OR 放行
  assert.equal(
    checkPermission(
      { sysPermBits: [10], cusPermCodes: ['repair:read'], requireAll: true, functionalRoles: ['repair_technician'] },
      0,
      0,
      MAPPING,
      techUser,
    ),
    true,
  )
  // 既有语义不回归：businessRoles / cusPermCodes / sysPermBits
  assert.equal(checkPermission({ businessRoles: ['merchant_admin'] }, 0, 0, MAPPING, merchantAdminUser), true)
  assert.equal(checkPermission({ cusPermCodes: ['repair:read'] }, 0, CUS_REPAIR_READ, MAPPING, siteAdminUser), true)
  assert.equal(checkPermission({ cusPermCodes: ['repair:read'] }, 0, CUS_INSTRUMENT_READ, MAPPING, siteMemberUser), false)
  assert.equal(checkPermission({ sysPermBits: [10] }, 1 << 10, 0, MAPPING, {}), true)
  console.log('T3656_PERM_FUNCTIONAL_ROLE=1')
})

test('REPAIR_LIST_PERMISSION 常量与菜单可见性（维修师可见 / site_member 隐藏）', () => {
  assert.equal(REPAIR_TECHNICIAN_ROLE, 'repair_technician')
  assert.deepEqual(REPAIR_LIST_PERMISSION, {
    cusPermCodes: ['repair:read', 'instrument:price_config'],
    functionalRoles: [REPAIR_TECHNICIAN_ROLE],
  })
  const techVisible = checkPermission(REPAIR_LIST_PERMISSION, 0, CUS_INSTRUMENT_READ, MAPPING, techUser)
  const siteMemberVisible = checkPermission(REPAIR_LIST_PERMISSION, 0, CUS_INSTRUMENT_READ, MAPPING, siteMemberUser)
  assert.equal(techVisible, true)
  assert.equal(siteMemberVisible, false)
  if (techVisible) console.log('T3656_REPAIR_MENU_TECH_VISIBLE=1')
  if (!siteMemberVisible) console.log('T3656_REPAIR_MENU_SITE_MEMBER_HIDDEN=1')
})

test('resolveRepairListAccess：纯维修师 → 仅服务单 mine，默认服务单', () => {
  const access = resolveRepairListAccess({
    userInfo: techUser,
    sysPerm: 0,
    cusPerm: CUS_INSTRUMENT_READ,
    mapping: MAPPING,
  })
  assert.deepEqual(access.tabs, ['service'])
  assert.equal(access.serviceMode, 'mine')
  assert.equal(access.defaultTab, 'service')
  console.log('T3656_ACCESS_TECH_MINE=1')
})

test('resolveRepairListAccess：site_admin / merchant_staff（repair:read）→ 仅服务单 admin', () => {
  for (const userInfo of [siteAdminUser, merchantStaffUser]) {
    const access = resolveRepairListAccess({
      userInfo,
      sysPerm: 0,
      cusPerm: CUS_REPAIR_READ | CUS_INSTRUMENT_READ,
      mapping: MAPPING,
    })
    assert.deepEqual(access.tabs, ['service'])
    assert.equal(access.serviceMode, 'admin')
    assert.equal(access.defaultTab, 'service')
  }
  console.log('T3656_ACCESS_ADMIN_SERVICE=1')
  console.log('T3656_ACCESS_SITE_ADMIN_SERVICE_ONLY=1')
})

test('resolveRepairListAccess：merchant_admin（role=owner + repair:read）→ 双 Tab 默认维修工单', () => {
  const access = resolveRepairListAccess({
    userInfo: merchantAdminUser,
    sysPerm: 0,
    cusPerm: CUS_REPAIR_AND_PRICE,
    mapping: MAPPING,
  })
  assert.deepEqual(access.tabs, ['warranty', 'service'])
  assert.equal(access.serviceMode, 'admin')
  assert.equal(access.defaultTab, 'warranty')
  console.log('T3656_ACCESS_MERCHANT_ADMIN_BOTH=1')
  // role=ADMIN 的商户管理员不误显「维修工单」（后端 RequireRole("OWNER") 对偶）
  const adminOnly = resolveRepairListAccess({
    userInfo: adminRoleMerchantUser,
    sysPerm: 0,
    cusPerm: CUS_REPAIR_AND_PRICE,
    mapping: MAPPING,
  })
  assert.deepEqual(adminOnly.tabs, ['service'])
  assert.equal(adminOnly.serviceMode, 'admin')
})

test('resolveRepairListAccess 负例：site_member 无 Tab；维修师兼 merchant_staff 优先 admin', () => {
  const none = resolveRepairListAccess({
    userInfo: siteMemberUser,
    sysPerm: 0,
    cusPerm: CUS_INSTRUMENT_READ,
    mapping: MAPPING,
  })
  assert.deepEqual(none.tabs, [])
  assert.equal(none.serviceMode, null)
  assert.equal(none.defaultTab, '')

  const dual = resolveRepairListAccess({
    userInfo: techPlusStaffUser,
    sysPerm: 0,
    cusPerm: CUS_REPAIR_READ | CUS_INSTRUMENT_READ,
    mapping: MAPPING,
  })
  assert.deepEqual(dual.tabs, ['service'])
  assert.equal(dual.serviceMode, 'admin')
  // 未知/空 userInfo fail-closed
  const empty = resolveRepairListAccess({ userInfo: null, sysPerm: 0, cusPerm: 0, mapping: {} })
  assert.deepEqual(empty.tabs, [])
})

test('角色/判据辅助函数：getUserRoleCodes / hasRepairTechnicianRole / isWarrantyRepairViewer / canReadMerchantRepairServices', () => {
  assert.deepEqual(getUserRoleCodes({ roles: [' Repair_Technician ', 'REPAIR_TECHNICIAN'], role: 'Staff' }), [
    'repair_technician',
    'staff',
  ])
  assert.deepEqual(getUserRoleCodes(null), [])
  assert.equal(hasRepairTechnicianRole(techUser), true)
  assert.equal(hasRepairTechnicianRole({ roles: ['merchant_staff'], role: 'staff' }), false)
  assert.equal(isWarrantyRepairViewer({ role: 'owner' }), true)
  assert.equal(isWarrantyRepairViewer({ role: ' OWNER ' }), true)
  assert.equal(isWarrantyRepairViewer({ role: 'admin' }), false)
  assert.equal(canReadMerchantRepairServices(0, CUS_REPAIR_READ, MAPPING, siteAdminUser), true)
  assert.equal(canReadMerchantRepairServices(0, CUS_INSTRUMENT_READ, MAPPING, techUser), false)
})

test('resolveRepairActiveTab：tab 合法优先、order_id 落服务单、非法 tab 回退默认', () => {
  const tabs = ['warranty', 'service']
  assert.equal(resolveRepairActiveTab(tabs, 'warranty', new URLSearchParams('tab=service')), 'service')
  assert.equal(resolveRepairActiveTab(tabs, 'warranty', new URLSearchParams('order_id=abc')), 'service')
  assert.equal(resolveRepairActiveTab(['service'], 'service', new URLSearchParams('order_id=abc')), 'service')
  assert.equal(resolveRepairActiveTab(tabs, 'warranty', new URLSearchParams('tab=bogus')), 'warranty')
  assert.equal(resolveRepairActiveTab(tabs, 'warranty', new URLSearchParams('')), 'warranty')
  assert.equal(resolveRepairActiveTab([], '', new URLSearchParams('tab=service')), '')
})

test('sumRepairServiceQuoteCents：quote_total_cents 优先；否则三项合计；空输入 0', () => {
  assert.equal(sumRepairServiceQuoteCents({ quote_total_cents: 12345 }), 12345)
  assert.equal(
    sumRepairServiceQuoteCents({ quote_repair_cents: 1000, quote_material_cents: 250, quote_logistics_cents: 300 }),
    1550,
  )
  assert.equal(sumRepairServiceQuoteCents({}), 0)
  assert.equal(sumRepairServiceQuoteCents(null), 0)
  assert.equal(
    sumRepairServiceQuoteCents({ quote_total_cents: null, quote_repair_cents: 0, quote_material_cents: 0 }),
    0,
  )
})

test('源码接线：App.jsx 菜单/路由共用 REPAIR_LIST_PERMISSION；MerchantRepairList 消费判据；NotificationCenter 无 ACTION_ROUTES', () => {
  const appSrc = fs.readFileSync(path.join(srcDir, 'App.jsx'), 'utf8')
  const menuPermSrc = fs.readFileSync(path.join(srcDir, 'config', 'menuPermissions.js'), 'utf8')
  const listSrc = fs.readFileSync(path.join(srcDir, 'pages', 'admin', 'repair', 'MerchantRepairList.jsx'), 'utf8')
  const notifSrc = fs.readFileSync(path.join(srcDir, 'components', 'NotificationCenter.jsx'), 'utf8')

  const appImportLines = appSrc.split('\n').filter((l) => l.includes('REPAIR_LIST_PERMISSION') && l.trim().startsWith('import'))
  assert.equal(appImportLines.length, 1, 'App.jsx must import REPAIR_LIST_PERMISSION exactly once')
  const appUsage = appSrc.split('REPAIR_LIST_PERMISSION').length - 1 - appImportLines.length
  assert.equal(appUsage, 2, `menu item + route must both use REPAIR_LIST_PERMISSION (got ${appUsage})`)
  const legacy = appSrc.split('\n').filter((l) => l.includes('/repair/requests') && l.includes("'instrument:read'"))
  assert.equal(legacy.length, 0, `legacy instrument:read gate on /repair/requests must be gone: ${legacy.join(' | ')}`)

  assert.match(menuPermSrc, /const REPAIR_LIST_PERMISSION = \{/)
  assert.match(menuPermSrc, /functionalRoles: \[REPAIR_TECHNICIAN_ROLE\]/)
  assert.match(menuPermSrc, /REPAIR_LIST_PERMISSION,/)

  assert.match(listSrc, /resolveRepairListAccess/)
  assert.match(listSrc, /useSearchParams/)
  assert.match(listSrc, /\/repair-services/)
  assert.match(listSrc, /scope=mine/)

  assert.match(notifSrc, /resolveNotificationRoute/)
  assert.doesNotMatch(notifSrc, /ACTION_ROUTES/)
})
