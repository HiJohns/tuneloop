/* global describe, it, expect, beforeEach, afterEach, vi */
// #3723：H5 创建维修服务单页照片/视频「＋」与详情页评价区「＋」必须能触发文件选择。
// 形态：真实 src/platform + taro-shim.js，vitest jsdom render( + fireEvent + waitFor。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, fireEvent, waitFor, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import RepairServiceCreate from '../../src/pages/RepairServiceCreate'
import RepairServiceDetail from '../../src/pages/RepairServiceDetail'
import { dialog } from '../../src/platform'
import { customerToken } from './mock-platform'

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
const ok = (data) => jsonResp({ code: 20000, data, message: 'success' })

const originalCreateObjectURL = URL.createObjectURL
beforeEach(() => {
  URL.createObjectURL = vi.fn(() => 'blob:3723')
})
afterEach(() => {
  cleanup()
  URL.createObjectURL = originalCreateObjectURL
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
})

const setToken = (token) => {
  window.localStorage.setItem('token', token)
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const makeFile = (name, type, content = 'x') => new File([content], name, { type })

describe('#3723 H5 create file picker', () => {
  it('点击照片/视频 ＋ 触发 input.click，多选/删除/视频预览/提交载荷', async () => {
    setToken(customerToken())
    const calls = []
    let uploadCount = 0
    const fetchMock = vi.fn(async (input, init) => {
      const url = String(input)
      const method = String(init?.method || 'GET').toUpperCase()
      let body = init?.body
      if (typeof body === 'string') {
        try { body = JSON.parse(body) } catch { /* keep raw */ }
      }
      calls.push({ url, method, body })
      if (method === 'GET' && url.includes('/common/repair-technicians/tech-3723')) {
        return ok({ technician_id: 'tech-3723', name: '张师傅' })
      }
      if (method === 'GET' && url.includes('/user/addresses')) {
        return ok({ list: [{
          id: 'addr-3723', recipient_name: '张三', phone: '13800000000',
          province: '北京市', city: '东城区', district: '', detail: '某路1号',
          postal_code: '', is_default: true,
        }] })
      }
      if (method === 'POST' && url.includes('/upload')) {
        uploadCount += 1
        return ok({ file_key: uploadCount === 1 ? 'photo_key_1' : 'video_key_1' })
      }
      if (method === 'POST' && url.includes('/user/repair-services')) {
        return ok({ id: 'rs-3723', repair_code: 'RS3723' })
      }
      return ok({ list: [] })
    })
    vi.stubGlobal('fetch', fetchMock)

    window.history.replaceState({}, '', '/repair-service-create?technician_id=tech-3723')
    render(
      <MemoryRouter initialEntries={['/repair-service-create?technician_id=tech-3723']}>
        <Routes>
          <Route path="/repair-service-create" element={<RepairServiceCreate />} />
          <Route path="/repair-service-complete" element={<div>完成</div>} />
          <Route path="/profile" element={<div>我的</div>} />
        </Routes>
      </MemoryRouter>
    )

    await screen.findByText(/照片（0\/6）/, {}, { timeout: 5000 })
    const photoInput = document.querySelector('input[type="file"][accept="image/*"]')
    expect(photoInput).toBeTruthy()
    const photoClickSpy = vi.spyOn(photoInput, 'click').mockImplementation(() => {})

    fireEvent.click(screen.getByText('＋'))
    const plusOpens = photoClickSpy.mock.calls.length === 1
    emit(`H5_CREATE_PHOTO_PLUS_OPENS_INPUT=${bit(plusOpens)}`)
    expect(photoClickSpy).toHaveBeenCalledTimes(1)

    const f1 = makeFile('p1.jpg', 'image/jpeg')
    const f2 = makeFile('p2.jpg', 'image/jpeg')
    fireEvent.change(photoInput, { target: { files: [f1, f2] } })
    await screen.findByText(/照片（2\/6）/, {}, { timeout: 5000 })
    const multiSelect = !!screen.queryByText(/照片（2\/6）/)
    emit(`H5_CREATE_PHOTO_MULTI_SELECT=${bit(multiSelect)}`)
    expect(multiSelect).toBe(true)

    fireEvent.click(screen.getAllByText('✕')[0])
    await screen.findByText(/照片（1\/6）/, {}, { timeout: 5000 })
    const removed = !!screen.queryByText(/照片（1\/6）/)
    emit(`H5_CREATE_PHOTO_REMOVE=${bit(removed)}`)
    expect(removed).toBe(true)

    const videoInput = document.querySelector('input[type="file"][accept="video/*"]')
    expect(videoInput).toBeTruthy()
    const videoClickSpy = vi.spyOn(videoInput, 'click').mockImplementation(() => {})
    fireEvent.click(screen.getByText('＋ 选择试奏视频'))
    const videoPlusOpens = videoClickSpy.mock.calls.length === 1
    emit(`H5_CREATE_VIDEO_PLUS_OPENS_INPUT=${bit(videoPlusOpens)}`)
    expect(videoClickSpy).toHaveBeenCalledTimes(1)

    const clip = makeFile('clip.mp4', 'video/mp4')
    fireEvent.change(videoInput, { target: { files: [clip] } })
    await waitFor(() => { expect(document.querySelector('video')).toBeTruthy() }, { timeout: 5000 })
    const videoEl = document.querySelector('video')
    const videoSelected = !!videoEl && String(videoEl.getAttribute('src') || videoEl.src || '').includes('blob:3723')
    emit(`H5_CREATE_VIDEO_SELECTED=${bit(videoSelected)}`)
    expect(videoSelected).toBe(true)

    fireEvent.click(screen.getByText('选择返程地址'))
    await waitFor(() => expect(screen.getByTestId('address-option-addr-3723')).toBeTruthy(), { timeout: 5000 })
    fireEvent.click(screen.getByTestId('address-option-addr-3723'))
    fireEvent.click(screen.getByText('确认'))
    await waitFor(() => expect(screen.queryByText('修改')).toBeTruthy(), { timeout: 5000 })
    fireEvent.input(screen.getByPlaceholderText('描述乐器问题（无需填写识别码）'), { target: { value: '琴键失灵' } })
    fireEvent.click(screen.getByText('提交维修服务单'))
    await waitFor(() => {
      expect(calls.some((c) => c.method === 'POST' && c.url.includes('/user/repair-services'))).toBe(true)
    }, { timeout: 5000 })
    const submitCall = calls.find((c) => c.method === 'POST' && c.url.includes('/user/repair-services'))
    const payload = submitCall?.body || {}
    const payloadOk = payload.description === '琴键失灵' &&
      Array.isArray(payload.photos) && payload.photos.length === 1 && payload.photos[0] === 'photo_key_1' &&
      payload.video === 'video_key_1' &&
      payload.return_address === '张三 13800000000 北京市东城区 某路1号' &&
      payload.technician_id === 'tech-3723'
    emit(`H5_CREATE_SUBMIT_PAYLOAD=${bit(payloadOk)}`)
    expect(payloadOk).toBe(true)
  })

  it('一次选择 7 张照片截断为 6 张上限', async () => {
    setToken(customerToken())
    const fetchMock = vi.fn(async (input) => {
      const url = String(input)
      if (url.includes('/common/repair-technicians/tech-3723')) return ok({ technician_id: 'tech-3723', name: '张师傅' })
      return ok({ list: [] })
    })
    vi.stubGlobal('fetch', fetchMock)

    window.history.replaceState({}, '', '/repair-service-create?technician_id=tech-3723')
    render(
      <MemoryRouter initialEntries={['/repair-service-create?technician_id=tech-3723']}>
        <Routes>
          <Route path="/repair-service-create" element={<RepairServiceCreate />} />
        </Routes>
      </MemoryRouter>
    )

    await screen.findByText(/照片（0\/6）/, {}, { timeout: 5000 })
    const photoInput = document.querySelector('input[type="file"][accept="image/*"]')
    const seven = Array.from({ length: 7 }, (_, i) => makeFile(`p${i}.jpg`, 'image/jpeg'))
    fireEvent.change(photoInput, { target: { files: seven } })
    await screen.findByText(/照片（6\/6）/, {}, { timeout: 5000 })
    const max6 = !!screen.queryByText(/照片（6\/6）/) && !screen.queryByText(/照片（7\/6）/)
    emit(`H5_CREATE_PHOTO_MAX6=${bit(max6)}`)
    expect(max6).toBe(true)
  })
})

describe('#3723 H5 detail review picker', () => {
  it('点击评价 ＋ 触发 input.click，预览/删除/提交评价载荷', async () => {
    vi.spyOn(dialog, 'alert').mockResolvedValue(undefined)
    setToken(customerToken())
    const REPAIR_ID = 'repair-3723-detail'
    const calls = []
    const detail = {
      repair: {
        id: REPAIR_ID,
        repair_code: 'R3723D',
        description: '钢琴维修',
        status: 'closed',
        quote_repair_cents: 20000,
        quote_material_cents: 0,
        quote_logistics_cents: 0,
        quote_status: 'accepted',
      },
      logistics_fees: [],
      timeline: [{ record_type: 'settled' }],
      review: null,
      payments: { made_cents: 20000, pending_shortfall_cents: 0, refund_cents: 0, records: [] },
    }
    const fetchMock = vi.fn(async (input, init) => {
      const url = String(input)
      const method = String(init?.method || 'GET').toUpperCase()
      let body = init?.body
      if (typeof body === 'string') {
        try { body = JSON.parse(body) } catch { /* keep raw */ }
      }
      calls.push({ url, method, body })
      if (method === 'GET' && url.includes(`/user/repair-services/${REPAIR_ID}`)) {
        return ok(detail)
      }
      if (method === 'POST' && url.includes('/upload')) {
        return ok({ file_key: 'review_key_1' })
      }
      if (method === 'POST' && url.includes(`/user/repair-services/${REPAIR_ID}/review`)) {
        return ok({})
      }
      return ok({ list: [] })
    })
    vi.stubGlobal('fetch', fetchMock)

    window.history.replaceState({}, '', `/repair-service-detail?order_id=${REPAIR_ID}`)
    render(
      <MemoryRouter initialEntries={[`/repair-service-detail?order_id=${REPAIR_ID}`]}>
        <Routes>
          <Route path="/repair-service-detail" element={<RepairServiceDetail />} />
          <Route path="/my-repairs" element={<div>我的维修</div>} />
        </Routes>
      </MemoryRouter>
    )

    await screen.findByText('评价本次维修服务', {}, { timeout: 5000 })
    const reviewInput = document.querySelector('input[type="file"]')
    expect(reviewInput).toBeTruthy()
    const reviewClickSpy = vi.spyOn(reviewInput, 'click').mockImplementation(() => {})

    fireEvent.click(screen.getByText('＋'))
    const plusOpens = reviewClickSpy.mock.calls.length === 1
    emit(`H5_DETAIL_REVIEW_PLUS_OPENS_INPUT=${bit(plusOpens)}`)
    expect(reviewClickSpy).toHaveBeenCalledTimes(1)

    const reviewFile = makeFile('review.jpg', 'image/jpeg')
    fireEvent.change(reviewInput, { target: { files: [reviewFile] } })
    await waitFor(() => {
      expect(document.querySelector('img[src="blob:3723"]')).toBeTruthy()
    }, { timeout: 5000 })
    const previewImg = document.querySelector('img[src="blob:3723"]')
    const previewShown = !!previewImg
    emit(`H5_DETAIL_REVIEW_PHOTO_PREVIEW=${bit(previewShown)}`)
    expect(previewShown).toBe(true)

    fireEvent.click(previewImg)
    await waitFor(() => {
      expect(document.querySelector('img[src="blob:3723"]')).toBeNull()
    }, { timeout: 5000 })
    const previewRemoved = document.querySelector('img[src="blob:3723"]') === null
    emit(`H5_DETAIL_REVIEW_PHOTO_REMOVE=${bit(previewRemoved)}`)
    expect(previewRemoved).toBe(true)

    fireEvent.change(reviewInput, { target: { files: [reviewFile] } })
    await waitFor(() => {
      expect(document.querySelector('img[src="blob:3723"]')).toBeTruthy()
    }, { timeout: 5000 })

    const stars = screen.getAllByText('★')
    fireEvent.click(stars[4])
    fireEvent.input(screen.getByPlaceholderText('留言（可选）'), { target: { value: '服务很好' } })
    fireEvent.click(screen.getByText('提交评价'))

    await waitFor(() => {
      expect(calls.some((c) => c.method === 'POST' && c.url.includes(`/user/repair-services/${REPAIR_ID}/review`))).toBe(true)
    }, { timeout: 5000 })
    const reviewCall = calls.find((c) => c.method === 'POST' && c.url.includes(`/user/repair-services/${REPAIR_ID}/review`))
    const alertSpy = dialog.alert
    const body = reviewCall?.body || {}
    const bodyOk = body.rating === 5 && body.message === '服务很好' &&
      Array.isArray(body.photos) && body.photos.length === 1 && body.photos[0] === 'review_key_1'
    const alertOk = alertSpy.mock.calls.some((args) => String(args[0] || '').includes('评价成功，感谢反馈'))
    const submitOk = bodyOk && alertOk
    emit(`H5_DETAIL_REVIEW_SUBMIT=${bit(submitOk)}`)
    expect(bodyOk).toBe(true)
    expect(alertOk).toBe(true)
  })
})
