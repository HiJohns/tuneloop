// #3827 R4 (2027-01-03 retention policy): EditProfile render on H5 + weapp.
// Rejected retained columns must hide old thumbnails and show red card + retry CTA;
// approved retained photos must show green card + photos; second-doc states match.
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
const retainedFront = '/uploads/media/id_photos/retained_front_3827.jpg'
const retainedBack = '/uploads/media/id_photos/retained_back_3827.jpg'
const retainedOther = '/uploads/media/id_photos/retained_other_3827.jpg'

const rejectedRetainedMe = {
  name: '张三',
  real_name: '张三',
  nickname: '张三',
  phone: '13800000000',
  email: 'a@example.com',
  id_photo_front: retainedFront,
  id_photo_back: retainedBack,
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

const verifiedRetainedMe = {
  name: '张三',
  real_name: '张三',
  nickname: '张三',
  phone: '13800000000',
  email: 'a@example.com',
  id_photo_front: retainedFront,
  id_photo_back: retainedBack,
  id_photo_other: retainedOther,
  id_photo_other_verified: true,
  id_photo_other_type: 'student',
  id_photo_other_status: 'approved',
  id_photo_other_reject_reason: '',
  face_verified: true,
  face_verified_at: '2026-08-01T10:00:00Z',
  id_verify_status: 'verified',
  id_verify_reject_reason: '',
}

const verifiedSecondRejectedRetainedMe = {
  ...verifiedRetainedMe,
  id_photo_other_verified: false,
  id_photo_other_status: 'rejected',
  id_photo_other_reject_reason: secondRejectReason,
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

function imageSrcs(container) {
  return Array.from(container.querySelectorAll('img')).map((img) => img.getAttribute('src') || '')
}

async function runRejectedRetained(miniProgram) {
  stubMe(rejectedRetainedMe, miniProgram)
  const view = renderProfile()
  await waitFor(() => expect(view.getByTestId('edit-identity-rejected')).toBeTruthy())
  const text = document.body.textContent || ''
  const redCard = text.includes('⚠️ 审核未通过') && text.includes(rejectedReason)
  const resubmitHint = (view.getByTestId('edit-id-photo-resubmit-hint').textContent || '')
    .includes('请重新上传身份证正反面照片后再发起人脸识别')
  const cta = view.getByTestId('edit-face-verify-cta')
  const ctaVisible = Boolean(cta) && (cta.textContent || '').includes('发起人脸识别')
  const disabledGone = !view.queryByTestId('edit-identity-panel-disabled')
  const srcs = imageSrcs(view.container)
  const noOldThumb = srcs.length === 0 && !text.includes('retained_front_3827') && !text.includes('retained_back_3827')
  cleanup()
  resetIdPhotoUploadStore()
  return { redCard, resubmitHint, ctaVisible, disabledGone, noOldThumb }
}

async function runVerifiedRetained(miniProgram) {
  stubMe(verifiedRetainedMe, miniProgram)
  const view = renderProfile()
  await waitFor(() => expect(view.container.textContent || '').includes('✅ 已认证'))
  const text = view.container.textContent || ''
  const green = text.includes('✅ 已认证') && !text.includes('⚠️ 审核未通过')
  const srcs = imageSrcs(view.container)
  const photosShown = srcs.some((s) => s.includes('retained_front_3827')) &&
    srcs.some((s) => s.includes('retained_back_3827')) &&
    srcs.some((s) => s.includes('retained_other_3827'))
  const secondApproved = text.includes('第二证件已认证')
  cleanup()
  resetIdPhotoUploadStore()
  return { green, photosShown, secondApproved }
}

async function runSecondDocRejectedRetained(miniProgram) {
  stubMe(verifiedSecondRejectedRetainedMe, miniProgram)
  const clickSpy = miniProgram ? null : vi.spyOn(HTMLInputElement.prototype, 'click').mockImplementation(() => {})
  const chooseSpy = miniProgram ? vi.spyOn(Taro, 'chooseImage').mockResolvedValue({ tempFilePaths: ['/tmp/other-3827.jpg'] }) : null
  const view = renderProfile()
  await waitFor(() => expect(view.getByTestId('second-doc-rejected')).toBeTruthy())
  const panel = view.getByTestId('second-doc-rejected')
  const panelText = panel.textContent || ''
  const srcs = imageSrcs(view.container)
  const noOldOtherThumb = !srcs.some((s) => s.includes('retained_other_3827'))
  const rejectedNoPhoto = panelText.includes('第二证件审核未通过') &&
    panelText.includes(secondRejectReason) && noOldOtherThumb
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
  return { rejectedNoPhoto, gateAction, noGateAlert }
}

describe('R4 #3827 2027-01-03 retention render', () => {
  it('H5 + weapp: rejected retained columns hide old thumb and show red card + CTA', async () => {
    const h5 = await runRejectedRetained(false)
    const weapp = await runRejectedRetained(true)
    const noThumb = h5.noOldThumb && weapp.noOldThumb && h5.redCard && weapp.redCard
    const ctaVisible = h5.ctaVisible && weapp.ctaVisible && h5.resubmitHint && weapp.resubmitHint &&
      h5.disabledGone && weapp.disabledGone
    emit(`R4_REJECTED_RETAINED_NO_THUMB=${noThumb ? 1 : 0}`)
    emit(`R4_REJECTED_CTA_VISIBLE=${ctaVisible ? 1 : 0}`)
    expect(noThumb).toBe(true)
    expect(ctaVisible).toBe(true)
  })

  it('H5 + weapp: approved retained photos show green card and photos (second doc compat)', async () => {
    const h5 = await runVerifiedRetained(false)
    const weapp = await runVerifiedRetained(true)
    const green = h5.green && weapp.green
    const compat = h5.photosShown && weapp.photosShown && h5.secondApproved && weapp.secondApproved
    emit(`R4_VERIFIED_RETAINED_GREEN=${green ? 1 : 0}`)
    emit(`R4_SECOND_DOC_VERIFIED_COMPAT=${compat ? 1 : 0}`)
    expect(green).toBe(true)
    expect(compat).toBe(true)
  })

  it('H5 + weapp: second-doc rejected with retained column hides old thumb and allows resubmit', async () => {
    const h5 = await runSecondDocRejectedRetained(false)
    const weapp = await runSecondDocRejectedRetained(true)
    const ok = h5.rejectedNoPhoto && weapp.rejectedNoPhoto &&
      h5.gateAction && weapp.gateAction && h5.noGateAlert && weapp.noGateAlert
    emit(`R4_SECOND_DOC_REJECTED_RETAINED_NO_THUMB=${ok ? 1 : 0}`)
    expect(ok).toBe(true)
  })
})
