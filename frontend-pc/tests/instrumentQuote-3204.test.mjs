// #3204 R6：PC 顾客端「确认租赁」报价接线守卫（结构断言）。
//
// 为什么是结构断言而不是渲染：frontend-pc 没有组件测试运行器（package.json 只有
// dev/build/preview/lint，无 vitest/jsdom/@testing-library），按计划 D6 走
// `evidence_type: static` + Owner 豁免；真实浏览器点击由发布后冒烟承担（D9）。
//
// 本守卫锁住 5 条不变量（任一被破坏 → verify-3204.sh r6 判红）：
//   1. POST /rental/calculate 调用点恰好 1 处（D4：PC 成为唯一调用方）；
//   2. 页面内不再出现 `daily_rent * rentalDays` 之类的本地计价公式（F5 翻转）；
//   3. 下单 payload 提交 `rent_days`（D3：服务端权威天数，防 N+1 天实收）；
//   4. 确认框渲染分段行容器与合计容器（rental-quote-tiers / rental-quote-total）；
//   5. 报价未就绪（loading/error）时「确认订单」禁用（失败不回落本地金额）。
//
// 同时注入两条负例（回填旧公式 / 删除 rent_days），要求守卫必须判红——防止恒真断言。
//
// 输出 token（供 scripts/verify-3204.sh r6 断言）：
//   L6_QUOTE_CALL_SITES=1 L6_OLD_FORMULA_HITS=0 L6_SENDS_RENT_DAYS=1
//   L6_RENDERS_TIER_ROWS=1 L6_RENDERS_TOTAL=1 L6_DISABLES_ON_ERROR=1
//   L6_NEG_OLD_FORMULA_RED=1 L6_NEG_NO_RENT_DAYS_RED=1 L6_OK=1
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'

const here = dirname(fileURLToPath(import.meta.url))
const PAGE = join(here, '../src/pages/InstrumentDetailUser.jsx')
const SRC = readFileSync(PAGE, 'utf8')

const QUOTE_ENDPOINT = "'/rental/calculate'"
const OLD_FORMULA_RE = /daily_rent\s*\*\s*rentalDays|rentalDays\s*\*\s*daily_rent/
const RENT_DAYS = 'rent_days: rentalDays'
const TIERS_TESTID = 'data-testid="rental-quote-tiers"'
const TOTAL_TESTID = 'data-testid="rental-quote-total"'
const ERROR_TESTID = 'data-testid="rental-quote-error"'
const DISABLE_GUARD = "okButtonProps={{ disabled: quote.status !== 'ready' }}"

const bit = (v) => (v ? '1' : '0')
const countOccurrences = (haystack, needle) => haystack.split(needle).length - 1

// 守卫本身抽成纯谓词，供正例与注入负例共用（同一判据，不允许两套标准）。
const checks = {
  quoteCallSites: (src) => countOccurrences(src, QUOTE_ENDPOINT),
  oldFormulaHits: (src) => (OLD_FORMULA_RE.test(src) ? 1 : 0),
  sendsRentDays: (src) => (src.includes(RENT_DAYS) ? 1 : 0),
  rendersTierRows: (src) => (src.includes(TIERS_TESTID) && src.includes('quote.data.tiers') ? 1 : 0),
  rendersTotal: (src) => (src.includes(TOTAL_TESTID) && src.includes('quote.data.total_rent') ? 1 : 0),
  disablesOnError: (src) => (src.includes(DISABLE_GUARD) && src.includes(ERROR_TESTID) ? 1 : 0),
}

test('报价调用点唯一：PC 只允许一处 /rental/calculate', () => {
  const sites = checks.quoteCallSites(SRC)
  console.log(`L6_QUOTE_CALL_SITES=${sites}`)
  assert.equal(sites, 1, `POST /rental/calculate 必须恰 1 处调用点（D4），实际 ${sites}`)
})

test('旧本地计价公式已删除（F5 翻转）', () => {
  const hits = checks.oldFormulaHits(SRC)
  console.log(`L6_OLD_FORMULA_HITS=${hits}`)
  assert.equal(hits, 0, '页面不得再用 daily_rent × rentalDays 自造总额')
})

test('下单提交 rent_days（D3 服务端权威天数）', () => {
  const ok = checks.sendsRentDays(SRC)
  console.log(`L6_SENDS_RENT_DAYS=${ok}`)
  assert.equal(ok, 1, 'order payload 必须含 rent_days: rentalDays')
  assert.ok(SRC.includes('rentalDays - 1'), 'end_date 必须按 start + (rentalDays − 1) 计算（#1762 同口径）')
})

test('确认框渲染分段行与合计（金额来自后端报价）', () => {
  const tiers = checks.rendersTierRows(SRC)
  const total = checks.rendersTotal(SRC)
  console.log(`L6_RENDERS_TIER_ROWS=${tiers}`)
  console.log(`L6_RENDERS_TOTAL=${total}`)
  assert.equal(tiers, 1, `缺少分段行容器 ${TIERS_TESTID} 或未消费 quote.data.tiers`)
  assert.equal(total, 1, `缺少合计容器 ${TOTAL_TESTID} 或未消费 quote.data.total_rent`)
  assert.ok(SRC.includes('formatCents('), '分字段必须经 utils/money.js::formatCents 展示')
})

test('报价失败/加载中阻塞提交（不回落本地金额）', () => {
  const ok = checks.disablesOnError(SRC)
  console.log(`L6_DISABLES_ON_ERROR=${ok}`)
  assert.equal(ok, 1, 'okButtonProps 必须按 quote.status 禁用，且失败态有可行动提示（重试）')
  assert.ok(SRC.includes('价格尚未计算完成'), 'handleRent 必须在 quote 未就绪时拒绝提交')
})

test('负例注入：回填旧公式 / 删除 rent_days 必须判红', () => {
  // ① 把旧公式塞回确认框 → oldFormulaHits 必为 1。
  const withOldFormula = SRC.replace(
    'data-testid="rental-quote-total"',
    'data-testid="rental-quote-total" data-old-formula={(instrument.daily_rent * rentalDays).toFixed(2)}'
  )
  assert.notEqual(withOldFormula, SRC, '负例①注入点失效（锚点已不存在）')
  const oldFormulaRed = checks.oldFormulaHits(withOldFormula) === 1
  console.log(`L6_NEG_OLD_FORMULA_RED=${bit(oldFormulaRed)}`)
  assert.equal(oldFormulaRed, true, '负例①必须判红：注入旧公式后守卫仍绿 = 恒真断言')

  // ② 删除 rent_days 提交 → sendsRentDays 必为 0。
  const withoutRentDays = SRC.replace(RENT_DAYS, '')
  assert.notEqual(withoutRentDays, SRC, '负例②注入点失效（锚点已不存在）')
  const noRentDaysRed = checks.sendsRentDays(withoutRentDays) === 0
  console.log(`L6_NEG_NO_RENT_DAYS_RED=${bit(noRentDaysRed)}`)
  assert.equal(noRentDaysRed, true, '负例②必须判红：删掉 rent_days 后守卫仍绿 = 恒真断言')
})

test('正例自检汇总', () => {
  const all =
    checks.quoteCallSites(SRC) === 1 &&
    checks.oldFormulaHits(SRC) === 0 &&
    checks.sendsRentDays(SRC) === 1 &&
    checks.rendersTierRows(SRC) === 1 &&
    checks.rendersTotal(SRC) === 1 &&
    checks.disablesOnError(SRC) === 1
  console.log(`L6_OK=${bit(all)}`)
  assert.equal(all, true, 'R6 接线自检未全部通过')
})
