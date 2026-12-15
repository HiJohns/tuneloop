// #3157 R2：PC 顶栏身份接线守卫（node --test，源码结构断言 + 注入负例）。
//
// frontend-pc 无 jsdom / @testing-library，故按 Decision Lock D-6 使用源码结构
// 断言（沿用 #3428 / #3519 先例）：
//   * App.jsx 的 /users/me 响应消费 tenant_name 与 site_name；
//   * 顶栏使用 utils/identity.js 的 buildTopbarIdentity 渲染身份行；
//   * 3 个注入变异（删 tenant_name / 删 site_name / 顶栏改回旧渲染）必须被判红。
//
// 输出 `PC_*` token 供 scripts/verify-3157.sh r2 机器断言。
import test from 'node:test'
import assert from 'node:assert/strict'
import { appendFileSync, readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'

const here = dirname(fileURLToPath(import.meta.url))
const TOKEN_FILE = process.env.VERIFY_TOKEN_FILE || ''
const APP_PATH = join(here, '..', 'src/App.jsx')
const APP_SOURCE = readFileSync(APP_PATH, 'utf8')

const bit = (v) => (v ? '1' : '0')

function emit(name, value) {
  const line = `${name}=${bit(value)}`
  console.log(line)
  if (TOKEN_FILE) appendFileSync(TOKEN_FILE, `${line}\n`)
}

// 生产源码与注入片段共用同一判定函数 —— 保证负例真能判红。
const evaluateWiring = (code) => ({
  meTenant: /const tenantName = typeof data\.tenant_name === 'string'/.test(code) &&
    /tenantName[,}]/.test(code),
  meSite: /const siteName = typeof data\.site_name === 'string'/.test(code) &&
    /siteName[,}]/.test(code),
  topbarUsesIdentity: /import \{ buildTopbarIdentity \} from '\.\/utils\/identity'/.test(code) &&
    /buildTopbarIdentity\(\{[\s\S]{0,260}tenantName:\s*userInfo\.tenantName[\s\S]{0,120}siteName:\s*userInfo\.siteName[\s\S]{0,120}businessRole:\s*userInfo\.businessRole[\s\S]{0,40}\}\)/.test(code),
})

const TOPBAR_IDENTITY_BLOCK = `                  <span className="text-gray-700 font-medium">
                    {buildTopbarIdentity({
                      name: userInfo.name,
                      email: userInfo.email,
                      tenantName: userInfo.tenantName,
                      siteName: userInfo.siteName,
                      businessRole: userInfo.businessRole,
                    })}
                  </span>`

const OLD_TOPBAR = `                  <span className="text-gray-700 font-medium">
                    {userInfo.name || userInfo.email}
                  </span>
                  <span className="px-2 py-1 bg-blue-100 text-blue-700 rounded text-xs font-medium">
                    {businessRoleLabel(userInfo.businessRole)}
                  </span>`

test('R2-1: App.jsx 消费 /users/me 的 tenant_name 与 site_name', () => {
  const got = evaluateWiring(APP_SOURCE)
  emit('PC_ME_TENANT', got.meTenant)
  emit('PC_ME_SITE', got.meSite)
  assert.equal(got.meTenant, true, 'App.jsx 必须消费 data.tenant_name 并写入 userInfo.tenantName')
  assert.equal(got.meSite, true, 'App.jsx 必须消费 data.site_name 并写入 userInfo.siteName')
})

test('R2-2: 顶栏使用 buildTopbarIdentity 渲染身份行', () => {
  const got = evaluateWiring(APP_SOURCE)
  emit('PC_TOPBAR_USES_IDENTITY', got.topbarUsesIdentity)
  assert.equal(got.topbarUsesIdentity, true, '顶栏必须调用 buildTopbarIdentity 并传入 /users/me 字段')
  assert.equal(APP_SOURCE.includes('{businessRoleLabel(userInfo.businessRole)}'), false, '顶栏不得重复渲染第二份角色徽标')
})

test('R2-3: 注入负例（删 tenant_name / 删 site_name / 旧顶栏渲染）必须被判红', () => {
  const withoutTenant = APP_SOURCE.replace(
    "const tenantName = typeof data.tenant_name === 'string' ? data.tenant_name.trim() : ''",
    "const tenantName = ''",
  )
  const withoutSite = APP_SOURCE.replace(
    "const siteName = typeof data.site_name === 'string' ? data.site_name.trim() : ''",
    "const siteName = ''",
  )
  const withOldTopbar = APP_SOURCE.replace(TOPBAR_IDENTITY_BLOCK, OLD_TOPBAR)

  assert.notEqual(withoutTenant, APP_SOURCE, '负例注入失败：未找到 tenant_name 消费')
  assert.notEqual(withoutSite, APP_SOURCE, '负例注入失败：未找到 site_name 消费')
  assert.notEqual(withOldTopbar, APP_SOURCE, '负例注入失败：未找到顶栏 buildTopbarIdentity 块')

  const negRed = !evaluateWiring(withoutTenant).meTenant &&
    !evaluateWiring(withoutSite).meSite &&
    !evaluateWiring(withOldTopbar).topbarUsesIdentity
  emit('PC_WIRING_NEG_RED', negRed)
  assert.equal(negRed, true, '3 个注入负例必须全部被检测器判红')
})

test('R2-4: 无本地组织推导（不按 tid/oid 猜组织名）', () => {
  assert.equal(/tenantName\s*[:=][^\n]*(tid|oid)/.test(APP_SOURCE), false, '组织名不得由 tid/oid 推导')
  assert.equal(/siteName\s*[:=][^\n]*(tid|oid)/.test(APP_SOURCE), false, '组织名不得由 tid/oid 推导')
})
