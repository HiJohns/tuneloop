// #3521 R5/R6：纯乐币 0 元支付分支（H5 + weapp）必须调用 /pay/prepay，
// 服务端成功后才跳转，失败显式报错不跳转；并含旧短路负例自证伪。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, fireEvent, screen, waitFor, act } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation, useNavigate } from 'react-router-dom'
import Taro from '@tarojs/taro'
import { customerToken } from './mock-platform'
import { dialog } from '../../src/platform'

const emit = (token) => process.stdout.write(`${token}\n`)

const RENT_ID = '5b3e1d2f-9a8c-4f0e-b1d2-3c4e5f6a7b8c'

const okJson = (payload) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => payload,
  text: async () => JSON.stringify(payload),
  clone() { return this },
})

const useCustomerToken = () => {
  window.localStorage.setItem('token', customerToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const reactProps = (el) => {
  const key = Object.keys(el).find(k => k.startsWith('__reactProps$'))
  return key ? el[key] : null
}

const taroInput = async (el, value) => {
  await act(async () => {
    reactProps(el).onInput({ detail: { value }, target: { value } })
  })
}

// 统一 fetch 桩：/pay/calculate 返回 100 元租单 + 可抵 10000 分钱包；/pay/prepay 可切换 20000/40002。
const installPaymentStub = ({ prepayCode = 20000, prepayMessage = '' } = {}) => {
  const original = globalThis.fetch
  const state = {
    prepayCode,
    prepayMessage,
    prepayCalls: [],
    calculateCalls: 0,
  }
  globalThis.fetch = async (input, init) => {
    const url = String(input)
    if (url.includes('/pay/calculate')) {
      state.calculateCalls += 1
      return okJson({
        code: 20000,
        message: 'success',
        data: {
          type: 'rent',
          title: '支付确认',
          amount: 10000,
          details: { pricing_breakdown: '{}', deposit: 0, shipping_fee: 0 },
          wallet: { promo_points: 10000, max_gift_amount: 10000, max_gift_ratio: 1 },
        },
      })
    }
    if (url.includes('/pay/prepay')) {
      let body = {}
      try { body = JSON.parse(init?.body || '{}') } catch { body = {} }
      state.prepayCalls.push({ url, body })
      if (state.prepayCode === 20000) {
        return okJson({ code: 20000, message: 'success', data: { success: true, data: { out_trade_no: 'rent3521' } } })
      }
      return okJson({ code: state.prepayCode, message: state.prepayMessage })
    }
    if (url.includes('/credit-status')) {
      return okJson({ code: 20000, message: 'success', data: { requires_assessment: false, credit_state: 'approved' } })
    }
    return original(input, init)
  }
  return { state, restore: () => { globalThis.fetch = original } }
}

const renderH5AndClickPay = async () => {
  const landing = { path: '', search: '' }
  function LandingProbe() {
    const loc = useLocation()
    landing.path = loc.pathname
    landing.search = loc.search
    return <div data-testid="h5-landing">{`${loc.pathname}${loc.search}`}</div>
  }
  window.history.replaceState({}, '', `/payment?type=rent&id=${RENT_ID}`)
  const { default: Payment } = await import('../../src/pages/Payment')
  render(
    <MemoryRouter initialEntries={[`/payment?type=rent&id=${RENT_ID}`]}>
      <Routes>
        <Route path="/payment" element={<Payment />} />
        <Route path="*" element={<LandingProbe />} />
      </Routes>
    </MemoryRouter>
  )
  const giftInput = await waitFor(() => {
    const el = document.querySelector('input[type="number"]')
    if (!el) throw new Error('gift input not rendered')
    return el
  })
  fireEvent.change(giftInput, { target: { value: '100' } })
  const payButton = await screen.findByRole('button', { name: /确认支付 ¥0/ })
  fireEvent.click(payButton)
  return landing
}

function LegacyShortcut({ orderId }) {
  const navigate = useNavigate()
  return (
    <button onClick={() => { dialog.alert('支付成功'); navigate(`/success?order_id=${orderId}`) }}>
      旧短路支付
    </button>
  )
}

describe('R5 H5 支付页纯乐币 0 元分支调用 prepay 并仅在成功后跳转', () => {
  beforeEach(() => { useCustomerToken() })
  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
  })

  it('R5 纯乐币 0 元：调用 prepay 成功才跳转；40002 不跳转并提示；旧短路负例可判假', async () => {
    const alertSpy = vi.spyOn(dialog, 'alert').mockImplementation(() => Promise.resolve())
    const toastSpy = vi.spyOn(dialog, 'toast').mockImplementation(() => Promise.resolve())

    let prepayOk = false
    let noFalseSuccess = false
    let errorBlocked = false
    let redProof = false

    // --- 20000 成功分支 ---
    let stub = installPaymentStub({ prepayCode: 20000 })
    try {
      alertSpy.mockClear()
      toastSpy.mockClear()
      const landing = await renderH5AndClickPay()
      await waitFor(() => expect(landing.path).toBe('/success'), { timeout: 5000 })
      const call = stub.state.prepayCalls[0]
      const body = call?.body || {}
      prepayOk = call?.url.includes('/pay/prepay') === true &&
        Number(body.amount) === 0 &&
        Number(body.gift_used) === 100 &&
        body.coupon_code === undefined
      const orderId = new URLSearchParams(landing.search).get('order_id')
      noFalseSuccess = landing.path === '/success' && orderId === RENT_ID
      if (!prepayOk) {
        console.log('R5 prepay call:', call)
      }
    } finally {
      stub.restore()
      cleanup()
    }

    // --- 40002 失败分支 ---
    stub = installPaymentStub({ prepayCode: 40002, prepayMessage: '乐币余额不足' })
    try {
      alertSpy.mockClear()
      toastSpy.mockClear()
      const landing = await renderH5AndClickPay()
      await waitFor(() => expect(stub.state.prepayCalls.length).toBe(1), { timeout: 5000 })
      await waitFor(() => expect(alertSpy).toHaveBeenCalled(), { timeout: 5000 })
      const alerts = alertSpy.mock.calls.map(c => String(c[0] || ''))
      errorBlocked = landing.path === '' &&
        alertSpy.mock.calls.length > 0 &&
        alerts.some(a => a.includes('乐币余额不足')) &&
        !alerts.some(a => a.includes('支付成功'))
      if (!errorBlocked) {
        console.log('R5 error alerts:', alerts, 'landing:', landing)
      }
    } finally {
      stub.restore()
      cleanup()
    }

    // --- 旧短路负例（复刻修前 H5 0 元分支：不调 prepay 直接成功）---
    let legacyLanding = { path: '' }
    function LegacyProbe() {
      const loc = useLocation()
      legacyLanding.path = loc.pathname
      return <div data-testid="legacy-h5-probe">{loc.pathname}</div>
    }
    try {
      const negStub = installPaymentStub({ prepayCode: 20000 })
      alertSpy.mockClear()
      render(
        <MemoryRouter initialEntries={['/legacy-h5']}>
          <Routes>
            <Route path="/legacy-h5" element={<LegacyShortcut orderId={RENT_ID} />} />
            <Route path="*" element={<LegacyProbe />} />
          </Routes>
        </MemoryRouter>
      )
      fireEvent.click(await screen.findByRole('button', { name: '旧短路支付' }))
      await waitFor(() => expect(legacyLanding.path).toBe('/success'), { timeout: 5000 })
      redProof = negStub.state.prepayCalls.length === 0 &&
        alertSpy.mock.calls.some(c => String(c[0] || '').includes('支付成功'))
      negStub.restore()
    } finally {
      cleanup()
    }

    expect(prepayOk, `H5 prepay body amount=0 gift_used=100 required, calls=${JSON.stringify(stub.state.prepayCalls)}`).toBe(true)
    expect(noFalseSuccess, 'H5 20000 后应跳 /success 且保留 order_id').toBe(true)
    expect(errorBlocked, 'H5 40002 不应跳转且显示错误、无成功提示').toBe(true)
    expect(redProof, '旧短路负例不调 prepay 仍显示支付成功（判据可假）').toBe(true)

    emit(`P3521_H5_PREPAY_GIFT_OK=${prepayOk ? 1 : 0}`)
    emit(`P3521_H5_NO_FALSE_SUCCESS=${noFalseSuccess ? 1 : 0}`)
    emit(`P3521_H5_ERROR_BLOCKED=${errorBlocked ? 1 : 0}`)
    emit(`P3521_H5_RED_PROOF=${redProof ? 1 : 0}`)
  })
})

const weappPayControl = () => Array.from(document.querySelectorAll('div')).find((el) => {
  const text = (el.textContent || '').trim()
  return text === '发起支付 ¥0.00' && el.style && el.style.opacity !== ''
})

const renderWeappAndClickPay = async () => {
  window.history.replaceState({}, '', `/weapp-payment?type=rent&id=${RENT_ID}`)
  const { default: Payment } = await import('../../src/pages-weapp/payment/Payment')
  render(
    <MemoryRouter initialEntries={[`/weapp-payment?type=rent&id=${RENT_ID}`]}>
      <Routes>
        <Route path="/weapp-payment" element={<Payment />} />
      </Routes>
    </MemoryRouter>
  )
  const giftInput = await waitFor(() => {
    const el = document.querySelector('input[type="number"]')
    if (!el) throw new Error('weapp gift input not rendered')
    return el
  })
  await taroInput(giftInput, '100')
  const control = await waitFor(() => {
    const el = weappPayControl()
    if (!el) throw new Error('weapp pay control not rendered')
    return el
  })
  fireEvent.click(control)
}

function LegacyWeappShortcut({ orderId }) {
  return (
    <div
      data-testid="legacy-weapp-pay"
      style={{ opacity: 1 }}
      onClick={() => {
        dialog.toast('支付成功', { icon: 'success' })
        Taro.redirectTo({ url: `/pages-weapp/success/index?order_id=${orderId}` })
      }}
    >
      旧短路支付
    </div>
  )
}

describe('R6 weapp 支付页纯乐币 0 元分支调用 prepay 并仅在成功后跳转', () => {
  beforeEach(() => { useCustomerToken() })
  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
  })

  it('R6 纯乐币 0 元：weapp 调用 prepay 成功后才跳转；40002 不跳转并提示；旧短路负例可判假', async () => {
    const alertSpy = vi.spyOn(dialog, 'alert').mockImplementation(() => Promise.resolve())
    const toastSpy = vi.spyOn(dialog, 'toast').mockImplementation(() => Promise.resolve())
    const redirectSpy = vi.spyOn(Taro, 'redirectTo').mockImplementation(() => {})

    let prepayOk = false
    let noFalseSuccess = false
    let errorBlocked = false
    let redProof = false

    // --- 20000 成功分支 ---
    let stub = installPaymentStub({ prepayCode: 20000 })
    try {
      alertSpy.mockClear()
      toastSpy.mockClear()
      redirectSpy.mockClear()
      await renderWeappAndClickPay()
      await waitFor(() => expect(stub.state.prepayCalls.length).toBe(1), { timeout: 5000 })
      const call = stub.state.prepayCalls[0]
      const body = call?.body || {}
      prepayOk = call?.url.includes('/pay/prepay') === true &&
        Number(body.amount) === 0 &&
        Number(body.gift_used) === 100 &&
        body.coupon_code === undefined
      await waitFor(() => expect(redirectSpy).toHaveBeenCalled(), { timeout: 4000 })
      const url = String(redirectSpy.mock.calls[0]?.[0]?.url || '')
      noFalseSuccess = url.includes('/pages-weapp/success/index') && url.includes(`order_id=${RENT_ID}`)
      if (!prepayOk) console.log('R6 prepay call:', call)
    } finally {
      stub.restore()
      cleanup()
    }

    // --- 40002 失败分支 ---
    stub = installPaymentStub({ prepayCode: 40002, prepayMessage: '乐币余额不足' })
    try {
      alertSpy.mockClear()
      toastSpy.mockClear()
      redirectSpy.mockClear()
      await renderWeappAndClickPay()
      await waitFor(() => expect(stub.state.prepayCalls.length).toBe(1), { timeout: 5000 })
      await waitFor(() => expect(alertSpy).toHaveBeenCalled(), { timeout: 5000 })
      const alerts = alertSpy.mock.calls.map(c => String(c[0] || ''))
      errorBlocked = redirectSpy.mock.calls.length === 0 &&
        alerts.some(a => a.includes('乐币余额不足')) &&
        !toastSpy.mock.calls.some(c => String(c[0] || '').includes('支付成功'))
      if (!errorBlocked) {
        console.log('R6 error alerts:', alerts, 'redirects:', redirectSpy.mock.calls)
      }
    } finally {
      stub.restore()
      cleanup()
    }

    // --- 旧短路负例（复刻修前 weapp 0 元分支：不调 prepay 直接成功跳转）---
    const negStub = installPaymentStub({ prepayCode: 20000 })
    try {
      toastSpy.mockClear()
      redirectSpy.mockClear()
      render(
        <MemoryRouter initialEntries={['/legacy-weapp']}>
          <Routes>
            <Route path="/legacy-weapp" element={<LegacyWeappShortcut orderId={RENT_ID} />} />
          </Routes>
        </MemoryRouter>
      )
      fireEvent.click(await screen.findByTestId('legacy-weapp-pay'))
      await waitFor(() => expect(redirectSpy).toHaveBeenCalled(), { timeout: 3000 })
      const url = String(redirectSpy.mock.calls[0]?.[0]?.url || '')
      redProof = negStub.state.prepayCalls.length === 0 &&
        url.includes('/pages-weapp/success/index') &&
        toastSpy.mock.calls.some(c => String(c[0] || '').includes('支付成功'))
    } finally {
      negStub.restore()
      cleanup()
    }

    expect(prepayOk, `weapp prepay body amount=0 gift_used=100 required, calls=${JSON.stringify(stub.state.prepayCalls)}`).toBe(true)
    expect(noFalseSuccess, 'weapp 20000 后应 redirectTo 成功页且保留 order_id').toBe(true)
    expect(errorBlocked, 'weapp 40002 不应跳转且显示错误、无成功 toast').toBe(true)
    expect(redProof, '旧短路负例不调 prepay 仍跳成功页（判据可假）').toBe(true)

    emit(`P3521_WEAPP_PREPAY_GIFT_OK=${prepayOk ? 1 : 0}`)
    emit(`P3521_WEAPP_NO_FALSE_SUCCESS=${noFalseSuccess ? 1 : 0}`)
    emit(`P3521_WEAPP_ERROR_BLOCKED=${errorBlocked ? 1 : 0}`)
    emit(`P3521_WEAPP_RED_PROOF=${redProof ? 1 : 0}`)
  })
})
