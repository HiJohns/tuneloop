// #3164 R6：移动端担保协议（订单详情卡片 / 签署页 / 40330 页内对话框）。
//
// 证据形态：@testing-library 真实 render（非源码 grep）——
//   * 顾客订单详情：担保协议卡片 + 「下载协议」+「上传签字件」；
//   * 员工订单详情：卡片 + 「下载协议」，**无**上传入口；
//   * 签署页：状态 + 下载/选择/提交控件；
//   * 支付页 40330：页内对话框（去签署/取消），不自动跳转；
//   * 可证伪负例：修前朴素片段（只有标题、无状态/无控件）必须判红。
// 证据 token 走 process.stdout（setup.js 已 mock console.log）。
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, cleanup, waitFor, fireEvent, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { installFetchMock, makeToken, customerToken } from './mock-platform'
import { fixtures } from './fixtures'

const emit = (token) => process.stdout.write(`${token}\n`)
const bit = (v) => (v ? '1' : '0')

const STAFF_TOKEN = makeToken()
const CUSTOMER_TOKEN = customerToken()

const setIdentity = (which) => {
  window.localStorage.setItem('token', which === 'customer' ? CUSTOMER_TOKEN : STAFF_TOKEN)
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const jsonResp = (payload) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => payload,
  text: async () => JSON.stringify(payload),
  clone() { return this },
})

const blobResp = () => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/octet-stream' },
  json: async () => ({}),
  blob: async () => new Blob([new Uint8Array([1, 2, 3])]),
  text: async () => '',
  clone() { return this },
})

const agreementPayload = (overrides = {}) => ({
  code: 20000,
  data: {
    order_id: 'order-1',
    order_no: 'YL20261207-001',
    required: true,
    status: 'not_uploaded',
    deposit_tier: 'reduced',
    deposit_tier_label: '差额押金',
    can_pay: false,
    message: '请先签署担保协议：在订单详情下载协议，担保人签字后上传扫描件',
    agreement: { status: 'not_uploaded', upload_count: 0 },
    ...overrides,
  },
})

// 只接管协议相关端点，其余仍走 setup.js 的默认 mock。
const stubAgreementApis = ({ agreement = agreementPayload(), prepay } = {}) => {
  // 每次重建 setup.js 的默认 mock（不用 vi.unstubAllGlobals，否则后续用例失去默认响应）。
  const baseFetch = installFetchMock()
  const fetchMock = vi.fn(async (input, init) => {
    const url = String(input)
    if (url.includes('/agreement/instance')) return blobResp()
    if (url.includes('/agreement/signed')) return jsonResp({ code: 20000, data: { status: 'pending_review', message: '扫描件已提交，等待员工审核' } })
    if (url.includes('/agreement/review')) return jsonResp({ code: 20000, data: { status: 'approved' } })
    if (url.includes('/agreement')) return jsonResp(agreement)
    if (url.includes('/pay/prepay') && prepay) return jsonResp(prepay)
    return baseFetch(input, init)
  })
  vi.stubGlobal('fetch', fetchMock)
  return fetchMock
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
    </MemoryRouter>
  )
}

const card = () => document.body.querySelector('[data-testid="agreement-download"]')
const uploadEntry = () => document.body.querySelector('[data-testid="agreement-upload-entry"]')
const statusTag = () => /待签署|待审核|已通过|已驳回|无需签署/.test(document.body.textContent || '')

// 修前朴素片段：只有标题，没有状态/下载/上传控件（可证伪负例）。
const NaiveAgreementCard = () => (
  <div>
    <div>担保协议</div>
  </div>
)

afterEach(() => {
  cleanup()
})

describe('#3164 移动端担保协议', () => {
  it('顾客订单详情：卡片 + 下载协议 + 上传签字件入口', async () => {
    stubAgreementApis()
    renderOrderDetail('customer')
    await waitFor(() => expect(card()).toBeTruthy(), { timeout: 20000 })
    expect(document.body.textContent).toContain('担保协议')
    expect(document.body.textContent).toContain('下载协议')
    expect(uploadEntry()).toBeTruthy()
    expect(statusTag()).toBe(true)
    emit(`R6_CUSTOMER_CARD=${bit(!!card() && statusTag())}`)
    emit(`R6_UPLOAD_ENTRY=${bit(!!uploadEntry())}`)
  })

  it('员工订单详情：卡片 + 下载协议，但没有上传入口', async () => {
    stubAgreementApis()
    renderOrderDetail('staff')
    await waitFor(() => expect(card()).toBeTruthy(), { timeout: 20000 })
    expect(uploadEntry()).toBeNull()
    emit(`R6_STAFF_CARD=${bit(!!card() && !uploadEntry())}`)
  })

  it('签署页：状态 + 下载 / 选择 / 提交控件可见', async () => {
    stubAgreementApis({ agreement: agreementPayload({ status: 'rejected', agreement: { status: 'rejected', reject_reason: '签字不清' } }) })
    setIdentity('customer')
    const { default: AgreementSign } = await import('../../src/pages/AgreementSign')
    render(
      <MemoryRouter initialEntries={['/agreement-sign?order_id=order-1']}>
        <Routes>
          <Route path="/agreement-sign" element={<AgreementSign />} />
        </Routes>
      </MemoryRouter>
    )
    await waitFor(() => expect(screen.getByTestId('agreement-sign-status')).toBeTruthy(), { timeout: 20000 })
    expect(screen.getByTestId('agreement-sign-download')).toBeTruthy()
    expect(screen.getByTestId('agreement-sign-choose')).toBeTruthy()
    expect(screen.getByTestId('agreement-sign-upload')).toBeTruthy()
    expect(document.body.textContent).toContain('驳回原因：签字不清')
    emit(`R6_SIGN_PAGE=${bit(!!screen.getByTestId('agreement-sign-upload'))}`)
  })

  it('支付页 40330：页内对话框（去签署/取消），不自动跳转', async () => {
    stubAgreementApis({
      prepay: { code: 40330, message: '请先签署担保协议：在订单详情下载协议，担保人签字后上传扫描件', data: { reason: 'agreement_not_approved', agreement_status: 'not_uploaded' } },
    })
    setIdentity('customer')
    const { default: Payment } = await import('../../src/pages/Payment')
    render(
      <MemoryRouter initialEntries={['/payment?type=rent&id=order-1']}>
        <Routes>
          <Route path="/payment" element={<Payment />} />
          <Route path="/agreement-sign" element={<div>SIGN_PAGE_SENTINEL</div>} />
          <Route path="/success" element={<div>SUCCESS_SENTINEL</div>} />
        </Routes>
      </MemoryRouter>
    )
    const payButton = await waitFor(() => screen.getByText(/微信支付|确认支付/)
      .closest('button'), { timeout: 20000 })
    fireEvent.click(payButton)
    await waitFor(() => expect(screen.getByTestId('agreement-gate-dialog')).toBeTruthy())
    // 未自动跳转：仍在支付页（未进成功页/签署页），且后端原因可见。
    expect(document.body.textContent).not.toContain('SUCCESS_SENTINEL')
    expect(document.body.textContent).not.toContain('SIGN_PAGE_SENTINEL')
    expect(document.body.textContent).toContain('请先签署担保协议')
    expect(screen.getByTestId('agreement-gate-go-sign')).toBeTruthy()
    expect(screen.getByTestId('agreement-gate-cancel')).toBeTruthy()
    emit(`R6_40330_DIALOG=${bit(!!screen.getByTestId('agreement-gate-dialog'))}`)

    // 「去签署」显式跳转（用户主动动作）。
    fireEvent.click(screen.getByTestId('agreement-gate-go-sign'))
    await waitFor(() => expect(document.body.textContent).toContain('SIGN_PAGE_SENTINEL'))
  })

  it('负例：修前朴素卡片（无状态/无控件）必须判红', async () => {
    render(<NaiveAgreementCard />)
    const naiveCard = document.body.querySelector('[data-testid="agreement-download"]')
    const naiveUpload = document.body.querySelector('[data-testid="agreement-upload-entry"]')
    const naiveStatus = /待签署|待审核|已通过|已驳回/.test(document.body.textContent || '')
    const red = !naiveCard && !naiveUpload && !naiveStatus
    emit(`R6_NAIVE_RED=${bit(red)}`)
    expect(red).toBe(true)
  })
})

// fixtures.order 被 order detail 使用（保持与默认 mock 一致，防止误删依赖）。
void fixtures

// ---------------------------------------------------------------------------
// Rev 2：weapp 两个独立副本对等（pages-weapp 不加载共享 pages/*.jsx，必须逐副本实现）
// ---------------------------------------------------------------------------

const renderWeappOrderDetail = async (identity) => {
  setIdentity(identity)
  window.history.replaceState({}, '', '/weapp-order-detail?id=order-1')
  const { default: WeappOrderDetail } = await import('../../src/pages-weapp/order-detail/OrderDetail')
  return render(
    <MemoryRouter initialEntries={['/weapp-order-detail?id=order-1']}>
      <WeappOrderDetail />
    </MemoryRouter>
  )
}

const renderWeappPayment = async () => {
  setIdentity('customer')
  window.history.replaceState({}, '', '/weapp-payment?type=rent&id=order-1')
  const { default: WeappPayment } = await import('../../src/pages-weapp/payment/Payment')
  return render(
    <MemoryRouter initialEntries={['/weapp-payment?type=rent&id=order-1']}>
      <WeappPayment />
    </MemoryRouter>
  )
}

describe('#3164 移动端担保协议 — weapp 独立副本对等（Rev 2）', () => {
  it('weapp 订单详情：顾客侧卡片 + 下载/上传入口可见（员工无上传）', async () => {
    stubAgreementApis()
    renderWeappOrderDetail('customer')
    await waitFor(() => expect(card()).toBeTruthy(), { timeout: 20000 })
    expect(document.body.textContent).toContain('担保协议')
    expect(document.body.textContent).toContain('下载协议')
    expect(uploadEntry()).toBeTruthy()
    expect(statusTag()).toBe(true)
    emit(`R6_WEAPP_CUSTOMER_CARD=${bit(!!card() && !!uploadEntry() && statusTag())}`)
    cleanup()

    stubAgreementApis()
    renderWeappOrderDetail('staff')
    await waitFor(() => expect(card()).toBeTruthy(), { timeout: 20000 })
    expect(uploadEntry()).toBeNull()
  })

  it('weapp 支付页 40330：页内对话框（去签署/取消），不自动跳转', async () => {
    const taro = (await import('@tarojs/taro')).default
    const navigateSpy = vi.spyOn(taro, 'navigateTo')
    // weapp 支付页额外需要 credit-status（决定支付按钮可用态）。
    const baseFetch = installFetchMock()
    vi.stubGlobal('fetch', vi.fn(async (input, init) => {
      const url = String(input)
      if (url.includes('/credit-status')) return jsonResp({ code: 20000, data: {} })
      if (url.includes('/pay/prepay')) {
        return jsonResp({
          code: 40330,
          message: '请先签署担保协议：在订单详情下载协议，担保人签字后上传扫描件',
          data: { reason: 'agreement_not_approved', agreement_status: 'not_uploaded' },
        })
      }
      return baseFetch(input, init)
    }))

    renderWeappPayment()
    const payButton = await waitFor(() => screen.getByText(/发起支付|微信支付|确认支付/)
      .closest('div'), { timeout: 20000 })
    fireEvent.click(payButton)
    await waitFor(() => expect(screen.getByTestId('agreement-gate-dialog')).toBeTruthy())
    expect(document.body.textContent).toContain('请先签署担保协议')
    // 未自动跳转（navigateTo 未被页面自身调用）。
    expect(navigateSpy).not.toHaveBeenCalled()
    expect(screen.getByTestId('agreement-gate-cancel')).toBeTruthy()
    emit(`R6_WEAPP_40330_DIALOG=${bit(!!screen.getByTestId('agreement-gate-dialog'))}`)

    // 「去签署」是用户主动动作：跳 weapp 签署页（不得落 H5 短路径）。
    fireEvent.click(screen.getByTestId('agreement-gate-go-sign'))
    await waitFor(() => expect(navigateSpy).toHaveBeenCalled())
    expect(String(navigateSpy.mock.calls[0][0]?.url || ''))
      .toBe('/pages-weapp/agreement-sign/index?order_id=order-1')
    navigateSpy.mockRestore()
  })
})
