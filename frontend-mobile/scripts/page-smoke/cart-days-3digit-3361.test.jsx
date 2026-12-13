// #3361 R1：购物车条目租期步进器 3 位数天数（100–365）单行可读（jsdom 真实 render+fireEvent）。
//
// 断言的用户契约（Accepted Plan Rev 1，Decision Lock D1/D2/D6）：
//   步进器盒宽 80 / 盒高 30 / 边框 1 / 左右热区各 22 / 值区 34；
//   值文本 `{days}天` 必须单行（whiteSpace: 'nowrap' + lineHeight: '28px' 像素字符串），
//   值区容器 overflow hidden（越界不侵入热区）；
//   3 位数（100–365）在值区内放得下（值区宽 ≥ 最宽标签 + 2px 安全边距）；
//   99 点 + 得 100 仍放得下；365 点 + 仍 365（夹紧），点 — 得 364。
//
// jsdom 无排版引擎（getClientRects() 恒空、offsetWidth 恒 0），因此几何取自
// DOM 内联样式并按声明值推导（D2）；单行性由 `whiteSpace` 属性直接断言。
//
// 同一文件含 R1-g 自证伪：把同一判定函数跑在**修前几何**（热区 26 / 值区 26 / 无 nowrap）上，
// 必须判假，证明 R1-d 不是恒真断言。
//
// 证据 token 走 process.stdout（page-smoke 的 setup 已 mock console.log）。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, fireEvent, cleanup, waitFor } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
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

const useToken = (token) => {
  window.localStorage.setItem('token', token)
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const CART_KEY = 'cart_user-1'

const seedCart = (items) => {
  window.localStorage.setItem(CART_KEY, JSON.stringify({ items }))
}

const renderCart = () => render(
  <MemoryRouter initialEntries={['/cart']}>
    <Routes>
      <Route path="/cart" element={<Cart />} />
    </Routes>
  </MemoryRouter>
)

const byTestId = (container, id) => container.querySelector(`[data-testid="${id}"]`)

const waitForBox = async (container) => {
  await waitFor(() => {
    expect(byTestId(container, 'cart-days-value')).not.toBeNull()
  })
  return {
    box: byTestId(container, 'cart-item-days'),
    valueBox: byTestId(container, 'cart-days-value-box'),
    value: byTestId(container, 'cart-days-value'),
    minus: byTestId(container, 'cart-days-minus'),
    plus: byTestId(container, 'cart-days-plus'),
  }
}

const px = (raw) => {
  const n = Number(String(raw || '').replace('px', ''))
  return Number.isFinite(n) ? n : 0
}

// 步进器几何（全部取自 DOM 内联样式声明值）。
const geometry = (parts) => {
  const boxW = px(parts.box.style.width)
  const boxH = px(parts.box.style.height)
  const border = px(parts.box.style.borderWidth)
  const zoneW = px(parts.minus.style.width)
  const zonePlusW = px(parts.plus.style.width)
  const valueAreaPx = boxW - 2 * border - zoneW - zonePlusW
  return {
    boxW,
    boxH,
    border,
    zoneW,
    zonePlusW,
    valueAreaPx,
    nowrap: parts.value.style.whiteSpace,
    lineHeight: parts.value.style.lineHeight,
    overflow: parts.valueBox.style.overflow,
  }
}

// 字体度量上界模型：数字 0.6em + CJK 1em（字号 11）。
const REQUIRED_MARGIN = 2
const requiredPx = (days) => {
  const digits = String(days).length
  return digits * 0.6 * 11 + 11
}
const fits = (geom, days) => (
  geom.valueAreaPx >= requiredPx(days) + REQUIRED_MARGIN
  && geom.nowrap === 'nowrap'
)

describe('购物车租期步进器 3 位数 #3361 R1', () => {
  beforeEach(() => {
    useToken(customerToken())
    platformMock.__envState.miniProgram = false
  })
  afterEach(() => {
    cleanup()
    vi.unstubAllGlobals()
    vi.restoreAllMocks()
  })

  it('R1-a/b/c 365 天渲染为 `365天`，单行 + overflow hidden，几何 = 盒 80/30、热区 22、值区 34', async () => {
    seedCart([{ ...fixtures.cartItem, rent_qty: 365 }])
    const { container } = renderCart()
    const parts = await waitForBox(container)

    expect(parts.value.textContent).toBe('365天')
    emit('CART_365_RENDERS=1')

    expect(parts.value.style.whiteSpace).toBe('nowrap')
    expect(parts.value.style.lineHeight).toBe('28px')
    expect(parts.valueBox.style.overflow).toBe('hidden')
    emit('CART_365_NOWRAP=1')
    emit('CART_VALUE_OVERFLOW_HIDDEN=1')

    const geom = geometry(parts)
    expect(geom.zoneW).toBe(22)
    expect(geom.zonePlusW).toBe(22)
    expect(geom.valueAreaPx).toBe(34)
    expect(geom.boxW).toBe(80)
    expect(geom.boxH).toBe(30)
    expect(geom.border).toBe(1)
    emit(`CART_ZONE_W=${geom.zoneW}`)
    emit(`CART_VALUE_AREA_PX=${geom.valueAreaPx}`)
    emit(`CART_BOX_HEIGHT=${geom.boxH}`)
  })

  it('R1-d 365 天放得下，且 1..365 全范围都放得下', async () => {
    seedCart([{ ...fixtures.cartItem, rent_qty: 365 }])
    const { container } = renderCart()
    const geom = geometry(await waitForBox(container))

    expect(fits(geom, 365)).toBe(true)
    emit('CART_365_FITS=1')

    const failing = []
    for (let d = 1; d <= 365; d += 1) {
      if (!fits(geom, d)) failing.push(d)
    }
    expect(failing).toEqual([])
    // 三处显式样本：100 / 180（阶梯档）/ 365（夹紧上限）。
    expect(fits(geom, 100)).toBe(true)
    expect(fits(geom, 180)).toBe(true)
    emit('CART_ALL_DAYS_FIT=1')
  })

  it('R1-e 边界：种子 99 点 + 得 `100天` 且仍放得下', async () => {
    seedCart([{ ...fixtures.cartItem, rent_qty: 99 }])
    const { container } = renderCart()
    const parts = await waitForBox(container)
    expect(parts.value.textContent).toBe('99天')

    fireEvent.click(parts.plus)
    await waitFor(() => {
      expect(byTestId(container, 'cart-days-value').textContent).toBe('100天')
    })

    const after = await waitForBox(container)
    expect(after.value.textContent).toBe('100天')
    expect(fits(geometry(after), 100)).toBe(true)
    emit('CART_BOUNDARY_100=1')
  })

  it('R1-f 夹紧：365 点 + 仍 `365天`，点 — 得 `364天`', async () => {
    seedCart([{ ...fixtures.cartItem, rent_qty: 365 }])
    const { container } = renderCart()
    const parts = await waitForBox(container)

    fireEvent.click(parts.plus)
    await waitFor(() => {
      expect(byTestId(container, 'cart-days-value').textContent).toBe('365天')
    })

    fireEvent.click(byTestId(container, 'cart-days-minus'))
    await waitFor(() => {
      expect(byTestId(container, 'cart-days-value').textContent).toBe('364天')
    })
    emit('CART_CLAMP_365=1')
  })

  it('R1-g 自证伪：同一判定跑在修前几何（热区 26 / 值区 26 / 无 nowrap）上必须判假', () => {
    const preFix = {
      boxW: 80,
      boxH: 30,
      border: 1,
      zoneW: 26,
      zonePlusW: 26,
      valueAreaPx: 80 - 2 * 1 - 26 - 26,
      nowrap: '',
      lineHeight: '',
      overflow: 'visible',
    }
    expect(preFix.valueAreaPx).toBe(26)
    expect(fits(preFix, 365)).toBe(false)
    // 3 位数全都不该放下（修前形态的可证伪面）。
    expect(fits(preFix, 100)).toBe(false)
    // 即使去掉 nowrap 条件，宽度本身也不够（算术事实）。
    expect(preFix.valueAreaPx).toBeLessThan(requiredPx(365) + REQUIRED_MARGIN)
    expect(fits({ ...preFix, nowrap: 'nowrap' }, 365)).toBe(false)
    emit('CART_PREFIX_GEOMETRY_RED=1')
  })

  it('R1-h 回归：30 天（2 位数）几何与修后一致，值文本仍是 `30天`', async () => {
    seedCart([fixtures.cartItem])
    const { container } = renderCart()
    const parts = await waitForBox(container)

    expect(parts.value.textContent).toBe('30天')
    const geom = geometry(parts)
    expect(geom.valueAreaPx).toBe(34)
    expect(geom.zoneW).toBe(22)
    expect(geom.nowrap).toBe('nowrap')
    expect(fits(geom, 30)).toBe(true)
  })
})
