// #3605：pending_review 不完整批次在编辑资料页可达恢复入口 + 核身页无本地 marker 仍显示恢复面板。
//
// 契约（Accepted Plan Rev 1 → Verification Matrix R1/R2）：
//   R1 编辑资料 pending_review + 后端 latest_batch(pending, has_image=true, has_video=false)
//      → 显示提示与「查看实名认证进度」入口，不自动跳转，点击进入 /pages-weapp/face-verify/index；
//      常规 pending（has_video=true / 无批次 / 查询失败 / 字段非布尔）不显示入口。
//   R2 核身页恢复面板仅由后端完整度决定：无 marker 或路径为空时仍显示面板与失效提示，
//      隐藏「继续上传视频」、保留「重新采集」「仅提交照片」；有 marker 路径显示「继续上传视频」；
//      has_video=true 不显示面板并清除陈旧 marker；点「仅提交照片」后面板关闭。
// 证据 token 走 process.stdout（page-smoke 的 setup.js 已静音 console.log）。
import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest'
import { render, cleanup, waitFor, fireEvent, act } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import Taro from '@tarojs/taro'
import * as platformMock from '../../src/platform'
import EditProfile from '../../src/pages-weapp/profile/edit/EditProfile'
import FaceVerify from '../../src/pages/FaceVerify'

vi.mock('../../src/platform', async () => {
  const actual = await import('../../src/platform/index.weapp')
  const state = { miniProgram: true }
  const env = { ...actual.env, apiBaseUrl: '/api' }
  Object.defineProperty(env, 'isMiniProgram', { get: () => state.miniProgram, configurable: true })
  return { ...actual, env, __envState: state }
})

vi.mock('../../src/components/IdPhotoUploader', () => ({
  default: (props) => <div data-testid={`uploader-${props.side}`} />,
}))
vi.mock('../../src/components/AddressManager', () => ({ default: () => null }))
vi.mock('../../src/i18n', () => ({ t: (s) => s }))

const emit = (token) => process.stdout.write(`${token}\n`)

const RESUME_KEY = 'face_capture_upload_resume_v1'

const pendingMe = {
  name: '张三',
  nickname: '张三',
  id_photo_front: '/uploads/media/front-3605.jpg',
  id_photo_back: '/uploads/media/back-3605.jpg',
  face_verified: false,
  id_verify_status: 'pending_review',
  id_verify_reject_reason: '',
}

const pendingBatch = (hasImage, hasVideo) => ({
  code: 20000,
  data: {
    id_verify_status: 'pending_review',
    face_verify_method: 'manual',
    latest_batch: {
      id: 'batch-3605',
      status: 'pending',
      reject_reason: null,
      submitted_at: '2026-12-18T02:00:00Z',
      has_image: hasImage,
      has_video: hasVideo,
    },
  },
})

let requestedUrls
let statusHandler
let toastTitles
let navigateToSpy

const notifySuccess = (opts, data) => {
  const success = opts.success || (() => {})
  success({ statusCode: 200, header: { 'content-type': 'application/json' }, data })
}

const stubApi = () => {
  vi.spyOn(Taro, 'request').mockImplementation((opts = {}) => {
    const url = String(opts.url || '')
    requestedUrls.push(url)
    if (url.includes('/users/me')) {
      notifySuccess(opts, { code: 20000, data: pendingMe, message: 'ok' })
      return undefined
    }
    if (url.includes('/user/face-capture/status')) {
      const body = typeof statusHandler === 'function' ? statusHandler() : statusHandler
      notifySuccess(opts, body)
      return undefined
    }
    if (url.includes('/config')) {
      notifySuccess(opts, { code: 20000, data: { face_verify: { auto_enabled: false } }, message: 'ok' })
      return undefined
    }
    notifySuccess(opts, { code: 20000, data: {}, message: 'ok' })
    return undefined
  })
}

const applyPlatform = () => {
  platformMock.__envState.miniProgram = true
  window.localStorage.clear()
  window.localStorage.setItem('token', 'smoke.token')
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
  window.localStorage.setItem('app_config', JSON.stringify({ face_verify: { auto_enabled: false } }))
  requestedUrls = []
  toastTitles = []
  navigateToSpy = vi.spyOn(Taro, 'navigateTo').mockImplementation(() => {})
  vi.spyOn(Taro, 'getSystemInfoSync').mockReturnValue({
    windowWidth: 375, windowHeight: 667, statusBarHeight: 20, platform: 'devtools',
  })
  vi.spyOn(Taro, 'getCurrentInstance').mockReturnValue({ router: { params: {} } })
  vi.spyOn(Taro, 'getCurrentPages').mockReturnValue([{}, {}])
  vi.spyOn(Taro, 'navigateBack').mockImplementation(() => {})
  vi.spyOn(Taro, 'reLaunch').mockResolvedValue({})
  vi.spyOn(Taro, 'switchTab').mockImplementation(() => {})
  vi.spyOn(Taro, 'showToast').mockImplementation((opts = {}) => { toastTitles.push(opts.title || '') })
  stubApi()
}

const renderEditProfile = () => render(
  <MemoryRouter initialEntries={['/profile/edit']}>
    <Routes>
      <Route path="/profile/edit" element={<EditProfile />} />
      <Route path="/face-verify" element={<div data-testid="route-face-verify">face-verify</div>} />
    </Routes>
  </MemoryRouter>,
)

const renderFaceVerify = () => render(
  <MemoryRouter initialEntries={['/face-verify']}>
    <Routes>
      <Route path="/face-verify" element={<FaceVerify />} />
      <Route path="/profile" element={<div data-testid="route-profile">profile</div>} />
      <Route path="/profile/edit" element={<div data-testid="route-profile-edit">edit</div>} />
    </Routes>
  </MemoryRouter>,
)

const byTestId = (container, id) => container.querySelector(`[data-testid="${id}"]`)

const settleStatus = async (container) => {
  await waitFor(() => {
    expect(requestedUrls.some((u) => u.includes('/user/face-capture/status'))).toBe(true)
  })
  await act(async () => { await new Promise((resolve) => setTimeout(resolve, 0)) })
}

beforeEach(() => {
  vi.restoreAllMocks()
  cleanup()
})

afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})

describe('EP3605 编辑资料 pending_review 不完整批次恢复入口', () => {
  it('incomplete batch shows hint + CTA, no auto navigation, click opens face-verify with single API prefix', async () => {
    applyPlatform()
    statusHandler = () => pendingBatch(true, false)

    const view = renderEditProfile()
    await waitFor(() => expect(byTestId(view.container, 'edit-face-verify-resume-cta')).toBeTruthy())

    const cta = byTestId(view.container, 'edit-face-verify-resume-cta')
    const hint = byTestId(view.container, 'edit-face-verify-resume-hint')
    const text = view.container.textContent || ''
    const entryVisible = Boolean(
      cta && hint &&
      (cta.textContent || '').includes('查看实名认证进度') &&
      (hint.textContent || '').includes('照片已提交，动态视频尚未上传完成，可进入核身页继续上传视频或重新采集。') &&
      text.includes('实名认证待审核'),
    ) ? 1 : 0
    const noAutoNav = navigateToSpy.mock.calls.length === 0 ? 1 : 0
    const statusUrls = requestedUrls.filter((u) => u.includes('/user/face-capture/status'))
    const singlePrefix = statusUrls.length > 0 && statusUrls.every((u) => u === '/api/user/face-capture/status') ? 1 : 0

    fireEvent.click(cta)
    const entryNav = navigateToSpy.mock.calls.some(([opts]) => opts && opts.url === '/pages-weapp/face-verify/index') ? 1 : 0

    expect(entryVisible).toBe(1)
    expect(noAutoNav).toBe(1)
    expect(singlePrefix).toBe(1)
    expect(entryNav).toBe(1)

    emit(`EP3605_ENTRY_VISIBLE=${entryVisible}`)
    emit(`EP3605_NO_AUTO_NAV=${noAutoNav}`)
    emit(`EP3605_ENTRY_NAV=${entryNav}`)
  })

  it('has_video=true / missing batch / query failure / non-boolean flags keep regular pending without CTA', async () => {
    const scenarios = [
      { key: 'video_done', handler: () => pendingBatch(true, true) },
      {
        key: 'no_batch',
        handler: () => ({ code: 20000, data: { id_verify_status: 'pending_review', face_verify_method: 'manual' } }),
      },
      { key: 'query_fail', handler: () => ({ code: 50000, data: null, message: 'internal error' }) },
      {
        key: 'invalid_flags',
        handler: () => ({
          code: 20000,
          data: {
            id_verify_status: 'pending_review',
            face_verify_method: 'manual',
            latest_batch: { id: 'batch-3605', status: 'pending', has_image: true, has_video: 'no' },
          },
        }),
      },
    ]

    let noEntryVideoDone = 1
    let noEntryQueryFail = 1

    for (const scenario of scenarios) {
      cleanup()
      vi.restoreAllMocks()
      applyPlatform()
      statusHandler = scenario.handler
      const view = renderEditProfile()
      await waitFor(() => expect(view.container.textContent).toContain('实名认证待审核'))
      await settleStatus(view.container)
      const ctaAbsent = byTestId(view.container, 'edit-face-verify-resume-cta') === null ? 1 : 0
      const stillPending = (view.container.textContent || '').includes('实名认证待审核') ? 1 : 0
      const ok = ctaAbsent && stillPending && navigateToSpy.mock.calls.length === 0 ? 1 : 0
      if (scenario.key === 'video_done') noEntryVideoDone = noEntryVideoDone && ok
      else noEntryQueryFail = noEntryQueryFail && ok
      cleanup()
    }

    expect(noEntryVideoDone).toBe(1)
    expect(noEntryQueryFail).toBe(1)
    emit(`EP3605_NO_ENTRY_VIDEO_DONE=${noEntryVideoDone}`)
    emit(`EP3605_NO_ENTRY_QUERY_FAIL=${noEntryQueryFail}`)
  })
})

describe('FV3605 核身页恢复面板无 marker / 失效路径仍可达', () => {
  it('no marker shows panel + stale hint with recapture/photo-only only; photo-only dismisses panel with toast', async () => {
    applyPlatform()
    statusHandler = () => pendingBatch(true, false)

    const view = renderFaceVerify()
    await waitFor(() => expect(byTestId(view.container, 'face-verify-resume-panel')).toBeTruthy())
    const panel = byTestId(view.container, 'face-verify-resume-panel')
    const panelText = panel.textContent || ''

    const panelNoMarker = panelText.includes('实名认证上传未完成') ? 1 : 0
    const staleHint = panelText.includes('原视频临时文件已失效，请重新采集视频或仅使用照片草稿。') ? 1 : 0
    const noVideoBtn = byTestId(view.container, 'face-verify-resume-video') === null ? 1 : 0
    const recapture = byTestId(view.container, 'face-verify-resume-recapture')
    const photoOnly = byTestId(view.container, 'face-verify-resume-photo-only')
    const recapturePhotoOnly = Boolean(
      recapture && photoOnly &&
      (recapture.textContent || '').includes('重新采集') &&
      (photoOnly.textContent || '').includes('仅使用照片草稿'),
    ) ? 1 : 0

    fireEvent.click(photoOnly)
    await waitFor(() => expect(byTestId(view.container, 'face-verify-resume-panel')).toBeNull())
    expect(toastTitles).toContain('人脸素材已保存为草稿，请点击提交认证')
    expect(toastTitles.some((t) => t.includes('已提交') || t.includes('等待审核'))).toBe(false)

    expect(panelNoMarker).toBe(1)
    expect(staleHint).toBe(1)
    expect(noVideoBtn).toBe(1)
    expect(recapturePhotoOnly).toBe(1)

    emit(`FV3605_PANEL_NO_MARKER=${panelNoMarker}`)
    emit(`FV3605_STALE_HINT=${staleHint}`)
    emit(`FV3605_STALE_NO_VIDEO_BTN=${noVideoBtn}`)
    emit(`FV3605_STALE_RECAPTURE_PHOTO_ONLY=${recapturePhotoOnly}`)
  })

  it('marker with videoPath shows continue-upload button; has_video=true hides panel and clears stale marker', async () => {
    // ① marker with non-empty videoPath → panel + continue-upload button.
    applyPlatform()
    statusHandler = () => pendingBatch(true, false)
    window.localStorage.setItem(RESUME_KEY, JSON.stringify({ videoPath: '/tmp/video-3605.mp4', startedAt: Date.now() }))

    const first = renderFaceVerify()
    await waitFor(() => expect(byTestId(first.container, 'face-verify-resume-panel')).toBeTruthy())
    const markerVideoBtn = byTestId(first.container, 'face-verify-resume-video') ? 1 : 0
    const markerText = (byTestId(first.container, 'face-verify-resume-video').textContent || '')
    expect(markerText).toContain('继续上传视频')
    cleanup()

    // ② has_video=true + stale marker → no panel and marker cleared.
    cleanup()
    vi.restoreAllMocks()
    applyPlatform()
    statusHandler = () => pendingBatch(true, true)
    window.localStorage.setItem(RESUME_KEY, JSON.stringify({ videoPath: '/tmp/stale-3605.mp4', startedAt: Date.now() }))

    const second = renderFaceVerify()
    await waitFor(() => expect(byTestId(second.container, 'face-verify-status-bar')).toBeTruthy())
    await waitFor(() => expect(window.localStorage.getItem(RESUME_KEY)).toBeNull())
    const videoDoneNoPanel = byTestId(second.container, 'face-verify-resume-panel') === null ? 1 : 0

    expect(markerVideoBtn).toBe(1)
    expect(videoDoneNoPanel).toBe(1)
    emit(`FV3605_MARKER_VIDEO_BTN=${markerVideoBtn}`)
    emit(`FV3605_VIDEO_DONE_NO_PANEL=${videoDoneNoPanel}`)
  })
})
