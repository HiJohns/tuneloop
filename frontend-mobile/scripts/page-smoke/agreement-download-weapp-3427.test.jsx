// #3427 R8：weapp 订单详情下载路径（真实 render + fireEvent + Taro spies）。
//
// 被测目标是 weapp 独立副本 pages-weapp/order-detail/OrderDetail.jsx；platform
// 固定指向 index.weapp.js（weapp 构建真实解析目标），验证：
//   * 点击「下载担保协议」→ Taro.downloadFile({url, header}) 且 header.Authorization 存在；
//   * url = apiBaseUrl + /orders/<id>/agreement/instance，不含 /uploads；
//   * 随后 Taro.openDocument({filePath, fileType:'pdf'})。
// 注：downloadFile 合法域名属人工配置（D12 ④），本行不证明真机白名单放行。
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, screen, fireEvent, waitFor, cleanup } from '@testing-library/react'
import { MemoryRouter } from 'react-router-dom'
import { customerToken } from './mock-platform'
import { fixtures } from './fixtures'

vi.mock('../../src/platform', async () => {
  const mod = await import('../../src/platform/index.weapp.js')
  return mod
})

const emit = (token) => process.stdout.write(`${token}\n`)
const bit = (v) => (v ? '1' : '0')

const agreementPayload = {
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
  },
}

afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
})

describe('#3427 R8 weapp 下载路径', () => {
  it('点击下载 → downloadFile 带 Authorization → openDocument(pdf)', async () => {
    window.localStorage.setItem('token', customerToken())
    window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
    window.history.replaceState({}, '', '/weapp-order-detail?id=order-1')

    const taro = (await import('@tarojs/taro')).default
    const downloadFile = vi.spyOn(taro, 'downloadFile').mockResolvedValue({
      statusCode: 200,
      tempFilePath: 'wxfile://tmp-agreement.pdf',
    })
    taro.openDocument = vi.fn(async () => ({}))
    const openDocument = taro.openDocument

    // index.weapp 的 request 走 Taro.request（不是 fetch）：为订单详情/日志/协议提供响应。
    taro.request = vi.fn((opts = {}) => {
      const url = String(opts.url || '')
      let payload = { code: 20000, data: { list: [] } }
      if (url.includes('/agreement/instance')) {
        payload = { code: 50000, message: '不应该走 Taro.request 下载' }
      } else if (url.includes('/agreement')) {
        payload = agreementPayload
      } else if (url.includes('/orders/') && url.includes('/logs')) {
        payload = { code: 20000, data: { logs: [], total: 0 } }
      } else if (url.includes('/orders/')) {
        payload = { code: 20000, data: fixtures.order }
      } else if (url.includes('/public/instruments/')) {
        payload = { code: 20000, data: fixtures.instrument }
      }
      if (typeof opts.success === 'function') {
        opts.success({ statusCode: 200, data: payload, header: { 'content-type': 'application/json' } })
      }
      return Promise.resolve({ statusCode: 200, data: payload })
    })

    const { env } = await import('../../src/platform')
    // index.weapp 模块加载时会 purge legacy session keys；在渲染前重新写入 token。
    window.localStorage.setItem('token', customerToken())
    window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
    const { default: WeappOrderDetail } = await import('../../src/pages-weapp/order-detail/OrderDetail')
    render(
      <MemoryRouter initialEntries={['/weapp-order-detail?id=order-1']}>
        <WeappOrderDetail />
      </MemoryRouter>,
    )

    const button = await waitFor(() => screen.getByText('下载担保协议'), { timeout: 20000 })
    emit('R8_RENDER=1')
    expect(button).toBeTruthy()

    fireEvent.click(screen.getByTestId('agreement-download-entry'))
    await waitFor(() => expect(downloadFile).toHaveBeenCalled(), { timeout: 20000 })

    const args = downloadFile.mock.calls[0][0] || {}
    const auth = args.header?.Authorization || args.header?.authorization || ''
    emit(`R8_DOWNLOAD_HEADER=${bit(String(auth).startsWith('Bearer '))}`)
    expect(String(auth)).toMatch(/^Bearer /)
    emit(`R8_NO_PUBLIC_PATH=${bit(!String(args.url).includes('/uploads'))}`)
    expect(String(args.url)).not.toContain('/uploads')
    expect(String(args.url)).toBe(`${env.apiBaseUrl}/orders/order-1/agreement/instance`)

    await waitFor(() => expect(openDocument).toHaveBeenCalled(), { timeout: 20000 })
    const openArgs = openDocument.mock.calls[0][0] || {}
    emit(`R8_OPEN_DOCUMENT=${bit(!!openArgs.filePath)}`)
    emit(`R8_PDF_FILETYPE=${bit(openArgs.fileType === 'pdf')}`)
    expect(openArgs.fileType).toBe('pdf')
    emit('R8_OK=1')
  })

  it('失败路径保留平台 errMsg 可诊断信息（不吞成固定文案）', async () => {
    window.localStorage.setItem('token', customerToken())
    window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
    window.history.replaceState({}, '', '/weapp-order-detail?id=order-1')

    const taro = (await import('@tarojs/taro')).default
    const errMsg = 'downloadFile:fail url not in domain list'
    vi.spyOn(taro, 'downloadFile').mockRejectedValue({ errMsg })
    taro.openDocument = vi.fn(async () => ({}))
    taro.request = vi.fn((opts = {}) => {
      const url = String(opts.url || '')
      let payload = { code: 20000, data: { list: [] } }
      if (url.includes('/agreement')) {
        payload = agreementPayload
      } else if (url.includes('/orders/') && url.includes('/logs')) {
        payload = { code: 20000, data: { logs: [], total: 0 } }
      } else if (url.includes('/orders/')) {
        payload = { code: 20000, data: fixtures.order }
      } else if (url.includes('/public/instruments/')) {
        payload = { code: 20000, data: fixtures.instrument }
      }
      if (typeof opts.success === 'function') {
        opts.success({ statusCode: 200, data: payload, header: { 'content-type': 'application/json' } })
      }
      return Promise.resolve({ statusCode: 200, data: payload })
    })

    const { default: WeappOrderDetail } = await import('../../src/pages-weapp/order-detail/OrderDetail')
    render(
      <MemoryRouter initialEntries={['/weapp-order-detail?id=order-1']}>
        <WeappOrderDetail />
      </MemoryRouter>,
    )

    const button = await waitFor(() => screen.getByText('下载担保协议'), { timeout: 20000 })
    expect(button).toBeTruthy()
    fireEvent.click(screen.getByTestId('agreement-download-entry'))
    const errorEl = await waitFor(() => screen.getByTestId('agreement-download-error'), { timeout: 20000 })
    const text = errorEl.textContent || ''
    const diagnostic = text.includes(errMsg)
    emit(`R8_ERROR_DIAGNOSTIC=${bit(diagnostic)}`)
    expect(diagnostic).toBe(true)
  })
})
