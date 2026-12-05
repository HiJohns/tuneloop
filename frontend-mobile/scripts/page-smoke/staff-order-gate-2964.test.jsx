// #2964 R1–R4：员工身份不得走顾客域交易链路（确认订单页 / 支付页，H5 + weapp 源）。
//
// 用户契约（Decision Lock D1/D3）：
//   员工身份（isStaffRole() 为真，JWT oid/tid/role）→ 只渲染阻断视图
//   （checkout-staff-blocked / payment-staff-blocked + 「员工账户不支持…」+「去首页」），
//   不渲染「提交订单」/支付按钮；顾客身份（role=USER，无 oid/tid）行为不变。
//
// 证据形态：@testing-library 真实 render（非源码 grep），身份双向（员工阻断 + 顾客正例），
// 并内置可证伪负例（NaiveCheckout / NaivePayment = 修前形态）证明判定式不是恒真。
// 证据 token 走 process.stdout（setup.js 已 mock console.log）。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, waitFor } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { installFetchMock, makeToken, customerToken } from './mock-platform'

const emit = (token) => process.stdout.write(`${token}\n`)

const STAFF_TOKEN = makeToken() // role=STAFF + oid/tid（setup.js 默认身份）
const CUSTOMER_TOKEN = customerToken() // role=USER，无 oid/tid

const setIdentity = (which) => {
  window.localStorage.setItem('token', which === 'customer' ? CUSTOMER_TOKEN : STAFF_TOKEN)
}

const text = () => document.body.textContent || ''
const blocked = (testid) => document.body.querySelector(`[data-testid="${testid}"]`)
const canSubmitOrder = (root) => /提交订单/.test(root.textContent || '')
// 支付按钮文案跨端两种形态：H5「微信支付 ¥…」/ weapp「发起支付 ¥…」（同为支付控件）。
const canPay = (root) => /微信支付|发起支付/.test(root.textContent || '')

// 支付页需要 /pay/calculate 与 /credit-status 的确定性响应（plan G0 R3 夹具）。
const stubPaymentApis = () => {
  const baseFetch = global.fetch
  vi.stubGlobal('fetch', vi.fn(async (input, init) => {
    const url = String(input)
    const jsonResp = (data) => ({
      ok: true, status: 200, headers: { get: () => 'application/json' },
      json: async () => ({ code: 20000, data, message: 'success' }),
      text: async () => '', clone() { return this },
    })
    if (url.includes('/pay/calculate')) {
      return jsonResp({ type: 'rent', title: '租赁支付', amount: 35400, details: {}, wallet: null })
    }
    if (url.includes('/credit-status')) return jsonResp({})
    return baseFetch(input, init)
  }))
}

const renderH5Checkout = async () => {
  const { default: Checkout } = await import('../../src/pages/Checkout')
  return render(
    <MemoryRouter initialEntries={['/checkout?id=inst-1']}>
      <Routes>
        <Route path="/checkout" element={<Checkout />} />
      </Routes>
    </MemoryRouter>
  )
}

const renderWeappCheckout = async () => {
  window.history.replaceState({}, '', '/weapp-checkout?id=inst-1')
  const { default: Checkout } = await import('../../src/pages-weapp/checkout')
  return render(
    <MemoryRouter initialEntries={['/weapp-checkout?id=inst-1']}>
      <Routes>
        <Route path="/weapp-checkout" element={<Checkout />} />
      </Routes>
    </MemoryRouter>
  )
}

const renderH5Payment = async () => {
  const { default: Payment } = await import('../../src/pages/Payment')
  return render(
    <MemoryRouter initialEntries={['/payment?type=rent&id=order-1']}>
      <Routes>
        <Route path="/payment" element={<Payment />} />
      </Routes>
    </MemoryRouter>
  )
}

const renderWeappPayment = async () => {
  window.history.replaceState({}, '', '/weapp-payment?type=rent&id=order-1')
  const { default: Payment } = await import('../../src/pages-weapp/payment')
  return render(
    <MemoryRouter initialEntries={['/weapp-payment?type=rent&id=order-1']}>
      <Routes>
        <Route path="/weapp-payment" element={<Payment />} />
      </Routes>
    </MemoryRouter>
  )
}

// 可证伪负例（修前形态）：无条件渲染下单/支付控件。
const NaiveCheckout = () => <div>提交订单</div>
const NaivePayment = () => <div>发起支付 ¥0.01</div>

beforeEach(() => {
  installFetchMock()
})

afterEach(() => {
  cleanup()
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
})

describe('员工身份不得走顾客域交易链路 (#2964 R1 H5 确认订单页)', () => {
  it('R1-1 员工：渲染阻断视图，无「提交订单」', async () => {
    setIdentity('staff')
    await renderH5Checkout()
    await waitFor(() => {
      expect(blocked('checkout-staff-blocked')).toBeTruthy()
    })
    expect(text()).toContain('员工账户不支持下单')
    expect(text()).toContain('请切换到顾客身份后使用')
    expect(canSubmitOrder(document.body)).toBe(false)
    expect(blocked('checkout-staff-go-home')).toBeTruthy()
    emit('CHECKOUT_H5_STAFF_BLOCKED=1')
    emit('CHECKOUT_H5_STAFF_SUBMIT=0')
  })

  it('R1-2 顾客：无阻断视图，正常渲染「提交订单」', async () => {
    setIdentity('customer')
    await renderH5Checkout()
    await waitFor(() => {
      expect(canSubmitOrder(document.body)).toBe(true)
    })
    expect(blocked('checkout-staff-blocked')).toBeNull()
    expect(text()).not.toContain('员工账户不支持下单')
    emit('CHECKOUT_H5_CUSTOMER_SUBMIT=1')
    emit('CHECKOUT_H5_CUSTOMER_BLOCKED=0')
  })

  it('R1-3 可证伪负例：修前形态（无条件渲染）判「可提交」，证明断言不是恒真', async () => {
    render(<NaiveCheckout />)
    expect(canSubmitOrder(document.body)).toBe(true)
    emit('NAIVE_CHECKOUT_RED=1')
  })
})

describe('员工身份不得走顾客域交易链路 (#2964 R2 weapp 确认订单页)', () => {
  it('R2-1 员工：渲染阻断视图，无「提交订单」', async () => {
    setIdentity('staff')
    await renderWeappCheckout()
    await waitFor(() => {
      expect(blocked('checkout-staff-blocked')).toBeTruthy()
    })
    expect(text()).toContain('员工账户不支持下单')
    expect(canSubmitOrder(document.body)).toBe(false)
    emit('CHECKOUT_WEAPP_STAFF_BLOCKED=1')
    emit('CHECKOUT_WEAPP_STAFF_SUBMIT=0')
  })

  it('R2-2 顾客：正常渲染「提交订单」', async () => {
    setIdentity('customer')
    await renderWeappCheckout()
    await waitFor(() => {
      expect(canSubmitOrder(document.body)).toBe(true)
    })
    expect(blocked('checkout-staff-blocked')).toBeNull()
    emit('CHECKOUT_WEAPP_CUSTOMER_SUBMIT=1')
  })
})

describe('员工身份不得走顾客域交易链路 (#2964 R3 H5 支付页)', () => {
  it('R3-1 员工：渲染阻断视图，无支付按钮', async () => {
    setIdentity('staff')
    stubPaymentApis()
    await renderH5Payment()
    await waitFor(() => {
      expect(blocked('payment-staff-blocked')).toBeTruthy()
    })
    expect(text()).toContain('员工账户不支持支付')
    expect(canPay(document.body)).toBe(false)
    expect(blocked('payment-staff-go-home')).toBeTruthy()
    emit('PAYMENT_H5_STAFF_BLOCKED=1')
    emit('PAYMENT_H5_STAFF_PAY_BTN=0')
  })

  it('R3-2 顾客：无阻断视图，渲染支付按钮', async () => {
    setIdentity('customer')
    stubPaymentApis()
    await renderH5Payment()
    await waitFor(() => {
      expect(canPay(document.body)).toBe(true)
    })
    expect(blocked('payment-staff-blocked')).toBeNull()
    expect(text()).not.toContain('员工账户不支持支付')
    emit('PAYMENT_H5_CUSTOMER_PAY_BTN=1')
    emit('PAYMENT_H5_CUSTOMER_BLOCKED=0')
  })

  it('R3-3 可证伪负例：修前形态（无条件渲染支付按钮）判「可支付」', async () => {
    render(<NaivePayment />)
    expect(canPay(document.body)).toBe(true)
    emit('NAIVE_PAYMENT_RED=1')
  })
})

describe('员工身份不得走顾客域交易链路 (#2964 R4 weapp 支付页)', () => {
  it('R4-1 员工：渲染阻断视图，无支付按钮', async () => {
    setIdentity('staff')
    stubPaymentApis()
    await renderWeappPayment()
    await waitFor(() => {
      expect(blocked('payment-staff-blocked')).toBeTruthy()
    })
    expect(text()).toContain('员工账户不支持支付')
    expect(canPay(document.body)).toBe(false)
    emit('PAYMENT_WEAPP_STAFF_BLOCKED=1')
    emit('PAYMENT_WEAPP_STAFF_PAY_BTN=0')
  })

  it('R4-2 顾客：正常渲染支付按钮', async () => {
    setIdentity('customer')
    stubPaymentApis()
    await renderWeappPayment()
    await waitFor(() => {
      expect(canPay(document.body)).toBe(true)
    })
    expect(blocked('payment-staff-blocked')).toBeNull()
    emit('PAYMENT_WEAPP_CUSTOMER_PAY_BTN=1')
  })
})
