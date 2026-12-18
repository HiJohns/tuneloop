// #3609：订单详情结算状态区「去补缴」按钮的角色门控（H5 + weapp）。
//
// 契约（Accepted Plan #3609 §1.2 / §1.3 / Verification Matrix R1 R2）：
//   * 员工身份（isStaff）：保留「需补缴」金额行 + 只读「待顾客补缴」提示，
//     不渲染 [data-testid="shortfall-pay-cta"]，body 不含「去补缴」；
//   * 顾客身份：保留「去补缴 ¥25.00」按钮与跳转（H5 /payment?type=payment_shortfall&id=...，
//     weapp Taro.redirectTo /pages-weapp/payment/index?type=payment_shortfall&id=...）；
//   * 可证伪负例：同文件内联修前形态（员工上下文无条件渲染「去补缴」）必然命中，
//     证明员工无 CTA 断言不是恒真。
// 证据 token 走 process.stdout（setup.js 已 mock console.log）。
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, cleanup, fireEvent, waitFor } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation } from 'react-router-dom'
import { useEffect } from 'react'
import { installFetchMock, makeToken, customerToken } from './mock-platform'
import { fixtures } from './fixtures'

const emit = (token) => process.stdout.write(`${token}\n`)
const bit = (v) => (v ? '1' : '0')

const ORDER_ID = 'order-3609'

const order3609 = () => ({
  ...fixtures.order,
  id: ORDER_ID,
  status: 'returning',
  settlement: {
    refund_status: 'pending',
    payable_shortfall: 2500,
    refund_method: '',
    cash_refundable: 0,
    prepaid_refunded: 0,
    gift_points_refunded: 0,
  },
})

const jsonPayload = (data) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => ({ code: 20000, data, message: 'success' }),
  text: async () => JSON.stringify({ code: 20000, data, message: 'success' }),
  clone() { return this },
})

const stubOrderDetailApis = () => {
  const base = installFetchMock()
  const fetchMock = vi.fn(async (input, init) => {
    const url = String(input)
    if (url.includes(`/orders/${ORDER_ID}/logs`)) return jsonPayload({ logs: [], total: 0 })
    if (url.includes(`/orders/${ORDER_ID}/agreement`)) return jsonPayload({ required: false })
    if (url.endsWith(`/orders/${ORDER_ID}`)) return jsonPayload(order3609())
    return base(input, init)
  })
  vi.stubGlobal('fetch', fetchMock)
  return fetchMock
}

const setIdentity = (kind) => {
  window.localStorage.setItem('token', kind === 'customer' ? customerToken() : makeToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const queryTestId = (id) => document.body.querySelector(`[data-testid="${id}"]`)
const bodyText = () => document.body.textContent || ''

const waitSettlement = async () => {
  await waitFor(() => {
    expect(bodyText()).toContain('结算状态')
    expect(bodyText()).toContain('需补缴')
    expect(bodyText()).toContain('¥25.00')
  }, { timeout: 20000 })
}

const NaiveShortfall = () => (
  <div data-testid="naive-shortfall">
    <span>需补缴</span>
    <span>¥25.00</span>
    <button type="button">去补缴 ¥25.00</button>
  </div>
)

const H5Probe = ({ state }) => {
  const loc = useLocation()
  useEffect(() => {
    state.pathname = loc.pathname
    state.search = loc.search
  }, [loc, state])
  return <div data-testid="h5-nav-probe" />
}

const renderH5OrderDetail = async (probeState) => {
  window.history.replaceState({}, '', `/order?id=${ORDER_ID}`)
  const { default: OrderDetail } = await import('../../src/pages/OrderDetail')
  return render(
    <MemoryRouter initialEntries={[`/order?id=${ORDER_ID}`]}>
      <Routes>
        <Route path="/order" element={<OrderDetail />} />
        <Route path="/order/:id" element={<OrderDetail />} />
        <Route path="/payment" element={<H5Probe state={probeState} />} />
        <Route path="*" element={<H5Probe state={probeState} />} />
      </Routes>
    </MemoryRouter>,
  )
}

const renderWeappOrderDetail = async () => {
  window.history.replaceState({}, '', `/weapp-order-detail?id=${ORDER_ID}`)
  const { default: WeappOrderDetail } = await import('../../src/pages-weapp/order-detail/OrderDetail')
  return render(<WeappOrderDetail />)
}

afterEach(() => {
  cleanup()
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
})

describe('OD3609-H5 订单详情结算状态区「去补缴」角色门控', () => {
  it('员工：保留需补缴金额与只读提示，不渲染去补缴按钮', async () => {
    setIdentity('staff')
    stubOrderDetailApis()
    await renderH5OrderDetail({ pathname: '', search: '' })
    await waitSettlement()

    const text = bodyText()
    const amountOk = text.includes('需补缴') && text.includes('¥25.00')
    const hint = queryTestId('shortfall-staff-hint')
    const hintOk = hint && (hint.textContent || '').trim() === '待顾客补缴'
    const noCta = queryTestId('shortfall-pay-cta') === null && !text.includes('去补缴')

    emit(`H5_STAFF_AMOUNT=${bit(amountOk)}`)
    emit(`H5_STAFF_HINT=${bit(hintOk)}`)
    emit(`H5_STAFF_NO_CTA=${bit(noCta)}`)

    expect(amountOk).toBe(true)
    expect(hintOk).toBe(true)
    expect(noCta).toBe(true)
  })

  it('顾客：保留「去补缴 ¥25.00」按钮并跳转支付页', async () => {
    setIdentity('customer')
    stubOrderDetailApis()
    const nav = { pathname: '', search: '' }
    await renderH5OrderDetail(nav)
    await waitSettlement()

    const cta = queryTestId('shortfall-pay-cta')
    const ctaOk = !!cta && (cta.textContent || '').includes('去补缴 ¥25.00')
    emit(`H5_CUSTOMER_CTA=${bit(ctaOk)}`)
    expect(ctaOk).toBe(true)

    fireEvent.click(cta)
    await waitFor(() => {
      expect(nav.pathname).toBe('/payment')
    }, { timeout: 20000 })

    const params = new URLSearchParams(nav.search)
    const navOk = nav.pathname === '/payment'
      && params.get('type') === 'payment_shortfall'
      && params.get('id') === ORDER_ID
    emit(`H5_CUSTOMER_NAV=${bit(navOk)}`)
    expect(navOk).toBe(true)
  })

  it('可证伪负例：修前形态在员工上下文仍渲染「去补缴」', async () => {
    setIdentity('staff')
    render(<NaiveShortfall />)
    const naiveText = bodyText()
    const redProof = naiveText.includes('去补缴')
    emit(`H5_NEGATIVE_RED=${bit(redProof)}`)
    expect(redProof).toBe(true)
  })
})

describe('OD3609-WEAPP 订单详情结算状态区「去补缴」角色门控', () => {
  it('员工：保留需补缴金额与只读提示，不渲染去补缴按钮', async () => {
    setIdentity('staff')
    stubOrderDetailApis()
    await renderWeappOrderDetail()
    await waitSettlement()

    const text = bodyText()
    const amountOk = text.includes('需补缴') && text.includes('¥25.00')
    const hint = queryTestId('shortfall-staff-hint')
    const hintOk = hint && (hint.textContent || '').trim() === '待顾客补缴'
    const noCta = queryTestId('shortfall-pay-cta') === null && !text.includes('去补缴')

    emit(`WEAPP_STAFF_AMOUNT=${bit(amountOk)}`)
    emit(`WEAPP_STAFF_HINT=${bit(hintOk)}`)
    emit(`WEAPP_STAFF_NO_CTA=${bit(noCta)}`)

    expect(amountOk).toBe(true)
    expect(hintOk).toBe(true)
    expect(noCta).toBe(true)
  })

  it('顾客：保留「去补缴 ¥25.00」按钮并触发支付页跳转', async () => {
    setIdentity('customer')
    stubOrderDetailApis()
    const taro = (await import('@tarojs/taro')).default
    const redirectSpy = vi.spyOn(taro, 'redirectTo').mockImplementation(() => {})
    await renderWeappOrderDetail()
    await waitSettlement()

    const cta = queryTestId('shortfall-pay-cta')
    const ctaOk = !!cta && (cta.textContent || '').includes('去补缴 ¥25.00')
    emit(`WEAPP_CUSTOMER_CTA=${bit(ctaOk)}`)
    expect(ctaOk).toBe(true)

    fireEvent.click(cta)
    await waitFor(() => {
      expect(redirectSpy).toHaveBeenCalled()
    }, { timeout: 20000 })

    const args = redirectSpy.mock.calls[0]?.[0] || {}
    const expectedUrl = `/pages-weapp/payment/index?type=payment_shortfall&id=${ORDER_ID}`
    const navOk = args.url === expectedUrl
    emit(`WEAPP_CUSTOMER_NAV=${bit(navOk)}`)
    expect(navOk).toBe(true)
  })

  it('可证伪负例：修前形态在 weapp 员工上下文仍渲染「去补缴」', async () => {
    setIdentity('staff')
    render(<NaiveShortfall />)
    const naiveText = bodyText()
    const redProof = naiveText.includes('去补缴')
    emit(`WEAPP_NEGATIVE_RED=${bit(redProof)}`)
    expect(redProof).toBe(true)
  })
})
