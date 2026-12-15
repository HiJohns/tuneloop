// #3427 R7：订单详情 H5 担保协议下载入口（真实 render + fireEvent + screen）。
//
// 断言（可证伪）：
//   * 顾客 required=true 且有 template → 「下载担保协议」按钮可见（screen.getByText）；
//   * 点击 → fetch 命中鉴权端点 /orders/<id>/agreement/instance，带 Authorization: Bearer，
//     且所有请求 URL 不含 /uploads（不得公开直链）；
//   * required=false → 不渲染卡片/按钮；
//   * 后端 500 + message → 页面原样展示后端 message。
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, cleanup, waitFor, fireEvent, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { installFetchMock, customerToken } from './mock-platform'

const emit = (token) => process.stdout.write(`${token}\n`)
const bit = (v) => (v ? '1' : '0')

const setCustomerIdentity = () => {
  window.localStorage.setItem('token', customerToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const jsonResp = (payload, status = 200) => ({
  ok: status < 400,
  status,
  headers: { get: () => 'application/json' },
  json: async () => payload,
  text: async () => JSON.stringify(payload),
  blob: async () => new Blob([JSON.stringify(payload)], { type: 'application/json' }),
  clone() { return this },
})

const pdfResp = () => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/pdf' },
  blob: async () => new Blob(['%PDF-1.4 instance'], { type: 'application/pdf' }),
  json: async () => ({}),
  text: async () => '%PDF-1.4 instance',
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
    template: { id: 'tpl-1', version: 1, title: '担保协议 v1', file_sha256: 'abc' },
    agreement: { status: 'not_uploaded', upload_count: 0 },
    ...overrides,
  },
})

const stubApis = ({ state = agreementPayload(), instanceResp = null } = {}) => {
  const baseFetch = installFetchMock()
  const calls = []
  const fetchMock = vi.fn(async (input, init) => {
    const url = String(input)
    if (url.includes('/agreement/instance')) {
      calls.push({ url, headers: (init && init.headers) || {} })
      return instanceResp || pdfResp()
    }
    if (url.includes('/agreement')) return jsonResp(state)
    return baseFetch(input, init)
  })
  vi.stubGlobal('fetch', fetchMock)
  return { fetchMock, calls }
}

const renderOrderDetail = async () => {
  setCustomerIdentity()
  window.history.replaceState({}, '', '/order?id=order-1')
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

afterEach(() => {
  cleanup()
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
})

describe('#3427 R7 订单详情 H5 下载入口', () => {
  it('下载按钮可见；点击命中鉴权端点（Bearer token，无 /uploads）', async () => {
    // jsdom 没有 createObjectURL / 锚点下载：stub 可观测实现。
    URL.createObjectURL = vi.fn(() => 'blob:mock-agreement')
    URL.revokeObjectURL = vi.fn()
    const clickSpy = vi.spyOn(HTMLAnchorElement.prototype, 'click').mockImplementation(() => {})

    const { calls, fetchMock } = stubApis()
    await renderOrderDetail()

    const button = await waitFor(() => screen.getByText('下载担保协议'), { timeout: 20000 })
    emit('R7_RENDER=1')
    emit(`R7_BUTTON_VISIBLE=${bit(!!button)}`)
    expect(button).toBeTruthy()

    fireEvent.click(screen.getByTestId('agreement-download-entry'))
    await waitFor(() => expect(calls.length).toBeGreaterThan(0), { timeout: 20000 })

    const first = calls[0]
    const auth = first.headers?.Authorization || first.headers?.authorization || ''
    emit(`R7_FETCH_AUTH=${bit(String(auth).startsWith('Bearer '))}`)
    expect(String(auth)).toMatch(/^Bearer /)
    expect(first.url).toContain('/orders/order-1/agreement/instance')
    const allUrls = fetchMock.mock.calls.map((c) => String(c[0]))
    emit(`R7_NO_PUBLIC_PATH=${bit(allUrls.every((u) => !u.includes('/uploads')))}`)
    expect(allUrls.every((u) => !u.includes('/uploads'))).toBe(true)
    expect(clickSpy).toHaveBeenCalled()
    emit('R7_OK=1')
  })

  it('required=false 时不渲染卡片/按钮', async () => {
    stubApis({ state: agreementPayload({ required: false, template: undefined, status: 'not_required', message: '该订单无需签署担保协议' }) })
    await renderOrderDetail()
    await waitFor(() => expect(screen.queryByText('担保协议')).toBeNull(), { timeout: 20000 })
    const hidden = screen.queryByText('下载担保协议') === null
    emit(`R7_HIDDEN_WHEN_NOT_REQUIRED=${bit(hidden)}`)
    expect(hidden).toBe(true)
  })

  it('后端 500 + message → 原样展示后端 message', async () => {
    URL.createObjectURL = vi.fn(() => 'blob:mock-agreement')
    const backendMessage = '协议生成失败，请稍后重试'
    stubApis({ instanceResp: jsonResp({ code: 50000, message: backendMessage }, 500) })
    await renderOrderDetail()
    await waitFor(() => screen.getByText('下载担保协议'), { timeout: 20000 })
    fireEvent.click(screen.getByTestId('agreement-download-entry'))
    const errorEl = await waitFor(() => screen.getByTestId('agreement-download-error'), { timeout: 20000 })
    const fromBackend = (errorEl.textContent || '').includes(backendMessage)
    emit(`R7_ERROR_FROM_BACKEND=${bit(fromBackend)}`)
    expect(fromBackend).toBe(true)
  })
})
