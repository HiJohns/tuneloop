// #3819 R1 (H5): RichContent keeps text when an <img> shares a <p> with text.
// Real render( + fireEvent + screen/DOM assertions; tokens mirror the plan contract.
import { appendFileSync } from 'node:fs'
import { describe, it, expect, afterEach } from 'vitest'
import { render, fireEvent, screen, cleanup } from '@testing-library/react'
import RichContent from '../../src/components/RichContent'
import { splitRichTextImages } from '../../src/utils/content'

const emit = (line) => {
  process.stdout.write(`${line}\n`)
  const target = typeof process !== 'undefined' && process.env ? process.env.VERIFY_TOKEN_FILE : ''
  if (target) {
    try { appendFileSync(target, `${line}\n`) } catch { /* evidence mirror is best-effort */ }
  }
}

const MIXED_HTML = '<p>AAA <img src="/uploads/media/1798589543684798574_3236430e.webp">33光标测试 BBB</p>'
const ORIGIN = 'https://wx.example.test'
const NORMALIZED_MIXED = `${ORIGIN}/uploads/media/1798589543684798574_3236430e.webp`

const previewOverlays = () => Array.from(document.body.querySelectorAll('div'))
  .filter((d) => d.style && d.style.zIndex === '9999')
const clearPreviewOverlays = () => previewOverlays().forEach((d) => d.remove())
const previewImg = () => document.body.querySelector('[data-testid="preview-image"]')

afterEach(() => {
  cleanup()
  clearPreviewOverlays()
})

// Negative fixture only: previous regex implementation dropped text sharing the
// paragraph with an image. Never imported by production code.
const legacySplitRichTextImages = (html) => {
  if (!html) return [{ type: 'html', content: html || '' }]
  const segments = []
  const re = /<p[^>]*>[^<]*<img[^>]*src="([^"]+)"[^>]*>[^<]*<\/p>/gi
  let lastIndex = 0
  let match
  while ((match = re.exec(html)) !== null) {
    if (match.index > lastIndex) {
      segments.push({ type: 'html', content: html.slice(lastIndex, match.index) })
    }
    segments.push({ type: 'img', src: match[1] })
    lastIndex = re.lastIndex
  }
  if (lastIndex < html.length) segments.push({ type: 'html', content: html.slice(lastIndex) })
  return segments
}

describe('#3819 MIXED RICH CONTENT', () => {
  it('keeps text around a same-paragraph image and previews the normalized URL (H5)', () => {
    const { container } = render(<RichContent html={MIXED_HTML} origin={ORIGIN} />)
    const bodyText = String(document.body.textContent || '')
    const visible = bodyText.includes('AAA') && bodyText.includes('33光标测试 BBB')
      && bodyText.indexOf('AAA') < bodyText.indexOf('33光标测试 BBB')
    emit(`R1_MIXED_TEXT_VISIBLE=${visible ? 1 : 0}`)
    expect(visible).toBe(true)

    const img = container.querySelector('img')
    expect(img).toBeTruthy()
    expect(img.getAttribute('src')).toBe(NORMALIZED_MIXED)
    emit(`R1_URL_NORMALIZED=${img.getAttribute('src') === NORMALIZED_MIXED ? 1 : 0}`)
    expect(img.getAttribute('src')).toBe(NORMALIZED_MIXED)

    fireEvent.click(img)
    const overlay = previewOverlays()[0]
    const previewOk = Boolean(overlay) && Boolean(previewImg())
      && previewImg().getAttribute('src') === NORMALIZED_MIXED
    emit(`R1_MIXED_IMAGE_PREVIEW_H5=${previewOk ? 1 : 0}`)
    expect(previewOk).toBe(true)
  })

  it('pure image paragraph yields only an img segment and is previewable', () => {
    const pureHtml = '<p><img src="/uploads/media/pure-3819.webp"></p>'
    const segments = splitRichTextImages(pureHtml)
    const pureOnly = segments.length === 1 && segments[0].type === 'img'
      && segments[0].src === '/uploads/media/pure-3819.webp'
    emit(`R1_PURE_IMAGE_BLOCK_ONLY=${pureOnly ? 1 : 0}`)
    expect(pureOnly).toBe(true)

    render(<RichContent html={pureHtml} origin={ORIGIN} />)
    const img = document.body.querySelector('img')
    expect(img).toBeTruthy()
    fireEvent.click(img)
    expect(previewImg().getAttribute('src')).toBe(`${ORIGIN}/uploads/media/pure-3819.webp`)
  })

  it('preserves text/image order across multiple images and paragraphs', () => {
    const multi = '<p>前文A</p><p>中段 <img src="https://cdn.example/a.webp"> 夹文</p>'
      + '<p><img src="https://cdn.example/b.webp"></p><p>尾文B</p>'
    const { container } = render(<RichContent html={multi} origin={ORIGIN} />)
    const text = String(container.textContent || '')
    const orderOk = text.includes('前文A') && text.includes('中段') && text.includes('夹文')
      && text.includes('尾文B')
      && text.indexOf('前文A') < text.indexOf('中段')
      && text.indexOf('中段') < text.indexOf('夹文')
      && text.indexOf('夹文') < text.indexOf('尾文B')
    const imgs = Array.from(container.querySelectorAll('img'))
    const imgOrderOk = imgs.length === 2
      && imgs[0].getAttribute('src') === 'https://cdn.example/a.webp'
      && imgs[1].getAttribute('src') === 'https://cdn.example/b.webp'
    expect(orderOk).toBe(true)
    expect(imgOrderOk).toBe(true)

    fireEvent.click(imgs[1])
    const counter = document.body.querySelector('[data-testid="preview-counter"]')
    const previewOk = Boolean(previewImg()) && Boolean(counter)
      && previewImg().getAttribute('src') === 'https://cdn.example/b.webp'
      && counter.textContent === '2 / 2'
    emit(`R1_MULTI_ORDER_PRESERVED=${orderOk && imgOrderOk && previewOk ? 1 : 0}`)
    expect(previewOk).toBe(true)
  })

  it('negative: legacy regex drops the text around a same-paragraph image', () => {
    const legacy = legacySplitRichTextImages(MIXED_HTML)
    const legacyText = legacy.filter(s => s.type === 'html').map(s => s.content).join('')
    const drops = legacy.length === 1 && legacy[0].type === 'img'
      && !legacyText.includes('AAA') && !legacyText.includes('33光标测试 BBB')
    const fixedText = splitRichTextImages(MIXED_HTML)
      .filter(s => s.type === 'html').map(s => s.content).join('')
    const keeps = fixedText.includes('AAA') && fixedText.includes('33光标测试 BBB')
    emit(`R1_LEGACY_REGEX_DROPS=${drops && keeps ? 1 : 0}`)
    expect(drops && keeps).toBe(true)
  })
})
