// #3834 R1: 批量下单后支付前返回栈 + 空态出口（H5 / weapp，jsdom 真实 render + fireEvent）。
//
// 覆盖面：
//   H5-1 批量下单后 replace /checkout → 支付页返回落 /cart，且购物车/快照按 #3108 清理
//   H5-2 空态具备 H5PageHeader（标题/返回）+ 去购物车/去首页行动按钮 + BottomNav
//   WEAPP-1 批量下单 Taro.redirectTo 到支付页（替换历史）+ 清理购物车/快照
//   WEAPP-2 空态具备行动按钮（redirectTo cart / switchTab home）+ BottomNavWeapp
//   NEG-1 旧 push 夹具从 /payment 返回落 /checkout（证明夹具能区分 push/replace）
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, waitFor, fireEvent } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation, useNavigate } from 'react-router-dom'
import Taro from '@tarojs/taro'
import { installFetchMock, customerToken } from './mock-platform'
import { fixtures } from './fixtures'
import { cartSignature } from '../../src/utils/checkoutSelection.mjs'

const emit = (token) => process.stdout.write(`${token}\n`)

const json = (body, status = 200) => ({
  ok: status < 400,
  status,
  headers: { get: () => 'application/json' },
  json: async () => body,
  text: async () => JSON.stringify(body),
  clone() { return this },
})

function stubCheckoutApi({ batchOrder } = {}) {
  installFetchMock()
  const baseFetch = globalThis.fetch
  vi.stubGlobal('fetch', vi.fn(async (input, init = {}) => {
    const url = String(input)
    const method = String(init.method || 'GET').toUpperCase()
    if (method === 'POST' && url.includes('/user/orders/batch')) {
      return json({ code: 20000, message: 'success', data: batchOrder })
    }
    return baseFetch(input, init)
  }))
}

function LocationProbe() {
  const loc = useLocation()
  return <div data-testid="loc">{`${loc.pathname}${loc.search}`}</div>
}

function PaymentProbe() {
  const navigate = useNavigate()
  const loc = useLocation()
  return (
    <div>
      <div data-testid="loc">{`${loc.pathname}${loc.search}`}</div>
      <button data-testid="payment-back" onClick={() => navigate(-1)}>返回</button>
    </div>
  )
}

function LegacyCheckoutProbe() {
  const navigate = useNavigate()
  return (
    <div>
      <div data-testid="loc">/checkout</div>
      <button data-testid="legacy-to-payment" onClick={() => navigate('/payment')}>去支付</button>
    </div>
  )
}

function LegacyPaymentProbe() {
  const navigate = useNavigate()
  return (
    <div>
      <div data-testid="loc">/payment</div>
      <button data-testid="legacy-back" onClick={() => navigate(-1)}>返回</button>
    </div>
  )
}

const cartKey = 'cart_user-1'
const seedCart = () => window.localStorage.setItem(cartKey, JSON.stringify({ items: [fixtures.cartItem] }))
const seedSnapshot = () => window.localStorage.setItem('cart_checkout', JSON.stringify({
  v: 1,
  items: [fixtures.cartItem],
  selected_ids: [fixtures.cartItem.instrument_id],
  cart_sig: cartSignature([fixtures.cartItem]),
}))

async function waitForCheckoutReady() {
  await waitFor(() => {
    const text = document.body.textContent || ''
    expect(text).toContain('应付')
    expect(text).toContain(fixtures.address.recipient_name)
    expect(text).toContain('修改')
  }, { timeout: 5000 })
}

const clickButtonMatching = (pattern) => {
  const button = Array.from(document.querySelectorAll('button'))
    .find(b => pattern.test(b.textContent || ''))
  expect(button, `button matching ${pattern}`).toBeTruthy()
  fireEvent.click(button)
  return button
}

const locText = () => {
  const el = document.querySelector('[data-testid="loc"]')
  return el ? el.textContent || '' : ''
}

describe('#3834 批量下单返回栈与空态出口', () => {
  beforeEach(() => {
    window.localStorage.setItem('token', customerToken())
    window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
    window.localStorage.setItem('cart', JSON.stringify({ items: [] }))
  })
  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
    vi.unstubAllGlobals()
  })

  it('R1-1 H5 批量下单后支付页返回落 /cart 且清理购物车/快照', async () => {
    stubCheckoutApi({ batchOrder: { orders: [{ order_id: 'o-3834', requires_assessment: false }] } })
    seedCart()
    seedSnapshot()
    window.history.replaceState({}, '', '/checkout')
    const { default: Page } = await import('../../src/pages/Checkout')
    render(
      <MemoryRouter initialEntries={['/cart', '/checkout']}>
        <Routes>
          <Route path="/cart" element={<LocationProbe />} />
          <Route path="/checkout" element={<Page />} />
          <Route path="/payment" element={<PaymentProbe />} />
        </Routes>
      </MemoryRouter>,
    )
    await waitForCheckoutReady()
    clickButtonMatching(/确认支付/)
    await waitFor(() => expect(locText()).toContain('/payment'))
    expect(locText()).toContain('/payment?type=rent&id=o-3834')

    const cart = JSON.parse(window.localStorage.getItem(cartKey) || '{"items":[]}')
    expect(cart.items).toHaveLength(0)
    expect(window.localStorage.getItem('cart_checkout')).toBeNull()
    emit('R1_H5_BATCH_CART_CLEARED=1')

    fireEvent.click(document.querySelector('[data-testid="payment-back"]'))
    await waitFor(() => expect(locText()).toBe('/cart'))
    emit('R1_H5_BATCH_REPLACE_BACK=1')
  })

  it('R1-2 H5 空态具备标题/返回、行动按钮与底部导航', async () => {
    installFetchMock()
    window.localStorage.removeItem(cartKey)
    window.localStorage.removeItem('cart_checkout')
    window.history.replaceState({}, '', '/checkout')
    const { default: Page } = await import('../../src/pages/Checkout')
    const { container } = render(
      <MemoryRouter initialEntries={['/cart', '/checkout']}>
        <Routes>
          <Route path="/cart" element={<LocationProbe />} />
          <Route path="/checkout" element={<Page />} />
          <Route path="/" element={<LocationProbe />} />
        </Routes>
      </MemoryRouter>,
    )
    const empty = await waitFor(() => {
      const el = container.querySelector('[data-testid="checkout-batch-empty"]')
      expect(el).toBeTruthy()
      return el
    })
    expect(container.querySelector('[data-testid="h5-page-header"]')).toBeTruthy()
    expect(container.querySelector('[data-testid="h5-page-back"]')).toBeTruthy()
    const title = container.querySelector('[data-testid="checkout-batch-empty-title"]')
    expect(title).toBeTruthy()
    expect(title.textContent).toContain('购物车为空')
    expect(empty.textContent).toContain('确认订单')
    emit('R1_H5_EMPTY_HEADER_BACK=1')

    const cartBtn = container.querySelector('[data-testid="checkout-batch-empty-cart"]')
    const homeBtn = container.querySelector('[data-testid="checkout-batch-empty-home"]')
    expect(cartBtn).toBeTruthy()
    expect(homeBtn).toBeTruthy()
    expect(cartBtn.textContent).toContain('去购物车')
    expect(homeBtn.textContent).toContain('去首页')

    const text = document.body.textContent || ''
    for (const label of ['首页', '商城', '维修', '我的']) {
      expect(text).toContain(label)
    }
    emit('R1_H5_EMPTY_BOTTOM_NAV=1')

    fireEvent.click(cartBtn)
    await waitFor(() => expect(locText()).toBe('/cart'))
    emit('R1_H5_EMPTY_ACTIONS=1')
  })

  it('R1-3 weapp 批量下单走 Taro.redirectTo 到支付页并清理购物车/快照', async () => {
    stubCheckoutApi({ batchOrder: { orders: [{ order_id: 'o-3834', requires_assessment: false }] } })
    seedCart()
    seedSnapshot()
    const redirect = vi.spyOn(Taro, 'redirectTo')
    window.history.replaceState({}, '', '/weapp-checkout')
    const { default: Page } = await import('../../src/pages-weapp/Checkout')
    render(<Page />)
    await waitForCheckoutReady()
    clickButtonMatching(/确认支付/)
    await waitFor(() => expect(redirect).toHaveBeenCalled())
    expect(redirect.mock.calls[0][0].url).toBe('/pages-weapp/payment/index?type=rent&id=o-3834')

    const cart = JSON.parse(window.localStorage.getItem(cartKey) || '{"items":[]}')
    expect(cart.items).toHaveLength(0)
    expect(window.localStorage.getItem('cart_checkout')).toBeNull()
    emit('R1_WEAPP_BATCH_REDIRECT=1')
  })

  it('R1-4 weapp 空态具备去购物车/去首页行动按钮与底部导航', async () => {
    installFetchMock()
    window.localStorage.removeItem(cartKey)
    window.localStorage.removeItem('cart_checkout')
    const redirect = vi.spyOn(Taro, 'redirectTo')
    const switchTab = vi.spyOn(Taro, 'switchTab')
    window.history.replaceState({}, '', '/weapp-checkout')
    const { default: Page } = await import('../../src/pages-weapp/Checkout')
    const { container } = render(<Page />)
    await waitFor(() => {
      const el = container.querySelector('[data-testid="checkout-batch-empty"]')
      expect(el).toBeTruthy()
    })
    expect(container.textContent || '').toContain('购物车为空')

    const cartBtn = container.querySelector('[data-testid="weapp-checkout-empty-cart"]')
    const homeBtn = container.querySelector('[data-testid="weapp-checkout-empty-home"]')
    expect(cartBtn).toBeTruthy()
    expect(homeBtn).toBeTruthy()
    fireEvent.click(cartBtn)
    await waitFor(() => expect(redirect).toHaveBeenCalledWith({ url: '/pages-weapp/cart/index' }))
    fireEvent.click(homeBtn)
    await waitFor(() => expect(switchTab).toHaveBeenCalledWith({ url: '/pages-weapp/home/index' }))
    emit('R1_WEAPP_EMPTY_ACTIONS=1')

    expect(container.querySelector('#bottom-nav')).toBeTruthy()
    emit('R1_WEAPP_EMPTY_BOTTOM_NAV=1')
  })

  it('R1-5 负例：旧 push 夹具从 /payment 返回落 /checkout', async () => {
    render(
      <MemoryRouter initialEntries={['/cart', '/checkout']}>
        <Routes>
          <Route path="/cart" element={<LocationProbe />} />
          <Route path="/checkout" element={<LegacyCheckoutProbe />} />
          <Route path="/payment" element={<LegacyPaymentProbe />} />
        </Routes>
      </MemoryRouter>,
    )
    fireEvent.click(document.querySelector('[data-testid="legacy-to-payment"]'))
    await waitFor(() => expect(locText()).toBe('/payment'))
    fireEvent.click(document.querySelector('[data-testid="legacy-back"]'))
    await waitFor(() => expect(locText()).toBe('/checkout'))
    emit('R1_LEGACY_PUSH_BACK_TO_CHECKOUT=1')
  })
})
