import test from 'node:test'
import assert from 'node:assert/strict'

import {
  DEPOSIT_TIER,
  CREDIT_STATE,
  buildTierOptions,
  buildOrderDepositPayload,
  creditGate,
  resolveCreditLaunch,
  buildAssessmentRoute,
  pollDelay,
  isCreditSettled,
  shouldShowPaymentDeadlineHint,
  resolvePostOrderRoute,
  resolveOrdersPostOrderRoute,
  resolveAssessmentEnabled,
  buildPaymentRoute,
  buildBatchPaymentPath,
  safeReturnPath,
} from './creditFlow.mjs'
import { toWeappRoute } from '../platform/navigation.js'

test('档位映射（#2352）：full>0 只有 full/reduced，且都需评测通过', () => {
  const opts = buildTierOptions(500, 200)
  // #2352 D1：全额押金>0 时不得出现 zero 档（不能凭信用免掉全部押金）
  assert.deepEqual(opts.map(o => o.tier), ['full', 'reduced'])
  assert.ok(!opts.some(o => o.tier === DEPOSIT_TIER.ZERO), 'full>0 不得出现零押金档')
  const full = opts.find(o => o.tier === DEPOSIT_TIER.FULL)
  const reduced = opts.find(o => o.tier === DEPOSIT_TIER.REDUCED)
  // #2352 F2：全额档同样要求评测通过
  assert.equal(full.requiresAssessment, true)
  assert.equal(reduced.requiresGuarantors, true)
  assert.equal(reduced.requiresAssessment, true)
  // 负例：full>0 时 zero 档必须缺席（#2352 D1，不能凭信用免掉全部押金）
  assert.equal(opts.find(o => o.tier === DEPOSIT_TIER.ZERO), undefined)
})

test('乐器本身零押金：只有 zero，且仍必须过评测', () => {
  const opts = buildTierOptions(0, null)
  assert.equal(opts.length, 1)
  assert.equal(opts[0].tier, DEPOSIT_TIER.ZERO)
  // #2352 D1：评测对所有订单必经（含零押金乐器），故这里恒为 true
  assert.equal(opts[0].requiresAssessment, true)
})

test('deposit_reduced = 0 视为未配置（#2357 修正）', () => {
  // 历史数据常以 0 表示「没有配置第二档」，不得据此提供「零差额免押」
  const opts = buildTierOptions(6000, 0)
  assert.deepEqual(opts.map(o => o.tier), [DEPOSIT_TIER.FULL])
})

test('reduced 缺少担保人时禁止下单', () => {
  const bad = buildOrderDepositPayload({ tier: 'reduced', guarantorIds: ['g1'] })
  assert.equal(bad.ok, false)
  assert.equal(bad.error, 'guarantors_required')
  const ok = buildOrderDepositPayload({ tier: 'reduced', guarantorIds: ['g1', 'g2'] })
  assert.equal(ok.ok, true)
  assert.equal(ok.body.deposit_credit_path, 'payscore')
  assert.deepEqual(ok.body.guarantor_ids, ['g1', 'g2'])
})

test('payscore 路径显式传递，full 走 internal', () => {
  const zero = buildOrderDepositPayload({ tier: 'zero' })
  assert.equal(zero.body.deposit_credit_path, 'payscore')
  const full = buildOrderDepositPayload({ tier: 'full' })
  assert.equal(full.body.deposit_credit_path, 'internal')
})

test('creditGate：四态 → 可支付/入口/原因', () => {
  const pending = creditGate({ requires_assessment: true, credit_state: CREDIT_STATE.PENDING })
  assert.equal(pending.canPay, false)
  assert.equal(pending.showEntry, true)
  assert.equal(pending.action, 'assessment')

  const approved = creditGate({ requires_assessment: true, credit_state: CREDIT_STATE.APPROVED })
  assert.equal(approved.canPay, true)
  assert.equal(approved.showEntry, false)

  const rejected = creditGate({ requires_assessment: true, credit_state: CREDIT_STATE.REJECTED })
  assert.equal(rejected.canPay, false)
  assert.equal(rejected.action, 'blocked')

  const expired = creditGate({ requires_assessment: true, credit_state: CREDIT_STATE.EXPIRED })
  assert.equal(expired.canPay, false)
  assert.equal(expired.action, 'assessment')

  const notRequired = creditGate({ requires_assessment: false, credit_state: '' })
  // #2980：`requires_assessment=false` 只代表历史非 payscore 零押金单（`credit_path=""`），
  // 不代表「零押金」——新单一律 payscore 且必须评测。
  assert.equal(notRequired.canPay, true, '历史空路径订单（requires_assessment=false）不得被拦截')
})

// #3172 R1: 下单后路由唯一判定（严格 false 才跳支付页；其余 fail-closed 评测页）。
test('#3172 resolvePostOrderRoute：false → 支付页；true/缺失/null/非布尔 → 评测页', () => {
  const pay = resolvePostOrderRoute({ orderId: 'o-3172', requiresAssessment: false })
  assert.equal(pay.kind, 'payment')
  assert.equal(pay.path, '/payment?type=rent&id=o-3172')

  const assess = resolvePostOrderRoute({ orderId: 'o-3172', requiresAssessment: true })
  assert.equal(assess.kind, 'assessment')
  assert.equal(assess.path, '/credit-assessment?order_id=o-3172')

  const missing = resolvePostOrderRoute({ orderId: 'o-3172' })
  assert.equal(missing.kind, 'assessment')
  assert.equal(missing.path, '/credit-assessment?order_id=o-3172')

  const nullValue = resolvePostOrderRoute({ orderId: 'o-3172', requiresAssessment: null })
  assert.equal(nullValue.kind, 'assessment')
  assert.equal(nullValue.path, '/credit-assessment?order_id=o-3172')

  // 非布尔（字符串 / 数字）不得被真值判断放行到支付页。
  assert.equal(resolvePostOrderRoute({ orderId: 'o-3172', requiresAssessment: 'false' }).kind, 'assessment')
  assert.equal(resolvePostOrderRoute({ orderId: 'o-3172', requiresAssessment: 0 }).kind, 'assessment')

  assert.equal(toWeappRoute(pay.path).url, '/pages-weapp/payment/index?type=rent&id=o-3172')
  assert.equal(toWeappRoute(assess.path).url, '/pages-weapp/credit-assessment/index?order_id=o-3172')

  process.stdout.write('ROUTE_TO_PAY=1\n')
  process.stdout.write('ROUTE_TO_ASSESS=1\n')
  process.stdout.write('ROUTE_MISSING_TO_ASSESS=1\n')
  process.stdout.write('ROUTE_WEAPP_PAY_PATH=1\n')
  process.stdout.write('ROUTE_WEAPP_ASSESS_PATH=1\n')
})

test('#3172 creditGate 能力位：停用隐藏并放行，启用/未传保持，缺字段按启用', () => {
  const pending = { requires_assessment: true, credit_state: CREDIT_STATE.PENDING }

  const disabled = creditGate(pending, { assessmentEnabled: false })
  assert.equal(disabled.showEntry, false)
  assert.equal(disabled.canPay, true)
  assert.equal(disabled.action, 'none')

  const enabled = creditGate(pending, { assessmentEnabled: true })
  assert.equal(enabled.showEntry, true)
  assert.equal(enabled.canPay, false)
  assert.equal(enabled.action, 'assessment')

  const noflag = creditGate(pending)
  assert.deepEqual(noflag, enabled)

  assert.equal(resolveAssessmentEnabled({ credit_assessment: { enabled: false } }), false)
  assert.equal(resolveAssessmentEnabled({ credit_assessment: { enabled: true } }), true)
  assert.equal(resolveAssessmentEnabled({}), true)
  assert.equal(resolveAssessmentEnabled(null), true)

  process.stdout.write('GATE_DISABLED_HIDDEN=1\n')
  process.stdout.write('GATE_DISABLED_CANPAY=1\n')
  process.stdout.write('GATE_ENABLED_SHOWN=1\n')
  process.stdout.write('GATE_ENABLED_BLOCKED=1\n')
  process.stdout.write('GATE_NOFLAG_PRESERVED=1\n')
})

test('resolveCreditLaunch：mock / 缺 package / weapp / h5 / 微信外', () => {
  assert.equal(resolveCreditLaunch({ mock: true, creditPackage: 'p', isMiniProgram: true }).mode, 'mock')
  assert.equal(resolveCreditLaunch({ mock: false, creditPackage: '', isMiniProgram: true }).mode, 'missing-package')
  const weapp = resolveCreditLaunch({ mock: false, creditPackage: 'pkg', isMiniProgram: true })
  assert.equal(weapp.mode, 'weapp')
  assert.equal(weapp.canLaunch, true)
  assert.equal(resolveCreditLaunch({ mock: false, creditPackage: 'pkg', isWechatBrowser: true }).mode, 'h5')
  const outside = resolveCreditLaunch({ mock: false, creditPackage: 'pkg', isWechatBrowser: false })
  assert.equal(outside.mode, 'unsupported')
  assert.equal(outside.canLaunch, false, '微信外浏览器禁止展示可点拉起')
})

test('评测页路由：一律 query order_id，return_path 编码', () => {
  const route = buildAssessmentRoute({
    orderId: 'o-1', tier: 'reduced', riskAmountCents: 30000, returnPath: '/payment?type=rent&id=o-1',
  })
  assert.match(route, /^\/credit-assessment\?/)
  assert.match(route, /order_id=o-1/)
  assert.match(route, /tier=reduced/)
  assert.match(route, /risk_amount_cents=30000/)
  assert.ok(!route.includes('?type=rent&id=o-1'), 'return_path 必须编码')
})

test('轮询退避与终态判定', () => {
  assert.equal(pollDelay(0), 1500)
  assert.equal(pollDelay(1), 3000)
  assert.ok(pollDelay(10) <= 8000)
  assert.equal(isCreditSettled('approved'), true)
  assert.equal(isCreditSettled('rejected'), true)
  assert.equal(isCreditSettled('pending'), false)
  assert.equal(isCreditSettled(''), false)
})

// #3072：评测页「支付截止」提示的可见性（10 条 fixture；approved 后不得再提示倒计时）。
const ISO_DEADLINE = '2026-12-05T19:23:00+08:00'

const HINT_CASES = [
  // #  creditState      requiresAssessment  paymentDeadline  orderStatus   expected  说明
  [1, CREDIT_STATE.PENDING, true, ISO_DEADLINE, 'reserved', true, '主正向：评测进行中'],
  [2, '', true, ISO_DEADLINE, 'reserved', true, '未发起仍需提示'],
  [3, undefined, true, ISO_DEADLINE, undefined, true, '缺省状态归一为 NONE + 缺省 order_status 按有效'],
  [4, CREDIT_STATE.APPROVED, true, ISO_DEADLINE, 'reserved', false, '主缺陷（Issue 负例）：评测通过后不得提示'],
  [5, CREDIT_STATE.REJECTED, true, ISO_DEADLINE, 'reserved', false, 'Issue 负例：驳回'],
  [6, CREDIT_STATE.EXPIRED, true, ISO_DEADLINE, 'reserved', false, 'Issue 负例：过期'],
  [7, CREDIT_STATE.APPROVED, true, ISO_DEADLINE, 'paid', false, '已支付'],
  [8, CREDIT_STATE.PENDING, true, ISO_DEADLINE, 'cancelled', false, '已超时取消'],
  [9, CREDIT_STATE.PENDING, true, null, 'reserved', false, '无截止时间'],
  [10, '', false, ISO_DEADLINE, 'reserved', false, '历史「无需评测」单'],
]

function hintFor(row) {
  const [, creditState, requiresAssessment, paymentDeadline, orderStatus] = row
  return shouldShowPaymentDeadlineHint({
    creditState, requiresAssessment, paymentDeadline, orderStatus,
  })
}

test('#3072 截止提示可见性：10 条表驱动（3 显示 / 7 隐藏）', () => {
  assert.equal(HINT_CASES.length, 10)
  for (const row of HINT_CASES) {
    const [, state, requires, deadline, orderStatus, expected, desc] = row
    assert.equal(
      hintFor(row), expected,
      `row ${row[0]} (${desc}) state=${String(state)} requires=${requires} deadline=${String(deadline)} order=${String(orderStatus)}`,
    )
  }
  // 脏数据 fail-closed：未知状态串不得误报倒计时
  assert.equal(
    shouldShowPaymentDeadlineHint({
      creditState: 'weird', requiresAssessment: true, paymentDeadline: ISO_DEADLINE, orderStatus: 'reserved',
    }),
    false,
  )
})

test('#3072 证据 token', () => {
  const out = (line) => process.stdout.write(`${line}\n`)
  const showRows = HINT_CASES.filter((r) => r[5] === true)
  const hideRows = HINT_CASES.filter((r) => r[5] === false)
  const showOk = showRows.length === 3 && showRows.every((r) => hintFor(r) === true)
  const hideOk = hideRows.length === 7 && hideRows.every((r) => hintFor(r) === false)
  // 旧条件（只看 payment_deadline）在 approved fixture 上为 true；新判定为 false → 断言对旧实现有鉴别力。
  const approvedFixture = HINT_CASES.find((r) => r[0] === 4)
  const oldCondition = Boolean(approvedFixture[3])
  const oldConditionRed = oldCondition === true && hintFor(approvedFixture) === false

  out(`HINT_FIXTURES=${HINT_CASES.length}`)
  out(`HINT_SHOW_OK=${showOk ? 1 : 0}`)
  out(`HINT_HIDE_OK=${hideOk ? 1 : 0}`)
  out(`HINT_OLD_CONDITION_RED=${oldConditionRed ? 1 : 0}`)
})

// #3833 R1: 批量下单路由唯一判定（>1 单进汇总页；单订单保持既有行为；首单负例）。
test('#3833 resolveOrdersPostOrderRoute：4 单 → 批量汇总页，单订单保持既有判定', () => {
  const out = (line) => process.stdout.write(`${line}\n`)
  const orders = [
    { order_id: 'o1', requires_assessment: false },
    { order_id: 'o2', requires_assessment: true },
    { order_id: 'o3', requires_assessment: true },
    { order_id: 'o4', requires_assessment: true },
  ]
  const route = resolveOrdersPostOrderRoute({ orders })
  assert.equal(route.kind, 'batch')
  assert.equal(route.path, '/batch-payment?order_ids=o1,o2,o3,o4')
  assert.deepEqual(route.orderIds, ['o1', 'o2', 'o3', 'o4'])
  assert.equal(toWeappRoute(route.path).url, '/pages-weapp/batch-payment/index?order_ids=o1,o2,o3,o4')

  const singlePay = resolveOrdersPostOrderRoute({ orders: [{ order_id: 'o1', requires_assessment: false }] })
  assert.equal(singlePay.kind, 'payment')
  assert.equal(singlePay.path, '/payment?type=rent&id=o1')

  const singleAssess = resolveOrdersPostOrderRoute({ orders: [{ order_id: 'o1', requires_assessment: true }] })
  assert.equal(singleAssess.kind, 'assessment')
  assert.equal(singleAssess.path, '/credit-assessment?order_id=o1')

  // 负例：旧的首单逻辑只跳首单支付，与批量汇总路由不同。
  const oldFirstOnly = resolvePostOrderRoute({
    orderId: orders[0].order_id,
    requiresAssessment: orders[0].requires_assessment,
  })
  assert.equal(oldFirstOnly.path, '/payment?type=rent&id=o1')
  assert.notEqual(oldFirstOnly.path, route.path)

  // return_path 保留与安全校验（拒绝 // 与外部 URL）。
  const returnPath = '/batch-payment?order_ids=o1,o2'
  const payPath = buildPaymentRoute({ orderId: 'o1', returnPath })
  const payParams = new URLSearchParams(payPath.split('?')[1])
  assert.equal(payParams.get('return_path'), returnPath)
  const assessPath = buildAssessmentRoute({ orderId: 'o1', returnPath })
  assert.ok(assessPath.includes('return_path='))
  assert.ok(!assessPath.includes('return_path=/batch-payment'))
  assert.equal(safeReturnPath(returnPath), returnPath)
  assert.equal(safeReturnPath('//evil.example/x'), '')
  assert.equal(safeReturnPath('https://evil.example/x'), '')
  assert.equal(buildBatchPaymentPath(['o1', 'o2']), '/batch-payment?order_ids=o1,o2')

  out(`BATCH_ROUTE_KIND_BATCH=${route.kind === 'batch' ? 1 : 0}`)
  out(`BATCH_ROUTE_IDS=${route.orderIds.length}`)
  out(`BATCH_ROUTE_SINGLE_PAY=${singlePay.kind === 'payment' ? 1 : 0}`)
  out(`BATCH_ROUTE_SINGLE_ASSESS=${singleAssess.kind === 'assessment' ? 1 : 0}`)
  out(`BATCH_RETURN_PATH_PRESERVED=${payParams.get('return_path') === returnPath ? 1 : 0}`)
  out(`BATCH_NEG_FIRST_ONLY_DIFF=${oldFirstOnly.path !== route.path ? 1 : 0}`)
})
