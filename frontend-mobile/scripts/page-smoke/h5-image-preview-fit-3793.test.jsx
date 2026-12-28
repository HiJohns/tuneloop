// #3793 R1：H5 图片预览按视口等比缩放（宽图 max-width / 高图 max-height）。
//
// 断言：
//   * 点击打开覆盖层：fixed + flex 居中且 z-index 9999；
//   * wide 图 max-width:100vw / max-height:100vh / width/height:auto / object-fit:contain；
//   * 触发 load 后不写入 natural px 宽高（负例：旧实现写入 4000px/1000px）；
//   * tall 图 load 后仍受 100vh 约束且保持 auto 宽高；
//   * 多图 preview-next/preview-prev 切换后重新适配、计数 1 / 2 ↔ 2 / 2；
//   * 关闭按钮 ✕ 与 prev/next/counter 控件保留且关闭后移除覆盖层。
//
// token 同时写入 stdout 与 VERIFY_TOKEN_FILE（contract 唯一源 docs/evidence/3793/plan.md）。
import { appendFileSync } from 'node:fs'
import { describe, it, expect, afterEach } from 'vitest'
import { render, fireEvent, screen, cleanup } from '@testing-library/react'
import { previewImage } from '../../src/platform/browser'

const emit = (line) => {
  process.stdout.write(`${line}\n`)
  const target = typeof process !== 'undefined' && process.env ? process.env.VERIFY_TOKEN_FILE : ''
  if (target) {
    try { appendFileSync(target, `${line}\n`) } catch { /* evidence mirror is best-effort */ }
  }
}

const WIDE = '/uploads/media/wide.jpg'
const TALL = '/uploads/media/tall.jpg'

const previewOverlays = () => Array.from(document.body.querySelectorAll('div'))
  .filter((d) => d.style && d.style.zIndex === '9999')
const clearPreviewOverlays = () => previewOverlays().forEach((d) => d.remove())
const previewOverlay = () => previewOverlays()[0]
const previewImg = () => document.body.querySelector('[data-testid="preview-image"]')
const closeBtnOf = (overlay) => Array.from(overlay.children).find((el) => el.textContent === '✕')

const Harness = () => (
  <div>
    <button type="button" data-testid="open-wide" onClick={() => previewImage({ urls: [WIDE], current: WIDE })}>
      wide
    </button>
    <button type="button" data-testid="open-tall" onClick={() => previewImage({ urls: [TALL], current: TALL })}>
      tall
    </button>
    <button type="button" data-testid="open-multi" onClick={() => previewImage({ urls: [WIDE, TALL], current: WIDE })}>
      multi
    </button>
  </div>
)

const fitCssOk = (img) => img
  && img.style.maxWidth === '100vw'
  && img.style.maxHeight === '100vh'
  && img.style.width === 'auto'
  && img.style.height === 'auto'

afterEach(() => {
  cleanup()
  clearPreviewOverlays()
})

describe('#3793 PREVIEW FIT', () => {
  it('视口等比适配、load 不写自然尺寸、多图切换重新适配与控件保留', () => {
    render(<Harness />)

    // 1) 宽图打开：覆盖层 fixed + flex 居中 + z-index 9999；img 视口约束样式
    fireEvent.click(screen.getByTestId('open-wide'))
    expect(previewOverlays().length).toBe(1)
    const overlay = previewOverlay()
    const centeredOk = overlay.style.position === 'fixed'
      && overlay.style.display === 'flex'
      && overlay.style.alignItems === 'center'
      && overlay.style.justifyContent === 'center'
      && overlay.style.zIndex === '9999'
    emit(`R1_CENTERED_FLEX=${centeredOk ? 1 : 0}`)
    expect(centeredOk).toBe(true)

    const wideImg = previewImg()
    expect(wideImg).toBeTruthy()
    expect(wideImg.getAttribute('src')).toBe(WIDE)
    const wideMaxOk = fitCssOk(wideImg)
      && wideImg.style.display === 'block'
      && wideImg.style.objectFit === 'contain'
    emit(`R1_WIDE_MAX_WIDTH=${wideMaxOk ? 1 : 0}`)
    expect(wideMaxOk).toBe(true)

    // 2) 负例：宽图触发 load 后不得写成自然像素宽高（旧实现会变 4000px/1000px）
    Object.defineProperty(wideImg, 'naturalWidth', { value: 4000, configurable: true })
    Object.defineProperty(wideImg, 'naturalHeight', { value: 1000, configurable: true })
    wideImg.dispatchEvent(new Event('load'))
    const wideNoNaturalPx = wideImg.style.width === 'auto'
      && wideImg.style.height === 'auto'
      && wideImg.style.width !== '4000px'
      && wideImg.style.height !== '1000px'
      && fitCssOk(wideImg)
    expect(wideNoNaturalPx).toBe(true)

    // 3) 关闭覆盖层后打开高图：load 后仍保持 max-height:100vh 且无自然 px
    const wideClose = closeBtnOf(overlay)
    expect(wideClose).toBeTruthy()
    fireEvent.click(wideClose)
    expect(previewOverlays().length).toBe(0)

    fireEvent.click(screen.getByTestId('open-tall'))
    expect(previewOverlays().length).toBe(1)
    const tallOverlay = previewOverlay()
    const tallImg = previewImg()
    expect(tallImg.getAttribute('src')).toBe(TALL)
    Object.defineProperty(tallImg, 'naturalWidth', { value: 800, configurable: true })
    Object.defineProperty(tallImg, 'naturalHeight', { value: 4000, configurable: true })
    tallImg.dispatchEvent(new Event('load'))
    const tallMaxOk = fitCssOk(tallImg)
      && tallImg.style.maxHeight === '100vh'
      && tallImg.style.maxWidth === '100vw'
    emit(`R1_TALL_MAX_HEIGHT=${tallMaxOk ? 1 : 0}`)
    expect(tallMaxOk).toBe(true)

    const tallNoNaturalPx = tallImg.style.width === 'auto'
      && tallImg.style.height === 'auto'
      && tallImg.style.height !== '4000px'
      && fitCssOk(tallImg)
    emit(`R1_NO_NATURAL_PX=${wideNoNaturalPx && tallNoNaturalPx ? 1 : 0}`)
    expect(wideNoNaturalPx && tallNoNaturalPx).toBe(true)

    fireEvent.click(closeBtnOf(tallOverlay))
    expect(previewOverlays().length).toBe(0)

    // 4) 多图：计数 1 / 2 → next 切图并保持适配样式 → prev 回到首图
    fireEvent.click(screen.getByTestId('open-multi'))
    expect(previewOverlays().length).toBe(1)
    const multiOverlay = previewOverlay()
    const counter = () => document.body.querySelector('[data-testid="preview-counter"]')
    const nextBtn = () => document.body.querySelector('[data-testid="preview-next"]')
    const prevBtn = () => document.body.querySelector('[data-testid="preview-prev"]')
    expect(counter().textContent).toBe('1 / 2')
    expect(previewImg().getAttribute('src')).toBe(WIDE)

    fireEvent.click(nextBtn())
    const nextOk = previewImg().getAttribute('src') === TALL
      && counter().textContent === '2 / 2'
      && fitCssOk(previewImg())
    fireEvent.click(prevBtn())
    const prevOk = previewImg().getAttribute('src') === WIDE
      && counter().textContent === '1 / 2'
      && fitCssOk(previewImg())
    emit(`R1_MULTI_REFIT=${nextOk && prevOk ? 1 : 0}`)
    expect(nextOk && prevOk).toBe(true)

    // 控件保留：prev/next/counter/关闭 ✕ 均存在，关闭后覆盖层移除
    const closeBtn = closeBtnOf(multiOverlay)
    const controlsOk = Boolean(nextBtn())
      && Boolean(prevBtn())
      && Boolean(counter())
      && Boolean(closeBtn)
    if (closeBtn) fireEvent.click(closeBtn)
    const closedOk = previewOverlays().length === 0
    emit(`R1_CONTROLS_PRESERVED=${controlsOk && closedOk ? 1 : 0}`)
    expect(controlsOk && closedOk).toBe(true)
  })
})
