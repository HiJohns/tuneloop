// #3602：定损补缴金额一致性与支付页小票（H5/weapp + 确认框/消息详情）。
//
// R3 H5 Payment 小票渲染（扁平全分 details）；
// R4 weapp Payment 小票渲染（同口径）；
// R5 订单详情 H5/weapp 确认框 + MessageDetail 结算方向/确认框/支付跳转。
// token 走 process.stdout（page-smoke setup 已 mock console.log）。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, fireEvent, screen, waitFor } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation } from 'react-router-dom'
import OrderDetail from '../../src/pages/OrderDetail'
import WeappOrderDetail from '../../src/pages-weapp/order-detail/OrderDetail'
import MessageDetail from '../../src/pages/MessageDetail'
import { dialog } from '../../src/platform'
import { installFetchMock, customerToken } from './mock-platform'

const emit = (token) => process.stdout.write(`${token}\n`)
const bit = (v) => (v ? '1' : '0')

const ORDER_ID = 'order-3602'
const REPORT_ID = 'report-3602'

const CANONICAL_DETAILS = {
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
}

const okJson = (payload) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => payload,
  text: async () => JSON.stringify(payload),
  clone() { return this },
})

const setCustomer = () => {
  window.localStorage.setItem('token', customerToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const stubPaymentCalculate = () => {
  const base = installFetchMock()
  const fetchMock = vi.fn(async (input, init) => {
    const url = String(input)
    if (url.includes('/pay/calculate')) {
      return okJson({
        code: 20000,
        message: 'success',
        data: {
          type: 'damage',
          title: '定损赔偿',
          amount: 200,
          details: CANONICAL_DETAILS,
          wallet: { promo_points: 0, max_gift_amount: 0, max_gift_ratio: 0.3 },
        },
      })
    }
    return base(input, init)
  })
  vi.stubGlobal('fetch', fetchMock)
  return fetchMock
}

const rowHas = (root, label, value) => {
  const nodes = Array.from(root.querySelectorAll('span,div,button,text'))
  const leaves = nodes.filter((el) => (el.textContent || '').trim() === label)
  return leaves.some((leaf) => {
    const parent = leaf.parentElement
    const text = parent ? (parent.textContent || '') : ''
    return text.includes(label) && text.includes(value)
  })
}

const rowsOk = (root) => (
  rowHas(root, '实际租金', '¥1.00') &&
  rowHas(root, '物流费', '¥1.00') &&
  rowHas(root, '损坏赔偿', '¥1.00') &&
  rowHas(root, '本单消耗', '1 点（面值 ¥1.00）') &&
  rowHas(root, '退还乐币', '9 点（面值 ¥9.00）') &&
  rowHas(root, '已收现金', '¥0.00') &&
  rowHas(root, '应补缴现金', '¥2.00')
)

const damageOrder = () => ({
  id: ORDER_ID,
  order_no: 'YL20261218-001',
  status: 'pending_damage_response',
  user_id: 'user-1',
  instrument_id: 'inst-1',
  rent_days: 30,
  rent_qty: 30,
  daily_rent: 100,
  deposit: 0,
  total_amount: 3000,
  amount: 3000,
  start_date: '2026-12-18',
  end_date: '2027-01-16',
  created_at: '2026-12-18T10:00:00Z',
  payment_records: [],
  status_history: [],
  logs: [],
  settlement: null,
  address: { name: '测试', phone: '13900000000', province: '北京', city: '北京', district: '朝阳', detail: '路1号' },
  damage: {
    report_id: REPORT_ID,
    damage_amount: 10000,
    shortfall: 11000,
    refund: 0,
    actual_rent_days: 1,
    actual_rent_amount: 0,
    status: 'pending',
    description: '面板划痕',
    photos: [],
  },
  fee_detail: {
    paid_block: {
      contract_rent: { amount: 0, date: '2026-12-18', tiers: [] },
      deposit: { amount: 0 },
      subtotal: 0,
      renewals: [],
    },
    payable_block: {
      actual_rent: { amount: 0, days: 1, tiers: [] },
      overdue_fee: { amount: 0, days: 0 },
      shipping_fee: { amount: 1000 },
      subtotal: 11000,
    },
    net_block: { direction: 'shortfall', amount: 11000, items: [] },
  },
})

const stubOrderDetailApis = () => {
  const base = installFetchMock()
  const fetchMock = vi.fn(async (input, init) => {
    const url = String(input)
    if (url.includes(`/orders/${ORDER_ID}/logs`)) return okJson({ code: 20000, data: { logs: [], total: 0 } })
    if (url.includes(`/orders/${ORDER_ID}/agreement`)) return okJson({ code: 20000, data: { required: false } })
    if (url.endsWith(`/orders/${ORDER_ID}`)) return okJson({ code: 20000, data: damageOrder() })
    if (url.includes('/appeals/') && url.endsWith('/agree')) return okJson({ code: 20000, data: { order_status: 'pending_damage_response' } })
    return base(input, init)
  })
  vi.stubGlobal('fetch', fetchMock)
  return fetchMock
}

const damageNotification = () => ({
  notification: {
    id: 'n-3602-damage',
    type: 'damage',
    title: '定损通知',
    content: '验收发现损坏',
    created_at: '2026-12-18T10:00:00Z',
    action_type: 'damage_accept_reject',
    ref_type: 'damage_report',
    ref_id: REPORT_ID,
    status: 'read',
    action_data: JSON.stringify({ damage_amount: 10000, deposit: 0, order_id: ORDER_ID }),
  },
  ref: {
    damage_report: {
      id: REPORT_ID,
      damage_amount: 10000,
      damage_description: '面板划痕',
      status: 'pending',
    },
    order: { id: ORDER_ID, deposit: 0 },
    damage: {
      report_id: REPORT_ID,
      damage_amount: 10000,
      shortfall: 11000,
      refund: 0,
      actual_rent_amount: 0,
      shipping_fee: 1000,
      paid_total: 0,
      payable_total: 11000,
      points_consumed: 0,
      points_refund: 0,
      points_refund_cents: 0,
      net_cash: -11000,
      net_cash_direction: 'shortfall',
      status: 'pending',
    },
  },
})

// Mirrors the real producer payload (#3602 Bug1):
// AgreeDamage(RefType=order) action_data includes the single-source
// pay_amount/refund_amount, and GetNotificationDetail merges action_data into
// ref (ref.type=order) — no ref.order/ref.damage is attached for order refs.
const paymentNotification = () => ({
  notification: {
    id: 'n-3602-payment',
    type: 'payment',
    title: '定损付款通知',
    content: '定损金额 ¥100.00，实际租期租金 ¥0.00，需补缴 ¥110.00',
    created_at: '2026-12-18T10:00:00Z',
    action_type: 'payment',
    ref_type: 'order',
    ref_id: ORDER_ID,
    status: 'read',
    action_data: JSON.stringify({
      damage_amount: 10000,
      deposit: 0,
      order_id: ORDER_ID,
      pay_amount: 11000,
      refund_amount: 0,
      net_cash: -11000,
      net_cash_direction: 'shortfall',
    }),
  },
  ref: {
    type: 'order',
    damage_amount: 10000,
    deposit: 0,
    order_id: ORDER_ID,
    pay_amount: 11000,
    refund_amount: 0,
    net_cash: -11000,
    net_cash_direction: 'shortfall',
  },
})

const stubNotificationApis = () => {
  const base = installFetchMock()
  const fetchMock = vi.fn(async (input, init) => {
    const url = String(input)
    const method = (init && init.method) || 'GET'
    if (url.endsWith('/notifications/n-3602-damage')) return okJson({ code: 20000, data: damageNotification() })
    if (url.endsWith('/notifications/n-3602-payment')) return okJson({ code: 20000, data: paymentNotification() })
    if (url.includes('/notifications/') && url.endsWith('/read') && method === 'POST') return okJson({ code: 20000, data: null })
    return base(input, init)
  })
  vi.stubGlobal('fetch', fetchMock)
  return fetchMock
}

let confirmSpy

beforeEach(() => {
  setCustomer()
  confirmSpy = vi.spyOn(dialog, 'confirm').mockImplementation(async () => false)
  vi.spyOn(dialog, 'toast').mockImplementation(async () => {})
  vi.spyOn(dialog, 'alert').mockImplementation(async () => {})
})

afterEach(() => {
  cleanup()
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
})

describe('R3 H5 支付页 damage 小票', () => {
  it('R3 H5 render 扁平全分 details 行值齐全且无 0.30/180.00', async () => {
    stubPaymentCalculate()
    window.history.replaceState({}, '', `/payment?type=damage&id=${ORDER_ID}`)
    const { default: Payment } = await import('../../src/pages/Payment')
    render(
      <MemoryRouter initialEntries={[`/payment?type=damage&id=${ORDER_ID}`]}>
        <Routes>
          <Route path="/payment" element={<Payment />} />
        </Routes>
      </MemoryRouter>
    )
    await waitFor(() => {
      expect(document.body.textContent).toContain('定损赔偿')
      expect(document.body.textContent).toContain('损坏赔偿')
    }, { timeout: 20000 })
    const text = document.body.textContent || ''
    const renderOk = text.includes('定损赔偿') && text.includes('乐币明细') && text.includes('现金明细')
    const rows = rowsOk(document.body)
    const pay200 = text.includes('微信支付 ¥2.00') && !text.includes('损失评估') && !text.includes('押金抵扣') && !text.includes('需补付')
    const no030 = !text.includes('0.30')
    const no180 = !text.includes('180.00')
    emit(`H3602_H5_RENDER=${bit(renderOk)}`)
    emit(`H3602_H5_ROWS_OK=${bit(rows)}`)
    emit(`H3602_H5_PAY_110=${bit(pay200)}`)
    emit(`H3602_H5_NO_030=${bit(no030)}`)
    emit(`H3602_H5_NO_180=${bit(no180)}`)
    expect(renderOk).toBe(true)
    expect(rows).toBe(true)
    expect(pay200).toBe(true)
    expect(no030).toBe(true)
    expect(no180).toBe(true)
  })
})

describe('R4 weapp 支付页 damage 小票', () => {
  it('R4 weapp render 同口径行值齐全且无 0.30/180.00', async () => {
    stubPaymentCalculate()
    window.history.replaceState({}, '', `/weapp-payment?type=damage&id=${ORDER_ID}`)
    const { default: WeappPayment } = await import('../../src/pages-weapp/payment/Payment')
    render(
      <MemoryRouter initialEntries={[`/weapp-payment?type=damage&id=${ORDER_ID}`]}>
        <Routes>
          <Route path="/weapp-payment" element={<WeappPayment />} />
        </Routes>
      </MemoryRouter>
    )
    await waitFor(() => {
      expect(document.body.textContent).toContain('定损赔偿')
      expect(document.body.textContent).toContain('损坏赔偿')
    }, { timeout: 20000 })
    const text = document.body.textContent || ''
    const renderOk = text.includes('定损赔偿') && text.includes('乐币明细') && text.includes('现金明细')
    const rows = rowsOk(document.body)
    const pay200 = text.includes('发起支付 ¥2.00') && !text.includes('损失评估') && !text.includes('押金抵扣') && !text.includes('需补付')
    const no030 = !text.includes('0.30')
    const no180 = !text.includes('180.00')
    emit(`W3602_W_RENDER=${bit(renderOk)}`)
    emit(`W3602_W_ROWS_OK=${bit(rows)}`)
    emit(`W3602_W_PAY_110=${bit(pay200)}`)
    emit(`W3602_W_NO_030=${bit(no030)}`)
    emit(`W3602_W_NO_180=${bit(no180)}`)
    expect(renderOk).toBe(true)
    expect(rows).toBe(true)
    expect(pay200).toBe(true)
    expect(no030).toBe(true)
    expect(no180).toBe(true)
  })
})

describe('R5 确认框与消息详情', () => {
  it('R5 订单详情 H5/weapp 确认框 + 消息详情方向/确认/支付跳转', async () => {
    let renderOk = true

    // ① H5 OrderDetail 确认框
    stubOrderDetailApis()
    confirmSpy.mockClear()
    window.history.replaceState({}, '', `/order?id=${ORDER_ID}`)
    render(
      <MemoryRouter initialEntries={[`/order?id=${ORDER_ID}`]}>
        <Routes>
          <Route path="/order" element={<OrderDetail />} />
          <Route path="/order/:id" element={<OrderDetail />} />
        </Routes>
      </MemoryRouter>
    )
    const acceptH5 = await waitFor(() => screen.getByText('接受'), { timeout: 20000 })
    fireEvent.click(acceptH5)
    await waitFor(() => expect(confirmSpy).toHaveBeenCalled(), { timeout: 10000 })
    const h5ConfirmMsg = String(confirmSpy.mock.calls[0]?.[0] || '')
    const orderH5Confirm110 = h5ConfirmMsg.includes('需补缴 ¥110.00') && !h5ConfirmMsg.includes('需补缴 ¥100.00')
    emit(`C3602_ORDER_H5_CONFIRM_110=${bit(orderH5Confirm110)}`)
    expect(orderH5Confirm110).toBe(true)
    cleanup()

    // ② weapp OrderDetail 确认框
    stubOrderDetailApis()
    confirmSpy.mockClear()
    window.history.replaceState({}, '', `/order?id=${ORDER_ID}`)
    render(<WeappOrderDetail />)
    const acceptWeapp = await waitFor(() => screen.getByText('接受'), { timeout: 20000 })
    fireEvent.click(acceptWeapp)
    await waitFor(() => expect(confirmSpy).toHaveBeenCalled(), { timeout: 10000 })
    const wConfirmMsg = String(confirmSpy.mock.calls[0]?.[0] || '')
    const orderWConfirm110 = wConfirmMsg.includes('需补缴 ¥110.00') && !wConfirmMsg.includes('需补缴 ¥100.00')
    emit(`C3602_ORDER_W_CONFIRM_110=${bit(orderWConfirm110)}`)
    expect(orderWConfirm110).toBe(true)
    cleanup()

    // ③ 定损通知：结算方向行 + 接受确认框
    stubNotificationApis()
    confirmSpy.mockClear()
    window.history.replaceState({}, '', '/message-detail?id=n-3602-damage')
    render(
      <MemoryRouter initialEntries={['/message-detail?id=n-3602-damage']}>
        <Routes>
          <Route path="/message-detail" element={<MessageDetail />} />
        </Routes>
      </MemoryRouter>
    )
    const msgAccept = await waitFor(() => screen.getByText('接受'), { timeout: 20000 })
    const directionText = document.body.textContent || ''
    const msgDirection110 = /应补缴现金\s*¥110\.00/.test(directionText)
      && directionText.includes('损坏赔偿')
      && !directionText.includes('应退 ¥7')
      && !directionText.includes('应退款 ¥9')
    emit(`C3602_MSG_DIRECTION_110=${bit(msgDirection110)}`)
    expect(msgDirection110).toBe(true)
    fireEvent.click(msgAccept)
    await waitFor(() => expect(confirmSpy).toHaveBeenCalled(), { timeout: 10000 })
    const msgConfirm = String(confirmSpy.mock.calls[0]?.[0] || '')
    const msgConfirm110 = msgConfirm.includes('应补缴现金 ¥110.00')
      && msgConfirm.includes('损坏赔偿 ¥100.00')
      && !msgConfirm.includes('需补缴 ¥110.00')
      && !msgConfirm.includes('应退 ¥7')
      && !msgConfirm.includes('应退款 ¥9')
    emit(`C3602_MSG_CONFIRM_110=${bit(msgConfirm110)}`)
    expect(msgConfirm110).toBe(true)
    cleanup()

    // ④ 支付通知：按钮金额 + H5 跳转 /payment
    stubNotificationApis()
    let landing = { path: '', search: '' }
    function Probe() {
      const loc = useLocation()
      landing = { path: loc.pathname, search: loc.search }
      return <div data-testid="landing">{`${loc.pathname}${loc.search}`}</div>
    }
    window.history.replaceState({}, '', '/message-detail?id=n-3602-payment')
    render(
      <MemoryRouter initialEntries={['/message-detail?id=n-3602-payment']}>
        <Routes>
          <Route path="/message-detail" element={<MessageDetail />} />
          <Route path="/payment" element={<Probe />} />
          <Route path="*" element={<Probe />} />
        </Routes>
      </MemoryRouter>
    )
    const payBtn = await waitFor(() => screen.getByText(/支付 ¥110\.00/), { timeout: 20000 })
    const msgPay110 = (payBtn.textContent || '').includes('支付 ¥110.00')
    emit(`C3602_MSG_PAY_110=${bit(msgPay110)}`)
    expect(msgPay110).toBe(true)
    fireEvent.click(payBtn)
    await waitFor(() => expect(landing.path).toBe('/payment'), { timeout: 10000 })
    const navOk = landing.path === '/payment' && landing.search.includes(`type=damage`) && landing.search.includes(`id=${ORDER_ID}`)
    emit(`C3602_MSG_NAV_PAYMENT=${bit(navOk)}`)
    expect(navOk).toBe(true)
    emit(`C3602_RENDER=${bit(renderOk)}`)
    expect(renderOk).toBe(true)
  })
})
