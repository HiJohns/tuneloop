// #3371 R1/R2：下单页「内容区底部留白」与「固定底栏实际高度」的联动契约。
//
// 缺陷（weapp 批量/单件结算页）：留白是常量（单件 176 / 批量 144），而底栏高度由
// 内容决定（合计行 + 协议文案换行行数 + 48px CTA）。320 宽时批量底栏 ≈ 156 > 144，
// 内容末尾永久停在底栏后面 → 「+ 使用新地址」与展开后的「详细地址 / 邮编」不可达。
//
// 修复口径（#2273 下限 + 运行时实测）：留白 = max(实测底栏高度 + 16, 176/144)。
// 本用例断言的是**联动契约与载体归属**（jsdom 不做布局，像素观感走验收人力回执 D9）：
//   - 批量：留白载体 = 滚动内容末尾的 spacer（不是 `scroll-view` 自身 padding）；
//   - 单件：留白载体 = 根容器 `paddingBottom`；
//   - 实测不可得 / 实测 0 → 保下限；实测 200 → 216 且恒大于底栏；
//   - 底栏仍在滚动容器之外，保持 `absolute + zIndex≥50`（批量）/ `fixed + bottom:0`（单件）；
//   - 「+ 使用新地址」可点，展开后的「详细地址」「邮编」是滚动容器的后代。
import { describe, it, expect, afterEach, beforeEach } from 'vitest'
import { fireEvent, screen, waitFor, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import Taro from '@tarojs/taro'
import { captureRender } from './harness'
import { customerToken } from './mock-platform'

// vitest 的 setup.js 会吞掉 console.log，token 一律走 stdout。
const emit = (line) => process.stdout.write(`${line}\n`)

const BAR_SELECTOR = {
  batch: '#checkout-batch-bar',
  single: '#checkout-single-bar',
}

// 临时给 Taro stub 注入 `createSelectorQuery`（smoke 环境默认没有该 API）。
// `select(sel).boundingClientRect(cb)` 回放注入的 height，`exec()` 立即执行。
function injectMeasure(heights) {
  Taro.createSelectorQuery = () => ({
    select(selector) {
      return {
        boundingClientRect(callback) {
          callback({ height: heights[selector] ?? 0 })
          return { exec() {} }
        },
      }
    },
  })
}

async function renderCheckout(entry, pattern, load) {
  window.history.replaceState({}, '', entry)
  const { default: Page } = await load()
  const errors = await captureRender(
    <MemoryRouter initialEntries={[entry]}>
      <Routes>
        <Route path={pattern} element={<Page />} />
      </Routes>
    </MemoryRouter>
  )
  expect(errors, `fatal render errors:\n${errors.join('\n\n')}`).toEqual([])
}

const spacerHeight = () => {
  const spacer = document.querySelector('[data-testid="checkout-batch-bottom-spacer"]')
  return spacer ? parseInt(spacer.style.height, 10) : NaN
}

describe('bottom-bar-3371: batch', () => {
  // #2964：确认订单页属顾客域，默认 token 是员工 → 必须显式顾客身份。
  beforeEach(() => {
    window.localStorage.setItem('token', customerToken())
  })
  afterEach(() => {
    cleanup()
    delete Taro.createSelectorQuery
  })

  it('无测量 API → 保 144 下限，且 spacer 是滚动容器最后一个子节点', async () => {
    await renderCheckout('/checkout', '/checkout', () => import('../../src/pages-weapp/Checkout'))
    await screen.findByText('应付合计')

    const scroll = document.querySelector('[data-testid="checkout-batch-scroll"]')
    expect(scroll, '批量滚动容器必须存在').toBeTruthy()
    const spacer = document.querySelector('[data-testid="checkout-batch-bottom-spacer"]')
    expect(spacer, '批量留白 spacer 必须存在').toBeTruthy()

    const height = spacerHeight()
    emit(`BATCH_FLOOR_CLEARANCE=${height}`)
    expect(height).toBe(144)

    const isLast = scroll.lastElementChild === spacer
    emit(`BATCH_SPACER_LAST_IN_SCROLL=${isLast ? 1 : 0}`)
    expect(isLast, 'spacer 必须是滚动内容的最后一个子节点（否则不抬高 scrollHeight）').toBe(true)
  })

  it('实测底栏 200 → spacer 216，且恒大于底栏高度', async () => {
    injectMeasure({ [BAR_SELECTOR.batch]: 200 })
    await renderCheckout('/checkout', '/checkout', () => import('../../src/pages-weapp/Checkout'))
    await screen.findByText('应付合计')

    await waitFor(() => expect(spacerHeight()).toBe(216))
    emit(`BATCH_MEASURED_CLEARANCE=${spacerHeight()}`)

    const exceeds = spacerHeight() > 200
    emit(`BATCH_CLEARANCE_EXCEEDS_BAR=${exceeds ? 1 : 0}`)
    expect(exceeds).toBe(true)
  })

  it('实测 0（不可用）→ 保 144 下限', async () => {
    injectMeasure({ [BAR_SELECTOR.batch]: 0 })
    await renderCheckout('/checkout', '/checkout', () => import('../../src/pages-weapp/Checkout'))
    await screen.findByText('应付合计')

    await waitFor(() => expect(spacerHeight()).toBe(144))
    const keepsFloor = spacerHeight() === 144
    emit(`BATCH_ZERO_MEASURE_KEEPS_FLOOR=${keepsFloor ? 1 : 0}`)
    expect(keepsFloor).toBe(true)
  })

  it('「修改」打开共享弹窗并新增地址，详细地址/邮编是滚动容器后代', async () => {
    await renderCheckout('/checkout', '/checkout', () => import('../../src/pages-weapp/Checkout'))
    await screen.findByText('应付合计')
    await waitFor(() => expect(screen.queryByText('修改')).toBeTruthy(), { timeout: 5000 })

    fireEvent.click(screen.getByText('修改'))
    await waitFor(() => expect(screen.getByText('+ 新增地址')).toBeTruthy(), { timeout: 5000 })
    fireEvent.click(screen.getByText('+ 新增地址'))
    const detail = await screen.findByPlaceholderText('详细地址')
    const postal = screen.getByPlaceholderText('邮编')
    expect(detail).toBeTruthy()
    expect(postal).toBeTruthy()
    emit('BATCH_NEW_ADDR_ENTRY=1')

    const inScroll = (el) => Boolean(el.closest('[data-testid="checkout-batch-scroll"]'))
    const bothInScroll = inScroll(detail) && inScroll(postal)
    emit(`BATCH_FORM_FIELDS_IN_SCROLL=${bothInScroll ? 1 : 0}`)
    expect(bothInScroll, '地址字段必须属于滚动内容（否则无法滚到）').toBe(true)
  })

  it('底栏在滚动容器之外，且保持 absolute + zIndex≥50（§1.5 结构契约）', async () => {
    await renderCheckout('/checkout', '/checkout', () => import('../../src/pages-weapp/Checkout'))
    await screen.findByText('应付合计')

    const bar = document.querySelector('[data-testid="checkout-batch-bar"]')
    expect(bar, '批量底栏必须存在').toBeTruthy()

    const outside = bar.closest('[data-testid="checkout-batch-scroll"]') === null
    emit(`BATCH_BAR_OUTSIDE_SCROLL=${outside ? 1 : 0}`)
    expect(outside).toBe(true)

    const pos = bar.style.position
    const z = parseInt(bar.style.zIndex, 10)
    const overlay = (pos === 'absolute' || pos === 'fixed') && Number.isFinite(z) && z >= 50
    emit(`BATCH_BAR_OVERLAY_SPEC=${overlay ? 1 : 0}`)
    expect(overlay, `底栏必须保持浮层（position=${pos}, zIndex=${z}）`).toBe(true)
  })
})

describe('bottom-bar-3371: single', () => {
  beforeEach(() => {
    window.localStorage.setItem('token', customerToken())
  })
  afterEach(() => {
    cleanup()
    delete Taro.createSelectorQuery
  })

  const root = () => document.querySelector('[data-testid="checkout-single-root"]')

  it('无测量 API → 根容器 paddingBottom 保 176 下限', async () => {
    await renderCheckout('/checkout?id=inst-1', '/checkout', () => import('../../src/pages-weapp/Checkout'))
    await screen.findByText('应付总额')

    expect(root(), '单件根容器必须存在').toBeTruthy()
    const padding = parseInt(root().style.paddingBottom, 10)
    emit(`SINGLE_FLOOR_CLEARANCE=${padding}`)
    expect(padding).toBe(176)

    emit(`SINGLE_ROOT_PADDING_APPLIED=${root().style.paddingBottom === '176px' ? 1 : 0}`)
    expect(root().style.paddingBottom).toBe('176px')
  })

  it('实测底栏 200 → 根容器 paddingBottom 216，且恒大于底栏高度', async () => {
    injectMeasure({ [BAR_SELECTOR.single]: 200 })
    await renderCheckout('/checkout?id=inst-1', '/checkout', () => import('../../src/pages-weapp/Checkout'))
    await screen.findByText('应付总额')

    await waitFor(() => expect(parseInt(root().style.paddingBottom, 10)).toBe(216))
    const padding = parseInt(root().style.paddingBottom, 10)
    emit(`SINGLE_MEASURED_CLEARANCE=${padding}`)

    const exceeds = padding > 200
    emit(`SINGLE_CLEARANCE_EXCEEDS_BAR=${exceeds ? 1 : 0}`)
    expect(exceeds).toBe(true)
  })

  it('实测 0（不可用）→ 保 176 下限', async () => {
    injectMeasure({ [BAR_SELECTOR.single]: 0 })
    await renderCheckout('/checkout?id=inst-1', '/checkout', () => import('../../src/pages-weapp/Checkout'))
    await screen.findByText('应付总额')

    await waitFor(() => expect(parseInt(root().style.paddingBottom, 10)).toBe(176))
    const keepsFloor = parseInt(root().style.paddingBottom, 10) === 176
    emit(`SINGLE_ZERO_MEASURE_KEEPS_FLOOR=${keepsFloor ? 1 : 0}`)
    expect(keepsFloor).toBe(true)
  })

  it('「修改」打开共享弹窗并新增地址，详细地址/邮编在场', async () => {
    await renderCheckout('/checkout?id=inst-1', '/checkout', () => import('../../src/pages-weapp/Checkout'))
    await screen.findByText('应付总额')
    await waitFor(() => expect(screen.queryByText('修改')).toBeTruthy(), { timeout: 5000 })

    fireEvent.click(screen.getByText('修改'))
    await waitFor(() => expect(screen.getByText('+ 新增地址')).toBeTruthy(), { timeout: 5000 })
    fireEvent.click(screen.getByText('+ 新增地址'))
    const detail = await screen.findByPlaceholderText('详细地址')
    const postal = screen.getByPlaceholderText('邮编')
    const present = Boolean(detail) && Boolean(postal)
    emit(`SINGLE_FORM_FIELDS=${present ? 1 : 0}`)
    expect(present).toBe(true)
  })

  it('底栏保持 fixed + bottom:0（§1.5 结构契约）', async () => {
    await renderCheckout('/checkout?id=inst-1', '/checkout', () => import('../../src/pages-weapp/Checkout'))
    await screen.findByText('应付总额')

    const bar = document.querySelector('[data-testid="checkout-single-bar"]')
    expect(bar, '单件底栏必须存在').toBeTruthy()
    const fixed = bar.style.position === 'fixed' && bar.style.bottom === '0px'
    emit(`SINGLE_BAR_FIXED_SPEC=${fixed ? 1 : 0}`)
    expect(fixed, `底栏必须 fixed bottom:0（position=${bar.style.position}, bottom=${bar.style.bottom}）`).toBe(true)
  })
})
