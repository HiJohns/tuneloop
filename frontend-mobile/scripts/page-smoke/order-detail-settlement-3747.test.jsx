// #3747 R2/R3: mobile H5 + weapp order detail four-section settlement display.
// Real vitest jsdom render() + screen/fireEvent/waitFor assertions.
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, fireEvent, waitFor, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { installFetchMock, makeToken, customerToken } from './mock-platform'
import { fixtures } from './fixtures'
import { dialog } from '../../src/platform'

const emit = (token) => process.stdout.write(`${token}\n`)
const bit = (v) => (v ? '1' : '0')
const norm = (v) => String(v == null ? '' : v)

const ORDER_ID = 'order-3747'

const jsonPayload = (data) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => ({ code: 20000, data, message: 'success' }),
  text: async () => JSON.stringify({ code: 20000, data, message: 'success' }),
  clone() { return this },
})

const normColor = (color) => {
  const raw = norm(color).trim()
  const rgb = raw.match(/^rgba?\((\d+),\s*(\d+),\s*(\d+)/i)
  if (rgb) return [rgb[1], rgb[2], rgb[3]].map((n) => Number(n).toString(16).padStart(2, '0')).join('').toUpperCase()
  return raw.replace('#', '').toUpperCase()
}

const setIdentity = (kind = 'customer') => {
  window.localStorage.setItem('token', kind === 'staff' ? makeToken() : customerToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const q = (id) => document.body.querySelector(`[data-testid="${id}"]`)
const bodyText = () => document.body.textContent || ''

// #3761: settlement sections default collapsed; expand before asserting rows.
const expandSection = (key) => {
  if (!q(`settlement-content-${key}`)) {
    const toggle = q(`settlement-toggle-${key}`)
    if (toggle) fireEvent.click(toggle)
  }
}
const expandAllSections = () => {
  for (const key of ['paid', 'payable', 'split']) expandSection(key)
}

const collectRows = () => {
  const rows = []
  for (const el of Array.from(document.querySelectorAll('div'))) {
    const spans = Array.from(el.children).filter((c) => c.tagName === 'SPAN')
    if (spans.length === 2 || spans.length === 3) {
      rows.push({
        label: (spans[0].textContent || '').trim(),
        value: (spans[spans.length - 1].textContent || '').trim(),
      })
    }
  }
  return rows
}
const hasRow = (rows, label, value) => rows.some((r) => r.label === label && r.value === value)

const screenshotFeeDetail = () => ({
  paid_block: {
    contract_rent: { amount: 1000, date: '2026-12-01', tiers: [{ tier: 1, rate: 100, days: 10, subtotal: 1000 }] },
    deposit: { amount: 0 },
    renewals: [],
    subtotal: 1000,
  },
  payable_block: {
    actual_rent: { amount: 100, days: 1, tiers: [{ tier: 1, rate: 100, days: 1, subtotal: 100 }] },
    discount_amount: 0,
    overdue_fee: { amount: 0, days: 0 },
    shipping_fee: { amount: 100 },
    damage_fee: { amount: 100 },
    subtotal: 300,
  },
  points_account: {
    used_points: 10, cap_points: 10, consumed_points: 1, refund_points: 9,
    used_cents: 1000, consumed_cents: 100, refund_cents: 900,
  },
  cash_account: {
    cash_paid_collected_cents: 0, cash_paid_net_cents: 0,
    cash_refundable_cents: 0, cash_shortfall_cents: 200,
    net_cash_cents: -200, net_cash_direction: 'shortfall',
    cash_refundable_gross_cents: 0, payable_shortfall_gross_cents: 200,
  },
  payable_account: {
    rent_list_cents: 100, coupon_discount_cents: 0, rent_after_coupon_cents: 100,
    overdue_fee_cents: 0, shipping_fee_cents: 100, damage_fee_cents: 100,
    disputed_amount_cents: 0, payable_total_cents: 300,
  },
})

const screenshotOrder = (overrides = {}) => ({
  ...fixtures.order,
  id: ORDER_ID,
  order_no: 'ORDER-3747',
  status: 'completed',
  settlement: {
    id: 's-3747',
    refund_method: 'wechat_pay',
    refund_status: 'pending',
    payable_shortfall: 200,
    cash_refundable: 0,
    prepaid_refunded: 0,
    gift_points_refunded: 900,
    total_refund: 900,
    breakdown: { prepaid_points_used_cents: 0 },
  },
  fee_detail: screenshotFeeDetail(),
  payment_records: [],
  refund_records: [],
  ...overrides,
})

const baseOrderWith = ({ status, settlement, fee_detail, payment_records = [], refund_records = [] }) => ({
  ...fixtures.order,
  id: ORDER_ID,
  order_no: 'ORDER-3747',
  status,
  settlement,
  fee_detail,
  payment_records,
  refund_records,
})

const makeAccounts = ({
  usedPoints = 0, consumedPoints = 0, refundPoints = 0,
  usedCents = 0, consumedCents = 0, refundCents = 0,
  collected = 0, direction = 'none', refundable = 0, shortfall = 0,
  payableSubtotal = 0, payableTotal = 0, damageCents = 0, shippingCents = 0, overdueCents = 0,
} = {}) => ({
  paid_block: {
    contract_rent: { amount: usedCents, date: '2026-12-01', tiers: [] },
    deposit: { amount: 0 },
    renewals: [],
    subtotal: usedCents,
  },
  payable_block: {
    actual_rent: { amount: payableSubtotal, days: 1, tiers: [] },
    discount_amount: 0,
    overdue_fee: { amount: overdueCents, days: overdueCents > 0 ? 1 : 0 },
    shipping_fee: { amount: shippingCents },
    damage_fee: { amount: damageCents },
    subtotal: payableSubtotal,
  },
  points_account: {
    used_points: usedPoints, cap_points: usedPoints, consumed_points: consumedPoints, refund_points: refundPoints,
    used_cents: usedCents, consumed_cents: consumedCents, refund_cents: refundCents,
  },
  cash_account: {
    cash_paid_collected_cents: collected,
    cash_paid_net_cents: collected,
    cash_refundable_cents: refundable,
    cash_shortfall_cents: shortfall,
    net_cash_cents: direction === 'refund' ? refundable : (direction === 'shortfall' ? 0 - shortfall : 0),
    net_cash_direction: direction,
    cash_refundable_gross_cents: refundable,
    payable_shortfall_gross_cents: shortfall,
  },
  payable_account: {
    rent_list_cents: payableSubtotal,
    coupon_discount_cents: 0,
    rent_after_coupon_cents: payableSubtotal,
    overdue_fee_cents: overdueCents,
    shipping_fee_cents: shippingCents,
    damage_fee_cents: damageCents,
    disputed_amount_cents: 0,
    payable_total_cents: payableTotal,
  },
})

const stubFetch = (order, opts = {}) => {
  const base = installFetchMock()
  const state = { postCount: 0 }
  const fetchMock = vi.fn(async (input, init) => {
    const url = String(input)
    const method = String((init && init.method) || 'GET').toUpperCase()
    if (url.endsWith(`/orders/${ORDER_ID}/refund`) && method === 'POST') {
      state.postCount += 1
      return jsonPayload(null)
    }
    if (url.includes(`/orders/${ORDER_ID}/logs`)) return jsonPayload({ logs: [], total: 0 })
    if (url.includes(`/orders/${ORDER_ID}/agreement`)) return jsonPayload({ required: false })
    if (url.endsWith(`/orders/${ORDER_ID}`)) return jsonPayload(order)
    return base(input, init)
  })
  vi.stubGlobal('fetch', fetchMock)
  return state
}

const renderH5 = async (order, opts = {}) => {
  setIdentity(opts.identity || 'customer')
  stubFetch(order)
  window.history.replaceState({}, '', `/order?id=${ORDER_ID}`)
  const { default: OrderDetail } = await import('../../src/pages/OrderDetail')
  render(
    <MemoryRouter initialEntries={[`/order?id=${ORDER_ID}`]}>
      <Routes>
        <Route path="/order" element={<OrderDetail />} />
        <Route path="/order/:id" element={<OrderDetail />} />
        <Route path="/payment" element={<div>PAYMENT</div>} />
      </Routes>
    </MemoryRouter>,
  )
  await waitFor(() => {
    expect(bodyText()).toContain('费用信息')
  }, { timeout: 20000 })
}

const stubTaroRequest = (taro, order, opts = {}) => {
  const state = { postCount: 0 }
  vi.spyOn(taro, 'request').mockImplementation((req = {}) => {
    const url = String(req.url || '')
    const method = String(req.method || 'GET').toUpperCase()
    let payload = { code: 20000, data: { list: [] } }
    if (url.endsWith(`/orders/${ORDER_ID}/refund`) && method === 'POST') {
      state.postCount += 1
      payload = { code: 20000, data: null, message: 'success' }
    } else if (url.includes('/agreement')) {
      payload = { code: 20000, data: { required: false } }
    } else if (url.includes('/logs')) {
      payload = { code: 20000, data: { logs: [], total: 0 } }
    } else if (url.endsWith(`/orders/${ORDER_ID}`)) {
      payload = { code: 20000, data: order }
    } else if (url.includes('/public/instruments/')) {
      payload = { code: 20000, data: fixtures.instrument }
    }
    if (typeof req.success === 'function') {
      req.success({ statusCode: 200, data: payload, header: { 'content-type': 'application/json' } })
    }
    return Promise.resolve({ statusCode: 200, data: payload })
  })
  return state
}

const renderWeapp = async (order, opts = {}) => {
  setIdentity(opts.identity || 'customer')
  window.history.replaceState({}, '', `/weapp-order-detail?id=${ORDER_ID}`)
  vi.resetModules()
  vi.doMock('../../src/platform', async () => {
    const mod = await import('../../src/platform/index.weapp.js')
    return mod
  })
  const taro = (await import('@tarojs/taro')).default
  if (opts.onTaro) opts.onTaro(taro)
  const state = stubTaroRequest(taro, order, opts)
  const { default: WeappOrderDetail } = await import('../../src/pages-weapp/order-detail/OrderDetail')
  setIdentity(opts.identity || 'customer')
  render(<WeappOrderDetail />)
  await waitFor(() => {
    expect(bodyText()).toContain('费用明细')
  }, { timeout: 20000 })
  return state
}

const assertFourSections = () => {
  const ids = Array.from(document.querySelectorAll('[data-testid^="settlement-section-"]'))
    .map((el) => el.getAttribute('data-testid'))
  return JSON.stringify(ids) === JSON.stringify([
    'settlement-section-paid',
    'settlement-section-payable',
    'settlement-section-split',
    'settlement-section-status',
  ])
}

const assertScreenshotDom = () => {
  const rows = collectRows()
  const text = bodyText()
  const four = assertFourSections()
  const splitText = q('settlement-section-split')?.textContent || ''
  const pointsBeforeCash = splitText.indexOf('乐币明细') >= 0
    && splitText.indexOf('现金明细') > splitText.indexOf('乐币明细')

  const paidComp = q('settlement-paid-composition')
  const payableComp = q('settlement-payable-composition')
  const paidCompOk = !!paidComp
    && hasRow(rows, '乐币消耗', '10 点（面值 ¥10.00）')
    && hasRow(rows, '现金实付', '¥0.00')
    && hasRow(rows, '合计实付', '¥10.00')
    && text.includes('押金：免押金')
  const payableCompOk = !!payableComp
    && hasRow(rows, '乐币消耗', '1 点（面值 ¥1.00）')
    && hasRow(rows, '现金应付', '¥2.00')
    && hasRow(rows, '实际租金', '¥1.00')
    && hasRow(rows, '物流费', '¥1.00')
    && hasRow(rows, '损坏赔偿', '¥1.00')
    && hasRow(rows, '实际应付合计', '¥3.00')
  const splitPointsOk = hasRow(rows, '使用乐币', '10 点')
    && hasRow(rows, '本单消耗', '1 点（面值 ¥1.00）')
    && hasRow(rows, '退还乐币', '9 点（面值 ¥9.00）')
    && pointsBeforeCash
  const splitCashOk = hasRow(rows, '已收现金', '¥0.00')
    && hasRow(rows, '应补缴现金', '¥2.00')
    && hasRow(rows, '其中：物流费', '¥1.00')
    && hasRow(rows, '其中：损坏赔偿', '¥1.00')
  const statusOk = (q('settlement-status-badge')?.textContent || '').trim() === '待补缴'
    && (q('refund-status-text')?.textContent || '').trim() === '待补缴'
    && (q('shortfall-pay-cta')?.textContent || '').includes('去补缴 ¥2.00')

  const forbidden = ['应退款', '乐币账户', '现金账户', '-1 点', '退款合计', '净额', '（折后）应付', '仅', '应退现金', '其中：逾期费']
  const negativesOk = forbidden.every((word) => !text.includes(word))

  const colorsOk = normColor(q('amount-total-payable')?.style.color) === '000000'
    && normColor(q('amount-points-consumed-face')?.style.color) === '71717A'
    && normColor(q('amount-cash-paid')?.style.color) === '71717A'
    && normColor(q('amount-damage')?.style.color) === 'EF4444'
    && normColor(q('amount-cash-shortfall')?.style.color) === 'EF4444'
    && normColor(q('amount-points-refunded')?.style.color) === '16A34A'
    && normColor(q('settlement-status-badge')?.style.color) === 'F59E0B'
    && normColor(q('amount-points-refunded-face')?.style.color) === '71717A'

  return { four, paidCompOk, payableCompOk, splitPointsOk, splitCashOk, statusOk, negativesOk, colorsOk }
}

beforeEach(() => {
  vi.spyOn(window, 'confirm').mockReturnValue(true)
  vi.spyOn(window, 'alert').mockImplementation(() => {})
  vi.spyOn(dialog, 'confirm').mockResolvedValue(true)
  vi.spyOn(dialog, 'toast').mockImplementation(() => {})
  vi.spyOn(dialog, 'alert').mockImplementation(() => {})
})

afterEach(() => {
  cleanup()
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
  vi.doUnmock('../../src/platform')
  vi.resetModules()
})

describe('R2 订单详情四段式（截图订单形状）', () => {
  it('H5 真实渲染四段式、金额、颜色、负例与无客户端合计', async () => {
    await renderH5(screenshotOrder())
    await waitFor(() => expect(q('settlement-section-paid')).toBeTruthy(), { timeout: 20000 })
    expandAllSections()
    const r = assertScreenshotDom()
    expect(r.four).toBe(true)
    expect(r.paidCompOk).toBe(true)
    expect(r.payableCompOk).toBe(true)
    expect(r.splitPointsOk).toBe(true)
    expect(r.splitCashOk).toBe(true)
    expect(r.statusOk).toBe(true)
    expect(r.negativesOk).toBe(true)
    expect(r.colorsOk).toBe(true)

    // Client must never recompute payable total: subtotal 999 wins over 100*3.
    cleanup()
    const inconsistent = screenshotOrder()
    inconsistent.fee_detail = { ...inconsistent.fee_detail, payable_block: { ...inconsistent.fee_detail.payable_block, subtotal: 999 } }
    await renderH5(inconsistent)
    await waitFor(() => expect(q('settlement-section-paid')).toBeTruthy(), { timeout: 20000 })
    expandAllSections()
    await waitFor(() => expect(q('amount-total-payable')).toBeTruthy(), { timeout: 20000 })
    const noClientSum = (q('amount-total-payable')?.textContent || '').trim() === '¥9.99'
    expect(noClientSum).toBe(true)
    emit(`NO_CLIENT_SUM=${bit(noClientSum)}`)

    emit(`H5_FOUR_SECTIONS=${bit(r.four)}`)
    emit(`SCREENSHOT_PAID_COMPOSITION=${bit(r.paidCompOk)}`)
    emit(`SCREENSHOT_PAYABLE_COMPOSITION=${bit(r.payableCompOk)}`)
    emit(`SCREENSHOT_SPLIT_POINTS=${bit(r.splitPointsOk)}`)
    emit(`SCREENSHOT_SPLIT_CASH=${bit(r.splitCashOk)}`)
    emit(`SCREENSHOT_NEGATIVES=${bit(r.negativesOk)}`)
    emit(`COLOR_SEMANTICS=${bit(r.colorsOk)}`)
    const screenshotOk = r.four && r.paidCompOk && r.payableCompOk && r.splitPointsOk && r.splitCashOk && r.statusOk && r.negativesOk && r.colorsOk && noClientSum
    emit(`SCREENSHOT_RENDER_EXIT=${screenshotOk ? 0 : 1}`)
  })

  it('weapp 真实渲染四段式、金额、颜色与负例', async () => {
    await renderWeapp(screenshotOrder())
    await waitFor(() => expect(q('settlement-section-paid')).toBeTruthy(), { timeout: 20000 })
    expandAllSections()
    const r = assertScreenshotDom()
    expect(r.four).toBe(true)
    expect(r.paidCompOk).toBe(true)
    expect(r.payableCompOk).toBe(true)
    expect(r.splitPointsOk).toBe(true)
    expect(r.splitCashOk).toBe(true)
    expect(r.statusOk).toBe(true)
    expect(r.negativesOk).toBe(true)
    expect(r.colorsOk).toBe(true)
    emit(`WEAPP_FOUR_SECTIONS=${bit(r.four)}`)
    expect(r.four).toBe(true)
  })
})

describe('R3 结算状态、补缴、收支渠道与回归组合', () => {
  const statusOrder = ({ status, refund_status, direction = 'none', shortfall = 0, payable_shortfall = 0, refundPoints = 0, cashRefundable = 0, cashShortfall = 0 }) => baseOrderWith({
    status,
    settlement: {
      refund_method: 'wechat_pay',
      refund_status,
      payable_shortfall,
      cash_refundable: cashRefundable,
      prepaid_refunded: 0,
      gift_points_refunded: refundPoints,
      total_refund: 0,
      breakdown: { prepaid_points_used_cents: 0 },
    },
    fee_detail: makeAccounts({
      direction,
      refundPoints,
      refundCents: refundPoints * 100,
      refundable: cashRefundable,
      shortfall: cashShortfall,
    }),
  })

  const readStatus = () => ({
    badge: (q('settlement-status-badge')?.textContent || '').trim(),
    refund: (q('refund-status-text')?.textContent || '').trim(),
  })

  it('状态徽标与退款状态（回调前后/仅乐币/失败）H5+weapp', async () => {
    const cases = [
      { order: statusOrder({ status: 'deposit_refunding', refund_status: 'refunding', direction: 'refund', cashRefundable: 500 }), badge: '结算处理中', refund: '退款处理中' },
      { order: statusOrder({ status: 'completed', refund_status: 'completed', direction: 'refund', cashRefundable: 500 }), badge: '已退款', refund: '已退款' },
      { order: statusOrder({ status: 'completed', refund_status: 'completed', direction: 'none', refundPoints: 9 }), badge: '已完成', refund: '已完成' },
      { order: statusOrder({ status: 'returned', refund_status: 'failed' }), badge: '退款失败', refund: '退款失败' },
    ]
    let h5Ok = true
    let weappOk = true
    for (const c of cases) {
      cleanup()
      await renderH5(c.order)
      await waitFor(() => expect(q('settlement-status-badge')).toBeTruthy(), { timeout: 20000 })
      const got = readStatus()
      h5Ok = h5Ok && got.badge === c.badge && got.refund === c.refund
    }
    cleanup()
    for (const c of cases) {
      cleanup()
      await renderWeapp(c.order)
      await waitFor(() => expect(q('settlement-status-badge')).toBeTruthy(), { timeout: 20000 })
      const gotW = readStatus()
      weappOk = weappOk && gotW.badge === c.badge && gotW.refund === c.refund
    }
    expect(h5Ok && weappOk).toBe(true)
    emit(`STATUS_BADGE_MAP=${bit(h5Ok && weappOk)}`)
    emit(`REFUND_STATUS_CALLBACK=${bit(h5Ok && weappOk)}`)
  })

  it('待补缴任意状态、员工退款按钮不禁用、已补缴提示', async () => {
    const completedShortfall = baseOrderWith({
      status: 'completed',
      settlement: { refund_method: 'wechat_pay', refund_status: 'pending', payable_shortfall: 2500, cash_refundable: 0, prepaid_refunded: 0, gift_points_refunded: 0, total_refund: 0 },
      fee_detail: makeAccounts({ direction: 'shortfall', shortfall: 2500 }),
    })
    const staffOrder = baseOrderWith({
      status: 'deposit_refunding',
      settlement: { refund_method: 'wechat_pay', refund_status: 'pending', payable_shortfall: 2500, cash_refundable: 0, prepaid_refunded: 0, gift_points_refunded: 0, total_refund: 0 },
      fee_detail: makeAccounts({ direction: 'shortfall', shortfall: 2500 }),
    })
    const paidOrder = baseOrderWith({
      status: 'completed',
      settlement: { refund_method: 'wechat_pay', refund_status: 'completed', payable_shortfall: 0, cash_refundable: 0, prepaid_refunded: 0, gift_points_refunded: 0, total_refund: 0 },
      fee_detail: makeAccounts({ direction: 'shortfall', shortfall: 200 }),
    })
    const cancelledOrder = baseOrderWith({
      status: 'cancelled',
      settlement: { refund_method: '', refund_status: 'completed', payable_shortfall: 0, cash_refundable: 0, prepaid_refunded: 0, gift_points_refunded: 0, total_refund: 0 },
      fee_detail: makeAccounts({ direction: 'none', shortfall: 200 }),
    })

    // ---- H5 block ----
    await renderH5(completedShortfall)
    await waitFor(() => expect(q('shortfall-pay-cta')).toBeTruthy(), { timeout: 20000 })
    const h5Shortfall = bodyText().includes('需补缴')
      && bodyText().includes('¥25.00')
      && (q('shortfall-pay-cta')?.textContent || '').includes('去补缴 ¥25.00')
      && (q('settlement-status-badge')?.textContent || '').trim() === '待补缴'
    cleanup()

    setIdentity('staff')
    const h5State = stubFetch(staffOrder)
    window.history.replaceState({}, '', `/order?id=${ORDER_ID}`)
    const { default: OrderDetail } = await import('../../src/pages/OrderDetail')
    render(
      <MemoryRouter initialEntries={[`/order?id=${ORDER_ID}`]}>
        <Routes>
          <Route path="/order" element={<OrderDetail />} />
          <Route path="/order/:id" element={<OrderDetail />} />
        </Routes>
      </MemoryRouter>,
    )
    const h5Btn = await waitFor(() => {
      const el = q('staff-refund-btn')
      expect(el).toBeTruthy()
      return el
    }, { timeout: 20000 })
    fireEvent.click(h5Btn)
    await waitFor(() => {
      expect(h5State.postCount).toBe(1)
    }, { timeout: 20000 })
    const h5StaffOk = h5State.postCount === 1
    cleanup()

    await renderH5(paidOrder, { identity: 'staff' })
    await waitFor(() => expect(q('shortfall-staff-paid-hint')).toBeTruthy(), { timeout: 20000 })
    const h5Paid = (q('shortfall-staff-paid-hint')?.textContent || '').includes('顾客已补缴 ¥2.00')
      && normColor(q('shortfall-staff-paid-hint')?.style.color) === '16A34A'
      && !bodyText().includes('去补缴')
    cleanup()

    await renderH5(cancelledOrder, { identity: 'staff' })
    const cancelledOk = q('shortfall-staff-paid-hint') === null && !bodyText().includes('顾客已补缴')
    cleanup()

    await renderH5(staffOrder, { identity: 'staff' })
    await waitFor(() => expect(q('shortfall-staff-hint')).toBeTruthy(), { timeout: 20000 })
    const pendingOk = (q('shortfall-staff-hint')?.textContent || '').trim() === '待顾客补缴'
      && q('shortfall-staff-paid-hint') === null
    cleanup()

    // ---- weapp block ----
    await renderWeapp(completedShortfall)
    await waitFor(() => expect(q('shortfall-pay-cta')).toBeTruthy(), { timeout: 20000 })
    const wShortfall = bodyText().includes('需补缴')
      && (q('shortfall-pay-cta')?.textContent || '').includes('去补缴 ¥25.00')
      && (q('settlement-status-badge')?.textContent || '').trim() === '待补缴'
    cleanup()

    const weappBtnState = await renderWeapp(staffOrder, {
      identity: 'staff',
      onTaro: (taro) => {
        vi.spyOn(taro, 'showModal').mockImplementation((opts = {}) => {
          if (typeof opts.success === 'function') opts.success({ confirm: true, cancel: false })
        })
        vi.spyOn(taro, 'showToast').mockImplementation(() => {})
      },
    })
    const weappBtn = await waitFor(() => {
      const el = q('staff-refund-btn')
      expect(el).toBeTruthy()
      return el
    }, { timeout: 20000 })
    fireEvent.click(weappBtn)
    await waitFor(() => {
      expect(weappBtnState.postCount).toBe(1)
    }, { timeout: 20000 })
    const weappStaffOk = weappBtnState.postCount === 1
    cleanup()

    await renderWeapp(paidOrder, { identity: 'staff' })
    await waitFor(() => expect(q('shortfall-staff-paid-hint')).toBeTruthy(), { timeout: 20000 })
    const wPaid = (q('shortfall-staff-paid-hint')?.textContent || '').includes('顾客已补缴 ¥2.00')

    expect(h5Shortfall && wShortfall).toBe(true)
    expect(h5StaffOk && weappStaffOk).toBe(true)
    expect(h5Paid && wPaid && cancelledOk && pendingOk).toBe(true)
    emit(`SHORTFALL_ANY_STATUS=${bit(h5Shortfall && wShortfall)}`)
    emit(`STAFF_REFUND_NOT_DISABLED=${bit(h5StaffOk && weappStaffOk)}`)
    emit(`STAFF_PAID_SHORTFALL_HINT=${bit(h5Paid && wPaid && cancelledOk && pendingOk)}`)
  })

  it('收支记录按渠道分列且无跨账户混合合计 H5+weapp', async () => {
    const order = baseOrderWith({
      status: 'completed',
      settlement: { refund_method: 'wechat_pay', refund_status: 'completed', payable_shortfall: 0, cash_refundable: 500, prepaid_refunded: 0, gift_points_refunded: 200, total_refund: 0, breakdown: { prepaid_points_used_cents: 0 } },
      fee_detail: makeAccounts({ direction: 'refund', collected: 500, refundable: 500 }),
      payment_records: [{ id: 'p1', method: 'wechat_pay', amount: 700, created_at: '2026-12-18T00:00:00Z' }],
      refund_records: [
        { id: 'r-cash', amount: 500, method: 'wechat_pay', status: 'completed', created_at: '2026-12-18T00:00:00Z' },
        { id: 'r-points', amount: 200, method: 'gift_points', status: 'completed', created_at: '2026-12-18T00:00:00Z' },
        { id: 'r-other-prepaid', amount: 100, method: 'prepaid', status: 'completed', created_at: '2026-12-18T00:00:00Z' },
        { id: 'r-other-unknown', amount: 10, method: 'legacy_unknown', status: 'completed', created_at: '2026-12-18T00:00:00Z' },
      ],
    })
    const evaluate = () => {
      const text = bodyText()
      const groups = Array.from(document.querySelectorAll('[data-testid^="refund-channel-"]'))
        .map((el) => el.getAttribute('data-testid'))
      const rows = collectRows()
      return JSON.stringify(groups) === JSON.stringify(['refund-channel-cash', 'refund-channel-points', 'refund-channel-other'])
        && hasRow(rows, '现金退款（微信）', '-¥5.00')
        && hasRow(rows, '乐币退还', '-¥2.00')
        && hasRow(rows, '预付点', '-¥1.00')
        && hasRow(rows, '退款', '-¥0.10')
        && !text.includes('退款合计')
        && !text.includes('净支出')
        && !text.includes('退款 · 微信')
    }
    await renderH5(order)
    await waitFor(() => expect(q('refund-channel-cash')).toBeTruthy(), { timeout: 20000 })
    const h5Ok = evaluate()
    cleanup()
    await renderWeapp(order)
    await waitFor(() => expect(q('refund-channel-cash')).toBeTruthy(), { timeout: 20000 })
    const wOk = evaluate()
    expect(h5Ok && wOk).toBe(true)
    emit(`REFUND_CHANNEL_GROUPS=${bit(h5Ok && wOk)}`)
  })

  const combos = [
    {
      name: 'pure_cash',
      fee: makeAccounts({ collected: 1000, direction: 'none' }),
      direction: 'none',
    },
    {
      name: 'points_cancel_refund',
      fee: makeAccounts({ usedPoints: 10, refundPoints: 10, usedCents: 1000, refundCents: 1000, direction: 'none' }),
      direction: 'none',
    },
    {
      name: 'deposit_only_refund',
      fee: makeAccounts({ collected: 1000, direction: 'refund', refundable: 1000 }),
      direction: 'refund',
    },
    {
      name: 'points_plus_cash_refund',
      fee: makeAccounts({ collected: 1000, direction: 'refund', refundable: 500, usedPoints: 5, consumedPoints: 1, refundPoints: 4, usedCents: 500, consumedCents: 100, refundCents: 400 }),
      direction: 'refund',
    },
    {
      name: 'points_plus_cash_shortfall',
      fee: makeAccounts({ direction: 'shortfall', shortfall: 200, usedPoints: 10, consumedPoints: 1, refundPoints: 9, usedCents: 1000, consumedCents: 100, refundCents: 900, shippingCents: 100, damageCents: 100, payableSubtotal: 300, payableTotal: 300 }),
      direction: 'shortfall',
    },
    {
      name: 'cash_shortfall_only',
      fee: makeAccounts({ direction: 'shortfall', shortfall: 200, shippingCents: 200, payableSubtotal: 200, payableTotal: 200 }),
      direction: 'shortfall',
    },
    {
      name: 'points_refund_only',
      fee: makeAccounts({ direction: 'none', usedPoints: 5, refundPoints: 5, usedCents: 500, refundCents: 500 }),
      direction: 'none',
    },
  ]

  const comboOrder = (combo) => baseOrderWith({
    status: 'completed',
    settlement: {
      refund_method: 'wechat_pay',
      refund_status: 'completed',
      payable_shortfall: 0,
      cash_refundable: combo.direction === 'refund' ? combo.fee.cash_account.cash_refundable_cents : 0,
      prepaid_refunded: 0,
      gift_points_refunded: combo.fee.points_account.refund_cents,
      total_refund: 0,
      breakdown: { prepaid_points_used_cents: 0 },
    },
    fee_detail: combo.fee,
  })

  const evaluateCombo = (combo) => {
    const text = bodyText()
    const hasRefund = text.includes('应退现金')
    const hasShortfall = text.includes('应补缴现金')
    const hasNone = text.includes('无需现金退补')
    const exactlyOne = [hasRefund, hasShortfall, hasNone].filter(Boolean).length === 1
    const directionOk = combo.direction === 'refund'
      ? (hasRefund && !hasShortfall && !hasNone)
      : combo.direction === 'shortfall'
        ? (hasShortfall && !hasRefund && !hasNone)
        : (hasNone && !hasRefund && !hasShortfall)
    const forbidden = ['应退款', '乐币账户', '现金账户', '-1 点', '退款合计', '净额', '（折后）应付', '仅']
    return exactlyOne && directionOk && forbidden.every((w) => !text.includes(w))
  }

  it('7 组资金组合回归（H5 + weapp 现金方向互斥）', async () => {
    let h5Ok = true
    let wOk = true
    for (const combo of combos) {
      cleanup()
      await renderH5(comboOrder(combo))
      await waitFor(() => expect(q('settlement-section-split')).toBeTruthy(), { timeout: 20000 })
      expandSection('split')
      h5Ok = h5Ok && evaluateCombo(combo)
    }
    cleanup()
    for (const combo of combos) {
      cleanup()
      await renderWeapp(comboOrder(combo))
      await waitFor(() => expect(q('settlement-section-split')).toBeTruthy(), { timeout: 20000 })
      expandSection('split')
      wOk = wOk && evaluateCombo(combo)
    }
    expect(h5Ok).toBe(true)
    expect(wOk).toBe(true)
    emit(`CASH_DIRECTION_EXCLUSIVE=${bit(h5Ok && wOk)}`)
    emit(`H5_REGRESSION_COMBOS=${bit(h5Ok)}`)
    emit(`WEAPP_REGRESSION_COMBOS=${bit(wOk)}`)
  })
})
