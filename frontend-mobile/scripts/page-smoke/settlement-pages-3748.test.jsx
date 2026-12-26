// #3748 R1–R5: mobile payment / return-settlement / message-detail split-account display.
// Real vitest jsdom render() + screen/fireEvent/waitFor assertions (H5 + weapp forms).
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, fireEvent, waitFor, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation } from 'react-router-dom'
import Payment from '../../src/pages/Payment'
import WeappPayment from '../../src/pages-weapp/payment/Payment'
import ReturnSettlement from '../../src/pages/ReturnSettlement'
import MessageDetail from '../../src/pages/MessageDetail'
import { dialog } from '../../src/platform'
import { installFetchMock, customerToken } from './mock-platform'

const emit = (token) => process.stdout.write(`${token}\n`)
const bit = (v) => (v ? '1' : '0')
const bodyText = () => document.body.textContent || ''
const hasAll = (text, parts) => parts.every((p) => text.includes(p))
const hasNone = (text, parts) => parts.every((p) => !text.includes(p))

const okJson = (payload) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => payload,
  text: async () => JSON.stringify(payload),
  clone() { return this },
})
const apiOk = (data) => okJson({ code: 20000, message: 'success', data })

const setCustomer = () => {
  window.localStorage.setItem('token', customerToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const stubFetch = (handler) => {
  const base = installFetchMock()
  const fn = vi.fn(async (input, init) => {
    const handled = await handler(String(input), init || {})
    if (handled) return handled
    return base(input, init)
  })
  vi.stubGlobal('fetch', fn)
  return fn
}

const renderRoute = (Component, entry, path) => {
  window.history.replaceState({}, '', entry)
  render(
    <MemoryRouter initialEntries={[entry]}>
      <Routes>
        <Route path={path} element={<Component />} />
        <Route path="*" element={<div data-testid="landing-probe">{window.location.pathname}</div>} />
      </Routes>
    </MemoryRouter>,
  )
}

const paymentResponse = (type, details, amount = 0, title = '支付确认') => ({
  type, title, amount, details,
  wallet: { promo_points: 0, max_gift_amount: 0, max_gift_ratio: 0.3 },
})

const stubPayment = (data, extra) => stubFetch(async (url) => {
  if (url.includes('/pay/calculate')) return apiOk(data)
  if (url.includes('/user/settlements/')) return apiOk(extra?.calculate || {})
  return null
})

const damageDetails = (overrides = {}) => ({
  rent_subtotal: 100,
  deposit: 0,
  shipping_fee: 100,
  paid_total: 0,
  damage_amount: 100,
  deposit_deduction: 0,
  pay_amount: 200,
  refund_amount: 0,
  points_used: 10,
  points_consumed: 1,
  points_refund: 9,
  points_refund_cents: 900,
  net_cash: -200,
  net_cash_direction: 'shortfall',
  ...overrides,
})

const appealDetails = (overrides = {}) => ({
  actual_rent_days: 1,
  payable_account: {
    rent_list_cents: 100, coupon_discount_cents: 0, rent_after_coupon_cents: 100,
    overdue_fee_cents: 0, shipping_fee_cents: 100, damage_fee_cents: 100, payable_total_cents: 300,
  },
  points_account: {
    used_points: 10, consumed_points: 1, consumed_cents: 100, refund_points: 9, refund_cents: 900,
  },
  cash_account: {
    cash_paid_collected_cents: 0, cash_refundable_cents: 0, cash_shortfall_cents: 200,
    net_cash_cents: -200, net_cash_direction: 'shortfall',
  },
  payable_block: { subtotal: 300, damage_fee: { amount: 100 } },
  net_cash_direction: 'shortfall',
  ...overrides,
})

const renderH5Payment = async (data, entry = '/payment', extra) => {
  stubPayment(data, extra)
  renderRoute(Payment, entry, '/payment')
  await waitFor(() => {
    expect(screen.queryByText('加载中...')).toBeNull()
    expect(bodyText()).not.toContain('支付数据不存在')
  }, { timeout: 20000 })
}

const renderWeappPayment = async (data) => {
  stubPayment(data)
  const entry = `/weapp-payment?type=${data.type}&id=order-3748`
  window.history.replaceState({}, '', entry)
  render(
    <MemoryRouter initialEntries={[entry]}>
      <Routes>
        <Route path="/weapp-payment" element={<WeappPayment />} />
      </Routes>
    </MemoryRouter>,
  )
  await waitFor(() => {
    expect(bodyText()).not.toContain('加载中...')
    expect(bodyText()).not.toContain('支付数据不存在')
  }, { timeout: 20000 })
}

const paymentEntry = (type) => `/payment?type=${type}&id=order-3748`
const weappPaymentEntry = (type) => `/weapp-payment?type=${type}&id=order-3748`

const returnSettlementFixture = (overrides = {}) => ({
  payable_account: {
    rent_list_cents: 100, coupon_discount_cents: 0, rent_after_coupon_cents: 100,
    overdue_fee_cents: 0, shipping_fee_cents: 100, damage_fee_cents: 100, payable_total_cents: 300,
  },
  points_account: {
    used_points: 10, consumed_points: 1, consumed_cents: 100, refund_points: 9, refund_cents: 900,
  },
  cash_account: {
    cash_paid_collected_cents: 0, cash_refundable_cents: 0, cash_shortfall_cents: 200,
    net_cash_cents: -200, net_cash_direction: 'shortfall',
  },
  payable_block: { subtotal: 300, damage_fee: { amount: 100 } },
  fee_items: [{ item: 'rent', direction: 'refund', amount: 99900 }],
  actual_rent_days: 1,
  settled: false,
  ...overrides,
})

const stubReturnSettlement = (settlement, order) => stubFetch(async (url) => {
  if (url.includes('/user/settlements/')) return apiOk(settlement)
  if (url.includes('/orders/')) return apiOk(order)
  return null
})

const returnOrder = (status = 'returning') => ({
  id: 'order-3748',
  status,
  deposit: 0,
  merchant_name: '测试商户',
})

const renderReturnSettlement = async (settlement, order) => {
  stubReturnSettlement(settlement, order)
  renderRoute(ReturnSettlement, '/return-settlement?order_id=order-3748', '/return-settlement')
  await waitFor(() => {
    expect(bodyText()).toContain('归还申请已提交')
  }, { timeout: 20000 })
}

const damageNotification = (overrides = {}) => ({
  notification: {
    id: 'n-r5-damage',
    type: 'damage',
    title: '定损通知',
    content: '验收发现损坏',
    created_at: '2026-12-18T10:00:00Z',
    action_type: 'damage_accept_reject',
    ref_type: 'damage_report',
    ref_id: 'r5-report',
    status: 'read',
    action_data: JSON.stringify({ damage_amount: 100, deposit: 0, order_id: 'order-r5' }),
  },
  ref: {
    damage_report: { id: 'r5-report', damage_amount: 100, damage_description: '划痕', status: 'pending' },
    order: { id: 'order-r5', deposit: 0 },
    damage: {
      damage_amount: 100,
      actual_rent_amount: 100,
      shipping_fee: 100,
      paid_total: 0,
      payable_total: 300,
      points_consumed: 1,
      points_refund: 9,
      points_refund_cents: 900,
      refund: 0,
      shortfall: 200,
      net_cash: -200,
      net_cash_direction: 'shortfall',
    },
  },
  ...overrides,
})

const stubMessageApis = (detail, agreeData) => stubFetch(async (url, init) => {
  const method = String(init.method || 'GET').toUpperCase()
  if (url.includes('/notifications/') && url.endsWith('/read') && method === 'POST') return apiOk(null)
  if (url.includes('/notifications/')) return apiOk(detail)
  if (url.includes('/appeals/') && url.endsWith('/agree') && method === 'POST') return apiOk(agreeData || { payment_required: false, order_status: 'completed' })
  return null
})

const renderMessageDetail = async (detail, entry = '/message-detail?id=n-r5-damage') => {
  stubMessageApis(detail)
  renderRoute(MessageDetail, entry, '/message-detail')
  await waitFor(() => {
    expect(screen.queryByText('加载中...')).toBeNull()
  }, { timeout: 20000 })
}

beforeEach(() => {
  setCustomer()
  vi.spyOn(dialog, 'confirm').mockResolvedValue(false)
  vi.spyOn(dialog, 'toast').mockImplementation(() => {})
  vi.spyOn(dialog, 'alert').mockImplementation(() => {})
})

afterEach(() => {
  cleanup()
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
})

// ---------------------------------------------------------------------------
// R1 Payment damage / appeal split display + cash direction mutex
// ---------------------------------------------------------------------------
describe('R1 Payment damage and appeal split display', () => {
  it('H5/weapp damage split rows, refund/none mutex and appeal split', async () => {
    const expectedParts = ['实际租金', '¥1.00', '物流费', '损坏赔偿', '乐币明细', '本单消耗', '1 点（面值 ¥1.00）', '退还乐币', '9 点（面值 ¥9.00）', '现金明细', '已收现金', '¥0.00', '应补缴现金', '¥2.00']
    const forbiddenParts = ['损失评估', '押金抵扣', '需补付', '应退款 ¥9.00', '乐币账户', '现金账户', '-1 点', '应退现金']

    // H5 damage
    await renderH5Payment(paymentResponse('damage', damageDetails(), 200), paymentEntry('damage'))
    let text = bodyText()
    const h5Damage = hasAll(text, [...expectedParts, '微信支付 ¥2.00']) && hasNone(text, forbiddenParts)
    cleanup()

    // weapp damage
    await renderWeappPayment(paymentResponse('damage', damageDetails(), 200))
    text = bodyText()
    const weappDamage = hasAll(text, [...expectedParts, '发起支付 ¥2.00']) && hasNone(text, forbiddenParts)
    cleanup()

    // H5 direction mutex (refund then none)
    await renderH5Payment(paymentResponse('damage', damageDetails({
      pay_amount: 0, refund_amount: 200, net_cash: 200, net_cash_direction: 'refund',
    }), 0), paymentEntry('damage'))
    text = bodyText()
    const noPayAction = (t) => !/微信支付 ¥|发起支付 ¥|确认支付 ¥|无需支付 ¥/.test(t)
    const h5RefundMutex = hasAll(text, ['应退现金', '¥2.00']) && hasNone(text, ['应补缴现金']) && noPayAction(text)
    cleanup()

    await renderH5Payment(paymentResponse('damage', damageDetails({
      pay_amount: 0, refund_amount: 0, net_cash: 0, net_cash_direction: 'none', points_refund: 0, points_refund_cents: 0,
    }), 0), paymentEntry('damage'))
    text = bodyText()
    const h5NoneMutex = hasAll(text, ['无需现金退补']) && hasNone(text, ['应退现金', '应补缴现金']) && noPayAction(text)
    cleanup()

    // weapp direction mutex
    await renderWeappPayment(paymentResponse('damage', damageDetails({
      pay_amount: 0, refund_amount: 200, net_cash: 200, net_cash_direction: 'refund',
    }), 0))
    text = bodyText()
    const weappRefundMutex = hasAll(text, ['应退现金', '¥2.00']) && hasNone(text, ['应补缴现金']) && noPayAction(text)
    cleanup()

    await renderWeappPayment(paymentResponse('damage', damageDetails({
      pay_amount: 0, refund_amount: 0, net_cash: 0, net_cash_direction: 'none', points_refund: 0, points_refund_cents: 0,
    }), 0))
    text = bodyText()
    const weappNoneMutex = hasAll(text, ['无需现金退补']) && hasNone(text, ['应退现金', '应补缴现金']) && noPayAction(text)
    cleanup()

    // H5 appeal
    await renderH5Payment(paymentResponse('appeal', appealDetails(), 0, '申诉结果确认'), paymentEntry('appeal'), { calculate: appealDetails() })
    text = bodyText()
    const h5Appeal = hasAll(text, ['申诉结果确认', '实际租金', '物流费', '损坏赔偿', '实际应付合计', '¥3.00', '乐币明细', '1 点（面值 ¥1.00）', '退还乐币', '9 点（面值 ¥9.00）', '现金明细', '已收现金', '应补缴现金', '¥2.00', '确认，查看订单详情'])
      && hasNone(text, ['损坏扣款', '逾期费用', '退款金额', '应退现金'])
    cleanup()

    // weapp appeal
    cleanup()
    stubPayment(paymentResponse('appeal', appealDetails(), 0, '申诉结果确认'), { calculate: appealDetails() })
    const appealWeappEntry = weappPaymentEntry('appeal')
    window.history.replaceState({}, '', appealWeappEntry)
    render(
      <MemoryRouter initialEntries={[appealWeappEntry]}>
        <Routes>
          <Route path="/weapp-payment" element={<WeappPayment />} />
        </Routes>
      </MemoryRouter>,
    )
    await waitFor(() => {
      expect(bodyText()).not.toContain('加载中...')
      expect(bodyText()).toContain('申诉结果确认')
    }, { timeout: 20000 })
    text = bodyText()
    const weappAppeal = hasAll(text, ['申诉结果确认', '实际租金', '损坏赔偿', '实际应付合计', '¥3.00', '乐币明细', '1 点（面值 ¥1.00）', '退还乐币', '9 点（面值 ¥9.00）', '现金明细', '应补缴现金', '¥2.00', '确认，查看订单详情'])
      && hasNone(text, ['损坏扣款', '逾期费用', '退款金额', '应退现金'])
    cleanup()

    const negativeCopy = h5Damage && weappDamage && h5Appeal && weappAppeal
    emit(`R1_H5_DAMAGE_SPLIT=${bit(h5Damage)}`)
    emit(`R1_WEAPP_DAMAGE_SPLIT=${bit(weappDamage)}`)
    emit(`R1_H5_DIRECTION_MUTEX=${bit(h5RefundMutex && h5NoneMutex)}`)
    emit(`R1_WEAPP_DIRECTION_MUTEX=${bit(weappRefundMutex && weappNoneMutex)}`)
    emit(`R1_H5_APPEAL_SPLIT=${bit(h5Appeal)}`)
    emit(`R1_WEAPP_APPEAL_SPLIT=${bit(weappAppeal)}`)
    emit(`R1_NEGATIVE_COPY=${bit(negativeCopy)}`)

    expect(h5Damage).toBe(true)
    expect(weappDamage).toBe(true)
    expect(h5RefundMutex).toBe(true)
    expect(h5NoneMutex).toBe(true)
    expect(weappRefundMutex).toBe(true)
    expect(weappNoneMutex).toBe(true)
    expect(h5Appeal).toBe(true)
    expect(weappAppeal).toBe(true)
    expect(negativeCopy).toBe(true)
  })
})

// ---------------------------------------------------------------------------
// R2 Payment payment_shortfall composition + server amount only
// ---------------------------------------------------------------------------
describe('R2 Payment payment_shortfall composition', () => {
  it('H5/weapp rows, server shortfall amount only, no refund progress copy', async () => {
    const details = {
      shortfall_amount: 200,
      rent: 100,
      shipping_fee: 100,
      overdue_fee: 0,
      damage_amount: 100,
      payable_total: 300,
      cash_paid_collected: 0,
      paid_total: 0,
      points_consumed: 1,
      points_refund: 9,
      net_cash: -200,
    }
    const data = paymentResponse('payment_shortfall', details, 200, '补缴差额')
    const rowParts = ['券后租金', '¥1.00', '物流费', '损坏赔偿', '实际应付合计', '¥3.00', '已收现金', '¥0.00', '乐币明细', '乐币消耗', '1 点（面值 ¥1.00）', '退还乐币', '9 点（面值 ¥9.00）', '现金明细', '需补缴', '¥2.00']

    await renderH5Payment(data, paymentEntry('payment_shortfall'))
    let text = bodyText()
    const h5Rows = hasAll(text, [...rowParts, '微信支付 ¥2.00']) && hasNone(text, ['已付总额', '退款处理中', '退款金额', '应退现金'])
    const h5ServerAmount = text.includes('需补缴¥2.00') && text.includes('微信支付 ¥2.00') && !text.includes('微信支付 ¥3.00')
    cleanup()

    await renderWeappPayment(data)
    text = bodyText()
    const weappRows = hasAll(text, [...rowParts, '发起支付 ¥2.00']) && hasNone(text, ['已付总额', '退款处理中', '退款金额', '应退现金'])
    const weappServerAmount = text.includes('需补缴¥2.00') && text.includes('发起支付 ¥2.00') && !text.includes('发起支付 ¥3.00')
    cleanup()

    const noRefundProgress = h5Rows && weappRows && h5ServerAmount && weappServerAmount && !bodyText().includes('退款')
    emit(`R2_H5_SHORTFALL_ROWS=${bit(h5Rows)}`)
    emit(`R2_WEAPP_SHORTFALL_ROWS=${bit(weappRows)}`)
    emit(`R2_SERVER_AMOUNT_ONLY=${bit(h5ServerAmount && weappServerAmount)}`)
    emit(`R2_NO_REFUND_PROGRESS=${bit(noRefundProgress)}`)

    expect(h5Rows).toBe(true)
    expect(weappRows).toBe(true)
    expect(h5ServerAmount).toBe(true)
    expect(weappServerAmount).toBe(true)
    expect(noRefundProgress).toBe(true)
  })
})

// ---------------------------------------------------------------------------
// R3 Payment refund / deposit-refund / cancel refund split accounts
// ---------------------------------------------------------------------------
describe('R3 Payment refund split accounts', () => {
  it('H5/weapp cancel refund split, combos and deprecated sentinel absent', async () => {
    const cancelDetails = {
      cancel_refund: true,
      cash_refundable: 500,
      points_refunded: 9,
      points_refunded_cents: 900,
      total_paid: 9999,
      total_refund: 9999,
      cash_paid: 500,
      points_used: 9,
    }
    const cancelData = paymentResponse('refund', cancelDetails, 500, '取消订单退款')

    await renderH5Payment(cancelData, paymentEntry('refund'))
    let text = bodyText()
    const h5Cancel = hasAll(text, ['原支付明细', '现金实付', '¥5.00', '现金明细', '应退现金', '¥5.00', '乐币明细', '退还乐币', '9 点（面值 ¥9.00）', '确认退款 ¥5.00'])
      && hasNone(text, ['99.99', '原支付总额', '退款金额', '退款合计', '应补缴现金', '¥14.00'])
    cleanup()

    await renderWeappPayment(cancelData)
    text = bodyText()
    const weappCancel = hasAll(text, ['原支付明细', '现金实付', '¥5.00', '现金明细', '应退现金', '¥5.00', '乐币明细', '退还乐币', '9 点（面值 ¥9.00）', '确认退款 ¥5.00'])
      && hasNone(text, ['99.99', '原支付总额', '退款金额', '退款合计', '应补缴现金', '¥14.00'])
    cleanup()

    // pure cash
    await renderH5Payment(paymentResponse('refund', { cash_refundable: 500, points_refunded: 0, points_refunded_cents: 0 }, 500), paymentEntry('refund'))
    text = bodyText()
    const h5CashOnly = hasAll(text, ['应退现金', '¥5.00', '确认退款 ¥5.00'])
      && hasNone(text, ['退还乐币', '乐币明细', '0 点', '应补缴现金'])
    cleanup()
    await renderWeappPayment(paymentResponse('refund', { cash_refundable: 500, points_refunded: 0, points_refunded_cents: 0 }, 500))
    text = bodyText()
    const weappCashOnly = hasAll(text, ['应退现金', '¥5.00', '确认退款 ¥5.00'])
      && hasNone(text, ['退还乐币', '乐币明细', '0 点', '应补缴现金'])
    cleanup()

    // pure points
    await renderH5Payment(paymentResponse('refund', { cash_refundable: 0, points_refunded: 9, points_refunded_cents: 900 }, 0), paymentEntry('refund'))
    text = bodyText()
    const h5PointsOnly = hasAll(text, ['乐币明细', '退还乐币', '9 点（面值 ¥9.00）'])
      && hasNone(text, ['应退现金', '确认退款', '¥0.00', '应补缴现金'])
    cleanup()
    await renderWeappPayment(paymentResponse('refund', { cash_refundable: 0, points_refunded: 9, points_refunded_cents: 900 }, 0))
    text = bodyText()
    const weappPointsOnly = hasAll(text, ['乐币明细', '退还乐币', '9 点（面值 ¥9.00）'])
      && hasNone(text, ['应退现金', '确认退款', '¥0.00', '应补缴现金'])
    cleanup()

    // both cash + points
    await renderH5Payment(paymentResponse('refund', { cash_refundable: 500, points_refunded: 9, points_refunded_cents: 900 }, 500), paymentEntry('refund'))
    text = bodyText()
    const h5Both = hasAll(text, ['现金明细', '应退现金', '¥5.00', '乐币明细', '退还乐币', '9 点（面值 ¥9.00）', '确认退款 ¥5.00'])
      && hasNone(text, ['退款合计', '¥14.00', '应补缴现金'])
    cleanup()
    await renderWeappPayment(paymentResponse('refund', { cash_refundable: 500, points_refunded: 9, points_refunded_cents: 900 }, 500))
    text = bodyText()
    const weappBoth = hasAll(text, ['现金明细', '应退现金', '¥5.00', '乐币明细', '退还乐币', '9 点（面值 ¥9.00）', '确认退款 ¥5.00'])
      && hasNone(text, ['退款合计', '¥14.00', '应补缴现金'])
    cleanup()

    // deposit-refund
    await renderH5Payment(paymentResponse('deposit-refund', { deposit: 500, refunded: true }, 500, '押金退款'), paymentEntry('deposit-refund'))
    text = bodyText()
    const h5Deposit = hasAll(text, ['押金', '¥5.00', '应退现金', '¥5.00', '已退款', '确认退款 ¥5.00'])
      && hasNone(text, ['退还乐币', '乐币明细', '99.99'])
    cleanup()
    await renderWeappPayment(paymentResponse('deposit-refund', { deposit: 500, refunded: true }, 500, '押金退款'))
    text = bodyText()
    const weappDeposit = hasAll(text, ['押金', '¥5.00', '应退现金', '¥5.00', '已退款', '确认退款 ¥5.00'])
      && hasNone(text, ['退还乐币', '乐币明细', '99.99'])
    cleanup()

    const h5Combos = h5CashOnly && h5PointsOnly && h5Both && h5Deposit
    const weappCombos = weappCashOnly && weappPointsOnly && weappBoth && weappDeposit
    const noDeprecatedMix = h5Cancel && weappCancel && h5Combos && weappCombos
    emit(`R3_H5_CANCEL_SPLIT=${bit(h5Cancel)}`)
    emit(`R3_WEAPP_CANCEL_SPLIT=${bit(weappCancel)}`)
    emit(`R3_H5_COMBOS=${bit(h5Combos)}`)
    emit(`R3_WEAPP_COMBOS=${bit(weappCombos)}`)
    emit(`R3_NO_DEPRECATED_MIX=${bit(noDeprecatedMix)}`)

    expect(h5Cancel).toBe(true)
    expect(weappCancel).toBe(true)
    expect(h5Combos).toBe(true)
    expect(weappCombos).toBe(true)
    expect(noDeprecatedMix).toBe(true)
  })
})

// ---------------------------------------------------------------------------
// R4 ReturnSettlement split layout + estimate/final semantics
// ---------------------------------------------------------------------------
describe('R4 ReturnSettlement split layout', () => {
  it('H5/weapp layout, estimate/final copy, direction mutex and legacy fallback', async () => {
    const layoutParts = ['实际租金', '¥1.00', '物流费', '损坏赔偿', '实际应付合计', '¥3.00', '乐币明细', '使用乐币', '10 点', '本单消耗', '1 点（面值 ¥1.00）', '退还乐币', '9 点（面值 ¥9.00）', '现金明细', '已收现金', '¥0.00', '应补缴现金', '¥2.00', '其中：物流费', '其中：损坏赔偿']
    const forbidden = ['待退租金', '待补缴租金', '乐币账户', '现金账户', '仅', '¥999.00', '应退现金']

    await renderReturnSettlement(returnSettlementFixture(), returnOrder('returning'))
    let text = bodyText()
    const h5Layout = hasAll(text, [...layoutParts, '费用更新（预估）', '乐器尚未完成验收定损，最终结算以验收结果为准']) && hasNone(text, forbidden)
    cleanup()

    // weapp platform form (env.isMiniProgram=true) same shared component
    vi.resetModules()
    vi.doMock('../../src/platform', async () => {
      const actual = await vi.importActual('../../src/platform')
      return { ...actual, env: { ...actual.env, isMiniProgram: true } }
    })
    const { default: WeappReturnSettlement } = await import('../../src/pages/ReturnSettlement')
    stubReturnSettlement(returnSettlementFixture(), returnOrder('returning'))
    render(
      <MemoryRouter initialEntries={['/return-settlement?order_id=order-3748']}>
        <Routes>
          <Route path="/return-settlement" element={<WeappReturnSettlement />} />
        </Routes>
      </MemoryRouter>,
    )
    await waitFor(() => expect(bodyText()).toContain('归还申请已提交'), { timeout: 20000 })
    text = bodyText()
    const weappLayout = hasAll(text, [...layoutParts, '费用更新（预估）']) && hasNone(text, forbidden)
    cleanup()
    vi.doUnmock('../../src/platform')
    vi.resetModules()

    // final stage (non-returning): no 预估 anywhere
    await renderReturnSettlement(returnSettlementFixture({ settled: true }), returnOrder('completed'))
    text = bodyText()
    const estimateFinal = text.includes('费用更新') && !text.includes('预估') && text.includes('最终结算以验收结果为准') === false
    cleanup()

    // refund direction
    await renderReturnSettlement(returnSettlementFixture({
      cash_account: { cash_paid_collected_cents: 0, cash_refundable_cents: 500, cash_shortfall_cents: 0, net_cash_cents: 500, net_cash_direction: 'refund' },
      net_cash_direction: 'refund',
    }), returnOrder('completed'))
    text = bodyText()
    const refundDir = hasAll(text, ['应退现金', '¥5.00']) && !text.includes('应补缴现金')
    cleanup()

    // none direction
    await renderReturnSettlement(returnSettlementFixture({
      cash_account: { cash_paid_collected_cents: 0, cash_refundable_cents: 0, cash_shortfall_cents: 0, net_cash_cents: 0, net_cash_direction: 'none' },
      net_cash_direction: 'none',
    }), returnOrder('completed'))
    text = bodyText()
    const noneDir = text.includes('无需现金退补') && !text.includes('应退现金') && !text.includes('应补缴现金')
    cleanup()

    // legacy fixture compatibility
    await renderReturnSettlement({ actual_rent_days: 3, actual_rent_amount: 30000, fee_items: [] }, returnOrder('completed'))
    text = bodyText()
    const legacyOk = hasAll(text, ['暂无差额', '实际租期', '实际租金', '¥300.00'])
    cleanup()

    const directionMutex = refundDir && noneDir
    const noLegacyPointsLabel = !text.includes('待退租金')
    emit(`R4_H5_LAYOUT=${bit(h5Layout)}`)
    emit(`R4_WEAPP_LAYOUT=${bit(weappLayout)}`)
    emit(`R4_ESTIMATE_FINAL=${bit(estimateFinal)}`)
    emit(`R4_DIRECTION_MUTEX=${bit(directionMutex)}`)
    emit(`R4_NO_LEGACY_POINTS_LABEL=${bit(noLegacyPointsLabel)}`)

    expect(h5Layout).toBe(true)
    expect(weappLayout).toBe(true)
    expect(estimateFinal).toBe(true)
    expect(refundDir).toBe(true)
    expect(noneDir).toBe(true)
    expect(legacyOk).toBe(true)
    expect(noLegacyPointsLabel).toBe(true)
  })
})

// ---------------------------------------------------------------------------
// R5 MessageDetail damage direction / confirm / status / shortfall obligation
// ---------------------------------------------------------------------------
describe('R5 MessageDetail settlement display', () => {
  it('H5/weapp damage split, confirm items, no pay on refund, status copy, shortfall obligation', async () => {
    // H5 damage notification
    await renderMessageDetail(damageNotification(), '/message-detail?id=n-r5-damage')
    let text = bodyText()
    const h5DamageSplit = hasAll(text, ['损坏赔偿', '¥1.00', '实际租金', '¥1.00', '乐币明细', '本单消耗', '1 点（面值 ¥1.00）', '退还乐币', '9 点（面值 ¥9.00）', '现金明细', '已收现金', '¥0.00', '应补缴现金', '¥2.00'])
      && hasNone(text, ['应退 ¥', '应退款 ¥', '-1 点', '乐币账户', '现金账户', '仅'])
    fireEvent.click(screen.getByText('接受'))
    await waitFor(() => expect(dialog.confirm).toHaveBeenCalled(), { timeout: 10000 })
    const fullConfirm = String(dialog.confirm.mock.calls[0]?.[0] || '')
    const confirmFullOk = hasAll(fullConfirm, ['损坏赔偿 ¥1.00', '实际租金 ¥1.00', '退还乐币 9 点（面值 ¥9.00）', '应补缴现金 ¥2.00'])
      && hasNone(fullConfirm, ['应退 ¥7', '应退款 ¥9', '仅'])
    dialog.confirm.mockClear()
    cleanup()

    // confirm only lists existing items (no actual rent / points refund on minimal none fixture)
    const minimal = damageNotification()
    minimal.ref.order.status = 'deposit_refunding'
    minimal.ref.damage = {
      damage_amount: 100,
      actual_rent_amount: 0,
      shipping_fee: 0,
      paid_total: 0,
      payable_total: 100,
      points_consumed: 0,
      points_refund: 0,
      points_refund_cents: 0,
      refund: 0,
      shortfall: 0,
      net_cash: 0,
      net_cash_direction: 'none',
    }
    await renderMessageDetail(minimal, '/message-detail?id=n-r5-damage')
    text = bodyText()
    const statusSettling = text.includes('结算处理中')
    fireEvent.click(screen.getByText('接受'))
    await waitFor(() => expect(dialog.confirm).toHaveBeenCalled(), { timeout: 10000 })
    const minimalConfirm = String(dialog.confirm.mock.calls[0]?.[0] || '')
    const confirmItemsOnly = minimalConfirm.includes('损坏赔偿 ¥1.00')
      && minimalConfirm.includes('无需现金退补')
      && !minimalConfirm.includes('实际租金')
      && !minimalConfirm.includes('退还乐币')
      && !minimalConfirm.includes('应补缴现金')
      && !minimalConfirm.includes('应退现金')
    dialog.confirm.mockClear()
    cleanup()

    // weapp damage split (shared component, weapp platform form)
    vi.resetModules()
    vi.doMock('../../src/platform', async () => {
      const actual = await vi.importActual('../../src/platform')
      return { ...actual, env: { ...actual.env, isMiniProgram: true } }
    })
    const { default: WeappMessageDetail } = await import('../../src/pages/MessageDetail')
    stubMessageApis(damageNotification(), { payment_required: false, order_status: 'completed' })
    window.history.replaceState({}, '', '/message-detail?id=n-r5-damage')
    render(
      <MemoryRouter initialEntries={['/message-detail?id=n-r5-damage']}>
        <Routes>
          <Route path="/message-detail" element={<WeappMessageDetail />} />
        </Routes>
      </MemoryRouter>,
    )
    await waitFor(() => expect(screen.queryByText('加载中...')).toBeNull(), { timeout: 20000 })
    text = bodyText()
    const weappDamageSplit = hasAll(text, ['损坏赔偿', '¥1.00', '实际租金', '¥1.00', '乐币明细', '本单消耗', '1 点（面值 ¥1.00）', '退还乐币', '9 点（面值 ¥9.00）', '现金明细', '已收现金', '应补缴现金', '¥2.00'])
      && hasNone(text, ['应退 ¥', '应退款 ¥', '-1 点', '仅'])
    cleanup()
    vi.doUnmock('../../src/platform')
    vi.resetModules()

    // payment notification with refund/none direction must not render payment button
    const refundPay = {
      notification: {
        id: 'n-r5-pay-refund', type: 'payment', title: '定损付款通知', content: '请查看', created_at: '2026-12-18T10:00:00Z',
        action_type: 'payment', ref_type: 'order', ref_id: 'order-r5', status: 'read',
        action_data: JSON.stringify({ order_id: 'order-r5', pay_amount: 200, refund_amount: 200, net_cash_direction: 'refund' }),
      },
      ref: { type: 'order', order_id: 'order-r5', pay_amount: 200, refund_amount: 200, net_cash_direction: 'refund' },
    }
    await renderMessageDetail(refundPay, '/message-detail?id=n-r5-pay-refund')
    const refundNoPay = !bodyText().includes('支付 ¥') && screen.queryByText(/^支付 ¥/) === null
    cleanup()

    const nonePay = JSON.parse(JSON.stringify(refundPay))
    nonePay.notification.action_data = JSON.stringify({ order_id: 'order-r5', pay_amount: 0, refund_amount: 0, net_cash_direction: 'none' })
    nonePay.ref = { type: 'order', order_id: 'order-r5', pay_amount: 0, refund_amount: 0, net_cash_direction: 'none' }
    await renderMessageDetail(nonePay, '/message-detail?id=n-r5-pay-refund')
    const noneNoPay = !bodyText().includes('支付 ¥') && screen.queryByText(/^支付 ¥/) === null
    cleanup()

    // status copy: refunding / failed
    const refunding = {
      notification: {
        id: 'n-r5-status-refunding', type: 'refund', title: '结算通知', content: '退款处理中', created_at: '2026-12-18T10:00:00Z',
        action_type: 'info', ref_type: 'order', ref_id: 'order-r5', status: 'read',
        action_data: JSON.stringify({ order_id: 'order-r5', status: 'refunding', net_cash_direction: 'refund' }),
      },
      ref: { type: 'order', order_id: 'order-r5', status: 'refunding', net_cash_direction: 'refund' },
    }
    await renderMessageDetail(refunding, '/message-detail?id=n-r5-status-refunding')
    const statusRefunding = bodyText().includes('退款处理中')
    cleanup()

    const failed = JSON.parse(JSON.stringify(refunding))
    failed.notification.id = 'n-r5-status-failed'
    failed.notification.action_data = JSON.stringify({ order_id: 'order-r5', status: 'failed', net_cash_direction: 'refund' })
    failed.ref = { type: 'order', order_id: 'order-r5', status: 'failed', net_cash_direction: 'refund' }
    await renderMessageDetail(failed, '/message-detail?id=n-r5-status-failed')
    const statusFailed = bodyText().includes('退款失败')
    cleanup()

    const statusCopy = statusSettling && statusRefunding && statusFailed

    // shortfall notification (new breakdown keys) and navigation
    const shortfall = {
      notification: {
        id: 'n-r5-shortfall', type: 'payment', title: '结算通知', content: '您的订单需补缴', created_at: '2026-12-18T10:00:00Z',
        action_type: 'payment_shortfall', ref_type: 'order', ref_id: 'order-r5', status: 'read',
        action_data: JSON.stringify({
          order_id: 'order-r5',
          shortfall_amount: 200,
          breakdown: {
            rent_after_coupon_cents: 100,
            overdue_fee_cents: 0,
            shipping_fee_cents: 100,
            damage_amount_cents: 100,
            payable_total_cents: 300,
            cash_paid_cents: 0,
            points_used: 10,
            points_consumed: 1,
            points_refund: 9,
            cash_shortfall_cents: 200,
            net_cash_cents: -200,
          },
        }),
      },
      ref: { type: 'order', order_id: 'order-r5', shortfall_amount: 200 },
    }
    let landing = { path: '', search: '' }
    function Probe() {
      const loc = useLocation()
      landing = { path: loc.pathname, search: loc.search }
      return <div data-testid="landing-probe">{`${loc.pathname}${loc.search}`}</div>
    }
    stubMessageApis(shortfall)
    window.history.replaceState({}, '', '/message-detail?id=n-r5-shortfall')
    render(
      <MemoryRouter initialEntries={['/message-detail?id=n-r5-shortfall']}>
        <Routes>
          <Route path="/message-detail" element={<MessageDetail />} />
          <Route path="*" element={<Probe />} />
        </Routes>
      </MemoryRouter>,
    )
    await waitFor(() => expect(screen.getByText('去补缴')).toBeTruthy(), { timeout: 20000 })
    text = bodyText()
    const shortfallRows = hasAll(text, ['券后租金', '¥1.00', '物流费', '¥1.00', '损坏赔偿', '¥1.00', '实际应付合计', '¥3.00', '已收现金', '¥0.00', '使用乐币', '10 点', '乐币消耗', '1 点（面值 ¥1.00）', '退还乐币', '9 点（面值 ¥9.00）', '需补缴', '¥2.00'])
      && hasNone(text, ['退款处理中', '退款金额', '应退现金', '退款进度', '仅'])
    fireEvent.click(screen.getByText('去补缴'))
    await waitFor(() => expect(landing.path).toBe('/payment'), { timeout: 10000 })
    const shortfallNavOk = landing.search.includes('type=payment_shortfall') && landing.search.includes('id=order-r5')
    cleanup()

    const noPayOnRefund = refundNoPay && noneNoPay
    const shortfallObligationOnly = shortfallRows && shortfallNavOk
    const noJinText = !bodyText().includes('仅') && h5DamageSplit && weappDamageSplit && shortfallRows

    emit(`R5_H5_DAMAGE_SPLIT=${bit(h5DamageSplit)}`)
    emit(`R5_WEAPP_DAMAGE_SPLIT=${bit(weappDamageSplit)}`)
    emit(`R5_CONFIRM_ITEMS_ONLY=${bit(confirmFullOk && confirmItemsOnly)}`)
    emit(`R5_NO_PAY_ON_REFUND=${bit(noPayOnRefund)}`)
    emit(`R5_STATUS_COPY=${bit(statusCopy)}`)
    emit(`R5_SHORTFALL_OBLIGATION_ONLY=${bit(shortfallObligationOnly)}`)
    emit(`R5_NO_JIN_TEXT=${bit(noJinText)}`)

    expect(h5DamageSplit).toBe(true)
    expect(weappDamageSplit).toBe(true)
    expect(confirmFullOk).toBe(true)
    expect(confirmItemsOnly).toBe(true)
    expect(noPayOnRefund).toBe(true)
    expect(statusCopy).toBe(true)
    expect(shortfallObligationOnly).toBe(true)
    expect(noJinText).toBe(true)
  })
})
