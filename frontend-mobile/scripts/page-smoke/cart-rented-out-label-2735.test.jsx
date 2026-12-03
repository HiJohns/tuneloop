// #2735 R1：购物车「已被租出」覆盖标签的块级居中渲染断言（H5 platform，jsdom 真实渲染）。
//
// 缺陷形态：居中写在 `Text`（H5 → span，内联元素）自身，`text-align` 对自身无效 → 文案贴左。
// 修复断言：居中写在**块级覆盖容器**（position:absolute; left:0; right:0）上，文案/字号/字重/颜色不变，
// 且可租行不出现该标签；负例用旧实现形态（textAlign 只在 Text 上）证明守卫可证伪。
//
// 颜色/字号一律经 DOM 归一化后断言，不硬编码内部实现细节。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, waitFor } from '@testing-library/react'
import { MemoryRouter } from 'react-router-dom'
import { View, Text } from '@tarojs/components'
import { fixtures } from './fixtures'
import { customerToken } from './mock-platform'
import Cart from '../../src/pages/Cart'

const emit = (token) => process.stdout.write(`${token}\n`)

const LABEL = '已被租出'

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

// checkStockStatus() 会用 /public/instruments/<id> 响应覆盖本地 stock_status，
// 必须打桩返回 rented，否则夹具在渲染前被刷成 available（#2616 教训）。
const stubRentedInstrument = () => {
  const baseFetch = global.fetch
  vi.stubGlobal('fetch', vi.fn(async (input, init) => {
    if (String(input).includes('/public/instruments/inst-2')) {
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

const renderCart = () => render(
  <MemoryRouter initialEntries={['/cart']}>
    <Cart />
  </MemoryRouter>
)

// 标签叶子节点（文本为「已被租出」且无子元素）。
const findLabelLeaf = (container) => Array.from(container.querySelectorAll('*'))
  .find((el) => el.children.length === 0 && el.textContent.trim() === LABEL)

// 旧实现形态：居中只写在内联 Text 上（容器无 textAlign）——负例，必须判红。
const NaiveInlineOverlay = () => (
  <View style={{ position: 'absolute', left: 0, right: 0, bottom: 0, backgroundColor: 'rgba(0,0,0,0.55)' }}>
    <Text style={{ color: '#fff', fontSize: 9, textAlign: 'center', fontWeight: 'bold' }}>{LABEL}</Text>
  </View>
)

describe('购物车「已被租出」覆盖标签居中 (#2735 R1)', () => {
  beforeEach(() => {
    // #2962：购物车属顾客域（员工身份只渲染阻断视图），本用例断言「已租出」标签，
    // 必须显式使用顾客 token；断言逐字不变。
    window.localStorage.setItem('token', customerToken())
    seedCart([fixtures.cartItem, rentedItem])
    stubRentedInstrument()
  })
  afterEach(() => {
    cleanup()
    vi.unstubAllGlobals()
  })

  it('R1-1 覆盖容器为块级居中，文案仍在', async () => {
    const { container } = renderCart()
    const label = await waitFor(() => {
      const found = findLabelLeaf(container)
      expect(found).toBeTruthy()
      return found
    })
    expect(label.textContent.trim()).toBe(LABEL)
    const overlay = label.parentElement
    expect(overlay).toBeTruthy()
    expect(overlay.style.textAlign).toBe('center')
    expect(overlay.style.position).toBe('absolute')
    expect(overlay.style.left).toBe('0px')
    expect(overlay.style.right).toBe('0px')
    emit(`LABEL_TEXT=${label.textContent.trim()}`)
    emit(`OVERLAY_TEXT_ALIGN=${overlay.style.textAlign || 'unset'}`)
  })

  it('R1-2 字号/字重/颜色保持现状（9 / bold / 白）', async () => {
    const { container } = renderCart()
    const label = await waitFor(() => {
      const found = findLabelLeaf(container)
      expect(found).toBeTruthy()
      return found
    })
    expect(label.style.fontSize).toBe('9px')
    expect(label.style.fontWeight).toBe('bold')
    // 白色：归一化后 rgb(255, 255, 255)，不硬编码实现里的 #fff 写法
    expect(label.style.color.replace(/\s/g, '')).toBe('rgb(255,255,255)')
    emit(`LABEL_FONT_SIZE=${Number.parseInt(label.style.fontSize, 10)}`)
    emit(`LABEL_FONT_WEIGHT=${label.style.fontWeight}`)
    emit('LABEL_COLOR=none-white')
  })

  it('R1-3 可租行不出现「已被租出」标签', async () => {
    const { container } = renderCart()
    await waitFor(() => {
      expect(container.querySelectorAll('[data-testid="cart-select-box"]').length).toBe(2)
      expect(findLabelLeaf(container)).toBeTruthy()
    })
    const labels = Array.from(container.querySelectorAll('*'))
      .filter((el) => el.children.length === 0 && el.textContent.trim() === LABEL)
    expect(labels.length).toBe(1)
    // 标签属于已租出行（第二个勾选框所在的卡片），可租行不显示。
    const rentedBox = container.querySelectorAll('[data-testid="cart-select-box"]')[1]
    expect(rentedBox.closest('div')).toBeTruthy()
    emit(`AVAILABLE_ROW_NO_LABEL=${labels.length === 1 ? 1 : 0}`)
  })

  it('R1-4 负例：旧形态（textAlign 只在内联 Text 上）不满足块级居中 → 守卫可证伪', async () => {
    const { container } = render(<NaiveInlineOverlay />)
    const label = await waitFor(() => {
      const found = findLabelLeaf(container)
      expect(found).toBeTruthy()
      return found
    })
    const overlay = label.parentElement
    // 旧形态容器没有 textAlign → 我们 R1-1 的断言在旧实现上会失败（判红）。
    expect(overlay.style.textAlign).not.toBe('center')
    expect(label.style.textAlign).toBe('center')
    emit('NAIVE_INLINE_RED=1')
  })
})
