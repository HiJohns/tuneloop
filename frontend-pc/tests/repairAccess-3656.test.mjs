// #3656 Rev3 R4：PC 维修管理能力/查询纯函数与源码接线断言（node --test，无 DOM）。
// 输出合同 token（scripts/verify-3656.sh r4）：
//   T3656_ACCESS_NORMALIZE=1 T3656_ACCESS_SCOPES=1 T3656_ACCESS_INVALID_NONE=1
//   T3656_SOURCE_MENU_LABEL=1 T3656_SOURCE_BREADCRUMB_TITLE=1 T3656_SOURCE_NO_CARD_TITLE=1
//   T3656_SOURCE_SERVER_ACCESS=1 T3656_SOURCE_PAGE_SIZE=1 T3656_SOURCE_NO_DEFAULT_RANGE=1
import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

import { checkPermission, REPAIR_LIST_PERMISSION } from '../src/config/menuPermissions.js'
import {
  DEFAULT_PAGE_SIZE,
  PAGE_SIZE_OPTIONS,
  normalizeRepairAccess,
  resolveRepairActiveTab,
  resolveRepairListAccess,
  resolveRepairListQuery,
  resolveScopeLabel,
  sumRepairServiceQuoteCents,
} from '../src/utils/repairAccess.js'

const here = path.dirname(fileURLToPath(import.meta.url))
const srcDir = path.join(here, '..', 'src')

const merchantStaffAccess = {
  context: 'merchant',
  roles: ['merchant_staff'],
  tabs: ['service', 'warranty'],
  default_tab: 'service',
  work_scopes: ['all', 'unassigned'],
  default_work_scope: 'all',
  service_scopes: ['all'],
  default_service_scope: 'all',
  can_claim: false,
}
const techAccess = {
  context: 'merchant',
  roles: ['repair_technician'],
  tabs: ['service', 'warranty'],
  default_tab: 'service',
  work_scopes: ['mine', 'unassigned'],
  default_work_scope: 'mine',
  service_scopes: ['mine'],
  default_service_scope: 'mine',
  can_claim: true,
}
const combinedAccess = {
  context: 'merchant',
  roles: ['merchant_admin', 'repair_technician'],
  tabs: ['service', 'warranty'],
  default_tab: 'service',
  work_scopes: ['all', 'mine', 'unassigned'],
  default_work_scope: 'all',
  service_scopes: ['all', 'mine'],
  default_service_scope: 'all',
  can_claim: true,
}
const siteAccess = {
  context: 'site',
  roles: ['site_member'],
  tabs: ['warranty'],
  default_tab: 'warranty',
  work_scopes: ['all', 'mine'],
  default_work_scope: 'all',
  service_scopes: [],
  default_service_scope: '',
  can_claim: false,
}
const emptyAccess = {
  context: 'none',
  roles: [],
  tabs: [],
  default_tab: '',
  work_scopes: [],
  default_work_scope: '',
  service_scopes: [],
  default_service_scope: '',
  can_claim: false,
}

test('normalizeRepairAccess：合法 payload 保序规范化，非法/缺失 fail-closed', () => {
  const ms = normalizeRepairAccess(merchantStaffAccess)
  assert.deepEqual(ms.tabs, ['service', 'warranty'])
  assert.equal(ms.defaultTab, 'service')
  assert.deepEqual(ms.workScopes, ['all', 'unassigned'])
  assert.equal(ms.defaultWorkScope, 'all')
  assert.deepEqual(ms.serviceScopes, ['all'])
  assert.equal(ms.defaultServiceScope, 'all')
  assert.equal(ms.canClaim, false)

  const tech = resolveRepairListAccess({ repairAccess: techAccess })
  assert.deepEqual(tech.tabs, ['service', 'warranty'])
  assert.equal(tech.defaultTab, 'service')
  assert.deepEqual(tech.workScopes, ['mine', 'unassigned'])
  assert.deepEqual(tech.serviceScopes, ['mine'])
  assert.equal(tech.canClaim, true)

  const combined = resolveRepairListAccess({ repairAccess: combinedAccess })
  assert.deepEqual(combined.workScopes, ['all', 'mine', 'unassigned'])
  assert.deepEqual(combined.serviceScopes, ['all', 'mine'])

  const site = normalizeRepairAccess(siteAccess)
  assert.deepEqual(site.tabs, ['warranty'])
  assert.equal(site.defaultTab, 'warranty')
  assert.deepEqual(site.workScopes, ['all', 'mine'])
  assert.deepEqual(site.serviceScopes, [])
  console.log('T3656_ACCESS_NORMALIZE=1')
})

test('resolveRepairListQuery / resolveScopeLabel：scope 与分页 25/50、时间仅设置后发送', () => {
  assert.deepEqual([...PAGE_SIZE_OPTIONS], [25, 50])
  assert.equal(DEFAULT_PAGE_SIZE, 25)
  assert.equal(resolveScopeLabel('all'), '全部')
  assert.equal(resolveScopeLabel('mine'), '我的')
  assert.equal(resolveScopeLabel('unassigned'), '未分配')
  assert.equal(resolveScopeLabel('bogus'), '')

  const base = resolveRepairListQuery({ tab: 'service', scope: 'mine', page: 1 })
  assert.equal(base.page, 1)
  assert.equal(base.page_size, 25)
  assert.equal(base.scope, 'mine')
  assert.equal(base.status, undefined)
  assert.equal(base.start, undefined)
  assert.equal(base.end, undefined)

  const withAll = resolveRepairListQuery({
    tab: 'warranty', scope: 'unassigned', page: 2, pageSize: 50, status: 'repairing',
    range: ['2026-12-19T00:00:00.000Z', '2026-12-20T00:00:00.000Z'],
  })
  assert.equal(withAll.page, 2)
  assert.equal(withAll.page_size, 50)
  assert.equal(withAll.scope, 'unassigned')
  assert.equal(withAll.status, 'repairing')
  assert.equal(withAll.start, '2026-12-19T00:00:00.000Z')
  assert.equal(withAll.end, '2026-12-20T00:00:00.000Z')

  // 非法 page_size 回落默认 25
  assert.equal(resolveRepairListQuery({ pageSize: 20 }).page_size, 25)
  // range 为空时不发送 start/end（无常驻「全部（时间）」默认范围）
  assert.equal(resolveRepairListQuery({ range: null }).start, undefined)
  assert.equal(resolveRepairListQuery({ range: [] }).end, undefined)
  console.log('T3656_ACCESS_SCOPES=1')
})

test('normalizeRepairAccess 非法 payload → 空能力 fail-closed', () => {
  const normalizedEmpty = normalizeRepairAccess(emptyAccess)
  const invalidPayloads = [
    null,
    undefined,
    {},
    { ...merchantStaffAccess, tabs: ['service', 'warranty', 'bogus'] },
    { ...merchantStaffAccess, tabs: ['service', 'service'] },
    { ...merchantStaffAccess, default_tab: 'warranty', tabs: ['service'] },
    { ...merchantStaffAccess, service_scopes: ['all', 'unassigned'] },
    { ...merchantStaffAccess, work_scopes: ['all', 'bogus'] },
    { ...merchantStaffAccess, default_work_scope: 'mine' },
    { ...siteAccess, service_scopes: ['all'], tabs: ['service'] },
    { ...techAccess, can_claim: true, tabs: [] },
  ]
  for (const payload of invalidPayloads) {
    const access = normalizeRepairAccess(payload)
    assert.deepEqual(access, normalizedEmpty, `expected fail-closed for ${JSON.stringify(payload)}`)
  }
  assert.deepEqual(normalizeRepairAccess(emptyAccess), normalizedEmpty)
  console.log('T3656_ACCESS_INVALID_NONE=1')
})

test('resolveRepairActiveTab：tab 合法优先、order_id 落服务单、非法 tab 回退默认', () => {
  const tabs = ['service', 'warranty']
  assert.equal(resolveRepairActiveTab(tabs, 'service', new URLSearchParams('tab=warranty')), 'warranty')
  assert.equal(resolveRepairActiveTab(tabs, 'service', new URLSearchParams('order_id=abc')), 'service')
  assert.equal(resolveRepairActiveTab(['warranty'], 'warranty', new URLSearchParams('order_id=abc')), 'warranty')
  assert.equal(resolveRepairActiveTab(tabs, 'service', new URLSearchParams('tab=bogus')), 'service')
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
})

test('源码接线：菜单/面包屑常量、服务端 repair_access、页面端点/分页、无重复标题与默认 30 天', () => {
  const appSrc = fs.readFileSync(path.join(srcDir, 'App.jsx'), 'utf8')
  const menuPermSrc = fs.readFileSync(path.join(srcDir, 'config', 'menuPermissions.js'), 'utf8')
  const protectedSrc = fs.readFileSync(path.join(srcDir, 'components', 'ProtectedRoute.jsx'), 'utf8')
  const listSrc = fs.readFileSync(path.join(srcDir, 'pages', 'admin', 'repair', 'MerchantRepairList.jsx'), 'utf8')
  const accessSrc = fs.readFileSync(path.join(srcDir, 'utils', 'repairAccess.js'), 'utf8')
  const notifSrc = fs.readFileSync(path.join(srcDir, 'components', 'NotificationCenter.jsx'), 'utf8')

  assert.ok(appSrc.includes('REPAIR_MENU_LABEL'))
  assert.ok(appSrc.includes("label: REPAIR_MENU_LABEL"))
  assert.ok(appSrc.includes('REPAIR_ROUTE_TITLE'))
  assert.ok(appSrc.includes("title: REPAIR_ROUTE_TITLE"))
  assert.ok(appSrc.includes("'/repair/requests'"))
  const appUsage = appSrc.split('REPAIR_LIST_PERMISSION').length - 1 - appSrc.split('\n').filter((l) => l.includes('REPAIR_LIST_PERMISSION') && l.trim().startsWith('import')).length
  assert.equal(appUsage, 2, 'menu + route must both use REPAIR_LIST_PERMISSION')
  console.log('T3656_SOURCE_MENU_LABEL=1')
  console.log('T3656_SOURCE_BREADCRUMB_TITLE=1')

  assert.equal(menuPermSrc.includes("const REPAIR_MENU_LABEL = '维修管理'"), true)
  assert.equal(menuPermSrc.includes("const REPAIR_ROUTE_TITLE = '维修管理'"), true)
  assert.ok(menuPermSrc.includes('excludeSystemRoles: true'))
  assert.ok(menuPermSrc.includes('REPAIR_TECHNICIAN_ROLE'))
  assert.ok(menuPermSrc.includes('...REPAIR_STAFF_ROLE_CODES'))
  assert.match(protectedSrc, /excludeSystemRoles/)
  assert.doesNotMatch(protectedSrc, /if \(isSystemLevelRole\(userInfo\)\) \{\s*return children\s*\}/)

  assert.doesNotMatch(listSrc, /Card\s+title="维修管理"/)
  assert.doesNotMatch(listSrc, /维修工单列表/)
  assert.doesNotMatch(listSrc, /维修管理/)
  assert.ok(listSrc.includes("api.get('/site-members/me')"))
  assert.ok(listSrc.includes('/merchant/repair-requests'))
  assert.ok(listSrc.includes('/admin/repair-services'))
  assert.ok(listSrc.includes('resolveRepairListQuery'))
  assert.ok(listSrc.includes('/user/repair-services/'))
  assert.ok(listSrc.includes('/claim'))
  assert.ok(listSrc.includes('PAGE_SIZE_OPTIONS'))
  assert.ok(accessSrc.includes('PAGE_SIZE_OPTIONS'))
  assert.ok(accessSrc.includes('DEFAULT_PAGE_SIZE = 25'))
  assert.doesNotMatch(listSrc, /dayjs\(\)\.subtract\(30/)
  assert.doesNotMatch(listSrc, /scope=site/)
  console.log('T3656_SOURCE_NO_CARD_TITLE=1')
  console.log('T3656_SOURCE_SERVER_ACCESS=1')
  console.log('T3656_SOURCE_PAGE_SIZE=1')
  console.log('T3656_SOURCE_NO_DEFAULT_RANGE=1')

  assert.ok(notifSrc.includes('resolveNotificationRoute'))
  assert.doesNotMatch(notifSrc, /ACTION_ROUTES/)
})

test('checkPermission 基础语义保持（functionalRoles/businessRoles/平台排除）', () => {
  assert.equal(checkPermission(REPAIR_LIST_PERMISSION, 0, 0, {}, { roles: ['repair_technician'], businessRole: 'site_member' }), true)
  assert.equal(checkPermission(REPAIR_LIST_PERMISSION, 0, 0, {}, { roles: [], role: 'USER', businessRole: 'customer' }), false)
  assert.equal(checkPermission(REPAIR_LIST_PERMISSION, 0, 0, {}, { businessRole: 'system_admin', roles: ['namespace_admin'] }), false)
})
