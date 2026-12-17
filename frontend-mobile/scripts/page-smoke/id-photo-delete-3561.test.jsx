// #3561: ID / second-document delete rules (rental block, status copy,
// withdraw/reset sync) rendered with real EditProfile / IdPhotoUploader on
// H5 and weapp platform branches. Tokens go to process.stdout.
import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { render, fireEvent, waitFor, cleanup } from '@testing-library/react'
import { MemoryRouter } from 'react-router-dom'
import Taro from '@tarojs/taro'
import { dialog } from '../../src/platform'
import * as platformMock from '../../src/platform'
import { resolveIdPhotoDeleteAction } from '../../src/utils/idPhotoDeleteRule'
import IdPhotoUploader from '../../src/components/IdPhotoUploader'
import EditProfile from '../../src/pages-weapp/profile/edit/EditProfile'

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

const emit = (token, value = 1) => process.stdout.write(`${token}=${value}\n`)

const RENTAL_MSG = '您有乐器未归还，不允许删除'
const NO_LEASE_MSG = '删除后您将无法租赁乐器，确认吧？'
const ID_APP_VOID_MSG = '删除后您提交的身份证认证申请将自动作废，是否确认？'
const SECOND_DOC_APP_VOID_MSG = '删除后您提交的第二证件认证申请将自动作废，是否确认？'

const jsonOk = (data = {}) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => ({ code: 20000, data, message: 'success' }),
})

const jsonBody = (status, body) => ({
  ok: status >= 200 && status < 300,
  status,
  headers: { get: () => 'application/json' },
  json: async () => body,
})

const isDelete = (input, init) => String(input).includes('/user/id-photo') && init && String(init.method).toUpperCase() === 'DELETE'

let alertSpy
let toastSpy
let confirmSpy

beforeEach(() => {
  platformMock.__envState.miniProgram = false
  alertSpy = vi.spyOn(dialog, 'alert').mockImplementation(() => {})
  toastSpy = vi.spyOn(dialog, 'toast').mockImplementation(() => {})
  confirmSpy = vi.spyOn(dialog, 'confirm').mockResolvedValue(false)
})

afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})

const renderUploader = (props = {}) => render(
  <IdPhotoUploader
    side="front"
    initialUrl="/uploads/media/front-3561.jpg"
    {...props}
  />,
)

const renderProfile = () => render(
  <MemoryRouter initialEntries={['/profile/edit']}>
    <EditProfile />
  </MemoryRouter>,
)

async function clickRemoveAndGetConfirm(container, sideProps, expectedMsg) {
  confirmSpy.mockResolvedValue(false)
  const view = renderUploader({ side: sideProps.side || 'front', deleteContext: sideProps.deleteContext })
  const close = view.getByText('✕')
  fireEvent.click(close)
  await waitFor(() => expect(confirmSpy).toHaveBeenCalled())
  const msg = String(confirmSpy.mock.calls.at(-1)[0] || '')
  cleanup()
  return msg === expectedMsg
}

describe('R3 rental block and status copy', () => {
  it('H5 EditProfile blocks delete when has_unreturned_rental=true without confirm/DELETE', async () => {
    const fetchMock = vi.fn(async (input, init) => {
      const url = String(input)
      if (url.includes('/users/me')) {
        return jsonOk({
          id_photo_front: '/uploads/media/front-3561.jpg',
          id_photo_back: '',
          has_unreturned_rental: true,
          face_verified: false,
          id_verify_status: 'none',
          real_name: '张三',
        })
      }
      return jsonOk({})
    })
    vi.stubGlobal('fetch', fetchMock)
    const { container, getAllByText } = renderProfile()
    await waitFor(() => expect(getAllByText('✕').length).toBeGreaterThan(0))
    fireEvent.click(getAllByText('✕')[0])
    await waitFor(() => expect(alertSpy).toHaveBeenCalled())
    const msg = String(alertSpy.mock.calls.at(-1)[0] || '')
    const noConfirm = confirmSpy.mock.calls.length === 0
    const deleteCalls = fetchMock.mock.calls.filter(([url, init]) => isDelete(url, init)).length
    const photoKept = container.querySelectorAll('img').length > 0
    const blockOk = msg === RENTAL_MSG && noConfirm && deleteCalls === 0 && photoKept
    emit('R3_RENTAL_BLOCK_H5', blockOk ? 1 : 0)
    emit('R3_RENTAL_NO_CONFIRM', noConfirm ? 1 : 0)
    emit('R3_RENTAL_NO_DELETE', deleteCalls === 0 ? 1 : 0)
    emit('R3_RENTAL_MSG_EXACT', msg === RENTAL_MSG ? 1 : 0)
    expect(blockOk).toBe(true)
  })

  it('weapp blocks delete with exact toast message and no confirm/request', async () => {
    platformMock.__envState.miniProgram = true
    const requestSpy = vi.spyOn(Taro, 'request')
    const { container, getByText } = renderUploader({
      side: 'front',
      deleteContext: { hasUnreturnedRental: true },
    })
    fireEvent.click(getByText('✕'))
    await waitFor(() => expect(toastSpy).toHaveBeenCalled())
    const msg = String(toastSpy.mock.calls.at(-1)[0] || '')
    const deleteReq = requestSpy.mock.calls.filter(([opts]) => String(opts?.method || '').toUpperCase() === 'DELETE').length
    const ok = msg === RENTAL_MSG && confirmSpy.mock.calls.length === 0 && deleteReq === 0 && container.querySelector('img') !== null
    emit('R3_RENTAL_BLOCK_WEAPP', ok ? 1 : 0)
    expect(ok).toBe(true)
  })

  it('selects copy by verification state (H5 + weapp parity)', async () => {
    const h5 = {
      verifiedFront: await clickRemoveAndGetConfirm(null, { side: 'front', deleteContext: { faceVerified: true, idVerifyStatus: 'verified' } }, NO_LEASE_MSG),
      verifiedBack: await clickRemoveAndGetConfirm(null, { side: 'back', deleteContext: { faceVerified: true, idVerifyStatus: 'verified' } }, NO_LEASE_MSG),
      unverifiedFront: await clickRemoveAndGetConfirm(null, { side: 'front', deleteContext: { faceVerified: false, idVerifyStatus: 'pending_review' } }, ID_APP_VOID_MSG),
      unverifiedBack: await clickRemoveAndGetConfirm(null, { side: 'back', deleteContext: { faceVerified: false, idVerifyStatus: 'none' } }, ID_APP_VOID_MSG),
      otherApproved: await clickRemoveAndGetConfirm(null, { side: 'other', deleteContext: { otherApproved: true, idPhotoOtherStatus: 'approved' } }, NO_LEASE_MSG),
      otherPending: await clickRemoveAndGetConfirm(null, { side: 'other', deleteContext: { otherApproved: false, idPhotoOtherStatus: 'pending' } }, SECOND_DOC_APP_VOID_MSG),
    }
    emit('R3_VERIFIED_COPY', h5.verifiedFront && h5.verifiedBack ? 1 : 0)
    emit('R3_UNVERIFIED_COPY', h5.unverifiedFront && h5.unverifiedBack ? 1 : 0)
    emit('R3_OTHER_APPROVED_COPY', h5.otherApproved ? 1 : 0)
    emit('R3_OTHER_PENDING_COPY', h5.otherPending ? 1 : 0)
    expect(h5.verifiedFront && h5.verifiedBack && h5.unverifiedFront && h5.unverifiedBack && h5.otherApproved && h5.otherPending).toBe(true)

    platformMock.__envState.miniProgram = true
    const weapp = {
      verified: await clickRemoveAndGetConfirm(null, { side: 'front', deleteContext: { faceVerified: true, idVerifyStatus: 'verified' } }, NO_LEASE_MSG),
      unverified: await clickRemoveAndGetConfirm(null, { side: 'back', deleteContext: { faceVerified: false, idVerifyStatus: 'pending_review' } }, ID_APP_VOID_MSG),
      otherApproved: await clickRemoveAndGetConfirm(null, { side: 'other', deleteContext: { otherApproved: true, idPhotoOtherStatus: 'approved' } }, NO_LEASE_MSG),
      otherPending: await clickRemoveAndGetConfirm(null, { side: 'other', deleteContext: { otherApproved: false, idPhotoOtherStatus: 'pending' } }, SECOND_DOC_APP_VOID_MSG),
    }
    const parity = weapp.verified && weapp.unverified && weapp.otherApproved && weapp.otherPending
    emit('R3_WEAPP_COPY_PARITY', parity ? 1 : 0)
    expect(parity).toBe(true)
  })

  it('pure rule returns blocked action first', () => {
    const r = resolveIdPhotoDeleteAction('front', { hasUnreturnedRental: true, faceVerified: true })
    expect(r.type).toBe('blocked')
    expect(r.message).toBe(RENTAL_MSG)
  })
})

describe('R4 delete outcome sync', () => {
  it('cancelling confirmation sends no DELETE and keeps the photo', async () => {
    const fetchMock = vi.fn(async () => jsonOk({}))
    vi.stubGlobal('fetch', fetchMock)
    confirmSpy.mockResolvedValue(false)
    const onChange = vi.fn()
    const { container, getByText } = renderUploader({
      side: 'front',
      deleteContext: { faceVerified: true, idVerifyStatus: 'verified' },
      onChange,
    })
    fireEvent.click(getByText('✕'))
    await waitFor(() => expect(confirmSpy).toHaveBeenCalled())
    const deletes = fetchMock.mock.calls.filter(([url, init]) => isDelete(url, init)).length
    const kept = container.querySelector('img') !== null
    emit('R4_CANCEL_NO_DELETE', deletes === 0 ? 1 : 0)
    emit('R4_CANCEL_PHOTO_KEPT', kept && onChange.mock.calls.length === 0 ? 1 : 0)
    expect(deletes).toBe(0)
    expect(kept).toBe(true)
    expect(onChange).not.toHaveBeenCalled()
  })

  it('409 failure surfaces backend message and keeps preview/state', async () => {
    const fetchMock = vi.fn(async (input, init) => {
      if (isDelete(input, init)) {
        return jsonBody(409, { code: 40900, message: RENTAL_MSG })
      }
      return jsonOk({})
    })
    vi.stubGlobal('fetch', fetchMock)
    confirmSpy.mockResolvedValue(true)
    const onChange = vi.fn()
    const onClear = vi.fn()
    const onUploadStateChange = vi.fn()
    const { container, getByText } = renderUploader({
      side: 'front',
      deleteContext: { faceVerified: true, idVerifyStatus: 'verified' },
      onChange,
      onClear,
      onUploadStateChange,
    })
    fireEvent.click(getByText('✕'))
    await waitFor(() => expect(alertSpy).toHaveBeenCalled())
    const msg = String(alertSpy.mock.calls.at(-1)[0] || '')
    const kept = container.querySelector('img') !== null
    const stateUnchanged = onChange.mock.calls.length === 0 && onClear.mock.calls.length === 0 &&
      !onUploadStateChange.mock.calls.some(([state]) => state === 'done')
    emit('R4_FAIL_KEEP_PREVIEW', kept ? 1 : 0)
    emit('R4_FAIL_STATE_UNCHANGED', stateUnchanged ? 1 : 0)
    emit('R4_BACKEND_409_MSG', msg.includes(RENTAL_MSG) ? 1 : 0)
    expect(kept).toBe(true)
    expect(stateUnchanged).toBe(true)
    expect(msg).toContain(RENTAL_MSG)
  })

  it('weapp failure keeps the preview and shows the server reason', async () => {
    platformMock.__envState.miniProgram = true
    vi.spyOn(Taro, 'request').mockResolvedValue({
      statusCode: 409,
      data: { code: 40900, message: RENTAL_MSG },
    })
    confirmSpy.mockResolvedValue(true)
    const onChange = vi.fn()
    const { container, getByText } = renderUploader({
      side: 'front',
      deleteContext: { faceVerified: true, idVerifyStatus: 'verified' },
      onChange,
    })
    fireEvent.click(getByText('✕'))
    await waitFor(() => expect(toastSpy).toHaveBeenCalled())
    const msg = String(toastSpy.mock.calls.at(-1)[0] || '')
    const kept = container.querySelector('img') !== null
    emit('R4_WEAPP_FAIL_KEEP_PREVIEW', kept && msg.includes(RENTAL_MSG) ? 1 : 0)
    expect(kept).toBe(true)
    expect(msg).toContain(RENTAL_MSG)
  })

  it('verified front delete refreshes /users/me and resets the verified UI', async () => {
    let meCalls = 0
    let deleted = false
    const fetchMock = vi.fn(async (input, init) => {
      const url = String(input)
      if (isDelete(url, init)) {
        deleted = true
        return jsonOk({})
      }
      if (url.includes('/users/me') && (!init || String(init.method || 'GET').toUpperCase() === 'GET')) {
        meCalls += 1
        if (!deleted) {
          return jsonOk({
            name: '张三',
            real_name: '张三',
            id_card_no: '110101199001011234',
            id_photo_front: '/uploads/media/front-3561.jpg',
            id_photo_back: '/uploads/media/back-3561.jpg',
            face_verified: true,
            face_verified_at: '2026-01-01T00:00:00Z',
            id_verify_status: 'verified',
            has_unreturned_rental: false,
          })
        }
        return jsonOk({
          name: '张三',
          real_name: '张三',
          id_card_no: '110101199001011234',
          id_photo_front: '',
          id_photo_back: '/uploads/media/back-3561.jpg',
          face_verified: false,
          id_verify_status: 'none',
          has_unreturned_rental: false,
        })
      }
      return jsonOk({})
    })
    vi.stubGlobal('fetch', fetchMock)
    confirmSpy.mockResolvedValue(true)
    const { container, getAllByText } = renderProfile()
    await waitFor(() => expect(container.textContent).toContain('✅ 已认证'))
    fireEvent.click(getAllByText('✕')[0])
    await waitFor(() => expect(fetchMock.mock.calls.filter(([url, init]) => isDelete(url, init)).length).toBe(1))
    await waitFor(() => expect(meCalls).toBeGreaterThanOrEqual(2))
    await waitFor(() => expect(container.textContent).not.toContain('✅ 已认证'))
    const uiReset = !container.textContent.includes('✅ 已认证')
    emit('R4_SUCCESS_REFRESH_ME', meCalls >= 2 ? 1 : 0)
    emit('R4_VERIFIED_UI_RESET', uiReset ? 1 : 0)
    expect(uiReset).toBe(true)
  })

  it('pending second document delete refreshes /users/me and clears the pending UI', async () => {
    let meCalls = 0
    let deleted = false
    const fetchMock = vi.fn(async (input, init) => {
      const url = String(input)
      if (isDelete(url, init)) {
        deleted = true
        return jsonOk({})
      }
      if (url.includes('/users/me') && (!init || String(init.method || 'GET').toUpperCase() === 'GET')) {
        meCalls += 1
        if (!deleted) {
          return jsonOk({
            name: '张三',
            id_photo_front: '',
            id_photo_back: '',
            id_photo_other: '/uploads/media/other-3561.jpg',
            id_photo_other_status: 'pending',
            id_photo_other_verified: false,
            has_unreturned_rental: false,
          })
        }
        return jsonOk({
          name: '张三',
          id_photo_front: '',
          id_photo_back: '',
          id_photo_other: '',
          id_photo_other_status: 'none',
          id_photo_other_verified: false,
          has_unreturned_rental: false,
        })
      }
      return jsonOk({})
    })
    vi.stubGlobal('fetch', fetchMock)
    confirmSpy.mockResolvedValue(true)
    const { container, getByText } = renderProfile()
    await waitFor(() => expect(container.querySelector('[data-testid="second-doc-pending"]')).not.toBeNull())
    fireEvent.click(getByText('✕'))
    await waitFor(() => expect(fetchMock.mock.calls.filter(([url, init]) => isDelete(url, init)).length).toBe(1))
    await waitFor(() => expect(container.querySelector('[data-testid="second-doc-pending"]')).toBeNull())
    const reset = meCalls >= 2 && container.querySelector('[data-testid="second-doc-pending"]') === null
    emit('R4_SECOND_DOC_UI_RESET', reset ? 1 : 0)
    expect(reset).toBe(true)
  })
})
