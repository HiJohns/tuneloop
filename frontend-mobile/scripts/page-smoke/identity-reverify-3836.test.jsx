// #3836: after the primary ID card photos are replaced/re-uploaded the edit
// profile page must show "待完成人脸识别" + "发起人脸识别" CTA (uploaded), never
// the pending-review copy, and the invalidation hint must stay visible. Both
// H5 and weapp render the shared EditProfile.jsx; each platform is verified in
// its own describe and emits its own contract tokens.
import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { cleanup, fireEvent, screen, waitFor } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import Taro from '@tarojs/taro'
import * as platformMock from '../../src/platform'
import EditProfile from '../../src/pages-weapp/profile/edit/EditProfile'
import { captureRender } from './harness'
import { customerToken } from './mock-platform'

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
vi.mock('../../src/components/IdPhotoUploader', () => ({ default: () => <div data-testid="id-photo-uploader-mock" /> }))
vi.mock('../../src/components/AddressManager', () => ({ default: () => null }))

const emit = (token) => process.stdout.write(`${token}\n`)

const jsonBody = (status, body) => ({
  ok: status >= 200 && status < 300,
  status,
  headers: { get: () => 'application/json' },
  json: async () => body,
  text: async () => JSON.stringify(body),
  clone() { return this },
})

const meData = {
  name: '张三',
  nickname: '张三',
  phone: '13800000000',
  email: 'a@example.com',
  id_photo_front: '/uploads/media/front-3836.jpg',
  id_photo_back: '/uploads/media/back-3836.jpg',
  id_verify_status: 'uploaded',
  face_verified: false,
  identity_invalidated_at: '2026-12-30T05:07:20Z',
  identity_invalidation_reason: 'id_photo_front_changed',
  id_photo_other_status: 'none',
}

const stubFetch = () => vi.fn((input) => {
  const url = String(input)
  if (url.includes('/users/me')) return Promise.resolve(jsonBody(200, { code: 20000, data: meData }))
  return Promise.resolve(jsonBody(200, { code: 20000, data: {} }))
})

const renderProfile = () => (
  <MemoryRouter initialEntries={['/profile/edit']}>
    <Routes>
      <Route path="/profile/edit" element={<EditProfile />} />
      <Route path="/face-verify" element={<div data-testid="face-verify-probe">FACE_VERIFY_PAGE</div>} />
    </Routes>
  </MemoryRouter>
)

beforeEach(() => {
  window.localStorage.setItem('token', customerToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
  vi.stubGlobal('fetch', stubFetch())
})

afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})

describe('H5 identity reverify after re-upload', () => {
  it('shows uploaded pending-face copy + CTA + invalidation hint and navigates', async () => {
    platformMock.__envState.miniProgram = false
    const errors = await captureRender(renderProfile(), 200)
    await waitFor(() => expect(screen.getByTestId('edit-face-verify-cta')).toBeTruthy())

    const bodyText = document.body.textContent || ''
    const showsPendingFace = bodyText.includes('待完成人脸识别') ? 1 : 0
    const noPendingReviewCopy = !bodyText.includes('已提交人脸采样') && !bodyText.includes('实名认证待审核') ? 1 : 0
    const cta = screen.getByTestId('edit-face-verify-cta')
    const ctaVisible = cta && (cta.textContent || '').includes('发起人脸识别') ? 1 : 0
    const hint = screen.getByTestId('edit-identity-invalidated-hint')
    const hintVisible = hint && (hint.textContent || '').includes('证件已变更，需重新完成实名核身') ? 1 : 0

    fireEvent.click(cta)
    await waitFor(() => expect(screen.getByTestId('face-verify-probe')).toBeTruthy())
    const ctaNavigates = screen.getByTestId('face-verify-probe') ? 1 : 0

    emit(`H5_REUPLOAD_UPLOADED_SHOWS_PENDING_FACE=${showsPendingFace}`)
    emit(`H5_REUPLOAD_NO_PENDING_REVIEW_COPY=${noPendingReviewCopy}`)
    emit(`H5_REUPLOAD_CTA_VISIBLE=${ctaVisible}`)
    emit(`H5_REUPLOAD_CTA_NAVIGATES=${ctaNavigates}`)
    emit(`H5_INVALIDATED_HINT_VISIBLE=${hintVisible}`)
    emit(`H5_RENDER_ERRORS=${errors.length}`)

    expect(showsPendingFace).toBe(1)
    expect(noPendingReviewCopy).toBe(1)
    expect(ctaVisible).toBe(1)
    expect(ctaNavigates).toBe(1)
    expect(hintVisible).toBe(1)
    expect(errors.length).toBe(0)
  })
})

describe('WEAPP identity reverify after re-upload', () => {
  it('shows uploaded pending-face copy + CTA + invalidation hint and calls Taro.navigateTo', async () => {
    platformMock.__envState.miniProgram = true
    const navigateToSpy = vi.spyOn(Taro, 'navigateTo').mockImplementation(() => {})
    const errors = await captureRender(renderProfile(), 200)
    await waitFor(() => expect(screen.getByTestId('edit-face-verify-cta')).toBeTruthy())

    const bodyText = document.body.textContent || ''
    const showsPendingFace = bodyText.includes('待完成人脸识别') ? 1 : 0
    const noPendingReviewCopy = !bodyText.includes('已提交人脸采样') && !bodyText.includes('实名认证待审核') ? 1 : 0
    const cta = screen.getByTestId('edit-face-verify-cta')
    const ctaVisible = cta && (cta.textContent || '').includes('发起人脸识别') ? 1 : 0
    const hint = screen.getByTestId('edit-identity-invalidated-hint')
    const hintVisible = hint && (hint.textContent || '').includes('证件已变更，需重新完成实名核身') ? 1 : 0

    fireEvent.click(cta)
    await waitFor(() => expect(navigateToSpy).toHaveBeenCalled())
    const ctaNavigates = navigateToSpy.mock.calls.some(
      ([arg]) => arg && arg.url === '/pages-weapp/face-verify/index',
    ) ? 1 : 0

    emit(`WEAPP_REUPLOAD_UPLOADED_SHOWS_PENDING_FACE=${showsPendingFace}`)
    emit(`WEAPP_REUPLOAD_NO_PENDING_REVIEW_COPY=${noPendingReviewCopy}`)
    emit(`WEAPP_REUPLOAD_CTA_VISIBLE=${ctaVisible}`)
    emit(`WEAPP_REUPLOAD_CTA_NAVIGATES=${ctaNavigates}`)
    emit(`WEAPP_INVALIDATED_HINT_VISIBLE=${hintVisible}`)
    emit(`WEAPP_RENDER_ERRORS=${errors.length}`)

    expect(showsPendingFace).toBe(1)
    expect(noPendingReviewCopy).toBe(1)
    expect(ctaVisible).toBe(1)
    expect(ctaNavigates).toBe(1)
    expect(hintVisible).toBe(1)
    expect(errors.length).toBe(0)
  })
})
