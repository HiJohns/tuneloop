// #3619：员工订单详情退款成功后停留在订单详情并刷新为已完成（H5 + weapp）。
//
// 契约（Accepted Plan #3619 §1.2 / §1.3 / Verification Matrix R1 R2）：
//   * 员工退款成功（POST /api/orders/:id/refund 返回 20000）→ toast「退款成功」，
//     重新 GET /api/orders/:id 并展示「该订单已完成」，退款按钮消失；
//   * 不跳转顾客支付页 /payment?type=refund（H5）或 /pages-weapp/payment/index?type=refund
//     （weapp），因此也不会出现支付页员工阻断文案「员工账户不支持支付」；
//   * 可证伪负例：同文件内联修前形态跳转/重定向到顾客支付页，必然命中阻断文案或
//     redirectTo 支付页，证明正向断言不是恒真。
// 证据 token 走 process.stdout（setup.js 已 mock console.log）。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, fireEvent, waitFor } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation, useNavigate } from 'react-router-dom'
import { useEffect } from 'react'
import { installFetchMock, makeToken } from './mock-platform'
import { fixtures } from './fixtures'
import { dialog } from '../../src/platform'

const emit = (token) => process.stdout.write(`${token}\n`)
const bit = (v) => (v ? '1' : '0')

const ORDER_ID = 'order-3619'

const jsonPayload = (data) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => ({ code: 20000, data, message: 'success' }),
  text: async () => JSON.stringify({ code: 20000, data, message: 'success' }),
  clone() { return this },
})

const setIdentity = () => {
  window.localStorage.setItem('token', makeToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const queryTestId = (id) => document.body.querySelector(`[data-testid="${id}"]`)
const bodyText = () => document.body.textContent || ''

const orderState = (refundDone) => ({
  ...fixtures.order,
  id: ORDER_ID,
  order_no: 'ORDER-3619',
  status: refundDone ? 'completed' : 'deposit_refunding',
  settlement: null,
})

const installRefundFetchMock = () => {
  const base = installFetchMock()
  const state = { refundDone: false, postCount: 0, getCount: 0 }
  const fetchMock = vi.fn(async (input, init) => {
    const url = String(input)
    const method = String((init && init.method) || 'GET').toUpperCase()
    if (url.includes(`/orders/${ORDER_ID}/logs`)) return jsonPayload({ logs: [], total: 0 })
    if (url.includes(`/orders/${ORDER_ID}/agreement`)) return jsonPayload({ required: false })
    if (url.endsWith(`/orders/${ORDER_ID}/refund`) && method === 'POST') {
      state.postCount += 1
      state.refundDone = true
      return jsonPayload(null)
    }
    if (url.endsWith(`/orders/${ORDER_ID}`) && method === 'GET') {
      state.getCount += 1
      return jsonPayload(orderState(state.refundDone))
    }
    return base(input, init)
  })
  vi.stubGlobal('fetch', fetchMock)
  return state
}

let toastSpy

beforeEach(() => {
  setIdentity()
  vi.spyOn(dialog, 'confirm').mockResolvedValue(true)
  toastSpy = vi.spyOn(dialog, 'toast').mockImplementation(() => {})
  vi.spyOn(dialog, 'alert').mockImplementation(() => {})
})

afterEach(() => {
  cleanup()
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
})

const H5LocationProbe = ({ state }) => {
  const loc = useLocation()
  useEffect(() => {
    state.pathname = loc.pathname
    state.search = loc.search
    state.visited.push(loc.pathname)
    if (loc.pathname === '/payment') state.enteredPayment = true
  }, [loc, state])
  return <div data-testid="h5-location-probe" data-path={loc.pathname} />
}

const renderH5OrderDetail = async (nav) => {
  window.history.replaceState({}, '', `/staff/orders/${ORDER_ID}`)
  const { default: OrderDetail } = await import('../../src/pages/OrderDetail')
  const { default: Payment } = await import('../../src/pages/Payment')
  return render(
    <MemoryRouter initialEntries={[`/staff/orders/${ORDER_ID}`]}>
      <Routes>
        <Route path="/staff/orders/:id" element={<><H5LocationProbe state={nav} /><OrderDetail /></>} />
        <Route path="/payment" element={<><H5LocationProbe state={nav} /><Payment /></>} />
        <Route path="*" element={<H5LocationProbe state={nav} />} />
      </Routes>
    </MemoryRouter>,
  )
}

const renderWeappOrderDetail = async () => {
  window.history.replaceState({}, '', `/weapp-order-detail?id=${ORDER_ID}`)
  const { default: WeappOrderDetail } = await import('../../src/pages-weapp/order-detail/OrderDetail')
  return render(<WeappOrderDetail />)
}

describe('OD3619-H5 员工退款成功不跳顾客支付页', () => {
  it('员工退款成功：POST 1 次、toast、刷新为已完成、留在订单详情且无阻断文案', async () => {
    const state = installRefundFetchMock()
    const nav = { pathname: '', search: '', visited: [], enteredPayment: false }
    await renderH5OrderDetail(nav)

    const btn = await waitFor(() => {
      const el = queryTestId('staff-refund-btn')
      expect(el).toBeTruthy()
      return el
    }, { timeout: 20000 })
    const getCountBefore = state.getCount

    fireEvent.click(btn)
    await waitFor(() => {
      expect(state.refundDone).toBe(true)
      expect(bodyText()).toContain('该订单已完成')
    }, { timeout: 20000 })

    const text = bodyText()
    const postOk = state.postCount === 1
    const toastOk = toastSpy.mock.calls.some((args) => String(args[0] || '').includes('退款成功'))
    const noPaymentNav = nav.pathname === `/staff/orders/${ORDER_ID}` && !nav.enteredPayment
    const reloadedCompleted = state.getCount > getCountBefore
      && text.includes('该订单已完成')
      && queryTestId('staff-refund-btn') === null
    const noBlockedText = !text.includes('员工账户不支持支付') && !text.includes('暂无权限')

    emit(`H5_REFUND_POST=${bit(postOk)}`)
    emit(`H5_TOAST=${bit(toastOk)}`)
    emit(`H5_NO_PAYMENT_NAV=${bit(noPaymentNav)}`)
    emit(`H5_RELOADED_COMPLETED=${bit(reloadedCompleted)}`)
    emit(`H5_NO_BLOCKED_TEXT=${bit(noBlockedText)}`)

    expect(postOk).toBe(true)
    expect(toastOk).toBe(true)
    expect(noPaymentNav).toBe(true)
    expect(reloadedCompleted).toBe(true)
    expect(noBlockedText).toBe(true)
  })

  it('可证伪负例：修前形态跳转 /payment 命中员工阻断文案', async () => {
    const { default: Payment } = await import('../../src/pages/Payment')
    const NaiveH5StaffRefund = () => {
      const navigate = useNavigate()
      return (
        <button
          type="button"
          data-testid="naive-h5-refund"
          onClick={() => navigate(`/payment?type=refund&id=${ORDER_ID}`, { replace: true })}
        >
          退款
        </button>
      )
    }
    window.history.replaceState({}, '', `/staff/orders/${ORDER_ID}`)
    render(
      <MemoryRouter initialEntries={[`/staff/orders/${ORDER_ID}`]}>
        <Routes>
          <Route path="/staff/orders/:id" element={<NaiveH5StaffRefund />} />
          <Route path="/payment" element={<Payment />} />
        </Routes>
      </MemoryRouter>,
    )
    fireEvent.click(queryTestId('naive-h5-refund'))
    await waitFor(() => {
      expect(bodyText()).toContain('员工账户不支持支付')
    }, { timeout: 20000 })
    const redProof = bodyText().includes('员工账户不支持支付')
    emit(`H5_NEGATIVE_RED=${bit(redProof)}`)
    expect(redProof).toBe(true)
  })
})

describe('OD3619-WEAPP 员工退款成功不重定向顾客支付页', () => {
  it('员工退款成功：POST 1 次、toast、不调用 redirectTo、刷新为已完成且无阻断文案', async () => {
    const state = installRefundFetchMock()
    const taro = (await import('@tarojs/taro')).default
    const redirectSpy = vi.spyOn(taro, 'redirectTo').mockImplementation(() => {})

    await renderWeappOrderDetail()
    const btn = await waitFor(() => {
      const el = queryTestId('staff-refund-btn')
      expect(el).toBeTruthy()
      return el
    }, { timeout: 20000 })
    const getCountBefore = state.getCount

    fireEvent.click(btn)
    await waitFor(() => {
      expect(state.refundDone).toBe(true)
      expect(bodyText()).toContain('该订单已完成')
    }, { timeout: 20000 })

    const text = bodyText()
    const postOk = state.postCount === 1
    const toastOk = toastSpy.mock.calls.some((args) => String(args[0] || '').includes('退款成功'))
    const noPaymentRedirect = redirectSpy.mock.calls.length === 0
      && !redirectSpy.mock.calls.some((args) => String(args?.[0]?.url || args?.[0] || '').includes('/pages-weapp/payment/index?type=refund'))
    const reloadedCompleted = state.getCount > getCountBefore
      && text.includes('该订单已完成')
      && queryTestId('staff-refund-btn') === null
    const noBlockedText = !text.includes('员工账户不支持支付') && !text.includes('暂无权限')

    emit(`WEAPP_REFUND_POST=${bit(postOk)}`)
    emit(`WEAPP_TOAST=${bit(toastOk)}`)
    emit(`WEAPP_NO_PAYMENT_REDIRECT=${bit(noPaymentRedirect)}`)
    emit(`WEAPP_RELOADED_COMPLETED=${bit(reloadedCompleted)}`)
    emit(`WEAPP_NO_BLOCKED_TEXT=${bit(noBlockedText)}`)

    expect(postOk).toBe(true)
    expect(toastOk).toBe(true)
    expect(noPaymentRedirect).toBe(true)
    expect(reloadedCompleted).toBe(true)
    expect(noBlockedText).toBe(true)
  })

  it('可证伪负例：修前形态触发 Taro.redirectTo 到顾客支付页', async () => {
    const taro = (await import('@tarojs/taro')).default
    const redirectSpy = vi.spyOn(taro, 'redirectTo').mockImplementation(() => {})
    const NaiveWeappStaffRefund = () => (
      <button
        type="button"
        data-testid="naive-weapp-refund"
        onClick={() => taro.redirectTo({ url: `/pages-weapp/payment/index?type=refund&id=${ORDER_ID}` })}
      >
        退款
      </button>
    )
    render(<NaiveWeappStaffRefund />)
    fireEvent.click(queryTestId('naive-weapp-refund'))
    const called = redirectSpy.mock.calls.length > 0
    const target = String(redirectSpy.mock.calls[0]?.[0]?.url || redirectSpy.mock.calls[0]?.[0] || '')
    const redProof = called && target.includes('/pages-weapp/payment/index?type=refund')
    emit(`WEAPP_NEGATIVE_RED=${bit(redProof)}`)
    expect(redProof).toBe(true)
  })
})
