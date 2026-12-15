// #3520 R2: weapp 分支确认订单页担保合同文案、模板下载成功/降级、上传路径。
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, fireEvent, screen, waitFor, cleanup } from '@testing-library/react'
import { installFetchMock, customerToken } from './mock-platform'

const emit = (token) => process.stdout.write(`${token}\n`)
const bit = (v) => (v ? '1' : '0')

const jsonResp = (payload) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => payload,
  text: async () => JSON.stringify(payload),
  clone() { return this },
})

afterEach(() => {
  cleanup()
  delete window.__wxjs_environment
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})

describe('#3520 R2 weapp 担保合同文案/模板下载/上传', () => {
  it('R2 renders 担保合同, downloads template success/fallback, uploads contract to /api/upload', async () => {
    window.__wxjs_environment = 'miniprogram'
    window.localStorage.setItem('token', customerToken())
    window.history.replaceState({}, '', '/weapp-checkout?id=inst-1')
    vi.resetModules()

    const taro = (await import('@tarojs/taro')).default
    const dialogMod = await import('../../src/platform')
    const alertSpy = vi.spyOn(dialogMod.dialog, 'alert').mockImplementation(async () => {})
    const toastSpy = vi.spyOn(dialogMod.dialog, 'toast').mockImplementation(() => {})

    const chooseImage = vi.spyOn(taro, 'chooseImage').mockResolvedValue({
      tempFilePaths: ['/tmp/contract.jpg'],
    })
    const downloadFile = vi.spyOn(taro, 'downloadFile').mockResolvedValue({
      statusCode: 200,
      tempFilePath: '/tmp/template.pdf',
    })
    const openDocument = vi.fn(async () => ({}))
    taro.openDocument = openDocument
    const clipboard = vi.fn((opts) => { if (opts && typeof opts.success === 'function') opts.success() })
    taro.setClipboardData = clipboard

    const uploads = []
    const baseFetch = installFetchMock()
    vi.stubGlobal('fetch', vi.fn(async (input, init = {}) => {
      const url = String(input)
      const method = String(init.method || 'GET').toUpperCase()
      if (url.includes('/user/deposit-waiver/eligibility')) {
        return jsonResp({ code: 20000, data: { eligible: true, reasons: [], id_photo_other_verified: true } })
      }
      if (url.includes('/user/id-photo') && method === 'POST') {
        uploads.push({ url, method })
        return jsonResp({ code: 20000, data: { url: '/uploads/media/id.jpg' } })
      }
      if (url.includes('/upload') && method === 'POST') {
        uploads.push({ url, method })
        return jsonResp({ code: 20000, data: { url: '/uploads/media/contract.jpg' } })
      }
      return baseFetch(input, init)
    }))

    const { default: Checkout } = await import('../../src/pages-weapp/Checkout')
    render(<Checkout />)

    await waitFor(() => expect(screen.getByText('差额押金（减免）')).toBeTruthy(), { timeout: 20000 })
    fireEvent.click(screen.getByText('差额押金（减免）'))
    await waitFor(() => expect(screen.getByText('下载担保合同模板')).toBeTruthy(), { timeout: 20000 })
    fireEvent.click(screen.getByText('+ 新增担保人'))
    const contractLabel = await waitFor(() => screen.getByText('担保合同*'), { timeout: 20000 })
    const bodyText = document.body.textContent || ''
    const labelContract = !!contractLabel
    const oldLabelAbsent = !bodyText.includes('其他证件')
    emit(`R2_LABEL_CONTRACT=${bit(labelContract)}`)
    emit(`R2_OLD_LABEL_ABSENT=${bit(oldLabelAbsent)}`)
    expect(labelContract).toBe(true)
    expect(oldLabelAbsent).toBe(true)

    const templateLink = screen.getByText('下载担保合同模板')
    const templateLinkVisible = !!templateLink
    fireEvent.click(templateLink)
    await waitFor(() => expect(downloadFile).toHaveBeenCalled(), { timeout: 20000 })
    const dlArgs = downloadFile.mock.calls[0][0] || {}
    const templateUrlOk = typeof dlArgs.url === 'string'
      && dlArgs.url.endsWith('/deposit-waiver-guarantee-contract-template.pdf')
    await waitFor(() => expect(openDocument).toHaveBeenCalled(), { timeout: 20000 })
    const openArgs = openDocument.mock.calls[0][0] || {}
    const openDocumentOk = openArgs.fileType === 'pdf' && !!openArgs.filePath
    emit(`R2_TEMPLATE_LINK=${bit(templateLinkVisible)}`)
    emit(`R2_TEMPLATE_URL=${bit(templateUrlOk)}`)
    emit(`R2_DOWNLOAD_FILE=${bit(downloadFile.mock.calls.length > 0 && templateUrlOk)}`)
    emit(`R2_OPEN_DOCUMENT=${bit(openDocumentOk)}`)
    expect(templateLinkVisible).toBe(true)
    expect(templateUrlOk).toBe(true)
    expect(openDocumentOk).toBe(true)

    downloadFile.mockRejectedValue(new Error('domain not allowed'))
    fireEvent.click(templateLink)
    await waitFor(() => expect(clipboard).toHaveBeenCalled(), { timeout: 20000 })
    const clipArgs = clipboard.mock.calls[0][0] || {}
    const clipboardOk = typeof clipArgs.data === 'string'
      && clipArgs.data.endsWith('/deposit-waiver-guarantee-contract-template.pdf')
      && toastSpy.mock.calls.length > 0
    emit(`R2_FAIL_FALLBACK_CLIPBOARD=${bit(clipboardOk)}`)
    expect(clipboardOk).toBe(true)

    fireEvent.click(screen.getByText('担保合同'))
    await waitFor(() => expect(chooseImage).toHaveBeenCalled(), { timeout: 20000 })
    await waitFor(() => expect(uploads.length).toBeGreaterThan(0), { timeout: 20000 })
    const contractUploadOk = uploads.some(u => u.url.endsWith('/api/upload') && u.method === 'POST')
      && !uploads.some(u => u.url.includes('/user/id-photo'))
    emit(`R2_CONTRACT_UPLOAD_ENDPOINT=${bit(contractUploadOk)}`)
    expect(contractUploadOk).toBe(true)
    expect(alertSpy).not.toHaveBeenCalledWith(expect.stringContaining('请上传其他证件照'))

    emit('R2_RENDER=1')
    emit('R2_OK=1')
  })
})
