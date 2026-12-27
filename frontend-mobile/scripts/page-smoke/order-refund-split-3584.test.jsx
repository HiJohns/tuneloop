// #3584 R3 / #3747 R4: H5 + weapp order detail split refund display (vitest jsdom, real render).
//
// #3747 flipped assertions:
//   * legacy mixed `退款合计 ¥6.60` row is gone (no cross-account total / no 净支出);
//   * split settlement shows per-account rows: 使用乐币 2 点 / 本单消耗 0 点（面值 ¥0.00）/
//     退还乐币 2 点（面值 ¥2.00）/ 已收现金 ¥5.00 / 应退现金 ¥5.00;
//   * 收支记录 groups refund_records by channel (现金退款 / 乐币退还) and keeps
//     formatRefundMethodLabel rows (现金退款（微信） -¥5.00 / 乐币退还 -¥2.00);
//   * formatRefundMethodLabel fail-safe and mixed-WeChat negative detector stay.
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, cleanup, fireEvent, waitFor } from '@testing-library/react'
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
    gift_points_refunded: 200,
    total_refund: 660,
    refund_method: 'wechat_pay',
    refund_status: 'completed',
    payable_shortfall: 0,
  },
  fee_detail: {
    paid_block: {
      contract_rent: { amount: 700, date: '2026-12-01', tiers: [] },
      deposit: { amount: 0 },
      renewals: [],
      subtotal: 700,
    },
    payable_block: {
      actual_rent: { amount: 200, days: 1, tiers: [] },
      discount_amount: 0,
      overdue_fee: { amount: 0, days: 0 },
      shipping_fee: { amount: 0 },
      damage_fee: { amount: 0 },
      subtotal: 0,
    },
    points_account: {
      used_points: 2, cap_points: 2, consumed_points: 0, refund_points: 2,
      used_cents: 200, consumed_cents: 0, refund_cents: 200,
    },
    cash_account: {
      cash_paid_collected_cents: 500,
      cash_paid_net_cents: 500,
      cash_refundable_cents: 500,
      cash_shortfall_cents: 0,
      net_cash_cents: 500,
      net_cash_direction: 'refund',
      cash_refundable_gross_cents: 500,
      payable_shortfall_gross_cents: 0,
    },
    payable_account: {
      rent_list_cents: 200, coupon_discount_cents: 0, rent_after_coupon_cents: 200,
      overdue_fee_cents: 0, shipping_fee_cents: 0, damage_fee_cents: 0,
      disputed_amount_cents: 0, payable_total_cents: 0,
    },
  },
  refund_records: [
    { id: 's1', amount: 500, method: 'wechat_pay', status: 'completed', created_at: '2026-12-18T00:00:00Z' },
    { id: 's1:gift', amount: 200, method: 'gift_points', status: 'completed', created_at: '2026-12-18T00:00:00Z' },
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
  const usedPointsRow = hasRow(rows, '使用乐币', '2 点')
  const consumedPointsRow = hasRow(rows, '本单消耗', '0 点（面值 ¥0.00）')
  const refundPointsRow = hasRow(rows, '退还乐币', '2 点（面值 ¥2.00）')
  const cashCollectedRow = hasRow(rows, '已收现金', '¥5.00')
  const cashRefundRow = hasRow(rows, '应退现金', '¥5.00')
  const recordCash = hasRow(rows, '现金退款（微信）', '-¥5.00')
  const recordGift = hasRow(rows, '乐币退还', '-¥2.00')
  const groupIds = Array.from(document.querySelectorAll('[data-testid^="refund-channel-"]'))
    .map((el) => el.getAttribute('data-testid'))
  const groupsOk = JSON.stringify(groupIds) === JSON.stringify(['refund-channel-cash', 'refund-channel-points'])
    && text.includes('现金退款') && text.includes('乐币退还')
  const noTotalRow = !rows.some((r) => r.label === '退款合计')
    && !text.includes('退款合计')
    && !text.includes('净支出')
  return {
    usedPointsRow,
    consumedPointsRow,
    refundPointsRow,
    cashCollectedRow,
    cashRefundRow,
    recordRows: [recordCash, recordGift].filter(Boolean).length,
    groupsOk,
    noTotalRow,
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
    [{ label: '现金退款（微信）', value: '-¥5.00' }, { label: '乐币退还', value: '-¥2.00' }],
    '现金退款（微信） -¥5.00 乐币退还 -¥2.00',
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
  it('renders split settlement rows and channel-grouped refund records without mixed total', async () => {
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
          <Route path="/order/:id" element={<OrderDetail />} />
        </Routes>
      </MemoryRouter>,
    )

    // #3761: split settlement defaults collapsed; assert collapsed, then expand.
    await waitFor(() => {
      expect(document.body.querySelector('[data-testid="settlement-toggle-split"]')).toBeTruthy()
    }, { timeout: 20000 })
    expect(document.body.querySelector('[data-testid="settlement-content-split"]')).toBeNull()
    const splitToggle = document.body.querySelector('[data-testid="settlement-toggle-split"]')
    if (splitToggle) fireEvent.click(splitToggle)

    await waitFor(() => {
      expect(hasRow(collectRows(), '应退现金', '¥5.00')).toBe(true)
    }, { timeout: 20000 })

    const r = evaluateRefundDom()
    const ok = r.usedPointsRow && r.consumedPointsRow && r.refundPointsRow
      && r.cashCollectedRow && r.cashRefundRow && r.recordRows === 2
      && r.groupsOk && r.noTotalRow && r.noMixedWechat
    expect(ok).toBe(true)

    emit(`H5_USED_POINTS_ROW=${bit(r.usedPointsRow)}`)
    emit(`H5_CONSUMED_POINTS_ROW=${bit(r.consumedPointsRow)}`)
    emit(`H5_REFUND_POINTS_ROW=${bit(r.refundPointsRow)}`)
    emit(`H5_CASH_COLLECTED_ROW=${bit(r.cashCollectedRow)}`)
    emit(`H5_CASH_REFUND_ROW=${bit(r.cashRefundRow)}`)
    emit(`H5_REFUND_RECORD_ROWS=${r.recordRows}`)
    emit(`H5_REFUND_CHANNEL_GROUPS=${bit(r.groupsOk)}`)
    emit(`H5_NO_MIXED_TOTAL=${bit(r.noTotalRow)}`)
    emit(`H5_NO_MIXED_WECHAT=${bit(r.noMixedWechat)}`)
    emit(`H5_REFUND_SPLIT_OK=${bit(ok)}`)
  })
})

describe('#3584 R3 weapp order detail split refund display', () => {
  it('renders split settlement rows and channel-grouped refund records without mixed total', async () => {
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
      expect(document.body.querySelector('[data-testid="settlement-toggle-split"]')).toBeTruthy()
    }, { timeout: 20000 })
    expect(document.body.querySelector('[data-testid="settlement-content-split"]')).toBeNull()
    const splitToggle = document.body.querySelector('[data-testid="settlement-toggle-split"]')
    if (splitToggle) fireEvent.click(splitToggle)

    await waitFor(() => {
      expect(hasRow(collectRows(), '应退现金', '¥5.00')).toBe(true)
    }, { timeout: 20000 })

    const r = evaluateRefundDom()
    const ok = r.usedPointsRow && r.consumedPointsRow && r.refundPointsRow
      && r.cashCollectedRow && r.cashRefundRow && r.recordRows === 2
      && r.groupsOk && r.noTotalRow && r.noMixedWechat
    expect(ok).toBe(true)

    emit(`WEAPP_USED_POINTS_ROW=${bit(r.usedPointsRow)}`)
    emit(`WEAPP_CONSUMED_POINTS_ROW=${bit(r.consumedPointsRow)}`)
    emit(`WEAPP_REFUND_POINTS_ROW=${bit(r.refundPointsRow)}`)
    emit(`WEAPP_CASH_COLLECTED_ROW=${bit(r.cashCollectedRow)}`)
    emit(`WEAPP_CASH_REFUND_ROW=${bit(r.cashRefundRow)}`)
    emit(`WEAPP_REFUND_RECORD_ROWS=${r.recordRows}`)
    emit(`WEAPP_REFUND_CHANNEL_GROUPS=${bit(r.groupsOk)}`)
    emit(`WEAPP_NO_MIXED_TOTAL=${bit(r.noTotalRow)}`)
    emit(`WEAPP_NO_MIXED_WECHAT=${bit(r.noMixedWechat)}`)
    emit(`WEAPP_REFUND_SPLIT_OK=${bit(ok)}`)
  })
})
