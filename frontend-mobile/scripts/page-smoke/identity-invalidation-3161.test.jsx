// #3161 R9/R10: checkout second-document eligibility gating + identity
// invalidation banners (real jsdom render + fireEvent).
import { describe, it, expect, afterEach, beforeEach, afterAll, vi } from 'vitest'
import { render, cleanup, waitFor, fireEvent, screen, act } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { installFetchMock, customerToken } from './mock-platform'
import { fixtures } from './fixtures'
import { captureRender } from './harness'
import { dialog } from '../../src/platform'

vi.mock('../../src/components/IdPhotoUploader', () => ({
  default: () => <div data-testid="id-photo-uploader-mock" />,
}))
vi.mock('../../src/components/AddressManager', () => ({ default: () => null }))

const emit = (token) => process.stdout.write(`${token}\n`)

const observed = {
  zeroBlockedH5: false,
  zeroBlockedWeapp: false,
  zeroReason: false,
  zeroAllowedWithDoc: false,
  reducedHiddenNoDoc: false,
  reducedReason: false,
  batchZeroBlocked: false,
  faceVerifyBanner: false,
  faceVerifyVerifiedNoBanner: false,
  editProfileHint: false,
  renderFatal: 0,
}

const json = (body, status = 200) => ({
  ok: status < 400,
  status,
  headers: { get: () => 'application/json' },
  json: async () => body,
  text: async () => JSON.stringify(body),
  clone() { return this },
})

function stubApi({ otherVerified = false, me, orderCode = 20000, eligibilityFail = false } = {}) {
  const calls = { orders: 0, batch: 0 }
  const baseFetch = installFetchMock()
  vi.stubGlobal('fetch', vi.fn(async (input, init = {}) => {
    const url = String(input)
    const method = String(init.method || 'GET').toUpperCase()
    if (url.includes('/user/deposit-waiver/eligibility')) {
      if (eligibilityFail) return json({ code: 20000, data: { eligible: false, reasons: ['load_failed'] } })
      return json({
        code: 20000,
        data: {
          eligible: otherVerified,
          reasons: otherVerified ? [] : ['second_doc_not_verified'],
          id_photo_other_verified: otherVerified,
        },
      })
    }
    if (method === 'POST' && url.includes('/user/orders/batch')) {
      calls.batch += 1
      return json({ code: 20000, message: 'success', data: { orders: [{ order_id: 'o-batch-3161', requires_assessment: false }] } })
    }
    if (method === 'POST' && url.includes('/user/orders')) {
      calls.orders += 1
      if (orderCode !== 20000) return json({ code: orderCode, message: '差额押金需先完成第二证件认证，请在「编辑资料」上传第二证件并等待审核' }, 403)
      return json({ code: 20000, message: 'success', data: { order_id: 'o-3161', requires_assessment: false } })
    }
    if (me && url.includes('/users/me')) return json(me)
    return baseFetch(input, init)
  }))
  return calls
}

const setCustomerToken = () => {
  window.localStorage.setItem('token', customerToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const submitButton = () => {
  const btns = Array.from(document.querySelectorAll('button'))
  const target = btns.find(b => /提交订单|确认支付/.test(String(b.textContent || '')))
  if (!target) throw new Error('BUTTONS=' + btns.map(b => JSON.stringify(b.textContent)).join('|'))
  return target
}

const clickAndSettle = async () => {
  fireEvent.click(submitButton())
  await act(async () => { await new Promise(r => setTimeout(r, 120)) })
}

async function renderH5(entry, elementOverride) {
  window.history.replaceState({}, '', entry)
  if (elementOverride) return elementOverride()
  const { default: Page } = await import('../../src/pages/Checkout')
  return <MemoryRouter initialEntries={[entry]}><Routes><Route path="/checkout" element={<Page />} /></Routes></MemoryRouter>
}

async function renderWeapp(entry) {
  window.history.replaceState({}, '', entry)
  const { default: Page } = await import('../../src/pages-weapp/Checkout')
  return <Page />
}

beforeEach(() => {
  setCustomerToken()
})

afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})

afterAll(() => {
  emit(`CHECKOUT_ZERO_BLOCKED_H5=${observed.zeroBlockedH5 ? 1 : 0}`)
  emit(`CHECKOUT_ZERO_BLOCKED_WEAPP=${observed.zeroBlockedWeapp ? 1 : 0}`)
  emit(`CHECKOUT_ZERO_REASON=${observed.zeroReason ? 1 : 0}`)
  emit(`CHECKOUT_ZERO_ALLOWED_WITH_DOC=${observed.zeroAllowedWithDoc ? 1 : 0}`)
  emit(`CHECKOUT_REDUCED_HIDDEN_NO_DOC=${observed.reducedHiddenNoDoc ? 1 : 0}`)
  emit(`CHECKOUT_REDUCED_REASON=${observed.reducedReason ? 1 : 0}`)
  emit(`CHECKOUT_BATCH_ZERO_BLOCKED=${observed.batchZeroBlocked ? 1 : 0}`)
  emit(`CHECKOUT_RENDER_FATAL=${observed.renderFatal}`)
  emit(`FACEVERIFY_INVALIDATED_BANNER=${observed.faceVerifyBanner ? 1 : 0}`)
  emit(`FACEVERIFY_VERIFIED_NO_BANNER=${observed.faceVerifyVerifiedNoBanner ? 1 : 0}`)
  emit(`EDITPROFILE_INVALIDATED_HINT=${observed.editProfileHint ? 1 : 0}`)
  emit(`VERIFY_RENDER_FATAL=${observed.renderFatal}`)
})

describe('#3161 R9 checkout second-document gating', () => {
  it('H5 zero-deposit blocked without second doc (no order request)', async () => {
    const calls = stubApi({ otherVerified: false })
    const alerts = []
    vi.spyOn(dialog, 'alert').mockImplementation((m) => { alerts.push(String(m)); return Promise.resolve() })
    const element = await renderH5('/checkout?id=inst-zero')
    const errors = await captureRender(element, 200)
    observed.renderFatal += errors.length
    await waitFor(() => expect(document.body.textContent).toContain('测试路 1 号'))
    await clickAndSettle()
    const msg = alerts.join(' | ')
    observed.zeroBlockedH5 = calls.orders === 0 && msg.includes('零押金租赁需先完成第二证件认证')
    observed.zeroReason = observed.zeroReason || msg.includes('零押金租赁需先完成第二证件认证')
    expect(observed.zeroBlockedH5).toBe(true)
  })

  it('weapp zero-deposit blocked without second doc (no order request)', async () => {
    const calls = stubApi({ otherVerified: false })
    const alerts = []
    vi.spyOn(dialog, 'alert').mockImplementation((m) => { alerts.push(String(m)); return Promise.resolve() })
    const element = await renderWeapp('/weapp-checkout?id=inst-zero')
    const errors = await captureRender(element, 200)
    observed.renderFatal += errors.length
    await waitFor(() => expect(document.body.textContent).toContain('测试路 1 号'))
    await clickAndSettle()
    const msg = alerts.join(' | ')
    observed.zeroBlockedWeapp = calls.orders === 0 && msg.includes('零押金租赁需先完成第二证件认证')
    observed.zeroReason = observed.zeroReason || msg.includes('零押金租赁需先完成第二证件认证')
    expect(observed.zeroBlockedWeapp).toBe(true)
  })

  it('zero-deposit allowed when second doc verified', async () => {
    const calls = stubApi({ otherVerified: true })
    const element = await renderH5('/checkout?id=inst-zero')
    const errors = await captureRender(element, 200)
    observed.renderFatal += errors.length
    await waitFor(() => expect(document.body.textContent).toContain('测试路 1 号'))
    await clickAndSettle()
    observed.zeroAllowedWithDoc = calls.orders === 1
    expect(observed.zeroAllowedWithDoc).toBe(true)
  })

  it('reduced tier hidden without second doc + reason shown (H5 + weapp)', async () => {
    stubApi({ otherVerified: false })
    let element = await renderH5('/checkout?id=inst-1')
    let errors = await captureRender(element, 200)
    observed.renderFatal += errors.length
    await waitFor(() => expect(document.body.textContent).toContain('测试路 1 号'))
    const h5Text = document.body.textContent || ''
    const h5Hidden = !screen.queryByText('差额押金') && h5Text.includes('差额押金需先完成第二证件认证')
    cleanup()

    stubApi({ otherVerified: false })
    element = await renderWeapp('/weapp-checkout?id=inst-1')
    errors = await captureRender(element, 200)
    observed.renderFatal += errors.length
    await waitFor(() => expect(document.body.textContent).toContain('测试路 1 号'))
    const weappText = document.body.textContent || ''
    const weappHidden = !screen.queryByText('差额押金（减免）') && weappText.includes('差额押金需先完成第二证件认证')
    observed.reducedHiddenNoDoc = h5Hidden && weappHidden
    observed.reducedReason = h5Text.includes('差额押金需先完成第二证件认证') && weappText.includes('差额押金需先完成第二证件认证')
    expect(observed.reducedHiddenNoDoc).toBe(true)
    expect(observed.reducedReason).toBe(true)
  })

  it('batch checkout blocked when cart contains a zero-deposit item without second doc', async () => {
    const zeroItem = {
      ...fixtures.cartItem,
      instrument_id: 'inst-zero',
      id: 'inst-zero',
      name: '零押金乐器',
      deposit: 0,
      pricing_v2: fixtures.zeroPricingV2,
    }
    window.localStorage.setItem('cart_user-1', JSON.stringify({ items: [zeroItem] }))
    window.localStorage.removeItem('cart_checkout')
    const calls = stubApi({ otherVerified: false })
    const alerts = []
    vi.spyOn(dialog, 'alert').mockImplementation((m) => { alerts.push(String(m)); return Promise.resolve() })
    const element = await renderH5('/checkout')
    const errors = await captureRender(element, 200)
    observed.renderFatal += errors.length
    await waitFor(() => expect(document.body.textContent).toContain('测试路 1 号'))
    await clickAndSettle()
    observed.batchZeroBlocked = calls.batch === 0 && alerts.join(' | ').includes('零押金租赁需先完成第二证件认证')
    expect(observed.batchZeroBlocked).toBe(true)
  })
})

describe('#3161 R10 identity invalidation hints', () => {
  const invalidatedMe = {
    code: 20000,
    data: {
      id: 'user-1',
      name: '张三',
      phone: '13800000000',
      face_verified: false,
      id_verify_status: 'uploaded',
      identity_invalidated_at: '2026-12-07T10:00:00Z',
      identity_invalidation_reason: 'id_photo_back_changed',
      id_photo_front: '/uploads/media/front.jpg',
      id_photo_back: '/uploads/media/back.jpg',
      id_photo_other: '',
    },
  }

  it('FaceVerify shows invalidation banner for unverified invalidated user', async () => {
    stubApi({ me: invalidatedMe })
    const { default: FaceVerify } = await import('../../src/pages/FaceVerify')
    const element = (
      <MemoryRouter initialEntries={['/face-verify']}>
        <Routes><Route path="/face-verify" element={<FaceVerify />} /></Routes>
      </MemoryRouter>
    )
    const errors = await captureRender(element, 200)
    observed.renderFatal += errors.length
    await waitFor(() => expect(document.body.textContent).toContain('证件信息已变更，请重新完成实名核身'))
    observed.faceVerifyBanner = document.body.textContent.includes('证件信息已变更，请重新完成实名核身')
    expect(observed.faceVerifyBanner).toBe(true)
    expect(document.body.textContent).not.toContain('id_photo_back_changed')
  })

  it('FaceVerify hides invalidation banner for verified user', async () => {
    stubApi({
      me: {
        code: 20000,
        data: {
          id: 'user-1', name: '张三', face_verified: true, id_verify_status: 'verified',
          identity_invalidated_at: null, identity_invalidation_reason: null,
          id_photo_front: '/uploads/media/front.jpg', id_photo_back: '/uploads/media/back.jpg',
        },
      },
    })
    const { default: FaceVerify } = await import('../../src/pages/FaceVerify')
    const element = (
      <MemoryRouter initialEntries={['/face-verify']}>
        <Routes><Route path="/face-verify" element={<FaceVerify />} /></Routes>
      </MemoryRouter>
    )
    const errors = await captureRender(element, 200)
    observed.renderFatal += errors.length
    await waitFor(() => expect(document.body.textContent).toContain('已实名认证'))
    observed.faceVerifyVerifiedNoBanner = !document.body.textContent.includes('证件信息已变更')
    expect(observed.faceVerifyVerifiedNoBanner).toBe(true)
  })

  it('EditProfile shows invalidation hint above ID photo section', async () => {
    stubApi({ me: invalidatedMe })
    const { default: EditProfile } = await import('../../src/pages-weapp/profile/edit/EditProfile')
    const element = (
      <MemoryRouter initialEntries={['/profile/edit']}>
        <Routes><Route path="/profile/edit" element={<EditProfile />} /></Routes>
      </MemoryRouter>
    )
    const errors = await captureRender(element, 200)
    observed.renderFatal += errors.length
    await waitFor(() => expect(document.body.textContent).toContain('证件已变更，需重新完成实名核身'))
    observed.editProfileHint = document.body.textContent.includes('证件已变更，需重新完成实名核身')
    expect(observed.editProfileHint).toBe(true)
  })
})
