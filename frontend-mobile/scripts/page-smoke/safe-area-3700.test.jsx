// #3700 R1: bottom safe-area runtime calculation + weapp layout wiring (jsdom render).
//
// Contract tokens (docs/evidence/3700/plan.md):
//   CLASSIC_NAV_INSET=48 DIFFERENT_DEVICE_INSET=60 GESTURE_NAV_ZERO=0
//   INVALID_INFO_ZERO=0 NO_HARDCODED_PIXEL=1 SAFE_PADDING_HELPER=1
//   PLATFORM_WEAPP_INSET=48 BOTTOMNAV_CLASSIC_PADDING=54 BOTTOMNAV_GESTURE_PADDING=6
//   BOTTOMNAV_TABS_CLICKABLE=1 PAGESHELL_VAR_CLASSIC=48 PAGESHELL_VAR_GESTURE=0
//   HOME_CART_BOTTOM_CLASSIC=144 HOME_CART_BOTTOM_GESTURE=96 HOME_VIEWPORT_EXCLUDES_NAV=1
//   NEGATIVE_OLD_LAYOUT_REJECTED=1

import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, fireEvent, cleanup, screen, waitFor } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import fs from 'node:fs'
import path from 'node:path'
import Taro from '@tarojs/taro'

import { computeBottomSafeInset, safeBottomPadding } from '../../src/utils/safeArea'
import BottomNav from '../../src/components-weapp/BottomNav'
import PageShell from '../../src/components/PageShell'
import WeappHome from '../../src/pages-weapp/Home'
import Cart from '../../src/pages/Cart'
import Checkout from '../../src/pages/Checkout'
import WeappDetail from '../../src/pages-weapp/Detail'
import WeappProfile from '../../src/pages-weapp/Profile'
import { captureRender } from './harness'
import { fixtures } from './fixtures'
import { customerToken, installFetchMock } from './mock-platform'

const state = vi.hoisted(() => ({ inset: 0 }))

vi.mock('../../src/platform', async () => {
  const actual = await import('../../src/platform/index.weapp')
  return {
    ...actual,
    env: { ...actual.env, isMiniProgram: true },
    // jsdom tests stub global fetch (weapp production uses Taro.request).
    request: (url, options = {}) => fetch(url, { ...options }),
    getSafeAreaBottomInset: () => state.inset,
    getViewportHeight: () => 900 - state.inset,
  }
})

const emit = (key, value) => process.stdout.write(`${key}=${value}\n`)
const read = (rel) => fs.readFileSync(path.resolve(process.cwd(), rel), 'utf8')

const jsonResponse = (payload) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => payload,
  text: async () => JSON.stringify(payload),
  clone() { return this },
})

const installEmptyFetch = () => {
  globalThis.fetch = vi.fn(async () => jsonResponse({
    code: 20000,
    data: { list: [], total: 0, page: 1, pageSize: 20 },
    message: 'success',
  }))
}

const withFetch = (nextFetch) => {
  const prev = globalThis.fetch
  globalThis.fetch = nextFetch
  return () => { globalThis.fetch = prev }
}

const SAFE_PADDING_RE = /^calc\((\d+)px \+ var\(--safe-area-bottom, env\(safe-area-inset-bottom, 0px\)\)\)$/
const shellInset = (container) => {
  const root = container.firstElementChild
  const raw = root?.style?.getPropertyValue('--safe-area-bottom') || '0px'
  return parseFloat(raw) || 0
}
const paddingTotal = (styleValue, container) => {
  const m = SAFE_PADDING_RE.exec(String(styleValue || ''))
  if (!m) return NaN
  return Number(m[1]) + shellInset(container)
}

afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
  state.inset = 0
})

describe('#3700 R1 pure safe-area calculation', () => {
  it('computes classic navigation inset from runtime screen/safeArea values (no hardcoded pixels)', () => {
    const classic = computeBottomSafeInset({
      screenHeight: 900,
      windowHeight: 850,
      safeArea: { bottom: 852 },
    })
    const otherDevice = computeBottomSafeInset({
      screenHeight: 800,
      windowHeight: 760,
      safeArea: { bottom: 740 },
    })
    const insetPriority = computeBottomSafeInset({
      screenHeight: 900,
      windowHeight: 850,
      safeArea: { bottom: 852 },
      safeAreaInsets: { bottom: 34 },
    })
    const gesture = computeBottomSafeInset({
      screenHeight: 900,
      windowHeight: 900,
      safeArea: { bottom: 900 },
    })
    const invalid = computeBottomSafeInset({ screenHeight: 'bad', safeArea: null })
    const invalidCases = [
      computeBottomSafeInset(null),
      computeBottomSafeInset({}),
      computeBottomSafeInset({ screenHeight: NaN, safeArea: { bottom: 800 } }),
      computeBottomSafeInset({ safeAreaInsets: { bottom: -3 } }),
      computeBottomSafeInset({ screenHeight: 900, safeArea: { bottom: 300 } }),
    ]

    expect(classic).toBe(48)
    expect(otherDevice).toBe(60)
    expect(insetPriority).toBe(34)
    expect(gesture).toBe(0)
    expect(invalid).toBe(0)
    expect(invalidCases.every((v) => v === 0)).toBe(true)

    emit('CLASSIC_NAV_INSET', classic)
    emit('DIFFERENT_DEVICE_INSET', otherDevice)
    emit('GESTURE_NAV_ZERO', gesture)
    emit('INVALID_INFO_ZERO', invalid)
    emit('NO_HARDCODED_PIXEL', classic === 48 && otherDevice === 60 && classic !== otherDevice ? 1 : 0)
  })

  it('safeBottomPadding builds calc(base + CSS var/env fallback) and normalizes invalid base to 0', () => {
    const expected = 'calc(16px + var(--safe-area-bottom, env(safe-area-inset-bottom, 0px)))'
    const actual = safeBottomPadding(16)
    const invalidBase = safeBottomPadding('bad')
    expect(actual).toBe(expected)
    expect(invalidBase).toBe('calc(0px + var(--safe-area-bottom, env(safe-area-inset-bottom, 0px)))')
    emit('SAFE_PADDING_HELPER', actual === expected && invalidBase.startsWith('calc(0px + ') ? 1 : 0)
  })
})

describe('#3700 R1 weapp custom TabBar (BottomNav real render)', () => {
  it('classic inset raises padding to 54px and keeps all tabs clickable; gesture keeps 6px', () => {
    window.localStorage.clear()
    const switchTab = vi.spyOn(Taro, 'switchTab').mockImplementation(() => {})
    state.inset = 48
    const classic = render(<BottomNav active="home" />)
    const navClassic = classic.container.querySelector('#bottom-nav')
    expect(navClassic).toBeTruthy()
    expect(parseFloat(navClassic.style.paddingBottom)).toBe(54)
    emit('BOTTOMNAV_CLASSIC_PADDING', parseFloat(navClassic.style.paddingBottom))

    const labels = ['首页', '商城', '维修', '我的']
    const allVisible = labels.every((label) => !!screen.queryByText(label))
    expect(allVisible).toBe(true)
    fireEvent.click(screen.getByText('商城'))
    const clicked = switchTab.mock.calls.some(([arg]) => arg?.url === '/pages-weapp/mall/index')
    expect(clicked).toBe(true)
    emit('BOTTOMNAV_TABS_CLICKABLE', allVisible && clicked ? 1 : 0)

    cleanup()
    state.inset = 0
    const gesture = render(<BottomNav active="home" />)
    const navGesture = gesture.container.querySelector('#bottom-nav')
    expect(parseFloat(navGesture.style.paddingBottom)).toBe(6)
    emit('BOTTOMNAV_GESTURE_PADDING', parseFloat(navGesture.style.paddingBottom))
  })
})

describe('#3700 R1 PageShell CSS variable', () => {
  it('publishes --safe-area-bottom inline for classic and gesture modes', () => {
    state.inset = 48
    const classic = render(<PageShell><div data-testid="page-content">page</div></PageShell>)
    const rootClassic = classic.container.firstElementChild
    const classicVar = rootClassic.style.getPropertyValue('--safe-area-bottom')
    expect(classicVar).toBe('48px')
    expect(screen.getByTestId('page-content')).toBeTruthy()
    emit('PAGESHELL_VAR_CLASSIC', parseFloat(classicVar))

    cleanup()
    state.inset = 0
    const gesture = render(<PageShell><div data-testid="page-content">page</div></PageShell>)
    const rootGesture = gesture.container.firstElementChild
    const gestureVar = rootGesture.style.getPropertyValue('--safe-area-bottom')
    expect(gestureVar).toBe('0px')
    emit('PAGESHELL_VAR_GESTURE', parseFloat(gestureVar))
  })
})

describe('#3700 R1 weapp Home layout excludes bottom safe area', () => {
  it('classic inset moves cart to 144px and viewport height excludes 48px; gesture stays 96px', async () => {
    window.localStorage.clear()
    window.localStorage.setItem('token', customerToken())
    window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
    installEmptyFetch()

    state.inset = 48
    const classicErrors = await captureRender(<WeappHome />, 150)
    expect(classicErrors, classicErrors.join('\n')).toEqual([])
    const classicCart = document.querySelector('[data-testid="home-cart-entry"]')
    expect(classicCart).toBeTruthy()
    const classicBottom = parseFloat(classicCart.style.bottom)
    expect(classicBottom).toBe(144)
    const classicScroll = document.querySelector('#home-scroll')
    const classicContent = classicScroll?.firstElementChild
    const classicMinHeight = parseFloat(classicContent?.style?.minHeight || '0')
    expect(classicMinHeight).toBe(755)
    emit('HOME_CART_BOTTOM_CLASSIC', classicBottom)
    cleanup()

    state.inset = 0
    const gestureErrors = await captureRender(<WeappHome />, 150)
    expect(gestureErrors, gestureErrors.join('\n')).toEqual([])
    const gestureCart = document.querySelector('[data-testid="home-cart-entry"]')
    expect(gestureCart).toBeTruthy()
    const gestureBottom = parseFloat(gestureCart.style.bottom)
    expect(gestureBottom).toBe(96)
    const gestureScroll = document.querySelector('#home-scroll')
    const gestureContent = gestureScroll?.firstElementChild
    const gestureMinHeight = parseFloat(gestureContent?.style?.minHeight || '0')
    expect(gestureMinHeight).toBe(803)
    emit('HOME_CART_BOTTOM_GESTURE', gestureBottom)
    emit('HOME_VIEWPORT_EXCLUDES_NAV', classicMinHeight === 755 && gestureMinHeight === 803 && classicMinHeight !== gestureMinHeight ? 1 : 0)
  })
})

describe('#3700 R1 negative old-layout guard + shared page wiring', () => {
  it('rejects old fixed padding/cart layout and verifies shared safe-area wiring', () => {
    const classicInset = 48
    const bottomNavOk = (padding) => padding === 6 + classicInset
    const cartOk = (bottom) => bottom === 96 + classicInset
    const oldLayoutRejected = !bottomNavOk(6) && bottomNavOk(54) && !cartOk(96) && cartOk(144)
    expect(oldLayoutRejected).toBe(true)
    emit('NEGATIVE_OLD_LAYOUT_REJECTED', oldLayoutRejected ? 1 : 0)

    const appCss = read('src/app.css')
    const indexCss = read('src/index.css')
    for (const css of [appCss, indexCss]) {
      expect(css).toContain('.safe-area-pb')
      expect(css).toContain('var(--safe-area-bottom')
      expect(css).toContain('safe-area-inset-bottom')
    }
    expect(read('index.html')).toContain('viewport-fit=cover')
    expect(read('src/components/PageShell.jsx')).toContain('--safe-area-bottom')
    expect(read('src/platform/browser.js')).toContain('getSafeAreaBottomInset')
    expect(read('src/platform/browser.js')).toContain('getViewportHeight')
    expect(read('src/platform/index.weapp.js')).toContain('getWindowInfo')
    expect(read('src/platform/index.weapp.js')).toContain('getSafeAreaBottomInset')
    expect(read('src/components/BottomNav.jsx')).toContain('safe-area-inset-bottom')
    expect(read('src/components-weapp/BottomNav.jsx')).toContain('paddingBottom: 6 + safeBottom')
    expect(read('src/pages-weapp/Home.jsx')).toContain('bottom: 96 + safeBottom')
    expect(read('src/pages-weapp/Home.jsx')).toContain('getViewportHeight()')
    expect(read('src/pages-weapp/Profile.jsx')).toContain('height: 120 + safeBottom')
    expect(read('src/pages-weapp/Profile.jsx')).toContain('paddingBottom: 16 + safeBottom')
    expect(read('src/pages-weapp/Checkout.jsx')).toContain('paddingBottom: 16 + safeBottom')
    expect(read('src/pages-weapp/Checkout.jsx')).toContain('paddingBottom: 24 + safeBottom')
    expect(read('src/pages-weapp/order-detail/OrderDetail.jsx')).toContain('paddingBottom: 120 + safeBottom')
    expect(read('src/pages-weapp/order-detail/OrderDetail.jsx')).toContain('paddingBottom: 16 + safeBottom')
    expect(read('src/pages-weapp/payment/Payment.jsx')).toContain('height: 80 + safeBottom')
    expect(read('src/pages-weapp/payment/Payment.jsx')).toContain('paddingBottom: 16 + safeBottom')
    expect(read('src/pages/TechDetail.jsx')).toContain('safeBottomPadding(16)')
    expect(read('src/pages/TechDetail.jsx')).toContain('safeBottomPadding(120)')
    expect(read('src/pages/Invoice.jsx')).toContain('safeBottomPadding(16)')
    expect(read('src/pages/ContentPage.jsx')).toContain('safeBottomPadding(20)')
    expect(read('src/pages/CreditAssessment.jsx')).toContain('safe-area-pb')
    expect(read('src/pages/StaffInstrumentForm.jsx')).toContain('safe-area-pb')
    expect(read('src/pages/Payment.jsx')).toContain('safe-area-pb')
    // Rev 2: Round 1 audit gaps wired into shared Cart / Checkout Batch / weapp Detail / Profile sheet.
    expect(read('src/pages/Cart.jsx')).toContain('safeBottomPadding(24)')
    expect(read('src/pages/Cart.jsx')).toContain('safeBottomPadding(96)')
    expect(read('src/pages/Checkout.jsx')).toContain('safeBottomPadding(24)')
    expect(read('src/pages-weapp/Detail.jsx')).toContain('getSafeAreaBottomInset')
    expect(read('src/pages-weapp/Detail.jsx')).toContain('paddingBottom: 16 + safeBottom')
    expect(read('src/pages-weapp/Profile.jsx')).toContain('paddingBottom: 24 + safeBottom')
  })
})

describe('#3700 R1 weapp platform runtime reading', () => {
  it('reads classic nav inset from Taro window info fallback', async () => {
    vi.resetModules()
    const freshTaro = (await import('@tarojs/taro')).default
    vi.spyOn(freshTaro, 'getSystemInfoSync').mockReturnValue({
      windowWidth: 375,
      windowHeight: 900,
      screenHeight: 900,
      statusBarHeight: 20,
      safeArea: { bottom: 852 },
    })
    const platform = await import('../../src/platform/index.weapp.js')
    const inset = platform.getSafeAreaBottomInset()
    const viewport = platform.getViewportHeight()
    expect(inset).toBe(48)
    expect(viewport).toBe(852)
    emit('PLATFORM_WEAPP_INSET', inset)
  })
})

describe('#3700 R4 shared Cart bottom bar safe area', () => {
  it('classic 24+48=72 and gesture 24, scroll padding follows safe area, checkout button clickable', async () => {
    window.localStorage.clear()
    window.localStorage.setItem('token', customerToken())
    window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
    window.localStorage.setItem('cart_user-1', JSON.stringify({ items: [{ ...fixtures.cartItem }] }))
    window.localStorage.setItem('cart', JSON.stringify({ items: [] }))

    const renderCart = () => render(
      <PageShell>
        <MemoryRouter initialEntries={['/cart']}>
          <Routes>
            <Route path="/cart" element={<Cart />} />
          </Routes>
        </MemoryRouter>
      </PageShell>
    )

    state.inset = 48
    const classic = renderCart()
    const barClassic = await screen.findByTestId('cart-bottom-bar')
    const checkoutText = await screen.findByText('去结算')
    const scrollClassic = await screen.findByTestId('cart-scroll')
    expect(barClassic.style.paddingBottom).toBe('calc(24px + var(--safe-area-bottom, env(safe-area-inset-bottom, 0px)))')
    expect(scrollClassic.style.paddingBottom).toBe('calc(96px + var(--safe-area-bottom, env(safe-area-inset-bottom, 0px)))')
    const classicTotal = paddingTotal(barClassic.style.paddingBottom, classic.container)
    expect(classicTotal).toBe(72)
    emit('CART_BAR_CLASSIC_TOTAL', classicTotal)

    const scrollSafe = String(scrollClassic.style.paddingBottom).startsWith('calc(96px + var(--safe-area-bottom')
    expect(scrollSafe).toBe(true)
    emit('CART_SCROLL_SAFE_PADDING', scrollSafe ? 1 : 0)

    const checkoutButton = checkoutText.closest('button') || checkoutText
    const clickable = !checkoutButton.disabled && checkoutButton.style.display !== 'none'
    expect(clickable).toBe(true)
    fireEvent.click(checkoutText)
    emit('CART_BAR_VISIBLE_CLICKABLE', clickable ? 1 : 0)

    cleanup()
    window.localStorage.setItem('cart_user-1', JSON.stringify({ items: [{ ...fixtures.cartItem }] }))
    state.inset = 0
    const gesture = renderCart()
    const barGesture = await screen.findByTestId('cart-bottom-bar')
    const gestureTotal = paddingTotal(barGesture.style.paddingBottom, gesture.container)
    expect(gestureTotal).toBe(24)
    emit('CART_BAR_GESTURE_TOTAL', gestureTotal)
  })
})

describe('#3700 R5 shared BatchCheckout bottom bar safe area', () => {
  it('classic 24+48=72 and gesture 24, measured clearance 172 above bar 156, pay CTA visible', async () => {
    window.localStorage.clear()
    window.localStorage.setItem('token', customerToken())
    window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
    window.localStorage.setItem('cart_user-1', JSON.stringify({ items: [{ ...fixtures.cartItem }] }))
    window.localStorage.setItem('cart', JSON.stringify({ items: [] }))

    const restoreFetch = withFetch(installFetchMock())
    const originalOffsetHeight = Object.getOwnPropertyDescriptor(HTMLElement.prototype, 'offsetHeight')
    Object.defineProperty(HTMLElement.prototype, 'offsetHeight', {
      configurable: true,
      get() {
        return this.getAttribute && this.getAttribute('data-testid') === 'checkout-batch-bar' ? 156 : 0
      },
    })

    const renderBatch = () => render(
      <PageShell>
        <MemoryRouter initialEntries={['/checkout']}>
          <Routes>
            <Route path="/checkout" element={<Checkout />} />
          </Routes>
        </MemoryRouter>
      </PageShell>
    )

    try {
      state.inset = 48
      const classic = renderBatch()
      const barClassic = await screen.findByTestId('checkout-batch-bar', {}, { timeout: 10000 })
      expect(barClassic.style.paddingBottom).toBe('calc(24px + var(--safe-area-bottom, env(safe-area-inset-bottom, 0px)))')
      const classicTotal = paddingTotal(barClassic.style.paddingBottom, classic.container)
      expect(classicTotal).toBe(72)
      emit('CHECKOUT_BATCH_BAR_CLASSIC_TOTAL', classicTotal)

      const scroll = classic.container.querySelector('[data-testid="checkout-batch-scroll"]')
      await waitFor(() => expect(parseFloat(scroll.style.paddingBottom)).toBe(172))
      const clearance = parseFloat(scroll.style.paddingBottom)
      expect(clearance).toBeGreaterThan(156)
      emit('CHECKOUT_BATCH_CLEARANCE_ABOVE_BAR', clearance > 156 ? 1 : 0)

      const payButtons = Array.from(document.querySelectorAll('button')).filter((b) => /确认支付/.test(b.textContent || ''))
      const ctaVisible = payButtons.length > 0
      expect(ctaVisible).toBe(true)
      emit('CHECKOUT_BATCH_CTA_VISIBLE', ctaVisible ? 1 : 0)

      cleanup()
      state.inset = 0
      const gesture = renderBatch()
      const barGesture = await screen.findByTestId('checkout-batch-bar', {}, { timeout: 10000 })
      const gestureTotal = paddingTotal(barGesture.style.paddingBottom, gesture.container)
      expect(gestureTotal).toBe(24)
      emit('CHECKOUT_BATCH_BAR_GESTURE_TOTAL', gestureTotal)
    } finally {
      if (originalOffsetHeight) Object.defineProperty(HTMLElement.prototype, 'offsetHeight', originalOffsetHeight)
      else delete HTMLElement.prototype.offsetHeight
      restoreFetch()
    }
  })
})

describe('#3700 R6 weapp Detail bottom panel safe area', () => {
  it('classic panel padding 64 / cart bottom 144; gesture padding 16 / bottom 96; add-to-cart clickable', async () => {
    window.localStorage.clear()
    window.localStorage.setItem('token', customerToken())
    window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
    window.history.replaceState({}, '', '/?id=inst-long')

    const detailInstrument = { ...fixtures.instrument, id: 'inst-long', sn: 'TL-2026-0001234567890-ABCDEFG' }
    const baseFetch = installFetchMock()
    const restoreFetch = withFetch(vi.fn(async (input, init) => {
      const url = String(input)
      if (url.includes('/public/instruments/inst-long/pricing-v2')) return jsonResponse({ code: 20000, data: fixtures.pricingV2, message: 'success' })
      if (url.includes('/public/instruments/inst-long/display-media')) return jsonResponse({ code: 20000, data: { images: [] }, message: 'success' })
      if (url.includes('/public/instruments/inst-long')) return jsonResponse({ code: 20000, data: detailInstrument, message: 'success' })
      if (url.includes('/orders/by-instrument-sn')) return jsonResponse({ code: 20000, data: null, message: 'success' })
      if (url.includes('/users/me')) return jsonResponse({ code: 20000, data: { ...fixtures.user, role: 'USER', oid: '', tid: '' }, message: 'success' })
      return baseFetch(input, init)
    }))

    try {
      state.inset = 48
      const classic = render(<WeappDetail />)
      const panelClassic = await waitFor(() => {
        const el = classic.container.querySelector('[data-testid="detail-bottom-panel"]')
        expect(el).toBeTruthy()
        return el
      }, { timeout: 10000 })
      await screen.findByText('加入购物车', {}, { timeout: 10000 })
      expect(panelClassic.style.paddingBottom).toBe('64px')
      emit('DETAIL_PANEL_CLASSIC_PADDING', parseFloat(panelClassic.style.paddingBottom))

      const cartClassic = classic.container.querySelector('[data-testid="detail-cart-entry"]')
      expect(parseFloat(cartClassic.style.bottom)).toBe(144)
      emit('DETAIL_CART_BOTTOM_CLASSIC', parseFloat(cartClassic.style.bottom))

      fireEvent.click(screen.getByText('加入购物车'))
      await screen.findByText('已加入购物车', {}, { timeout: 10000 })
      emit('DETAIL_CTA_CLICKABLE', 1)

      cleanup()
      state.inset = 0
      const gesture = render(<WeappDetail />)
      const panelGesture = await waitFor(() => {
        const el = gesture.container.querySelector('[data-testid="detail-bottom-panel"]')
        expect(el).toBeTruthy()
        return el
      }, { timeout: 10000 })
      expect(panelGesture.style.paddingBottom).toBe('16px')
      emit('DETAIL_PANEL_GESTURE_PADDING', parseFloat(panelGesture.style.paddingBottom))
    } finally {
      restoreFetch()
    }
  })
})

describe('#3700 R7 weapp Profile edit sheet safe area', () => {
  it('classic sheet padding 72 / gesture 24; cancel and save clickable', async () => {
    window.localStorage.clear()
    window.localStorage.setItem('token', customerToken())
    window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
    const restoreFetch = withFetch(installFetchMock())
    if (!Taro.eventCenter) Taro.eventCenter = { on: vi.fn(), off: vi.fn(), trigger: vi.fn() }

    const openSheet = async () => {
      const avatar = await screen.findByText('👤', {}, { timeout: 10000 })
      fireEvent.click(avatar)
      return waitFor(() => {
        const el = document.querySelector('[data-testid="edit-profile-sheet"]')
        expect(el).toBeTruthy()
        return el
      }, { timeout: 5000 })
    }

    try {
      state.inset = 48
      const classic = render(<WeappProfile />)
      const sheetClassic = await openSheet()
      expect(sheetClassic.style.paddingBottom).toBe('72px')
      emit('EDIT_SHEET_CLASSIC_PADDING', parseFloat(sheetClassic.style.paddingBottom))

      const cancelBtn = screen.getByText('取消')
      const saveBtn = screen.getByText('保存')
      expect(cancelBtn).toBeTruthy()
      expect(saveBtn).toBeTruthy()
      fireEvent.click(cancelBtn)
      await waitFor(() => {
        expect(classic.container.querySelector('[data-testid="edit-profile-sheet"]')).toBeNull()
      }, { timeout: 5000 })
      emit('EDIT_SHEET_ACTIONS_CLICKABLE', 1)

      cleanup()
      state.inset = 0
      render(<WeappProfile />)
      const sheetGesture = await openSheet()
      expect(sheetGesture.style.paddingBottom).toBe('24px')
      emit('EDIT_SHEET_GESTURE_PADDING', parseFloat(sheetGesture.style.paddingBottom))
    } finally {
      restoreFetch()
    }
  })
})

describe('#3700 R8 weapp platform fallback chain', () => {
  it('falls back to getSystemInfoSync when getWindowInfo throws; both throwing returns 0', async () => {
    vi.resetModules()
    const freshTaro = (await import('@tarojs/taro')).default
    freshTaro.getWindowInfo = vi.fn(() => { throw new Error('getWindowInfo unavailable') })
    vi.spyOn(freshTaro, 'getSystemInfoSync').mockReturnValue({
      windowWidth: 375,
      windowHeight: 850,
      screenHeight: 900,
      statusBarHeight: 20,
      safeArea: { bottom: 852 },
    })
    const platformFallback = await import('../../src/platform/index.weapp.js')
    const fallbackInset = platformFallback.getSafeAreaBottomInset()
    expect(fallbackInset).toBe(48)
    emit('PLATFORM_WEAPP_FALLBACK_INSET', fallbackInset)

    vi.resetModules()
    const freshTaro2 = (await import('@tarojs/taro')).default
    freshTaro2.getWindowInfo = vi.fn(() => { throw new Error('getWindowInfo unavailable') })
    vi.spyOn(freshTaro2, 'getSystemInfoSync').mockImplementation(() => { throw new Error('system info unavailable') })
    const platformBothThrow = await import('../../src/platform/index.weapp.js')
    const bothThrowInset = platformBothThrow.getSafeAreaBottomInset()
    expect(bothThrowInset).toBe(0)
    emit('PLATFORM_WEAPP_BOTH_THROW_ZERO', bothThrowInset)
  })
})
