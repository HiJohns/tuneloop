// #3656 Rev2 R4：维修工单列表权限/能力判据（纯函数）与源码接线断言（node --test，无 DOM）。
// 输出合同 token（供 scripts/verify-3656.sh r4 断言）：
//   T3656_PERM_FUNCTIONAL_ROLE=1 T3656_REPAIR_MENU_STAFF_VISIBLE=1
//   T3656_ACCESS_STAFF_BOTH=1 T3656_ACCESS_TECH_BOTH=1
//   T3656_ACCESS_OWNER_BOTH=1 T3656_ACCESS_CUSTOMER_NONE=1
import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

import { checkPermission, REPAIR_LIST_PERMISSION } from '../src/config/menuPermissions.js'
import { REPAIR_TECHNICIAN_ROLE, REPAIR_STAFF_ROLE_CODES } from '../src/utils/businessRole.js'
import {
  getUserRoleCodes,
  hasRepairTechnicianRole,
  hasRepairStaffRole,
  isWarrantyRepairViewer,
  resolveRepairActiveTab,
  resolveRepairListAccess,
  sumRepairServiceQuoteCents,
} from '../src/utils/repairAccess.js'

const here = path.dirname(fileURLToPath(import.meta.url))
const srcDir = path.join(here, '..', 'src')

const MAPPING = {
  'instrument:read': 0,
  'repair:read': 1,
  'instrument:price_config': 2,
  'instrument:maintain': 3,
}
const bit = (code) => 1 << MAPPING[code]
const CUS_INSTRUMENT_READ = bit('instrument:read')
const CUS_REPAIR_AND_PRICE = bit('repair:read') | bit('instrument:price_config')

const techUser = { roles: ['repair_technician'], role: 'staff', businessRole: 'site_member' }
const siteMemberUser = { roles: ['site_member'], role: 'staff', businessRole: 'site_member' }
const siteAdminUser = { roles: ['site_admin'], role: 'admin', businessRole: 'site_admin' }
const merchantStaffUser = { roles: ['merchant_staff'], role: 'staff', businessRole: 'merchant_staff' }
const combined163User = {
  roles: ['site_member', 'repair_technician', 'site_admin'],
  role: 'staff',
  businessRole: 'site_admin',
}
const merchantAdminUser = { roles: ['merchant_admin'], role: 'owner', businessRole: 'merchant_admin' }
const customerUser = { roles: [], role: 'USER', businessRole: 'customer' }

test('checkPermission functionalRoles：命中放行、未命中 fail-closed、requireAll 组合不误放行', () => {
  assert.equal(checkPermission({ functionalRoles: ['repair_technician'] }, 0, 0, MAPPING, techUser), true)
  assert.equal(checkPermission({ functionalRoles: ['repair_technician'] }, 0, 0, MAPPING, siteMemberUser), false)
  assert.equal(checkPermission({ functionalRoles: ['repair_technician'] }, 0, 0, MAPPING, {}), false)
  assert.equal(
    checkPermission(
      { sysPermBits: [10], cusPermCodes: ['repair:read'], requireAll: true, functionalRoles: ['site_member'] },
      0,
      0,
      MAPPING,
      siteMemberUser,
    ),
    true,
  )
  // 既有语义不回归
  assert.equal(checkPermission({ businessRoles: ['merchant_admin'] }, 0, 0, MAPPING, merchantAdminUser), true)
  assert.equal(checkPermission({ cusPermCodes: ['repair:read'] }, 0, CUS_REPAIR_AND_PRICE, MAPPING, siteAdminUser), true)
  assert.equal(checkPermission({ cusPermCodes: ['repair:read'] }, 0, CUS_INSTRUMENT_READ, MAPPING, siteMemberUser), false)
  console.log('T3656_PERM_FUNCTIONAL_ROLE=1')
})

test('REPAIR_LIST_PERMISSION：staff/技术员功能角色均可见（site_member 不再隐藏）', () => {
  assert.equal(REPAIR_TECHNICIAN_ROLE, 'repair_technician')
  assert.deepEqual([...REPAIR_STAFF_ROLE_CODES], ['site_member', 'site_admin', 'merchant_staff', 'merchant_admin'])
  assert.deepEqual(REPAIR_LIST_PERMISSION.cusPermCodes, ['repair:read', 'instrument:price_config'])
  assert.deepEqual(REPAIR_LIST_PERMISSION.functionalRoles, [
    REPAIR_TECHNICIAN_ROLE,
    ...REPAIR_STAFF_ROLE_CODES,
  ])
  assert.deepEqual(REPAIR_LIST_PERMISSION.businessRoles, ['merchant_admin', 'site_admin'])
  for (const userInfo of [techUser, siteMemberUser, siteAdminUser, merchantStaffUser, combined163User]) {
    const visible = checkPermission(REPAIR_LIST_PERMISSION, 0, CUS_INSTRUMENT_READ, MAPPING, userInfo)
    assert.equal(visible, true, `expected menu visible for ${JSON.stringify(userInfo)}`)
  }
  // 负例：仅 functionalRoles 未命中且无 cus/business → fail-closed
  assert.equal(checkPermission(REPAIR_LIST_PERMISSION, 0, CUS_INSTRUMENT_READ, MAPPING, customerUser), false)
  assert.equal(checkPermission(REPAIR_LIST_PERMISSION, 0, 0, MAPPING, {}), false)
  console.log('T3656_REPAIR_MENU_STAFF_VISIBLE=1')
})

test('resolveRepairListAccess：店员（site_member/site_admin/merchant_staff/163）→ 双 Tab 默认维修工单', () => {
  for (const userInfo of [siteMemberUser, siteAdminUser, merchantStaffUser, combined163User, merchantAdminUser]) {
    const access = resolveRepairListAccess({
      userInfo,
      sysPerm: 0,
      cusPerm: CUS_INSTRUMENT_READ,
      mapping: MAPPING,
    })
    assert.deepEqual(access.tabs, ['warranty', 'service'], `tabs for ${JSON.stringify(userInfo)}`)
    assert.equal(access.defaultTab, 'warranty')
    assert.equal(access.serviceRangeMode, 'recent')
  }
  console.log('T3656_ACCESS_STAFF_BOTH=1')
  console.log('T3656_ACCESS_OWNER_BOTH=1')
})

test('resolveRepairListAccess：纯维修师 → 双 Tab 默认服务单（不传 start/end）', () => {
  const access = resolveRepairListAccess({
    userInfo: techUser,
    sysPerm: 0,
    cusPerm: CUS_INSTRUMENT_READ,
    mapping: MAPPING,
  })
  assert.deepEqual(access.tabs, ['warranty', 'service'])
  assert.equal(access.defaultTab, 'service')
  assert.equal(access.serviceRangeMode, 'all')
  console.log('T3656_ACCESS_TECH_BOTH=1')
})

test('resolveRepairListAccess 负例：顾客/未知/空输入无 Tab 且默认空', () => {
  for (const userInfo of [customerUser, null, undefined, {}]) {
    const access = resolveRepairListAccess({
      userInfo,
      sysPerm: 0,
      cusPerm: 0,
      mapping: {},
    })
    assert.deepEqual(access.tabs, [])
    assert.equal(access.defaultTab, '')
    assert.equal(access.serviceRangeMode, null)
  }
  console.log('T3656_ACCESS_CUSTOMER_NONE=1')
})

test('角色/判据辅助函数：getUserRoleCodes / hasRepairTechnicianRole / hasRepairStaffRole / isWarrantyRepairViewer', () => {
  assert.deepEqual(getUserRoleCodes({ roles: [' Repair_Technician ', 'REPAIR_TECHNICIAN'], role: 'Staff' }), [
    'repair_technician',
    'staff',
  ])
  assert.deepEqual(getUserRoleCodes({ fn_roles: ['site_member'], role: 'STAFF' }), ['site_member', 'staff'])
  assert.deepEqual(getUserRoleCodes(null), [])
  assert.equal(hasRepairTechnicianRole(techUser), true)
  assert.equal(hasRepairTechnicianRole(combined163User), true)
  assert.equal(hasRepairTechnicianRole({ roles: ['merchant_staff'], role: 'staff' }), false)
  assert.equal(hasRepairStaffRole(siteMemberUser), true)
  assert.equal(hasRepairStaffRole(merchantStaffUser), true)
  assert.equal(hasRepairStaffRole(techUser), false)
  assert.equal(hasRepairStaffRole(combined163User), true)
  assert.equal(isWarrantyRepairViewer({ role: 'owner' }), true)
  assert.equal(isWarrantyRepairViewer({ role: ' OWNER ' }), true)
  assert.equal(isWarrantyRepairViewer({ role: 'admin' }), false)
})

test('resolveRepairActiveTab：tab 合法优先、order_id 落服务单、非法 tab 回退默认', () => {
  const tabs = ['warranty', 'service']
  assert.equal(resolveRepairActiveTab(tabs, 'warranty', new URLSearchParams('tab=service')), 'service')
  assert.equal(resolveRepairActiveTab(tabs, 'warranty', new URLSearchParams('order_id=abc')), 'service')
  assert.equal(resolveRepairActiveTab(tabs, 'service', new URLSearchParams('order_id=abc')), 'service')
  assert.equal(resolveRepairActiveTab(tabs, 'warranty', new URLSearchParams('tab=bogus')), 'warranty')
  assert.equal(resolveRepairActiveTab(tabs, 'warranty', new URLSearchParams('')), 'warranty')
  assert.equal(resolveRepairActiveTab(tabs, 'service', new URLSearchParams('')), 'service')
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

test('源码接线：App.jsx 共用 REPAIR_LIST_PERMISSION；MerchantRepairList 统一端点；NotificationCenter 无 ACTION_ROUTES', () => {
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
  assert.match(menuPermSrc, /functionalRoles: \[REPAIR_TECHNICIAN_ROLE, \.\.\.REPAIR_STAFF_ROLE_CODES\]/)
  assert.match(menuPermSrc, /REPAIR_LIST_PERMISSION,/)

  assert.match(listSrc, /resolveRepairListAccess/)
  assert.match(listSrc, /useSearchParams/)
  assert.match(listSrc, /\/merchant\/repair-requests/)
  assert.match(listSrc, /\/admin\/repair-services/)
  assert.doesNotMatch(listSrc, /mode === 'mine'/)
  assert.doesNotMatch(listSrc, /scope=mine/)

  assert.match(notifSrc, /resolveNotificationRoute/)
  assert.doesNotMatch(notifSrc, /ACTION_ROUTES/)
})
