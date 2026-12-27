// #3761 R2: H5 + weapp order detail collapsible settlement sections.
// Real vitest jsdom render() + fireEvent + screen/waitFor assertions.
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, fireEvent, waitFor } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { installFetchMock, makeToken, customerToken } from './mock-platform'
import { fixtures } from './fixtures'
import { dialog } from '../../src/platform'

const emit = (token) => process.stdout.write(`${token}\n`)
const bit = (v) => (v ? '1' : '0')
const norm = (v) => String(v == null ? '' : v)

const ORDER_ID = 'order-3761'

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
const click = (id) => {
  const el = q(id)
  expect(el).toBeTruthy()
  fireEvent.click(el)
}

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
  order_no: 'ORDER-3761',
  status: 'completed',
  settlement: {
    id: 's-3761',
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

const stubFetch = (order) => {
  const base = installFetchMock()
  const fetchMock = vi.fn(async (input, init) => {
    const url = String(input)
    const method = String((init && init.method) || 'GET').toUpperCase()
    if (url.includes(`/orders/${ORDER_ID}/logs`)) return jsonPayload({ logs: [], total: 0 })
    if (url.includes(`/orders/${ORDER_ID}/agreement`)) return jsonPayload({ required: false })
    if (url.endsWith(`/orders/${ORDER_ID}`) && method === 'GET') return jsonPayload(order)
    return base(input, init)
  })
  vi.stubGlobal('fetch', fetchMock)
}

const renderH5 = async (order) => {
  setIdentity('customer')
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

const stubTaroRequest = (taro, order) => {
  vi.spyOn(taro, 'request').mockImplementation((req = {}) => {
    const url = String(req.url || '')
    const method = String(req.method || 'GET').toUpperCase()
    let payload = { code: 20000, data: { list: [] } }
    if (url.includes('/agreement')) {
      payload = { code: 20000, data: { required: false } }
    } else if (url.includes('/logs')) {
      payload = { code: 20000, data: { logs: [], total: 0 } }
    } else if (url.endsWith(`/orders/${ORDER_ID}`) && method === 'GET') {
      payload = { code: 20000, data: order }
    } else if (url.includes('/public/instruments/')) {
      payload = { code: 20000, data: fixtures.instrument }
    }
    if (typeof req.success === 'function') {
      req.success({ statusCode: 200, data: payload, header: { 'content-type': 'application/json' } })
    }
    return Promise.resolve({ statusCode: 200, data: payload })
  })
}

const renderWeapp = async (order) => {
  setIdentity('customer')
  window.history.replaceState({}, '', `/weapp-order-detail?id=${ORDER_ID}`)
  vi.resetModules()
  vi.doMock('../../src/platform', async () => {
    const mod = await import('../../src/platform/index.weapp.js')
    return mod
  })
  const taro = (await import('@tarojs/taro')).default
  stubTaroRequest(taro, order)
  const { default: WeappOrderDetail } = await import('../../src/pages-weapp/order-detail/OrderDetail')
  setIdentity('customer')
  render(<WeappOrderDetail />)
  await waitFor(() => {
    expect(bodyText()).toContain('费用明细')
  }, { timeout: 20000 })
}

const allCollapsed = () => (
  (q('settlement-toggle-icon-paid')?.textContent || '').trim() === '➕'
  && (q('settlement-toggle-icon-payable')?.textContent || '').trim() === '➕'
  && (q('settlement-toggle-icon-split')?.textContent || '').trim() === '➕'
  && q('settlement-content-paid') === null
  && q('settlement-content-payable') === null
  && q('settlement-content-split') === null
)

const collapsedLinesHidden = () => {
  const text = bodyText()
  return ['合计实付', '实际应付合计', '乐币明细', '现金明细', '应补缴现金', '支付构成', '合同租金']
    .every((line) => !text.includes(line))
}

const statusAlwaysVisible = () => (
  !!q('settlement-section-status')
  && q('settlement-toggle-status') === null
  && (q('settlement-status-badge')?.textContent || '').trim() === '待补缴'
  && bodyText().includes('需补缴')
  && (q('shortfall-pay-cta')?.textContent || '').includes('去补缴 ¥2.00')
  && !!q('refund-status-text')
  && !!q('settlement-status-badge')
  && !!q('shortfall-pay-cta')
)

const titleStyleH5 = () => ['paid', 'payable', 'split', 'status'].every((key) => {
  const el = q(`settlement-title-${key}`)
  if (!el) return false
  return (el.getAttribute('class') || '').includes('font-black')
    && normColor(el.style.color) === '000000'
})

const titleStyleWeapp = () => ['paid', 'payable', 'split', 'status'].every((key) => {
  const el = q(`settlement-title-${key}`)
  if (!el) return false
  return el.style.fontSize === '14px'
    && String(el.style.fontWeight) === '900'
    && normColor(el.style.color) === '000000'
})

const fourSectionOrder = () => {
  const ids = Array.from(document.querySelectorAll('[data-testid^="settlement-section-"]'))
    .map((el) => el.getAttribute('data-testid'))
  return JSON.stringify(ids) === JSON.stringify([
    'settlement-section-paid',
    'settlement-section-payable',
    'settlement-section-split',
    'settlement-section-status',
  ])
}

const exerciseToggles = () => {
  let ok = true
  for (const key of ['paid', 'payable', 'split']) {
    click(`settlement-toggle-${key}`)
    ok = ok
      && !!q(`settlement-content-${key}`)
      && (q(`settlement-toggle-icon-${key}`)?.textContent || '').trim() === '➖'
      && statusAlwaysVisible()
    click(`settlement-toggle-${key}`)
    ok = ok
      && q(`settlement-content-${key}`) === null
      && (q(`settlement-toggle-icon-${key}`)?.textContent || '').trim() === '➕'
      && statusAlwaysVisible()
  }

  click('settlement-toggle-paid')
  ok = ok && ['合计实付', '支付构成', '乐币消耗', '现金实付'].every((line) => bodyText().includes(line))
  click('settlement-toggle-paid')

  click('settlement-toggle-payable')
  ok = ok && ['实际应付合计', '损坏赔偿'].every((line) => bodyText().includes(line))
  click('settlement-toggle-payable')

  click('settlement-toggle-split')
  ok = ok && ['乐币明细', '现金明细', '使用乐币', '应补缴现金'].every((line) => bodyText().includes(line))
  click('settlement-toggle-split')

  click('settlement-toggle-paid')
  click('settlement-toggle-payable')
  click('settlement-toggle-split')
  const text = bodyText()
  const expandedRowsOk = ['合计实付', '支付构成', '乐币消耗', '现金实付']
    .every((line) => text.includes(line))
    && ['实际租金', '损坏赔偿', '实际应付合计'].every((line) => text.includes(line))
    && ['乐币明细', '现金明细', '使用乐币', '应补缴现金'].every((line) => text.includes(line))
    && ['结算状态与操作', '待补缴', '需补缴', '去补缴 ¥2.00', '退款状态']
      .every((line) => text.includes(line))
  ok = ok && expandedRowsOk && fourSectionOrder()
  return ok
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

const legacyState = { h5NoFee: false, wNoFee: false, h5Degrade: false, wDegrade: false }

describe('#3761 R2 collapsible settlement sections', () => {
  it('H5 + weapp default collapsed, toggle expand/collapse, title style, status always visible, expanded four sections', async () => {
    await renderH5(screenshotOrder())
    await waitFor(() => expect(q('settlement-section-paid')).toBeTruthy(), { timeout: 20000 })
    const h5Default = allCollapsed() && collapsedLinesHidden() && statusAlwaysVisible()
    const h5Title = titleStyleH5()
    const h5Status = statusAlwaysVisible()
    const h5Toggle = exerciseToggles()
    const h5Four = fourSectionOrder() && !!q('settlement-content-paid') && !!q('settlement-content-payable') && !!q('settlement-content-split')
    cleanup()

    await renderWeapp(screenshotOrder())
    await waitFor(() => expect(q('settlement-section-paid')).toBeTruthy(), { timeout: 20000 })
    const wDefault = allCollapsed() && collapsedLinesHidden() && statusAlwaysVisible()
    const wTitle = titleStyleWeapp()
    const wStatus = statusAlwaysVisible()
    const wToggle = exerciseToggles()
    const wFour = fourSectionOrder() && !!q('settlement-content-paid') && !!q('settlement-content-payable') && !!q('settlement-content-split')

    expect(h5Default).toBe(true)
    expect(wDefault).toBe(true)
    expect(h5Title).toBe(true)
    expect(wTitle).toBe(true)
    expect(h5Status && wStatus).toBe(true)
    expect(h5Toggle).toBe(true)
    expect(wToggle).toBe(true)
    expect(h5Four && wFour).toBe(true)

    emit(`H5_DEFAULT_COLLAPSED=${bit(h5Default)}`)
    emit(`WEAPP_DEFAULT_COLLAPSED=${bit(wDefault)}`)
    emit(`H5_TOGGLE_EXPAND_COLLAPSE=${bit(h5Toggle)}`)
    emit(`WEAPP_TOGGLE_EXPAND_COLLAPSE=${bit(wToggle)}`)
    emit(`COLLAPSE_TITLE_STYLE=${bit(h5Title && wTitle)}`)
    emit(`STATUS_ALWAYS_VISIBLE=${bit(h5Status && wStatus)}`)
    emit(`EXPANDED_FOUR_SECTIONS=${bit(h5Four && wFour)}`)
    const ok = h5Default && wDefault && h5Toggle && wToggle && h5Title && wTitle && h5Status && wStatus && h5Four && wFour
    emit(`COLLAPSE_RENDER_EXIT=${ok ? 0 : 1}`)
  })

  it('H5 missing fee_detail fallback stays always visible', async () => {
    const noFeeOrder = screenshotOrder({
      fee_detail: undefined,
      payment_records: [{ id: 'p-3761', method: 'wechat_pay', amount: 700, created_at: '2026-12-18T00:00:00Z' }],
      refund_records: [],
    })
    await renderH5(noFeeOrder)
    await waitFor(() => expect(bodyText()).toContain('费用信息'), { timeout: 20000 })
    legacyState.h5NoFee = bodyText().includes('实付金额')
      && bodyText().includes('实付合计')
      && bodyText().includes('¥7.00')
      && q('settlement-toggle-paid') === null
    expect(legacyState.h5NoFee).toBe(true)
  })

  it('weapp missing fee_detail fallback stays always visible', async () => {
    const noFeeOrder = screenshotOrder({
      fee_detail: undefined,
      payment_records: [{ id: 'p-3761', method: 'wechat_pay', amount: 700, created_at: '2026-12-18T00:00:00Z' }],
      refund_records: [],
    })
    await renderWeapp(noFeeOrder)
    await waitFor(() => expect(bodyText()).toContain('费用明细'), { timeout: 20000 })
    legacyState.wNoFee = bodyText().includes('实付金额')
      && bodyText().includes('实付合计')
      && bodyText().includes('¥7.00')
      && q('settlement-toggle-paid') === null
    expect(legacyState.wNoFee).toBe(true)
  })

  const legacyFeeOrder = () => {
    const legacyFee = screenshotFeeDetail()
    delete legacyFee.points_account
    delete legacyFee.cash_account
    delete legacyFee.payable_account
    return screenshotOrder({ fee_detail: legacyFee })
  }

  it('H5 legacy fee_detail without accounts degrades to collapsible paid/payable only', async () => {
    await renderH5(legacyFeeOrder())
    await waitFor(() => expect(q('settlement-section-paid')).toBeTruthy(), { timeout: 20000 })
    let ok = q('settlement-content-paid') === null
      && q('settlement-content-payable') === null
      && q('settlement-section-split') === null
      && q('settlement-toggle-split') === null
    click('settlement-toggle-paid')
    ok = ok
      && bodyText().includes('合同租金')
      && bodyText().includes('合计实付')
      && q('settlement-section-split') === null
    click('settlement-toggle-payable')
    ok = ok
      && bodyText().includes('实际应付合计')
      && q('settlement-section-split') === null
    legacyState.h5Degrade = ok
    expect(ok).toBe(true)
  })

  it('weapp legacy fee_detail without accounts degrades to collapsible paid/payable only', async () => {
    await renderWeapp(legacyFeeOrder())
    await waitFor(() => expect(q('settlement-section-paid')).toBeTruthy(), { timeout: 20000 })
    let ok = q('settlement-content-paid') === null
      && q('settlement-content-payable') === null
      && q('settlement-section-split') === null
      && q('settlement-toggle-split') === null
    click('settlement-toggle-paid')
    ok = ok
      && bodyText().includes('合同租金')
      && bodyText().includes('合计实付')
      && q('settlement-section-split') === null
    click('settlement-toggle-payable')
    ok = ok
      && bodyText().includes('实际应付合计')
      && q('settlement-section-split') === null
    legacyState.wDegrade = ok
    expect(ok).toBe(true)
  })

  it('legacy fallback token summary', () => {
    const { h5NoFee, wNoFee, h5Degrade, wDegrade } = legacyState
    expect(h5NoFee).toBe(true)
    expect(wNoFee).toBe(true)
    expect(h5Degrade).toBe(true)
    expect(wDegrade).toBe(true)
    emit(`H5_LEGACY_FALLBACK=${bit(h5NoFee)}`)
    emit(`WEAPP_LEGACY_FALLBACK=${bit(wNoFee)}`)
    emit(`LEGACY_ACCOUNTS_DEGRADE=${bit(h5Degrade && wDegrade)}`)
    emit(`LEGACY_RENDER_EXIT=${h5NoFee && wNoFee && h5Degrade && wDegrade ? 0 : 1}`)
  })
})
