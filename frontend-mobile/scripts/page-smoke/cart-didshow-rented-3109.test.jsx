// #3109 R1（weapp 形态）：购物车「再次显示」(onShow / useDidShow) 后
// 已租出乐器不得进入选中集合、不得计入合计/网点小计/「删除所选(N)」，
// 且再次显示必须重查库存（离开期间被他人租走的乐器不得继续按 available 计入）。
//
// 形态：platform mock 取 index.weapp（env.isMiniProgram=true），再次显示由
// taro-stub 的 `Taro.__fireDidShow()` 驱动（#2993 为测试保留的注册表），
// 与真机 onShow 的语义一致 —— 不是 H5 的 visibilitychange 路径（那由 R2 承担）。
//
// 断言的用户面口径（不读源码变量）：
//   合计总额 / 网点小计 的渲染金额（分）、「删除所选(N)」计数、勾选框 ✓ 态、
//   「已被租出」覆盖标签。金额期望值由夹具阶梯推演：rent_qty=30 →
//   7×1000 + 23×800 = 25400，+ 押金 10000 = 35400（单件）/ 70800（两件）。
//
// 证据 token 走 process.stdout（page-smoke 的 setup 已 mock console.log）。
import { describe, it, expect, afterAll, afterEach, beforeEach, vi } from 'vitest'
import { render, fireEvent, cleanup, waitFor } from '@testing-library/react'
import { MemoryRouter } from 'react-router-dom'
import Taro from '@tarojs/taro'
import Cart from '../../src/pages/Cart'
import { fixtures } from './fixtures'
import { customerToken } from './mock-platform'

vi.mock('../../src/platform', async () => {
  const actual = await import('../../src/platform/index.weapp')
  return { ...actual }
})

const emit = (token) => process.stdout.write(`${token}\n`)

const sleep = (ms) => new Promise((resolve) => { setTimeout(resolve, ms) })

let renderErrors = 0

const seedCart = (items) => {
  window.localStorage.setItem('cart_user-1', JSON.stringify({ items }))
}

// 已租出变体：同结构 + inst-2（就地派生，不新增 fixtures 行）。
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

// installRequest — weapp 形态下 services/api 的 platformRequest 就是
// index.weapp 的 request（内部调 Taro.request），因此必须打桩 Taro.request，
// 而不是 global.fetch —— 后者在小程序端根本不参与实际请求（打了也不会生效，
// 会让「库存重查」看起来执行了其实没有）。
//   instStock.inst2 可以是字符串，或 (callIndex) => status 的函数
const installRequest = (instStock = {}) => {
  const calls = { inst2: 0 }
  const instrumentPayload = (id) => {
    let status = 'available'
    if (id === 'inst-2') {
      calls.inst2 += 1
      const spec = instStock.inst2
      status = typeof spec === 'function' ? spec(calls.inst2) : (spec || 'available')
    }
    return { code: 20000, data: { ...fixtures.instrument, id, stock_status: status }, message: 'success' }
  }
  vi.spyOn(Taro, 'request').mockImplementation((opts = {}) => {
    const url = String(opts.url || '')
    let payload
    if (url.includes('/pricing-v2')) {
      payload = { code: 20000, data: fixtures.pricingV2, message: 'success' }
    } else {
      const matched = url.match(/\/public\/instruments\/([^/?]+)\/?$/)
      payload = instrumentPayload(matched ? matched[1] : '')
    }
    opts.success?.({ statusCode: 200, data: payload, header: { 'content-type': 'application/json' } })
    return Promise.resolve({})
  })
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

// 取「带指定 className 且渲染金额」的节点：页面里其它节点（返回箭头 text-xl、
// 头部标题 text-lg）也带同款尺寸类，必须用 ¥ 金额一起锚定，否则会读到文案而不是金额。
const amountByClass = (container, cls) => {
  const el = allSpans(container)
    .filter((node) => String(node.className || '').includes(cls))
    .find((node) => /^\s*¥/.test(String(node.textContent || '')))
  return el ? el.textContent : ''
}

// 「合计总额」金额节点（底部结算栏）：¥354.00
const totalAmount = (container) => amountByClass(container, 'text-xl')

// 「网点小计」金额节点：¥354.00
const subtotalAmount = (container) => amountByClass(container, 'text-lg')

// ¥354.00 → 35400（分）。用户面断言与金额期望值同单位。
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
  // 等挂载期的库存查询落地（fetch 桩是微任务，flush 一轮即可）。
  await sleep(60)
}

// 修前规则自证伪用：与 Cart 内部同语义的阶梯推演（不 import 产品代码，避免
// 用修复后的实现去论证修复后的结果）。
const tieredRent = (pricingV2, days) => {
  let remaining = days
  let total = 0
  let prevMax = 0
  for (const tier of pricingV2.tiers) {
    const tierDays = tier.days_max > 0 ? tier.days_max - prevMax : remaining
    const segDays = Math.min(tierDays, remaining)
    if (segDays <= 0) break
    total += segDays * tier.daily_rate
    remaining -= segDays
    prevMax = tier.days_max
    if (remaining <= 0) break
  }
  return total
}

const itemPayable = (item) => tieredRent(item.pricing_v2, item.rent_qty || 30) + (item.deposit || 0)

describe('购物车再次显示：已租出乐器不计入 (#3109 R1 weapp)', () => {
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
    emit(`R1_RENDER_ERRORS=${renderErrors}`)
    expect(renderErrors).toBe(0)
  })

  it('R1-1 再次显示后：已租出不计入合计/小计/删除所选，勾选框与合计同口径', async () => {
    installRequest({ inst2: 'rented' })
    seedCart([fixtures.cartItem, rentedItem])
    const { container } = renderCart()
    await waitForStable(container, '[data-testid="cart-select-box"]', 2)

    await waitFor(() => {
      expect(container.textContent).toContain('已被租出')
    })

    // 再次显示（weapp onShow）
    Taro.__fireDidShow()
    await sleep(80)
    await waitFor(() => {
      expect(container.textContent).toContain('已被租出')
    })

    expect(centsOf(totalAmount(container))).toBe(35400)
    expect(centsOf(subtotalAmount(container))).toBe(35400)
    expect(deleteSelectedCount(container)).toBe(1)
    expect(checkboxTexts(container)[1]).not.toContain('✓')

    // 已租出行点击不可选中：既不会出现 ✓，也不会改变合计。
    const hits = Array.from(container.querySelectorAll('[data-testid="cart-select-hit"]'))
    fireEvent.click(hits[1])
    expect(checkboxTexts(container)[1]).not.toContain('✓')
    expect(centsOf(totalAmount(container))).toBe(35400)

    emit('R1_TOTAL_AFTER_SHOW_CENTS=35400')
    emit('R1_GROUP_SUBTOTAL_AFTER_SHOW_CENTS=35400')
    emit('R1_DELETE_SELECTED_COUNT=1')
    // 勾选框与合计同口径：空框的条目一定不在合计里（此处显式断言 ✓ 数为 0）。
    emit(`R1_RENTED_CHECKED=${checkboxTexts(container)[1].includes('✓') ? 1 : 0}`)
  })

  it('R1-2 再次显示必须重查库存：离开期间被租走 → 合计下降并出现「已被租出」', async () => {
    installRequest({ inst2: (call) => (call <= 1 ? 'available' : 'rented') })
    seedCart([fixtures.cartItem, availableItem2])
    const { container } = renderCart()
    await waitForStable(container, '[data-testid="cart-select-box"]', 2)

    // 挂载时两件都可租 → 两件都计入。
    await waitFor(() => {
      expect(centsOf(totalAmount(container))).toBe(70800)
    })
    expect(container.textContent).not.toContain('已被租出')

    // 再次显示（第二次库存查询返回 rented）
    Taro.__fireDidShow()
    await waitFor(() => {
      expect(container.textContent).toContain('已被租出')
    })

    expect(centsOf(totalAmount(container))).toBe(35400)
    emit('R1_STALE_FLIP_CENTS=35400')
    emit(`R1_STALE_FLIP_LABEL=${container.textContent.includes('已被租出') ? 1 : 0}`)
  })

  it('R1-3 全可租回归：过滤不误伤可租条目', async () => {
    installRequest({ inst2: 'available' })
    seedCart([fixtures.cartItem, availableItem2])
    const { container } = renderCart()
    await waitForStable(container, '[data-testid="cart-select-box"]', 2)

    Taro.__fireDidShow()
    await sleep(80)

    expect(centsOf(totalAmount(container))).toBe(70800)
    expect(deleteSelectedCount(container)).toBe(2)
    emit('R1_ALL_AVAILABLE_CENTS=70800')
    emit('R1_ALL_AVAILABLE_SELECTED=2')
  })

  it('R1-4 修前规则自证伪：全量重选在同一夹具上得到 70800（夹具具判别力）', () => {
    const items = [fixtures.cartItem, rentedItem]
    // 修前选中集合派生：new Set(items.map(getItemId)) —— 不过滤 stock_status
    const legacySelected = new Set(items.map((i) => i.instrument_id || i.id))
    const legacyTotal = items
      .filter((item) => legacySelected.has(item.instrument_id || item.id))
      .reduce((sum, item) => sum + itemPayable(item), 0)

    expect(legacyTotal).toBe(70800)
    emit('R1_LEGACY_RESELECT_CENTS=70800')
  })
})
