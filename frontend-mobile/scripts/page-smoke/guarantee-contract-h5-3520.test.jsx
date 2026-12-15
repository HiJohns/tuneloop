// #3520 R1: H5 确认订单页「差额押金」担保人表单改为「担保合同*」并提供模板下载；
// 合同照片走 POST /api/upload（不污染用户第二证件），未上传时提示「请上传担保合同」。
import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest'
import { render, fireEvent, screen, waitFor, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { installFetchMock, customerToken } from './mock-platform'
import { dialog } from '../../src/platform'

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

const makeFile = (name) => new File(['fake-image'], name, { type: 'image/jpeg' })

describe('#3520 R1 H5 担保合同文案/模板下载/上传与保存', () => {
  let alertSpy
  let openSpy
  let uploadCalls
  let savePosts

  beforeEach(() => {
    window.localStorage.setItem('token', customerToken())
    const baseFetch = installFetchMock()
    uploadCalls = []
    savePosts = []
    alertSpy = vi.spyOn(dialog, 'alert').mockImplementation(async () => {})
    openSpy = vi.spyOn(window, 'open').mockImplementation(() => null)
    vi.stubGlobal('fetch', vi.fn(async (input, init = {}) => {
      const url = String(input)
      const method = String(init.method || 'GET').toUpperCase()
      if (url.includes('/user/deposit-waiver/eligibility')) {
        return jsonResp({ code: 20000, data: { eligible: true, reasons: [], id_photo_other_verified: true } })
      }
      if (url.includes('/user/idcard-ocr')) {
        return jsonResp({ code: 20000, data: { available: false } })
      }
      if (url.includes('/user/id-photo') && method === 'POST') {
        uploadCalls.push({ url, method, body: init.body })
        const side = init.body && typeof init.body.get === 'function' ? init.body.get('side') : ''
        return jsonResp({ code: 20000, data: { url: `/uploads/media/${side || 'id'}.jpg` } })
      }
      if (url.includes('/upload') && method === 'POST') {
        uploadCalls.push({ url, method, body: init.body })
        return jsonResp({ code: 20000, data: { url: '/uploads/media/contract.jpg' } })
      }
      if (url.includes('/user/guarantors') && method === 'POST') {
        const body = JSON.parse(init.body || '{}')
        savePosts.push(body)
        return jsonResp({ code: 20000, data: { id: 'g-new', name: body.name, phone: body.phone } })
      }
      return baseFetch(input, init)
    }))
  })

  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
    vi.unstubAllGlobals()
  })

  it('R1 renders 担保合同, downloads template, validates contract upload, saves body', async () => {
    const { default: Checkout } = await import('../../src/pages/Checkout')
    const { container } = render(
      <MemoryRouter initialEntries={['/checkout?id=inst-1']}>
        <Routes>
          <Route path="/checkout" element={<Checkout />} />
        </Routes>
      </MemoryRouter>,
    )

    await waitFor(() => expect(screen.getByText('差额押金')).toBeTruthy(), { timeout: 20000 })
    fireEvent.click(screen.getByText('差额押金'))
    await waitFor(() => expect(screen.getByText('担保人信息')).toBeTruthy(), { timeout: 20000 })
    fireEvent.click(screen.getByText('+ 新增担保人'))
    const contractLabel = await waitFor(() => screen.getByText('担保合同*'), { timeout: 20000 })
    const bodyText = document.body.textContent || ''

    const labelContract = !!contractLabel
    const oldLabelAbsent = !bodyText.includes('其他证件')
    emit(`R1_LABEL_CONTRACT=${bit(labelContract)}`)
    emit(`R1_OLD_LABEL_ABSENT=${bit(oldLabelAbsent)}`)
    expect(labelContract).toBe(true)
    expect(oldLabelAbsent).toBe(true)

    const templateLink = screen.getByText('下载担保合同模板')
    const templateLinkVisible = !!templateLink
    fireEvent.click(templateLink)
    const openArgs = openSpy.mock.calls[0] || []
    const templateUrlOk = typeof openArgs[0] === 'string'
      && openArgs[0].endsWith('/deposit-waiver-guarantee-contract-template.pdf')
      && openArgs[1] === '_blank'
    emit(`R1_TEMPLATE_LINK=${bit(templateLinkVisible)}`)
    emit(`R1_TEMPLATE_URL=${bit(templateUrlOk)}`)
    expect(templateLinkVisible).toBe(true)
    expect(templateUrlOk).toBe(true)

    fireEvent.change(screen.getByPlaceholderText('姓名'), { target: { value: '张三' } })
    fireEvent.change(screen.getByPlaceholderText('联系电话'), { target: { value: '13900000001' } })
    fireEvent.change(screen.getByPlaceholderText('18位身份证号'), { target: { value: '110101199001011234' } })

    const fileInputs = container.querySelectorAll('input[type="file"]')
    expect(fileInputs.length).toBe(3)
    fireEvent.change(fileInputs[0], { target: { files: [makeFile('front.jpg')] } })
    await waitFor(() => expect(screen.getByAltText('身份证正面')).toBeTruthy(), { timeout: 20000 })
    fireEvent.change(fileInputs[1], { target: { files: [makeFile('back.jpg')] } })
    await waitFor(() => expect(screen.getByAltText('身份证反面')).toBeTruthy(), { timeout: 20000 })

    alertSpy.mockClear()
    fireEvent.click(screen.getByText('保存'))
    await waitFor(() => expect(alertSpy).toHaveBeenCalled(), { timeout: 20000 })
    const requiredMsg = String(alertSpy.mock.calls.at(-1)[0] || '')
    const contractRequiredAlert = requiredMsg === '请上传担保合同'
    emit(`R1_CONTRACT_REQUIRED_ALERT=${bit(contractRequiredAlert)}`)
    expect(contractRequiredAlert).toBe(true)
    expect(requiredMsg).not.toContain('请上传其他证件照（学生证/工作证）')

    fireEvent.change(fileInputs[2], { target: { files: [makeFile('contract.jpg')] } })
    await waitFor(() => expect(screen.getByAltText('身份证担保合同')).toBeTruthy(), { timeout: 20000 })
    const uploadHits = uploadCalls.filter(c => c.url.endsWith('/api/upload') && c.method === 'POST')
    const oldOtherHits = uploadCalls.filter(c => {
      if (!c.url.includes('/user/id-photo')) return false
      const side = c.body && typeof c.body.get === 'function' ? c.body.get('side') : ''
      return side === 'other'
    })
    const contractUploadEndpoint = uploadHits.length > 0 && oldOtherHits.length === 0
    emit(`R1_CONTRACT_UPLOAD_ENDPOINT=${bit(contractUploadEndpoint)}`)
    expect(contractUploadEndpoint).toBe(true)

    alertSpy.mockClear()
    fireEvent.click(screen.getByText('保存'))
    await waitFor(() => expect(savePosts.length).toBeGreaterThan(0), { timeout: 20000 })
    const saveBodyContract = savePosts[0]?.other_cert_photo === '/uploads/media/contract.jpg'
    emit(`R1_SAVE_BODY_CONTRACT=${bit(saveBodyContract)}`)
    expect(saveBodyContract).toBe(true)

    emit('R1_RENDER=1')
    emit('R1_OK=1')
  })
})
