// #2837 R2：`VerifyWarningBar` 的 weapp 内联边框静默失效回归（H5 platform，jsdom 真实渲染）。
//
// 根因（#2834）：内联 style 只写 `borderWidth` + `borderColor` 时 `border-style`
// 仍是 CSS 初始值 `none`；H5 靠 Tailwind preflight 的 reset 才看得见，weapp 没有
// 该 reset → 警告条失去描边。本用例断言补丁后边框真实渲染，且底色/文案**未被顺带改动**。
//
// 证据 token 走 process.stdout（page-smoke 的 setup 已 mock console.log）。
// 颜色断言一律经 DOM 归一化，不硬编码 rgb() 字面量（D9 口径同 #2735）。
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, cleanup } from '@testing-library/react'
import VerifyWarningBar from '../../src/components/VerifyWarningBar'

vi.mock('../../src/platform', () => ({ env: { isMiniProgram: false } }))

const emit = (token) => process.stdout.write(`${token}\n`)

const norm = (color) => {
  const d = document.createElement('div')
  d.style.color = color
  return d.style.color
}

afterEach(() => {
  cleanup()
})

describe('VerifyWarningBar inline border (#2837)', () => {
  it('TestVerifyWarningBarRejected_2837 renders a solid 1px #fecaca border and keeps the rejected palette', () => {
    const { container } = render(<VerifyWarningBar status="rejected" />)
    const bar = container.firstChild
    expect(bar).toBeTruthy()

    const style = bar.style
    expect(style.borderStyle).toBe('solid')
    emit(`BORDER_STYLE=${style.borderStyle}`)
    expect(style.borderWidth).toBe('1px')
    emit(`BORDER_WIDTH=${style.borderWidth}`)
    expect(style.borderColor).toBe(norm('#fecaca'))
    emit('REJECTED_BORDER_COLOR=#fecaca')

    // 底色 / 文案不变（只允许新增 borderStyle，D1）。
    expect(style.backgroundColor).toBe(norm('#fef2f2'))
    expect(bar.textContent).toContain('重新采集')
    emit('BACKGROUND_KEPT=1')
  })

  it('TestVerifyWarningBarDefault_2837 renders a solid 1px #fde68a border for the not-yet-verified state', () => {
    const { container } = render(<VerifyWarningBar />)
    const bar = container.firstChild
    expect(bar).toBeTruthy()

    const style = bar.style
    expect(style.borderStyle).toBe('solid')
    expect(style.borderWidth).toBe('1px')
    expect(style.borderColor).toBe(norm('#fde68a'))
    emit('DEFAULT_BORDER_COLOR=#fde68a')
    expect(style.backgroundColor).toBe(norm('#fffbeb'))
  })

  it('TestNaiveInlineBorder_2837 proves the pre-fix form (no borderStyle) is not solid', () => {
    // 自证伪：同一组 width/color 但去掉 borderStyle 时，浏览器/weapp 的初始值即 `none`。
    const { container } = render(
      <div style={{ borderWidth: 1, borderColor: '#fecaca', backgroundColor: '#fef2f2' }}>naive</div>,
    )
    const naive = container.firstChild
    expect(naive.style.borderWidth).toBe('1px')
    expect(naive.style.borderStyle).not.toBe('solid')
    expect(naive.style.borderStyle === '' || naive.style.borderStyle === 'none').toBe(true)
    emit('NAIVE_NO_BORDER_STYLE_RED=1')
  })
})
