// #3518 R4: 第二证件驳回后编辑资料重提入口（H5 + weapp 真实 render/fireEvent）。
import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { render, fireEvent, waitFor, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import Taro from '@tarojs/taro'
import { dialog } from '../../src/platform'
import * as platformMock from '../../src/platform'
import EditProfile from '../../src/pages-weapp/profile/edit/EditProfile'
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

const rejectReason = '第二证件照片不清晰，请重新拍摄'
const meData = (status) => ({
  name: '张三',
  real_name: '张三',
  nickname: '张三',
  phone: '13800000000',
  email: 'a@example.com',
  id_photo_front: '/uploads/media/front-3518.jpg',
  id_photo_back: '/uploads/media/back-3518.jpg',
  id_photo_other: '/uploads/media/other-3518-old.jpg',
  id_photo_other_verified: status === 'approved',
  id_photo_other_type: 'student',
  id_photo_other_status: status,
  id_photo_other_reject_reason: status === 'rejected' ? rejectReason : '',
  face_verified: true,
  face_verified_at: '2026-08-01T10:00:00Z',
  id_verify_status: 'verified',
  id_verify_reject_reason: '',
})

const jsonBody = (status, body) => ({
  ok: status >= 200 && status < 300,
  status,
  headers: { get: () => 'application/json' },
  json: async () => body,
  text: async () => JSON.stringify(body),
  clone() { return this },
})

const renderProfile = () => render(
  <MemoryRouter initialEntries={['/profile/edit']}>
    <Routes>
      <Route path="/profile/edit" element={<EditProfile />} />
      <Route path="/face-verify" element={<div data-testid="face-verify-probe">FACE_VERIFY_PAGE</div>} />
    </Routes>
  </MemoryRouter>,
)

const TYPE_LABELS = ['学生证', '教职工证', '工作证', '其他']
// H5 renders a native <select> with real <option> children; count DOM options.
const typeOptionCount = () => {
  const el = document.querySelector('select[data-testid$="second-doc-type-picker"]')
  if (!el) return 0
  return Array.from(el.options || [])
    .map((o) => String(o.textContent || '').trim())
    .filter((l) => TYPE_LABELS.includes(l)).length
}
const bodyText = () => document.body.textContent || ''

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

describe('R4 第二证件驳回后重提（H5）', () => {
  it('shows rejected panel + reason + CTA, H5 file picker triggers side=other upload, refresh -> pending, keeps face_verified, no face nav, no type select', async () => {
    platformMock.__envState.miniProgram = false
    let uploaded = false
    const uploadSides = []
    const uploadTypes = []
    const fetchMock = vi.fn((input, init) => {
      const url = String(input)
      const method = (init && init.method) || 'GET'
      if (url.includes('/users/me') && method === 'GET') {
        return Promise.resolve(jsonBody(200, { code: 20000, data: meData(uploaded ? 'pending' : 'rejected') }))
      }
      if (url.includes('/user/id-photo') && method === 'POST') {
        const side = init && init.body && typeof init.body.get === 'function' ? init.body.get('side') : ''
        uploadSides.push(side)
        if (init && init.body && typeof init.body.get === 'function') uploadTypes.push(init.body.get('second_doc_type'))
        uploaded = true
        return Promise.resolve(jsonBody(200, { code: 20000, data: { url: '/uploads/media/other-3518-new.jpg', side: 'other' } }))
      }
      return Promise.resolve(jsonBody(200, { code: 20000, data: {} }))
    })
    vi.stubGlobal('fetch', fetchMock)

    const view = renderProfile()
    await waitFor(() => expect(view.getByTestId('second-doc-rejected')).toBeTruthy())
    const panelText = view.getByTestId('second-doc-rejected').textContent || ''
    const panelOK = panelText.includes('第二证件审核未通过') ? 1 : 0
    const reasonOK = panelText.includes('驳回原因：') && panelText.includes(rejectReason) ? 1 : 0
    const cta = view.getByTestId('second-doc-resubmit')
    const ctaOK = cta && (cta.textContent || '').includes('重新提交第二证件照') ? 1 : 0

    let clickedInput = null
    const clickSpy = vi.spyOn(HTMLInputElement.prototype, 'click').mockImplementation(function clickStub() {
      clickedInput = this
    })
    fireEvent.click(cta)
    const fileInputClicked = clickSpy.mock.calls.length > 0 && clickedInput ? 1 : 0

    const file = new File(['fake-image'], 'other-3518.jpg', { type: 'image/jpeg' })
    fireEvent.change(clickedInput, { target: { files: [file] } })
    await waitFor(() => expect(uploadSides.length).toBeGreaterThan(0))
    const uploadsOther = uploadSides.includes('other') ? 1 : 0
    const uploadHasType = uploadTypes.includes('student') ? 1 : 0

    await waitFor(() => {
      expect(view.container.querySelector('[data-testid="second-doc-pending"]')).toBeTruthy()
    })
    const pendingAfterSubmit = bodyText().includes('第二证件照审核中') ? 1 : 0
    const faceVerifiedKept = bodyText().includes('已认证') && bodyText().includes('张三') ? 1 : 0
    const noFaceNav = view.container.querySelector('[data-testid="face-verify-probe"]') ? 0 : 1
    const typeSelectOk = typeOptionCount() === 4 && bodyText().includes('第二证件类型') && uploadHasType ? 1 : 0

    emit(`R4_H5_REJECTED_PANEL=${panelOK}`)
    emit(`R4_H5_REJECT_REASON=${reasonOK}`)
    emit(`R4_H5_RESUBMIT_CTA=${ctaOK}`)
    emit(`R4_H5_RESUBMIT_UPLOADS_OTHER=${fileInputClicked && uploadsOther ? 1 : 0}`)
    emit(`R4_H5_PENDING_AFTER_SUBMIT=${pendingAfterSubmit}`)
    emit(`R4_H5_FACE_VERIFIED_KEPT=${faceVerifiedKept}`)
    emit(`R4_H5_NO_FACE_NAV=${noFaceNav}`)

    expect(panelOK).toBe(1)
    expect(reasonOK).toBe(1)
    expect(ctaOK).toBe(1)
    expect(fileInputClicked).toBe(1)
    expect(uploadsOther).toBe(1)
    expect(pendingAfterSubmit).toBe(1)
    expect(faceVerifiedKept).toBe(1)
    expect(noFaceNav).toBe(1)
    expect(typeSelectOk).toBe(1)
  })
})

describe('R4 第二证件驳回后重提（weapp）', () => {
  it('CTA invokes Taro.chooseImage, uploads side=other, refresh -> pending, keeps face_verified, no face navigation, no type select', async () => {
    platformMock.__envState.miniProgram = true
    const navigateToSpy = vi.spyOn(Taro, 'navigateTo').mockImplementation(() => {})
    let uploaded = false
    const uploadSides = []
    const uploadTypes = []
    vi.spyOn(Taro, 'chooseImage').mockResolvedValue({ tempFilePaths: ['/tmp/other-3518.jpg'] })
    vi.spyOn(Taro, 'uploadFile').mockImplementation((opts) => {
      uploadSides.push(opts?.formData?.side || '')
      uploadTypes.push(opts?.formData?.second_doc_type || '')
      uploaded = true
      return Promise.resolve({
        statusCode: 200,
        data: JSON.stringify({ code: 20000, data: { url: '/uploads/media/other-3518-new.jpg', side: 'other' } }),
      })
    })
    const fetchMock = vi.fn((input) => {
      const url = String(input)
      if (url.includes('/users/me')) {
        return Promise.resolve(jsonBody(200, { code: 20000, data: meData(uploaded ? 'pending' : 'rejected') }))
      }
      return Promise.resolve(jsonBody(200, { code: 20000, data: {} }))
    })
    vi.stubGlobal('fetch', fetchMock)

    const view = renderProfile()
    await waitFor(() => expect(view.getByTestId('second-doc-rejected')).toBeTruthy())
    const cta = view.getByTestId('second-doc-resubmit')
    const ctaOK = cta && (cta.textContent || '').includes('重新提交第二证件照') ? 1 : 0

    fireEvent.click(cta)
    await waitFor(() => expect(Taro.chooseImage).toHaveBeenCalled())
    const chooseImageCalled = Taro.chooseImage.mock.calls.length > 0 ? 1 : 0
    await waitFor(() => expect(uploadSides.length).toBeGreaterThan(0))
    const uploadsOther = uploadSides.includes('other') ? 1 : 0
    const uploadHasType = uploadTypes.includes('student') ? 1 : 0

    await waitFor(() => {
      expect(view.container.querySelector('[data-testid="second-doc-pending"]')).toBeTruthy()
    })
    const pendingAfterSubmit = bodyText().includes('第二证件照审核中') ? 1 : 0
    const faceVerifiedKept = bodyText().includes('已认证') && bodyText().includes('张三') ? 1 : 0
    const noFaceNav = navigateToSpy.mock.calls.every(([arg]) => !String(arg?.url || '').includes('/face-verify')) ? 1 : 0
    const typePickerShown = document.querySelector('[data-testid="edit-second-doc-type-picker"]') ? 1 : 0
    const typeSelectOk = typePickerShown && bodyText().includes('第二证件类型') && uploadHasType ? 1 : 0

    emit(`R4_WEAPP_RESUBMIT_CTA=${ctaOK}`)
    emit(`R4_WEAPP_CHOOSE_IMAGE=${chooseImageCalled}`)
    emit(`R4_WEAPP_UPLOAD_OTHER=${uploadsOther}`)
    emit(`R4_WEAPP_PENDING_AFTER_SUBMIT=${pendingAfterSubmit}`)
    emit(`R4_WEAPP_NO_FACE_NAV=${noFaceNav}`)

    expect(ctaOK).toBe(1)
    expect(chooseImageCalled).toBe(1)
    expect(uploadsOther).toBe(1)
    expect(pendingAfterSubmit).toBe(1)
    expect(faceVerifiedKept).toBe(1)
    expect(noFaceNav).toBe(1)
    expect(typeSelectOk).toBe(1)
  })
})
