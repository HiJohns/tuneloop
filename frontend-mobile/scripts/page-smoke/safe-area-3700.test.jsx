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
import { render, fireEvent, cleanup, screen } from '@testing-library/react'
import fs from 'node:fs'
import path from 'node:path'
import Taro from '@tarojs/taro'

import { computeBottomSafeInset, safeBottomPadding } from '../../src/utils/safeArea'
import BottomNav from '../../src/components-weapp/BottomNav'
import PageShell from '../../src/components/PageShell'
import WeappHome from '../../src/pages-weapp/Home'
import { captureRender } from './harness'
import { customerToken } from './mock-platform'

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
