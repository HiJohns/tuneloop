// #3721：H5 维修服务详情再次显示（visibilitychange 可见 / pageshow persisted）采用后台静默刷新，
// 不置整页 loading、不卸载表单、保留未提交输入；刷新在途禁用陈旧报价动作，刷新完成后按最新状态切换。
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, cleanup, fireEvent, waitFor, screen, act } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import RepairServiceDetail from '../../src/pages/RepairServiceDetail'
import { dialog } from '../../src/platform'
import { customerToken, makeToken } from './mock-platform'

const emit = (token) => process.stdout.write(`${token}\n`)
const bit = (v) => (v ? '1' : '0')

const REPAIR_ID = 'repair-3721-h5'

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

const buildDetail = (repair, timeline = [], review = null) => ({
  repair,
  logistics_fees: [],
  timeline,
  review,
  payments: { made_cents: 0, pending_shortfall_cents: 0, refund_cents: 0, records: [] },
})

const baseRepair = (repair) => ({
  id: REPAIR_ID,
  repair_code: 'R3721H',
  description: '钢琴维修',
  status: 'repairing',
  quote_status: 'pending',
  quote_repair_cents: 20000,
  quote_material_cents: 0,
  quote_logistics_cents: 5000,
  ...repair,
})

const renderDetail = () => {
  window.history.replaceState({}, '', `/repair-service-detail?order_id=${REPAIR_ID}`)
  return render(
    <MemoryRouter initialEntries={[`/repair-service-detail?order_id=${REPAIR_ID}`]}>
      <Routes>
        <Route path="/repair-service-detail" element={<RepairServiceDetail />} />
        <Route path="/my-repairs" element={<span />} />
      </Routes>
    </MemoryRouter>
  )
}

const installFetch = () => {
  const state = {
    repair: baseRepair({}),
    timeline: [],
    review: null,
    gets: 0,
    declinePosts: [],
    deferNextGet: false,
    resolveDeferred: null,
  }
  const fetchMock = vi.fn(async (input, init) => {
    const url = String(input)
    const method = String(init?.method || 'GET').toUpperCase()
    if (method === 'GET' && url.includes(`/user/repair-services/${REPAIR_ID}`)) {
      state.gets += 1
      if (state.deferNextGet) {
        return await new Promise((resolve) => {
          state.resolveDeferred = () => resolve(ok(buildDetail(state.repair, state.timeline, state.review)))
        })
      }
      return ok(buildDetail(state.repair, state.timeline, state.review))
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

const firePageShowPersisted = async () => {
  const ev = new Event('pageshow')
  Object.defineProperty(ev, 'persisted', { value: true })
  await act(async () => {
    window.dispatchEvent(ev)
    await new Promise((resolve) => { setTimeout(resolve, 30) })
  })
}

const resolveDeferred = async (state, mutate) => {
  state.deferNextGet = false
  if (mutate) mutate(state)
  await act(async () => {
    state.resolveDeferred()
    await new Promise((resolve) => { setTimeout(resolve, 30) })
  })
}

afterEach(() => {
  cleanup()
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
})

describe('#3721 H5 再次显示静默刷新与表单保留', () => {
  it('加价表单保留、无整页 loading、静默刷新', async () => {
    vi.spyOn(dialog, 'alert').mockResolvedValue(undefined)
    setToken(makeToken())
    const state = installFetch()
    renderDetail()

    await screen.findByText('发起加价', {}, { timeout: 5000 })
    await waitFor(() => { expect(state.gets).toBe(1) }, { timeout: 5000 })
    emit(`H5_MOUNT_GET_ONCE=${bit(state.gets === 1)}`)
    expect(state.gets).toBe(1)

    fireEvent.click(screen.getByText('发起加价'))
    await screen.findByText('可选增项', {}, { timeout: 5000 })
    fireEvent.click(screen.getByText('可选增项'))
    const note = screen.getByPlaceholderText('请说明加价理由/费用依据')
    const labor = screen.getByPlaceholderText('全量，如 250')
    const material = screen.getByPlaceholderText('全量，如 30')
    fireEvent.input(note, { target: { value: '更换琴桥' } })
    fireEvent.input(labor, { target: { value: '250' } })
    fireEvent.input(material, { target: { value: '30' } })

    state.deferNextGet = true
    await fireVisibilityChange()
    await waitFor(() => { expect(state.gets).toBe(2) }, { timeout: 5000 })

    const noLoadingInFlight = screen.queryByText('加载中...') === null
    const formInFlight = !!screen.queryByPlaceholderText('请说明加价理由/费用依据') &&
      !!screen.queryByPlaceholderText('全量，如 250') &&
      !!screen.queryByPlaceholderText('全量，如 30') &&
      screen.getByPlaceholderText('请说明加价理由/费用依据').value === '更换琴桥' &&
      screen.getByPlaceholderText('全量，如 250').value === '250' &&
      screen.getByPlaceholderText('全量，如 30').value === '30'
    emit(`H5_RESHOW_NO_LOADING=${bit(noLoadingInFlight)}`)
    emit(`H5_ADJUST_FORM_PRESERVED=${bit(formInFlight)}`)
    expect(noLoadingInFlight).toBe(true)
    expect(formInFlight).toBe(true)

    await resolveDeferred(state, (s) => { s.repair = { ...s.repair, description: '钢琴维修-已刷新' } })
    await screen.findByText('钢琴维修-已刷新', {}, { timeout: 5000 })

    const noLoadingAfter = screen.queryByText('加载中...') === null
    const formAfter = screen.getByPlaceholderText('请说明加价理由/费用依据').value === '更换琴桥' &&
      screen.getByPlaceholderText('全量，如 250').value === '250' &&
      screen.getByPlaceholderText('全量，如 30').value === '30'
    const countOk = state.gets === 2
    emit(`H5_ADJUST_SILENT_REFRESH=${bit(noLoadingAfter && formAfter && countOk)}`)
    emit(`H5_RESHOW_GET_COUNT=${state.gets}`)
    expect(noLoadingAfter).toBe(true)
    expect(formAfter).toBe(true)
    expect(state.gets).toBe(2)
  })

  it('刷新在途禁用陈旧拒绝报价，刷新 accepted 后旧按钮消失、去支付可见', async () => {
    vi.spyOn(dialog, 'alert').mockResolvedValue(undefined)
    setToken(customerToken())
    const state = installFetch()
    state.repair = baseRepair({ status: 'pending_payment', quote_status: 'pending' })
    renderDetail()

    await screen.findByText('拒绝报价', {}, { timeout: 5000 })
    await waitFor(() => { expect(state.gets).toBe(1) }, { timeout: 5000 })

    state.deferNextGet = true
    await fireVisibilityChange()
    await waitFor(() => { expect(state.gets).toBe(2) }, { timeout: 5000 })

    const noLoading = screen.queryByText('加载中...') === null
    const rejectBtn = screen.getByText('拒绝报价')
    const disabledInFlight = rejectBtn.disabled === true
    fireEvent.click(rejectBtn)
    await new Promise((resolve) => { setTimeout(resolve, 10) })
    const overlayNotOpened = screen.queryByText('请选择拒绝原因') === null
    const noPosts = state.declinePosts.length === 0
    emit(`H5_STALE_REJECT_DISABLED=${bit(noLoading && disabledInFlight && overlayNotOpened && noPosts)}`)
    expect(noLoading).toBe(true)
    expect(disabledInFlight).toBe(true)
    expect(overlayNotOpened).toBe(true)
    expect(noPosts).toBe(true)

    await resolveDeferred(state, (s) => { s.repair = { ...s.repair, quote_status: 'accepted' } })
    await waitFor(() => {
      expect(screen.queryByText('拒绝报价')).toBeNull()
      expect(screen.queryByText(/去支付/)).toBeTruthy()
    }, { timeout: 5000 })
    emit(`H5_STALE_REJECT_GONE=${bit(screen.queryByText('拒绝报价') === null)}`)
    emit(`H5_ACCEPTED_PAY_VISIBLE=${bit(!!screen.queryByText(/去支付/))}`)
    expect(screen.queryByText('拒绝报价')).toBeNull()
    expect(screen.queryByText(/去支付/)).toBeTruthy()
  })

  it('拒绝报价弹层备注保留', async () => {
    vi.spyOn(dialog, 'alert').mockResolvedValue(undefined)
    setToken(customerToken())
    const state = installFetch()
    state.repair = baseRepair({ status: 'pending_payment', quote_status: 'pending' })
    renderDetail()

    await screen.findByText('拒绝报价', {}, { timeout: 5000 })
    fireEvent.click(screen.getByText('拒绝报价'))
    await screen.findByText('请选择拒绝原因', {}, { timeout: 5000 })
    fireEvent.click(screen.getByText('太贵了'))
    const note = screen.getByPlaceholderText('补充说明（可选）')
    fireEvent.input(note, { target: { value: '太贵了-备注' } })

    state.deferNextGet = true
    await fireVisibilityChange()
    await waitFor(() => { expect(state.gets).toBe(2) }, { timeout: 5000 })
    const noLoadingInFlight = screen.queryByText('加载中...') === null
    const noteInFlight = screen.getByPlaceholderText('补充说明（可选）').value === '太贵了-备注'
    await resolveDeferred(state)
    await waitFor(() => { expect(state.resolveDeferred).not.toBeNull() }, { timeout: 5000 })
    const noteAfter = noLoadingInFlight && noteInFlight &&
      screen.getByPlaceholderText('补充说明（可选）').value === '太贵了-备注'
    emit(`H5_DECLINE_NOTE_PRESERVED=${bit(noteAfter)}`)
    expect(noteAfter).toBe(true)
  })

  it('维修师报价表单保留（pageshow persisted）', async () => {
    vi.spyOn(dialog, 'alert').mockResolvedValue(undefined)
    setToken(makeToken())
    const state = installFetch()
    state.repair = baseRepair({
      status: 'pending_quote',
      quote_status: 'pending',
      technician_id: 'tech-1',
    })
    renderDetail()

    await screen.findByText('维修师报价', {}, { timeout: 5000 })
    const repairInput = screen.getByPlaceholderText('如 200')
    const materialInput = screen.getByPlaceholderText('如 30')
    const logiInput = screen.getByPlaceholderText('如 50')
    fireEvent.input(repairInput, { target: { value: '300' } })
    fireEvent.input(materialInput, { target: { value: '40' } })
    fireEvent.input(logiInput, { target: { value: '50' } })

    state.deferNextGet = true
    await firePageShowPersisted()
    await waitFor(() => { expect(state.gets).toBe(2) }, { timeout: 5000 })
    const noLoadingInFlight = screen.queryByText('加载中...') === null
    const formInFlight = screen.getByPlaceholderText('如 200').value === '300' &&
      screen.getByPlaceholderText('如 30').value === '40' &&
      screen.getByPlaceholderText('如 50').value === '50'
    await resolveDeferred(state)
    await waitFor(() => { expect(state.gets).toBe(2) }, { timeout: 5000 })
    const formAfter = noLoadingInFlight && formInFlight &&
      screen.getByPlaceholderText('如 200').value === '300' &&
      screen.getByPlaceholderText('如 30').value === '40' &&
      screen.getByPlaceholderText('如 50').value === '50'
    emit(`H5_QUOTE_FORM_PRESERVED=${bit(formAfter)}`)
    expect(formAfter).toBe(true)
  })

  it('评价草稿保留', async () => {
    vi.spyOn(dialog, 'alert').mockResolvedValue(undefined)
    setToken(customerToken())
    const state = installFetch()
    state.repair = baseRepair({ status: 'closed', quote_status: 'accepted' })
    state.timeline = [{ id: 't1', record_type: 'settled' }]
    state.review = null
    renderDetail()

    await screen.findByText('评价本次维修服务', {}, { timeout: 5000 })
    const msg = screen.getByPlaceholderText('留言（可选）')
    fireEvent.input(msg, { target: { value: '服务很好' } })

    state.deferNextGet = true
    await fireVisibilityChange()
    await waitFor(() => { expect(state.gets).toBe(2) }, { timeout: 5000 })
    const noLoadingInFlight = screen.queryByText('加载中...') === null
    const draftInFlight = screen.getByPlaceholderText('留言（可选）').value === '服务很好'
    await resolveDeferred(state)
    await waitFor(() => { expect(state.resolveDeferred).not.toBeNull() }, { timeout: 5000 })
    const draftAfter = noLoadingInFlight && draftInFlight &&
      screen.getByPlaceholderText('留言（可选）').value === '服务很好'
    emit(`H5_REVIEW_DRAFT_PRESERVED=${bit(draftAfter)}`)
    expect(draftAfter).toBe(true)
  })
})
