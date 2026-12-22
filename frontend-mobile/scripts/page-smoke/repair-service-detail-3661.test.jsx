// #3661：维修服务详情顾客返回维修列表入口 + 终态动作弹窗确认后回跳 /my-repairs。
// 覆盖：paid 支付成功落点入口、全状态入口与员工隐藏、寄出确认时序、评价/拒绝报价/必选拒绝加价回列表、
// 可选拒绝加价停留详情刷新、weapp 路由映射、可证伪 Naive 旧行为负例。
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, cleanup, fireEvent, waitFor, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation } from 'react-router-dom'
import RepairServiceDetail from '../../src/pages/RepairServiceDetail'
import { dialog, toWeappRoute } from '../../src/platform'
import { makeToken, customerToken } from './mock-platform'

const emit = (token) => process.stdout.write(`${token}\n`)
const bit = (v) => (v ? '1' : '0')

const REPAIR_ID = 'repair-3661-detail'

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

const baseRepair = (status, extra = {}) => ({
  id: REPAIR_ID,
  repair_code: 'R3661',
  description: '钢琴维修',
  status,
  quote_repair_cents: 20000,
  quote_material_cents: 0,
  quote_logistics_cents: 8000,
  quote_status: 'pending',
  ...extra,
})

const buildDetail = (repair, payments = {}, timeline = []) => ({
  repair,
  logistics_fees: [],
  timeline,
  payments: {
    made_cents: 0,
    pending_shortfall_cents: 0,
    refund_cents: 0,
    records: [],
    ...payments,
  },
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

const makeFetch = (getImpl, postImpl) => {
  const calls = []
  const fetchMock = vi.fn(async (input, init) => {
    const url = String(input)
    const method = String(init?.method || 'GET').toUpperCase()
    calls.push({ url, method, body: init?.body })
    if (method === 'GET' && url.includes(`/user/repair-services/${REPAIR_ID}`)) return getImpl()
    if (method === 'POST' && postImpl) return postImpl(url, init)
    return ok({ list: [] })
  })
  vi.stubGlobal('fetch', fetchMock)
  return calls
}

afterEach(() => {
  cleanup()
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
})

describe('#3661 顾客返回维修列表入口', () => {
  it('paid 支付成功落点：可见入口且点击直达 /my-repairs（位于页面内容最顶部、基础信息之前）', async () => {
    vi.spyOn(dialog, 'alert').mockResolvedValue(undefined)
    setToken(customerToken())
    const landing = { path: '' }
    const detail = buildDetail(baseRepair('paid', { quote_status: 'accepted' }), {}, [{ record_type: 'paid' }])
    makeFetch(() => ok(detail))
    renderDetail(landing)

    await screen.findByText('寄出乐器', {}, { timeout: 5000 })
    const visible = !!screen.queryByText('寄出乐器') && !!screen.queryByText('返回维修列表')
    const text = document.body.textContent || ''
    const idxBase = text.indexOf('R3661')
    const idxBtn = text.indexOf('返回维修列表')
    const idxFee = text.indexOf('费用明细')
    const orderOk = idxBtn >= 0 && idxBase >= 0 && idxBtn < idxBase && idxFee > idxBase
    emit(`CUSTOMER_RETURN_ENTRY_VISIBLE=${bit(visible && orderOk)}`)
    expect(visible).toBe(true)
    expect(orderOk).toBe(true)

    fireEvent.click(screen.getByText('返回维修列表'))
    await waitFor(() => { expect(landing.path).toBe('/my-repairs') }, { timeout: 5000 })
    const navOk = landing.path === '/my-repairs'
    emit(`CUSTOMER_RETURN_ENTRY_NAV=${bit(navOk)}`)
    expect(navOk).toBe(true)
  })

  it('顾客全状态可见入口；员工视角不渲染该入口', async () => {
    vi.spyOn(dialog, 'alert').mockResolvedValue(undefined)

    setToken(customerToken())
    const landing1 = { path: '' }
    makeFetch(() => ok(buildDetail(baseRepair('pending_payment', { quote_status: 'pending' }))))
    renderDetail(landing1)
    await screen.findByText('待支付', {}, { timeout: 5000 })
    const pendingVisible = !!screen.queryByText('返回维修列表')
    cleanup()

    const landing2 = { path: '' }
    makeFetch(() => ok(buildDetail(baseRepair('closed'), {}, [{ record_type: 'settled' }])))
    renderDetail(landing2)
    await screen.findByText('评价本次维修服务', {}, { timeout: 5000 })
    const closedVisible = !!screen.queryByText('返回维修列表')
    emit(`CUSTOMER_RETURN_ENTRY_ALL_STATUSES=${bit(pendingVisible && closedVisible)}`)
    expect(pendingVisible).toBe(true)
    expect(closedVisible).toBe(true)
    cleanup()

    setToken(makeToken())
    const landing3 = { path: '' }
    makeFetch(() => ok(buildDetail(baseRepair('paid'))))
    renderDetail(landing3)
    await screen.findByText('等待顾客寄出', {}, { timeout: 5000 })
    const staffHidden = !screen.queryByText('返回维修列表')
    emit(`STAFF_RETURN_ENTRY_HIDDEN=${bit(staffHidden)}`)
    expect(staffHidden).toBe(true)
  })
})

describe('#3661 终态动作弹窗确认后回跳维修列表', () => {
  it('submitShip：确认前停留详情且不重新拉取，确认后落 /my-repairs', async () => {
    setToken(customerToken())
    const landing = { path: '' }
    const state = { gets: 0, posts: [] }
    const detail = buildDetail(baseRepair('paid', { quote_status: 'accepted' }))
    const fetchMock = vi.fn(async (input, init) => {
      const url = String(input)
      const method = String(init?.method || 'GET').toUpperCase()
      if (method === 'GET' && url.includes(`/user/repair-services/${REPAIR_ID}`)) {
        state.gets += 1
        return ok(detail)
      }
      if (method === 'POST' && url.includes(`/user/repair-services/${REPAIR_ID}/ship`)) {
        state.posts.push(JSON.parse(init?.body || '{}'))
        return ok({ ...detail.repair, status: 'shipping' })
      }
      return ok({ list: [] })
    })
    vi.stubGlobal('fetch', fetchMock)

    const alertCalls = []
    let resolveAlert
    vi.spyOn(dialog, 'alert').mockImplementation((msg) => {
      alertCalls.push(msg)
      return new Promise((resolve) => { resolveAlert = resolve })
    })

    renderDetail(landing)
    await screen.findByText('寄出乐器', {}, { timeout: 5000 })
    fireEvent.input(screen.getByPlaceholderText('如 顺丰速运'), { target: { value: '顺丰速运' } })
    fireEvent.input(screen.getByPlaceholderText('运单号'), { target: { value: 'SF123456' } })
    fireEvent.click(screen.getByText('确认寄出'))

    await waitFor(() => {
      expect(state.posts.length).toBe(1)
      expect(alertCalls.length).toBe(1)
    }, { timeout: 5000 })
    await new Promise((resolve) => setTimeout(resolve, 0))
    const alertMsgOk = alertCalls[0] === '寄出成功，等待维修师收货'
    const beforeConfirmStays = alertMsgOk && landing.path === '/repair-service-detail' && state.gets === 1
    emit(`SHIP_BEFORE_CONFIRM_STAYS=${bit(beforeConfirmStays)}`)
    expect(alertMsgOk).toBe(true)
    expect(state.gets).toBe(1)
    expect(landing.path).toBe('/repair-service-detail')

    resolveAlert()
    await waitFor(() => { expect(landing.path).toBe('/my-repairs') }, { timeout: 5000 })
    const landsList = landing.path === '/my-repairs'
    emit(`SHIP_CONFIRM_LANDS_LIST=${bit(landsList)}`)
    expect(landsList).toBe(true)
  })

  it('submitReview：评价成功弹窗确认后落 /my-repairs', async () => {
    setToken(customerToken())
    const landing = { path: '' }
    const state = { posts: [] }
    const detail = buildDetail(baseRepair('closed'), {}, [{ record_type: 'settled' }])
    makeFetch(() => ok(detail), (url, init) => {
      if (url.includes(`/user/repair-services/${REPAIR_ID}/review`)) {
        state.posts.push(JSON.parse(init?.body || '{}'))
        return ok({ id: 'rev-1' })
      }
      return ok({ list: [] })
    })
    const alertCalls = []
    vi.spyOn(dialog, 'alert').mockImplementation((msg) => {
      alertCalls.push(msg)
      return Promise.resolve()
    })

    renderDetail(landing)
    await screen.findByText('评价本次维修服务', {}, { timeout: 5000 })
    const stars = screen.getAllByText('★')
    fireEvent.click(stars[4])
    fireEvent.click(screen.getByText('提交评价'))
    await waitFor(() => { expect(landing.path).toBe('/my-repairs') }, { timeout: 5000 })
    const okToken = state.posts.length === 1 &&
      alertCalls.includes('评价成功，感谢反馈') &&
      landing.path === '/my-repairs'
    emit(`REVIEW_CONFIRM_LANDS_LIST=${bit(okToken)}`)
    expect(okToken).toBe(true)
  })

  it('submitDecline：拒绝报价弹窗确认后落 /my-repairs', async () => {
    setToken(customerToken())
    const landing = { path: '' }
    const state = { posts: [] }
    const detail = buildDetail(baseRepair('pending_payment', { quote_status: 'pending' }))
    makeFetch(() => ok(detail), (url, init) => {
      if (url.includes(`/user/repair-services/${REPAIR_ID}/quote/decline`)) {
        state.posts.push(JSON.parse(init?.body || '{}'))
        return ok({ id: REPAIR_ID, status: 'cancelled' })
      }
      return ok({ list: [] })
    })
    const alertCalls = []
    vi.spyOn(dialog, 'alert').mockImplementation((msg) => {
      alertCalls.push(msg)
      return Promise.resolve()
    })

    renderDetail(landing)
    await screen.findByText('待支付', {}, { timeout: 5000 })
    fireEvent.click(screen.getByText('拒绝报价'))
    fireEvent.click(screen.getByText('太贵了'))
    fireEvent.click(screen.getByText('确认拒绝报价'))
    await waitFor(() => { expect(landing.path).toBe('/my-repairs') }, { timeout: 5000 })
    const okToken = state.posts.length === 1 &&
      alertCalls.includes('已拒绝报价，维修服务已关闭') &&
      landing.path === '/my-repairs'
    emit(`DECLINE_CONFIRM_LANDS_LIST=${bit(okToken)}`)
    expect(okToken).toBe(true)
  })

  it('adjustDecline 双分支：必选确认后回 /my-repairs，可选确认后停留详情并刷新', async () => {
    vi.spyOn(dialog, 'alert').mockResolvedValue(undefined)

    // --- 必选加价 ---
    setToken(customerToken())
    const landing = { path: '' }
    const mandatoryState = {
      repair: baseRepair('adjust_pending', {
        adjust_type: 'mandatory', adjust_note: '主板损坏',
        adjusted_quote_cents: 30000, incurred_repair_cents: 5000,
      }),
      gets: 0,
    }
    makeFetch(() => {
      mandatoryState.gets += 1
      return ok(buildDetail(mandatoryState.repair))
    }, (url, init) => {
      if (url.includes(`/user/repair-services/${REPAIR_ID}/adjust/decline`)) {
        mandatoryState.repair = {
          ...mandatoryState.repair,
          status: 'done_repair',
          quote_status: 'declined',
        }
        return ok({ id: REPAIR_ID, status: 'done_repair', action: 'stopped' })
      }
      return ok({ list: [] })
    })
    renderDetail(landing)
    await screen.findByText('维修师发起加价', {}, { timeout: 5000 })
    fireEvent.click(screen.getByText('拒绝加价，终止维修并安排发回'))
    await waitFor(() => { expect(landing.path).toBe('/my-repairs') }, { timeout: 5000 })
    const mandatoryOk = mandatoryState.repair.status === 'done_repair' && landing.path === '/my-repairs'
    emit(`ADJUST_MANDATORY_DECLINE_LANDS_LIST=${bit(mandatoryOk)}`)
    expect(mandatoryOk).toBe(true)
    cleanup()

    // --- 可选增项 ---
    setToken(customerToken())
    const landingOpt = { path: '' }
    const optionalState = {
      repair: baseRepair('adjust_pending', {
        adjust_type: 'optional', adjust_note: '更换琴桥',
        adjusted_quote_cents: 30000, incurred_repair_cents: null,
      }),
      gets: 0,
    }
    makeFetch(() => {
      optionalState.gets += 1
      return ok(buildDetail(optionalState.repair))
    }, (url) => {
      if (url.includes(`/user/repair-services/${REPAIR_ID}/adjust/decline`)) {
        optionalState.repair = {
          ...optionalState.repair,
          status: 'repairing',
          quote_status: 'declined',
        }
        return ok({ id: REPAIR_ID, status: 'repairing', action: 'continue' })
      }
      return ok({ list: [] })
    })
    renderDetail(landingOpt)
    await screen.findByText('维修师发起加价', {}, { timeout: 5000 })
    fireEvent.click(screen.getByText('不继续增项，继续原报价维修'))
    await screen.findByText('维修进行中', {}, { timeout: 5000 })
    const optionalStays = landingOpt.path === '/repair-service-detail' &&
      optionalState.repair.status === 'repairing' &&
      optionalState.gets >= 2
    emit(`ADJUST_OPTIONAL_DECLINE_STAYS=${bit(optionalStays)}`)
    expect(optionalStays).toBe(true)
  })
})

describe('#3661 weapp 路由映射与可证伪负例', () => {
  it('toWeappRoute(/my-repairs) 映射到 /pages-weapp/my-repairs/index', () => {
    const route = toWeappRoute('/my-repairs')
    const okRoute = route && route.type === 'navigateTo' && route.url === '/pages-weapp/my-repairs/index'
    emit(`WEAPP_MY_REPAIRS_ROUTE=${bit(okRoute)}`)
    expect(route).toEqual({ type: 'navigateTo', url: '/pages-weapp/my-repairs/index' })
  })

  it('NaiveOldShip：仅 alert 不导航时停留在详情（证明新断言可判红）', async () => {
    const landing = { path: '' }
    const alertCalls = []
    vi.spyOn(dialog, 'alert').mockImplementation((msg) => {
      alertCalls.push(msg)
      return Promise.resolve()
    })
    function NaiveOldShip() {
      return (
        <div>
          <button onClick={async () => { await dialog.alert('寄出成功，等待维修师收货') }}>旧确认寄出</button>
        </div>
      )
    }
    render(
      <MemoryRouter initialEntries={[`/repair-service-detail?order_id=${REPAIR_ID}`]}>
        <Routes>
          <Route path="/repair-service-detail" element={<><LocationProbe landing={landing} /><NaiveOldShip /></>} />
          <Route path="/my-repairs" element={<LocationProbe landing={landing} />} />
        </Routes>
      </MemoryRouter>
    )
    fireEvent.click(screen.getByText('旧确认寄出'))
    await waitFor(() => { expect(alertCalls.length).toBe(1) }, { timeout: 5000 })
    await new Promise((resolve) => setTimeout(resolve, 0))
    const oldStays = landing.path === '/repair-service-detail' && landing.path !== '/my-repairs'
    emit(`NEGATIVE_OLD_SHIP_STAYS=${bit(oldStays)}`)
    expect(oldStays).toBe(true)
  })
})
