// #3491：人脸采样上传离开/取消/恢复 + 批次状态查询失败 + H5 部分失败显式重试（jsdom 真实 render）。
//
// 契约（Accepted Plan Rev 1 → Verification Matrix R2–R5）：
//   R2 weapp 上传中可离开（无强制停留文案）+ 取消上传中止任务并保留恢复标记；
//   R3 weapp 返回重查后端状态并恢复/完成视频续传（append batch_id）+ has_video=true 不显示恢复面板；
//   R4 H5 上传离开安全 + 取消 abort + video_saved=false 持久重试（append batch_id）；
//   R5 批次状态查询失败/字段损坏显式重试，不静默、不猜测完成。
// 证据 token 走 process.stdout（page-smoke 的 setup.js 已静音 console.log）。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, waitFor, fireEvent, act } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import Taro from '@tarojs/taro'
import * as platformMock from '../../src/platform'
import FaceVerify from '../../src/pages/FaceVerify'

vi.mock('../../src/platform', async () => {
  const actual = await import('../../src/platform/index.weapp')
  const state = { miniProgram: true }
  const env = { ...actual.env, apiBaseUrl: '/api' }
  Object.defineProperty(env, 'isMiniProgram', { get: () => state.miniProgram, configurable: true })
  return { ...actual, env, __envState: state }
})

const emit = (token) => process.stdout.write(`${token}\n`)

const RESUME_KEY = 'face_capture_upload_resume_v1'

const idPhoto = {
  id_photo_front: 'https://cdn.example.com/front.jpg',
  id_photo_back: 'https://cdn.example.com/back.jpg',
}

const pendingStatus = (hasImage, hasVideo) => ({
  code: 20000,
  data: {
    id_verify_status: 'pending_review',
    face_verify_method: 'manual',
    latest_batch: {
      id: 'batch-3491',
      status: 'pending',
      reject_reason: null,
      submitted_at: '2026-12-14T10:00:00Z',
      has_image: hasImage,
      has_video: hasVideo,
    },
  },
})

let statusHandler
let mePayload
let meCalls
let toastTitles

const stubApi = () => {
  vi.spyOn(Taro, 'request').mockImplementation((opts = {}) => {
    const url = String(opts.url || '')
    const success = opts.success || (() => {})
    if (url.includes('/users/me')) {
      meCalls += 1
      success({ statusCode: 200, header: { 'content-type': 'application/json' }, data: { code: 20000, data: mePayload, message: 'ok' } })
      return undefined
    }
    if (url.includes('/user/face-capture/status')) {
      const body = typeof statusHandler === 'function' ? statusHandler() : statusHandler
      success({ statusCode: 200, header: { 'content-type': 'application/json' }, data: body })
      return undefined
    }
    if (url.includes('/config')) {
      success({ statusCode: 200, header: { 'content-type': 'application/json' }, data: { code: 20000, data: { face_verify: { auto_enabled: false } }, message: 'ok' } })
      return undefined
    }
    success({ statusCode: 200, header: { 'content-type': 'application/json' }, data: { code: 20000, data: {}, message: 'ok' } })
    return undefined
  })
}

const applyPlatform = (miniProgram) => {
  platformMock.__envState.miniProgram = miniProgram
  window.localStorage.clear()
  window.localStorage.setItem('token', 'smoke.token')
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
  window.localStorage.setItem('app_config', JSON.stringify({ face_verify: { auto_enabled: false } }))
  meCalls = 0
  mePayload = { id_verify_status: 'uploaded', ...idPhoto }
  statusHandler = () => ({ code: 20000, data: { id_verify_status: 'uploaded', face_verify_method: 'manual' } })
  toastTitles = []
  vi.spyOn(Taro, 'getSystemInfoSync').mockReturnValue({
    windowWidth: 375, windowHeight: 667, statusBarHeight: 20, platform: 'devtools',
  })
  vi.spyOn(Taro, 'getCurrentPages').mockReturnValue([{}, {}])
  vi.spyOn(Taro, 'navigateBack').mockImplementation(() => {})
  vi.spyOn(Taro, 'reLaunch').mockResolvedValue({})
  vi.spyOn(Taro, 'switchTab').mockImplementation(() => {})
  vi.spyOn(Taro, 'showToast').mockImplementation((opts = {}) => { toastTitles.push(opts.title || '') })
  if (typeof URL.createObjectURL !== 'function') {
    URL.createObjectURL = () => 'blob:preview-3491'
  }
  stubApi()
}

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

const leafByText = (container, text) => Array.from(container.querySelectorAll('*'))
  .find((el) => el.children.length === 0 && (el.textContent || '').trim() === text)

const clickLeaf = (container, text) => {
  const leaf = leafByText(container, text)
  expect(leaf, `leaf ${text}`).toBeTruthy()
  fireEvent.click(leaf)
}

beforeEach(() => {
  vi.restoreAllMocks()
})

afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
  delete Taro.createCameraContext
})

describe('R2 weapp 上传中可离开 + 取消上传中止并保留恢复标记', () => {
  it('shows leave-safe copy, cancel control, aborts task, keeps marker and goes back', async () => {
    applyPlatform(true)
    const camera = {
      takePhoto: vi.fn((opts) => opts.success?.({ tempImagePath: '/tmp/photo-3491.jpg' })),
      startRecord: vi.fn((opts) => opts.success?.()),
      stopRecord: vi.fn((opts) => opts.success?.({ tempVideoPath: '/tmp/video-3491.mp4' })),
    }
    Taro.createCameraContext = vi.fn(() => camera)

    const abortSpy = vi.fn()
    vi.spyOn(Taro, 'uploadFile').mockImplementation(() => {
      const p = new Promise(() => {})
      p.abort = abortSpy
      p.onProgressUpdate = vi.fn()
      return p
    })

    const { container } = renderFaceVerify()
    await waitFor(() => expect(byTestId(container, 'face-verify-manual-channel')).toBeTruthy())

    // 拍照 → 继续录视频 → 停止 → Uploading（上传挂起）
    clickLeaf(container, '拍照')
    await waitFor(() => expect(leafByText(container, '继续录视频')).toBeTruthy())
    clickLeaf(container, '继续录视频')
    await waitFor(() => expect(leafByText(container, '停止')).toBeTruthy())
    clickLeaf(container, '停止')
    await waitFor(() => expect(container.textContent).toContain('可离开本页'))

    const text = container.textContent || ''
    const leaveSafe = text.includes('可离开本页') ? 1 : 0
    const oldAbsent = text.includes('请勿离开') ? 0 : 1
    const cancel = byTestId(container, 'face-verify-upload-cancel')
    expect(cancel).toBeTruthy()
    const hasCancel = (cancel.textContent || '').includes('取消上传并返回') ? 1 : 0

    fireEvent.click(cancel)
    await waitFor(() => expect(abortSpy).toHaveBeenCalled())
    const rawMarker = window.localStorage.getItem(RESUME_KEY)
    const marker = rawMarker ? JSON.parse(rawMarker) : null
    const cancelled = Boolean(
      marker && marker.videoPath === '/tmp/video-3491.mp4' &&
      Taro.navigateBack.mock.calls.length > 0
    ) ? 1 : 0

    expect(leaveSafe).toBe(1)
    expect(oldAbsent).toBe(1)
    expect(hasCancel).toBe(1)
    expect(cancelled).toBe(1)

    emit(`W1_LEAVE_SAFE_COPY=${leaveSafe}`)
    emit(`W2_OLD_STAY_COPY_ABSENT=${oldAbsent}`)
    emit(`W3_CANCEL_CONTROL=${hasCancel}`)
    emit(`W4_CANCEL_ABORT_MARK=${cancelled}`)
  })

  it('weapp video_saved=false stays on persistent partial failure and retry appends batch_id', async () => {
    applyPlatform(true)
    const camera = {
      takePhoto: vi.fn((opts) => opts.success?.({ tempImagePath: '/tmp/photo-partial-3491.jpg' })),
      startRecord: vi.fn((opts) => opts.success?.()),
      stopRecord: vi.fn((opts) => opts.success?.({ tempVideoPath: '/tmp/video-partial-3491.mp4' })),
    }
    Taro.createCameraContext = vi.fn(() => camera)

    const calls = []
    vi.spyOn(Taro, 'uploadFile').mockImplementation((opts = {}) => {
      calls.push(opts)
      const isImage = opts.name === 'image'
      const body = isImage
        ? { code: 20000, data: { batch_id: 'batch-partial-3491', status: 'pending' } }
        : { code: 20000, data: { batch_id: 'batch-partial-3491', status: 'pending', video_saved: calls.filter((c) => c.name === 'video').length > 1 } }
      const p = Promise.resolve({ statusCode: 200, data: JSON.stringify(body) })
      p.abort = vi.fn()
      p.onProgressUpdate = vi.fn()
      return p
    })

    const { container } = renderFaceVerify()
    await waitFor(() => expect(byTestId(container, 'face-verify-manual-channel')).toBeTruthy())
    clickLeaf(container, '拍照')
    await waitFor(() => expect(leafByText(container, '继续录视频')).toBeTruthy())
    clickLeaf(container, '继续录视频')
    await waitFor(() => expect(leafByText(container, '停止')).toBeTruthy())
    clickLeaf(container, '停止')

    await waitFor(() => expect(byTestId(container, 'face-capture-partial')).toBeTruthy())
    expect(container.textContent).toContain('视频保存失败')
    expect(byTestId(container, 'face-capture-retry-video')).toBeTruthy()
    expect(byTestId(container, 'face-capture-accept-photo')).toBeTruthy()
    expect(toastTitles).not.toContain('提交成功，等待审核')
    expect(window.localStorage.getItem(RESUME_KEY)).not.toBeNull()

    fireEvent.click(byTestId(container, 'face-capture-retry-video'))
    await waitFor(() => expect(toastTitles).toContain('人脸素材已保存为草稿，请点击提交认证'))
    const retryCall = calls.filter((c) => c.name === 'video')[1]
    expect(retryCall).toBeTruthy()
    expect(retryCall.formData && retryCall.formData.batch_id).toBe('batch-partial-3491')
    expect(retryCall.filePath).toBe('/tmp/video-partial-3491.mp4')
    await waitFor(() => expect(byTestId(container, 'identity-submit-btn')).toBeTruthy())
    fireEvent.click(byTestId(container, 'identity-submit-btn'))
    await waitFor(() => expect(toastTitles).toContain('提交成功，等待审核'))
    await waitFor(() => expect(window.localStorage.getItem(RESUME_KEY)).toBeNull())
  })

  it('photo-only partial action keeps draft copy and never claims submitted/waiting', async () => {
    applyPlatform(true)
    const camera = {
      takePhoto: vi.fn((opts) => opts.success?.({ tempImagePath: '/tmp/photo-only-3491.jpg' })),
      startRecord: vi.fn((opts) => opts.success?.()),
      stopRecord: vi.fn((opts) => opts.success?.({ tempVideoPath: '/tmp/video-only-3491.mp4' })),
    }
    Taro.createCameraContext = vi.fn(() => camera)
    vi.spyOn(Taro, 'uploadFile').mockImplementation((opts = {}) => {
      const body = opts.name === 'image'
        ? { code: 20000, data: { batch_id: 'batch-only-3491', status: 'draft', video_saved: true } }
        : { code: 20000, data: { batch_id: 'batch-only-3491', status: 'draft', video_saved: false } }
      const p = Promise.resolve({ statusCode: 200, data: JSON.stringify(body) })
      p.abort = vi.fn()
      p.onProgressUpdate = vi.fn()
      return p
    })

    const { container } = renderFaceVerify()
    await waitFor(() => expect(byTestId(container, 'face-verify-manual-channel')).toBeTruthy())
    clickLeaf(container, '拍照')
    await waitFor(() => expect(leafByText(container, '继续录视频')).toBeTruthy())
    clickLeaf(container, '继续录视频')
    await waitFor(() => expect(leafByText(container, '停止')).toBeTruthy())
    clickLeaf(container, '停止')

    await waitFor(() => expect(byTestId(container, 'face-capture-partial')).toBeTruthy())
    const partialText = byTestId(container, 'face-capture-partial').textContent || ''
    expect(partialText).not.toContain('已提交')
    expect(partialText).not.toContain('等待审核')
    fireEvent.click(byTestId(container, 'face-capture-accept-photo'))
    await waitFor(() => expect(toastTitles).toContain('人脸素材已保存为草稿，请点击提交认证'))
    expect(toastTitles.some((t) => t.includes('已提交') || t.includes('等待审核'))).toBe(false)
    await waitFor(() => expect(byTestId(container, 'identity-submit-panel')).toBeTruthy())
  })
})

describe('R3 weapp 返回重查后端状态并恢复/完成视频续传', () => {
  it('shows resume panel, appends video to same batch, clears marker; has_video=true hides panel', async () => {
    // ① incomplete batch + marker → resume panel → continue upload → completed.
    applyPlatform(true)
    mePayload = { id_verify_status: 'pending_review', ...idPhoto }
    statusHandler = () => pendingStatus(true, false)
    window.localStorage.setItem(RESUME_KEY, JSON.stringify({ videoPath: '/tmp/resume-video-3491.mp4', startedAt: Date.now() }))
    const uploadCalls = []
    vi.spyOn(Taro, 'uploadFile').mockImplementation((opts = {}) => {
      uploadCalls.push(opts)
      const p = Promise.resolve({
        statusCode: 200,
        data: JSON.stringify({ code: 20000, data: { batch_id: 'batch-3491', status: 'pending', video_saved: true } }),
      })
      p.abort = vi.fn()
      p.onProgressUpdate = vi.fn()
      return p
    })

    const first = renderFaceVerify()
    await waitFor(() => expect(byTestId(first.container, 'face-verify-resume-panel')).toBeTruthy())
    const panel = byTestId(first.container, 'face-verify-resume-panel')
    const panelText = panel.textContent || ''
    const hasPanel = Boolean(
      panelText.includes('实名认证上传未完成') &&
      panelText.includes('照片已提交；动态视频尚未上传完成') &&
      byTestId(first.container, 'face-verify-resume-video') &&
      byTestId(first.container, 'face-verify-resume-recapture') &&
      byTestId(first.container, 'face-verify-resume-photo-only')
    ) ? 1 : 0

    fireEvent.click(byTestId(first.container, 'face-verify-resume-video'))
    await waitFor(() => expect(uploadCalls.length).toBeGreaterThan(0))
    const call = uploadCalls[0]
    const appended = Boolean(
      String(call.url || '').includes('/user/face-capture') &&
      call.name === 'video' &&
      call.filePath === '/tmp/resume-video-3491.mp4' &&
      call.formData && call.formData.batch_id === 'batch-3491'
    ) ? 1 : 0

    await waitFor(() => expect(byTestId(first.container, 'face-verify-resume-panel')).toBeNull())
    const completes = toastTitles.includes('人脸素材已保存为草稿，请点击提交认证') ? 1 : 0
    const markerCleared = window.localStorage.getItem(RESUME_KEY) === null ? 1 : 0
    cleanup()

    // ② has_video=true → no resume panel + stale marker cleared.
    applyPlatform(true)
    mePayload = { id_verify_status: 'pending_review', ...idPhoto }
    statusHandler = () => pendingStatus(true, true)
    window.localStorage.setItem(RESUME_KEY, JSON.stringify({ videoPath: '/tmp/stale.mp4', startedAt: Date.now() }))
    const second = renderFaceVerify()
    await waitFor(() => expect(byTestId(second.container, 'face-verify-status-bar')).toBeTruthy())
    await waitFor(() => expect(window.localStorage.getItem(RESUME_KEY)).toBeNull())
    const noResume = byTestId(second.container, 'face-verify-resume-panel') === null ? 1 : 0

    expect(hasPanel).toBe(1)
    expect(appended).toBe(1)
    expect(completes).toBe(1)
    expect(markerCleared).toBe(1)
    expect(noResume).toBe(1)

    emit(`R1_RESUME_PANEL=${hasPanel}`)
    emit(`R2_RESUME_APPEND_BATCH=${appended}`)
    emit(`R3_RESUME_COMPLETES=${completes}`)
    emit(`R4_MARKER_CLEARED=${markerCleared}`)
    emit(`R5_VIDEO_PRESENT_NO_RESUME=${noResume}`)
  })

  it('recapture from resume panel then submit returns to pending_review status card', async () => {
    applyPlatform(true)
    mePayload = { id_verify_status: 'pending_review', ...idPhoto }
    statusHandler = () => pendingStatus(true, false)
    window.localStorage.setItem(RESUME_KEY, JSON.stringify({ videoPath: '/tmp/resume-video-3491.mp4', startedAt: Date.now() }))
    const camera = {
      takePhoto: vi.fn((opts) => opts.success?.({ tempImagePath: '/tmp/photo-recapture-3491.jpg' })),
      startRecord: vi.fn((opts) => opts.success?.()),
      stopRecord: vi.fn((opts) => opts.success?.({ tempVideoPath: '/tmp/video-recapture-3491.mp4' })),
    }
    Taro.createCameraContext = vi.fn(() => camera)
    vi.spyOn(Taro, 'uploadFile').mockImplementation((opts = {}) => {
      const body = { code: 20000, data: { batch_id: 'batch-recapture-3491', status: 'pending', video_saved: true } }
      const p = Promise.resolve({ statusCode: 200, data: JSON.stringify(body) })
      p.abort = vi.fn()
      p.onProgressUpdate = vi.fn()
      return p
    })

    const { container } = renderFaceVerify()
    await waitFor(() => expect(byTestId(container, 'face-verify-resume-panel')).toBeTruthy())
    fireEvent.click(byTestId(container, 'face-verify-resume-recapture'))
    await waitFor(() => expect(byTestId(container, 'face-verify-manual-channel')).toBeTruthy())

    clickLeaf(container, '拍照')
    await waitFor(() => expect(leafByText(container, '继续录视频')).toBeTruthy())
    clickLeaf(container, '继续录视频')
    await waitFor(() => expect(leafByText(container, '停止')).toBeTruthy())
    clickLeaf(container, '停止')

    await waitFor(() => expect(byTestId(container, 'identity-submit-btn')).toBeTruthy())
    fireEvent.click(byTestId(container, 'identity-submit-btn'))
    await waitFor(() => expect(byTestId(container, 'face-verify-status-bar')).toBeTruthy())
    expect(container.textContent).toContain('实名认证待审核')
    expect(byTestId(container, 'face-verify-upload-cancel')).toBeNull()
    expect(byTestId(container, 'face-verify-manual-channel')).toBeNull()
  })
})

describe('R6 #3876 重载草稿恢复（H5 + weapp）', () => {
  it('restores draft submit CTA from latest_batch=draft and submits via explicit endpoint', async () => {
    for (const mini of [true, false]) {
      applyPlatform(mini)
      mePayload = { id_verify_status: 'uploaded', ...idPhoto }
      statusHandler = () => ({
        code: 20000,
        data: {
          id_verify_status: 'uploaded',
          face_verify_method: 'manual',
          latest_batch: {
            id: 'batch-draft-3876',
            status: 'draft',
            reject_reason: null,
            submitted_at: '2026-12-31T10:00:00Z',
            has_image: true,
            has_video: false,
          },
        },
      })
      const view = renderFaceVerify()
      await waitFor(() => expect(byTestId(view.container, 'identity-submit-panel')).toBeTruthy())
      const panelText = byTestId(view.container, 'identity-submit-panel').textContent || ''
      expect(panelText).toContain('人脸素材已保存为草稿')
      expect(panelText).toContain('动态视频尚未上传')
      expect(panelText).not.toContain('等待审核')
      const submitBtn = byTestId(view.container, 'identity-submit-btn')
      expect(submitBtn).toBeTruthy()
      fireEvent.click(submitBtn)
      await waitFor(() => expect(toastTitles).toContain('提交成功，等待审核'))
      cleanup()
    }
  })
})

describe('R4 H5 上传离开安全 + 取消中止 + video_saved=false 持久重试', () => {
  it('leave-safe copy/cancel abort/feedback, partial not silent, retry appends batch_id', async () => {
    applyPlatform(false)
    mePayload = { id_verify_status: 'uploaded', ...idPhoto }
    statusHandler = () => ({ code: 20000, data: { id_verify_status: 'uploaded', face_verify_method: 'manual' } })

    let phase = 0
    let aborted = false
    let retryInit = null
    const fetchMock = vi.fn((url, init) => {
      phase += 1
      if (phase === 1) {
        return new Promise((resolve, reject) => {
          init?.signal?.addEventListener('abort', () => {
            aborted = true
            const err = new Error('Aborted')
            err.name = 'AbortError'
            reject(err)
          })
        })
      }
      if (phase === 2) {
        return Promise.resolve({
          ok: true,
          status: 200,
          json: async () => ({ code: 20000, data: { batch_id: 'b-3491', video_saved: false } }),
        })
      }
      if (phase === 3) {
        retryInit = init
        return Promise.resolve({
          ok: true,
          status: 200,
          json: async () => ({ code: 20000, data: { batch_id: 'b-3491', video_saved: true } }),
        })
      }
      return Promise.resolve({
        ok: true,
        status: 200,
        json: async () => ({ code: 20000, data: { batch_id: 'b-3491', status: 'pending_review' } }),
      })
    })
    vi.stubGlobal('fetch', fetchMock)

    const { container } = renderFaceVerify()
    await waitFor(() => expect(container.querySelectorAll('input[type="file"]').length).toBe(2))
    const inputs = container.querySelectorAll('input[type="file"]')
    fireEvent.change(inputs[0], { target: { files: [new File(['img'], 'selfie.jpg', { type: 'image/jpeg' })] } })
    fireEvent.change(inputs[1], { target: { files: [new File(['vid'], 'selfie.mp4', { type: 'video/mp4' })] } })
    await waitFor(() => expect(leafByText(container, '发起人脸识别')).toBeTruthy())

    // ① submit hangs → leave-safe copy + cancel control.
    clickLeaf(container, '发起人脸识别')
    await waitFor(() => expect(container.textContent).toContain('正在上传，可离开本页；返回后可查看上传状态'))
    const leaveSafe = container.textContent.includes('正在上传，可离开本页；返回后可查看上传状态') &&
      !container.textContent.includes('请勿离开') ? 1 : 0
    const cancel = byTestId(container, 'face-capture-cancel')
    expect(cancel).toBeTruthy()

    // ② cancel → AbortSignal aborted + explicit feedback.
    fireEvent.click(cancel)
    await waitFor(() => expect(aborted).toBe(true))
    await waitFor(() => expect(container.textContent).toContain('已取消上传，可重试'))
    const cancelFeedback = container.textContent.includes('已取消上传，可重试') ? 1 : 0
    await waitFor(() => expect(byTestId(container, 'face-capture-cancel')).toBeNull())

    // ③ resubmit → video_saved=false must NOT silently succeed.
    await act(async () => { await Promise.resolve() })
    clickLeaf(container, '发起人脸识别')
    await waitFor(() => expect(byTestId(container, 'face-capture-partial')).toBeTruthy())
    const partialText = container.textContent || ''
    const part = byTestId(container, 'face-capture-partial')
    const partialNotSilent = Boolean(
      partialText.includes('视频保存失败') &&
      byTestId(container, 'face-capture-retry-video') &&
      byTestId(container, 'face-capture-accept-photo') &&
      part && !toastTitles.includes('提交成功，等待审核')
    ) ? 1 : 0

    // ④ retry video → append with batch_id + video only; draft saved, then explicit submit.
    fireEvent.click(byTestId(container, 'face-capture-retry-video'))
    await waitFor(() => expect(fetchMock.mock.calls.length).toBeGreaterThanOrEqual(3))
    await waitFor(() => expect(byTestId(container, 'identity-submit-btn')).toBeTruthy())
    expect(toastTitles.includes('提交成功，等待审核')).toBe(false)
    const body = retryInit?.body
    const retryAppend = Boolean(
      body && typeof body.get === 'function' &&
      body.get('video') &&
      body.get('batch_id') === 'b-3491' &&
      body.get('image') === null
    ) ? 1 : 0
    fireEvent.click(byTestId(container, 'identity-submit-btn'))
    await waitFor(() => expect(toastTitles.includes('提交成功，等待审核')).toBe(true))
    const markerCleared = window.localStorage.getItem(RESUME_KEY) === null ? 1 : 0

    expect(leaveSafe).toBe(1)
    expect(aborted).toBe(true)
    expect(cancelFeedback).toBe(1)
    expect(partialNotSilent).toBe(1)
    expect(retryAppend).toBe(1)
    expect(markerCleared).toBe(1)

    emit(`H1_LEAVE_SAFE_COPY=${leaveSafe}`)
    emit(`H2_CANCEL_ABORTS=${aborted ? 1 : 0}`)
    emit(`H3_CANCEL_FEEDBACK=${cancelFeedback}`)
    emit(`H4_PARTIAL_NOT_SILENT=${partialNotSilent}`)
    emit(`H5_RETRY_APPEND=${retryAppend}`)
  })
})

describe('R5 返回时批次状态查询失败/字段损坏显式重试', () => {
  it('shows query failed + retry recovers; invalid flags rejected as query failure', async () => {
    // ① status 50000 → visible failure + retry; ② retry succeeds → resume panel appears.
    applyPlatform(false)
    mePayload = { id_verify_status: 'pending_review', ...idPhoto }
    let statusCalls = 0
    statusHandler = () => {
      statusCalls += 1
      if (statusCalls === 1) return { code: 50000, data: null, message: 'internal error' }
      return pendingStatus(true, false)
    }
    window.localStorage.setItem(RESUME_KEY, JSON.stringify({ videoPath: '', startedAt: Date.now() }))

    const first = renderFaceVerify()
    await waitFor(() => expect(byTestId(first.container, 'face-verify-batch-query-failed')).toBeTruthy())
    const failEl = byTestId(first.container, 'face-verify-batch-query-failed')
    const q1 = Boolean(
      (failEl.textContent || '').includes('上传状态查询失败，请重试') &&
      byTestId(first.container, 'face-verify-batch-retry') &&
      byTestId(first.container, 'face-verify-resume-panel') === null
    ) ? 1 : 0

    fireEvent.click(byTestId(first.container, 'face-verify-batch-retry'))
    await waitFor(() => expect(byTestId(first.container, 'face-verify-resume-panel')).toBeTruthy())
    const q2 = byTestId(first.container, 'face-verify-resume-panel') ? 1 : 0
    cleanup()

    // ③ latest_batch exists but has_video missing (non-boolean) → explicit query failure.
    applyPlatform(false)
    mePayload = { id_verify_status: 'pending_review', ...idPhoto }
    statusHandler = () => ({
      code: 20000,
      data: {
        id_verify_status: 'pending_review',
        face_verify_method: 'manual',
        latest_batch: { id: 'batch-3491', status: 'pending', has_image: true },
      },
    })
    window.localStorage.setItem(RESUME_KEY, JSON.stringify({ videoPath: '', startedAt: Date.now() }))
    const second = renderFaceVerify()
    await waitFor(() => expect(byTestId(second.container, 'face-verify-batch-query-failed')).toBeTruthy())
    const q3 = Boolean(
      (byTestId(second.container, 'face-verify-batch-query-failed').textContent || '').includes('上传状态查询失败，请重试') &&
      byTestId(second.container, 'face-verify-resume-panel') === null
    ) ? 1 : 0

    expect(q1).toBe(1)
    expect(q2).toBe(1)
    expect(q3).toBe(1)

    emit(`Q1_STATUS_QUERY_FAIL_VISIBLE=${q1}`)
    emit(`Q2_STATUS_QUERY_RETRY_RECOVERS=${q2}`)
    emit(`Q3_INVALID_FLAGS_REJECTED=${q3}`)
  })
})
