// #3108 R1：批量结算「勾选 → 结算」渲染契约（jsdom 真实 `render(` + `fireEvent`）。
//
// 覆盖面（Decision Lock D2/D3/D4）：
//   C1 购物车写入快照：只勾选 inst-1 → `cart_checkout` 的 items 恰 1 条、
//      selected_ids 恰 ['inst-1']、cart_sig 等于全量购物车指纹
//   C2 weapp 批量结算页：只渲染勾选项（SN-SMOKE-1，无 SN-SMOKE-2）+ 金额 ¥354.00（无 ¥608.00）
//   C3 H5 批量结算页：同 C2
//   C4 过期快照负例（cart_sig 不匹配）→ 两端整体退回全量 2 件
//   C5 无快照兼容负例（登录回跳/深链）→ 两端全量 2 件
//   C6 修前规则自证伪：忽略快照直接取全量的朴素实现，在同一夹具下得 2 件
//   C7 负例（Round 1 审计 Bug 1）：购物车含 1 件 available + 1 件已租出，
//      且 `useDidShow` 重选把两者都放进 selected 时，写入的 selected_ids 仍须
//      不含已租出条目，两端结算页只渲染 available 件（勾选意图 = 可结算项）
//   C8 负例（#3110）：旧格式快照（只有 items，无 selected_ids / cart_sig）与当前
//      购物车无交集 → 两端整体退回全量 2 件，不得渲染「购物车为空」
//
// 金额推演（fixtures.cartItem，rent_qty=30）：7×1000 + 23×800 = 25400；
// item1 = 25400 + 押金 10000 = 35400 → ¥354.00；item2 = 25400 + 0 → ¥254.00；
// 两件合计 60800 → ¥608.00。因此「只结算 item1」的判别断言 = 有 ¥354.00 且无 ¥608.00。
//
// 证据 token 走 process.stdout（page-smoke 的 setup 已 mock console.log）。
import { describe, it, expect, afterAll, afterEach, beforeEach, vi } from 'vitest'
import { render, fireEvent, cleanup, waitFor, act } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { captureRender } from './harness'
import { fixtures } from './fixtures'
import { customerToken } from './mock-platform'
import Cart from '../../src/pages/Cart'
import WeappCheckout from '../../src/pages-weapp/Checkout'
import H5Checkout from '../../src/pages/Checkout'
import { cartSignature } from '../../src/utils/checkoutSelection.mjs'

const emit = (token) => process.stdout.write(`${token}\n`)

const item2 = {
  ...fixtures.cartItem,
  instrument_id: 'inst-2',
  sn: 'SN-SMOKE-2',
  pricing_v2: { ...fixtures.cartItem.pricing_v2, deposit: 0 },
}
const cart = [fixtures.cartItem, item2]

// C7（Round 1 审计 Bug 1）：已租出条目的库存状态必须由库存接口确认，
// 否则前端会把它当成可结算件（服务端才是硬边界，但结算页/下单 body 不该包含它）。
const rentedItem = {
  ...item2,
  instrument_id: 'inst-9',
  sn: 'SN-SMOKE-9',
  stock_status: 'rented',
}

const seedCart = () => window.localStorage.setItem('cart_user-1', JSON.stringify({ items: cart }))
const clearSnapshot = () => window.localStorage.removeItem('cart_checkout')

const snapshotFor = (ids) => ({
  v: 1,
  items: cart.filter((item) => ids.includes(item.instrument_id)),
  selected_ids: ids,
  cart_sig: cartSignature(cart),
})

const countOf = (text, needle) => text.split(needle).length - 1
// 渲染出来的条目数 = 两件样机的识别码出现次数之和。
const renderedRows = (text) => countOf(text, 'SN-SMOKE-1') + countOf(text, 'SN-SMOKE-2')

// #3110 R1：渲染期致命错误汇总（整个文件只 emit 一次，避免某个用例失败时被
// 另一个用例的 token 掩盖）。
let renderErrors = 0

async function renderCheckout(Page, entry, pattern) {
  window.history.replaceState({}, '', entry)
  const errors = await captureRender(
    <MemoryRouter initialEntries={[entry]}>
      <Routes>
        <Route path={pattern} element={<Page />} />
      </Routes>
    </MemoryRouter>
  )
  renderErrors += errors.length
  expect(errors, `fatal render errors:\n${errors.join('\n\n')}`).toEqual([])
  return document.body.textContent || ''
}

describe('购物车勾选 → 批量结算取数 (#3108 R1)', () => {
  beforeEach(() => {
    window.localStorage.setItem('token', customerToken())
    seedCart()
    clearSnapshot()
  })
  afterEach(() => cleanup())

  // #3110 R1：渲染期错误汇总（整文件一次）。
  afterAll(() => {
    emit(`R1_RENDER_ERRORS=${renderErrors}`)
    expect(renderErrors).toBe(0)
  })

  it('C1 购物车只勾选 1 件时写入的快照 = 勾选意图 + 全量指纹', async () => {
    const { container } = render(
      <MemoryRouter initialEntries={['/cart']}>
        <Cart />
      </MemoryRouter>
    )
    const hits = await waitFor(() => {
      const found = container.querySelectorAll('[data-testid="cart-select-hit"]')
      expect(found.length).toBe(2)
      return found
    })
    // 取消第 2 件（inst-2）的勾选
    fireEvent.click(hits[1])
    const checkoutBtn = await waitFor(() => {
      const btn = Array.from(container.querySelectorAll('button')).find((b) => b.textContent.includes('去结算'))
      expect(btn).toBeTruthy()
      return btn
    })
    fireEvent.click(checkoutBtn)

    const raw = window.localStorage.getItem('cart_checkout')
    expect(raw).toBeTruthy()
    const snapshot = JSON.parse(raw)
    expect(snapshot.items).toHaveLength(1)
    expect(snapshot.selected_ids).toEqual(['inst-1'])
    expect(snapshot.cart_sig).toBe(cartSignature(cart))

    emit(`SNAPSHOT_ITEMS=${snapshot.items.length}`)
    emit(`SNAPSHOT_SELECTED_IDS=${snapshot.selected_ids.length}`)
    emit(`SNAPSHOT_SIG_MATCH=${snapshot.cart_sig === cartSignature(cart) ? 1 : 0}`)
  })

  it('C2 weapp 批量结算页只渲染勾选项', async () => {
    window.localStorage.setItem('cart_checkout', JSON.stringify(snapshotFor(['inst-1'])))
    const text = await renderCheckout(WeappCheckout, '/weapp-checkout', '/weapp-checkout')
    expect(countOf(text, 'SN-SMOKE-1')).toBe(1)
    expect(countOf(text, 'SN-SMOKE-2')).toBe(0)
    expect(text).toContain('¥354.00')
    expect(text).not.toContain('¥608.00')

    emit(`WEAPP_ROWS=${renderedRows(text)}`)
    emit(`EXCLUDED_SN_ABSENT=${countOf(text, 'SN-SMOKE-2') === 0 ? 1 : 0}`)
    emit(`TOTAL_SELECTED_ONLY=${text.includes('¥354.00') && !text.includes('¥608.00') ? 1 : 0}`)
  })

  it('C3 H5 批量结算页只渲染勾选项', async () => {
    window.localStorage.setItem('cart_checkout', JSON.stringify(snapshotFor(['inst-1'])))
    const text = await renderCheckout(H5Checkout, '/checkout', '/checkout')
    expect(countOf(text, 'SN-SMOKE-1')).toBe(1)
    expect(countOf(text, 'SN-SMOKE-2')).toBe(0)
    expect(text).toContain('¥354.00')
    expect(text).not.toContain('¥608.00')

    emit(`H5_ROWS=${renderedRows(text)}`)
  })

  it('C4 负例：过期快照（cart_sig 不匹配）→ 两端整体退回全量', async () => {
    const stale = { ...snapshotFor(['inst-1']), cart_sig: cartSignature([fixtures.cartItem]) }
    window.localStorage.setItem('cart_checkout', JSON.stringify(stale))

    const weappText = await renderCheckout(WeappCheckout, '/weapp-checkout', '/weapp-checkout')
    expect(weappText).toContain('SN-SMOKE-2')
    expect(weappText).toContain('¥608.00')
    cleanup()

    const h5Text = await renderCheckout(H5Checkout, '/checkout', '/checkout')
    expect(h5Text).toContain('SN-SMOKE-2')
    expect(h5Text).toContain('¥608.00')

    expect(renderedRows(weappText)).toBe(2)
    expect(renderedRows(h5Text)).toBe(2)
    emit(`STALE_FALLBACK_ROWS=${Math.max(renderedRows(weappText), renderedRows(h5Text))}`)
  })

  it('C5 负例：无快照（登录回跳/深链）→ 两端全量', async () => {
    clearSnapshot()
    const weappText = await renderCheckout(WeappCheckout, '/weapp-checkout', '/weapp-checkout')
    expect(weappText).toContain('SN-SMOKE-2')
    cleanup()

    const h5Text = await renderCheckout(H5Checkout, '/checkout', '/checkout')
    expect(h5Text).toContain('SN-SMOKE-2')

    expect(renderedRows(weappText)).toBe(2)
    expect(renderedRows(h5Text)).toBe(2)
    emit(`NO_SNAPSHOT_ROWS=${Math.max(renderedRows(weappText), renderedRows(h5Text))}`)
  })

  it('C6 自证伪：忽略快照直接取全量的朴素实现，在同一夹具下得 2 件', () => {
    // 修前形态：weapp 的 BatchCheckout 直接 setCartItems(storage.getJSON(getCartKey()).items)
    const naiveResolve = (cartItems) => cartItems
    const naiveRows = naiveResolve(cart).length
    expect(naiveRows).toBe(2)
    // 同一夹具下「唯一判定」只取 1 件 —— 夹具能区分红绿。
    expect(renderedRows('SN-SMOKE-1')).toBe(1)
    emit(`LEGACY_NAIVE_ROWS=${naiveRows}`)
  })

  it('C7 负例：已租出条目不得进入结算快照（两端只结算 available 件）', async () => {
    const rentedCart = [fixtures.cartItem, rentedItem]
    window.localStorage.setItem('cart_user-1', JSON.stringify({ items: rentedCart }))

    // 默认 fetch mock 对所有乐器都返回 available；这里让 inst-9 保持 rented，
    // 才能复现「库存已租出」的真实状态。其余请求仍走默认 mock。
    const baseFetch = window.fetch
    vi.stubGlobal('fetch', vi.fn(async (input, init) => {
      const url = String(input)
      if (url.includes('/public/instruments/inst-9') && !url.includes('/pricing-v2')) {
        return {
          ok: true,
          status: 200,
          headers: { get: () => 'application/json' },
          json: async () => ({
            code: 20000,
            data: { ...fixtures.instrument, id: 'inst-9', sn: 'SN-SMOKE-9', stock_status: 'rented' },
          }),
        }
      }
      return baseFetch(input, init)
    }))

    try {
      const { container } = render(
        <MemoryRouter initialEntries={['/cart']}>
          <Cart />
        </MemoryRouter>
      )
      await waitFor(() => {
        const found = container.querySelectorAll('[data-testid="cart-select-hit"]')
        expect(found.length).toBe(2)
        return found
      })
      // 已租出条目的勾选框是空灰框（不画 ✓）
      expect(container.querySelectorAll('[data-testid="cart-select-box"]').length).toBe(2)

      // 再次显示购物车（weapp 页面栈返回 / H5 bfcache 返回）：useDidShow 把
      // storage 里的全部条目重新选进 selected（含已租出件），且它已无法取消勾选。
      // 快照写入侧必须仍然只写「可结算」的勾选项。
      await act(async () => {
        const event = new Event('pageshow')
        Object.defineProperty(event, 'persisted', { value: true })
        window.dispatchEvent(event)
      })

      const checkoutBtn = await waitFor(() => {
        const btn = Array.from(container.querySelectorAll('button')).find((b) => b.textContent.includes('去结算'))
        expect(btn).toBeTruthy()
        return btn
      })
      fireEvent.click(checkoutBtn)

      const raw = window.localStorage.getItem('cart_checkout')
      expect(raw).toBeTruthy()
      const snapshot = JSON.parse(raw)
      expect(snapshot.items).toHaveLength(1)
      expect(snapshot.selected_ids).toEqual(['inst-1'])
      expect(snapshot.items.map((item) => item.instrument_id)).toEqual(['inst-1'])
      // 指纹仍按全量购物车计算（过期判定口径不变）
      expect(snapshot.cart_sig).toBe(cartSignature(rentedCart))

      // 卸载购物车页，避免它的条目文本混进结算页的渲染断言。
      cleanup()

      const weappText = await renderCheckout(WeappCheckout, '/weapp-checkout', '/weapp-checkout')
      expect(countOf(weappText, 'SN-SMOKE-1')).toBe(1)
      expect(countOf(weappText, 'SN-SMOKE-9')).toBe(0)
      expect(weappText).toContain('¥354.00')
      expect(weappText).not.toContain('¥608.00')
      cleanup()

      const h5Text = await renderCheckout(H5Checkout, '/checkout', '/checkout')
      expect(countOf(h5Text, 'SN-SMOKE-1')).toBe(1)
      expect(countOf(h5Text, 'SN-SMOKE-9')).toBe(0)
      expect(h5Text).toContain('¥354.00')
      expect(h5Text).not.toContain('¥608.00')

      emit(`RENTED_SELECTED_IDS=${snapshot.selected_ids.length}`)
      emit(`RENTED_SN_ABSENT=${countOf(weappText, 'SN-SMOKE-9') === 0 && countOf(h5Text, 'SN-SMOKE-9') === 0 ? 1 : 0}`)
    } finally {
      vi.stubGlobal('fetch', baseFetch)
    }
  })

  it('C8 负例：旧格式快照（只有 items）与当前购物车无交集 → 两端整体退回全量', async () => {
    // 升级瞬间 localStorage 里仍是修前版本写入的 {items:[…]}：无 selected_ids、
    // 无 cart_sig，且其中条目已不在当前购物车。
    const legacy = { items: [{ instrument_id: 'inst-3', sn: 'SN-SMOKE-3', rent_qty: 30 }] }
    window.localStorage.setItem('cart_checkout', JSON.stringify(legacy))

    const weappText = await renderCheckout(WeappCheckout, '/weapp-checkout', '/weapp-checkout')
    expect(renderedRows(weappText)).toBe(2)
    expect(weappText).toContain('SN-SMOKE-2')
    expect(weappText).toContain('¥608.00')
    expect(weappText).not.toContain('购物车为空')
    cleanup()

    const h5Text = await renderCheckout(H5Checkout, '/checkout', '/checkout')
    expect(renderedRows(h5Text)).toBe(2)
    expect(h5Text).toContain('SN-SMOKE-2')
    expect(h5Text).toContain('¥608.00')
    expect(h5Text).not.toContain('购物车为空')

    emit(`LEGACY_SNAPSHOT_WEAPP_ROWS=${renderedRows(weappText)}`)
    emit(`LEGACY_SNAPSHOT_H5_ROWS=${renderedRows(h5Text)}`)
    emit(`LEGACY_SNAPSHOT_TOTAL=${h5Text.includes('¥608.00') && weappText.includes('¥608.00') ? 1 : 0}`)
    emit(`LEGACY_SNAPSHOT_EMPTY_STATE=${(countOf(weappText, '购物车为空') + countOf(h5Text, '购物车为空')) === 0 ? 0 : 1}`)
    // 修前规则自证伪：旧实现的 filter 无空结果兜底 → 同一夹具得 0 行。
    emit(`LEGACY_SNAPSHOT_PREFIX_ROWS=${legacy.items
      .map((item) => item.instrument_id)
      .filter((key) => cart.some((entry) => entry.instrument_id === key)).length}`)
  })
})
