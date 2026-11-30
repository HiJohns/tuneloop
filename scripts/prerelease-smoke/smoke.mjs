// 预生产 PC 页面渲染冒烟（自动化） — scripts/prerelease-smoke/
//
// 用途：每次 `make release`（预生产部署）后，自动验证「主线页面能渲染、无 JS 崩溃、无空白页」。
// 与业务逻辑无关：`/api/**` 全部 stub，因此只验证**前端接线**——这正是「构建通过 + 文案在
// 产物里，但页面渲染崩了」这类问题（React 渲染期异常会被静默吞掉，回退上一次有效渲染）的高发区。
//
// 依赖：playwright-core（**可选**）。缺失时输出 `SKIP:playwright-missing` 并以 exit 78 退出，
// 不伪造 PASS/FAIL。安装示例（不入 package.json，避免污染前端依赖树）：
//   cd /tmp/opencode/pw-smoke && npm i playwright-core
//   export NODE_PATH=/tmp/opencode/pw-smoke/node_modules
//
// 用法：
//   node scripts/prerelease-smoke/smoke.mjs [--base URL] [--json out.json]
//   环境变量：PW_CHROME=<chrome 可执行文件路径>（默认自动探测 ~/.cache/ms-playwright/chromium-*/chrome-linux*/chrome）
//
// 退出码：0=全部 PASS；1=有 FAIL；2=致命错误；78=缺少 playwright（SKIP）
import { existsSync, readdirSync, writeFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { homedir } from 'node:os'
import { basename, join } from 'node:path'

const args = process.argv.slice(2)
const getArg = (k, d) => { const i = args.indexOf(k); return i >= 0 ? args[i + 1] : d }
const BASE = getArg('--base', process.env.SMOKE_BASE || 'https://preweb.cadenzayueqi.com')
const JSON_OUT = getArg('--json', '')

function detectChrome() {
  if (process.env.PW_CHROME && existsSync(process.env.PW_CHROME)) return process.env.PW_CHROME
  const root = join(homedir(), '.cache', 'ms-playwright')
  if (!existsSync(root)) return ''
  for (const dir of readdirSync(root).filter((d) => d.startsWith('chromium-')).sort().reverse()) {
    for (const sub of ['chrome-linux64/chrome', 'chrome-linux/chrome']) {
      const p = join(root, dir, sub)
      if (existsSync(p)) return p
    }
  }
  return ''
}

// playwright-core 为可选依赖：先按脚本自身位置解析，再用 PW_MODULE_DIR 兜底
// （ESM 不认 NODE_PATH，故必须显式构造 require 基准，否则会误报 SKIP）。
let chromium
async function loadPlaywright() {
  try {
    return await import('playwright-core')
  } catch { /* fallthrough */ }
  const dir = process.env.PW_MODULE_DIR
  if (dir) {
    try {
      const req = createRequire(join(dir, basename(import.meta.filename || 'smoke.mjs')))
      return req('playwright-core')
    } catch { /* fallthrough */ }
  }
  return null
}
const pw = await loadPlaywright()
if (!pw || !pw.chromium) {
  console.log('SKIP:playwright-missing（可选依赖缺失，未执行渲染冒烟；`cd /tmp/opencode/pw-smoke && npm i playwright-core` 后设置 PW_MODULE_DIR 重跑；勿据此判 PASS/FAIL）')
  process.exit(78)
}
chromium = pw.chromium

const CHROME = detectChrome()
if (!CHROME) {
  console.log('SKIP:chromium-missing（~/.cache/ms-playwright 下未找到 chromium；设置 PW_CHROME 后重跑）')
  process.exit(78)
}

// 主线路由（按业务重要性；不含 :id 动态页与 /callback）
const ROUTES = [
  ['/', '登录后首页'],
  ['/merchants', '商户管理'],
  ['/instruments/list', '乐器列表'],
  ['/site/stock', '库存监控'],
  ['/orders', '订单列表'],
  ['/warehouse', '库管工作台'],
  ['/staff', '人员管理'],
  ['/organization/sites', '网点管理'],
  ['/system/user-management', '用户管理'],
  ['/merchant/profile', '商户资料'],
  ['/pricing/config', '定价配置'],
  ['/lease/ledger', '租赁台账'],
  ['/system/audit-logs', '审计日志'],
  ['/repair/requests', '维修工单'],
  ['/finance', '财务配置'],
]

const CONFIG = {
  code: 20000,
  data: {
    appName: 'TuneLoop', version: 'smoke', build: 'smoke', debug_mode: true,
    pc: { iamClientId: 'tuneloop-pre_web', iamExternalUrl: 'https://preiam.cadenzayueqi.com' },
    face_verify: { auto_enabled: false, provider: 'eid' },
  },
}
const LIST_STUB = { code: 20000, data: { list: [], total: 0, page: 1, page_size: 20 } }
const ME_STUB = {
  code: 20000,
  data: {
    id: 'smoke-user', name: '冒烟账号', nickname: '冒烟账号', email: 'smoke@example.com',
    role: 'NAMESPACE_ADMIN', business_role: 'system_admin', tenant_id: '', org_id: '',
    is_profile_completed: true, onboarding_completed: true, membership_level_id: null,
    credit_score: 600, prepaid_points: 0,
  },
}

// 约定以数组返回的端点（页面直接 .map 使用）——stub 形状错了会被误判成「页面崩溃」
const ARRAY_ENDPOINTS = /\/(categories|properties|property-options|levels|instrument-levels|filter-options|options|statuses|roles|permissions|enums|dropdowns?)$/

function stubFor(url) {
  const p = new URL(url).pathname
  if (p === '/api/config') return CONFIG
  if (p.startsWith('/api/users/me')) return ME_STUB
  if (p.startsWith('/api/auth/')) return { code: 20000, data: { ok: true } }
  if (ARRAY_ENDPOINTS.test(p)) return { code: 20000, data: [] }
  if (/^\/api\/(admin\/)?(instruments|orders|merchants|sites|staff|users|repairs|repair)/.test(p)) return LIST_STUB
  return { code: 20000, data: { list: [], total: 0 } }
}

const results = []
const browser = await chromium.launch({ executablePath: CHROME, headless: true })
const ctx = await browser.newContext({ ignoreHTTPSErrors: true, viewport: { width: 1440, height: 900 } })

await ctx.addInitScript(() => {
  localStorage.setItem('token', 'smoke.eyJzdWIiOiJzbW9rZSJ9.token')
  localStorage.setItem('token_expiry', String(Date.now() + 3600 * 1000))
  localStorage.setItem('user_role', 'NAMESPACE_ADMIN')
  localStorage.setItem('user_business_role', 'system_admin')
  localStorage.setItem('user_sys_perm', String(2 ** 30 - 1))
  localStorage.setItem('user_cus_perm', String(2 ** 30 - 1))
  localStorage.setItem('user_info', JSON.stringify({ id: 'smoke-user', name: '冒烟账号', role: 'NAMESPACE_ADMIN' }))
})

await ctx.route('**/api/**', async (route) => {
  await route.fulfill({
    status: 200,
    contentType: 'application/json',
    headers: { 'access-control-allow-origin': '*' },
    body: JSON.stringify(stubFor(route.request().url())),
  })
})

for (const [path, label] of ROUTES) {
  const page = await ctx.newPage()
  const pageErrors = []
  const consoleErrors = []
  page.on('pageerror', (e) => pageErrors.push(String(e && e.message ? e.message : e)))
  page.on('console', (m) => { if (m.type() === 'error') consoleErrors.push(m.text().slice(0, 200)) })
  let status = null
  try {
    const resp = await page.goto(`${BASE}${path}`, { waitUntil: 'domcontentloaded', timeout: 30000 })
    status = resp ? resp.status() : null
    await page.waitForTimeout(1200)
    const bodyText = (await page.locator('body').innerText().catch(() => '')) || ''
    const fatal = pageErrors.filter((m) => !/ResizeObserver|benign/i.test(m))
    results.push({
      path, label, status,
      textLen: bodyText.trim().length,
      blank: bodyText.trim().length < 20,
      pageErrors: fatal,
      consoleErrors: consoleErrors.filter((c) => !/favicon|Download the React DevTools|antd v5 support/i.test(c)),
      hasObjectObject: bodyText.includes('[object Object]'),
      asciiLeak: /Failed to fetch|NetworkError when attempting|Load failed/.test(bodyText),
    })
  } catch (e) {
    results.push({ path, label, status, error: String(e.message || e).slice(0, 200) })
  } finally {
    await page.close()
  }
}
await browser.close()

const pass = (r) => !r.error && r.status === 200 && !r.blank && r.pageErrors.length === 0 && !r.hasObjectObject && !r.asciiLeak
console.log('ROUTE\tSTATUS\tTEXT_LEN\tBLANK\tPAGEERR\tCONSOLE_ERR\tOBJ\tASCII\tRESULT\tLABEL')
for (const r of results) {
  console.log([
    r.path, r.status ?? '-', r.textLen ?? '-', r.blank ? 1 : 0,
    r.pageErrors ? r.pageErrors.length : '-', r.consoleErrors ? r.consoleErrors.length : '-',
    r.hasObjectObject ? 1 : 0, r.asciiLeak ? 1 : 0, pass(r) ? 'PASS' : 'FAIL', r.label,
  ].join('\t'))
}
const failed = results.filter((r) => !pass(r))
console.log(`\nROUTES=${results.length} PASS=${results.length - failed.length} FAIL=${failed.length}`)
for (const r of failed) {
  if (r.pageErrors && r.pageErrors.length) console.log(`  ${r.path} pageerror: ${r.pageErrors[0]}`)
  if (r.error) console.log(`  ${r.path} error: ${r.error}`)
}
if (JSON_OUT) {
  writeFileSync(JSON_OUT, JSON.stringify({ base: BASE, at: new Date().toISOString(), results }, null, 2))
}
process.exit(failed.length === 0 ? 0 : 1)
