// #3372 R1：H5 `ScrollView` 的触底事件契约（taro-shim 组件）。
//
// 背景：H5 构建把 `@tarojs/components` alias 到 `src/taro-shim.js`，修前
// `ScrollView = 'div'`（字符串）→ Taro 的 `onScrollToLower` 不是 React 已知事件，
// 列表页「触底加载下一页」0 触发。修复后 ScrollView 是 forwardRef 组件，用
// `onScroll` + 距底 <= `lowerThreshold`（默认 50，同 weapp）合成 `onScrollToLower`。
//
// 本文件只用 jsdom 真实 `render(` + `fireEvent.scroll`，度量用
// `Object.defineProperty` 注入（jsdom 不布局，clientHeight/scrollHeight 恒 0）。
// 机器可判定 token 逐条对齐计划 `## Evidence Contract` R1 行：
//   WRAPPER_BOTTOM_FIRE / WRAPPER_FAR_NO_FIRE / WRAPPER_THRESHOLD_DEFAULT /
//   WRAPPER_THRESHOLD_PROP / WRAPPER_DEDUPE / WRAPPER_REF_DOM /
//   WRAPPER_PROPS_STRIPPED / WRAPPER_USER_ONSCROLL / WRAPPER_UNMEASURABLE
import { appendFileSync } from 'node:fs'
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, fireEvent, cleanup } from '@testing-library/react'
import { createRef } from 'react'

import { ScrollView } from '../../src/taro-shim'

// setup.js 屏蔽了 console.log；token 走 stdout 供 scripts/verify-3372.sh 采集。
// token 唯一源是计划合同；stdout 与 $VERIFY_TOKEN_FILE 双写（并行用例可能交错）。
const emit = (line) => {
  process.stdout.write(`${line}\n`)
  const target = typeof process !== 'undefined' && process.env ? process.env.VERIFY_TOKEN_FILE : ''
  if (target) {
    try { appendFileSync(target, `${line}\n`) } catch { /* evidence mirror is best-effort */ }
  }
}

// 度量注入：jsdom 不布局，必须显式给出 scrollTop / clientHeight / scrollHeight。
const setMetrics = (el, { scrollTop = 0, clientHeight = 0, scrollHeight = 0 } = {}) => {
  Object.defineProperty(el, 'clientHeight', { value: clientHeight, configurable: true })
  Object.defineProperty(el, 'scrollHeight', { value: scrollHeight, configurable: true })
  el.scrollTop = scrollTop
}

const scrollContainer = (container) => container.querySelector('[data-scroll-y]')

afterEach(() => cleanup())

describe('#3372 R1 — ScrollView 触底合成', () => {
  it('触底（距底 <= 默认 50）恰好回调一次', () => {
    const onScrollToLower = vi.fn()
    const { container } = render(
      <ScrollView scrollY onScrollToLower={onScrollToLower}>child</ScrollView>,
    )
    const el = scrollContainer(container)
    setMetrics(el, { scrollTop: 600, clientHeight: 600, scrollHeight: 1200 })
    fireEvent.scroll(el)
    const calls = onScrollToLower.mock.calls.length
    emit(`WRAPPER_BOTTOM_FIRE=${calls === 1 ? 1 : calls}`)
    expect(calls).toBe(1)
    expect(el.textContent).toContain('child')
  })

  it('远离底部（距底 600）不回调', () => {
    const onScrollToLower = vi.fn()
    const { container } = render(
      <ScrollView scrollY onScrollToLower={onScrollToLower}>child</ScrollView>,
    )
    const el = scrollContainer(container)
    setMetrics(el, { scrollTop: 0, clientHeight: 600, scrollHeight: 1200 })
    fireEvent.scroll(el)
    const calls = onScrollToLower.mock.calls.length
    emit(`WRAPPER_FAR_NO_FIRE=${calls === 0 ? 1 : 0}`)
    expect(calls).toBe(0)
  })

  it('默认阈值边界：距离 60px（>50）不回调', () => {
    const onScrollToLower = vi.fn()
    const { container } = render(
      <ScrollView scrollY onScrollToLower={onScrollToLower}>child</ScrollView>,
    )
    const el = scrollContainer(container)
    setMetrics(el, { scrollTop: 540, clientHeight: 600, scrollHeight: 1200 })
    fireEvent.scroll(el)
    const calls = onScrollToLower.mock.calls.length
    emit(`WRAPPER_THRESHOLD_DEFAULT=${calls === 0 ? 1 : 0}`)
    expect(calls).toBe(0)
  })

  it('lowerThreshold prop 优先：同一位置（距离 60px）+ 100 → 回调', () => {
    const onScrollToLower = vi.fn()
    const { container } = render(
      <ScrollView scrollY lowerThreshold={100} onScrollToLower={onScrollToLower}>child</ScrollView>,
    )
    const el = scrollContainer(container)
    setMetrics(el, { scrollTop: 540, clientHeight: 600, scrollHeight: 1200 })
    fireEvent.scroll(el)
    const calls = onScrollToLower.mock.calls.length
    emit(`WRAPPER_THRESHOLD_PROP=${calls === 1 ? 1 : 0}`)
    expect(calls).toBe(1)
  })

  it('同位置去重：同一三元组两次事件只 1 次；内容增长后新位置再 1 次', () => {
    const onScrollToLower = vi.fn()
    const { container } = render(
      <ScrollView scrollY onScrollToLower={onScrollToLower}>child</ScrollView>,
    )
    const el = scrollContainer(container)
    setMetrics(el, { scrollTop: 600, clientHeight: 600, scrollHeight: 1200 })
    fireEvent.scroll(el)
    fireEvent.scroll(el)
    const afterSamePosition = onScrollToLower.mock.calls.length
    setMetrics(el, { scrollTop: 1800, clientHeight: 600, scrollHeight: 2400 })
    fireEvent.scroll(el)
    const total = onScrollToLower.mock.calls.length
    emit(`WRAPPER_DEDUPE=${afterSamePosition === 1 && total === 2 ? 1 : 0}`)
    expect(afterSamePosition).toBe(1)
    expect(total).toBe(2)
  })

  it('ref 转发到真实 div，且带 data-scroll-y 定位标记', () => {
    const ref = createRef()
    const { container } = render(
      <ScrollView scrollY ref={ref} onScrollToLower={vi.fn()}>child</ScrollView>,
    )
    const el = scrollContainer(container)
    const ok = Boolean(ref.current) && ref.current === el
      && ref.current.tagName === 'DIV'
      && ref.current.getAttribute('data-scroll-y') === '1'
    emit(`WRAPPER_REF_DOM=${ok ? 1 : 0}`)
    expect(ok).toBe(true)
  })

  it('Taro 专有 props 不外泄到 DOM（scrolly / enablebacktotop / showscrollbar）', () => {
    const { container } = render(
      <ScrollView
        scrollY
        enhanced
        enableBackToTop
        showScrollbar
        lowerThreshold={50}
        onScrollToLower={vi.fn()}
      >
        child
      </ScrollView>,
    )
    const el = scrollContainer(container)
    const leaked = ['scrolly', 'enablebacktotop', 'showscrollbar']
      .filter((name) => el.hasAttribute(name))
    emit(`WRAPPER_PROPS_STRIPPED=${leaked.length === 0 ? 1 : 0}`)
    expect(leaked).toEqual([])
  })

  it('调用方 onScroll 仍被调用一次，且拿到同一事件（首页依赖）', () => {
    const onScroll = vi.fn()
    const { container } = render(
      <ScrollView scrollY onScroll={onScroll} onScrollToLower={vi.fn()}>child</ScrollView>,
    )
    const el = scrollContainer(container)
    setMetrics(el, { scrollTop: 600, clientHeight: 600, scrollHeight: 1200 })
    fireEvent.scroll(el)
    const calls = onScroll.mock.calls.length
    const event = onScroll.mock.calls[0] && onScroll.mock.calls[0][0]
    const ok = calls === 1 && Boolean(event) && (event.currentTarget === el || event.target === el)
    emit(`WRAPPER_USER_ONSCROLL=${ok ? 1 : 0}`)
    expect(ok).toBe(true)
  })

  it('不可测量（scrollHeight = 0）不回调', () => {
    const onScrollToLower = vi.fn()
    const { container } = render(
      <ScrollView scrollY onScrollToLower={onScrollToLower}>child</ScrollView>,
    )
    const el = scrollContainer(container)
    setMetrics(el, { scrollTop: 0, clientHeight: 600, scrollHeight: 0 })
    fireEvent.scroll(el)
    const calls = onScrollToLower.mock.calls.length
    emit(`WRAPPER_UNMEASURABLE=${calls === 0 ? 1 : 0}`)
    expect(calls).toBe(0)
  })
})
