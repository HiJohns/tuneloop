// #3123 R5：维修师档案（`/technician-profiles`）的菜单/路由判定。
//
// 语义来源：`docs/spec/ui/ui.md` §3.25（#2049）——维修师档案 = **商户级人员管理**，
// 菜单与路由统一由 `member:invite`（bit 30）门控；`site_admin` / `site_member`
// 不可见且直接访问被拒；`merchant_admin` 可见。
//
// 判定用的是**生产常量 + 生产判定函数**（`TECHNICIAN_PROFILES_PERMISSION` +
// `checkPermission`），位图由 Go 侧用真实注册表/角色模板算出后经 env 注入，
// 前端不存第二份真值（`frontend-pc` 无组件测试运行器，故走 `node --test`）。
//
// env（缺一即失败，禁止默认值兜底——默认值会让断言与实际位图脱钩）：
//   SITE_ADMIN_CUSPERM / SITE_MEMBER_CUSPERM / MERCHANT_ADMIN_CUSPERM
//   SITE_ADMIN_SYSPERM / SITE_MEMBER_SYSPERM / MERCHANT_ADMIN_SYSPERM
//   CUSPERM_MAPPING_JSON
//
// 输出 token（供 scripts/verify-3123.sh r5 断言）：
//   MENU_SITE_ADMIN_ALLOWED / MENU_SITE_MEMBER_ALLOWED / MENU_MERCHANT_ADMIN_ALLOWED
//   PROTECTED_ROUTE_WIRED
import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

import { checkPermission, TECHNICIAN_PROFILES_PERMISSION } from '../src/config/menuPermissions.js'

const here = path.dirname(fileURLToPath(import.meta.url))
const appJsxPath = path.join(here, '..', 'src', 'App.jsx')

function requireEnv(name) {
  const v = process.env[name]
  assert.ok(v !== undefined && v !== '', `env ${name} is required (injected from the Go-side real bitmaps)`)
  return v
}

const bitmaps = {
  site_admin: {
    cusPerm: Number(requireEnv('SITE_ADMIN_CUSPERM')),
    sysPerm: Number(requireEnv('SITE_ADMIN_SYSPERM')),
    businessRole: 'site_admin',
  },
  site_member: {
    cusPerm: Number(requireEnv('SITE_MEMBER_CUSPERM')),
    sysPerm: Number(requireEnv('SITE_MEMBER_SYSPERM')),
    businessRole: 'site_member',
  },
  merchant_admin: {
    cusPerm: Number(requireEnv('MERCHANT_ADMIN_CUSPERM')),
    sysPerm: Number(requireEnv('MERCHANT_ADMIN_SYSPERM')),
    businessRole: 'merchant_admin',
  },
}

const cusPermMapping = JSON.parse(requireEnv('CUSPERM_MAPPING_JSON'))

function menuVisible(actor) {
  return checkPermission(
    TECHNICIAN_PROFILES_PERMISSION,
    actor.sysPerm,
    actor.cusPerm,
    cusPermMapping,
    { businessRole: actor.businessRole },
  )
}

test('常量只含人员域 member:invite（不得回退到乐器域 instrument:*)', () => {
  assert.deepEqual(TECHNICIAN_PROFILES_PERMISSION, { cusPermCodes: ['member:invite'] })
})

test('site_admin 不可见（instrument:read 不能再让它进来）', () => {
  assert.equal(menuVisible(bitmaps.site_admin), false)
  console.log('MENU_SITE_ADMIN_ALLOWED=0')
})

test('site_member 不可见', () => {
  assert.equal(menuVisible(bitmaps.site_member), false)
  console.log('MENU_SITE_MEMBER_ALLOWED=0')
})

test('merchant_admin 可见（正例，避免过度收紧）', () => {
  assert.equal(menuVisible(bitmaps.merchant_admin), true)
  console.log('MENU_MERCHANT_ADMIN_ALLOWED=1')
})

test('App.jsx 的菜单项与路由守卫引用同一常量（接线计数 = 2）', () => {
  const src = fs.readFileSync(appJsxPath, 'utf8')
  const wired = src.split('TECHNICIAN_PROFILES_PERMISSION').length - 1
  // 1 处 import + 菜单项 + 路由 = 3；只认「使用」点（排除 import 行）。
  const importLines = src.split('\n').filter((l) => l.includes('TECHNICIAN_PROFILES_PERMISSION') && l.trim().startsWith('import'))
  const used = wired - importLines.length
  assert.equal(importLines.length, 1, 'App.jsx must import TECHNICIAN_PROFILES_PERMISSION exactly once')
  assert.equal(used, 2, `menu item + route must both use the shared constant (got ${used})`)
  // 负例：旧字面量不得残留（菜单隐藏了但 URL 直输仍能进 = 本单要防的缺陷）。
  const legacy = src.split('\n').filter((l) => l.includes('/technician-profiles') && l.includes("'instrument:read'"))
  assert.equal(legacy.length, 0, `legacy instrument:read gate on /technician-profiles must be gone: ${legacy.join(' | ')}`)
  console.log('PROTECTED_ROUTE_WIRED=2')
})
