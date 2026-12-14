// #3359 R1：购物车条目布局（jsdom 真实 render+fireEvent）。
//
// 断言的用户契约（Accepted Plan Rev 1，Decision Lock D1/D2/D3/D5）：
//   租期步进器位于**封面图正下方**（左列第二个子元素），不再与识别码同处首行；
//   条目首行 = 识别码块 + 右上角 ×（两格，× 是首行最后一个子元素、首行是右列第一个子元素）；
//   × 热区 32×32、字形 `×`；删除仍先 dialog.confirm、确认后条目消失且 storage 同步；
//   步进器 +/— 仍生效；已租出条目只隐藏步进器、保留 ×；封面图下的旧「删除」文本已消失。
//
// 同一文件含 R1-8 自证伪：用旧布局静态片段跑同一组结构判据，必须判假，
// 证明 R1-1 / R1-2 / R1-7 不是恒真断言。
//
// 证据 token 走 process.stdout（page-smoke 的 setup 已 mock console.log）。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, fireEvent, cleanup, waitFor } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation } from 'react-router-dom'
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

// 已租出变体：checkStockStatus() 会用 /public/instruments/<id> 的响应覆盖本地
// stock_status，因此必须对 inst-2 打桩返回 rented（#2616/#2735 教训）。
const rentedItem = {
  ...fixtures.cartItem,
  instrument_id: 'inst-2',
  name: '已租出乐器',
  sn: 'SN-SMOKE-2',
  stock_status: 'rented',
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

// 结构判据（新布局与旧布局片段共用，R1-8 用它证伪）。
const layoutFlags = (root) => {
  const days = root.querySelector('[data-testid="cart-item-days"]')
  const remove = root.querySelector('[data-testid="cart-item-remove"]')
  const cover = root.querySelector('[data-testid="cart-item-cover"]')
  const title = root.querySelector('[data-testid="cart-item-title"]')
  const titleRow = title ? title.parentElement : null
  const leftCol = days ? days.parentElement : null
  const daysBelowCover = Boolean(
    days && cover && leftCol
    && leftCol === cover.parentElement
    && leftCol.children[0] === cover
    && leftCol.children[1] === days
  )
  const daysInTitleRow = Boolean(days && titleRow && titleRow.contains(days))
  const removeIsTitleRowLastChild = Boolean(
    remove && titleRow && titleRow.children[titleRow.children.length - 1] === remove
  )
  const removeTopRight = Boolean(
    remove && titleRow && removeIsTitleRowLastChild
    && titleRow.parentElement && titleRow.parentElement.children[0] === titleRow
  )
  const exactDeleteTextNodes = Array.from(root.querySelectorAll('*'))
    .filter(el => el.textContent.trim() === '删除').length
  return { days, remove, cover, titleRow, daysBelowCover, daysInTitleRow, removeTopRight, exactDeleteTextNodes }
}

// 条目根节点：sn(span) → 识别码块 → 首行 → 右列 → 条目根。
const rowRootOfSn = (snEl) => {
  let el = snEl
  for (let i = 0; i < 4; i += 1) el = el.parentElement
  return el
}

describe('购物车条目布局 #3359 R1', () => {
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

  it('R1-1 步进器在封面图正下方（左列第二个子元素）', async () => {
    const { container } = renderCart()
    const [days] = await waitForItems(container, 'cart-item-days')
    await waitForItems(container, 'cart-item-cover')
    const flags = layoutFlags(container)
    expect(flags.daysBelowCover).toBe(true)
    expect(flags.daysInTitleRow).toBe(false)
    // 盒级契约：固定 80 宽、border-box、显式 borderStyle（weapp 只写 width/color 不渲染）。
    expect(days.style.width).toBe('80px')
    expect(days.style.boxSizing).toBe('border-box')
    expect(days.style.borderStyle).toBe('solid')
    emit('CART_DAYS_BELOW_COVER=1')
    emit('CART_DAYS_NOT_IN_TITLE_ROW=1')
  })

  it('R1-2 首行只有两格：识别码块 + 右上角 ×', async () => {
    const { container } = renderCart()
    const [remove] = await waitForItems(container, 'cart-item-remove')
    const [title] = await waitForItems(container, 'cart-item-title')
    const titleRow = title.parentElement
    expect(titleRow.children.length).toBe(2)
    expect(titleRow.children[1]).toBe(remove)
    const flags = layoutFlags(container)
    expect(flags.removeTopRight).toBe(true)
    expect(titleRow.parentElement.children[0]).toBe(titleRow)
    emit('CART_TITLE_ROW_TWO_CELLS=1')
    emit('CART_REMOVE_TOP_RIGHT=1')
  })

  it('R1-3 × 字形与 32×32 热区', async () => {
    const { container } = renderCart()
    const [remove] = await waitForItems(container, 'cart-item-remove')
    expect(remove.textContent.trim()).toBe('×')
    expect(remove.style.width).toBe('32px')
    expect(remove.style.height).toBe('32px')
    emit('CART_REMOVE_GLYPH_X=1')
    emit(`CART_REMOVE_HIT_32=${Number(remove.style.width.replace('px', ''))}`)
  })

  it('R1-4 点 ×：不导航；取消不删，确认后条目消失且 storage 同步', async () => {
    const confirmSpy = vi.spyOn(platformMock.dialog, 'confirm').mockResolvedValue(false)
    // taro-stub 无 eventCenter；删除成功后 handleRemove 会 emit('cartUpdated')，
    // 这里只断言广播发生（副作用语义保持），不依赖宿主事件总线。
    const busSpy = vi.spyOn(platformMock.eventBus, 'emit').mockImplementation(() => {})
    const { container } = renderCart()
    const [remove] = await waitForItems(container, 'cart-item-remove')

    fireEvent.click(remove)
    await waitFor(() => {
      expect(confirmSpy).toHaveBeenCalled()
    })
    expect(confirmSpy.mock.calls[0][0]).toBe('确定要删除该乐器吗？')
    expect(probe(container)).toBeNull()
    expect(byTestId(container, 'cart-item-remove').length).toBe(1)
    emit('CART_REMOVE_NO_NAV=1')

    confirmSpy.mockResolvedValue(true)
    fireEvent.click(byTestId(container, 'cart-item-remove')[0])
    await waitFor(() => {
      expect(byTestId(container, 'cart-item-remove').length).toBe(0)
    })
    const stored = JSON.parse(window.localStorage.getItem(CART_KEY) || '{}')
    expect((stored.items || []).length).toBe(0)
    expect(busSpy).toHaveBeenCalledWith('cartUpdated')
    emit('CART_REMOVE_CONFIRM_DELETE=1')
  })

  it('R1-5 步进器仍生效：30 → 31 → 30', async () => {
    const { container } = renderCart()
    await waitForItems(container, 'cart-days-value')
    const [plus] = await waitForItems(container, 'cart-days-plus')
    const [minus] = await waitForItems(container, 'cart-days-minus')
    fireEvent.click(plus)
    await waitFor(() => {
      expect(container.querySelector('[data-testid="cart-days-value"]').textContent).toBe('31天')
    })
    fireEvent.click(minus)
    await waitFor(() => {
      expect(container.querySelector('[data-testid="cart-days-value"]').textContent).toBe('30天')
    })
    emit('CART_STEPPER_STILL_WORKS=1')
  })

  it('R1-6 已租出行：无步进器，仍保留右上角 ×', async () => {
    seedCart([fixtures.cartItem, rentedItem])
    stubRentedInstrument()
    const { container } = renderCart()
    const sns = await waitForItems(container, 'cart-item-sn', 2)
    await waitFor(() => {
      expect(container.textContent).toContain('已被租出')
    })
    const rentedRow = rowRootOfSn(sns[1])
    expect(rentedRow.querySelector('[data-testid="cart-item-days"]')).toBeNull()
    expect(rentedRow.querySelector('[data-testid="cart-item-remove"]')).not.toBeNull()
    emit('CART_RENTED_ROW_KEEPS_X=1')
  })

  it('R1-7 封面图下的旧「删除」文本已消失（精确匹配，不误伤「删除所选」）', async () => {
    const { container } = renderCart()
    await waitForItems(container, 'cart-item-remove')
    const flags = layoutFlags(container)
    expect(flags.exactDeleteTextNodes).toBe(0)
    emit('CART_OLD_DELETE_TEXT_GONE=1')
  })

  it('R1-8 旧布局片段自证伪：同一组判据必须判假', () => {
    const old = document.createElement('div')
    old.innerHTML = `
      <div class="item">
        <div class="left">
          <div data-testid="cart-item-cover"></div>
          <div data-testid="cart-item-remove"><span>×</span></div>
          <span>删除</span>
        </div>
        <div class="right">
          <div class="title-row">
            <div data-testid="cart-item-title"><span data-testid="cart-item-sn">SN-SMOKE-1</span></div>
            <div class="stepper" data-testid="cart-item-days"><span>—</span><span>30天</span><span>+</span></div>
          </div>
        </div>
      </div>`
    document.body.appendChild(old)
    const flags = layoutFlags(old)
    // 旧形态：步进器在首行（而非封面下）、× 在左列（而非首行右上角）、旧「删除」文本存在。
    expect(flags.daysBelowCover).toBe(false)
    expect(flags.daysInTitleRow).toBe(true)
    expect(flags.removeTopRight).toBe(false)
    expect(flags.exactDeleteTextNodes).toBe(1)
    document.body.removeChild(old)
    emit('CART_OLD_LAYOUT_RED=1')
  })
})
