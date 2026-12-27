// #3172 R4/R5/R7: 确认订单页提交后路由（requires_assessment）与差额档位文案。
// jsdom real render + fireEvent；R4=weapp 副本，R5=H5 共享页，R7=档位文案（两端）。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, waitFor, fireEvent } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation } from 'react-router-dom'
import Taro from '@tarojs/taro'
import { installFetchMock, customerToken } from './mock-platform'
import { fixtures } from './fixtures'

const emit = (token) => process.stdout.write(`${token}\n`)

const json = (body, status = 200) => ({
  ok: status < 400,
  status,
  headers: { get: () => 'application/json' },
  json: async () => body,
  text: async () => JSON.stringify(body),
  clone() { return this },
})

function stubCheckoutApi({ singleOrder, batchOrder } = {}) {
  installFetchMock()
  const baseFetch = globalThis.fetch
  vi.stubGlobal('fetch', vi.fn(async (input, init = {}) => {
    const url = String(input)
    const method = String(init.method || 'GET').toUpperCase()
    if (method === 'POST' && url.includes('/user/orders/batch')) {
      return json({ code: 20000, message: 'success', data: batchOrder })
    }
    if (method === 'POST' && url.includes('/user/orders')) {
      return json({ code: 20000, message: 'success', data: singleOrder })
    }
    return baseFetch(input, init)
  }))
}

function LocationProbe() {
  const loc = useLocation()
  return <div data-testid="loc">{`${loc.pathname}${loc.search}`}</div>
}

// #3772 / #3727: AddressSelector.autoSelectDefault 挂载后异步拉取地址并回填
// selectedAddress；必须等到「应付」与默认地址摘要（收件人 + 修改）都出现后再
// 提交，否则点击早于地址回填，会命中「请选择收货地址」并提前返回。
async function waitForCheckoutReady() {
  await waitFor(() => {
    const text = document.body.textContent || ''
    expect(text).toContain('应付')
    expect(text).toContain(fixtures.address.recipient_name)
    expect(text).toContain('修改')
  }, { timeout: 5000 })
}

async function renderH5Checkout(entry) {
  window.history.replaceState({}, '', entry)
  const { default: Page } = await import('../../src/pages/Checkout')
  render(
    <MemoryRouter initialEntries={[entry]}>
      <Routes>
        <Route path="/checkout" element={<Page />} />
        <Route path="/payment" element={<LocationProbe />} />
        <Route path="/credit-assessment" element={<LocationProbe />} />
        <Route path="/success" element={<LocationProbe />} />
      </Routes>
    </MemoryRouter>,
  )
  await waitForCheckoutReady()
}

async function renderWeappCheckout(entry) {
  window.history.replaceState({}, '', entry)
  const { default: Page } = await import('../../src/pages-weapp/Checkout')
  render(<Page />)
  await waitForCheckoutReady()
}

const clickButtonMatching = (pattern) => {
  const button = Array.from(document.querySelectorAll('button'))
    .find(b => pattern.test(b.textContent || ''))
  expect(button, `button matching ${pattern}`).toBeTruthy()
  fireEvent.click(button)
  return button
}

const setConfig = (config) => {
  if (config === undefined) window.localStorage.removeItem('app_config')
  else window.localStorage.setItem('app_config', JSON.stringify(config))
}

describe('#3172 R4/R5/R7 确认订单页', () => {
  beforeEach(() => {
    window.localStorage.setItem('token', customerToken())
    window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
  })
  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
    vi.unstubAllGlobals()
  })

  it('R4-1 weapp requires_assessment=false → 直接进支付页', async () => {
    stubCheckoutApi({ singleOrder: { order_id: 'o-3172', requires_assessment: false } })
    const redirect = vi.spyOn(Taro, 'redirectTo')
    await renderWeappCheckout('/weapp-checkout?id=inst-1')
    clickButtonMatching(/提交订单/)
    await waitFor(() => expect(redirect).toHaveBeenCalled())
    expect(redirect.mock.calls[0][0].url).toBe('/pages-weapp/payment/index?type=rent&id=o-3172')
    emit('WEAPP_SUBMIT_PAY=1')
  })

  it('R4-2 weapp requires_assessment=true → 评测页', async () => {
    stubCheckoutApi({ singleOrder: { order_id: 'o-3172', requires_assessment: true } })
    const redirect = vi.spyOn(Taro, 'redirectTo')
    await renderWeappCheckout('/weapp-checkout?id=inst-1')
    clickButtonMatching(/提交订单/)
    await waitFor(() => expect(redirect).toHaveBeenCalled())
    expect(redirect.mock.calls[0][0].url).toBe('/pages-weapp/credit-assessment/index?order_id=o-3172')
    emit('WEAPP_SUBMIT_ASSESS=1')
  })

  it('R4-3 weapp 缺失 requires_assessment → 评测页（fail-closed 负例）', async () => {
    stubCheckoutApi({ singleOrder: { order_id: 'o-3172' } })
    const redirect = vi.spyOn(Taro, 'redirectTo')
    await renderWeappCheckout('/weapp-checkout?id=inst-1')
    clickButtonMatching(/提交订单/)
    await waitFor(() => expect(redirect).toHaveBeenCalled())
    expect(redirect.mock.calls[0][0].url).toBe('/pages-weapp/credit-assessment/index?order_id=o-3172')
    emit('WEAPP_SUBMIT_MISSING_ASSESS=1')
  })

  it('R4-4 weapp 批量下单首单 requires_assessment=false → 支付页', async () => {
    stubCheckoutApi({
      batchOrder: { orders: [{ order_id: 'o-3172', requires_assessment: false }] },
    })
    const redirect = vi.spyOn(Taro, 'redirectTo')
    await renderWeappCheckout('/weapp-checkout')
    clickButtonMatching(/确认支付/)
    await waitFor(() => expect(redirect).toHaveBeenCalled())
    expect(redirect.mock.calls[0][0].url).toBe('/pages-weapp/payment/index?type=rent&id=o-3172')
    emit('WEAPP_BATCH_PAY=1')
  })

  it('R5-1 H5 requires_assessment=false → 支付页', async () => {
    stubCheckoutApi({ singleOrder: { order_id: 'o-3172', requires_assessment: false } })
    await renderH5Checkout('/checkout?id=inst-1')
    clickButtonMatching(/提交订单/)
    await waitFor(() => expect(document.body.textContent).toContain('/payment?type=rent&id=o-3172'))
    emit('H5_SUBMIT_PAY=1')
  })

  it('R5-2 H5 requires_assessment=true → 评测页', async () => {
    stubCheckoutApi({ singleOrder: { order_id: 'o-3172', requires_assessment: true } })
    await renderH5Checkout('/checkout?id=inst-1')
    clickButtonMatching(/提交订单/)
    await waitFor(() => expect(document.body.textContent).toContain('/credit-assessment?order_id=o-3172'))
    emit('H5_SUBMIT_ASSESS=1')
  })

  it('R5-3 H5 批量下单首单 requires_assessment=false → 支付页', async () => {
    stubCheckoutApi({
      batchOrder: { orders: [{ order_id: 'o-3172', requires_assessment: false }] },
    })
    await renderH5Checkout('/checkout')
    clickButtonMatching(/确认支付/)
    await waitFor(() => expect(document.body.textContent).toContain('/payment?type=rent&id=o-3172'))
    emit('H5_BATCH_PAY=1')
  })

  it('R7-1 weapp 停用：差额档位副标题不含评测字样', async () => {
    setConfig({ credit_assessment: { enabled: false } })
    stubCheckoutApi()
    await renderWeappCheckout('/weapp-checkout?id=inst-1')
    await waitFor(() => expect(document.body.textContent).toContain('差额押金'))
    const text = document.body.textContent || ''
    expect(text).toContain('需 2 位担保人')
    expect(text).not.toContain('微信信用评测')
    emit('WEAPP_TIER_PLAIN=1')
  })

  it('R7-2 weapp 启用：保留原档位副标题', async () => {
    setConfig({ credit_assessment: { enabled: true } })
    stubCheckoutApi()
    await renderWeappCheckout('/weapp-checkout?id=inst-1')
    await waitFor(() => expect(document.body.textContent).toContain('差额押金'))
    expect(document.body.textContent || '').toContain('需 2 位担保人 + 微信信用评测')
    emit('WEAPP_TIER_LEGACY=1')
  })

  it('R7-3 H5 停用：差额档位副标题不含评测字样', async () => {
    setConfig({ credit_assessment: { enabled: false } })
    stubCheckoutApi()
    await renderH5Checkout('/checkout?id=inst-1')
    await waitFor(() => expect(document.body.textContent).toContain('差额押金'))
    const text = document.body.textContent || ''
    expect(text).toContain('需 2 位担保人')
    expect(text).not.toContain('微信信用评测')
    emit('H5_TIER_PLAIN=1')
  })

  it('R7-4 H5 启用：保留原档位副标题', async () => {
    setConfig({ credit_assessment: { enabled: true } })
    stubCheckoutApi()
    await renderH5Checkout('/checkout?id=inst-1')
    await waitFor(() => expect(document.body.textContent).toContain('差额押金'))
    expect(document.body.textContent || '').toContain('需 2 位担保人 + 微信信用评测')
    emit('H5_TIER_LEGACY=1')
  })
})
