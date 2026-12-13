// #3373 R1/R2/R3-weapp：H5「内部滚动容器」显式可滚动契约（jsdom 真实渲染）。
//
// 断言的用户契约（Accepted Plan #3373 F1/F2/F3/F8 + Decision Lock D1/D2/D7）：
//   1. 购物车（顾客态）与「我的」的滚动容器自身必须显式 `flex: '1 1 0%'` +
//      `minHeight: 0` + `overflowY: 'auto'`，缺一即不可滚（H5 生产链路
//      `@tarojs/components` 被 alias 到 `src/taro-shim.js`，`ScrollView` 即 `div`，
//      `scrollY` / `showScrollbar` 不生效）；
//   2. 容器内按 DOM 顺序最后一个交互元素必须是该容器后代且可操作
//      （Cart：天数步进可用；Profile：「关于」可跳 `/about`）；
//   3. 常驻底栏（Cart 合计/去结算、Profile BottomNav）必须在容器之外；
//   4. 两条合成等价容器负例（缺 `overflowY` / 缺 `minHeight`）必须被同一守卫判假，
//      证明断言可证伪而不是恒真；
//   5. 共享 `pages/Cart` 的 weapp 薄壳仍可渲染（结构未变的 neutral 证据）。
//
// jsdom 不做布局：本文件证明的是**可滚动所需的显式契约**与交互行为，像素观感由
// 验收阶段人力清单承接（Decision Lock D8）。证据 token 走 process.stdout
// （`scripts/page-smoke/setup.js` 已把 console.log 打桩）。

import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest'
import { render, fireEvent, cleanup, waitFor, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation } from 'react-router-dom'
import Cart from '../../src/pages/Cart'
import Profile from '../../src/pages/Profile'
import WeappCart from '../../src/pages-weapp/cart'
import { fixtures } from './fixtures'
import { customerToken } from './mock-platform'

const emit = (key, value = 1) => process.stdout.write(`${key}=${value}\n`)

// 顾客域（#2962/#2964）：购物车与顾客「我的」必须显式声明顾客身份。
const useCustomerToken = () => {
  window.localStorage.setItem('token', customerToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const seedCart = (items) => window.localStorage.setItem('cart_user-1', JSON.stringify({ items }))
const emptyGuestCart = () => window.localStorage.setItem('cart', JSON.stringify({ items: [] }))

const cartItem = (instrumentId) => ({
  ...fixtures.cartItem,
  instrument_id: instrumentId,
  name: `冒烟测试乐器-${instrumentId}`,
  sn: `SN-${instrumentId}`,
})

// 与生产同形的「可滚动」唯一判定：三项显式契约缺一不可（D1）。
const normalizeFlex = (value) => String(value || '').trim().replace(/\s+/g, ' ')
const computedOverflowY = (el) => {
  if (el.style && el.style.overflowY) return el.style.overflowY
  if (typeof window !== 'undefined' && typeof window.getComputedStyle === 'function') {
    return window.getComputedStyle(el).overflowY
  }
  return ''
}
const isScrollableContainer = (el) => {
  if (!el) return false
  const st = el.style || {}
  const flexOk = st.flexBasis === '0%' || normalizeFlex(st.flex) === '1 1 0%'
  const minHeightOk = parseFloat(st.minHeight) === 0
  return Boolean(flexOk && minHeightOk && computedOverflowY(el) === 'auto')
}

// 交互元素并集：Cart 的行内控件是 Taro `Text`/`View` + onClick（无 ARIA 角色），
// 因此必须把本页真实存在的 testid 钩子并入并集（Plan §B4）。
const INTERACTIVE_UNION = [
  'button', 'input', 'textarea', 'select', 'a', '[role="button"]',
  '[data-testid="cart-select-hit"]',
  '[data-testid="cart-item-cover"]',
  '[data-testid="cart-item-title"]',
  '[data-testid="cart-item-price"]',
  '[data-testid="cart-days-minus"]',
  '[data-testid="cart-days-plus"]',
  '[data-testid="cart-item-remove"]',
].join(',')

const Probe = () => {
  const location = useLocation()
  return <div data-testid="probe-route">{`${location.pathname}${location.search}`}</div>
}

const renderCart = () => render(
  <MemoryRouter initialEntries={['/cart']}>
    <Routes>
      <Route path="/cart" element={<Cart />} />
      <Route path="/" element={<Probe />} />
    </Routes>
  </MemoryRouter>
)

const renderProfile = () => render(
  <MemoryRouter initialEntries={['/profile']}>
    <Routes>
      <Route path="/profile" element={<Profile />} />
      <Route path="/about" element={<Probe />} />
    </Routes>
  </MemoryRouter>
)

const renderWeappCart = () => render(
  <MemoryRouter initialEntries={['/cart']}>
    <Routes>
      <Route path="/cart" element={<WeappCart />} />
    </Routes>
  </MemoryRouter>
)

// 文本完全等于 label 的最深节点（抽屉行 / 底栏文案都没有专属 testid）。
const deepestByText = (root, label) => {
  const nodes = Array.from(root.querySelectorAll('*')).filter(el => el.textContent.trim() === label)
  expect(nodes.length).toBeGreaterThan(0)
  return nodes[nodes.length - 1]
}

// 常驻底栏识别：BottomNav 根节点是唯一 `justify-around` 的 flex 行（#2083）。
const bottomNavOf = (root) => root.querySelector('.justify-around')

const jsonResponse = (data) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => ({ code: 20000, data }),
  text: async () => '',
  clone() { return this },
})

let originalFetch
const installProfileFetch = () => {
  originalFetch = globalThis.fetch
  globalThis.fetch = vi.fn(async (input) => {
    const url = String(input)
    if (url.includes('/site-members/me')) return jsonResponse(fixtures.siteMember)
    if (url.includes('/users/me')) return jsonResponse(fixtures.user)
    if (url.includes('/notifications/unread-count')) return jsonResponse({ count: 0 })
    if (url.includes('/user/orders/counts')) return jsonResponse(fixtures.counts)
    if (url.includes('/user/invitations/pending')) return jsonResponse({ list: [] })
    if (url.includes('/user/pending-orders')) return jsonResponse({ list: [] })
    if (url.includes('/repair-services')) return jsonResponse({ list: [], total: 0 })
    return jsonResponse({ list: [] })
  })
}

describe('H5 内部滚动容器显式可滚动契约 (#3373 R1 购物车)', () => {
  beforeEach(() => {
    useCustomerToken()
    emptyGuestCart()
  })
  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
  })

  it('R1-1 容器三件套 + 根层仍裁剪 + 容器内最后交互元素可点 + 底栏在容器外', async () => {
    seedCart([cartItem('inst-a'), cartItem('inst-b'), cartItem('inst-c')])
    const { container } = renderCart()
    await screen.findByText('合计总额')

    const scroll = container.querySelector('[data-testid="cart-scroll"]')
    expect(scroll).toBeTruthy()
    emit('R1_SCROLL_PRESENT')

    expect(scroll.style.overflowY).toBe('auto')
    emit('R1_OVERFLOW_AUTO')
    expect(scroll.style.flexBasis).toBe('0%')
    emit('R1_FLEX_BASIS_0')
    expect(parseFloat(scroll.style.minHeight)).toBe(0)
    emit('R1_MIN_HEIGHT_0')
    expect(isScrollableContainer(scroll)).toBe(true)

    // 既有布局契约逐字保留：`pb-24` 留白 + 根层仍是「固定视口高 + overflow:hidden」。
    expect(scroll.className).toContain('pb-24')
    emit('R1_PADDING_KEPT')
    const root = container.querySelector('.h-screen')
    expect(root).toBeTruthy()
    expect(root.className).toContain('overflow-hidden')
    emit('R1_ROOT_BOUNDED')

    // 容器内按 DOM 顺序最后一个交互元素必须是该容器后代（视口外条目可被滚动到达）。
    const interactive = Array.from(scroll.querySelectorAll(INTERACTIVE_UNION))
    expect(interactive.length).toBeGreaterThan(0)
    const last = interactive[interactive.length - 1]
    expect(last.closest('[data-testid="cart-scroll"]')).toBe(scroll)
    emit('R1_LAST_ITEM_IN_SCROLL')

    // 可点：3 件各 30 天，点最后一个「+」后天数变 31 天。
    const plusButtons = Array.from(scroll.querySelectorAll('[data-testid="cart-days-plus"]'))
    expect(plusButtons.length).toBe(3)
    fireEvent.click(plusButtons[plusButtons.length - 1])
    await waitFor(() => {
      const days = Array.from(scroll.querySelectorAll('[data-testid="cart-days-value"]'))
      expect(days.some(node => node.textContent.trim() === '31天')).toBe(true)
    })
    emit('R1_LAST_ITEM_CLICKABLE')

    // 底栏必须在容器之外（不随内容滚动）。
    expect(screen.getByText('合计总额').closest('[data-testid="cart-scroll"]')).toBeNull()
    expect(screen.getByText('去结算').closest('[data-testid="cart-scroll"]')).toBeNull()
    emit('R1_BAR_OUTSIDE_SCROLL')

    // 可滚动性必须写在滚动容器上，而不是根层（根层仍裁剪）。
    expect(root.style.overflow).toBe('hidden')
    expect(root.style.overflowY).not.toBe('auto')
    emit('R1_NOT_ON_ROOT')
  })

  it('R1-2 负例：缺 overflowY / 缺 minHeight 的等价容器必须被同一守卫判假', () => {
    const { container } = render(
      <div>
        <div data-testid="scroll-control" style={{ flex: '1 1 0%', minHeight: 0, overflowY: 'auto' }} />
        <div data-testid="scroll-no-overflow" style={{ flex: '1 1 0%', minHeight: 0 }} />
        <div data-testid="scroll-no-minheight" style={{ flex: '1 1 0%', overflowY: 'auto' }} />
      </div>
    )
    // 先证明守卫对正确形态判真（否则负例恒假无意义）。
    expect(isScrollableContainer(container.querySelector('[data-testid="scroll-control"]'))).toBe(true)
    expect(isScrollableContainer(container.querySelector('[data-testid="scroll-no-overflow"]'))).toBe(false)
    emit('R1_NO_OVERFLOW_RED')
    expect(isScrollableContainer(container.querySelector('[data-testid="scroll-no-minheight"]'))).toBe(false)
    emit('R1_NO_MIN_HEIGHT_RED')
  })
})

describe('H5 内部滚动容器显式可滚动契约 (#3373 R2 我的)', () => {
  beforeEach(() => {
    useCustomerToken()
    // 版本号来自 app_config 缓存（构建期 env.version 在 jsdom 下为空）。
    window.localStorage.setItem('app_config', JSON.stringify({ version: '1.0.test3373' }))
    installProfileFetch()
  })
  afterEach(() => {
    cleanup()
    if (originalFetch) globalThis.fetch = originalFetch
    vi.restoreAllMocks()
  })

  it('R2-1 容器三件套 +「关于」/版本号在内且可点 + BottomNav 在容器外', async () => {
    const { container } = renderProfile()
    await screen.findByText('关于')

    const scroll = container.querySelector('[data-testid="profile-scroll"]')
    expect(scroll).toBeTruthy()
    emit('R2_SCROLL_PRESENT')

    expect(scroll.style.overflowY).toBe('auto')
    emit('R2_OVERFLOW_AUTO')
    expect(scroll.style.flexBasis).toBe('0%')
    emit('R2_FLEX_BASIS_0')
    expect(parseFloat(scroll.style.minHeight)).toBe(0)
    emit('R2_MIN_HEIGHT_0')
    expect(isScrollableContainer(scroll)).toBe(true)

    expect(scroll.className).toContain('pb-36')
    emit('R2_PADDING_KEPT')

    // 内容区下段（「关于」/版本号）必须在容器内 —— 否则仍不可达。
    const aboutRow = deepestByText(scroll, '关于')
    expect(aboutRow.closest('[data-testid="profile-scroll"]')).toBe(scroll)
    emit('R2_ABOUT_IN_SCROLL')

    const version = await screen.findByText('v1.0.test3373')
    expect(version.closest('[data-testid="profile-scroll"]')).toBe(scroll)
    emit('R2_VERSION_IN_SCROLL')

    // 常驻底栏必须在容器之外（在跳转前断言：跳转后 Profile 已卸载）。
    const bottomNav = bottomNavOf(container)
    expect(bottomNav).toBeTruthy()
    expect(bottomNav.closest('[data-testid="profile-scroll"]')).toBeNull()
    emit('R2_BOTTOMNAV_OUTSIDE')

    // 可点：点「关于」跳 /about。
    fireEvent.click(aboutRow)
    const probe = await waitFor(() => {
      const node = container.querySelector('[data-testid="probe-route"]')
      expect(node).toBeTruthy()
      return node
    })
    expect(probe.textContent).toBe('/about')
    emit('R2_ABOUT_CLICKABLE')
  })

  it('R2-2 负例：缺 overflowY / 缺 minHeight 的等价容器必须被同一守卫判假', () => {
    const { container } = render(
      <div>
        <div data-testid="scroll-control" style={{ flex: '1 1 0%', minHeight: 0, overflowY: 'auto' }} />
        <div data-testid="scroll-no-overflow" style={{ flex: '1 1 0%', minHeight: 0 }} />
        <div data-testid="scroll-no-minheight" style={{ flex: '1 1 0%', overflowY: 'auto' }} />
      </div>
    )
    expect(isScrollableContainer(container.querySelector('[data-testid="scroll-control"]'))).toBe(true)
    expect(isScrollableContainer(container.querySelector('[data-testid="scroll-no-overflow"]'))).toBe(false)
    emit('R2_NO_OVERFLOW_RED')
    expect(isScrollableContainer(container.querySelector('[data-testid="scroll-no-minheight"]'))).toBe(false)
    emit('R2_NO_MIN_HEIGHT_RED')
  })
})

describe('共享 Cart 的 weapp 薄壳中性证据 (#3373 R3-weapp)', () => {
  beforeEach(() => {
    useCustomerToken()
    emptyGuestCart()
  })
  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
  })

  it('R3-weapp pages-weapp/cart 薄壳经 PageShell 仍渲染共享 Cart', async () => {
    seedCart([cartItem('inst-a')])
    renderWeappCart()
    await screen.findByText('合计总额')
    emit('R3_WEAPP_SHELL_RENDERED')
  })
})
