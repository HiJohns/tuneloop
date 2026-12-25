// #3369 R1/R2：H5 批量结算「滚动容器契约 + 新地址表单可达可输入 + 留白实测接线」，
// 以及 weapp 副本同交互等价（只读出，不灌值）。
//
// 缺陷（H5 确认支付页）：生产由 Vite 打包，`@tarojs/components` 别名到 `src/taro-shim.js`，
// `ScrollView` 即普通 `div`（`scrollY` / `showScrollbar` 不生效）；根层 `h-screen … overflow-hidden`
// 把内容裁掉 → 点「+ 使用新地址」后填完省/市/区，无法填写「详细地址」「邮编」。
//
// 修复口径：批量结算滚动容器必须显式 `flex: '1 1 0%'` + `minHeight: 0` + `overflowY: 'auto'`，
// 底部留白 = `computeBarClearance({ measuredHeight: 底栏 offsetHeight, fallback: 144 })`
// 写入容器 `paddingBottom`（`pb-36` 类名保留为下限/兜底）。
//
// jsdom 不做布局：本用例断言的是**可滚动所需的显式契约**、**留白接线**（注入 offsetHeight →
// 内联 paddingBottom）与**可输入行为**，并用负例证明守卫可证伪；像素观感走验收人力回执（D9）。
import { describe, it, expect, afterEach, beforeEach } from 'vitest'
import { fireEvent, screen, waitFor, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { captureRender } from './harness'
import { customerToken } from './mock-platform'

// setup.js 会 mock `console.log`，token 一律走 stdout。
const emit = (line) => process.stdout.write(`${line}\n`)

const SCROLL_TESTID = 'checkout-batch-scroll'
const BAR_TESTID = 'checkout-batch-bar'

const ORIG_OFFSET_HEIGHT = Object.getOwnPropertyDescriptor(HTMLElement.prototype, 'offsetHeight')

// jsdom 的 offsetHeight 恒 0：按需把 `[data-testid="checkout-batch-bar"]` 的实测高注入，
// 其余元素保持 0（其它元素不该被当成底栏）。afterEach 用原始 descriptor 还原。
function injectBarHeight(height) {
  Object.defineProperty(HTMLElement.prototype, 'offsetHeight', {
    configurable: true,
    get() {
      const tag = typeof this.getAttribute === 'function' ? this.getAttribute('data-testid') : null
      return tag === BAR_TESTID ? height : 0
    },
  })
}

function restoreBarHeight() {
  if (ORIG_OFFSET_HEIGHT) Object.defineProperty(HTMLElement.prototype, 'offsetHeight', ORIG_OFFSET_HEIGHT)
  else delete HTMLElement.prototype.offsetHeight
}

async function renderPage(entry, load) {
  window.history.replaceState({}, '', entry)
  const { default: Page } = await load()
  const errors = await captureRender(
    <MemoryRouter initialEntries={[entry]}>
      <Routes>
        <Route path="/checkout" element={<Page />} />
      </Routes>
    </MemoryRouter>
  )
  expect(errors, `fatal render errors:\n${errors.join('\n\n')}`).toEqual([])
}

const scrollEl = () => document.querySelector(`[data-testid="${SCROLL_TESTID}"]`)
const barEl = () => document.querySelector(`[data-testid="${BAR_TESTID}"]`)

const ZERO_RE = /^0(?:\.0+)?(?:%|px)?$/

function pxZero(value) {
  return ZERO_RE.test(String(value || '').trim())
}

function pxNumber(value) {
  const n = parseInt(String(value || ''), 10)
  return Number.isFinite(n) ? n : NaN
}

// 可滚动所需的显式契约：overflowY auto + flex-basis 0 + min-height 0。
// flex-basis 缺失时回退读内联 `flex` 的第三段（`1 1 0%`）。
function isScrollableContainer(el) {
  if (!el) return false
  const cs = getComputedStyle(el)
  const overflowY = cs.overflowY
  let flexBasis = cs.flexBasis
  if (!flexBasis || flexBasis === 'auto') {
    const parts = String(el.style.flex || '').trim().split(/\s+/)
    flexBasis = parts[2] || ''
  }
  let minHeight = cs.minHeight
  if (!minHeight || minHeight === 'auto') minHeight = el.style.minHeight || ''
  return overflowY === 'auto' && pxZero(flexBasis) && pxZero(minHeight)
}

const selectFirstOption = (select) => (select && select.options && select.options[0] ? select.options[0].textContent.trim() : '')

describe('h5-scroll-3369: batch scroll contract', () => {
  // #2964：确认订单页属顾客域，默认 token 是员工 → 必须显式顾客身份。
  beforeEach(() => {
    window.localStorage.setItem('token', customerToken())
    restoreBarHeight()
  })

  afterEach(() => {
    cleanup()
    restoreBarHeight()
  })

  it('h5-scroll-3369: 滚动容器三项显式契约 + `pb-36` 下限 + 根层定高裁剪', async () => {
    await renderPage('/checkout', () => import('../../src/pages/Checkout'))
    await screen.findByText('应付合计')

    const el = scrollEl()
    const present = el ? 1 : 0
    emit(`H5_SCROLL_PRESENT=${present}`)
    expect(present, '批量滚动容器必须带 data-testid').toBe(1)

    const cs = getComputedStyle(el)
    const overflowAuto = cs.overflowY === 'auto' ? 1 : 0
    emit(`H5_SCROLL_OVERFLOW_AUTO=${overflowAuto}`)
    expect(overflowAuto, `overflowY 必须显式为 auto（实际 ${cs.overflowY}）`).toBe(1)

    const basis = cs.flexBasis && cs.flexBasis !== 'auto' ? cs.flexBasis : String(el.style.flex || '').trim().split(/\s+/)[2]
    const flexBasisZero = pxZero(basis) ? 1 : 0
    emit(`H5_SCROLL_FLEX_BASIS_0=${flexBasisZero}`)
    expect(flexBasisZero, `flex-basis 必须为 0（实际 ${basis}）`).toBe(1)

    const minHeight = cs.minHeight && cs.minHeight !== 'auto' ? cs.minHeight : el.style.minHeight
    const minHeightZero = pxZero(minHeight) ? 1 : 0
    emit(`H5_SCROLL_MIN_HEIGHT_0=${minHeightZero}`)
    expect(minHeightZero, `min-height 必须为 0（实际 ${minHeight}）`).toBe(1)

    const keepsPb36 = String(el.className || '').split(/\s+/).includes('pb-36') ? 1 : 0
    emit(`H5_PADDING_CLASS_PB36=${keepsPb36}`)
    expect(keepsPb36, '`pb-36` 类名必须保留为下限/兜底').toBe(1)

    const parent = el.parentElement
    const rootBounded = parent && /h-screen/.test(parent.className || '') && /overflow-hidden/.test(parent.className || '') ? 1 : 0
    emit(`H5_ROOT_BOUNDED=${rootBounded}`)
    expect(rootBounded, '滚动容器的父层必须是 `h-screen` + `overflow-hidden` 的定高根层').toBe(1)
  })

  it('h5-scroll-3369: 无实测（offsetHeight=0）→ 留白保 144 下限', async () => {
    await renderPage('/checkout', () => import('../../src/pages/Checkout'))
    await screen.findByText('应付合计')

    const pad = pxNumber(scrollEl() && scrollEl().style.paddingBottom)
    const floor = pad >= 144 ? 1 : 0
    emit(`H5_PADDING_FLOOR_144=${floor}`)
    expect(floor, `无实测时内联 paddingBottom 必须 ≥ 144（实际 ${pad}）`).toBe(1)
  })

  it('h5-scroll-3369: 实测底栏 156 → 容器 paddingBottom = 172（接线级）', async () => {
    injectBarHeight(156)
    await renderPage('/checkout', () => import('../../src/pages/Checkout'))
    await screen.findByText('应付合计')

    await waitFor(() => expect(pxNumber(scrollEl() && scrollEl().style.paddingBottom)).toBe(172))
    const pad = pxNumber(scrollEl().style.paddingBottom)
    emit(`H5_PAD_WIRED_156=${pad}`)
    expect(pad, '实测 156 → 156 + 16 = 172').toBe(172)
  })

  it('h5-scroll-3369: 实测 100 → 不下穿 144 下限（不自行缩小余量）', async () => {
    injectBarHeight(100)
    await renderPage('/checkout', () => import('../../src/pages/Checkout'))
    await screen.findByText('应付合计')

    await waitFor(() => expect(pxNumber(scrollEl() && scrollEl().style.paddingBottom)).toBe(144))
    const pad = pxNumber(scrollEl().style.paddingBottom)
    const noShrink = pad >= 144 ? 1 : 0
    emit(`H5_PAD_NO_SHRINK=${noShrink}`)
    expect(noShrink, `实测 100 时留白必须保持下限 144（实际 ${pad}）`).toBe(1)
  })

  it('h5-scroll-3369: 新地址表单逐字段在场，且详细地址 / 邮编可输入', async () => {
    await renderPage('/checkout', () => import('../../src/pages/Checkout'))
    await screen.findByText('应付合计')
    await waitFor(() => expect(screen.queryByText('修改')).toBeTruthy(), { timeout: 5000 })

    fireEvent.click(screen.getByText('修改'))
    await waitFor(() => expect(screen.getByText('+ 新增地址')).toBeTruthy(), { timeout: 5000 })
    fireEvent.click(screen.getByText('+ 新增地址'))

    const recipient = await screen.findByPlaceholderText('姓名')
    const phone = screen.getByPlaceholderText('手机号')
    const initialSelects = Array.from(document.querySelectorAll('select'))
    expect(initialSelects.length).toBe(2)
    const province = initialSelects[0]
    const city = initialSelects[1]
    const detail = screen.getByPlaceholderText('详细地址')
    const postal = screen.getByPlaceholderText('邮编')

    emit(`H5_FIELD_RECIPIENT=${recipient ? 1 : 0}`)
    emit(`H5_FIELD_PHONE=${phone ? 1 : 0}`)
    emit(`H5_FIELD_PROVINCE=${province && selectFirstOption(province) === '省' ? 1 : 0}`)
    emit(`H5_FIELD_CITY=${city && selectFirstOption(city) === '市' ? 1 : 0}`)
    emit(`H5_FIELD_DETAIL=${detail ? 1 : 0}`)
    emit(`H5_FIELD_POSTAL=${postal ? 1 : 0}`)
    expect(recipient && phone && detail && postal, '新地址表单字段必须齐备').toBeTruthy()
    expect(selectFirstOption(province)).toBe('省')
    expect(selectFirstOption(city)).toBe('市')

    // #3558：未选到有区城市时不渲染「区」；普通省份选择省/市后第三框出现且首项为「区」
    fireEvent.change(province, { target: { value: '河北省' } })
    await waitFor(() => expect(document.querySelectorAll('select')[1].options.length).toBeGreaterThan(1))
    fireEvent.change(document.querySelectorAll('select')[1], { target: { value: '石家庄市' } })
    await waitFor(() => expect(document.querySelectorAll('select').length).toBe(3))
    const district = document.querySelectorAll('select')[2]
    emit(`H5_FIELD_DISTRICT=${district && selectFirstOption(district) === '区' ? 1 : 0}`)
    expect(selectFirstOption(district)).toBe('区')

    const container = scrollEl()
    const inScroll = Boolean(container)
      && detail.closest(`[data-testid="${SCROLL_TESTID}"]`) === container
      && postal.closest(`[data-testid="${SCROLL_TESTID}"]`) === container
    emit(`H5_DETAIL_IN_SCROLL=${inScroll ? 1 : 0}`)
    emit(`H5_POSTAL_IN_SCROLL=${inScroll ? 1 : 0}`)
    expect(inScroll, '详细地址 / 邮编必须是滚动容器的后代（否则滚不到）').toBe(true)

    fireEvent.change(detail, { target: { value: '幸福路 1 号 3 单元 501' } })
    fireEvent.change(postal, { target: { value: '100000' } })
    const detailEditable = detail.value === '幸福路 1 号 3 单元 501' ? 1 : 0
    const postalEditable = postal.value === '100000' ? 1 : 0
    emit(`H5_DETAIL_EDITABLE=${detailEditable}`)
    emit(`H5_POSTAL_EDITABLE=${postalEditable}`)
    expect(detailEditable, '详细地址必须可输入（受控值跟随）').toBe(1)
    expect(postalEditable, '邮编必须可输入（受控值跟随）').toBe(1)
  })

  it('h5-scroll-3369: 底栏在滚动容器之外（不被卷入滚动）', async () => {
    await renderPage('/checkout', () => import('../../src/pages/Checkout'))
    await screen.findByText('应付合计')

    const bar = barEl()
    const outside = bar && bar.closest(`[data-testid="${SCROLL_TESTID}"]`) === null ? 1 : 0
    emit(`H5_BAR_OUTSIDE_SCROLL=${outside}`)
    expect(outside, '底栏必须仍在滚动容器之外').toBe(1)
    expect(String(bar.textContent || '')).toContain('确认支付')
  })

  it('h5-scroll-3369: 守卫可证伪（缺 overflowY / 缺 minHeight:0 / 字段守卫）', async () => {
    const withoutOverflow = document.createElement('div')
    withoutOverflow.style.flex = '1 1 0%'
    withoutOverflow.style.minHeight = '0'
    withoutOverflow.style.overflowY = 'visible'
    document.body.appendChild(withoutOverflow)

    const withoutMinHeight = document.createElement('div')
    withoutMinHeight.style.flex = '1 1 0%'
    withoutMinHeight.style.minHeight = 'auto'
    withoutMinHeight.style.overflowY = 'auto'
    document.body.appendChild(withoutMinHeight)

    const noOverflowRed = isScrollableContainer(withoutOverflow) ? 0 : 1
    const noMinHeightRed = isScrollableContainer(withoutMinHeight) ? 0 : 1
    const fieldGuardRed = screen.queryByPlaceholderText('不存在的字段-3369') === null ? 1 : 0

    document.body.removeChild(withoutOverflow)
    document.body.removeChild(withoutMinHeight)

    emit(`H5_NO_OVERFLOW_RED=${noOverflowRed}`)
    emit(`H5_NO_MIN_HEIGHT_RED=${noMinHeightRed}`)
    emit(`H5_FIELD_GUARD_RED=${fieldGuardRed}`)
    expect(noOverflowRed, '缺 overflowY 的容器必须被判为不可滚动').toBe(1)
    expect(noMinHeightRed, '缺 min-height:0 的容器必须被判为不可滚动').toBe(1)
    expect(fieldGuardRed, '字段守卫必须能证明缺失字段不通过').toBe(1)
  })
})

describe('weapp-parity-3369: weapp copy equivalence', () => {
  beforeEach(() => {
    window.localStorage.setItem('token', customerToken())
    restoreBarHeight()
  })

  afterEach(() => {
    cleanup()
    restoreBarHeight()
  })

  it('weapp-parity-3369: spacer 在滚动内容末尾、底栏在外、逐字段在场、未选市无「区」', async () => {
    await renderPage('/checkout', () => import('../../src/pages-weapp/Checkout'))
    await screen.findByText('应付合计')
    emit('WEAPP_RENDER_EXIT=0')
    await waitFor(() => expect(screen.queryByText('修改')).toBeTruthy(), { timeout: 5000 })

    const container = scrollEl()
    const spacer = document.querySelector('[data-testid="checkout-batch-bottom-spacer"]')
    const spacerLast = container && spacer && container.lastElementChild === spacer ? 1 : 0
    emit(`WEAPP_BATCH_SPACER=${spacerLast}`)
    expect(spacerLast, '批量留白 spacer 必须存在且是滚动内容最后一个子节点').toBe(1)

    const bar = barEl()
    const barOutside = bar && bar.closest(`[data-testid="${SCROLL_TESTID}"]`) === null ? 1 : 0
    emit(`WEAPP_BAR_OUTSIDE_SCROLL=${barOutside}`)
    expect(barOutside, 'weapp 批量底栏必须在滚动容器之外').toBe(1)

    fireEvent.click(screen.getByText('修改'))
    await waitFor(() => expect(screen.getByText('+ 新增地址')).toBeTruthy(), { timeout: 5000 })
    fireEvent.click(screen.getByText('+ 新增地址'))

    const recipient = await screen.findByPlaceholderText('姓名')
    const phone = screen.getByPlaceholderText('手机号')
    const selects = Array.from(document.querySelectorAll('select'))
    const detail = screen.getByPlaceholderText('详细地址')
    const postal = screen.getByPlaceholderText('邮编')

    const provincePresent = selects[0] && String(selects[0].textContent || '').includes('省') ? 1 : 0
    const cityPresent = selects[1] && String(selects[1].textContent || '').includes('市') ? 1 : 0
    const districtAbsent = selects.length === 2 ? 1 : 0

    emit(`WEAPP_FIELD_RECIPIENT=${recipient ? 1 : 0}`)
    emit(`WEAPP_FIELD_PHONE=${phone ? 1 : 0}`)
    emit(`WEAPP_FIELD_PROVINCE=${provincePresent}`)
    emit(`WEAPP_FIELD_CITY=${cityPresent}`)
    emit(`WEAPP_FIELD_DETAIL=${detail ? 1 : 0}`)
    emit(`WEAPP_FIELD_POSTAL=${postal ? 1 : 0}`)
    emit(`WEAPP_DISTRICT_ABSENT_BEFORE_CITY=${districtAbsent}`)

    expect(recipient && phone && detail && postal, 'weapp 新地址表单字段必须齐备').toBeTruthy()
    expect(provincePresent, 'weapp 省 picker 必须存在').toBe(1)
    expect(cityPresent, 'weapp 市 picker 必须存在').toBe(1)
    expect(districtAbsent, '未选市时「区」picker 不应渲染（已登记结构差异）').toBe(1)
  })
})
