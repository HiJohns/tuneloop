// #3783 R2：PC 页面/后端/移动端源码接线静态守卫（node --test，源码结构断言）。
//
// frontend-pc 无 jsdom / @testing-library / vitest（沿用 #2998 D6 UI static exemption）：
// R2 只断言生产源码接线与边界未被文案改动破坏，不声称真实浏览器渲染。
// 三条注入负例（旧字面量提示 / 删 Alert / 删守卫）必须判红，证明断言非恒真。
//
// 输出 token 供 scripts/verify-3783.sh r2 机器断言。
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'

const here = dirname(fileURLToPath(import.meta.url))
const ROOT = join(here, '..', '..')
const bit = (v) => (v ? '1' : '0')

const PAGE_PATH = 'frontend-pc/src/pages/InstrumentDetailUser.jsx'
const BACKEND_PATH = 'backend/handlers/user_rental.go'
const MOBILE_FILES = [
  'frontend-mobile/src/services/errorMessages.js',
  'frontend-mobile/src/pages/Cart.jsx',
  'frontend-mobile/src/pages/Checkout.jsx',
  'frontend-mobile/src/pages/Payment.jsx',
  'frontend-mobile/src/pages-weapp/Checkout.jsx',
  'frontend-mobile/src/pages-weapp/payment/Payment.jsx',
]

const page = readFileSync(join(ROOT, PAGE_PATH), 'utf8')
const backend = readFileSync(join(ROOT, BACKEND_PATH), 'utf8')
const mobileSources = MOBILE_FILES.map((rel) => readFileSync(join(ROOT, rel), 'utf8'))

// 生产源码与注入片段共用同一页面判定函数（负例必须能被同一函数判红）。
const evaluatePage = (src) => {
  const hintUsesCodeMap = /ERROR_CODE_MAP\[40312\]/.test(src)
    && /import \{ ERROR_CODE_MAP \} from '\.\.\/services\/errorMessages'/.test(src)
  const buttonDisabled = /disabled=\{instrument\.stock_status !== 'available' \|\| staffBlocked\}/.test(src)
  const hintAlert = /data-testid="staff-order-blocked-hint"/.test(src) && /<Alert\b/.test(src)
  const guardIdx = src.indexOf('if (staffBlocked)')
  const postIdx = src.indexOf("api.post('/user/orders'")
  const guardBeforePost = guardIdx !== -1 && postIdx !== -1 && guardIdx < postIdx
  const catchUsesResolver = /userFacingErrorMessage\(error, '创建订单失败'\)/.test(src)
  const noOldCopy = !src.includes('切换到顾客身份') && !src.includes('员工账户不支持下单')
  return {
    hintUsesCodeMap,
    buttonDisabled,
    hintAlert,
    guardBeforePost,
    catchUsesResolver,
    noOldCopy,
    ok: hintUsesCodeMap && buttonDisabled && hintAlert && guardBeforePost && catchUsesResolver && noOldCopy,
  }
}

const fnBody = (src, name) => {
  const marker = `func (h *UserRentalHandler) ${name}(`
  const start = src.indexOf(marker)
  if (start === -1) return ''
  const rest = src.slice(start + 1)
  const next = rest.indexOf('\nfunc ')
  return next === -1 ? src.slice(start) : src.slice(start, start + 1 + next)
}

const evaluateBackendGate = (src, name) => {
  const body = fnBody(src, name)
  const gateIdx = body.indexOf('middleware.IsStaffContext')
  const forbidIdx = body.indexOf('http.StatusForbidden')
  const codeIdx = body.indexOf('40312')
  const returns = /\breturn\b/.test(body.slice(gateIdx === -1 ? 0 : gateIdx))
  return gateIdx !== -1 && forbidIdx > gateIdx && codeIdx > forbidIdx && returns
}

const evaluateMobile = (sources) => {
  const errorMap = sources[0]
  const pages = sources.slice(1)
  const mapUnchanged = /40312:\s*'员工账户不支持下单，请切换到顾客身份后使用'/.test(errorMap)
  const pagesUnchanged = pages.every((src) => src.includes('请切换到顾客身份后使用')
    && !src.includes('PC 后台')
    && !src.includes('微信小程序'))
  return mapUnchanged && pagesUnchanged
}

test('R2 生产源码：提示来源/按钮禁用/Alert/守卫先于 POST/catch resolver/页面无旧串', () => {
  const got = evaluatePage(page)
  const expected = {
    hintUsesCodeMap: 'R2_HINT_USES_CODE_MAP',
    buttonDisabled: 'R2_BUTTON_DISABLED_PRESERVED',
    hintAlert: 'R2_HINT_ALERT_PRESENT',
    guardBeforePost: 'R2_GUARD_BEFORE_POST',
    catchUsesResolver: 'R2_CATCH_USES_RESOLVER',
    noOldCopy: 'R2_NO_OLD_COPY_IN_PAGE',
  }
  for (const [key, token] of Object.entries(expected)) {
    console.log(`${token}=${bit(got[key])}`)
    assert.equal(got[key], true, `${key} must hold in ${PAGE_PATH}`)
  }
  assert.equal(got.ok, true)
})

test('R2 后端门控：单件与 /batch 两入口均保留 IsStaffContext → 403 + 40312', () => {
  const single = evaluateBackendGate(backend, 'CreateOrder')
  const batch = evaluateBackendGate(backend, 'BatchCreateOrder')
  const dual = fnBody(backend, 'CreateOrder').length > 0 && fnBody(backend, 'BatchCreateOrder').length > 0
  const preserved = single && batch && dual
  console.log(`R2_BACKEND_GATE_PRESERVED=${bit(preserved)}`)
  console.log(`R2_BACKEND_DUAL_PATH=${bit(dual)}`)
  assert.equal(preserved, true, 'single and batch order endpoints must keep the 40312 staff gate')
  assert.equal(dual, true, 'both CreateOrder and BatchCreateOrder must exist')
})

test('R2 移动端边界：mobile 40312 字面量与阻断页面文案保持不变', () => {
  const unchanged = evaluateMobile(mobileSources)
  console.log(`R2_MOBILE_UI_UNCHANGED=${bit(unchanged)}`)
  assert.equal(unchanged, true, 'mobile error map and blocked pages must remain unchanged')
})

test('R2 注入负例 1：页面硬编码旧字面量提示必须判红', () => {
  const mutated = page.replace(
    /const staffBlockedHint = ERROR_CODE_MAP\[40312\]/,
    "const staffBlockedHint = '员工账户不支持下单，请切换到顾客身份后使用'",
  )
  const got = evaluatePage(mutated)
  const red = got.ok === false && (got.hintUsesCodeMap === false || got.noOldCopy === false)
  console.log(`R2_NEGATIVE_OLD_HINT_RED=${bit(red)}`)
  assert.equal(red, true, 'hardcoding the old copy must be rejected')
})

test('R2 注入负例 2：删除 Alert 可见提示必须判红', () => {
  const mutated = page.replace(/\{staffBlocked && \(\s*<Alert[\s\S]*?\/>\s*\)\}\n/, '')
  const got = evaluatePage(mutated)
  const red = got.ok === false && got.hintAlert === false
  console.log(`R2_NEGATIVE_NO_HINT_RED=${bit(red)}`)
  assert.equal(red, true, 'removing the visible Alert must be rejected')
})

test('R2 注入负例 3：删除 handleRent 前置守卫必须判红', () => {
  const mutated = page.replace(/if \(staffBlocked\) \{\s*message\.warning\(staffBlockedHint\)\s*return\s*\}\n/, '')
  const got = evaluatePage(mutated)
  const red = got.ok === false && got.guardBeforePost === false
  console.log(`R2_NEGATIVE_NO_GUARD_RED=${bit(red)}`)
  assert.equal(red, true, 'removing the handleRent guard must be rejected')
})
