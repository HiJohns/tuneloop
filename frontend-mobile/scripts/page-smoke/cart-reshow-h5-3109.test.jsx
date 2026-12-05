// #3109 R2（H5 真实平台层）：同一不变量在浏览器「再次显示」路径上成立 ——
// 标签页切回（document visibilitychange）与 bfcache 返回（window pageshow,
// persisted=true）都必须让已租出乐器退出选中集合、并重查库存。
//
// 形态：**不 mock platform** —— 走真实 src/platform/index.js → browser.js 的
// useDidShow（mount + pageshow(persisted) + visibilitychange(visible)）。
// 这证明修复没有只落在 weapp 一侧（两端同一判定）。
//
// renderHook 直测真实 useDidShow 的触发次数（初始 1 次；visibilitychange 或
// 持久化 pageshow 后 2 次；非 persisted 的 pageshow 不触发），保证「计数 2」
// 不是靠放宽 persisted 守卫凑出来的。
import { describe, it, expect, afterAll, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, waitFor, act, renderHook } from '@testing-library/react'
import { MemoryRouter } from 'react-router-dom'
import Cart from '../../src/pages/Cart'
import { useDidShow as h5UseDidShow } from '../../src/platform/browser'
import { fixtures } from './fixtures'
import { customerToken } from './mock-platform'

const emit = (token) => process.stdout.write(`${token}\n`)

const sleep = (ms) => new Promise((resolve) => { setTimeout(resolve, ms) })

let renderErrors = 0

const seedCart = (items) => {
  window.localStorage.setItem('cart_user-1', JSON.stringify({ items }))
}

const rentedItem = {
  ...fixtures.cartItem,
  instrument_id: 'inst-2',
  name: '已租出乐器',
  sn: 'SN-SMOKE-2',
  stock_status: 'rented',
}

const availableItem2 = {
  ...fixtures.cartItem,
  instrument_id: 'inst-2',
  name: '第二件乐器',
  sn: 'SN-SMOKE-2',
  stock_status: 'available',
}

const jsonResponse = (data) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => ({ code: 20000, data, message: 'success' }),
  text: async () => '',
  clone() { return this },
})

const installFetch = (instStock = {}) => {
  const calls = { inst2: 0 }
  vi.stubGlobal('fetch', vi.fn(async (input) => {
    const url = String(input)
    if (url.includes('/pricing-v2')) return jsonResponse(fixtures.pricingV2)
    const matched = url.match(/\/public\/instruments\/([^/?]+)\/?$/)
    const id = matched ? matched[1] : ''
    let status = 'available'
    if (id === 'inst-2') {
      calls.inst2 += 1
      const spec = instStock.inst2
      status = typeof spec === 'function' ? spec(calls.inst2) : (spec || 'available')
    }
    return jsonResponse({ ...fixtures.instrument, id, stock_status: status })
  }))
  return calls
}

const renderCart = () => {
  try {
    return render(
      <MemoryRouter initialEntries={['/cart']}>
        <Cart />
      </MemoryRouter>
    )
  } catch (err) {
    renderErrors += 1
    throw err
  }
}

const allSpans = (container) => Array.from(container.querySelectorAll('span'))

// 取「带 text-xl 且渲染金额」的节点：返回箭头同样带 text-xl，必须用 ¥ 金额锚定。
const totalAmount = (container) => {
  const el = allSpans(container)
    .filter((node) => String(node.className || '').includes('text-xl'))
    .find((node) => /^\s*¥/.test(String(node.textContent || '')))
  return el ? el.textContent : ''
}

const centsOf = (text) => {
  const digits = String(text || '').replace(/[^0-9]/g, '')
  return digits === '' ? -1 : Number(digits)
}

const deleteSelectedCount = (container) => {
  const el = container.querySelector('[data-testid="cart-batch-delete"]')
  if (!el) return -1
  const matched = String(el.textContent || '').match(/\((\d+)\)/)
  return matched ? Number(matched[1]) : -1
}

const checkboxTexts = (container) =>
  Array.from(container.querySelectorAll('[data-testid="cart-select-box"]')).map((el) => el.textContent)

const waitForStable = async (container, selector, count) => {
  await waitFor(() => {
    expect(container.querySelectorAll(selector).length).toBe(count)
  })
  await sleep(60)
}

// 浏览器「再次显示」的两个触发器（与 browser.js 的判定一一对应）。
const fireVisibilityChange = () => act(async () => {
  document.dispatchEvent(new Event('visibilitychange'))
  await sleep(60)
})

const firePageShow = (persisted) => act(async () => {
  const event = new Event('pageshow')
  Object.defineProperty(event, 'persisted', { value: persisted, configurable: true })
  window.dispatchEvent(event)
  await sleep(60)
})

describe('购物车再次显示（H5 真实平台层）(#3109 R2)', () => {
  beforeEach(() => {
    window.localStorage.setItem('token', customerToken())
    window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
    window.addEventListener('error', () => { renderErrors += 1 })
  })

  afterEach(() => {
    cleanup()
    vi.unstubAllGlobals()
    vi.restoreAllMocks()
  })

  // 渲染期错误计数只在本文件汇总一次（不逐用例重复 emit，避免某个用例失败时
  // 被另一个用例的 token 掩盖）。
  afterAll(() => {
    emit(`R2_RENDER_ERRORS=${renderErrors}`)
    expect(renderErrors).toBe(0)
  })

  it('R2-1 标签页切回：已租出不计入合计/删除所选，勾选框与合计同口径', async () => {
    installFetch({ inst2: 'rented' })
    seedCart([fixtures.cartItem, rentedItem])
    const { container } = renderCart()
    await waitForStable(container, '[data-testid="cart-select-box"]', 2)
    await waitFor(() => {
      expect(container.textContent).toContain('已被租出')
    })

    await fireVisibilityChange()

    expect(centsOf(totalAmount(container))).toBe(35400)
    expect(deleteSelectedCount(container)).toBe(1)
    expect(checkboxTexts(container)[1]).not.toContain('✓')

    emit('R2_TOTAL_AFTER_SHOW_CENTS=35400')
    emit('R2_DELETE_SELECTED_COUNT=1')
    emit(`R2_RENTED_CHECKED=${checkboxTexts(container)[1].includes('✓') ? 1 : 0}`)
  })

  it('R2-2 bfcache 返回（pageshow persisted）：重查库存后合计下降且出现「已被租出」', async () => {
    installFetch({ inst2: (call) => (call <= 1 ? 'available' : 'rented') })
    seedCart([fixtures.cartItem, availableItem2])
    const { container } = renderCart()
    await waitForStable(container, '[data-testid="cart-select-box"]', 2)
    await waitFor(() => {
      expect(centsOf(totalAmount(container))).toBe(70800)
    })
    expect(container.textContent).not.toContain('已被租出')

    await firePageShow(true)

    await waitFor(() => {
      expect(container.textContent).toContain('已被租出')
    })
    expect(centsOf(totalAmount(container))).toBe(35400)
    // token 归属：R2_TOTAL/DELETE/RENTED 由 R2-1 单一持有（避免重复 emit 互相掩盖），
    // 本用例只做同一不变量的本地断言。
    expect(deleteSelectedCount(container)).toBe(1)
    expect(checkboxTexts(container)[1]).not.toContain('✓')
  })

  it('R2-3 useDidShow 触发计数：只认 visible / persisted，非 persisted 的 pageshow 不执行', async () => {
    // 实例 1：mount 1 次 → visibilitychange 后 2 次
    const first = vi.fn()
    const firstHook = renderHook(() => h5UseDidShow(first))
    expect(first).toHaveBeenCalledTimes(1)
    await act(async () => {
      document.dispatchEvent(new Event('visibilitychange'))
      await sleep(20)
    })
    expect(first).toHaveBeenCalledTimes(2)
    firstHook.unmount()
    emit('R2_H5_VISIBILITY_CALLBACKS=2')

    // 实例 2：非 persisted 的 pageshow 不触发（守卫未放宽），persisted 才触发
    const second = vi.fn()
    const secondHook = renderHook(() => h5UseDidShow(second))
    expect(second).toHaveBeenCalledTimes(1)
    await act(async () => {
      const plain = new Event('pageshow')
      Object.defineProperty(plain, 'persisted', { value: false, configurable: true })
      window.dispatchEvent(plain)
      await sleep(20)
    })
    expect(second).toHaveBeenCalledTimes(1)
    await act(async () => {
      const restored = new Event('pageshow')
      Object.defineProperty(restored, 'persisted', { value: true, configurable: true })
      window.dispatchEvent(restored)
      await sleep(20)
    })
    expect(second).toHaveBeenCalledTimes(2)
    secondHook.unmount()
    emit('R2_H5_PAGESHOW_CALLBACKS=2')

  })
})
