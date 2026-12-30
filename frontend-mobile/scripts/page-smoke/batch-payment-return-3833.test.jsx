// #3833 R4: 支付成功按 return_path 回批量汇总页；无 return_path 保持成功页。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, waitFor, fireEvent, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation } from 'react-router-dom'
import Taro from '@tarojs/taro'
import { DialogHost, __resetDialogQueueForTest } from '../../src/components/AppDialog'
import { installFetchMock, customerToken } from './mock-platform'

const emit = (token) => process.stdout.write(`${token}\n`)

const json = (body, status = 200) => ({
  ok: status < 400,
  status,
  headers: { get: () => 'application/json' },
  json: async () => body,
  text: async () => JSON.stringify(body),
  clone() { return this },
})

function stubPaymentApi() {
  installFetchMock()
  const baseFetch = globalThis.fetch
  vi.stubGlobal('fetch', vi.fn(async (input, init = {}) => {
    const url = String(input)
    const method = String(init.method || 'GET').toUpperCase()
    if (url.includes('/credit-status')) {
      return json({ code: 20000, data: { requires_assessment: false, credit_state: '', order_status: 'reserved' } })
    }
    if (url.includes('/pay/calculate')) {
      return json({
        code: 20000,
        data: { type: 'rent', title: '租赁支付', amount: 0, details: {}, wallet: { promo_points: 0, max_gift_amount: 0 } },
      })
    }
    if (url.includes('/pay/prepay')) {
      return json({ code: 20000, data: { prepay: {}, amount: 0 } })
    }
    if (url.includes('/pay/query')) {
      return json({ code: 20000, data: { paid: true } })
    }
    return baseFetch(input, init)
  }))
}

async function renderH5Payment(entry) {
  const landing = { path: '', search: '' }
  function LandingProbe() {
    const loc = useLocation()
    landing.path = loc.pathname
    landing.search = loc.search
    return <div data-testid="landing-probe">{`${loc.pathname}${loc.search}`}</div>
  }
  const { default: Payment } = await import('../../src/pages/Payment')
  render(
    <MemoryRouter initialEntries={[entry]}>
      <DialogHost />
      <Routes>
        <Route path="/payment" element={<Payment />} />
        <Route path="*" element={<LandingProbe />} />
      </Routes>
    </MemoryRouter>,
  )
  const button = await screen.findByRole('button', { name: /确认支付 ¥0/ }, { timeout: 5000 })
  fireEvent.click(button)
  await waitFor(() => { expect(landing.path).not.toBe('') }, { timeout: 5000 })
  return landing
}

async function renderWeappPayment(entry) {
  window.history.replaceState({}, '', entry)
  const { default: Payment } = await import('../../src/pages-weapp/payment/Payment')
  const redirect = vi.spyOn(Taro, 'redirectTo')
  render(<Payment />)
  const payText = await screen.findByText(/发起支付 ¥0\.00/, {}, { timeout: 5000 })
  fireEvent.click(payText)
  await waitFor(() => expect(redirect).toHaveBeenCalled(), { timeout: 5000 })
  return redirect.mock.calls[0][0].url
}

describe('#3833 R4 支付 return_path 回跳', () => {
  beforeEach(() => {
    window.localStorage.setItem('token', customerToken())
    window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
  })
  afterEach(() => {
    cleanup()
    __resetDialogQueueForTest()
    vi.restoreAllMocks()
    vi.unstubAllGlobals()
  })

  it('R4-1 H5 rent 带 return_path → 支付成功回 /batch-payment', async () => {
    stubPaymentApi()
    const returnPath = encodeURIComponent('/batch-payment?order_ids=o1,o2')
    const landing = await renderH5Payment(`/payment?type=rent&id=o1&return_path=${returnPath}`)
    expect(landing.path).toBe('/batch-payment')
    expect(landing.search).toContain('order_ids=o1,o2')
    emit('H5_PAYMENT_RETURN_BATCH=1')
  })

  it('R4-2 H5 rent 无 return_path → 仍落 /success?order_id=o1', async () => {
    stubPaymentApi()
    const landing = await renderH5Payment('/payment?type=rent&id=o1')
    expect(landing.path).toBe('/success')
    expect(landing.search).toContain('order_id=o1')
    emit('H5_PAYMENT_DEFAULT_SUCCESS=1')
  })

  it('R4-3 weapp rent 带 return_path → redirectTo /pages-weapp/batch-payment/index', async () => {
    stubPaymentApi()
    const returnPath = encodeURIComponent('/batch-payment?order_ids=o1,o2')
    const url = await renderWeappPayment(`/pages-weapp/payment/index?type=rent&id=o1&return_path=${returnPath}`)
    expect(url).toBe('/pages-weapp/batch-payment/index?order_ids=o1,o2')
    emit('WEAPP_PAYMENT_RETURN_BATCH=1')
  })

  it('R4-4 weapp rent 无 return_path → 仍落 /pages-weapp/success/index?order_id=o1', async () => {
    stubPaymentApi()
    const url = await renderWeappPayment('/pages-weapp/payment/index?type=rent&id=o1')
    expect(url).toBe('/pages-weapp/success/index?order_id=o1')
    emit('WEAPP_PAYMENT_DEFAULT_SUCCESS=1')
  })
})
