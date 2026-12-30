// #3827 R4: post-review identity media purge UI on EditProfile (H5 + weapp).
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

const rejectedReason = '身份证照片不清晰或不完整：请重新上传清晰、完整的身份证正反面照片'
const secondRejectReason = '其他（见审核备注）：请补充清晰照片'

const rejectedPrimaryMe = {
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
  id_photo_other_status: 'none',
  id_photo_other_reject_reason: '',
  face_verified: false,
  face_verified_at: '',
  id_verify_status: 'rejected',
  id_verify_reject_reason: rejectedReason,
}

const verifiedSecondRejectedMe = {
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

async function runRejectedPrimaryBranch(miniProgram) {
  platformMock.__envState.miniProgram = miniProgram
  vi.stubGlobal('fetch', vi.fn((input) => {
    const url = String(input)
    if (url.includes('/users/me')) {
      return Promise.resolve(jsonBody(200, { code: 20000, data: rejectedPrimaryMe }))
    }
    return Promise.resolve(jsonBody(200, { code: 20000, data: {} }))
  }))
  const view = renderProfile()
  await waitFor(() => expect(view.getByTestId('edit-identity-rejected')).toBeTruthy())
  const text = document.body.textContent || ''
  const redCard = text.includes('⚠️ 审核未通过') && text.includes(rejectedReason)
  const resubmitHint = (view.getByTestId('edit-id-photo-resubmit-hint').textContent || '')
    .includes('请重新上传身份证正反面照片后再发起人脸识别')
  const cta = view.getByTestId('edit-face-verify-cta')
  const ctaVisible = Boolean(cta) && (cta.textContent || '').includes('发起人脸识别')
  const disabledGone = !view.queryByTestId('edit-identity-panel-disabled')
  const noOldThumb = view.container.querySelectorAll('img').length === 0 &&
    !text.includes('/uploads/media/id_photos/old')
  cleanup()
  resetIdPhotoUploadStore()
  return { redCard, resubmitHint, ctaVisible, disabledGone, noOldThumb }
}

async function runVerifiedSecondDocBranch(miniProgram) {
  platformMock.__envState.miniProgram = miniProgram
  const clickSpy = miniProgram ? null : vi.spyOn(HTMLInputElement.prototype, 'click').mockImplementation(() => {})
  const chooseSpy = miniProgram ? vi.spyOn(Taro, 'chooseImage').mockResolvedValue({ tempFilePaths: ['/tmp/other-3827.jpg'] }) : null
  vi.stubGlobal('fetch', vi.fn((input) => {
    const url = String(input)
    if (url.includes('/users/me')) {
      return Promise.resolve(jsonBody(200, { code: 20000, data: verifiedSecondRejectedMe }))
    }
    return Promise.resolve(jsonBody(200, { code: 20000, data: {} }))
  }))
  const view = renderProfile()
  await waitFor(() => expect(view.getByTestId('second-doc-rejected')).toBeTruthy())
  const text = document.body.textContent || ''
  const green = text.includes('✅ 已认证') && !text.includes('⚠️ 审核未通过')
  const noGatePrompt = !text.includes('请先上传身份证正反面，再上传第二证件')
  const panel = view.getByTestId('second-doc-rejected')
  const panelText = panel.textContent || ''
  const rejectedNoPhoto = panelText.includes('第二证件审核未通过') &&
    panelText.includes(secondRejectReason) &&
    view.container.querySelectorAll('img').length === 0
  const resubmitBtn = view.getByTestId('second-doc-resubmit')
  fireEvent.click(resubmitBtn)
  let gateAction = false
  if (miniProgram) {
    await waitFor(() => expect(chooseSpy).toHaveBeenCalled())
    gateAction = chooseSpy.mock.calls.length > 0
  } else {
    gateAction = clickSpy.mock.calls.length > 0
  }
  const noGateAlert = !alertSpy.mock.calls.some(([m]) => String(m).includes('请先上传身份证正反面')) &&
    !toastSpy.mock.calls.some(([m]) => String(m).includes('请先上传身份证正反面'))
  cleanup()
  resetIdPhotoUploadStore()
  return { green, noGatePrompt, rejectedNoPhoto, gateAction, noGateAlert }
}

describe('R4 #3827 post-review purged media render', () => {
  it('H5 + weapp: rejected primary shows red card + CTA without old thumb; verified green shows second-doc rejected/resubmit without front/back gate', async () => {
    const h5Rejected = await runRejectedPrimaryBranch(false)
    const weappRejected = await runRejectedPrimaryBranch(true)
    const h5Verified = await runVerifiedSecondDocBranch(false)
    const weappVerified = await runVerifiedSecondDocBranch(true)

    const rejectedOk = h5Rejected.redCard && h5Rejected.resubmitHint && h5Rejected.ctaVisible &&
      h5Rejected.disabledGone && h5Rejected.noOldThumb &&
      weappRejected.redCard && weappRejected.resubmitHint && weappRejected.ctaVisible &&
      weappRejected.disabledGone && weappRejected.noOldThumb
    const verifiedOk = h5Verified.green && h5Verified.noGatePrompt &&
      weappVerified.green && weappVerified.noGatePrompt
    const secondVerifiedNoGate = h5Verified.gateAction && h5Verified.noGateAlert &&
      weappVerified.gateAction && weappVerified.noGateAlert
    const secondRejectedNoPhoto = h5Verified.rejectedNoPhoto && weappVerified.rejectedNoPhoto

    emit(`R4_REJECTED_NO_OLD_THUMB=${rejectedOk ? 1 : 0}`)
    emit(`R4_REJECTED_CTA_VISIBLE=${rejectedOk ? 1 : 0}`)
    emit(`R4_VERIFIED_GREEN=${verifiedOk ? 1 : 0}`)
    emit(`R4_SECOND_DOC_VERIFIED_NO_GATE=${secondVerifiedNoGate ? 1 : 0}`)
    emit(`R4_SECOND_DOC_REJECTED_NO_PHOTO=${secondRejectedNoPhoto ? 1 : 0}`)

    expect(rejectedOk).toBe(true)
    expect(verifiedOk).toBe(true)
    expect(secondVerifiedNoGate).toBe(true)
    expect(secondRejectedNoPhoto).toBe(true)
  })
})
