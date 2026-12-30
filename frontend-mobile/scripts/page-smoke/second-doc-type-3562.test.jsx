// #3562 R3: 移动端三处入口（EditProfile / Register / ProfileComplete）第二证件类型必选、
// 预填、文件上传载荷与无类型负例（真实 render/fireEvent，H5 + weapp 共享 .jsx）。
import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { render, fireEvent, waitFor, cleanup, act, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { dialog } from '../../src/platform'
import * as platformMock from '../../src/platform'
import EditProfile from '../../src/pages-weapp/profile/edit/EditProfile'
import Register from '../../src/pages/Register'
import ProfileComplete from '../../src/pages-weapp/profile-complete/ProfileComplete'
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
const makeFile = (name = 'other.jpg') => new File(['fake-image'], name, { type: 'image/jpeg' })
const jsonBody = (status, body) => ({
  ok: status >= 200 && status < 300,
  status,
  headers: { get: () => 'application/json' },
  json: async () => body,
  text: async () => JSON.stringify(body),
  clone() { return this },
})
const bodyText = () => document.body.textContent || ''

const reactProps = (el) => {
  if (!el) return null
  const key = Object.keys(el).find((k) => k.startsWith('__reactProps$'))
  return key ? el[key] : null
}
// #3562 Round 1 fix: H5 renders a real native <select> with four <option> values;
// tests assert DOM options and drive the control through a real change event.
const TYPE_OPTION_LABELS = ['学生证', '教职工证', '工作证', '其他']
const pickerEl = (testid) => document.querySelector(`[data-testid="${testid}"]`)
const pickerOptionLabels = (testid) => {
  const el = pickerEl(testid)
  if (!el || !el.options) return []
  return Array.from(el.options).map((o) => String(o.textContent || '').trim())
}
const typeOptionCount = (testid) => pickerOptionLabels(testid)
  .filter((label) => TYPE_OPTION_LABELS.includes(label)).length
const chooseType = async (testid, code) => {
  const el = pickerEl(testid)
  await act(async () => { fireEvent.change(el, { target: { value: code } }) })
}
const fileInputs = () => Array.from(document.querySelectorAll('input[type="file"]'))
const fillRegisterFields = () => {
  fireEvent.change(screen.getByPlaceholderText('请输入真实姓名'), { target: { value: '测试会员' } })
  fireEvent.change(screen.getByPlaceholderText('请输入手机号'), { target: { value: '13800139000' } })
  fireEvent.change(screen.getByPlaceholderText('请输入密码'), { target: { value: 'Passw0rd!' } })
  fireEvent.change(screen.getByPlaceholderText('请再次输入密码'), { target: { value: 'Passw0rd!' } })
}
const registerButton = () => Array.from(document.querySelectorAll('button'))
  .find((b) => String(b.textContent || '').replace(/\s+/g, '') === '注册')

const meData = (overrides = {}) => ({
  name: '张三',
  nickname: '张三',
  phone: '13800000000',
  email: 'a@example.com',
  id_photo_front: '/uploads/media/front-3562.jpg',
  id_photo_back: '/uploads/media/back-3562.jpg',
  id_photo_other: '/uploads/media/other-3562.jpg',
  id_photo_other_type: 'student',
  id_photo_other_verified: false,
  id_photo_other_status: 'pending',
  id_photo_other_reject_reason: '',
  face_verified: false,
  id_verify_status: 'verified',
  ...overrides,
})

const renderEditProfile = () => render(
  <MemoryRouter initialEntries={['/profile/edit']}>
    <Routes>
      <Route path="/profile/edit" element={<EditProfile />} />
    </Routes>
  </MemoryRouter>,
)
const renderRegister = () => render(
  <MemoryRouter initialEntries={['/register']}>
    <Routes>
      <Route path="/register" element={<Register />} />
      <Route path="/payment" element={<div data-testid="payment-page">payment</div>} />
    </Routes>
  </MemoryRouter>,
)
const renderProfileComplete = () => render(
  <MemoryRouter initialEntries={['/profile-complete']}>
    <Routes>
      <Route path="/profile-complete" element={<ProfileComplete />} />
    </Routes>
  </MemoryRouter>,
)

let toastSpy
let alertSpy

beforeEach(() => {
  platformMock.__envState.miniProgram = false
  resetIdPhotoUploadStore()
  window.localStorage.setItem('agreement_consent_result', 'agree')
  toastSpy = vi.spyOn(dialog, 'toast').mockImplementation(() => {})
  alertSpy = vi.spyOn(dialog, 'alert').mockImplementation(() => {})
  if (typeof URL.createObjectURL !== 'function') URL.createObjectURL = () => 'blob:preview'
})

afterEach(() => {
  cleanup()
  resetIdPhotoUploadStore()
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
  window.localStorage.clear()
})

describe('#3562 R3 移动端三入口第二证件类型必选', () => {
  it('EditProfile: 四选项/预填/保存携带类型，无类型保存与上传被阻断，重提上传带类型', async () => {
    // 1) 预填 + 保存携带 id_photo_other_type。
    let putBody = null
    const fetchMock = vi.fn(async (input, init = {}) => {
      const url = String(input)
      const method = init.method || 'GET'
      if (url.includes('/users/me') && method === 'GET') {
        return jsonBody(200, { code: 20000, data: meData() })
      }
      if (url.includes('/users/me') && method === 'PUT') {
        putBody = JSON.parse(String(init.body || '{}'))
        return jsonBody(200, { code: 20000, data: { status: 'success', id_photo_other_type: putBody.id_photo_other_type } })
      }
      return jsonBody(200, { code: 20000, data: {} })
    })
    vi.stubGlobal('fetch', fetchMock)
    let view = renderEditProfile()
    await waitFor(() => expect(bodyText()).toContain('学生证'))
    const editSelect = pickerEl('edit-second-doc-type-picker')
    const editOptions = typeOptionCount('edit-second-doc-type-picker')
    const editOptionLabels = Array.from(editSelect.options).map((o) => String(o.textContent || '').trim())
    expect(editOptionLabels).toEqual(expect.arrayContaining(TYPE_OPTION_LABELS))
    const editPrefilled = editSelect.value === 'student' && bodyText().includes('第二证件类型') ? 1 : 0
    const introAbsentEdit = bodyText().includes('介绍信') ? 0 : 1
    fireEvent.click(Array.from(document.querySelectorAll('button')).find((b) => String(b.textContent || '').trim() === '保存'))
    await waitFor(() => expect(putBody).toBeTruthy())
    const editPutType = putBody && putBody.id_photo_other_type === 'student' ? 1 : 0
    emit(`R3_EDIT_TYPE_OPTIONS=${editOptions}`)
    emit(`R3_EDIT_TYPE_PREFILLED=${editPrefilled}`)
    emit(`R3_EDIT_PUT_TYPE_FIELD=${editPutType}`)
    expect(editOptions).toBe(4)
    expect(editPrefilled).toBe(1)
    expect(editPutType).toBe(1)
    cleanup()

    // 2) 已有照片但类型为空：保存阻断且零 PUT。
    let putCount = 0
    const fetchMock2 = vi.fn(async (input, init = {}) => {
      const url = String(input)
      const method = init.method || 'GET'
      if (url.includes('/users/me') && method === 'GET') {
        return jsonBody(200, { code: 20000, data: meData({ id_photo_other_type: '' }) })
      }
      if (url.includes('/users/me') && method === 'PUT') {
        putCount += 1
        return jsonBody(200, { code: 20000, data: { status: 'success' } })
      }
      return jsonBody(200, { code: 20000, data: {} })
    })
    vi.stubGlobal('fetch', fetchMock2)
    toastSpy.mockClear()
    view = renderEditProfile()
    await waitFor(() => expect(bodyText()).toContain('历史数据未指定类型，请选择'))
    fireEvent.click(Array.from(document.querySelectorAll('button')).find((b) => String(b.textContent || '').trim() === '保存'))
    await waitFor(() => expect(toastSpy.mock.calls.some(([m]) => String(m).includes('请先选择第二证件类型'))).toBe(true))
    const editSaveBlocked = putCount === 0 ? 1 : 0
    emit(`R3_EDIT_NO_TYPE_SAVE_BLOCKED=${editSaveBlocked}`)
    expect(editSaveBlocked).toBe(1)
    cleanup()

    // 3) #3823 翻转：无类型先选图不弹类型提示、本地预览保留、零上传；
    //    选择类型后自动上传且携带 second_doc_type。
    let otherUploadCount = 0
    const uploadForms3 = []
    const fetchMock3 = vi.fn(async (input, init = {}) => {
      const url = String(input)
      const method = init.method || 'GET'
      if (url.includes('/user/id-photo') && method === 'POST') {
        otherUploadCount += 1
        uploadForms3.push(init.body)
        return jsonBody(200, { code: 20000, data: { url: '/uploads/media/other-3562-type.jpg', side: 'other' } })
      }
      if (url.includes('/users/me')) {
        return jsonBody(200, { code: 20000, data: meData({ id_photo_other: '', id_photo_other_type: '', id_photo_other_status: '' }) })
      }
      return jsonBody(200, { code: 20000, data: {} })
    })
    vi.stubGlobal('fetch', fetchMock3)
    alertSpy.mockClear()
    view = renderEditProfile()
    await waitFor(() => expect(fileInputs().length).toBe(3))
    fireEvent.change(fileInputs()[2], { target: { files: [makeFile()] } })
    await waitFor(() => expect(view.container.querySelector('img')).toBeTruthy())
    await act(async () => {})
    const editUploadBlocked = otherUploadCount === 0 &&
      !alertSpy.mock.calls.some(([m]) => String(m).includes('请先选择第二证件类型')) ? 1 : 0
    emit(`R3_EDIT_NO_TYPE_UPLOAD_BLOCKED=${editUploadBlocked}`)
    expect(editUploadBlocked).toBe(1)
    await chooseType('edit-second-doc-type-picker', 'student')
    await waitFor(() => expect(otherUploadCount).toBe(1))
    const typedUploadForm = uploadForms3[0]
    const typedUpload = typedUploadForm && typedUploadForm.get('side') === 'other' &&
      typedUploadForm.get('second_doc_type') === 'student' ? 1 : 0
    expect(typedUpload).toBe(1)
    expect(otherUploadCount).toBe(1)
    cleanup()

    // 4) 驳回后重提：先选类型再上传，请求 formData 带 second_doc_type。
    const uploadForms = []
    const fetchMock4 = vi.fn(async (input, init = {}) => {
      const url = String(input)
      const method = init.method || 'GET'
      if (url.includes('/users/me') && method === 'GET') {
        return jsonBody(200, {
          code: 20000,
          data: meData({
            id_photo_other_type: '',
            id_photo_other_status: 'rejected',
            id_photo_other_reject_reason: '第二证件不清晰',
          }),
        })
      }
      if (url.includes('/user/id-photo') && method === 'POST') {
        uploadForms.push(init.body)
        return jsonBody(200, { code: 20000, data: { url: '/uploads/media/other-3562-new.jpg', side: 'other' } })
      }
      return jsonBody(200, { code: 20000, data: {} })
    })
    vi.stubGlobal('fetch', fetchMock4)
    view = renderEditProfile()
    await waitFor(() => expect(view.getByTestId('second-doc-rejected')).toBeTruthy())
    await chooseType('edit-second-doc-type-picker', 'student')
    let clickedInput = null
    vi.spyOn(HTMLInputElement.prototype, 'click').mockImplementation(function clickStub() { clickedInput = this })
    fireEvent.click(view.getByTestId('second-doc-resubmit'))
    expect(clickedInput).toBeTruthy()
    fireEvent.change(clickedInput, { target: { files: [makeFile()] } })
    await waitFor(() => expect(uploadForms.length).toBeGreaterThan(0))
    const form = uploadForms[0]
    const resubmitHasType = form && form.get('side') === 'other' && form.get('second_doc_type') === 'student' ? 1 : 0
    emit(`R3_RESUBMIT_HAS_TYPE=${resubmitHasType}`)
    expect(resubmitHasType).toBe(1)
    expect(introAbsentEdit).toBe(1)
    cleanup()

    // 5) Register / ProfileComplete 选项数、无类型阻断、上传带类型、无介绍信控件。
    const fetchMockRegister = vi.fn(async (input, init = {}) => {
      const url = String(input)
      const method = init.method || 'GET'
      if (url.includes('/auth/register') && method === 'POST') {
        return jsonBody(200, { code: 20000, data: { access_token: 'tok-3562', expires_in: 3600, membership_fee: 99 } })
      }
      if (url.includes('/user/id-photo') && method === 'POST') {
        return jsonBody(200, { code: 20000, data: { url: '/uploads/media/up-3562.jpg', side: 'other' } })
      }
      if (url.includes('/user/addresses') && method === 'POST') {
        return jsonBody(200, { code: 20000, data: { id: 'addr-3562' } })
      }
      return jsonBody(200, { code: 20000, data: {} })
    })
    vi.stubGlobal('fetch', fetchMockRegister)
    renderRegister()
    await waitFor(() => expect(document.querySelector('[data-testid="register-second-doc-type-picker"]')).toBeTruthy())
    const registerOptions = typeOptionCount('register-second-doc-type-picker')
    expect(pickerOptionLabels('register-second-doc-type-picker'))
      .toEqual(expect.arrayContaining(TYPE_OPTION_LABELS))
    const introAbsentRegister = bodyText().includes('介绍信') ? 0 : 1
    emit(`R3_REGISTER_TYPE_OPTIONS=${registerOptions}`)
    expect(registerOptions).toBe(4)
    cleanup()

    // Register：选图未选类型（选类型后选图再清空类型）点击注册 → alert 阻断且零 /auth/register。
    let registerPostCount = 0
    const fetchMockRegBlock = vi.fn(async (input, init = {}) => {
      const url = String(input)
      const method = init.method || 'GET'
      if (url.includes('/auth/register') && method === 'POST') {
        registerPostCount += 1
        return jsonBody(200, { code: 20000, data: { access_token: 'tok', expires_in: 3600, membership_fee: 99 } })
      }
      return jsonBody(200, { code: 20000, data: {} })
    })
    vi.stubGlobal('fetch', fetchMockRegBlock)
    window.localStorage.setItem('agreement_consent_result', 'agree')
    renderRegister()
    await waitFor(() => expect(fileInputs().length).toBe(2))
    fillRegisterFields()
    fireEvent.change(fileInputs()[0], { target: { files: [makeFile('front.jpg')] } })
    fireEvent.change(fileInputs()[1], { target: { files: [makeFile('back.jpg')] } })
    await waitFor(() => expect(fileInputs().length).toBe(3))
    await chooseType('register-second-doc-type-picker', 'student')
    fireEvent.change(fileInputs()[2], { target: { files: [makeFile()] } })
    await chooseType('register-second-doc-type-picker', '') // clear type while file still pending
    await waitFor(() => expect(registerButton().disabled).toBe(false))
    alertSpy.mockClear()
    fireEvent.click(registerButton())
    await waitFor(() => expect(alertSpy.mock.calls.some(([m]) => String(m).includes('请先选择第二证件类型'))).toBe(true))
    const registerBlocked = registerPostCount === 0 ? 1 : 0
    emit(`R3_REGISTER_NO_TYPE_BLOCKED=${registerBlocked}`)
    expect(registerBlocked).toBe(1)
    cleanup()

    // Register：选类型后上传请求 formData 含 second_doc_type。
    const registerUploadForms = []
    const fetchMockRegUpload = vi.fn(async (input, init = {}) => {
      const url = String(input)
      const method = init.method || 'GET'
      if (url.includes('/auth/register') && method === 'POST') {
        return jsonBody(200, { code: 20000, data: { access_token: 'tok-3562', expires_in: 3600, membership_fee: 99 } })
      }
      if (url.includes('/user/id-photo') && method === 'POST') {
        registerUploadForms.push(init.body)
        return jsonBody(200, { code: 20000, data: { url: '/uploads/media/up-3562.jpg', side: 'other' } })
      }
      if (url.includes('/user/addresses') && method === 'POST') {
        return jsonBody(200, { code: 20000, data: { id: 'addr-3562' } })
      }
      return jsonBody(200, { code: 20000, data: {} })
    })
    vi.stubGlobal('fetch', fetchMockRegUpload)
    window.localStorage.setItem('agreement_consent_result', 'agree')
    renderRegister()
    await waitFor(() => expect(fileInputs().length).toBe(2))
    fillRegisterFields()
    fireEvent.change(fileInputs()[0], { target: { files: [makeFile('front.jpg')] } })
    fireEvent.change(fileInputs()[1], { target: { files: [makeFile('back.jpg')] } })
    await waitFor(() => expect(fileInputs().length).toBe(3))
    await chooseType('register-second-doc-type-picker', 'student')
    fireEvent.change(fileInputs()[2], { target: { files: [makeFile()] } })
    await waitFor(() => expect(registerButton().disabled).toBe(false))
    fireEvent.click(registerButton())
    await waitFor(() => expect(registerUploadForms.length).toBeGreaterThan(0))
    const registerUploadHasType = registerUploadForms.some((fd) => fd.get('side') === 'other' && fd.get('second_doc_type') === 'student') ? 1 : 0
    emit(`R3_REGISTER_UPLOAD_HAS_TYPE=${registerUploadHasType}`)
    expect(registerUploadHasType).toBe(1)
    expect(introAbsentRegister).toBe(1)
    cleanup()

    // ProfileComplete：四选项 + 无类型提交被 toast 阻断且零 session 请求 + 无介绍信控件。
    let sessionPostCount = 0
    const fetchMockProfile = vi.fn(async (input, init = {}) => {
      const url = String(input)
      const method = init.method || 'GET'
      if (url.includes('/auth/registration-sessions') && method === 'POST') {
        sessionPostCount += 1
        return jsonBody(200, { code: 20000, data: { session_id: 'sid-3562', amount: 9900 } })
      }
      return jsonBody(200, { code: 20000, data: {} })
    })
    vi.stubGlobal('fetch', fetchMockProfile)
    window.localStorage.setItem('agreement_consent_result', 'agree')
    view = renderProfileComplete()
    const profileOptions = typeOptionCount('profile-complete-second-doc-type-picker')
    expect(pickerOptionLabels('profile-complete-second-doc-type-picker'))
      .toEqual(expect.arrayContaining(TYPE_OPTION_LABELS))
    const introAbsentProfile = bodyText().includes('介绍信') ? 0 : 1
    await waitFor(() => expect(fileInputs().length).toBe(2))
    await act(async () => {
      reactProps(screen.getByPlaceholderText('姓名')).onInput({ detail: { value: '测试会员' }, target: { value: '测试会员' } })
    })
    await act(async () => {
      reactProps(screen.getByPlaceholderText('手机号')).onInput({ detail: { value: '13800139000' }, target: { value: '13800139000' } })
    })
    fireEvent.change(fileInputs()[0], { target: { files: [makeFile('front.jpg')] } })
    fireEvent.change(fileInputs()[1], { target: { files: [makeFile('back.jpg')] } })
    await waitFor(() => expect(fileInputs().length).toBe(3))
    await chooseType('profile-complete-second-doc-type-picker', 'student')
    fireEvent.change(fileInputs()[2], { target: { files: [makeFile()] } })
    await chooseType('profile-complete-second-doc-type-picker', '')
    toastSpy.mockClear()
    fireEvent.click(screen.getByText('支付会员费'))
    await waitFor(() => expect(toastSpy.mock.calls.some(([m]) => String(m).includes('请先选择第二证件类型'))).toBe(true))
    const profileBlocked = sessionPostCount === 0 ? 1 : 0
    emit(`R3_PROFILE_TYPE_OPTIONS=${profileOptions}`)
    emit(`R3_PROFILE_NO_TYPE_BLOCKED=${profileBlocked}`)
    const introAbsent = introAbsentEdit && introAbsentRegister && introAbsentProfile ? 1 : 0
    emit(`R3_INTRO_CONTROL_ABSENT=${introAbsent}`)
    expect(profileOptions).toBe(4)
    expect(profileBlocked).toBe(1)
    expect(introAbsent).toBe(1)
  }, 30000)
})
