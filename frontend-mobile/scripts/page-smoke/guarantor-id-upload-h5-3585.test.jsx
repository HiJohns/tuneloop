// #3585 R1: H5 确认订单页「差额押金」担保人三槽（身份证正面/反面/担保合同）
// 均走 POST /api/upload，不命中 /api/user/id-photo（POST/DELETE），
// 正面 OCR storage_key 对应上传 URL，保存 body 三字段 URL 一一对应。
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

const slotOf = (value) => {
  const name = typeof value === 'string' ? value : (value && value.name) || ''
  if (/front/i.test(name)) return 'front'
  if (/back/i.test(name)) return 'back'
  if (/contract/i.test(name)) return 'contract'
  return 'unknown'
}

describe('#3585 R1 H5 担保人身份证正/反/合同上传端点与保存', () => {
  let alertSpy
  let confirmSpy
  let uploads
  let idPhotoHits
  let slotAttempts
  let ocrCalls
  let savePosts

  beforeEach(() => {
    window.localStorage.setItem('token', customerToken())
    const baseFetch = installFetchMock()
    uploads = []
    idPhotoHits = []
    slotAttempts = { front: 0, back: 0, contract: 0 }
    ocrCalls = []
    savePosts = []
    alertSpy = vi.spyOn(dialog, 'alert').mockImplementation(async () => {})
    confirmSpy = vi.spyOn(dialog, 'confirm').mockImplementation(async () => true)
    let uploadSeq = 0
    vi.stubGlobal('fetch', vi.fn(async (input, init = {}) => {
      const url = String(input)
      const method = String(init.method || 'GET').toUpperCase()
      if (url.includes('/user/deposit-waiver/eligibility')) {
        return jsonResp({ code: 20000, data: { eligible: true, reasons: [], id_photo_other_verified: true } })
      }
      if (url.includes('/user/idcard-ocr') && method === 'POST') {
        const body = JSON.parse(init.body || '{}')
        ocrCalls.push(body)
        return jsonResp({ code: 20000, data: { available: false } })
      }
      if (url.includes('/user/id-photo') && (method === 'POST' || method === 'DELETE')) {
        const side = init.body && typeof init.body.get === 'function' ? init.body.get('side') : ''
        idPhotoHits.push({ url, method, side })
        if (method === 'POST') {
          const slot = side === 'front' ? 'front' : side === 'back' ? 'back' : 'contract'
          slotAttempts[slot] += 1
        }
        return jsonResp({ code: 20000, data: { url: `/uploads/media/user-${side || 'id'}.jpg` } })
      }
      if (url.endsWith('/api/upload') && method === 'POST') {
        const fileVal = init.body && typeof init.body.get === 'function' ? init.body.get('file') : ''
        const slot = slotOf(fileVal)
        uploadSeq += 1
        const returnedUrl = `/uploads/media/3585-${slot}-${uploadSeq}.jpg`
        uploads.push({ url, method, slot, returnedUrl })
        if (slotAttempts[slot] !== undefined) slotAttempts[slot] += 1
        return jsonResp({ code: 20000, data: { url: returnedUrl } })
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

  it('R1 uploads three guarantor slots to /api/upload, deletes locally, preserves OCR key, saves body', async () => {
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
    await waitFor(() => expect(screen.getByText('担保合同*')).toBeTruthy(), { timeout: 20000 })
    emit('R1_RENDER=1')

    const fileInputs = container.querySelectorAll('input[type="file"]')
    expect(fileInputs.length).toBe(3)

    // 1) front upload
    fireEvent.change(fileInputs[0], { target: { files: [makeFile('front.jpg')] } })
    await waitFor(() => expect(screen.getByAltText('身份证正面')).toBeTruthy(), { timeout: 20000 })
    await waitFor(() => expect(slotAttempts.front).toBe(1), { timeout: 20000 })
    await waitFor(() => expect(ocrCalls.length).toBe(1), { timeout: 20000 })

    // 2) delete front preview (confirm true) -> local clear only, no DELETE /user/id-photo
    fireEvent.click(screen.getAllByText('✕')[0])
    await waitFor(() => expect(confirmSpy).toHaveBeenCalled(), { timeout: 20000 })
    await waitFor(() => expect(screen.queryByAltText('身份证正面')).toBeNull(), { timeout: 20000 })
    const frontCleared = screen.queryByAltText('身份证正面') === null

    // 3) re-upload front, then back, then contract
    const freshInputs = container.querySelectorAll('input[type="file"]')
    fireEvent.change(freshInputs[0], { target: { files: [makeFile('front2.jpg')] } })
    await waitFor(() => expect(screen.getByAltText('身份证正面')).toBeTruthy(), { timeout: 20000 })
    await waitFor(() => expect(slotAttempts.front).toBe(2), { timeout: 20000 })
    await waitFor(() => expect(ocrCalls.length).toBe(2), { timeout: 20000 })

    fireEvent.change(freshInputs[1], { target: { files: [makeFile('back.jpg')] } })
    await waitFor(() => expect(screen.getByAltText('身份证反面')).toBeTruthy(), { timeout: 20000 })
    await waitFor(() => expect(slotAttempts.back).toBe(1), { timeout: 20000 })

    fireEvent.change(freshInputs[2], { target: { files: [makeFile('contract.jpg')] } })
    await waitFor(() => expect(screen.getByAltText('身份证担保合同')).toBeTruthy(), { timeout: 20000 })
    await waitFor(() => expect(slotAttempts.contract).toBe(1), { timeout: 20000 })

    // 4) fill required fields and save
    fireEvent.change(screen.getByPlaceholderText('姓名'), { target: { value: '张三' } })
    fireEvent.change(screen.getByPlaceholderText('联系电话'), { target: { value: '13900000001' } })
    fireEvent.change(screen.getByPlaceholderText('18位身份证号'), { target: { value: '110101199001011234' } })
    fireEvent.click(screen.getByText('保存'))
    await waitFor(() => expect(savePosts.length).toBeGreaterThan(0), { timeout: 20000 })

    const frontUploads = uploads.filter(u => u.slot === 'front')
    const backUploads = uploads.filter(u => u.slot === 'back')
    const contractUploads = uploads.filter(u => u.slot === 'contract')
    const frontOk = frontUploads.length === 2 && frontUploads.every(u => u.url.endsWith('/api/upload'))
    const backOk = backUploads.length === 1 && backUploads.every(u => u.url.endsWith('/api/upload'))
    const contractOk = contractUploads.length === 1 && contractUploads.every(u => u.url.endsWith('/api/upload'))
    const idPhotoCount = idPhotoHits.length
    const deleteHits = idPhotoHits.filter(h => h.method === 'DELETE')
    const noDeleteOk = frontCleared && deleteHits.length === 0

    const lastFrontUrl = frontUploads.at(-1)?.returnedUrl || ''
    const expectedOcrKey = lastFrontUrl.replace(/^\/uploads\/media\//, '')
    const ocrOk = ocrCalls.length === 2 && ocrCalls.at(-1)?.storage_key === expectedOcrKey

    const lastBackUrl = backUploads.at(-1)?.returnedUrl || ''
    const lastContractUrl = contractUploads.at(-1)?.returnedUrl || ''
    const saved = savePosts[0] || {}
    const saveBodyOk = saved.id_photo_front === lastFrontUrl
      && saved.id_photo_back === lastBackUrl
      && saved.other_cert_photo === lastContractUrl
      && !!lastFrontUrl && !!lastBackUrl && !!lastContractUrl

    emit(`R1_FRONT_UPLOAD_TO_API_UPLOAD=${bit(frontOk)}`)
    emit(`R1_BACK_UPLOAD_TO_API_UPLOAD=${bit(backOk)}`)
    emit(`R1_CONTRACT_UPLOAD_TO_API_UPLOAD=${bit(contractOk)}`)
    emit(`R1_USER_ID_PHOTO_HITS=${idPhotoCount}`)
    emit(`R1_NO_DELETE_USER_ID_PHOTO=${bit(noDeleteOk)}`)
    emit(`R1_OCR_FRONT_KEY=${bit(ocrOk)}`)
    emit(`R1_SAVE_BODY_PHOTOS=${bit(saveBodyOk)}`)

    expect(frontOk).toBe(true)
    expect(backOk).toBe(true)
    expect(contractOk).toBe(true)
    expect(idPhotoCount).toBe(0)
    expect(noDeleteOk).toBe(true)
    expect(ocrOk).toBe(true)
    expect(saveBodyOk).toBe(true)
    expect(alertSpy).not.toHaveBeenCalledWith(expect.stringContaining('请上传'))

    emit('R1_OK=1')
  })
})
