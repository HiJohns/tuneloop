// #3827 R4 (2027-01-03 retention policy): legacy cleared-photo compatibility and
// re-upload path on EditProfile (H5 + weapp shared component).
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

const secondRejectReason = '其他（见审核备注）：请补充清晰照片'
const legacyClearedVerifiedMe = {
  name: '张三',
  real_name: '张三',
  nickname: '张三',
  phone: '13800000000',
  email: 'a@example.com',
  id_photo_front: null,
  id_photo_back: null,
  id_photo_other: null,
  id_photo_other_verified: false,
  id_photo_other_type: 'student',
  id_photo_other_status: 'rejected',
  id_photo_other_reject_reason: secondRejectReason,
  face_verified: true,
  face_verified_at: '2026-08-01T10:00:00Z',
  id_verify_status: 'verified',
  id_verify_reject_reason: '',
}

const legacyClearedRejectedMe = {
  name: '张三',
  real_name: '张三',
  nickname: '张三',
  phone: '13800000000',
  email: 'a@example.com',
  id_photo_front: null,
  id_photo_back: null,
  id_photo_other: null,
  id_photo_other_verified: false,
  id_photo_other_type: '',
  id_photo_other_status: 'none',
  id_photo_other_reject_reason: '',
  face_verified: false,
  face_verified_at: '',
  id_verify_status: 'rejected',
  id_verify_reject_reason: '身份证照片不清晰或不完整：请重新上传清晰、完整的身份证正反面照片',
}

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

function stubMe(me, miniProgram) {
  platformMock.__envState.miniProgram = miniProgram
  vi.stubGlobal('fetch', vi.fn((input) => {
    const url = String(input)
    if (url.includes('/users/me')) {
      return Promise.resolve(jsonBody(200, { code: 20000, data: me }))
    }
    return Promise.resolve(jsonBody(200, { code: 20000, data: {} }))
  }))
}

describe('#3827 2027-01-03 retention compatibility', () => {
  it('legacy cleared rejected photos still show red card + reupload CTA without thumbnails', async () => {
    for (const miniProgram of [false, true]) {
      stubMe(legacyClearedRejectedMe, miniProgram)
      const view = renderProfile()
      await waitFor(() => expect(view.getByTestId('edit-identity-rejected')).toBeTruthy())
      const text = view.container.textContent || ''
      expect(text).toContain('⚠️ 审核未通过')
      expect(view.getByTestId('edit-id-photo-resubmit-hint')).toBeTruthy()
      expect(view.getByTestId('edit-face-verify-cta')).toBeTruthy()
      expect(view.container.querySelectorAll('img').length).toBe(0)
      cleanup()
      resetIdPhotoUploadStore()
    }
  })

  it('legacy cleared verified user keeps green card and second-doc resubmit without front/back gate', async () => {
    for (const miniProgram of [false, true]) {
      stubMe(legacyClearedVerifiedMe, miniProgram)
      const clickSpy = miniProgram ? null : vi.spyOn(HTMLInputElement.prototype, 'click').mockImplementation(() => {})
      const chooseSpy = miniProgram ? vi.spyOn(Taro, 'chooseImage').mockResolvedValue({ tempFilePaths: ['/tmp/other-3827.jpg'] }) : null
      const view = renderProfile()
      await waitFor(() => expect(view.getByTestId('second-doc-rejected')).toBeTruthy())
      const text = view.container.textContent || ''
      expect(text).toContain('✅ 已认证')
      expect(text).not.toContain('请先上传身份证正反面，再上传第二证件')
      fireEvent.click(view.getByTestId('second-doc-resubmit'))
      if (miniProgram) {
        await waitFor(() => expect(chooseSpy).toHaveBeenCalled())
      } else {
        expect(clickSpy).toHaveBeenCalled()
      }
      expect(alertSpy.mock.calls.some(([m]) => String(m).includes('请先上传身份证正反面'))).toBe(false)
      expect(toastSpy.mock.calls.some(([m]) => String(m).includes('请先上传身份证正反面'))).toBe(false)
      cleanup()
      resetIdPhotoUploadStore()
    }
  })
})
