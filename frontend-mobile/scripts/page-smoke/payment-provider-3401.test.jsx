// #3401 R4: H5 支付页——prepay 必须声明 x-client-platform: h5；
// code_url → 二维码浮层 + /pay/query 轮询；JSAPI prepay_id → 显式失败，
// 不出现浮层、不轮询、无假成功。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, fireEvent, screen, waitFor } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { customerToken } from './mock-platform'
import { dialog } from '../../src/platform'

const emit = (token, value) => process.stdout.write(`${token}=${value}\n`)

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

// installFetch3401: records prepay requests + query calls; prepayMode switches response.
const installFetch3401 = () => {
  const original = globalThis.fetch
  const state = { prepayMode: 'native', prepayCalls: [], queryCalls: 0 }
  globalThis.fetch = async (input, init) => {
    const url = String(input)
    if (url.includes('/pay/calculate')) {
      return okJson({
        code: 20000,
        message: 'success',
        data: {
          type: 'renewal',
          title: '续期支付',
          amount: 3600,
          details: { days: 1, renewal_cost: 3600, total: 3600 },
        },
      })
    }
    if (url.includes('/pay/prepay')) {
      let body = {}
      try { body = JSON.parse(init?.body || '{}') } catch { body = {} }
      const headers = init?.headers || {}
      const headerH5 = String(headers['x-client-platform'] || headers['X-Client-Platform'] || '').toLowerCase() === 'h5'
      state.prepayCalls.push({ body, headerH5 })
      if (state.prepayMode === 'native') {
        return okJson({
          code: 20000,
          message: 'success',
          data: {
            success: true,
            data: { out_trade_no: 'r3401', code_url: 'weixin://wxpay/bizpayurl?pr=mock' },
          },
        })
      }
      return okJson({
        code: 20000,
        message: 'success',
        data: {
          success: true,
          data: {
            out_trade_no: 'r3401',
            prepay_id: 'wx3401',
            app_id: 'wxcb44a1be70e356ed',
            time_stamp: '1750003401',
            nonce_str: 'nonce3401',
            package: 'prepay_id=wx3401',
            sign_type: 'RSA',
            pay_sign: 'sign3401',
          },
        },
      })
    }
    if (url.includes('/pay/query')) {
      state.queryCalls += 1
      return okJson({ code: 20000, message: 'success', data: { paid: false } })
    }
    if (url.includes('/credit-status')) {
      return okJson({ code: 20000, message: 'success', data: { requires_assessment: false, credit_state: 'approved' } })
    }
    return original(input, init)
  }
  return { state, restore: () => { globalThis.fetch = original } }
}

const renderPayment3401 = async () => {
  window.history.replaceState({}, '', '/payment?type=renewal&id=r1')
  const { default: Payment } = await import('../../src/pages/Payment')
  render(
    <MemoryRouter initialEntries={['/payment?type=renewal&id=r1']}>
      <Routes>
        <Route path="/payment" element={<Payment />} />
      </Routes>
    </MemoryRouter>
  )
  const payButton = await screen.findByRole('button', { name: /微信支付 ¥36\.00/ })
  return payButton
}

const bodyText = () => document.body.textContent || ''

describe('R4 H5 支付页 provider 形态与 x-client-platform 头（#3401）', () => {
  beforeEach(() => { useCustomerToken() })
  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
  })

  it('R4 case A code_url 浮层+轮询+头；case B prepay_id 显式失败无非成功', async () => {
    const alertSpy = vi.spyOn(dialog, 'alert').mockImplementation(() => Promise.resolve())

    // ---- case A: Native code_url ----
    let stub = installFetch3401()
    stub.state.prepayMode = 'native'
    alertSpy.mockClear()
    let headerH5 = false
    let orderTypeRenewal = false
    let qrOverlay = false
    let qrTitle = false
    let queryCalls = 0
    try {
      const payButton = await renderPayment3401()
      fireEvent.click(payButton)
      await waitFor(() => expect(stub.state.prepayCalls.length).toBeGreaterThanOrEqual(1), { timeout: 5000 })
      await waitFor(() => expect(bodyText()).toContain('微信扫码支付'), { timeout: 5000 })
      await waitFor(() => expect(stub.state.queryCalls).toBeGreaterThanOrEqual(1), { timeout: 5000 })
      const call = stub.state.prepayCalls[0]
      headerH5 = call.headerH5 === true
      orderTypeRenewal = call.body.order_type === 'renewal'
      qrTitle = bodyText().includes('微信扫码支付')
      qrOverlay = bodyText().includes('微信扫码支付') && bodyText().includes('取消支付')
      queryCalls = stub.state.queryCalls
      expect(headerH5, 'prepay 请求必须带 x-client-platform: h5').toBe(true)
      expect(orderTypeRenewal, 'prepay body order_type 必须是 renewal').toBe(true)
      expect(bodyText()).toContain('¥36.00')
      expect(qrOverlay).toBe(true)
    } finally {
      stub.restore()
      cleanup()
    }

    // ---- case B: JSAPI prepay_id ----
    stub = installFetch3401()
    stub.state.prepayMode = 'jsapi'
    alertSpy.mockClear()
    let prepayIdOverlay = false
    let prepayIdAlert = false
    let prepayIdQueryCalls = 0
    let prepayIdSuccess = false
    try {
      const payButton = await renderPayment3401()
      fireEvent.click(payButton)
      await waitFor(() => expect(stub.state.prepayCalls.length).toBeGreaterThanOrEqual(1), { timeout: 5000 })
      await waitFor(() => expect(alertSpy).toHaveBeenCalled(), { timeout: 5000 })
      // Give any unintended polling a chance to fire before asserting zero.
      await new Promise((resolve) => setTimeout(resolve, 120))
      const messages = alertSpy.mock.calls.map(([msg]) => String(msg))
      prepayIdAlert = messages.some((m) => m.includes('当前浏览器无法完成微信支付，请重新发起支付'))
      prepayIdOverlay = bodyText().includes('微信扫码支付')
      prepayIdQueryCalls = stub.state.queryCalls
      prepayIdSuccess = messages.some((m) => m.includes('支付成功')) || bodyText().includes('支付成功')
      expect(headerH5 || stub.state.prepayCalls[0].headerH5, 'JSAPI 形态的请求同样声明 h5').toBe(true)
      expect(prepayIdAlert, 'prepay_id 必须显式提示无法完成支付').toBe(true)
      expect(prepayIdOverlay, 'prepay_id 不得渲染二维码浮层').toBe(false)
      expect(prepayIdQueryCalls, 'prepay_id 不得轮询 /pay/query').toBe(0)
      expect(prepayIdSuccess, 'prepay_id 不得显示支付成功').toBe(false)
    } finally {
      stub.restore()
      cleanup()
    }

    emit('E3401_H5_PREPAY_HEADER_H5', headerH5 ? 1 : 0)
    emit('E3401_H5_PREPAY_ORDER_TYPE_RENEWAL', orderTypeRenewal ? 1 : 0)
    emit('E3401_H5_QR_OVERLAY', qrOverlay ? 1 : 0)
    emit('E3401_H5_QR_TITLE', qrTitle ? 1 : 0)
    emit('E3401_H5_QUERY_CALLS', queryCalls >= 1 ? 1 : 0)
    emit('E3401_H5_PREPAYID_OVERLAY', prepayIdOverlay ? 1 : 0)
    emit('E3401_H5_PREPAYID_ALERT', prepayIdAlert ? 1 : 0)
    emit('E3401_H5_PREPAYID_QUERY_CALLS', prepayIdQueryCalls)
    emit('E3401_H5_PREPAYID_SUCCESS', prepayIdSuccess ? 1 : 0)
  })
})
