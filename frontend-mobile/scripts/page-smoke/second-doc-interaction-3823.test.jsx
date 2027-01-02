// #3823 R2/R3: 编辑资料第二证件上传/重传交互（H5 + weapp，真实 render/fireEvent）。
// 覆盖：先选图后选类型不打断、保存前类型校验、选类型后自动上传带类型、
// 删除后保留类型并可重选直接上传、驳回旧缩略图隐藏+失效提示/CTA+重提新图。
import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { render, fireEvent, waitFor, cleanup, act, screen } from '@testing-library/react'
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
const makeFile = (name = 'other-3823.jpg') => new File(['fake-image'], name, { type: 'image/jpeg' })
const jsonBody = (status, body) => ({
  ok: status >= 200 && status < 300,
  status,
  headers: { get: () => 'application/json' },
  json: async () => body,
  text: async () => JSON.stringify(body),
  clone() { return this },
})
const bodyText = () => document.body.textContent || ''
const fileInputs = () => Array.from(document.querySelectorAll('input[type="file"]'))
const pickerEl = () => document.querySelector('[data-testid="edit-second-doc-type-picker"]')
const saveButton = () => Array.from(document.querySelectorAll('button'))
  .find((b) => String(b.textContent || '').trim() === '保存')
const typeToastShown = (toastSpy) => toastSpy.mock.calls
  .some(([m]) => String(m).includes('请先选择第二证件类型'))

const OLD_URL = '/uploads/media/other-3823-old.jpg'
const NEW_URL = '/uploads/media/other-3823-new.jpg'
const REJECT_REASON = '第二证件照片不清晰，请重新上传清晰、完整的第二证件照'

const meData = (overrides = {}) => ({
  name: '张三',
  nickname: '张三',
  phone: '13800000000',
  email: 'a@example.com',
  id_photo_front: '/uploads/media/front-3823.jpg',
  id_photo_back: '/uploads/media/back-3823.jpg',
  id_photo_other: '',
  id_photo_other_type: '',
  id_photo_other_verified: false,
  id_photo_other_status: '',
  id_photo_other_reject_reason: '',
  face_verified: false,
  id_verify_status: 'uploaded',
  ...overrides,
})

const renderEditProfile = () => render(
  <MemoryRouter initialEntries={['/profile/edit']}>
    <Routes>
      <Route path="/profile/edit" element={<EditProfile />} />
    </Routes>
  </MemoryRouter>,
)

const chooseTypeStudent = async () => {
  const el = pickerEl()
  const code = platformMock.__envState.miniProgram ? '0' : 'student'
  await act(async () => { fireEvent.change(el, { target: { value: code } }) })
}

let toastSpy
let alertSpy

beforeEach(() => {
  platformMock.__envState.miniProgram = false
  resetIdPhotoUploadStore()
  toastSpy = vi.spyOn(dialog, 'toast').mockImplementation(() => {})
  alertSpy = vi.spyOn(dialog, 'alert').mockImplementation(() => {})
  if (typeof URL.createObjectURL !== 'function') {
    URL.createObjectURL = () => 'blob:preview-3823'
  }
})

afterEach(() => {
  cleanup()
  resetIdPhotoUploadStore()
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})

describe('R2-H5 编辑资料第二证件交互（H5）', () => {
  it('先选图后选类型不打断、保存无类型阻断、选类型后自动上传带类型', async () => {
    platformMock.__envState.miniProgram = false
    const uploadForms = []
    const putBodies = []
    let uploaded = false
    const fetchMock = vi.fn(async (input, init = {}) => {
      const url = String(input)
      const method = String(init.method || 'GET').toUpperCase()
      if (url.includes('/users/me') && method === 'GET') {
        return jsonBody(200, {
          code: 20000,
          data: meData({
            id_photo_other: uploaded ? NEW_URL : '',
            id_photo_other_type: uploaded ? 'student' : '',
            id_photo_other_status: uploaded ? 'pending' : '',
          }),
        })
      }
      if (url.includes('/users/me') && method === 'PUT') {
        putBodies.push(JSON.parse(String(init.body || '{}')))
        return jsonBody(200, { code: 20000, data: { status: 'success' } })
      }
      if (url.includes('/user/id-photo') && method === 'POST') {
        uploadForms.push(init.body)
        uploaded = true
        return jsonBody(200, { code: 20000, data: { url: NEW_URL, side: 'other' } })
      }
      return jsonBody(200, { code: 20000, data: {} })
    })
    vi.stubGlobal('fetch', fetchMock)
    const view = renderEditProfile()
    await waitFor(() => expect(fileInputs().length).toBe(3))
    await waitFor(() => expect(fetchMock).toHaveBeenCalled())

    fireEvent.change(fileInputs()[2], { target: { files: [makeFile()] } })
    await waitFor(() => expect(view.container.querySelectorAll('img').length).toBe(3))
    const noTypeAlert = !alertSpy.mock.calls.some(([m]) => String(m).includes('请先选择第二证件类型'))
    const previewKept = view.container.querySelectorAll('img').length === 3
    const noPostBeforeType = uploadForms.length === 0
    const selectBeforeType = noTypeAlert && previewKept && noPostBeforeType ? 1 : 0
    emit(`H5_3823_SELECT_BEFORE_TYPE=${selectBeforeType}`)
    expect(selectBeforeType).toBe(1)

    fireEvent.click(saveButton())
    await waitFor(() => expect(typeToastShown(toastSpy)).toBe(true))
    const saveBlocked = putBodies.length === 0 && view.container.querySelectorAll('img').length === 3 ? 1 : 0
    emit(`H5_3823_SAVE_NO_TYPE_BLOCKED=${saveBlocked}`)
    expect(saveBlocked).toBe(1)

    await chooseTypeStudent()
    await waitFor(() => expect(uploadForms.length).toBe(1))
    const form = uploadForms[0]
    const typeThenUpload = form && form.get('side') === 'other' &&
      form.get('second_doc_type') === 'student' && uploadForms.length === 1 ? 1 : 0
    emit(`H5_3823_TYPE_THEN_UPLOAD=${typeThenUpload}`)
    expect(typeThenUpload).toBe(1)
  })

  it('删除后 Picker 保留类型、重选图片直接上传带保留类型且无类型提示', async () => {
    platformMock.__envState.miniProgram = false
    let deleted = false
    let reuploaded = false
    let deleteCount = 0
    const uploadForms = []
    const fetchMock = vi.fn(async (input, init = {}) => {
      const url = String(input)
      const method = String(init.method || 'GET').toUpperCase()
      if (url.includes('/users/me') && method === 'GET') {
        return jsonBody(200, {
          code: 20000,
          data: meData({
            id_photo_other: reuploaded ? NEW_URL : (deleted ? '' : OLD_URL),
            id_photo_other_type: 'student',
            id_photo_other_status: reuploaded ? 'pending' : (deleted ? 'none' : 'pending'),
          }),
        })
      }
      if (url.includes('/user/id-photo') && method === 'DELETE') {
        deleteCount += 1
        deleted = true
        return jsonBody(200, { code: 20000, message: '已删除' })
      }
      if (url.includes('/user/id-photo') && method === 'POST') {
        uploadForms.push(init.body)
        reuploaded = true
        return jsonBody(200, { code: 20000, data: { url: NEW_URL, side: 'other' } })
      }
      return jsonBody(200, { code: 20000, data: {} })
    })
    vi.stubGlobal('fetch', fetchMock)
    vi.spyOn(dialog, 'confirm').mockResolvedValue(true)
    const view = renderEditProfile()
    await waitFor(() => expect(view.container.querySelectorAll('img').length).toBe(3))

    fireEvent.click(view.getAllByText('✕').at(-1))
    await waitFor(() => expect(deleteCount).toBe(1))
    await waitFor(() => expect(view.container.querySelectorAll('img').length).toBe(2))
    const picker = pickerEl()
    const typeKept = picker && picker.value === 'student' ? 1 : 0
    emit(`H5_3823_DELETE_KEEPS_TYPE=${typeKept}`)
    expect(typeKept).toBe(1)

    alertSpy.mockClear()
    fireEvent.change(fileInputs()[2], { target: { files: [makeFile('other-retry.jpg')] } })
    await waitFor(() => expect(uploadForms.length).toBe(1))
    const form = uploadForms[0]
    const noTypeAlert = alertSpy.mock.calls.some(([m]) => String(m).includes('请先选择第二证件类型')) ? 0 : 1
    const reselectUpload = form && form.get('side') === 'other' &&
      form.get('second_doc_type') === 'student' && noTypeAlert === 1 ? 1 : 0
    emit(`H5_3823_RESELECT_AFTER_DELETE=${reselectUpload}`)
    expect(reselectUpload).toBe(1)
  })

  it('驳回态旧缩略图隐藏、失效提示与 CTA 可见、重提后显示新缩略图', async () => {
    platformMock.__envState.miniProgram = false
    let resubmitted = false
    const uploadForms = []
    const fetchMock = vi.fn(async (input, init = {}) => {
      const url = String(input)
      const method = String(init.method || 'GET').toUpperCase()
      if (url.includes('/users/me') && method === 'GET') {
        return jsonBody(200, {
          code: 20000,
          data: meData({
            id_photo_other: resubmitted ? NEW_URL : OLD_URL,
            id_photo_other_type: 'student',
            id_photo_other_status: resubmitted ? 'pending' : 'rejected',
            id_photo_other_reject_reason: resubmitted ? '' : REJECT_REASON,
            face_verified: true,
            id_verify_status: 'verified',
          }),
        })
      }
      if (url.includes('/user/id-photo') && method === 'POST') {
        uploadForms.push(init.body)
        resubmitted = true
        return jsonBody(200, { code: 20000, data: { url: NEW_URL, side: 'other' } })
      }
      return jsonBody(200, { code: 20000, data: {} })
    })
    vi.stubGlobal('fetch', fetchMock)
    const view = renderEditProfile()
    await waitFor(() => expect(view.getByTestId('second-doc-rejected')).toBeTruthy())
    await waitFor(() => {
      const srcs = Array.from(view.container.querySelectorAll('img'))
        .map((img) => String(img.getAttribute('src') || ''))
      expect(srcs.length).toBe(2)
      expect(srcs.some((s) => s.includes('other-3823-old'))).toBe(false)
    })
    const imgSrcs = Array.from(view.container.querySelectorAll('img'))
      .map((img) => String(img.getAttribute('src') || ''))
    const thumbHidden = imgSrcs.length === 2 && !imgSrcs.some((s) => s.includes('other-3823-old')) ? 1 : 0
    emit(`H5_3823_REJECTED_THUMB_HIDDEN=${thumbHidden}`)
    expect(thumbHidden).toBe(1)

    const panel = view.getByTestId('second-doc-rejected')
    const expired = view.getByTestId('second-doc-rejected-expired')
    const cta = view.getByTestId('second-doc-resubmit')
    const hintAndCta = panel.textContent.includes(REJECT_REASON) &&
      expired.textContent.includes('原证件照已失效，请重新上传') &&
      cta.textContent.includes('重新提交第二证件照') ? 1 : 0
    emit(`H5_3823_REJECTED_HINT_AND_CTA=${hintAndCta}`)
    expect(hintAndCta).toBe(1)

    let clickedInput = null
    vi.spyOn(HTMLInputElement.prototype, 'click').mockImplementation(function clickStub() {
      clickedInput = this
    })
    fireEvent.click(cta)
    expect(clickedInput).toBeTruthy()
    fireEvent.change(clickedInput, { target: { files: [makeFile('resubmit.jpg')] } })
    await waitFor(() => expect(uploadForms.length).toBe(1))
    const form = uploadForms[0]
    await waitFor(() => {
      const srcs = Array.from(view.container.querySelectorAll('img'))
        .map((img) => String(img.getAttribute('src') || ''))
      expect(srcs.some((s) => s.includes('other-3823-new'))).toBe(true)
    })
    const resubmitNewPhoto = form && form.get('side') === 'other' &&
      form.get('second_doc_type') === 'student' &&
      bodyText().includes('第二证件照审核中') ? 1 : 0
    emit(`H5_3823_RESUBMIT_NEW_PHOTO=${resubmitNewPhoto}`)
    expect(resubmitNewPhoto).toBe(1)
  })
})

describe('R3-WEAPP 编辑资料第二证件交互（weapp）', () => {
  it('chooseImage 先选图不打断、保存无类型阻断、选类型后上传带类型', async () => {
    platformMock.__envState.miniProgram = true
    const uploadOpts = []
    const putBodies = []
    let uploaded = false
    vi.spyOn(Taro, 'chooseImage').mockResolvedValue({ tempFilePaths: ['/tmp/other-3823.jpg'] })
    vi.spyOn(Taro, 'uploadFile').mockImplementation((opts) => {
      uploadOpts.push(opts)
      uploaded = true
      return Promise.resolve({
        statusCode: 200,
        data: JSON.stringify({ code: 20000, data: { url: NEW_URL, side: 'other' } }),
      })
    })
    const fetchMock = vi.fn(async (input, init = {}) => {
      const url = String(input)
      const method = String(init.method || 'GET').toUpperCase()
      if (url.includes('/users/me') && method === 'GET') {
        return jsonBody(200, {
          code: 20000,
          data: meData({
            id_photo_other: uploaded ? NEW_URL : '',
            id_photo_other_type: uploaded ? 'student' : '',
            id_photo_other_status: uploaded ? 'pending' : '',
          }),
        })
      }
      if (url.includes('/users/me') && method === 'PUT') {
        putBodies.push(JSON.parse(String(init.body || '{}')))
        return jsonBody(200, { code: 20000, data: { status: 'success' } })
      }
      return jsonBody(200, { code: 20000, data: {} })
    })
    vi.stubGlobal('fetch', fetchMock)
    const view = renderEditProfile()
    await waitFor(() => expect(view.getByText('点击上传')).toBeTruthy())

    fireEvent.click(view.getByText('点击上传'))
    await waitFor(() => expect(Taro.chooseImage).toHaveBeenCalled())
    await waitFor(() => expect(view.container.querySelectorAll('img').length).toBe(3))
    const noTypeToast = !typeToastShown(toastSpy) && !alertSpy.mock.calls.some(([m]) => String(m).includes('请先选择第二证件类型'))
    const previewKept = view.container.querySelectorAll('img').length === 3
    const noUploadBeforeType = uploadOpts.length === 0
    const selectBeforeType = noTypeToast && previewKept && noUploadBeforeType ? 1 : 0
    emit(`WEAPP_3823_SELECT_BEFORE_TYPE=${selectBeforeType}`)
    expect(selectBeforeType).toBe(1)

    fireEvent.click(saveButton())
    await waitFor(() => expect(typeToastShown(toastSpy)).toBe(true))
    const saveBlocked = putBodies.length === 0 && view.container.querySelectorAll('img').length === 3 ? 1 : 0
    emit(`WEAPP_3823_SAVE_NO_TYPE_BLOCKED=${saveBlocked}`)
    expect(saveBlocked).toBe(1)

    await chooseTypeStudent()
    await waitFor(() => expect(uploadOpts.length).toBe(1))
    const formData = uploadOpts[0]?.formData || {}
    const typeThenUpload = formData.side === 'other' &&
      formData.second_doc_type === 'student' && uploadOpts.length === 1 ? 1 : 0
    emit(`WEAPP_3823_TYPE_THEN_UPLOAD=${typeThenUpload}`)
    expect(typeThenUpload).toBe(1)
  })

  it('删除后 Picker 保留类型、重选图片直接上传带保留类型且无类型提示', async () => {
    platformMock.__envState.miniProgram = true
    let deleted = false
    let reuploaded = false
    let deleteCount = 0
    const uploadOpts = []
    vi.spyOn(Taro, 'chooseImage').mockResolvedValue({ tempFilePaths: ['/tmp/other-3823-retry.jpg'] })
    vi.spyOn(Taro, 'request').mockImplementation((opts) => {
      if (String(opts?.method || '').toUpperCase() === 'DELETE') {
        deleteCount += 1
        deleted = true
        return Promise.resolve({ statusCode: 200, data: { code: 20000, message: 'success' } })
      }
      return Promise.resolve({ statusCode: 200, data: { code: 20000, data: {} } })
    })
    vi.spyOn(Taro, 'uploadFile').mockImplementation((opts) => {
      uploadOpts.push(opts)
      reuploaded = true
      return Promise.resolve({
        statusCode: 200,
        data: JSON.stringify({ code: 20000, data: { url: NEW_URL, side: 'other' } }),
      })
    })
    const fetchMock = vi.fn(async (input, init = {}) => {
      const url = String(input)
      const method = String(init.method || 'GET').toUpperCase()
      if (url.includes('/users/me') && method === 'GET') {
        return jsonBody(200, {
          code: 20000,
          data: meData({
            id_photo_other: reuploaded ? NEW_URL : (deleted ? '' : OLD_URL),
            id_photo_other_type: 'student',
            id_photo_other_status: reuploaded ? 'pending' : (deleted ? 'none' : 'pending'),
          }),
        })
      }
      return jsonBody(200, { code: 20000, data: {} })
    })
    vi.stubGlobal('fetch', fetchMock)
    vi.spyOn(dialog, 'confirm').mockResolvedValue(true)
    const view = renderEditProfile()
    await waitFor(() => expect(view.container.querySelectorAll('img').length).toBe(3))

    fireEvent.click(view.getAllByText('✕').at(-1))
    await waitFor(() => expect(deleteCount).toBe(1))
    await waitFor(() => expect(view.container.querySelectorAll('img').length).toBe(2))
    const typeKept = bodyText().includes('学生证') ? 1 : 0
    emit(`WEAPP_3823_DELETE_KEEPS_TYPE=${typeKept}`)
    expect(typeKept).toBe(1)

    toastSpy.mockClear()
    alertSpy.mockClear()
    fireEvent.click(view.getByText('点击上传'))
    await waitFor(() => expect(Taro.chooseImage).toHaveBeenCalledTimes(1))
    await waitFor(() => expect(uploadOpts.length).toBe(1))
    const formData = uploadOpts[0]?.formData || {}
    const noTypeToast = typeToastShown(toastSpy) ? 0 : 1
    const reselectUpload = formData.side === 'other' &&
      formData.second_doc_type === 'student' && noTypeToast === 1 ? 1 : 0
    emit(`WEAPP_3823_RESELECT_AFTER_DELETE=${reselectUpload}`)
    expect(reselectUpload).toBe(1)
    expect(Taro.chooseImage).toHaveBeenCalledTimes(1)
  })

  it('驳回态旧缩略图隐藏、失效提示与 CTA 可见、重提后显示新缩略图', async () => {
    platformMock.__envState.miniProgram = true
    let resubmitted = false
    const uploadOpts = []
    vi.spyOn(Taro, 'chooseImage').mockResolvedValue({ tempFilePaths: ['/tmp/other-3823-resubmit.jpg'] })
    vi.spyOn(Taro, 'uploadFile').mockImplementation((opts) => {
      uploadOpts.push(opts)
      resubmitted = true
      return Promise.resolve({
        statusCode: 200,
        data: JSON.stringify({ code: 20000, data: { url: NEW_URL, side: 'other' } }),
      })
    })
    const fetchMock = vi.fn(async (input, init = {}) => {
      const url = String(input)
      const method = String(init.method || 'GET').toUpperCase()
      if (url.includes('/users/me') && method === 'GET') {
        return jsonBody(200, {
          code: 20000,
          data: meData({
            id_photo_other: resubmitted ? NEW_URL : OLD_URL,
            id_photo_other_type: 'student',
            id_photo_other_status: resubmitted ? 'pending' : 'rejected',
            id_photo_other_reject_reason: resubmitted ? '' : REJECT_REASON,
            face_verified: true,
            id_verify_status: 'verified',
          }),
        })
      }
      return jsonBody(200, { code: 20000, data: {} })
    })
    vi.stubGlobal('fetch', fetchMock)
    const view = renderEditProfile()
    await waitFor(() => expect(view.getByTestId('second-doc-rejected')).toBeTruthy())
    await waitFor(() => {
      const srcs = Array.from(view.container.querySelectorAll('img'))
        .map((img) => String(img.getAttribute('src') || ''))
      expect(srcs.length).toBe(2)
      expect(srcs.some((s) => s.includes('other-3823-old'))).toBe(false)
    })
    const imgSrcs = Array.from(view.container.querySelectorAll('img'))
      .map((img) => String(img.getAttribute('src') || ''))
    const thumbHidden = imgSrcs.length === 2 && !imgSrcs.some((s) => s.includes('other-3823-old')) ? 1 : 0
    emit(`WEAPP_3823_REJECTED_THUMB_HIDDEN=${thumbHidden}`)
    expect(thumbHidden).toBe(1)

    const panel = view.getByTestId('second-doc-rejected')
    const expired = view.getByTestId('second-doc-rejected-expired')
    const cta = view.getByTestId('second-doc-resubmit')
    const hintAndCta = panel.textContent.includes(REJECT_REASON) &&
      expired.textContent.includes('原证件照已失效，请重新上传') &&
      cta.textContent.includes('重新提交第二证件照') ? 1 : 0
    emit(`WEAPP_3823_REJECTED_HINT_AND_CTA=${hintAndCta}`)
    expect(hintAndCta).toBe(1)

    fireEvent.click(cta)
    await waitFor(() => expect(Taro.chooseImage).toHaveBeenCalled())
    await waitFor(() => expect(uploadOpts.length).toBe(1))
    await waitFor(() => {
      const srcs = Array.from(view.container.querySelectorAll('img'))
        .map((img) => String(img.getAttribute('src') || ''))
      expect(srcs.some((s) => s.includes('other-3823-new'))).toBe(true)
    })
    const formData = uploadOpts[0]?.formData || {}
    const resubmitNewPhoto = formData.side === 'other' &&
      formData.second_doc_type === 'student' &&
      bodyText().includes('第二证件照审核中') ? 1 : 0
    emit(`WEAPP_3823_RESUBMIT_NEW_PHOTO=${resubmitNewPhoto}`)
    expect(resubmitNewPhoto).toBe(1)
  })
})
