// #2998 R2：PC 乐器详情页「顾客域下单身份门控」接线守卫（node --test，源码接线断言）。
//
// frontend-pc 无 jsdom / @testing-library / vitest（package.json 只有 dev/build/lint），
// 故 UI 行采用源码接线断言 + 两条注入负例 + BASE_REF 修前锚点（Decision Lock D6
// UI static exemption，沿用 #2674 D9 / #2703 D6 / #2733 D6 先例）。
//
// 断言的是用户可见契约的接线：
//   员工身份 → 按钮禁用 + 40312 文案可见（ERROR_CODE_MAP 唯一 owner）+ handleRent 守卫先于 POST；
//   catch → userFacingErrorMessage 透传（禁止回落固定串「创建订单失败」）。
//
// 输出 token 供 scripts/verify-2998.sh r2 机器断言。
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { execFileSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'

const here = dirname(fileURLToPath(import.meta.url))
const ROOT = join(here, '..', '..')
const PAGE_PATH = 'frontend-pc/src/pages/InstrumentDetailUser.jsx'
const page = readFileSync(join(here, '../src/pages/InstrumentDetailUser.jsx'), 'utf8')

const BASE_REF = process.env.BASE_REF || 'origin/develop'

const bit = (v) => (v ? '1' : '0')

// 接线判定（生产源码与注入片段共用同一函数 —— 保证负例真能判红）。
const evaluate = (src) => {
  const importRole = /import \{ isStaffRole \} from '\.\.\/utils\/role'/.test(src)
  const tokenSource = /isStaffRole\(getToken\(\)\)/.test(src) && /import \{[^}]*getToken[^}]*\} from '\.\.\/services\/api'/.test(src)
  const hintSource = /ERROR_CODE_MAP\[40312\]/.test(src) && /import \{ ERROR_CODE_MAP \} from '\.\.\/services\/errorMessages'/.test(src)
  const buttonDisabled = /disabled=\{instrument\.stock_status !== 'available' \|\| staffBlocked\}/.test(src)
  const hintElement = /data-testid="staff-order-blocked-hint"/.test(src)
  const guardIdx = src.indexOf('if (staffBlocked)')
  const postIdx = src.indexOf("api.post('/user/orders'")
  const handlerGuardBeforePost = guardIdx !== -1 && postIdx !== -1 && guardIdx < postIdx
  const catchUsesResolver = /userFacingErrorMessage\(error, '创建订单失败'\)/.test(src)
  const bareGenericGone = !/message\.error\('创建订单失败'\)/.test(src)
  const ok = importRole && tokenSource && hintSource && buttonDisabled && hintElement
    && handlerGuardBeforePost && catchUsesResolver && bareGenericGone
  return {
    ok,
    importRole,
    tokenSource,
    hintSource,
    buttonDisabled,
    hintElement,
    handlerGuardBeforePost,
    catchUsesResolver,
    bareGenericGone,
  }
}

test('R2 生产源码：身份前置 + 40312 文案 + handler 守卫 + 错误透传全部接线', () => {
  const got = evaluate(page)
  const expected = {
    importRole: 'R2_IMPORT_ROLE_UTIL',
    tokenSource: 'R2_TOKEN_SOURCE',
    hintSource: 'R2_HINT_SOURCE_CODE_MAP',
    buttonDisabled: 'R2_BUTTON_DISABLED_BY_STAFF',
    hintElement: 'R2_HINT_ELEMENT',
    handlerGuardBeforePost: 'R2_HANDLER_GUARD_BEFORE_POST',
    catchUsesResolver: 'R2_CATCH_USES_RESOLVER',
    bareGenericGone: 'R2_BARE_GENERIC_GONE',
  }
  for (const [key, tokenName] of Object.entries(expected)) {
    console.log(`${tokenName}=${bit(got[key])}`)
    assert.equal(got[key], true, `${key} must be wired in ${PAGE_PATH}`)
  }
  assert.equal(got.ok, true, 'every wiring assertion must hold')
})

test('R2 修前锚点：BASE_REF 上既无身份门控也无错误透传（真实红）', () => {
  let baseSource = ''
  try {
    baseSource = execFileSync('git', ['show', `${BASE_REF}:${PAGE_PATH}`], { cwd: ROOT, encoding: 'utf8' })
  } catch (error) {
    assert.fail(`cannot read ${BASE_REF}:${PAGE_PATH} — BASE_REF must be the pre-fix base (${error.message})`)
  }
  const lacksGate = !baseSource.includes('staffBlocked') && !baseSource.includes('isStaffRole')
  const lacksResolver = !baseSource.includes('userFacingErrorMessage')
  console.log(`R2_BASE_LACKS_STAFF_GATE=${bit(lacksGate)}`)
  console.log(`R2_BASE_LACKS_RESOLVER=${bit(lacksResolver)}`)
  assert.equal(lacksGate, true, `${BASE_REF} must not contain the staff gate (pre-fix baseline)`)
  assert.equal(lacksResolver, true, `${BASE_REF} must not contain userFacingErrorMessage (pre-fix baseline)`)
  // 修前形态必须被判红（同一条断言函数）
  assert.equal(evaluate(baseSource).ok, false, 'pre-fix page must fail the wiring guard')
})

test('R2 注入负例 1：修前朴素片段（固定串、无身份门控）必须判红', () => {
  const naive = readFileSync(join(here, '../src/pages/InstrumentDetailUser.jsx'), 'utf8')
    .replace(/ *const staffBlocked =[\s\S]*?const staffBlockedHint = ERROR_CODE_MAP\[40312\]\n/, '')
    .replace(/ *if \(staffBlocked\) \{\n *message\.warning\(staffBlockedHint\)\n *return\n *\}\n/, '')
    .replace(/disabled=\{instrument\.stock_status !== 'available' \|\| staffBlocked\}/, "disabled={instrument.stock_status !== 'available'}")
    .replace(/ *\{staffBlocked && \(\n *<Alert[\s\S]*?\/>\n *\)\}\n/, '')
    .replace(/message\.error\(userFacingErrorMessage\(error, '创建订单失败'\)\)/, "message.error('创建订单失败')")
  const got = evaluate(naive)
  console.log(`R2_NAIVE_PREFIX_RED=${bit(got.ok === false)}`)
  assert.equal(got.ok, false, 'naive pre-fix fragment must be rejected')
  assert.equal(got.bareGenericGone, false)
  assert.equal(got.buttonDisabled, false)
  assert.equal(got.hintElement, false)
})

test('R2 注入负例 2：有守卫但删掉可见提示必须判红（只挡住不解释不算修好）', () => {
  const noHint = readFileSync(join(here, '../src/pages/InstrumentDetailUser.jsx'), 'utf8')
    .replace(/ *\{staffBlocked && \(\n *<Alert[\s\S]*?\/>\n *\)\}\n/, '')
  const got = evaluate(noHint)
  console.log(`R2_HINT_REMOVED_RED=${bit(got.hintElement === false && got.ok === false)}`)
  assert.equal(got.hintElement, false, 'removing the hint element must be detected')
  assert.equal(got.ok, false, 'guard without visible hint must be rejected')
})
