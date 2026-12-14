// #3381 R1：H5 横向 ScrollView（scrollX）的 overflow 契约（组件级 jsdom `render(`）。
//
// 为什么需要它：`scrollX` 在 H5 的 div 上不是已知属性（`src/taro-shim.js` 把
// `ScrollView` 映射成 forwardRef 组件后同样剥离 Taro 专有 props），容器没有
// `overflow-x` 契约时，`flex` + `whitespace-nowrap` 的 chips 溢出并撑宽整页。
// 本用例只断言**契约形状**（jsdom 无布局引擎，页面宽度/滚动量的布局结论只由
// `scripts/verify-3381-layout.mjs` 的真实 Chromium 证据承担，见计划 D8）。
//
// 三态夹具：
//   * 横向 `scrollX`：overflowX/overflowY/webkit/maxWidth + 调用方 style 合并
//   * 纵向 `scrollY`：不得注入横向契约（纵向 overflow 归 #3370）
//   * 调用方显式 `overflowX`：契约在前、调用方在后，显式值是最终值
//
// 证据 token 走 process.stdout（page-smoke 的 setup 已 mock console.log）。
import { describe, it, expect, afterEach } from 'vitest'
import { render, cleanup } from '@testing-library/react'
import { ScrollView } from '../../src/taro-shim'

const emit = (token) => process.stdout.write(`${token}\n`)

afterEach(() => {
  cleanup()
})

const renderScrollView = (props, children = <span>chips</span>) => {
  const { container } = render(<ScrollView {...props}>{children}</ScrollView>)
  const el = container.firstElementChild
  expect(el).toBeTruthy()
  return el
}

describe('#3381 H5 ScrollView 横向 overflow 契约', () => {
  it('scrollX 注入横向契约，且不丢失调用方 style / 不把 Taro 专有 props 落到 DOM', () => {
    const el = renderScrollView({ scrollX: true, style: { padding: 8 }, enhanced: true, showScrollbar: false })

    expect(el.style.overflowX).toBe('auto')
    expect(el.style.overflowY).toBe('hidden')
    expect(el.style.webkitOverflowScrolling).toBe('touch')
    expect(el.style.maxWidth).toBe('100%')
    expect(el.style.padding).toBe('8px')

    expect(el.getAttribute('data-scroll-x')).toBe('1')
    expect(el.getAttribute('scrollx')).toBeNull()
    expect(el.getAttribute('enhanced')).toBeNull()
    expect(el.getAttribute('showscrollbar')).toBeNull()
    expect(el.getAttribute('data-scroll-y')).toBeNull()
  })

  it('scrollY（纵向）不受横向契约影响，保持既有纵向语义', () => {
    const el = renderScrollView({ scrollY: true, style: { flex: '1 1 0%', minHeight: 0 } })

    expect(el.getAttribute('data-scroll-y')).toBe('1')
    expect(el.getAttribute('data-scroll-x')).toBeNull()
    expect(el.style.overflowX).toBe('')
    expect(el.style.maxWidth).not.toBe('100%')
    expect(el.style.flex).toBe('1 1 0%')
  })

  it('调用方显式 overflowX 覆盖契约（契约在前、调用方在后）', () => {
    const el = renderScrollView({ scrollX: true, style: { overflowX: 'scroll' } })

    expect(el.style.overflowX).toBe('scroll')
    // 其余契约项仍生效，证明是合并而不是整块替换。
    expect(el.style.overflowY).toBe('hidden')
    expect(el.style.maxWidth).toBe('100%')
  })

  it('无 scrollX / scrollY 的普通 ScrollView 不注入任何 overflow 契约', () => {
    const el = renderScrollView({ className: 'px-4 py-2' })

    expect(el.className).toBe('px-4 py-2')
    expect(el.style.overflowX).toBe('')
    expect(el.style.overflowY).toBe('')
    expect(el.style.maxWidth).toBe('')
  })

  it('证据 token（R1 合同行）', () => {
    const horizontal = renderScrollView({ scrollX: true, style: { padding: 8 } })
    const coverageX = horizontal.style.overflowX === 'auto'
      && horizontal.style.webkitOverflowScrolling === 'touch'
      && horizontal.style.maxWidth === '100%'
    const coverageY = horizontal.style.overflowY === 'hidden'

    cleanup()

    const vertical = renderScrollView({ scrollY: true, style: { flex: '1 1 0%' } })
    const verticalNeutral = vertical.style.overflowX === ''
      && vertical.style.overflowY === ''
      && vertical.style.maxWidth !== '100%'

    cleanup()

    const merged = renderScrollView({ scrollX: true, style: { padding: 8, overflowX: 'scroll' } })
    const styleMerged = merged.style.padding === '8px'
      && merged.style.overflowX === 'scroll'
      && merged.style.overflowY === 'hidden'

    cleanup()

    const marked = renderScrollView({ scrollX: true, enhanced: true, showScrollbar: false })
    const marker = marked.getAttribute('data-scroll-x') === '1'
      && marked.getAttribute('scrollx') === null
      && marked.getAttribute('enhanced') === null
      && marked.getAttribute('showscrollbar') === null

    emit(`WRAPPER_SCROLLX_OVERFLOWX=${coverageX ? 1 : 0}`)
    emit(`WRAPPER_SCROLLX_OVERFLOWY=${coverageY ? 1 : 0}`)
    emit(`WRAPPER_SCROLLY_UNAFFECTED=${verticalNeutral ? 1 : 0}`)
    emit(`WRAPPER_STYLE_MERGED=${styleMerged ? 1 : 0}`)
    emit(`WRAPPER_MARKER=${marker ? 1 : 0}`)

    expect(coverageX).toBe(true)
    expect(coverageY).toBe(true)
    expect(verticalNeutral).toBe(true)
    expect(styleMerged).toBe(true)
    expect(marker).toBe(true)
  })
})
