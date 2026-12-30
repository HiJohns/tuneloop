// #3123 / #2393 — 维修师档案独立入口下线的回归守卫。
//
// 语义变更（AGENTS.md「语义变更：必须翻转旧断言」）：
//   旧（#3123）：`TECHNICIAN_PROFILES_PERMISSION` 常量 + merchant_admin 菜单可见 +
//                `/technician-profiles` 路由受同一常量门控。
//   新（#2393 D7，Owner 2026-12-10 裁定）：独立菜单/路由/页面下线，访问
//                `/technician-profiles` 直接 404；档案随 `/staff` 成员详情抽屉承载。
//
// 输出 token（供 scripts/verify-2393.sh r8 断言）：
//   TECH_PROFILES_PERMISSION_CONST_ABSENT
//   TECH_PROFILES_MENU_ABSENT
//   TECH_PROFILES_ROUTE_ABSENT
//   STAFF_ROUTE_KEPT
import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

import * as menuPermissions from '../src/config/menuPermissions.js'

const here = path.dirname(fileURLToPath(import.meta.url))
const srcRoot = path.join(here, '..', 'src')
const appJsxPath = path.join(srcRoot, 'App.jsx')
const menuPermissionsPath = path.join(srcRoot, 'config', 'menuPermissions.js')
const legacyPagePath = path.join(srcRoot, 'pages', 'System', 'TechnicianProfiles.jsx')

const bit = (v) => (v ? '1' : '0')
const appSrc = fs.readFileSync(appJsxPath, 'utf8')
const menuPermissionsSrc = fs.readFileSync(menuPermissionsPath, 'utf8')

test('TECHNICIAN_PROFILES_PERMISSION 常量不再导出/引用（#2393 D7）', () => {
  const constAbsent = !Object.prototype.hasOwnProperty.call(menuPermissions, 'TECHNICIAN_PROFILES_PERMISSION')
    && !/\bTECHNICIAN_PROFILES_PERMISSION\b/.test(menuPermissionsSrc)
    && !/\bTECHNICIAN_PROFILES_PERMISSION\b/.test(appSrc)
  console.log(`TECH_PROFILES_PERMISSION_CONST_ABSENT=${bit(constAbsent)}`)
  assert.equal(constAbsent, true, 'TECHNICIAN_PROFILES_PERMISSION must be removed from menuPermissions.js and App.jsx')
})

test('App.jsx 不再包含「维修师档案」菜单项（#2393 D7）', () => {
  const menuAbsent = !appSrc.includes('维修师档案')
    && !/key:\s*['"]\/technician-profiles['"]/.test(appSrc)
  console.log(`TECH_PROFILES_MENU_ABSENT=${bit(menuAbsent)}`)
  assert.equal(menuAbsent, true, 'App.jsx must not render a 维修师档案 menu item')
})

test('App.jsx 不再注册 /technician-profiles 路由且旧页已删除（#2393 D7）', () => {
  const routeAbsent = !/path=["']\/technician-profiles["']/.test(appSrc)
    && !/\bTechnicianProfiles\b/.test(appSrc)
    && !fs.existsSync(legacyPagePath)
  console.log(`TECH_PROFILES_ROUTE_ABSENT=${bit(routeAbsent)}`)
  assert.equal(routeAbsent, true, '/technician-profiles route/import and legacy page must be gone (direct 404)')
})

test('/staff 菜单与路由保留（人员管理仍是唯一入口）', () => {
  const staffKept = /key:\s*['"]\/staff['"]/.test(appSrc)
    && /path=["']\/staff["']/.test(appSrc)
    && /\bStaffManagement\b/.test(appSrc)
  console.log(`STAFF_ROUTE_KEPT=${bit(staffKept)}`)
  assert.equal(staffKept, true, '/staff menu and route must remain wired to StaffManagement')
})
