// #3428 R6 / R8：签署页（H5 render）+ 订单详情入口（顾客/员工/无模板 + weapp 副本）。
//
// 证据形态：@testing-library 真实 render（非源码 grep）：
//   * 签署页：状态 + 驳回原因可见；未选文件时提交置灰；选图后上传 → 状态切「待审核」；
//     后端 message 原样展示（禁止改写成固定文案）。
//   * 订单详情：顾客有「上传签字件」入口；员工无入口；驳回原因可见；required=false 不渲染卡片。
//   * weapp 副本：同一套控件在 pages-weapp/order-detail/OrderDetail.jsx 同样可达。
// token 走 process.stdout（setup.js 已 mock console.log）。
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, cleanup, waitFor, fireEvent, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { installFetchMock, makeToken, customerToken } from './mock-platform'

const emit = (token) => process.stdout.write(`${token}\n`)
const bit = (v) => (v ? '1' : '0')

const STAFF_TOKEN = makeToken()
const CUSTOMER_TOKEN = customerToken()

const setIdentity = (which) => {
  window.localStorage.setItem('token', which === 'customer' ? CUSTOMER_TOKEN : STAFF_TOKEN)
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const jsonResp = (payload, status = 200) => ({
  ok: status < 400,
  status,
  headers: { get: () => 'application/json' },
  json: async () => payload,
  text: async () => JSON.stringify(payload),
  clone() { return this },
})

const agreementPayload = (overrides = {}) => ({
  code: 20000,
  data: {
    order_id: 'order-1',
    order_no: 'YL20261213-001',
    required: true,
    status: 'not_uploaded',
    deposit_tier: 'reduced',
    message: '请先上传担保协议签字件（可拍照或从相册选择）',
    agreement: { status: 'not_uploaded', upload_count: 0 },
    ...overrides,
  },
})

// 只接管协议端点，其余走 setup.js 的默认 mock。
const stubAgreementApis = ({ state = agreementPayload(), upload = null } = {}) => {
  const baseFetch = installFetchMock()
  const calls = []
  const fetchMock = vi.fn(async (input, init) => {
    const url = String(input)
    if (url.includes('/agreement/signed')) {
      calls.push({ url, method: (init && init.method) || 'GET' })
      return upload || jsonResp({ code: 20000, data: { status: 'pending_review', message: '扫描件已提交，等待员工审核' } })
    }
    if (url.includes('/agreement')) return jsonResp(state)
    return baseFetch(input, init)
  })
  vi.stubGlobal('fetch', fetchMock)
  return { fetchMock, calls }
}

// H5 文件选择：页面运行期创建隐式 input 并 click()。jsdom 不会弹窗，
// 这里给原型挂上可观测的 files + click 触发 change（不改生产代码 API）。
const stubH5FilePicker = (file) => {
  Object.defineProperty(HTMLInputElement.prototype, 'files', {
    configurable: true,
    get() { return [file] },
  })
  const clickSpy = vi.spyOn(HTMLInputElement.prototype, 'click').mockImplementation(function trigger() {
    this.dispatchEvent(new Event('change'))
  })
  return clickSpy
}

const renderSignPage = async (entry = '/agreement-sign?order_id=order-1') => {
  const { default: AgreementSign } = await import('../../src/pages/AgreementSign')
  return render(
    <MemoryRouter initialEntries={[entry]}>
      <Routes>
        <Route path="/agreement-sign" element={<AgreementSign />} />
      </Routes>
    </MemoryRouter>,
  )
}

const renderOrderDetail = async (identity) => {
  setIdentity(identity)
  const { default: OrderDetail } = await import('../../src/pages/OrderDetail')
  return render(
    <MemoryRouter initialEntries={['/order?id=order-1']}>
      <Routes>
        <Route path="/order" element={<OrderDetail />} />
        <Route path="/order/:id" element={<OrderDetail />} />
      </Routes>
    </MemoryRouter>,
  )
}

const card = () => document.body.querySelector('[data-testid="agreement-card"]')
const uploadEntry = () => document.body.querySelector('[data-testid="agreement-upload-entry"]')

afterEach(() => {
  cleanup()
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
})

describe('#3428 R6 签署页（H5 render）', () => {
  it('驳回态：状态 + 原因可见；未选文件提交置灰；选图后上传 → 待审核', async () => {
    setIdentity('customer')
    const { calls } = stubAgreementApis({
      state: agreementPayload({
        status: 'rejected',
        message: '担保协议审核未通过，请按驳回原因修改后重新上传',
        agreement: { status: 'rejected', reject_reason: '签字不清', upload_count: 1 },
      }),
    })
    stubH5FilePicker(new File(['%PDF-1.4 fake'], 'signed.pdf', { type: 'application/pdf' }))

    await renderSignPage()

    const statusEl = await waitFor(() => screen.getByTestId('agreement-sign-status'), { timeout: 20000 })
    emit('R6_RENDER=1')
    emit(`R6_STATUS_SHOWN=${bit(/已驳回/.test(statusEl.textContent || ''))}`)
    expect(statusEl.textContent).toContain('已驳回')

    const reason = screen.getByTestId('agreement-sign-reject-reason')
    emit(`R6_REJECT_REASON_SHOWN=${bit(/签字不清/.test(reason.textContent || ''))}`)
    expect(reason.textContent).toContain('签字不清')

    const uploadBtn = screen.getByTestId('agreement-sign-upload')
    emit(`R6_SUBMIT_DISABLED=${bit(!!uploadBtn.disabled)}`)
    expect(uploadBtn.disabled).toBe(true)

    // 选择文件 → 提交可用 → 上传。
    fireEvent.click(screen.getByTestId('agreement-sign-choose'))
    await waitFor(() => expect(screen.getByTestId('agreement-sign-upload').disabled).toBe(false), { timeout: 20000 })
    fireEvent.click(screen.getByTestId('agreement-sign-upload'))

    await waitFor(() => expect(calls.length).toBeGreaterThan(0), { timeout: 20000 })
    emit(`R6_UPLOAD_POST=${bit(calls[0].method === 'POST')}`)
    expect(calls[0].method).toBe('POST')

    await waitFor(() => expect(screen.getByTestId('agreement-sign-status').textContent).toContain('待审核'), { timeout: 20000 })
    emit('R6_PENDING_AFTER_UPLOAD=1')
    emit('R6_OK=1')
  })

  it('后端错误 message 原样展示（不改写成固定文案）', async () => {
    setIdentity('customer')
    const backendMessage = '扫描件仅支持 PDF / JPEG / PNG（按文件内容判定），请重新导出后上传'
    stubAgreementApis({
      upload: jsonResp({ code: 40003, message: backendMessage }, 400),
    })
    stubH5FilePicker(new File(['not-an-image'], 'signed.png', { type: 'image/png' }))

    await renderSignPage()
    await waitFor(() => screen.getByTestId('agreement-sign-choose'), { timeout: 20000 })
    fireEvent.click(screen.getByTestId('agreement-sign-choose'))
    await waitFor(() => expect(screen.getByTestId('agreement-sign-upload').disabled).toBe(false), { timeout: 20000 })
    fireEvent.click(screen.getByTestId('agreement-sign-upload'))

    const errEl = await waitFor(() => screen.getByTestId('agreement-sign-error'), { timeout: 20000 })
    emit(`R6_ERROR_FROM_BACKEND=${bit((errEl.textContent || '').includes(backendMessage))}`)
    expect(errEl.textContent).toContain(backendMessage)
  })
})

describe('#3428 R8 订单详情入口（H5 + weapp 副本）', () => {
  it('顾客：卡片 + 驳回原因 + 上传入口', async () => {
    stubAgreementApis({
      state: agreementPayload({
        status: 'rejected',
        message: '担保协议审核未通过，请按驳回原因修改后重新上传',
        agreement: { status: 'rejected', reject_reason: '签字不清', upload_count: 1 },
      }),
    })
    await renderOrderDetail('customer')
    await waitFor(() => expect(card()).toBeTruthy(), { timeout: 20000 })
    expect(document.body.textContent).toContain('担保协议')
    const reason = document.body.querySelector('[data-testid="agreement-reject-reason"]')
    emit(`R8_CUSTOMER_ENTRY=${bit(!!card() && !!uploadEntry())}`)
    emit(`R8_REJECT_REASON_SHOWN=${bit(!!reason && /签字不清/.test(reason.textContent || ''))}`)
    expect(reason).toBeTruthy()
    expect(reason.textContent).toContain('签字不清')
  })

  it('员工：卡片可见但没有上传入口', async () => {
    stubAgreementApis({
      state: agreementPayload({ status: 'pending_review', agreement: { status: 'pending_review', upload_count: 1 } }),
    })
    await renderOrderDetail('staff')
    await waitFor(() => expect(card()).toBeTruthy(), { timeout: 20000 })
    emit(`R8_STAFF_NO_ENTRY=${bit(!!card() && !uploadEntry())}`)
    expect(uploadEntry()).toBeNull()
  })

  it('required=false：不渲染卡片', async () => {
    stubAgreementApis({
      state: agreementPayload({ required: false, status: 'not_required', agreement: null, message: '该订单无需签署担保协议' }),
    })
    await renderOrderDetail('customer')
    await waitFor(() => expect(screen.getByText('订单详情')).toBeTruthy(), { timeout: 20000 }).catch(() => {})
    await new Promise((resolve) => { setTimeout(resolve, 300) })
    emit(`R8_NO_CARD_WHEN_NOT_REQUIRED=${bit(!card())}`)
    expect(card()).toBeNull()
  })

  it('weapp 副本：顾客侧卡片 + 上传入口可达', async () => {
    stubAgreementApis({
      state: agreementPayload({ status: 'not_uploaded', agreement: { status: 'not_uploaded', upload_count: 0 } }),
    })
    setIdentity('customer')
    window.history.replaceState({}, '', '/weapp-order-detail?id=order-1')
    const { default: WeappOrderDetail } = await import('../../src/pages-weapp/order-detail/OrderDetail')
    render(
      <MemoryRouter initialEntries={['/weapp-order-detail?id=order-1']}>
        <WeappOrderDetail />
      </MemoryRouter>,
    )
    await waitFor(() => expect(card()).toBeTruthy(), { timeout: 20000 })
    emit(`R8_WEAPP_ENTRY=${bit(!!card() && !!uploadEntry())}`)
    expect(uploadEntry()).toBeTruthy()
    emit('R8_OK=1')
  })
})
