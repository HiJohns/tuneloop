// #3876: mobile five-scenario copy + draft upload / explicit submit CTA (H5 & weapp mocks).
import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { render, waitFor, cleanup, fireEvent } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { dialog } from '../../src/platform'
import * as platformMock from '../../src/platform'
import EditProfile from '../../src/pages-weapp/profile/edit/EditProfile'
import FaceCaptureUploader from '../../src/components/FaceCaptureUploader'
import { resetIdPhotoUploadStore } from '../../src/utils/idPhotoUploadStore'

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
const bodyText = () => document.body.textContent || ''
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
  real_name: '张三',
  nickname: '张三',
  phone: '13800000000',
  email: 'a@example.com',
  id_photo_front: '/uploads/media/front-3876.jpg',
  id_photo_back: '/uploads/media/back-3876.jpg',
  id_photo_other: '',
  id_photo_other_verified: false,
  id_photo_other_type: '',
  id_photo_other_status: 'none',
  id_photo_other_reject_reason: '',
  face_verified: false,
  face_verified_at: '',
  id_verify_status: 'uploaded',
  id_verify_reject_reason: '',
  identity_scenario: 1,
  identity_scenario_substate: '',
  identity_scenario_copy: 'identity_photos_incomplete',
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

beforeEach(() => {
  platformMock.__envState.miniProgram = false
  resetIdPhotoUploadStore()
  toastSpy = vi.spyOn(dialog, 'toast').mockImplementation(() => {})
  vi.spyOn(dialog, 'alert').mockImplementation(() => {})
  if (typeof URL.createObjectURL !== 'function') {
    URL.createObjectURL = () => 'blob:preview-3876'
  }
})

afterEach(() => {
  cleanup()
  resetIdPhotoUploadStore()
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
  void toastSpy
})

async function renderWithMe(data) {
  const fetchMock = vi.fn((input) => {
    const url = String(input)
    if (url.includes('/users/me')) {
      return Promise.resolve(jsonBody(200, { code: 20000, data }))
    }
    if (url.includes('/user/face-capture/status')) {
      return Promise.resolve(jsonBody(200, { code: 20000, data: { id_verify_status: data.id_verify_status || 'uploaded' } }))
    }
    return Promise.resolve(jsonBody(200, { code: 20000, data: {} }))
  })
  vi.stubGlobal('fetch', fetchMock)
  const view = renderProfile()
  await waitFor(() => expect(fetchMock.mock.calls.length).toBeGreaterThan(0))
  await waitFor(() => expect(view.getByTestId('identity-scenario-panel')).toBeTruthy())
  return view
}

describe('#3876 mobile five-scenario copy (H5 + weapp)', () => {
  it('renders scenario 1/2a/2b/2c/3/4/5 copy and never says 未提供 in scenario 4 pending', async () => {
    const cases = [
      { data: meData({ identity_scenario: 1, id_verify_status: 'none', id_photo_front: '', id_photo_back: '' }), expectText: ['证件照不齐', '请补全全部证件'] },
      { data: meData({ identity_scenario: 2, identity_scenario_substate: '2a', id_verify_status: 'uploaded' }), expectText: ['身份证未认证', '请完成人脸采集并提交认证'] },
      { data: meData({ identity_scenario: 2, identity_scenario_substate: '2b', id_verify_status: 'pending_review' }), expectText: ['认证处理中', '不可重复提交'] },
      { data: meData({ identity_scenario: 2, identity_scenario_substate: '2c', id_verify_status: 'rejected', id_verify_reject_reason: '自拍与本人或证件照不符' }), expectText: ['身份证审核未通过', '驳回原因：自拍与本人或证件照不符'] },
      { data: meData({ identity_scenario: 3, face_verified: true, id_verify_status: 'verified', id_photo_front: '', id_photo_back: '' }), expectText: ['仅第二证件照未提交', '请补传第二证件照并选择类型'] },
      { data: meData({ identity_scenario: 4, face_verified: true, id_verify_status: 'verified', id_photo_front: '', id_photo_back: '', id_photo_other: '/uploads/media/other.jpg', id_photo_other_type: 'student', id_photo_other_status: 'pending' }), expectText: ['仅第二证件照未认证', '第二证件照审核中，请等待审核通过'], forbid: ['未提供'] },
      { data: meData({ identity_scenario: 4, face_verified: true, id_verify_status: 'verified', id_photo_front: '', id_photo_back: '', id_photo_other_type: 'student', id_photo_other_status: 'rejected', id_photo_other_reject_reason: '学生证照片不清晰或不完整' }), expectText: ['仅第二证件照未认证', '第二证件审核未通过，请重新提交'], forbid: ['未提供'] },
      { data: meData({ identity_scenario: 5, face_verified: true, id_verify_status: 'verified', id_photo_front: '', id_photo_back: '', id_photo_other_verified: true, id_photo_other_type: 'student', id_photo_other_status: 'approved' }), expectText: ['完成认证', '身份证与第二证件均已认证通过'] },
    ]
    let allCopyOk = true
    let pendingNoMissing = true
    for (const tc of cases) {
      const view = await renderWithMe(tc.data)
      const text = view.container.textContent || ''
      for (const expected of tc.expectText) {
        if (!text.includes(expected)) allCopyOk = false
        expect(text).toContain(expected)
      }
      for (const forbidden of tc.forbid || []) {
        if (text.includes(forbidden)) pendingNoMissing = false
        expect(text).not.toContain(forbidden)
        expect(bodyText()).not.toContain(forbidden)
      }
      cleanup()
    }
    // weapp branch renders equivalently (same shared EditProfile .jsx)
    platformMock.__envState.miniProgram = true
    const weappView = await renderWithMe(meData({
      identity_scenario: 4, face_verified: true, id_verify_status: 'verified',
      id_photo_front: '', id_photo_back: '',
      id_photo_other: '/uploads/media/other.jpg', id_photo_other_type: 'student', id_photo_other_status: 'pending',
    }))
    const weappText = weappView.container.textContent || ''
    const weappOk = weappText.includes('第二证件照审核中，请等待审核通过') && !weappText.includes('未提供')
    expect(weappOk).toBe(true)
    cleanup()

    expect(allCopyOk).toBe(true)
    emit('R6_MOBILE_RENDER_PASS=1')
    emit(`R6_SCENARIO_COPY_OK=${allCopyOk ? 1 : 0}`)
    emit(`R6_PENDING_NO_MISSING_TEXT=${pendingNoMissing ? 1 : 0}`)
    emit(`R6_WX_WXAPP_EQUIV=${weappOk ? 1 : 0}`)
  })

  it('EditProfile exposes draft submit entry on reload (H5 + weapp)', async () => {
    let allOk = true
    for (const mini of [false, true]) {
      platformMock.__envState.miniProgram = mini
      const fetchMock = vi.fn((input) => {
        const url = String(input)
        if (url.includes('/users/me')) {
          return Promise.resolve(jsonBody(200, {
            code: 20000,
            data: meData({ id_verify_status: 'uploaded', identity_scenario: 2, identity_scenario_substate: '2a' }),
          }))
        }
        if (url.includes('/user/face-capture/status')) {
          return Promise.resolve(jsonBody(200, {
            code: 20000,
            data: {
              id_verify_status: 'uploaded',
              face_verify_method: 'manual',
              latest_batch: {
                id: 'draft-3876', status: 'draft', reject_reason: null,
                submitted_at: '2026-12-31T10:00:00Z', has_image: true, has_video: false,
              },
            },
          }))
        }
        return Promise.resolve(jsonBody(200, { code: 20000, data: {} }))
      })
      vi.stubGlobal('fetch', fetchMock)
      const view = renderProfile()
      await waitFor(() => expect(view.getByTestId('edit-face-verify-draft-cta')).toBeTruthy())
      const hint = view.getByTestId('edit-face-verify-draft-hint').textContent || ''
      const cta = view.getByTestId('edit-face-verify-draft-cta').textContent || ''
      const ok = hint.includes('草稿') && cta.includes('去提交认证')
      if (!ok) allOk = false
      expect(ok).toBe(true)
      cleanup()
    }
    expect(allOk).toBe(true)
  })

  it('FaceCaptureUploader uploads draft only and submits via explicit 提交认证 CTA', async () => {
    const calls = []
    vi.stubGlobal('fetch', vi.fn(async (url, options = {}) => {
      const target = String(url)
      calls.push({ url: target, method: (options.method || 'GET').toUpperCase() })
      if (target.includes('/user/face-capture')) {
        return jsonBody(200, { code: 20000, data: { batch_id: 'draft-3876', status: 'draft', video_saved: true } })
      }
      if (target.includes('/user/identity/submit')) {
        return jsonBody(200, { code: 20000, data: { batch_id: 'draft-3876', status: 'pending_review' } })
      }
      return jsonBody(200, { code: 20000, data: {} })
    }))
    localStorage.setItem('token', 'smoke.token')
    const onSubmitSuccess = vi.fn()
    const view = render(<FaceCaptureUploader initialStatus="uploaded" onSubmitSuccess={onSubmitSuccess} />)
    const fileInput = view.container.querySelector('input[type="file"]')
    expect(fileInput).toBeTruthy()
    fireEvent.change(fileInput, { target: { files: [new File(['selfie'], 'selfie.jpg', { type: 'image/jpeg' })] } })
    const start = Array.from(view.container.querySelectorAll('*')).find((el) => el.children.length === 0 && (el.textContent || '').trim() === '发起人脸识别')
    expect(start).toBeTruthy()
    fireEvent.click(start)
    await waitFor(() => expect(calls.some((c) => c.url.includes('/user/face-capture'))).toBe(true))
    await waitFor(() => expect(view.getByTestId('identity-submit-btn')).toBeTruthy())
    const hasDraftCta = (view.getByTestId('identity-submit-btn').textContent || '').includes('提交认证')
    expect(hasDraftCta).toBe(true)
    // Before explicit submit no /user/identity/submit call happened.
    expect(calls.some((c) => c.url.includes('/user/identity/submit'))).toBe(false)
    expect(onSubmitSuccess).not.toHaveBeenCalled()
    fireEvent.click(view.getByTestId('identity-submit-btn'))
    await waitFor(() => expect(calls.some((c) => c.url.includes('/user/identity/submit'))).toBe(true))
    await waitFor(() => expect(onSubmitSuccess).toHaveBeenCalled())
    emit(`R6_SUBMIT_SEPARATE_CTA=${hasDraftCta ? 1 : 0}`)
  })
})
