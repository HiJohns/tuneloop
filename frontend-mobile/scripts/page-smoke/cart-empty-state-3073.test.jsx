// #3073 R1：购物车空态「购物车还是空的 / 去逛逛」显式居中契约（jsdom 真实渲染）。
//
// 断言的用户契约（Accepted Plan #3073 F1/F2/F4/F5/F7 + Decision Lock D1/D2/D3）：
//   1. 容器必须 `boxSizing: border-box`（weapp 无 Tailwind preflight → content-box 溢出 48px）；
//   2. 主文案必须是块级居中盒（`display:block` + `width:100%` + `textAlign:center`），
//      不得只依赖父容器 `items-center`（内联元素在 weapp 上按平台默认 text-align 贴左）；
//   3. 行动链接外层为满宽居中块，链接自身 `inline-block`，下划线仍只贴合文字；
//   4. `去逛逛` 点击仍走 `handleGoHome` → `/`（包一层容器不得丢事件）；
//   5. 非空购物车不得渲染空态；旧形态（只有 items-center）必须被同一守卫判假。
//
// jsdom 不做布局：本文件证明的是**显式对齐契约**与交互行为，不是像素位置；
// 产物存活由 scripts/verify-3073.sh r2 的 weapp 编译产物探针承担。
// 证据 token 走 process.stdout（page-smoke 的 setup 已 mock console.log）。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, fireEvent, cleanup, waitFor } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation } from 'react-router-dom'
import Cart from '../../src/pages/Cart'
import { fixtures } from './fixtures'
import { customerToken } from './mock-platform'

const emit = (token) => process.stdout.write(`${token}\n`)

// #2964 B10：购物车属顾客域（#2962 起员工身份只渲染阻断视图），本文件必须显式
// 声明顾客身份，不得沿用 setup.js 的默认员工 token。
const useToken = (token) => {
  window.localStorage.setItem('token', token)
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

// setup.js 的 beforeEach 会写入 cart_user-1 = 1 件；空车形态必须显式清空该键。
const emptyCart = () => window.localStorage.removeItem('cart_user-1')
const seedCart = (items) => window.localStorage.setItem('cart_user-1', JSON.stringify({ items }))

// 导航探针（沿用 cart-item-nav-2963 的 useLocation 手法）：回读 pathname+search。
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

const probe = (container) => container.querySelector('[data-testid="probe-route"]')
const byTestId = (container, id) => Array.from(container.querySelectorAll(`[data-testid="${id}"]`))

// 取「文本完全等于 label」的最深节点（行动链接本身没有 testid，B3 只给外层容器加）。
const deepestByText = (root, label) => {
  const nodes = Array.from(root.querySelectorAll('*')).filter(el => el.textContent.trim() === label)
  expect(nodes.length).toBeGreaterThan(0)
  return nodes[nodes.length - 1]
}

// 「显式块级居中」的可执行判定（R1-5 用它证伪旧形态，避免断言恒真）。
const explicitlyCentered = (el) => {
  if (!el) return false
  const st = el.style
  return st.display === 'block' && st.width === '100%' && st.textAlign === 'center'
}

describe('购物车空态显式居中契约 (#3073 R1)', () => {
  beforeEach(() => {
    useToken(customerToken())
    emptyCart()
  })
  afterEach(() => {
    cleanup()
    vi.unstubAllGlobals()
    vi.restoreAllMocks()
  })

  it('R1-1 空车：容器 border-box + 主文案为块级居中盒', async () => {
    const { container } = renderCart()
    const empty = await waitFor(() => {
      const el = container.querySelector('[data-testid="cart-empty"]')
      expect(el).toBeTruthy()
      return el
    })
    expect(byTestId(container, 'cart-empty')).toHaveLength(1)
    emit('CART_EMPTY_PRESENT=1')

    // D3：weapp 无 preflight，width:100% + px-6 必须按 border-box 计算。
    expect(empty.style.boxSizing).toBe('border-box')
    emit('CART_EMPTY_BOX_SIZING=1')

    // D1：主文案必须是块级盒，不能只靠父容器 items-center。
    const title = container.querySelector('[data-testid="cart-empty-title"]')
    expect(title).toBeTruthy()
    expect(title.textContent.trim()).toBe('购物车还是空的')
    expect(title.style.display).toBe('block')
    emit('CART_EMPTY_TITLE_BLOCK=1')
    expect(title.style.width).toBe('100%')
    expect(title.style.textAlign).toBe('center')
    expect(explicitlyCentered(title)).toBe(true)
    emit('CART_EMPTY_TITLE_CENTER=1')

    // 图标块保持原样（F6：不改图标结构）。
    expect(empty.textContent).toContain('🛒')
    expect(empty.textContent).toContain('🎸')
  })

  it('R1-2 行动链接：满宽居中容器 + inline-block 保留下划线', async () => {
    const { container } = renderCart()
    const action = await waitFor(() => {
      const el = container.querySelector('[data-testid="cart-empty-action"]')
      expect(el).toBeTruthy()
      return el
    })
    // D2：外层满宽块负责居中，链接自身 inline-block 负责贴合下划线。
    expect(action.style.width).toBe('100%')
    expect(action.style.textAlign).toBe('center')
    emit('CART_EMPTY_ACTION_CENTER=1')

    const link = deepestByText(action, '去逛逛')
    expect(link.textContent.trim()).toBe('去逛逛')
    expect(link.style.display).toBe('inline-block')
    // F5：下划线仍贴合文字（不得为居中而删除；也不得横贯整行）。
    expect(link.style.borderBottomStyle).toBe('solid')
    expect(link.style.borderBottomWidth).not.toBe('0px')
    expect(link.style.borderBottomWidth).not.toBe('')
    emit('CART_EMPTY_LINK_UNDERLINE=1')
  })

  it('R1-3 「去逛逛」点击仍跳首页（F4：包一层容器不丢事件）', async () => {
    const { container } = renderCart()
    const action = await waitFor(() => {
      const el = container.querySelector('[data-testid="cart-empty-action"]')
      expect(el).toBeTruthy()
      return el
    })
    fireEvent.click(deepestByText(action, '去逛逛'))
    const hit = await waitFor(() => {
      expect(probe(container)).toBeTruthy()
      return probe(container)
    })
    expect(hit.textContent).toBe('/')
    emit('CART_EMPTY_GO_SHOP_NAV=1')
  })

  it('R1-4 负例：非空购物车不渲染空态（F7）', async () => {
    seedCart([fixtures.cartItem])
    const { container } = renderCart()
    // 先等条目渲染出来（证明页面确实走了非空分支，而不是还没 setState）。
    await waitFor(() => {
      expect(byTestId(container, 'cart-item-title').length).toBeGreaterThan(0)
    })
    await waitFor(() => {
      expect(byTestId(container, 'cart-empty')).toHaveLength(0)
    })
    expect(container.textContent).not.toContain('购物车还是空的')
    emit('CART_EMPTY_HIDDEN_WHEN_NONEMPTY=1')
  })

  it('R1-5 负例：旧形态（只有 items-center 的内联 Text）必须被同一守卫判假', () => {
    // 与 Cart.jsx 修前 :420 等价：父容器 items-center，Text 自身无 display/width/textAlign。
    const { container } = render(
      <div style={{ display: 'flex', flexDirection: 'column', alignItems: 'center' }}>
        <span className="text-zinc-500 text-lg font-medium tracking-wide">购物车还是空的</span>
      </div>
    )
    const old = deepestByText(container, '购物车还是空的')
    expect(old.style.display).not.toBe('block')
    expect(old.style.textAlign).not.toBe('center')
    expect(explicitlyCentered(old)).toBe(false)
    emit('CART_EMPTY_NAIVE_RED=1')
  })
})
