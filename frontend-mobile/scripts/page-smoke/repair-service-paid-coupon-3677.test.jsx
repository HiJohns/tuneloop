// #3677：维修服务详情费用明细支付汇总（H5/weapp 共用 RepairServiceDetail）。
// 覆盖：全额 waived / 部分优惠 / 补缴已支付 / 待补缴 / 无优惠 legacy；
// 真实 render(...) DOM 断言「实付现金 / 优惠码抵扣 / 已付合计」且全额优惠不得显示 ¥0.00。
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, cleanup, waitFor, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import RepairServiceDetail from '../../src/pages/RepairServiceDetail'
import { makeToken } from './mock-platform'

const emit = (token) => process.stdout.write(`${token}\n`)
const bit = (v) => (v ? '1' : '0')

const REPAIR_ID = 'repair-3677-detail'

const jsonResp = (payload) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => payload,
  text: async () => JSON.stringify(payload),
  clone() { return this },
})
const ok = (data) => jsonResp({ code: 20000, data, message: 'success' })

const setToken = (token) => {
  window.localStorage.setItem('token', token)
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const baseRepair = (extra = {}) => ({
  id: REPAIR_ID,
  repair_code: 'R3677',
  description: '钢琴维修 3677',
  status: 'closed',
  quote_repair_cents: 155000,
  quote_material_cents: 0,
  quote_logistics_cents: 0,
  ...extra,
})

const buildDetail = (payments = {}) => ({
  repair: baseRepair(),
  logistics_fees: [],
  timeline: [],
  payments: {
    made_cents: 0,
    pending_shortfall_cents: 0,
    refund_cents: 0,
    records: [],
    ...payments,
  },
})

const renderDetail = (detailData) => {
  const fetchMock = vi.fn(async (input) => {
    const url = String(input)
    if (url.includes(`/user/repair-services/${REPAIR_ID}`)) return ok(detailData)
    return ok({ list: [] })
  })
  vi.stubGlobal('fetch', fetchMock)
  window.history.replaceState({}, '', `/repair-service-detail?order_id=${REPAIR_ID}`)
  return render(
    <MemoryRouter initialEntries={[`/repair-service-detail?order_id=${REPAIR_ID}`]}>
      <Routes>
        <Route path="/repair-service-detail" element={<RepairServiceDetail />} />
      </Routes>
    </MemoryRouter>
  )
}

const rowText = (label) => {
  const labelNode = screen.queryByText(label)
  if (!labelNode) return ''
  return (labelNode.parentElement?.textContent || '')
}

const isBefore = (first, second) => Boolean(
  first && second && (first.compareDocumentPosition(second) & Node.DOCUMENT_POSITION_FOLLOWING)
)

afterEach(() => {
  cleanup()
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
})

describe('#3677 维修服务详情费用明细支付汇总', () => {
  it('全额 waived：显示实付现金 ¥0.00、优惠码抵扣 ¥1550.00、已付合计 ¥1550.00', async () => {
    setToken(makeToken())
    const waived = buildDetail({
      made_cents: 155000,
      cash_paid_cents: 0,
      coupon_discount_cents: 155000,
      pending_shortfall_cents: 0,
      refund_cents: 0,
      records: [{ status: 'paid', amount_cents: 0, coupon_discount_cents: 155000 }],
    })
    renderDetail(waived)
    await screen.findByText('已付合计', {}, { timeout: 5000 })

    const cashEl = screen.queryByText('实付现金')
    const couponEl = screen.queryByText('优惠码抵扣')
    const totalEl = screen.queryByText('已付合计')
    const cashRow = rowText('实付现金')
    const couponRow = rowText('优惠码抵扣')
    const totalRow = rowText('已付合计')

    const cashOk = !!cashEl && cashRow.includes('¥0.00')
    const couponOk = !!couponEl && couponRow.includes('¥1550.00')
    const totalOk = !!totalEl && totalRow.includes('¥1550.00') &&
      !totalRow.includes('¥0.00') && isBefore(cashEl, couponEl) && isBefore(couponEl, totalEl)
    const notZero = totalOk && totalRow.includes('¥1550.00')

    emit(`DETAIL_WAIVED_CASH_ROW=${bit(cashOk)}`)
    emit(`DETAIL_WAIVED_COUPON_ROW=${bit(couponOk)}`)
    emit(`DETAIL_WAIVED_TOTAL_ROW=${bit(totalOk)}`)
    emit(`NEGATIVE_WAIVED_NOT_ZERO=${bit(notZero)}`)

    expect(cashOk).toBe(true)
    expect(couponOk).toBe(true)
    expect(totalOk).toBe(true)
    expect(notZero).toBe(true)

    // 负例形态：旧口径（made_cents=0 且无拆分字段）渲染为已付合计 ¥0.00，
    // 说明上面的非零断言确实区分新旧口径。
    cleanup()
    const legacyZero = buildDetail({
      made_cents: 0,
      pending_shortfall_cents: 0,
      refund_cents: 0,
      records: [{ status: 'paid', amount_cents: 0, coupon_discount_cents: 155000 }],
    })
    renderDetail(legacyZero)
    await screen.findByText('已付合计', {}, { timeout: 5000 })
    expect(rowText('已付合计')).toContain('¥0.00')
  })

  it('部分优惠：显示实付现金 ¥192.00、优惠码抵扣 ¥8.00、已付合计 ¥200.00', async () => {
    setToken(makeToken())
    renderDetail(buildDetail({
      made_cents: 20000,
      cash_paid_cents: 19200,
      coupon_discount_cents: 800,
      pending_shortfall_cents: 0,
      refund_cents: 0,
      records: [{ status: 'paid', amount_cents: 19200, coupon_discount_cents: 800 }],
    }))
    await screen.findByText('已付合计', {}, { timeout: 5000 })
    const okRows = rowText('实付现金').includes('¥192.00') &&
      rowText('优惠码抵扣').includes('¥8.00') &&
      rowText('已付合计').includes('¥200.00')
    emit(`DETAIL_PARTIAL_ROWS=${bit(okRows)}`)
    expect(okRows).toBe(true)
  })

  it('补缴已支付：显示实付现金 ¥49.99、优惠码抵扣 ¥0.02、已付合计 ¥50.01', async () => {
    setToken(makeToken())
    renderDetail(buildDetail({
      made_cents: 5001,
      cash_paid_cents: 4999,
      coupon_discount_cents: 2,
      pending_shortfall_cents: 0,
      refund_cents: 0,
      records: [
        { status: 'paid', amount_cents: 0, coupon_discount_cents: 2 },
        { status: 'closed', amount_cents: 4999, coupon_discount_cents: 0 },
        { status: 'paid', amount_cents: 4999, coupon_discount_cents: 0 },
      ],
    }))
    await screen.findByText('已付合计', {}, { timeout: 5000 })
    const okRows = rowText('实付现金').includes('¥49.99') &&
      rowText('优惠码抵扣').includes('¥0.02') &&
      rowText('已付合计').includes('¥50.01')
    emit(`DETAIL_SUPPLEMENT_ROWS=${bit(okRows)}`)
    expect(okRows).toBe(true)
  })

  it('待补缴：显示待补缴与 ¥300.00', async () => {
    setToken(makeToken())
    renderDetail(buildDetail({
      made_cents: 155000,
      cash_paid_cents: 0,
      coupon_discount_cents: 155000,
      pending_shortfall_cents: 30000,
      refund_cents: 0,
      records: [
        { status: 'paid', amount_cents: 0, coupon_discount_cents: 155000 },
        { status: 'pending', amount_cents: 30000, coupon_discount_cents: 0 },
      ],
    }))
    await screen.findByText('已付合计', {}, { timeout: 5000 })
    const shortfallRow = rowText('待补缴')
    const visible = shortfallRow.includes('¥300.00')
    emit(`DETAIL_PENDING_SHORTFALL_VISIBLE=${bit(visible)}`)
    expect(visible).toBe(true)
  })

  it('无优惠 legacy fixture：仅已付合计 ¥250.00，不渲染实付现金/优惠码抵扣行', async () => {
    setToken(makeToken())
    renderDetail(buildDetail({
      made_cents: 25000,
      pending_shortfall_cents: 0,
      refund_cents: 0,
      records: [],
    }))
    await screen.findByText('已付合计', {}, { timeout: 5000 })
    await waitFor(() => {
      expect(rowText('已付合计')).toContain('¥250.00')
    }, { timeout: 5000 })
    expect(screen.queryByText('实付现金')).toBeNull()
    expect(screen.queryByText('优惠码抵扣')).toBeNull()
  })
})
