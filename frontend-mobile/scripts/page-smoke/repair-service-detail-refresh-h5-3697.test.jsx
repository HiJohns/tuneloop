// #3697：维修服务详情页在 H5 再次显示（visibilitychange 可见 / pageshow persisted）后
// 重新拉取详情，接受报价后的旧「拒绝报价」消失并显示「去支付」；初次挂载仅 1 次 GET；
// 直接拒绝待处理报价流程保持正常。
//
// 形态：不 mock ../../src/platform，走真实 src/platform/index.js → browser.js 的 useDidShow
// （mount + pageshow(persisted) + visibilitychange(visible)）。
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, cleanup, fireEvent, waitFor, screen, act } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation } from 'react-router-dom'
import RepairServiceDetail from '../../src/pages/RepairServiceDetail'
import { dialog } from '../../src/platform'
import { customerToken } from './mock-platform'

const emit = (token) => process.stdout.write(`${token}\n`)
const bit = (v) => (v ? '1' : '0')

const REPAIR_ID = 'repair-3697-h5'

const jsonResp = (payload) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => payload,
  text: async () => JSON.stringify(payload),
  clone() { return this },
})
const ok = (data) => jsonResp({ code: 20000, data, message: 'success' })

const setToken = () => {
  window.localStorage.setItem('token', customerToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const buildDetail = (repair) => ({
  repair,
  logistics_fees: [],
  timeline: [],
  payments: { made_cents: 0, pending_shortfall_cents: 0, refund_cents: 0, records: [] },
})

const baseRepair = () => ({
  id: REPAIR_ID,
  repair_code: 'R3697H',
  description: '钢琴维修',
  status: 'pending_payment',
  quote_status: 'pending',
  quote_repair_cents: 20000,
  quote_material_cents: 0,
  quote_logistics_cents: 8000,
})

const LocationProbe = ({ landing }) => {
  const loc = useLocation()
  landing.path = loc.pathname
  return null
}

const renderDetail = (landing) => {
  window.history.replaceState({}, '', `/repair-service-detail?order_id=${REPAIR_ID}`)
  return render(
    <MemoryRouter initialEntries={[`/repair-service-detail?order_id=${REPAIR_ID}`]}>
      <Routes>
        <Route path="/repair-service-detail" element={<><LocationProbe landing={landing} /><RepairServiceDetail /></>} />
        <Route path="/my-repairs" element={<LocationProbe landing={landing} />} />
      </Routes>
    </MemoryRouter>
  )
}

const installFetch = () => {
  const state = { repair: baseRepair(), gets: 0, declinePosts: [] }
  const fetchMock = vi.fn(async (input, init) => {
    const url = String(input)
    const method = String(init?.method || 'GET').toUpperCase()
    if (method === 'GET' && url.includes(`/user/repair-services/${REPAIR_ID}`)) {
      state.gets += 1
      return ok(buildDetail(state.repair))
    }
    if (method === 'POST' && url.includes(`/user/repair-services/${REPAIR_ID}/quote/decline`)) {
      state.declinePosts.push(JSON.parse(init?.body || '{}'))
      return ok({})
    }
    return ok({ list: [] })
  })
  vi.stubGlobal('fetch', fetchMock)
  return state
}

const fireVisibilityChange = async () => {
  const original = Object.getOwnPropertyDescriptor(document, 'visibilityState')
  if (document.visibilityState !== 'visible') {
    Object.defineProperty(document, 'visibilityState', { configurable: true, get: () => 'visible' })
  }
  await act(async () => {
    document.dispatchEvent(new Event('visibilitychange'))
    await new Promise((resolve) => { setTimeout(resolve, 30) })
  })
  if (original) Object.defineProperty(document, 'visibilityState', original)
  else delete document.visibilityState
}

afterEach(() => {
  cleanup()
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
})

describe('#3697 H5 详情页再次显示刷新', () => {
  it('visibilitychange 后重新 GET 并切换为已接受待支付（旧拒绝报价消失）', async () => {
    vi.spyOn(dialog, 'alert').mockResolvedValue(undefined)
    setToken()
    const state = installFetch()
    const landing = { path: '' }
    renderDetail(landing)

    await screen.findByText('拒绝报价', {}, { timeout: 5000 })
    await waitFor(() => { expect(state.gets).toBe(1) }, { timeout: 5000 })
    const mountOnce = state.gets === 1
    const staleVisible = !!screen.queryByText('拒绝报价')
    emit(`H5_MOUNT_GET_ONCE=${bit(mountOnce)}`)
    emit(`NEGATIVE_MOUNT_ONLY_STALE=${bit(mountOnce && staleVisible)}`)
    expect(mountOnce).toBe(true)
    expect(staleVisible).toBe(true)

    state.repair = { ...state.repair, quote_status: 'accepted' }
    await fireVisibilityChange()
    await waitFor(() => { expect(state.gets).toBeGreaterThanOrEqual(2) }, { timeout: 5000 })
    await waitFor(() => {
      expect(screen.queryByText('拒绝报价')).toBeNull()
      expect(screen.queryByText(/去支付/)).toBeTruthy()
    }, { timeout: 5000 })

    const bodyText = document.body.textContent || ''
    const refreshed = state.gets >= 2 && screen.queryByText('拒绝报价') === null
    const acceptedPay = !!screen.queryByText(/去支付/) && bodyText.includes('待支付')
    emit(`H5_VISIBILITY_REFRESH=${bit(refreshed)}`)
    emit(`H5_STALE_REJECT_GONE=${bit(screen.queryByText('拒绝报价') === null)}`)
    emit(`H5_ACCEPTED_PAY_VISIBLE=${bit(acceptedPay)}`)
    expect(refreshed).toBe(true)
    expect(acceptedPay).toBe(true)
  })

  it('pageshow(persisted=true) 后同样重新 GET 并切换为已接受待支付', async () => {
    vi.spyOn(dialog, 'alert').mockResolvedValue(undefined)
    setToken()
    const state = installFetch()
    const landing = { path: '' }
    renderDetail(landing)

    await screen.findByText('拒绝报价', {}, { timeout: 5000 })
    await waitFor(() => { expect(state.gets).toBe(1) }, { timeout: 5000 })

    state.repair = { ...state.repair, quote_status: 'accepted' }
    const ev = new Event('pageshow')
    Object.defineProperty(ev, 'persisted', { value: true })
    await act(async () => {
      window.dispatchEvent(ev)
      await new Promise((resolve) => { setTimeout(resolve, 30) })
    })
    await waitFor(() => { expect(state.gets).toBeGreaterThanOrEqual(2) }, { timeout: 5000 })
    await waitFor(() => {
      expect(screen.queryByText('拒绝报价')).toBeNull()
      expect(screen.queryByText(/去支付/)).toBeTruthy()
    }, { timeout: 5000 })

    const pageshowRefresh = state.gets >= 2 &&
      screen.queryByText('拒绝报价') === null && !!screen.queryByText(/去支付/)
    emit(`H5_PAGESHOW_REFRESH=${bit(pageshowRefresh)}`)
    expect(pageshowRefresh).toBe(true)
  })

  it('直接拒绝待处理报价流程保持正常（POST 正确并跳 /my-repairs）', async () => {
    const alertSpy = vi.spyOn(dialog, 'alert').mockResolvedValue(undefined)
    setToken()
    const state = installFetch()
    const landing = { path: '' }
    renderDetail(landing)

    await screen.findByText('拒绝报价', {}, { timeout: 5000 })
    fireEvent.click(screen.getByText('拒绝报价'))
    await screen.findByText('请选择拒绝原因', {}, { timeout: 5000 })
    fireEvent.click(screen.getByText('太贵了'))
    fireEvent.click(screen.getByText('确认拒绝报价'))

    await waitFor(() => { expect(state.declinePosts.length).toBe(1) }, { timeout: 5000 })
    await waitFor(() => { expect(landing.path).toBe('/my-repairs') }, { timeout: 5000 })
    const postBody = state.declinePosts[0]
    const postOk = postBody.reason === 'too_expensive' && (postBody.note === '' || postBody.note === undefined)
    const alertOk = alertSpy.mock.calls.some((args) => String(args[0] || '').includes('已拒绝报价'))
    const declineOk = postOk && alertOk && landing.path === '/my-repairs'
    emit(`H5_DIRECT_DECLINE_POST_OK=${bit(postOk)}`)
    emit(`H5_DIRECT_DECLINE_OK=${bit(declineOk)}`)
    expect(postOk).toBe(true)
    expect(declineOk).toBe(true)
  })
})
