// #2963 R1/R2/R3：购物车条目点击进乐器详情 + 识别码全文（jsdom 真实渲染）。
//
// 断言的用户契约（Decision Lock D1/D2/D3/D4/D9）：
//   可点进详情 = 封面 / 识别码块 / 阶梯价格块；勾选热区 / 租期加减 / 删除（×）不导航。
//   库存状态不门控浏览 → 「已被租出」行同样可进详情（#1659 只禁选中与提交）。
//   识别码（SN）不得单行省略 → 无 truncate + whiteSpace:normal + wordBreak:break-all。
//   脏条目（缺 instrument_id/id）不导航，不拼 /instrument?id=undefined。
//
// 同一文件覆盖两端形态：platform mock 取 index.weapp 实现并暴露可切换的
// __envState.miniProgram（沿用 cart-header-2616 写法）；H5 形态走 MemoryRouter
// 真实路由跳转，weapp 形态 spy Taro.navigateTo 断言目标页面路径。
// 证据 token 走 process.stdout（page-smoke 的 setup 已 mock console.log）。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, fireEvent, cleanup, waitFor } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation } from 'react-router-dom'
import Taro from '@tarojs/taro'
import * as platformMock from '../../src/platform'
import Cart from '../../src/pages/Cart'
import { fixtures } from './fixtures'
import { customerToken } from './mock-platform'

vi.mock('../../src/platform', async () => {
  const actual = await import('../../src/platform/index.weapp')
  const state = { miniProgram: false }
  const env = { ...actual.env, apiBaseUrl: '/api' }
  Object.defineProperty(env, 'isMiniProgram', { get: () => state.miniProgram, configurable: true })
  return { ...actual, env, __envState: state }
})

const emit = (token) => process.stdout.write(`${token}\n`)

// #2964 B10：购物车属顾客域（#2962 起员工身份只渲染阻断视图），本文件必须显式声明
// 顾客身份，不得沿用 setup.js 的默认员工 token。断言与 fixture 一行不改。
const useToken = (token) => {
  window.localStorage.setItem('token', token)
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const seedCart = (items) => {
  window.localStorage.setItem('cart_user-1', JSON.stringify({ items }))
}

// 已租出变体：checkStockStatus() 会用 /public/instruments/<id> 的响应覆盖本地
// stock_status，因此必须对 inst-2 打桩返回 rented，否则该形态在渲染前被刷回 available
// （#2616/#2735 教训）。
const rentedItem = {
  ...fixtures.cartItem,
  instrument_id: 'inst-2',
  name: '已租出乐器',
  sn: 'SN-SMOKE-2',
  stock_status: 'rented',
}

const longSn = 'TL-2026-0001234567890-ABCDEFG'

const longSnItem = {
  ...fixtures.cartItem,
  instrument_id: 'inst-long',
  sn: longSn,
}

const stubRentedInstrument = () => {
  const baseFetch = global.fetch
  vi.stubGlobal('fetch', vi.fn(async (input, init) => {
    if (String(input).includes('/public/instruments/inst-2') && !String(input).includes('/pricing-v2')) {
      return {
        ok: true,
        status: 200,
        headers: { get: () => 'application/json' },
        json: async () => ({ code: 20000, data: { ...fixtures.instrument, stock_status: 'rented' }, message: 'success' }),
        text: async () => '',
        clone() { return this },
      }
    }
    return baseFetch(input, init)
  }))
}

// 导航探针：H5 形态下真实渲染目标路由，回读 pathname+search。
const Probe = () => {
  const location = useLocation()
  return <div data-testid="probe-route">{`${location.pathname}${location.search}`}</div>
}

const renderCart = () => render(
  <MemoryRouter initialEntries={['/cart']}>
    <Routes>
      <Route path="/cart" element={<Cart />} />
      <Route path="/instrument" element={<Probe />} />
    </Routes>
  </MemoryRouter>
)

const probe = (container) => container.querySelector('[data-testid="probe-route"]')

const byTestId = (container, id) => Array.from(container.querySelectorAll(`[data-testid="${id}"]`))

const waitForItems = (container, id, count = 1) => waitFor(() => {
  const found = byTestId(container, id)
  expect(found.length).toBe(count)
  return found
})

// 取「文本完全等于 label」的最深节点（步进器 +/— 没有 testid；删除控件自 #3359 起是 cart-item-remove）。
const deepestByText = (container, label) => {
  const nodes = Array.from(container.querySelectorAll('*')).filter(el => el.textContent.trim() === label)
  expect(nodes.length).toBeGreaterThan(0)
  return nodes[nodes.length - 1]
}

const totalText = (container) => {
  const el = Array.from(container.querySelectorAll('span'))
    .find(node => String(node.className || '').includes('text-xl'))
  return el ? el.textContent : ''
}

// 识别码「全文可见」的可执行判定（R3-2 用它证伪旧形态，避免断言恒真）。
const fullCodeVisible = (el) => {
  if (!el) return false
  if (/\btruncate\b/.test(String(el.className || ''))) return false
  if (el.style.whiteSpace !== 'normal') return false
  if (el.style.wordBreak !== 'break-all') return false
  return true
}

describe('购物车条目点击进乐器详情 (#2963 R1 H5)', () => {
  beforeEach(() => {
    useToken(customerToken())
    platformMock.__envState.miniProgram = false
    seedCart([fixtures.cartItem])
  })
  afterEach(() => {
    cleanup()
    vi.unstubAllGlobals()
    vi.restoreAllMocks()
  })

  it('R1-1 点识别码块 → /instrument?id=inst-1', async () => {
    const { container } = renderCart()
    const sn = await waitForItems(container, 'cart-item-sn')
    fireEvent.click(sn[0])
    const hit = await waitFor(() => {
      expect(probe(container)).toBeTruthy()
      return probe(container)
    })
    expect(hit.textContent).toBe('/instrument?id=inst-1')
    emit(`H5_SN_NAV=${hit.textContent}`)
  })

  it('R1-2 点阶梯价格块 → 同一目标', async () => {
    const { container } = renderCart()
    const price = await waitForItems(container, 'cart-item-price')
    fireEvent.click(price[0])
    const hit = await waitFor(() => {
      expect(probe(container)).toBeTruthy()
      return probe(container)
    })
    expect(hit.textContent).toBe('/instrument?id=inst-1')
    emit(`H5_PRICE_NAV=${hit.textContent}`)
  })

  it('R1-3 点封面 → 同一目标（既有行为回归）', async () => {
    const { container } = renderCart()
    const cover = await waitForItems(container, 'cart-item-cover')
    fireEvent.click(cover[0])
    const hit = await waitFor(() => {
      expect(probe(container)).toBeTruthy()
      return probe(container)
    })
    expect(hit.textContent).toBe('/instrument?id=inst-1')
    emit(`H5_COVER_NAV=${hit.textContent}`)
  })

  it('R1-4 「已被租出」行点识别码 → 仍进详情（D2：库存状态不门控浏览）', async () => {
    seedCart([fixtures.cartItem, rentedItem])
    stubRentedInstrument()
    const { container } = renderCart()
    const sns = await waitForItems(container, 'cart-item-sn', 2)
    // 等 checkStockStatus 落地，确保点的是「已租出」形态而不是刷回 available 的竞态。
    await waitFor(() => {
      expect(container.textContent).toContain('已被租出')
    })
    fireEvent.click(sns[1])
    const hit = await waitFor(() => {
      expect(probe(container)).toBeTruthy()
      return probe(container)
    })
    expect(hit.textContent).toBe('/instrument?id=inst-2')
    emit(`H5_RENTED_NAV=${hit.textContent}`)
  })

  it('R1-5 控件区不导航：勾选热区 / 租期加减 / 删除（×）', async () => {
    vi.spyOn(platformMock.dialog, 'confirm').mockResolvedValue(false)
    const { container } = renderCart()
    const hit = await waitForItems(container, 'cart-select-hit')
    expect(Math.max(Number(hit[0].style.width.replace('px', '')), 0)).toBeGreaterThanOrEqual(40)
    expect(hit[0].style.height).toBe('80px')

    fireEvent.click(hit[0])
    await waitFor(() => {
      expect(container.querySelector('[data-testid="cart-select-box"]').textContent).toBe('')
    })
    expect(probe(container)).toBeNull()
    emit('H5_CHECKBOX_NO_NAV=1')

    fireEvent.click(deepestByText(container, '+'))
    await waitFor(() => {
      expect(container.textContent).toContain('31天')
    })
    expect(probe(container)).toBeNull()
    emit('H5_STEPPER_NO_NAV=1')

    fireEvent.click(deepestByText(container, '—'))
    await waitFor(() => {
      expect(container.textContent).toContain('30天')
    })
    expect(probe(container)).toBeNull()

    // #3359：单项删除控件由封面图下的「删除」改为条目右上角 ×，选择器随控件更新，
    // 「删除不导航」语义不变（不再依赖已移除的「删除」文本）。
    const remove = container.querySelector('[data-testid="cart-item-remove"]')
    expect(remove).not.toBeNull()
    fireEvent.click(remove)
    expect(probe(container)).toBeNull()
    emit('H5_DELETE_NO_NAV=1')
  })
})

describe('购物车条目点击进乐器详情 (#2963 R2 weapp)', () => {
  beforeEach(() => {
    useToken(customerToken())
    platformMock.__envState.miniProgram = true
    seedCart([fixtures.cartItem])
  })
  afterEach(() => {
    cleanup()
    vi.unstubAllGlobals()
    vi.restoreAllMocks()
  })

  it('R2-1 点识别码块 → pages-weapp/detail/index?id=inst-1', async () => {
    const spy = vi.spyOn(Taro, 'navigateTo')
    const { container } = renderCart()
    const sn = await waitForItems(container, 'cart-item-sn')
    fireEvent.click(sn[0])
    await waitFor(() => {
      expect(spy).toHaveBeenCalled()
    })
    const url = spy.mock.calls[spy.mock.calls.length - 1][0].url
    expect(url).toBe('/pages-weapp/detail/index?id=inst-1')
    emit(`WEAPP_SN_NAV=${url}`)
  })

  it('R2-2 「已被租出」行 → pages-weapp/detail/index?id=inst-2', async () => {
    seedCart([fixtures.cartItem, rentedItem])
    stubRentedInstrument()
    const spy = vi.spyOn(Taro, 'navigateTo')
    const { container } = renderCart()
    const sns = await waitForItems(container, 'cart-item-sn', 2)
    await waitFor(() => {
      expect(container.textContent).toContain('已被租出')
    })
    fireEvent.click(sns[1])
    await waitFor(() => {
      expect(spy).toHaveBeenCalled()
    })
    const url = spy.mock.calls[spy.mock.calls.length - 1][0].url
    expect(url).toBe('/pages-weapp/detail/index?id=inst-2')
    emit(`WEAPP_RENTED_NAV=${url}`)
  })

  it('R2-3 点勾选热区 → 不触发 navigateTo', async () => {
    const spy = vi.spyOn(Taro, 'navigateTo')
    const { container } = renderCart()
    const hit = await waitForItems(container, 'cart-select-hit')
    fireEvent.click(hit[0])
    await waitFor(() => {
      expect(container.querySelector('[data-testid="cart-select-box"]').textContent).toBe('')
    })
    expect(spy).not.toHaveBeenCalled()
    emit('WEAPP_CHECKBOX_NO_NAV=1')
  })
})

describe('购物车识别码全文与既有语义 (#2963 R3)', () => {
  beforeEach(() => {
    useToken(customerToken())
    platformMock.__envState.miniProgram = false
    seedCart([fixtures.cartItem])
  })
  afterEach(() => {
    cleanup()
    vi.unstubAllGlobals()
    vi.restoreAllMocks()
  })

  it('R3-1 长识别码全文可见：文本一致 + 无 truncate + 可换行', async () => {
    seedCart([longSnItem])
    const { container } = renderCart()
    const [sn] = await waitForItems(container, 'cart-item-sn')
    expect(sn.textContent).toBe(longSn)
    expect(sn.textContent.length).toBe(longSn.length)
    expect(sn.className).not.toContain('truncate')
    expect(sn.style.whiteSpace).toBe('normal')
    expect(sn.style.wordBreak).toBe('break-all')
    expect(fullCodeVisible(sn)).toBe(true)
    emit('SN_FULL_TEXT=1')
    emit('SN_NO_TRUNCATE=1')
    emit(`SN_WORD_BREAK=${sn.style.wordBreak}`)
  })

  it('R3-2 旧形态负例：truncate + nowrap 节点必须判假（断言不自证真）', async () => {
    const old = document.createElement('span')
    old.className = 'text-base font-black text-black tracking-wide truncate block'
    old.style.whiteSpace = 'nowrap'
    document.body.appendChild(old)
    expect(fullCodeVisible(old)).toBe(false)
    old.style.whiteSpace = 'normal'
    old.style.wordBreak = 'break-all'
    // 只剩 className 里的 truncate 也必须判假
    expect(fullCodeVisible(old)).toBe(false)
    old.className = 'text-base font-black text-black tracking-wide block'
    expect(fullCodeVisible(old)).toBe(true)
    document.body.removeChild(old)
    emit('NAIVE_TRUNCATE_RED=1')
  })

  it('R3-3 已租出行勾选仍不可选（#1659 不回退，合计不变）', async () => {
    seedCart([fixtures.cartItem, rentedItem])
    stubRentedInstrument()
    const { container } = renderCart()
    await waitForItems(container, 'cart-select-hit', 2)
    await waitFor(() => {
      expect(container.textContent).toContain('已被租出')
    })
    const before = totalText(container)
    expect(before).not.toBe('')
    const hits = byTestId(container, 'cart-select-hit')
    fireEvent.click(hits[1])
    const boxes = byTestId(container, 'cart-select-box')
    expect(boxes[1].textContent).toBe('')
    expect(totalText(container)).toBe(before)
    emit('RENTED_SELECT_DISABLED=1')
  })

  it('R3-4 脏条目（缺 instrument_id/id）：点标题不崩溃、不导航', async () => {
    seedCart([{
      sn: 'SN-DIRTY',
      name: '脏条目',
      rent_qty: 30,
      daily_rent: 1000,
      deposit: 0,
      pricing_v2: fixtures.pricingV2,
      stock_status: 'available',
    }])
    const { container } = renderCart()
    const [title] = await waitForItems(container, 'cart-item-title')
    fireEvent.click(title)
    expect(probe(container)).toBeNull()
    expect(container.textContent).toContain('SN-DIRTY')
    emit('INVALID_ITEM_NO_NAV=1')
  })
})
