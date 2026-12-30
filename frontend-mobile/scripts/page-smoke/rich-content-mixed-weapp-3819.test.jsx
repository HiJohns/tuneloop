// #3819 R1 (weapp platform mock): RichContent keeps same-paragraph text and
// calls platform previewImage({ urls, current }) on tap.
import { appendFileSync } from 'node:fs'
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, fireEvent, cleanup } from '@testing-library/react'

vi.mock('../../src/platform', async () => {
  const actual = await import('../../src/platform/index.weapp')
  return { ...actual, previewImage: vi.fn() }
})

import * as platform from '../../src/platform'
import RichContent from '../../src/components/RichContent'

const emit = (line) => {
  process.stdout.write(`${line}\n`)
  const target = typeof process !== 'undefined' && process.env ? process.env.VERIFY_TOKEN_FILE : ''
  if (target) {
    try { appendFileSync(target, `${line}\n`) } catch { /* evidence mirror is best-effort */ }
  }
}

const MIXED_HTML = '<p>AAA <img src="/uploads/media/1798589543684798574_3236430e.webp">33光标测试 BBB</p>'
const ORIGIN = 'https://wx.example.test'
const NORMALIZED = `${ORIGIN}/uploads/media/1798589543684798574_3236430e.webp`

afterEach(() => {
  cleanup()
  vi.clearAllMocks()
})

describe('#3819 MIXED RICH CONTENT WEAPP', () => {
  it('renders text around image and forwards previewImage({ urls, current })', () => {
    const { container } = render(<RichContent html={MIXED_HTML} origin={ORIGIN} />)
    const text = String(document.body.textContent || '')
    const visible = text.includes('AAA') && text.includes('33光标测试 BBB')
      && text.indexOf('AAA') < text.indexOf('33光标测试 BBB')
    emit(`R1_WEAPP_TEXT_VISIBLE=${visible ? 1 : 0}`)
    expect(visible).toBe(true)

    const img = container.querySelector('img')
    expect(img).toBeTruthy()
    expect(img.getAttribute('src')).toBe(NORMALIZED)
    fireEvent.click(img)

    const spy = platform.previewImage
    const called = spy.mock.calls.length === 1
      && spy.mock.calls[0][0]
      && Array.isArray(spy.mock.calls[0][0].urls)
      && spy.mock.calls[0][0].urls.length === 1
      && spy.mock.calls[0][0].urls[0] === NORMALIZED
      && spy.mock.calls[0][0].current === NORMALIZED
    emit(`R1_WEAPP_PREVIEW_CALLED=${called ? 1 : 0}`)
    expect(called).toBe(true)
  })
})
