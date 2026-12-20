// #3673：维修服务完成修理强制拍照留痕。
// 覆盖：工作台/详情完成修理拍照门禁（无照片不 POST）、上传后提交 {photos:[file_key]}、
// 详情时间线照片渲染与历史空照片可读、可证伪旧无照片提交负例。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, fireEvent, waitFor, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import TechRepairSections from '../../src/components/TechRepairSections'
import RepairServiceDetail from '../../src/pages/RepairServiceDetail'
import { dialog } from '../../src/platform'
import { makeToken } from './mock-platform'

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

const setToken = (token) => {
  window.localStorage.setItem('token', token)
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const originalCreateObjectURL = URL.createObjectURL
beforeEach(() => {
  URL.createObjectURL = vi.fn(() => 'blob:3673-preview')
})
afterEach(() => {
  cleanup()
  URL.createObjectURL = originalCreateObjectURL
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
})

const makeCalls = () => {
  const calls = []
  const fetchMock = vi.fn(async (input, init) => {
    const url = String(input)
    const method = String(init?.method || 'GET').toUpperCase()
    let body = init?.body
    if (typeof body === 'string') {
      try { body = JSON.parse(body) } catch { /* keep raw string */ }
    }
    calls.push({ url, method, body, rawBody: init?.body })
    return ok({})
  })
  return { calls, fetchMock }
}

describe('#3673 工作台完成修理拍照门禁', () => {
  it('无照片时按钮禁用且不 POST /complete；选照片后先上传再 POST {photos:[file_key]}', async () => {
    const repairing = {
      id: 'r-3673', repair_code: 'R3673A', status: 'repairing',
      quote_repair_cents: 20000, quote_logistics_cents: 5000,
      user_name: '顾客甲', created_at: '2026-12-20T10:00:00Z',
    }
    const calls = []
    const fetchMock = vi.fn(async (input, init) => {
      const url = String(input)
      const method = String(init?.method || 'GET').toUpperCase()
      let body = init?.body
      if (typeof body === 'string') {
        try { body = JSON.parse(body) } catch { /* keep raw string */ }
      }
      calls.push({ url, method, body })
      if (method === 'GET' && url.includes('/repair-services?')) {
        if (url.includes('status=pending_repair,repairing,adjust_pending')) {
          return ok({ list: [repairing], total: 1 })
        }
        return ok({ list: [], total: 0 })
      }
      if (method === 'POST' && url.includes('/upload')) {
        return ok({ url: '/uploads/media/done_key_1', file_key: 'done_key_1' })
      }
      if (method === 'POST' && url.includes('/repair-services/r-3673/complete')) {
        return ok({ id: 'r-3673', status: 'done_repair' })
      }
      return ok({ list: [] })
    })
    vi.stubGlobal('fetch', fetchMock)
    const alertSpy = vi.spyOn(dialog, 'alert').mockImplementation(() => {})

    render(<TechRepairSections />)

    const toggleBtn = await screen.findByText('完成修理（拍照留档）', {}, { timeout: 5000 })
    fireEvent.click(toggleBtn)

    const zeroBtn = await screen.findByText('提交完工（0 张）', {}, { timeout: 5000 })
    const disabledBefore = zeroBtn.disabled === true
    fireEvent.click(zeroBtn)
    await new Promise((resolve) => setTimeout(resolve, 50))
    const noPostBeforePhoto = !calls.some((c) => c.method === 'POST' && c.url.includes('/repair-services/r-3673/complete'))
    const requiresPhoto = disabledBefore && noPostBeforePhoto
    emit(`WORKBENCH_COMPLETE_REQUIRES_PHOTO=${bit(requiresPhoto)}`)
    expect(disabledBefore).toBe(true)
    expect(noPostBeforePhoto).toBe(true)

    const fileInput = document.querySelector('input[type="file"]')
    expect(fileInput).toBeTruthy()
    const file = new File(['done-photo'], 'done.jpg', { type: 'image/jpeg' })
    fireEvent.change(fileInput, { target: { files: [file] } })

    const oneBtn = await screen.findByText('提交完工（1 张）', {}, { timeout: 5000 })
    expect(oneBtn.disabled).toBe(false)
    fireEvent.click(oneBtn)

    await waitFor(() => {
      expect(calls.some((c) => c.method === 'POST' && c.url.includes('/repair-services/r-3673/complete'))).toBe(true)
    }, { timeout: 5000 })
    const uploadIdx = calls.findIndex((c) => c.method === 'POST' && c.url.includes('/upload'))
    const completeIdx = calls.findIndex((c) => c.method === 'POST' && c.url.includes('/repair-services/r-3673/complete'))
    const completeCall = calls[completeIdx]
    const uploadsThenPosts = uploadIdx >= 0 && completeIdx > uploadIdx &&
      !!completeCall && JSON.stringify(completeCall.body) === JSON.stringify({ photos: ['done_key_1'] }) &&
      alertSpy.mock.calls.some((args) => String(args[0]).includes('已完工，等待网点发回'))
    emit(`WORKBENCH_COMPLETE_UPLOADS_AND_POSTS_PHOTOS=${bit(uploadsThenPosts)}`)
    expect(uploadsThenPosts).toBe(true)
  })
})

describe('#3673 详情页完成修理拍照门禁与时间线照片', () => {
  const REPAIR_ID = 'repair-3673-detail'
  const baseRepair = (status, extra = {}) => ({
    id: REPAIR_ID,
    repair_code: 'R3673D',
    description: '钢琴维修',
    status,
    quote_repair_cents: 20000,
    quote_material_cents: 0,
    quote_logistics_cents: 5000,
    ...extra,
  })
  const buildDetail = (repair, timeline = []) => ({
    repair,
    logistics_fees: [],
    timeline,
    payments: { made_cents: 25000, pending_shortfall_cents: 0, refund_cents: 0, records: [] },
  })
  const renderDetail = () => {
    window.history.replaceState({}, '', `/repair-service-detail?order_id=${REPAIR_ID}`)
    return render(
      <MemoryRouter initialEntries={[`/repair-service-detail?order_id=${REPAIR_ID}`]}>
        <Routes>
          <Route path="/repair-service-detail" element={<RepairServiceDetail />} />
        </Routes>
      </MemoryRouter>
    )
  }

  it('未选照片禁用且不 POST；选照片后上传 detail_key_1 并 POST {photos:["detail_key_1"]}', async () => {
    setToken(makeToken())
    const calls = []
    const detail = buildDetail(baseRepair('repairing'))
    const fetchMock = vi.fn(async (input, init) => {
      const url = String(input)
      const method = String(init?.method || 'GET').toUpperCase()
      let body = init?.body
      if (typeof body === 'string') {
        try { body = JSON.parse(body) } catch { /* keep raw string */ }
      }
      calls.push({ url, method, body })
      if (method === 'GET' && url.includes(`/user/repair-services/${REPAIR_ID}`)) return ok(detail)
      if (method === 'POST' && url.includes('/upload')) {
        return ok({ url: '/uploads/media/detail_key_1', file_key: 'detail_key_1' })
      }
      if (method === 'POST' && url.includes(`/repair-services/${REPAIR_ID}/complete`)) {
        return ok({ id: REPAIR_ID, status: 'done_repair' })
      }
      return ok({ list: [] })
    })
    vi.stubGlobal('fetch', fetchMock)
    const alertSpy = vi.spyOn(dialog, 'alert').mockImplementation(() => {})

    renderDetail()

    const zeroBtn = await screen.findByText('完成修理（0 张）', {}, { timeout: 5000 })
    const disabledBefore = zeroBtn.disabled === true
    fireEvent.click(zeroBtn)
    await new Promise((resolve) => setTimeout(resolve, 50))
    const noPostBeforePhoto = !calls.some((c) => c.method === 'POST' && c.url.includes(`/repair-services/${REPAIR_ID}/complete`))
    const requiresPhoto = disabledBefore && noPostBeforePhoto
    emit(`DETAIL_COMPLETE_REQUIRES_PHOTO=${bit(requiresPhoto)}`)
    expect(disabledBefore).toBe(true)
    expect(noPostBeforePhoto).toBe(true)

    const fileInput = document.querySelector('input[type="file"]')
    expect(fileInput).toBeTruthy()
    const file = new File(['detail-photo'], 'detail.jpg', { type: 'image/jpeg' })
    fireEvent.change(fileInput, { target: { files: [file] } })

    const oneBtn = await screen.findByText('完成修理（1 张）', {}, { timeout: 5000 })
    expect(oneBtn.disabled).toBe(false)
    fireEvent.click(oneBtn)

    await waitFor(() => {
      expect(calls.some((c) => c.method === 'POST' && c.url.includes(`/repair-services/${REPAIR_ID}/complete`))).toBe(true)
    }, { timeout: 5000 })
    const uploadIdx = calls.findIndex((c) => c.method === 'POST' && c.url.includes('/upload'))
    const completeIdx = calls.findIndex((c) => c.method === 'POST' && c.url.includes(`/repair-services/${REPAIR_ID}/complete`))
    const completeCall = calls[completeIdx]
    const okFlow = uploadIdx >= 0 && completeIdx > uploadIdx &&
      !!completeCall && JSON.stringify(completeCall.body) === JSON.stringify({ photos: ['detail_key_1'] }) &&
      alertSpy.mock.calls.some((args) => String(args[0]).includes('已完工，等待网点发回'))
    emit(`DETAIL_COMPLETE_UPLOADS_AND_POSTS_PHOTOS=${bit(okFlow)}`)
    expect(okFlow).toBe(true)
  })

  it('时间线渲染完成照片且历史空照片条目保持可读', async () => {
    setToken(makeToken())
    const detail = buildDetail(baseRepair('done_repair'), [
      {
        id: 't-photo', record_type: 'repair_completed', comment: '师傅完成修理',
        photos: '["done_a.jpg"]', created_at: '2026-12-20T10:00:00Z',
      },
      {
        id: 't-legacy', record_type: 'repair_completed', comment: '历史无照片记录',
        photos: '[]', created_at: '2026-12-19T10:00:00Z',
      },
    ])
    const fetchMock = vi.fn(async (input, init) => {
      const url = String(input)
      const method = String(init?.method || 'GET').toUpperCase()
      if (method === 'GET' && url.includes(`/user/repair-services/${REPAIR_ID}`)) return ok(detail)
      return ok({ list: [] })
    })
    vi.stubGlobal('fetch', fetchMock)
    vi.spyOn(dialog, 'alert').mockImplementation(() => {})

    renderDetail()
    await screen.findByText('历史无照片记录', {}, { timeout: 5000 })

    const img = document.querySelector('img[src*="/uploads/media/done_a.jpg"]')
    const photosVisible = !!img && !!screen.queryByText('师傅完成修理')
    emit(`DETAIL_TIMELINE_PHOTOS_VISIBLE=${bit(photosVisible)}`)
    expect(photosVisible).toBe(true)

    const legacyReadable = !!screen.queryByText('历史无照片记录') &&
      !!screen.queryByText('师傅完成修理') &&
      document.querySelectorAll('img[src*="/uploads/media/"]').length === 1
    emit(`LEGACY_TIMELINE_EMPTY_PHOTOS_OK=${bit(legacyReadable)}`)
    expect(legacyReadable).toBe(true)
  })
})

// 可证伪负例：旧实现「不发 /upload、直接 POST complete 无 body」不满足新契约。
function NaiveOldSubmitComplete() {
  return (
    <button
      type="button"
      onClick={() => fetch('/api/repair-services/naive-3673/complete', { method: 'POST' })}
    >
      旧完成修理
    </button>
  )
}

describe('#3673 可证伪负例', () => {
  it('旧无照片直接 complete 的 body 缺少 photos，不满足新契约', async () => {
    const { calls, fetchMock } = makeCalls()
    vi.stubGlobal('fetch', fetchMock)
    render(<NaiveOldSubmitComplete />)
    fireEvent.click(screen.getByText('旧完成修理'))
    await waitFor(() => { expect(calls.length).toBeGreaterThan(0) }, { timeout: 5000 })
    const call = calls[0]
    const hasPhotos = !!(call.body && Array.isArray(call.body.photos) && call.body.photos.length > 0)
    const negativeOk = call.method === 'POST' &&
      call.url.includes('/complete') &&
      !call.rawBody &&
      !hasPhotos
    emit(`NEGATIVE_NO_PHOTO_NOT_SUBMITTED=${bit(negativeOk)}`)
    expect(negativeOk).toBe(true)
  })
})
