// #3585 R2: weapp 分支确认订单页「差额押金（减免）」担保人三槽（身份证正面/反面/担保合同）
// 均走 POST /api/upload，不命中 /api/user/id-photo（POST/DELETE），
// 正面 OCR storage_key 对应上传 URL，保存 body 三字段 URL 一一对应。
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, fireEvent, screen, waitFor, cleanup, act } from '@testing-library/react'
import { installFetchMock, customerToken } from './mock-platform'

// Platform layer switches to the weapp uploadFile when miniProgram is on
// (same approach as id-photo-flow-3160.test.jsx); request/dialog keep the
// browser implementation so fetch-based API mocks work under jsdom.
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
const bit = (v) => (v ? '1' : '0')

const jsonResp = (payload) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => payload,
  text: async () => JSON.stringify(payload),
  clone() { return this },
})

const slotOf = (value) => {
  const name = typeof value === 'string' ? value : (value && value.name) || ''
  if (/front/i.test(name)) return 'front'
  if (/back/i.test(name)) return 'back'
  if (/contract/i.test(name)) return 'contract'
  return 'unknown'
}

const reactProps = (el) => {
  if (!el) return null
  const key = Object.keys(el).find((k) => k.startsWith('__reactProps$'))
  return key ? el[key] : null
}
const taroInput = async (placeholder, value) => {
  const el = screen.getByPlaceholderText(placeholder)
  await act(async () => {
    reactProps(el).onInput({ detail: { value }, target: { value } })
  })
}

afterEach(() => {
  cleanup()
  delete window.__wxjs_environment
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})

describe('#3585 R2 weapp 担保人身份证正/反/合同上传端点与保存', () => {
  it('R2 uploads three guarantor slots to /api/upload, deletes locally, preserves OCR key, saves body', async () => {
    window.__wxjs_environment = 'miniprogram'
    window.history.replaceState({}, '', '/weapp-checkout?id=inst-1')
    vi.resetModules()

    const taro = (await import('@tarojs/taro')).default
    const dialogMod = await import('../../src/platform')
    dialogMod.__envState.miniProgram = true
    const alertSpy = vi.spyOn(dialogMod.dialog, 'alert').mockImplementation(async () => {})
    const toastSpy = vi.spyOn(dialogMod.dialog, 'toast').mockImplementation(() => {})
    const confirmSpy = vi.spyOn(dialogMod.dialog, 'confirm').mockImplementation(async () => true)

    const chooseQueue = ['/tmp/front.jpg', '/tmp/back.jpg', '/tmp/contract.jpg']
    const chooseImage = vi.spyOn(taro, 'chooseImage').mockImplementation(async () => {
      const next = chooseQueue.shift() || '/tmp/front2.jpg'
      return { tempFilePaths: [next] }
    })
    const taroRequests = []
    const taroRequest = vi.spyOn(taro, 'request').mockImplementation(async (opts = {}) => {
      taroRequests.push({ url: String(opts.url || ''), method: String(opts.method || 'GET').toUpperCase() })
      return { statusCode: 200, data: { code: 20000, data: {} } }
    })

    const uploads = []
    const idPhotoHits = []
    const slotAttempts = { front: 0, back: 0, contract: 0 }
    const ocrCalls = []
    const savePosts = []
    let uploadSeq = 0
    const uploadFile = vi.spyOn(taro, 'uploadFile').mockImplementation(async (opts = {}) => {
      const url = String(opts.url || '')
      const method = 'POST'
      if (url.includes('/user/id-photo')) {
        const side = opts.formData?.side || ''
        idPhotoHits.push({ url, method, side })
        if (slotAttempts[side] !== undefined) slotAttempts[side] += 1
        return { statusCode: 200, data: JSON.stringify({ code: 20000, data: { url: `/uploads/media/user-${side || 'id'}.jpg` } }) }
      }
      if (url.endsWith('/api/upload')) {
        const slot = slotOf(opts.filePath || '')
        uploadSeq += 1
        const returnedUrl = `/uploads/media/3585w-${slot}-${uploadSeq}.jpg`
        uploads.push({ url, method, slot, returnedUrl })
        if (slotAttempts[slot] !== undefined) slotAttempts[slot] += 1
        return { statusCode: 200, data: JSON.stringify({ code: 20000, data: { url: returnedUrl } }) }
      }
      return { statusCode: 200, data: JSON.stringify({ code: 20000, data: {} }) }
    })
    const baseFetch = installFetchMock()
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
          if (slotAttempts[slot] !== undefined) slotAttempts[slot] += 1
        }
        return jsonResp({ code: 20000, data: { url: `/uploads/media/user-${side || 'id'}.jpg` } })
      }
      if (url.endsWith('/api/upload') && method === 'POST') {
        const fileVal = init.body && typeof init.body.get === 'function' ? init.body.get('file') : ''
        const slot = slotOf(fileVal)
        uploadSeq += 1
        const returnedUrl = `/uploads/media/3585w-${slot}-${uploadSeq}.jpg`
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

    // index.weapp purgeLegacySessionKeys runs at import time; write the token after it.
    window.localStorage.setItem('token', customerToken())
    window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
    const { default: Checkout } = await import('../../src/pages-weapp/Checkout')
    render(<Checkout />)

    await waitFor(() => expect(screen.getByText('差额押金（减免）')).toBeTruthy(), { timeout: 20000 })
    fireEvent.click(screen.getByText('差额押金（减免）'))
    await waitFor(() => expect(screen.getByText('+ 新增担保人')).toBeTruthy(), { timeout: 20000 })
    fireEvent.click(screen.getByText('+ 新增担保人'))
    await waitFor(() => expect(screen.getByText('担保合同*')).toBeTruthy(), { timeout: 20000 })
    emit('R2_RENDER=1')

    // 1) front upload
    fireEvent.click(screen.getByText('正面'))
    await waitFor(() => expect(chooseImage).toHaveBeenCalledTimes(1), { timeout: 20000 })
    await waitFor(() => expect(slotAttempts.front).toBe(1), { timeout: 20000 })
    await waitFor(() => expect(ocrCalls.length).toBe(1), { timeout: 20000 })

    // 2) back upload
    fireEvent.click(screen.getByText('反面'))
    await waitFor(() => expect(chooseImage).toHaveBeenCalledTimes(2), { timeout: 20000 })
    await waitFor(() => expect(slotAttempts.back).toBe(1), { timeout: 20000 })

    // 3) contract upload
    fireEvent.click(screen.getByText('担保合同'))
    await waitFor(() => expect(chooseImage).toHaveBeenCalledTimes(3), { timeout: 20000 })
    await waitFor(() => expect(slotAttempts.contract).toBe(1), { timeout: 20000 })

    // 4) delete front preview (confirm true) -> local clear only, no DELETE /user/id-photo
    const removeButtons = screen.getAllByText('✕')
    expect(removeButtons.length).toBe(3)
    fireEvent.click(removeButtons[0])
    await waitFor(() => expect(confirmSpy).toHaveBeenCalled(), { timeout: 20000 })
    await waitFor(() => expect(screen.getByText('正面')).toBeTruthy(), { timeout: 20000 })
    const frontCleared = !!screen.queryByText('正面')

    // 5) re-upload front
    fireEvent.click(screen.getByText('正面'))
    await waitFor(() => expect(chooseImage).toHaveBeenCalledTimes(4), { timeout: 20000 })
    await waitFor(() => expect(slotAttempts.front).toBe(2), { timeout: 20000 })
    await waitFor(() => expect(ocrCalls.length).toBe(2), { timeout: 20000 })

    // 6) fill required fields and save
    await taroInput('担保人姓名', '张三')
    await taroInput('手机号', '13900000001')
    await taroInput('18位身份证号', '110101199001011234')
    fireEvent.click(screen.getByText('保存担保人'))
    await waitFor(() => expect(savePosts.length).toBeGreaterThan(0), { timeout: 20000 })

    const frontUploads = uploads.filter(u => u.slot === 'front')
    const backUploads = uploads.filter(u => u.slot === 'back')
    const contractUploads = uploads.filter(u => u.slot === 'contract')
    const frontOk = frontUploads.length === 2 && frontUploads.every(u => u.url.endsWith('/api/upload'))
    const backOk = backUploads.length === 1 && backUploads.every(u => u.url.endsWith('/api/upload'))
    const contractOk = contractUploads.length === 1 && contractUploads.every(u => u.url.endsWith('/api/upload'))

    const taroIdPhotoHits = taroRequests.filter(r => r.url.includes('/user/id-photo'))
    const idPhotoCount = idPhotoHits.length + taroIdPhotoHits.length
    const deleteHits = idPhotoHits.filter(h => h.method === 'DELETE')
      .length + taroRequests.filter(r => r.url.includes('/user/id-photo') && r.method === 'DELETE').length
    const noDeleteOk = frontCleared && deleteHits === 0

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

    emit(`R2_FRONT_UPLOAD_TO_API_UPLOAD=${bit(frontOk)}`)
    emit(`R2_BACK_UPLOAD_TO_API_UPLOAD=${bit(backOk)}`)
    emit(`R2_CONTRACT_UPLOAD_TO_API_UPLOAD=${bit(contractOk)}`)
    emit(`R2_USER_ID_PHOTO_HITS=${idPhotoCount}`)
    emit(`R2_NO_DELETE_USER_ID_PHOTO=${bit(noDeleteOk)}`)
    emit(`R2_OCR_FRONT_KEY=${bit(ocrOk)}`)
    emit(`R2_SAVE_BODY_PHOTOS=${bit(saveBodyOk)}`)

    expect(frontOk).toBe(true)
    expect(backOk).toBe(true)
    expect(contractOk).toBe(true)
    expect(idPhotoCount).toBe(0)
    expect(noDeleteOk).toBe(true)
    expect(ocrOk).toBe(true)
    expect(saveBodyOk).toBe(true)
    expect(alertSpy).not.toHaveBeenCalledWith(expect.stringContaining('请上传'))
    expect(toastSpy).toHaveBeenCalledWith(expect.stringContaining('担保人已保存'), expect.anything())
    expect(uploadFile).toHaveBeenCalled()
    expect(taroRequest).not.toHaveBeenCalled()

    emit('R2_OK=1')
  })
})
