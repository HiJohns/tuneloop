// #3759: mobile H5 + weapp order detail refund method display (real DOM render).
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, waitFor } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { installFetchMock, makeToken, customerToken } from './mock-platform'
import { fixtures } from './fixtures'
import { dialog } from '../../src/platform'

const emit = (token) => process.stdout.write(`${token}\n`)
const bit = (v) => (v ? '1' : '0')

const ORDER_ID = 'order-3759'
const RAW_METHODS = ['wechat_pay', 'cash_withdrawal', 'gift_points', 'prepaid', 'legacy_channel']

const jsonPayload = (data) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => ({ code: 20000, data, message: 'success' }),
  text: async () => JSON.stringify({ code: 20000, data, message: 'success' }),
  clone() { return this },
})

const setIdentity = (kind = 'customer') => {
  window.localStorage.setItem('token', kind === 'staff' ? makeToken() : customerToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const q = (id) => document.body.querySelector(`[data-testid="${id}"]`)
const bodyText = () => document.body.textContent || ''

const feeDetail = () => ({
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
    damage_fee: { amount: 0 },
    subtotal: 200,
  },
  points_account: {
    used_points: 0, cap_points: 0, consumed_points: 0, refund_points: 0,
    used_cents: 0, consumed_cents: 0, refund_cents: 0,
  },
  cash_account: {
    cash_paid_collected_cents: 1000, cash_paid_net_cents: 1000,
    cash_refundable_cents: 0, cash_shortfall_cents: 0,
    net_cash_cents: 0, net_cash_direction: 'none',
    cash_refundable_gross_cents: 0, payable_shortfall_gross_cents: 0,
  },
  payable_account: {
    rent_list_cents: 100, coupon_discount_cents: 0, rent_after_coupon_cents: 100,
    overdue_fee_cents: 0, shipping_fee_cents: 100, damage_fee_cents: 0,
    disputed_amount_cents: 0, payable_total_cents: 200,
  },
})

const orderWithMethod = (method) => ({
  ...fixtures.order,
  id: ORDER_ID,
  order_no: 'ORDER-3759',
  status: 'completed',
  settlement: {
    id: 's-3759',
    refund_method: method,
    refund_status: 'completed',
    payable_shortfall: 0,
    cash_refundable: 0,
    prepaid_refunded: 0,
    gift_points_refunded: 0,
    total_refund: 0,
    breakdown: { prepaid_points_used_cents: 0 },
  },
  fee_detail: feeDetail(),
  payment_records: [],
  refund_records: [],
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
      </Routes>
    </MemoryRouter>,
  )
  await waitFor(() => {
    expect(q('settlement-section-status')).toBeTruthy()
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
    expect(q('settlement-section-status')).toBeTruthy()
  }, { timeout: 20000 })
}

const checkMethod = (method, expected) => {
  const text = bodyText()
  const rawAbsent = RAW_METHODS.every((raw) => !text.includes(raw))
  if (!method) {
    const emptyOk = q('refund-method') === null && !text.includes('退款方式')
    return { ok: emptyOk && rawAbsent, rawAbsent }
  }
  const node = q('refund-method')
  const got = node ? (node.textContent || '').trim() : ''
  const ok = got === expected && text.includes('退款方式') && rawAbsent
  return { ok, rawAbsent }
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

const CASES = [
  { method: 'wechat_pay', expected: '现金退款（微信）', key: 'WECHAT' },
  { method: 'cash_withdrawal', expected: '现金退款', key: 'CASH' },
  { method: 'gift_points', expected: '乐币退还', key: 'GIFT' },
  { method: '', expected: '', key: 'EMPTY' },
  { method: 'legacy_channel', expected: '退款', key: 'UNKNOWN' },
]

const runCases = async (renderFn, prefix) => {
  const results = {}
  let rawAbsentAll = true
  for (const c of CASES) {
    cleanup()
    await renderFn(orderWithMethod(c.method))
    const r = checkMethod(c.method, c.expected)
    results[c.key] = r.ok
    rawAbsentAll = rawAbsentAll && r.rawAbsent
    emit(`${prefix}_REFUND_METHOD_${c.key}=${bit(r.ok)}`)
  }
  emit(`${prefix}_RAW_METHOD_ABSENT=${bit(rawAbsentAll)}`)
  const allOk = Object.values(results).every(Boolean) && rawAbsentAll
  emit(`${prefix}_RENDER_EXIT=${allOk ? 0 : 1}`)
  return allOk
}

describe('3759 H5 refund method display', () => {
  it('renders mapped labels for all refund_method states', async () => {
    const ok = await runCases(renderH5, 'H5')
    expect(ok).toBe(true)
  })
})

describe('3759 WEAPP refund method display', () => {
  it('renders mapped labels for all refund_method states', async () => {
    const ok = await runCases(renderWeapp, 'WEAPP')
    expect(ok).toBe(true)
  })
})
