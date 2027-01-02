// #3874: weapp home banner aspect_ratio=0 / missing must never enter the
// heightFix full-screen stretch branch; default 750/456 renders as widthFix.
// Evidence tokens are the single source docs/evidence/3874/plan.md.
import { appendFileSync } from 'node:fs'
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { cleanup } from '@testing-library/react'

import WeappHome from '../../src/pages-weapp/Home'
import {
  DEFAULT_BANNER_ASPECT_RATIO,
  normalizeBannerAspectRatio,
  resolveBannerImageMode,
  computeBannerBottom,
} from '../../src/utils/bannerLayout'
import { captureRender } from './harness'

const emit = (line) => {
  process.stdout.write(`${line}\n`)
  const target = typeof process !== 'undefined' && process.env ? process.env.VERIFY_TOKEN_FILE : ''
  if (target) {
    try { appendFileSync(target, `${line}\n`) } catch { /* evidence mirror is best-effort */ }
  }
}

const BANNERS = [
  { id: 'b-missing-zero', image_url: '/uploads/media/missing-zero-3874.webp', aspect_ratio: 0, bg_color: '#915F38' },
  { id: 'b-missing-undef', image_url: '/uploads/media/missing-undef-3874.webp', bg_color: '#915F38' },
  { id: 'b-wide', image_url: '/uploads/media/wide-3874.webp', aspect_ratio: 750 / 456, bg_color: '#915F38' },
  { id: 'b-narrow', image_url: '/uploads/media/narrow-3874.webp', aspect_ratio: 0.3, bg_color: '#915F38' },
]

const CATEGORIES = [{ id: 'cat-guitar', name: '吉他', parent_id: null, sort: 1 }]

function jsonResponse(data) {
  return {
    ok: true,
    status: 200,
    headers: { get: () => 'application/json' },
    json: async () => ({ code: 20000, data, message: 'success' }),
    text: async () => JSON.stringify({ code: 20000, data }),
    clone() { return this },
  }
}

function installFetch() {
  globalThis.fetch = vi.fn(async (input) => {
    const url = String(input)
    if (url.includes('/public/categories')) return jsonResponse({ list: CATEGORIES })
    if (url.includes('/public/banners')) return jsonResponse({ list: BANNERS })
    if (url.includes('/public/instruments?')) return jsonResponse({ list: [], total: 0, page: 1, pageSize: 50 })
    return jsonResponse({ list: [] })
  })
}

function bannerImgs(fileName) {
  return Array.from(document.querySelectorAll('img')).filter((img) => {
    const src = img.getAttribute('src') || ''
    return src.endsWith(`/${fileName}`)
  })
}

let originalWidth
let originalHeight

beforeEach(() => {
  originalWidth = Object.getOwnPropertyDescriptor(window, 'innerWidth')
  originalHeight = Object.getOwnPropertyDescriptor(window, 'innerHeight')
  Object.defineProperty(window, 'innerWidth', { configurable: true, value: 375 })
  Object.defineProperty(window, 'innerHeight', { configurable: true, value: 667 })
  installFetch()
})

afterEach(() => {
  cleanup()
  if (originalWidth) Object.defineProperty(window, 'innerWidth', originalWidth)
  if (originalHeight) Object.defineProperty(window, 'innerHeight', originalHeight)
  vi.restoreAllMocks()
})

describe('#3874 bannerLayout pure helpers', () => {
  it('normalizes missing / invalid ratios to the 750/456 default', () => {
    const bad = [0, undefined, null, NaN, Infinity, -1, 'not-a-number', '']
    const normalized = bad.map((v) => normalizeBannerAspectRatio(v))
    const ok = normalized.every((v) => Math.abs(v - DEFAULT_BANNER_ASPECT_RATIO) < 1e-9) &&
      Math.abs(normalizeBannerAspectRatio(0.3) - 0.3) < 1e-9
    expect(ok).toBe(true)
  })

  it('resolves 0 / missing ratio to widthFix and narrow portrait to heightFix', () => {
    const zero = resolveBannerImageMode({ aspectRatio: 0, screenWidth: 375, screenHeight: 667 })
    const missing = resolveBannerImageMode({ screenWidth: 375, screenHeight: 667 })
    const narrow = resolveBannerImageMode({ aspectRatio: 0.3, screenWidth: 375, screenHeight: 667 })
    const invalidScreen = resolveBannerImageMode({ aspectRatio: 0, screenWidth: 0, screenHeight: 0 })
    const ok = zero.mode === 'widthFix' && zero.isWide === true &&
      missing.mode === 'widthFix' && missing.isWide === true &&
      narrow.mode === 'heightFix' && narrow.isWide === false &&
      invalidScreen.mode === 'widthFix'
    expect(ok).toBe(true)
  })

  it('computes bannerBottom from the normalized ratio (not fallback) for 0 / missing ratio', () => {
    const fallbackBottom = 148
    const zero = computeBannerBottom({ aspectRatio: 0, windowWidth: 375, viewportHeight: 667, fallbackBottom })
    const missing = computeBannerBottom({ windowWidth: 375, viewportHeight: 667, fallbackBottom })
    const narrow = computeBannerBottom({ aspectRatio: 0.3, windowWidth: 375, viewportHeight: 667, fallbackBottom })
    const invalidWindow = computeBannerBottom({ aspectRatio: 0, windowWidth: 0, viewportHeight: 0, fallbackBottom })
    const expectedDefault = 375 / DEFAULT_BANNER_ASPECT_RATIO
    const ok = Math.abs(zero - expectedDefault) < 1e-6 &&
      Math.abs(missing - expectedDefault) < 1e-6 &&
      narrow === fallbackBottom &&
      invalidWindow === fallbackBottom
    expect(ok).toBe(true)
  })
})

describe('#3874 weapp home banner render', () => {
  it('renders aspect_ratio=0 / missing banners as widthFix full width without heightFix', async () => {
    const errors = await captureRender(<WeappHome />, 300)
    const missingZero = bannerImgs('missing-zero-3874.webp')
    const missingUndef = bannerImgs('missing-undef-3874.webp')
    const allMissing = [...missingZero, ...missingUndef]
    const noHeightFix = allMissing.length > 0 && allMissing.every((img) =>
      img.getAttribute('mode') === 'widthFix' &&
      img.style.width === '100%' &&
      img.style.height !== '100%'
    )
    const fullWidth = allMissing.length > 0 && allMissing.every((img) =>
      img.getAttribute('mode') === 'widthFix' && img.style.width === '100%'
    )
    emit(`WEAPP_MISSING_RATIO_NO_HEIGHTFIX=${noHeightFix ? 1 : 0}`)
    emit(`WEAPP_MISSING_RATIO_WIDTHFIX_FULL_WIDTH=${fullWidth ? 1 : 0}`)
    emit(`WEAPP_RENDER_ERRORS=${errors.length}`)
    expect(noHeightFix).toBe(true)
    expect(fullWidth).toBe(true)
    expect(errors).toEqual([])
  })

  it('keeps valid wide banner as widthFix and real narrow portrait as heightFix', async () => {
    const errors = await captureRender(<WeappHome />, 300)
    const wide = bannerImgs('wide-3874.webp')
    const narrow = bannerImgs('narrow-3874.webp')
    const wideOk = wide.length > 0 && wide.every((img) => img.getAttribute('mode') === 'widthFix')
    const narrowOk = narrow.length > 0 && narrow.every((img) =>
      img.getAttribute('mode') === 'heightFix' && img.style.height === '100%'
    )
    emit(`WEAPP_VALID_WIDE_RATIO_WIDTHFIX=${wideOk ? 1 : 0}`)
    emit(`WEAPP_NARROW_PORTRAIT_HEIGHTFIX=${narrowOk ? 1 : 0}`)
    expect(wideOk).toBe(true)
    expect(narrowOk).toBe(true)
    expect(errors).toEqual([])
  })
})
