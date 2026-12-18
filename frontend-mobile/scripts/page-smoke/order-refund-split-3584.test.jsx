// #3584 R3: H5 + weapp order detail split refund display (vitest jsdom, real render).
//
// Asserts:
//   * refund section shows separate rows: 现金退款 ¥5.00 / 乐币退还 ¥1.60 /
//     退款合计 ¥6.60 (read from settlement.total_refund, no client-side sum);
//   * 收支记录 renders the two split refund_records with channel labels:
//     现金退款（微信） -¥5.00 / 乐币退还 -¥1.60;
//   * no single mixed WeChat row for ¥6.60 and no `退款 · 微信`;
//   * formatRefundMethodLabel fail-safe: gift_points is never 微信, unknown → 退款.
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, cleanup, waitFor } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { fixtures } from './fixtures'
import { customerToken } from './mock-platform'
import { formatRefundMethodLabel } from '../../src/utils/refundDisplay'

const emit = (token) => process.stdout.write(`${token}\n`)
const bit = (v) => (v ? '1' : '0')

const ORDER_ID = 'order-3584'

const jsonPayload = (data) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => ({ code: 20000, data, message: 'success' }),
  text: async () => JSON.stringify({ code: 20000, data, message: 'success' }),
  clone() { return this },
})

const orderFixture = () => ({
  ...fixtures.order,
  id: ORDER_ID,
  order_no: 'ORDER-3584',
  status: 'completed',
  settlement: {
    id: 's1',
    actual_rent_days: 1,
    actual_rent_amount: 100,
    cash_refundable: 500,
    prepaid_refunded: 0,
    gift_points_refunded: 160,
    total_refund: 660,
    refund_method: 'wechat_pay',
    refund_status: 'completed',
  },
  refund_records: [
    { id: 's1', amount: 500, method: 'wechat_pay', status: 'completed', created_at: '2026-12-18T00:00:00Z' },
    { id: 's1:gift', amount: 160, method: 'gift_points', status: 'completed', created_at: '2026-12-18T00:00:00Z' },
  ],
  payment_records: [],
})

const setIdentity = () => {
  window.localStorage.setItem('token', customerToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const collectRows = () => {
  const rows = []
  for (const el of Array.from(document.querySelectorAll('div'))) {
    const spans = Array.from(el.children).filter((c) => c.tagName === 'SPAN')
    // H5 rows are [label, value] or [label, timestamp, value]; weapp Row is [label, value].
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

const valueCents = (value) => {
  const n = Number(String(value).replace(/[^0-9.]/g, '') || 0)
  return Math.round(n * 100)
}

// Falsifiable negative detector: a row labeled WeChat/cash carrying the mixed
// 6.60 total (or the legacy `退款 · 微信` label) means cash and gift were merged.
const detectsMixedWechat = (rows, text) => {
  if (String(text || '').includes('退款 · 微信')) return true
  return rows.some((r) => /微信/.test(r.label) && valueCents(r.value) === 660)
}

const evaluateRefundDom = () => {
  const rows = collectRows()
  const text = document.body.textContent || ''
  const cashRow = hasRow(rows, '现金退款', '¥5.00')
  const giftRow = hasRow(rows, '乐币退还', '¥1.60')
  const totalRowObj = rows.find((r) => r.label === '退款合计' && r.value === '¥6.60')
  const recordCash = hasRow(rows, '现金退款（微信）', '-¥5.00')
  const recordGift = hasRow(rows, '乐币退还', '-¥1.60')
  return {
    cashRow,
    giftRow,
    totalRow: !!totalRowObj,
    totalCents: totalRowObj ? valueCents(totalRowObj.value) : 0,
    recordRows: [recordCash, recordGift].filter(Boolean).length,
    noMixedWechat: !detectsMixedWechat(rows, text),
    text,
  }
}

const assertHelperNegatives = () => {
  expect(formatRefundMethodLabel('wechat_pay')).toBe('现金退款（微信）')
  expect(formatRefundMethodLabel('cash_withdrawal')).toBe('现金退款')
  expect(formatRefundMethodLabel('prepaid')).toBe('预付点')
  expect(formatRefundMethodLabel('gift_points')).toBe('乐币退还')
  expect(formatRefundMethodLabel('gift_points')).not.toContain('微信')
  expect(formatRefundMethodLabel('unknown_channel')).toBe('退款')
  expect(formatRefundMethodLabel('unknown_channel')).not.toContain('微信')
  expect(formatRefundMethodLabel('')).toBe('退款')

  // Negative detector is falsifiable: synthetic merged row must be detected,
  // while the split rows are not.
  expect(detectsMixedWechat(
    [{ label: '微信', value: '-¥6.60' }],
    '微信 -¥6.60 退款 · 微信',
  )).toBe(true)
  expect(detectsMixedWechat(
    [{ label: '现金退款（微信）', value: '-¥5.00' }, { label: '乐币退还', value: '-¥1.60' }],
    '现金退款（微信） -¥5.00 乐币退还 -¥1.60',
  )).toBe(false)
}

afterEach(() => {
  cleanup()
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
  vi.resetModules()
  vi.doUnmock('../../src/platform')
})

describe('#3584 R3 H5 order detail split refund display', () => {
  it('renders cash/gift/total rows and split refund records without mixed WeChat row', async () => {
    assertHelperNegatives()
    setIdentity()
    window.history.replaceState({}, '', `/order?id=${ORDER_ID}`)

    const fetchMock = vi.fn(async (input) => {
      const url = String(input)
      if (url.includes(`/orders/${ORDER_ID}/logs`)) return jsonPayload({ logs: [], total: 0 })
      if (url.includes(`/orders/${ORDER_ID}/agreement`)) return jsonPayload({ required: false })
      if (url.endsWith(`/orders/${ORDER_ID}`)) return jsonPayload(orderFixture())
      if (url.includes('/public/instruments/')) return jsonPayload(fixtures.instrument)
      return jsonPayload({ list: [] })
    })
    vi.stubGlobal('fetch', fetchMock)

    const { default: OrderDetail } = await import('../../src/pages/OrderDetail')
    render(
      <MemoryRouter initialEntries={[`/order?id=${ORDER_ID}`]}>
        <Routes>
          <Route path="/order" element={<OrderDetail />} />
        </Routes>
      </MemoryRouter>,
    )

    await waitFor(() => {
      expect(hasRow(collectRows(), '现金退款', '¥5.00')).toBe(true)
    }, { timeout: 20000 })

    const r = evaluateRefundDom()
    expect(r.cashRow).toBe(true)
    expect(r.giftRow).toBe(true)
    expect(r.totalRow).toBe(true)
    expect(r.totalCents).toBe(660)
    expect(r.recordRows).toBe(2)
    expect(r.noMixedWechat).toBe(true)

    emit(`H5_CASH_ROW=${bit(r.cashRow)}`)
    emit(`H5_GIFT_ROW=${bit(r.giftRow)}`)
    emit(`H5_TOTAL_ROW=${bit(r.totalRow)}`)
    emit(`H5_TOTAL_REFUND_CENTS=${r.totalCents}`)
    emit(`H5_REFUND_RECORD_ROWS=${r.recordRows}`)
    emit(`H5_NO_MIXED_WECHAT=${bit(r.noMixedWechat)}`)
  })
})

describe('#3584 R3 weapp order detail split refund display', () => {
  it('renders cash/gift/total rows and split refund records without mixed WeChat row', async () => {
    vi.resetModules()
    vi.doMock('../../src/platform', async () => {
      const mod = await import('../../src/platform/index.weapp.js')
      return mod
    })
    setIdentity()
    window.history.replaceState({}, '', `/weapp-order-detail?id=${ORDER_ID}`)

    const taro = (await import('@tarojs/taro')).default
    vi.spyOn(taro, 'request').mockImplementation((opts = {}) => {
      const url = String(opts.url || '')
      let payload = { code: 20000, data: { list: [] } }
      if (url.includes('/agreement')) {
        payload = { code: 20000, data: { required: false } }
      } else if (url.includes('/logs')) {
        payload = { code: 20000, data: { logs: [], total: 0 } }
      } else if (url.includes('/orders/')) {
        payload = { code: 20000, data: orderFixture() }
      } else if (url.includes('/public/instruments/')) {
        payload = { code: 20000, data: fixtures.instrument }
      }
      if (typeof opts.success === 'function') {
        opts.success({ statusCode: 200, data: payload, header: { 'content-type': 'application/json' } })
      }
      return Promise.resolve({ statusCode: 200, data: payload })
    })

    const { default: WeappOrderDetail } = await import('../../src/pages-weapp/order-detail/OrderDetail')
    // index.weapp purges legacy session keys on module import; restore identity afterwards.
    setIdentity()
    render(<WeappOrderDetail />)

    await waitFor(() => {
      expect(hasRow(collectRows(), '现金退款', '¥5.00')).toBe(true)
    }, { timeout: 20000 })

    const r = evaluateRefundDom()
    expect(r.cashRow).toBe(true)
    expect(r.giftRow).toBe(true)
    expect(r.totalRow).toBe(true)
    expect(r.totalCents).toBe(660)
    expect(r.recordRows).toBe(2)
    expect(r.noMixedWechat).toBe(true)

    emit(`WEAPP_CASH_ROW=${bit(r.cashRow)}`)
    emit(`WEAPP_GIFT_ROW=${bit(r.giftRow)}`)
    emit(`WEAPP_TOTAL_ROW=${bit(r.totalRow)}`)
    emit(`WEAPP_TOTAL_REFUND_CENTS=${r.totalCents}`)
    emit(`WEAPP_REFUND_RECORD_ROWS=${r.recordRows}`)
    emit(`WEAPP_NO_MIXED_WECHAT=${bit(r.noMixedWechat)}`)
  })
})
