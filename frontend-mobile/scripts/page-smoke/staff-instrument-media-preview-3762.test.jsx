// #3762 R3：员工乐器详情「操作记录」媒体点击预览（图片多图 + 视频播放层 + 混排）。
//
// 断言：
//   * 缩略图 / 视频地址经 photoSrc 归一化（裸 key → /uploads/media/...）；
//   * 点击图片打开 H5 previewImage 覆盖层（z-index 9999），当前图正确、多图 next
//     切换到第二张且计数 2 / 2；
//   * 点击视频打开全屏 video 覆盖层且不打开图片覆盖层（互斥，负例）；
//   * event.media 原始混排顺序保持（imageA → video → imageB），两类均可预览；
//   * 关闭按钮分别移除对应覆盖层。
//
// token 同时写入 stdout 与 VERIFY_TOKEN_FILE（contract 唯一源 docs/evidence/3762/plan.md）。
import { appendFileSync } from 'node:fs'
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, fireEvent, screen, waitFor, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'

import StaffInstrumentDetail from '../../src/pages/StaffInstrumentDetail'
import { env } from '../../src/platform'
import { makeToken } from './mock-platform'

const emit = (line) => {
  process.stdout.write(`${line}\n`)
  const target = typeof process !== 'undefined' && process.env ? process.env.VERIFY_TOKEN_FILE : ''
  if (target) {
    try { appendFileSync(target, `${line}\n`) } catch { /* evidence mirror is best-effort */ }
  }
}

const MEDIA_ORIGIN = env.apiBaseUrl.replace(/\/api$/, '')
const photoUrl = (p) => {
  if (/^https?:\/\//.test(p)) return p
  const path = p.startsWith('/') ? p : `/uploads/media/${p}`
  return `${MEDIA_ORIGIN}${path}`
}
const IMAGE_A = '/uploads/media/photo-a.jpg'
const IMAGE_B = 'photo-b.webp'
const VIDEO_A = '/uploads/media/return-video.mp4'
const IMAGE_C = '/uploads/media/photo-c.jpg'

const INSTRUMENT = {
  id: 'inst-3762',
  sn: 'cs05',
  stock_status: 'rented',
  category_name: '吉他',
  level_name: '专业',
  site_name: '网点A',
  pricing: '[]',
  properties: {},
  images: [],
}

const SESSIONS = [
  {
    order_id: 'ord-3762',
    events: [
      {
        status_key: 'in_lease → returning',
        time: '2026-12-01T10:00:00Z',
        media: [
          { url: IMAGE_A, file_type: 'image' },
          { url: VIDEO_A, file_type: 'video' },
          { url: IMAGE_B, file_type: 'image' },
        ],
      },
      {
        status_key: 'returning → pending_damage_response',
        time: '2026-12-02T10:00:00Z',
        media: [
          { url: IMAGE_C, file_type: 'image' },
        ],
      },
    ],
  },
]

const jsonResponse = (payload, status = 200) => ({
  ok: status < 400,
  status,
  headers: { get: () => 'application/json' },
  json: async () => payload,
  text: async () => JSON.stringify(payload),
  clone() { return this },
})

const previewOverlays = () => Array.from(document.body.querySelectorAll('div'))
  .filter((d) => d.style && d.style.zIndex === '9999')
const clearPreviewOverlays = () => previewOverlays().forEach((d) => d.remove())
const previewImg = () => document.body.querySelector('[data-testid="preview-image"]')
const previewCounter = () => document.body.querySelector('[data-testid="preview-counter"]')

let restoreFetch = null
let originalConsoleError = null

beforeEach(() => {
  window.localStorage.clear()
  window.localStorage.setItem('token', makeToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
  originalConsoleError = console.error
  console.error = () => {}
})

afterEach(() => {
  cleanup()
  clearPreviewOverlays()
  if (restoreFetch) {
    restoreFetch()
    restoreFetch = null
  }
  if (originalConsoleError) {
    console.error = originalConsoleError
    originalConsoleError = null
  }
  vi.restoreAllMocks()
})

const installStub = () => {
  const requests = []
  const original = globalThis.fetch
  globalThis.fetch = vi.fn(async (input) => {
    const raw = String(input)
    requests.push(raw)
    if (raw.includes(`/instruments/${INSTRUMENT.id}/activity-log`)) {
      return jsonResponse({ code: 20000, data: { sessions: SESSIONS } })
    }
    if (raw.includes('/orders/by-instrument-sn')) {
      return jsonResponse({ code: 20000, data: null })
    }
    if (raw.includes(`/instruments/${INSTRUMENT.id}`)) {
      return jsonResponse({ code: 20000, data: INSTRUMENT })
    }
    return jsonResponse({ code: 20000, data: { list: [], total: 0 } })
  })
  restoreFetch = () => { globalThis.fetch = original }
  return { requests }
}

const renderDetail = () => render(
  <MemoryRouter initialEntries={[`/staff/instrument?id=${INSTRUMENT.id}`]}>
    <Routes>
      <Route path="/staff/instrument" element={<StaffInstrumentDetail />} />
    </Routes>
  </MemoryRouter>,
)

describe('#3762 MEDIA PREVIEW', () => {
  it('缩略图绝对化、图片多图预览切换、视频层互斥、混排顺序与关闭', async () => {
    installStub()
    const view = renderDetail()
    const container = view.container

    await waitFor(() => {
      expect(container.querySelectorAll('[data-testid="staff-activity-image"]').length).toBe(3)
      expect(container.querySelectorAll('[data-testid="staff-activity-video-thumb"]').length).toBe(1)
    }, { timeout: 5000 })

    // 缩略图 src 必须为归一化地址（裸 key 图片不能保留裸文件名）
    const thumbSrcs = Array.from(container.querySelectorAll('[data-testid="staff-activity-image"]'))
      .map((el) => el.getAttribute('src') || '')
    const expectedThumbs = [photoUrl(IMAGE_A), photoUrl(IMAGE_B), photoUrl(IMAGE_C)]
    const absoluteOk = expectedThumbs.every((u) => thumbSrcs.includes(u))
      && !thumbSrcs.includes(IMAGE_B)
      && !thumbSrcs.some((s) => s === 'photo-b.webp')
    emit(`R3_IMAGE_SRC_ABSOLUTE=${absoluteOk ? 1 : 0}`)
    expect(absoluteOk).toBe(true)
    const videoThumbImg = container.querySelector('[data-testid="staff-activity-video-thumb"] img')
    expect(videoThumbImg.getAttribute('src')).toBe(photoUrl(VIDEO_A))

    // 混排顺序保持：event 内 imageA → video → imageB，第二个 event 为 imageC
    const mediaNodes = Array.from(container.querySelectorAll(
      '[data-testid="staff-activity-image"], [data-testid="staff-activity-video-thumb"]',
    ))
    const nodeKinds = mediaNodes.slice(0, 4).map((el) => el.getAttribute('data-testid'))
    const firstThreeSrcs = mediaNodes.slice(0, 3).map((el) => {
      if (el.getAttribute('data-testid') === 'staff-activity-image') {
        return el.getAttribute('src') || ''
      }
      const img = el.querySelector('img')
      return img ? (img.getAttribute('src') || '') : ''
    })
    const mixedOk = nodeKinds.join(',') === [
      'staff-activity-image',
      'staff-activity-video-thumb',
      'staff-activity-image',
      'staff-activity-image',
    ].join(',')
      && firstThreeSrcs.join('|') === [photoUrl(IMAGE_A), photoUrl(VIDEO_A), photoUrl(IMAGE_B)].join('|')
    emit(`R3_MIXED_MEDIA_RENDER=${mixedOk ? 1 : 0}`)
    expect(mixedOk).toBe(true)

    // 点击第一张图片 → 打开多图预览，当前图正确，计数 1 / 2
    const imageNodes = Array.from(container.querySelectorAll('[data-testid="staff-activity-image"]'))
    fireEvent.click(imageNodes[0])
    await waitFor(() => expect(previewOverlays().length).toBe(1), { timeout: 5000 })
    const overlay = previewOverlays()[0]
    const openedOk = previewImg() && previewImg().getAttribute('src') === photoUrl(IMAGE_A)
      && previewCounter() && previewCounter().textContent === '1 / 2'
    emit(`R3_IMAGE_CLICK_PREVIEW=${openedOk ? 1 : 0}`)
    expect(Boolean(openedOk)).toBe(true)

    // 下一张 → imageB，计数 2 / 2
    fireEvent.click(overlay.querySelector('[data-testid="preview-next"]'))
    await waitFor(() => {
      expect(previewImg().getAttribute('src')).toBe(photoUrl(IMAGE_B))
    }, { timeout: 5000 })
    const nextOk = previewCounter().textContent === '2 / 2'
    emit(`R3_MULTI_IMAGE_NEXT=${nextOk ? 1 : 0}`)
    expect(nextOk).toBe(true)

    // 关闭图片覆盖层
    const imageCloseBtn = Array.from(overlay.children).find((el) => el.textContent === '✕')
    expect(imageCloseBtn).toBeTruthy()
    fireEvent.click(imageCloseBtn)
    await waitFor(() => expect(previewOverlays().length).toBe(0), { timeout: 5000 })
    const imageClosed = previewOverlays().length === 0

    // 点击视频缩略图 → 打开 video 覆盖层且不打开图片覆盖层
    fireEvent.click(container.querySelector('[data-testid="staff-activity-video-thumb"]'))
    await waitFor(() => {
      expect(screen.getByTestId('staff-activity-video-overlay')).toBeTruthy()
    }, { timeout: 5000 })
    const videoEl = screen.getByTestId('staff-activity-video')
    const videoSrc = videoEl.getAttribute('src') || videoEl.src || ''
    const videoOk = videoSrc === photoUrl(VIDEO_A)
    const videoOnly = previewOverlays().length === 0
    emit(`R3_VIDEO_CLICK_PLAYS=${videoOk ? 1 : 0}`)
    emit(`R3_VIDEO_NOT_IMAGE_PREVIEW=${videoOnly ? 1 : 0}`)
    expect(videoOk).toBe(true)
    expect(videoOnly).toBe(true)

    // 关闭视频层
    fireEvent.click(screen.getByTestId('staff-activity-video-close'))
    await waitFor(() => {
      expect(screen.queryByTestId('staff-activity-video-overlay')).toBeNull()
    }, { timeout: 5000 })
    const videoClosed = screen.queryByTestId('staff-activity-video-overlay') === null
    emit(`R3_CLOSE_OVERLAYS=${imageClosed && videoClosed ? 1 : 0}`)
    expect(imageClosed && videoClosed).toBe(true)
  })
})
