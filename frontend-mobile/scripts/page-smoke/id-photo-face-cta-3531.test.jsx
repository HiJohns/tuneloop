// #3531: 证件照上传中/失败未重试时「发起人脸识别」CTA 阻断 + 持久提示 + 离页恢复（R1–R3）。
//
// 契约（Accepted Plan Rev 1）：
//   R1 上传中（H5 + weapp）：CTA 点击 toast「证件照正在上传，请稍候」且不导航，
//      持久提示 `edit-id-photo-uploading` 可见，CTA 弱化（opacity 0.5）。
//   R2 上传失败未重试：持久失败提示含槽位名与原因；CTA 点击 toast 含「证件照上传未成功」
//      与「请重新上传后再发起人脸识别」且不跳转；重试成功后失败提示消失、CTA 可跳转。
//   R3 离页（卸载）期间上传完成/失败：重挂后恢复已保存/失败态与 CTA 门禁；
//      完成返回后照片 URL 同步为服务端新 URL（IdPhotoUploader initialUrl 同步修复）。
// 证据 token 走 process.stdout（page-smoke 的 setup.js 已静音 console.log）。
import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { render, fireEvent, waitFor, cleanup, act } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import Taro from '@tarojs/taro'
import { dialog } from '../../src/platform'
import * as platformMock from '../../src/platform'
import EditProfile from '../../src/pages-weapp/profile/edit/EditProfile'
import IdPhotoUploader from '../../src/components/IdPhotoUploader'
import { getSnapshot, resetIdPhotoUploadStore } from '../../src/utils/idPhotoUploadStore'

// 平台层按 env.isMiniProgram 分流（H5 走 browser.js，weapp 走 index.weapp）。
vi.mock('../../src/platform', async () => {
  const browser = await import('../../src/platform/browser')
  const weapp = await import('../../src/platform/index.weapp')
  const state = { miniProgram: false }
  const env = { ...browser.env, apiBaseUrl: '/api' }
  Object.defineProperty(env, 'isMiniProgram', { get: () => state.miniProgram, configurable: true })
  return {
    ...browser,
    env,
    __envState: state,
    uploadFile: (...args) => (state.miniProgram ? weapp.uploadFile : browser.uploadFile)(...args),
  }
})

const emit = (token) => process.stdout.write(`${token}\n`)

const makeFile = (name = 'front.jpg') => new File(['fake-image'], name, { type: 'image/jpeg' })

const jsonBody = (status, body) => ({
  ok: status >= 200 && status < 300,
  status,
  headers: { get: () => 'application/json' },
  json: async () => body,
  text: async () => JSON.stringify(body),
  clone() { return this },
})

const meData = (overrides = {}) => ({
  name: '张三',
  nickname: '张三',
  phone: '13800000000',
  email: 'a@example.com',
  id_photo_front: '/uploads/media/front-3531-old.jpg',
  id_photo_back: '/uploads/media/back-3531-old.jpg',
  id_verify_status: 'uploaded',
  ...overrides,
})

const renderProfile = () => render(
  <MemoryRouter initialEntries={['/profile/edit']}>
    <Routes>
      <Route path="/profile/edit" element={<EditProfile />} />
      <Route path="/face-verify" element={<div data-testid="face-verify-probe">FACE_VERIFY_PAGE</div>} />
    </Routes>
  </MemoryRouter>,
)

let toastSpy
let alertSpy

beforeEach(() => {
  platformMock.__envState.miniProgram = false
  resetIdPhotoUploadStore()
  toastSpy = vi.spyOn(dialog, 'toast').mockImplementation(() => {})
  alertSpy = vi.spyOn(dialog, 'alert').mockImplementation(() => {})
})

afterEach(() => {
  cleanup()
  resetIdPhotoUploadStore()
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})

describe('R1 上传中阻断人脸识别 CTA（H5 + weapp）', () => {
  it('H5: uploading blocks CTA with toast, no navigation, persistent hint and dimmed CTA', async () => {
    platformMock.__envState.miniProgram = false
    const pending = new Promise(() => {})
    const fetchMock = vi.fn((input, init) => {
      const url = String(input)
      if (url.includes('/users/me') && (!init || (init.method || 'GET') === 'GET')) {
        return Promise.resolve(jsonBody(200, { code: 20000, data: meData() }))
      }
      if (url.includes('/user/id-photo') && init && init.method === 'POST') return pending
      return Promise.resolve(jsonBody(200, { code: 20000, data: {} }))
    })
    vi.stubGlobal('fetch', fetchMock)

    const view = renderProfile()
    await waitFor(() => expect(view.getByTestId('edit-face-verify-cta')).toBeTruthy())

    const fileInputs = view.container.querySelectorAll('input[type="file"]')
    fireEvent.change(fileInputs[0], { target: { files: [makeFile()] } })
    await waitFor(() => expect(view.container.querySelector('[data-testid="edit-id-photo-uploading"]')).toBeTruthy())

    const uploadingHint = view.container.querySelector('[data-testid="edit-id-photo-uploading"]')
    const uploadingHintVisible = uploadingHint && uploadingHint.textContent.includes('证件照正在上传，请稍候') ? 1 : 0

    const cta = view.getByTestId('edit-face-verify-cta')
    fireEvent.click(cta)
    const toastTexts = toastSpy.mock.calls.map(([msg]) => String(msg))
    const blockedByToast = toastTexts.some((msg) => msg.includes('证件照正在上传，请稍候')) ? 1 : 0
    const noNav = view.container.querySelector('[data-testid="face-verify-probe"]') ? 0 : 1
    const dimmed = cta.style.opacity === '0.5' ? 1 : 0

    emit(`CTA_BLOCKED_UPLOADING_H5=${blockedByToast}`)
    emit(`CTA_NO_NAV_UPLOADING_H5=${noNav}`)
    emit(`CTA_DISABLED_VISUAL=${dimmed}`)
    emit(`UPLOADING_HINT_VISIBLE=${uploadingHintVisible}`)

    expect(blockedByToast).toBe(1)
    expect(noNav).toBe(1)
    expect(dimmed).toBe(1)
    expect(uploadingHintVisible).toBe(1)
  })

  it('weapp: uploading blocks CTA with toast and no Taro.navigateTo', async () => {
    platformMock.__envState.miniProgram = true
    const navigateToSpy = vi.spyOn(Taro, 'navigateTo').mockImplementation(() => {})
    vi.spyOn(Taro, 'chooseImage').mockResolvedValue({ tempFilePaths: ['/tmp/other-3531.jpg'] })
    const pendingUpload = new Promise(() => {})
    vi.spyOn(Taro, 'uploadFile').mockImplementation(() => pendingUpload)

    const fetchMock = vi.fn((input) => {
      const url = String(input)
      if (url.includes('/users/me')) {
        return Promise.resolve(jsonBody(200, { code: 20000, data: meData() }))
      }
      return Promise.resolve(jsonBody(200, { code: 20000, data: {} }))
    })
    vi.stubGlobal('fetch', fetchMock)

    const view = renderProfile()
    await waitFor(() => expect(view.getByTestId('edit-face-verify-cta')).toBeTruthy())

    // #3562: 第二证件上传前必须先选择类型（D5 必选门禁）；选 student 后走同一上传槽。
    const typePicker = view.container.querySelector('[data-testid="edit-second-doc-type-picker"]')
    expect(typePicker, 'second-doc type picker must render').toBeTruthy()
    const propsKey = Object.keys(typePicker).find((k) => k.startsWith('__reactProps$'))
    await act(async () => {
      typePicker[propsKey].onChange({ detail: { value: 0 }, target: { value: '0' } }) // student
    })
    // 正面/反面已有照片；空白的「第二证件」槽位提供 weapp 上传入口。
    fireEvent.click(view.getByText('点击上传'))
    await waitFor(() => expect(view.container.querySelector('[data-testid="edit-id-photo-uploading"]')).toBeTruthy())

    fireEvent.click(view.getByTestId('edit-face-verify-cta'))
    const toastTexts = toastSpy.mock.calls.map(([msg]) => String(msg))
    const blockedByToast = toastTexts.some((msg) => msg.includes('证件照正在上传，请稍候')) ? 1 : 0
    const noNav = navigateToSpy.mock.calls.length === 0 ? 1 : 0

    emit(`CTA_BLOCKED_UPLOADING_WEAPP=${blockedByToast}`)
    emit(`CTA_NO_NAV_UPLOADING_WEAPP=${noNav}`)

    expect(blockedByToast).toBe(1)
    expect(noNav).toBe(1)
  })
})

describe('R2 上传失败阻断 CTA + 持久失败反馈 + 重试恢复', () => {
  it('blocks CTA while failed, shows persistent reason, and recovers after successful retry', async () => {
    platformMock.__envState.miniProgram = false
    const meState = { data: meData() }
    const uploadResponse = {
      data: { code: 20000, data: { url: '/uploads/media/front-3531.jpg' } },
    }
    let uploadCalls = 0
    const fetchMock = vi.fn((input, init) => {
      const url = String(input)
      if (url.includes('/users/me') && (!init || (init.method || 'GET') === 'GET')) {
        return Promise.resolve(jsonBody(200, { code: 20000, data: meState.data }))
      }
      if (url.includes('/user/id-photo') && init && init.method === 'POST') {
        uploadCalls += 1
        if (uploadCalls === 1) {
          return Promise.resolve(jsonBody(500, { code: 50015, message: 'internal error' }))
        }
        meState.data = { ...meState.data, id_photo_front: uploadResponse.data.data.url }
        return Promise.resolve(jsonBody(200, uploadResponse.data))
      }
      return Promise.resolve(jsonBody(200, { code: 20000, data: {} }))
    })
    vi.stubGlobal('fetch', fetchMock)

    const view = renderProfile()
    await waitFor(() => expect(view.getByTestId('edit-face-verify-cta')).toBeTruthy())

    const fileInputs = view.container.querySelectorAll('input[type="file"]')
    fireEvent.change(fileInputs[0], { target: { files: [makeFile()] } })

    await waitFor(() => expect(alertSpy).toHaveBeenCalled())
    const failureReason = String(alertSpy.mock.calls.at(-1)[0] || '')
    expect(failureReason.length).toBeGreaterThan(0)

    await waitFor(() => expect(view.container.querySelector('[data-testid="edit-id-photo-upload-failed"]')).toBeTruthy())
    const failedHint = view.container.querySelector('[data-testid="edit-id-photo-upload-failed"]')
    const failedHintText = failedHint.textContent || ''
    const failedHintVisible = failedHintText.includes('证件照上传未成功') && failedHintText.includes('身份证正面') ? 1 : 0
    const failedHintHasReason = failedHintText.includes(failureReason) ? 1 : 0

    fireEvent.click(view.getByTestId('edit-face-verify-cta'))
    const blockedToast = toastSpy.mock.calls
      .map(([msg]) => String(msg))
      .find((msg) => msg.includes('证件照上传未成功') && msg.includes('请重新上传后再发起人脸识别')) || ''
    const blockedFailed = blockedToast && blockedToast.includes('身份证正面') ? 1 : 0
    const noNavFailed = view.container.querySelector('[data-testid="face-verify-probe"]') ? 0 : 1

    // 重试上传成功 → 失败提示消失、已保存提示出现、CTA 可跳转
    fireEvent.change(fileInputs[0], { target: { files: [makeFile('retry.jpg')] } })
    await waitFor(() => expect(view.container.querySelector('[data-testid="edit-id-photo-saved"]')).toBeTruthy())
    await waitFor(() => expect(view.container.querySelector('[data-testid="edit-id-photo-upload-failed"]')).toBeNull())

    fireEvent.click(view.getByTestId('edit-face-verify-cta'))
    await waitFor(() => expect(view.container.querySelector('[data-testid="face-verify-probe"]')).toBeTruthy())
    const recovered = view.container.querySelector('[data-testid="face-verify-probe"]') ? 1 : 0

    emit(`CTA_BLOCKED_FAILED=${blockedFailed}`)
    emit(`CTA_NO_NAV_FAILED=${noNavFailed}`)
    emit(`FAILED_HINT_VISIBLE=${failedHintVisible}`)
    emit(`FAILED_HINT_HAS_REASON=${failedHintHasReason}`)
    emit(`CTA_RECOVER_AFTER_RETRY=${recovered}`)

    expect(blockedFailed).toBe(1)
    expect(noNavFailed).toBe(1)
    expect(failedHintVisible).toBe(1)
    expect(failedHintHasReason).toBe(1)
    expect(recovered).toBe(1)
  })
})

describe('R3 离页卸载/重挂恢复上传结果', () => {
  it('restores saved state, syncs new photo URL and allows CTA after upload completes while unmounted', async () => {
    platformMock.__envState.miniProgram = false
    const newUrl = '/uploads/media/front-3531-new.jpg'
    const meState = { data: meData() }
    let resolveUpload
    const pendingUpload = new Promise((resolve) => { resolveUpload = resolve })
    const fetchMock = vi.fn((input, init) => {
      const url = String(input)
      if (url.includes('/users/me') && (!init || (init.method || 'GET') === 'GET')) {
        return Promise.resolve(jsonBody(200, { code: 20000, data: meState.data }))
      }
      if (url.includes('/user/id-photo') && init && init.method === 'POST') return pendingUpload
      return Promise.resolve(jsonBody(200, { code: 20000, data: {} }))
    })
    vi.stubGlobal('fetch', fetchMock)

    const view = renderProfile()
    await waitFor(() => expect(view.getByTestId('edit-face-verify-cta')).toBeTruthy())
    const fileInputs = view.container.querySelectorAll('input[type="file"]')
    fireEvent.change(fileInputs[0], { target: { files: [makeFile()] } })
    await waitFor(() => expect(view.container.querySelector('[data-testid="edit-id-photo-uploading"]')).toBeTruthy())

    view.unmount()
    await act(async () => {
      meState.data = { ...meState.data, id_photo_front: newUrl }
      resolveUpload(jsonBody(200, { code: 20000, data: { url: newUrl } }))
    })
    await waitFor(() => expect(getSnapshot().saved).toBe(true))
    await waitFor(() => expect(Object.keys(getSnapshot().uploading).length).toBe(0))

    const remount = renderProfile()
    await waitFor(() => expect(remount.getByTestId('edit-face-verify-cta')).toBeTruthy())
    await waitFor(() => expect(remount.container.querySelector('[data-testid="edit-id-photo-saved"]')).toBeTruthy())
    await waitFor(() => expect(remount.container.querySelector(`img[src="${newUrl}"]`)).toBeTruthy())

    const savedHintPresent = remount.container.querySelector('[data-testid="edit-id-photo-saved"]') ? 1 : 0
    const remountUrlSynced = remount.container.querySelector(`img[src="${newUrl}"]`) ? 1 : 0

    // #3531 D3 负例敏感断言：uploader 已挂载并渲染旧 URL，随后 initialUrl prop
    // 更新为新 URL（不 remount）时必须同步刷新 img[src]。旧逻辑
    // `if (initialUrl && !url) setUrl(initialUrl)` 在 url 非空时保持旧图 → 0。
    const oldUrl = '/uploads/media/front-3531-old.jpg'
    const uploaderView = render(<IdPhotoUploader side="front" initialUrl={oldUrl} />)
    await waitFor(() => expect(uploaderView.container.querySelector(`img[src="${oldUrl}"]`)).toBeTruthy())
    uploaderView.rerender(<IdPhotoUploader side="front" initialUrl={newUrl} />)
    const propUrlSynced = uploaderView.container.querySelector(`img[src="${newUrl}"]`) ? 1 : 0
    uploaderView.unmount()

    const urlSynced = remountUrlSynced && propUrlSynced ? 1 : 0

    fireEvent.click(remount.getByTestId('edit-face-verify-cta'))
    await waitFor(() => expect(remount.container.querySelector('[data-testid="face-verify-probe"]')).toBeTruthy())

    const savedRestored = savedHintPresent && remount.container.querySelector('[data-testid="face-verify-probe"]') ? 1 : 0

    emit(`RESTORE_SAVED_AFTER_REMOUNT=${savedRestored}`)
    emit(`RESTORE_PHOTO_URL_SYNC=${urlSynced}`)

    expect(savedRestored).toBe(1)
    expect(urlSynced).toBe(1)
  })

  it('restores failed state after unmount and keeps CTA blocked', async () => {
    platformMock.__envState.miniProgram = false
    let rejectUpload
    const pendingUpload = new Promise((resolve, reject) => { rejectUpload = reject })
    const fetchMock = vi.fn((input, init) => {
      const url = String(input)
      if (url.includes('/users/me') && (!init || (init.method || 'GET') === 'GET')) {
        return Promise.resolve(jsonBody(200, { code: 20000, data: meData() }))
      }
      if (url.includes('/user/id-photo') && init && init.method === 'POST') return pendingUpload
      return Promise.resolve(jsonBody(200, { code: 20000, data: {} }))
    })
    vi.stubGlobal('fetch', fetchMock)

    const view = renderProfile()
    await waitFor(() => expect(view.getByTestId('edit-face-verify-cta')).toBeTruthy())
    const fileInputs = view.container.querySelectorAll('input[type="file"]')
    fireEvent.change(fileInputs[0], { target: { files: [makeFile()] } })
    await waitFor(() => expect(view.container.querySelector('[data-testid="edit-id-photo-uploading"]')).toBeTruthy())

    view.unmount()
    await act(async () => {
      rejectUpload(new Error('NetworkError'))
    })
    await waitFor(() => expect(getSnapshot().failures.front).toBeTruthy())
    const failureReason = String(getSnapshot().failures.front)

    const remount = renderProfile()
    await waitFor(() => expect(remount.getByTestId('edit-face-verify-cta')).toBeTruthy())
    await waitFor(() => expect(remount.container.querySelector('[data-testid="edit-id-photo-upload-failed"]')).toBeTruthy())
    const failedHint = remount.container.querySelector('[data-testid="edit-id-photo-upload-failed"]')
    const failedRestored = failedHint
      && (failedHint.textContent || '').includes('证件照上传未成功')
      && (failedHint.textContent || '').includes('身份证正面') ? 1 : 0
    expect((failedHint.textContent || '')).toContain(failureReason)

    fireEvent.click(remount.getByTestId('edit-face-verify-cta'))
    const blocked = toastSpy.mock.calls
      .map(([msg]) => String(msg))
      .some((msg) => msg.includes('证件照上传未成功') && msg.includes('请重新上传后再发起人脸识别'))
    const noNav = remount.container.querySelector('[data-testid="face-verify-probe"]') ? 0 : 1
    const failureBlocksCta = blocked && noNav ? 1 : 0

    emit(`RESTORE_FAILURE_AFTER_REMOUNT=${failedRestored}`)
    emit(`RESTORE_FAILURE_BLOCKS_CTA=${failureBlocksCta}`)

    expect(failedRestored).toBe(1)
    expect(failureBlocksCta).toBe(1)
  })
})
