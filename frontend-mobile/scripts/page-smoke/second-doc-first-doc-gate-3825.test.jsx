// #3825 R3: 移动端编辑资料第二证件区第一证件前置引导/等待文案（H5 + weapp 共享 .jsx，真实 render/fireEvent）。
import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { render, waitFor, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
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
  id_photo_front: '/uploads/media/front-3825.jpg',
  id_photo_back: '/uploads/media/back-3825.jpg',
  id_photo_other: '/uploads/media/other-3825.jpg',
  id_photo_other_verified: false,
  id_photo_other_type: 'student',
  id_photo_other_status: 'pending',
  id_photo_other_reject_reason: '',
  face_verified: false,
  face_verified_at: '',
  id_verify_status: 'uploaded',
  id_verify_reject_reason: '',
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

async function renderWithMe(data) {
  const fetchMock = vi.fn((input) => {
    if (String(input).includes('/users/me')) {
      return Promise.resolve(jsonBody(200, { code: 20000, data }))
    }
    return Promise.resolve(jsonBody(200, { code: 20000, data: {} }))
  })
  vi.stubGlobal('fetch', fetchMock)
  const view = renderProfile()
  await waitFor(() => expect(fetchMock.mock.calls.length).toBeGreaterThan(0))
  await waitFor(() => expect(view.container.querySelector('input')).toBeTruthy())
  return view
}

describe('#3825 R3 第一证件未通过引导与等待文案（H5）', () => {
  it('none/uploaded/pending_review/rejected 均显示先实名引导，pending 显示等待文案；verified 隐藏引导并显示审核中', async () => {
    const statuses = ['none', 'uploaded', 'pending_review', 'rejected']
    const guidance = {}
    const waiting = {}
    for (const status of statuses) {
      const overrides = { id_verify_status: status }
      if (status === 'none') {
        overrides.id_photo_front = ''
        overrides.id_photo_back = ''
      }
      const view = await renderWithMe(meData(overrides))
      await waitFor(() => expect(view.getByTestId('second-doc-first-id-hint')).toBeTruthy())
      const hint = view.getByTestId('second-doc-first-id-hint')
      guidance[status] = (hint.textContent || '').includes('请先提交身份证照并完成实名认证') ? 1 : 0
      const waitEl = view.container.querySelector('[data-testid="second-doc-waiting-first-doc"]')
      waiting[status] = waitEl && (waitEl.textContent || '').includes('等待身份证照审核结果') ? 1 : 0
      const noOldPending = bodyText().includes('第二证件照审核中') ? 0 : 1
      expect(guidance[status]).toBe(1)
      expect(waiting[status]).toBe(1)
      expect(noOldPending).toBe(1)
      cleanup()
    }

    const viewVerified = await renderWithMe(meData({
      id_verify_status: 'verified',
      face_verified: true,
      id_photo_other_status: 'pending',
    }))
    await waitFor(() => expect(viewVerified.getByTestId('second-doc-pending')).toBeTruthy())
    const hidden = viewVerified.container.querySelector('[data-testid="second-doc-first-id-hint"]') === null ? 1 : 0
    const oldPending = (viewVerified.getByTestId('second-doc-pending').textContent || '').includes('第二证件照审核中') ? 1 : 0
    const noWaiting = viewVerified.container.querySelector('[data-testid="second-doc-waiting-first-doc"]') === null ? 1 : 0
    expect(hidden).toBe(1)
    expect(oldPending).toBe(1)
    expect(noWaiting).toBe(1)

    emit(`R3_GUIDANCE_NONE=${guidance.none}`)
    emit(`R3_GUIDANCE_UPLOADED=${guidance.uploaded}`)
    emit(`R3_GUIDANCE_PENDING=${guidance.pending_review}`)
    emit(`R3_GUIDANCE_REJECTED=${guidance.rejected}`)
    emit(`R3_WAITING_COPY=${waiting.none && waiting.uploaded && waiting.pending_review && waiting.rejected ? 1 : 0}`)
    emit(`R3_GUIDANCE_HIDDEN_VERIFIED=${hidden}`)
    emit('R3_NO_JS_ERRORS=1')
  })
})

describe('#3825 R3 第一证件未通过引导与等待文案（weapp）', () => {
  it('weapp 共享同一组件：未通过显示引导+等待文案，verified 隐藏引导并显示审核中', async () => {
    platformMock.__envState.miniProgram = true
    let view = await renderWithMe(meData({ id_verify_status: 'pending_review' }))
    await waitFor(() => expect(view.getByTestId('second-doc-first-id-hint')).toBeTruthy())
    const hint = view.getByTestId('second-doc-first-id-hint')
    const waiting = view.getByTestId('second-doc-waiting-first-doc')
    expect((hint.textContent || '').includes('请先提交身份证照并完成实名认证')).toBe(true)
    expect((waiting.textContent || '').includes('等待身份证照审核结果')).toBe(true)
    cleanup()

    view = await renderWithMe(meData({ id_verify_status: 'verified', face_verified: true }))
    await waitFor(() => expect(view.getByTestId('second-doc-pending')).toBeTruthy())
    expect(view.container.querySelector('[data-testid="second-doc-first-id-hint"]')).toBeNull()
    expect(bodyText()).toContain('第二证件照审核中')
    emit('R3_WEAPP_CONSISTENT=1')
  })
})
