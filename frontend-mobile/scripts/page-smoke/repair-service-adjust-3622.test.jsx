// #3622：维修服务加价区分必选加价（mandatory）与可选增项（optional）。
// 覆盖：共享表单类型/说明/必选工时费校验与 payload；工作台 repairing/adjust_pending 卡片；
// 用户详情 optional/mandatory 响应卡与拒绝流转；可证伪旧双字段负例。
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, cleanup, fireEvent, waitFor, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation } from 'react-router-dom'
import RepairServiceAdjustForm from '../../src/components/RepairServiceAdjustForm'
import TechRepairSections from '../../src/components/TechRepairSections'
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

const setCustomerToken = () => {
  window.localStorage.setItem('token', customerToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

afterEach(() => {
  cleanup()
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
})

describe('TECH 共享加价表单', () => {
  it('类型/说明可见、可选隐藏工时费并提交正确 payload、必选 0 工时被阻塞且合法提交含类型/工时费', async () => {
    const calls = []
    const fetchMock = vi.fn(async (input, init) => {
      calls.push({ url: String(input), method: String(init?.method || 'GET'), body: init?.body })
      return ok({ payable_cents: 10000 })
    })
    vi.stubGlobal('fetch', fetchMock)
    const alertSpy = vi.spyOn(dialog, 'alert').mockImplementation(() => {})

    // --- 可选增项 ---
    render(<RepairServiceAdjustForm serviceId="svc-opt" />)
    const typeNoteVisible = !!screen.queryByText('必选加价') &&
      !!screen.queryByText('可选增项') &&
      !!screen.queryByPlaceholderText('请说明加价理由/费用依据')
    emit(`TECH_FORM_TYPE_NOTE_VISIBLE=${bit(typeNoteVisible)}`)
    expect(typeNoteVisible).toBe(true)

    fireEvent.click(screen.getByText('可选增项'))
    const incurredHidden = !screen.queryByPlaceholderText('如 50')
    emit(`TECH_OPTIONAL_HIDES_INCURRED=${bit(incurredHidden)}`)
    expect(incurredHidden).toBe(true)

    const noteInput = screen.getByPlaceholderText('请说明加价理由/费用依据')
    fireEvent.input(noteInput, { target: { value: '更换琴桥' } })
    fireEvent.input(screen.getByPlaceholderText('全量，如 250'), { target: { value: '300' } })
    fireEvent.click(screen.getByText('提交加价申请'))
    await waitFor(() => { expect(calls.length).toBeGreaterThanOrEqual(1) }, { timeout: 5000 })
    const optBody = JSON.parse(calls[0].body)
    const optPayloadOk = calls[0].url.includes('/repair-services/svc-opt/adjust') &&
      optBody.adjust_type === 'optional' &&
      optBody.adjust_note === '更换琴桥' &&
      optBody.new_quote_cents === 30000 &&
      optBody.adjust_labor_cents === 30000 &&
      optBody.adjust_material_cents === 0 &&
      (optBody.incurred_cents === undefined || optBody.incurred_cents === 0)
    emit(`TECH_OPTIONAL_PAYLOAD_OK=${bit(optPayloadOk)}`)
    expect(optPayloadOk).toBe(true)
    cleanup()

    // --- 必选加价 ---
    calls.length = 0
    alertSpy.mockClear()
    render(<RepairServiceAdjustForm serviceId="svc-man" />)
    fireEvent.click(screen.getByText('必选加价'))
    await waitFor(() => { expect(!!screen.queryByPlaceholderText('如 50')).toBe(true) }, { timeout: 5000 })
    fireEvent.input(screen.getByPlaceholderText('请说明加价理由/费用依据'), { target: { value: '主板损坏' } })
    fireEvent.input(screen.getByPlaceholderText('全量，如 250'), { target: { value: '300' } })
    fireEvent.click(screen.getByText('提交加价申请'))
    await waitFor(() => { expect(alertSpy).toHaveBeenCalled() }, { timeout: 5000 })
    const blocked = calls.length === 0 &&
      alertSpy.mock.calls.some((args) => String(args[0] || '').includes('已产生检测/前置工时费'))
    emit(`TECH_MANDATORY_REQUIRES_INCURRED=${bit(blocked)}`)
    expect(blocked).toBe(true)

    alertSpy.mockClear()
    fireEvent.input(screen.getByPlaceholderText('如 50'), { target: { value: '50' } })
    fireEvent.click(screen.getByText('提交加价申请'))
    await waitFor(() => { expect(calls.length).toBeGreaterThanOrEqual(1) }, { timeout: 5000 })
    const manBody = JSON.parse(calls[0].body)
    const manPayloadOk = calls[0].url.includes('/repair-services/svc-man/adjust') &&
      manBody.adjust_type === 'mandatory' &&
      manBody.adjust_note === '主板损坏' &&
      manBody.new_quote_cents === 30000 &&
      manBody.adjust_labor_cents === 30000 &&
      manBody.adjust_material_cents === 0 &&
      manBody.incurred_cents === 5000
    emit(`TECH_MANDATORY_PAYLOAD_OK=${bit(manPayloadOk)}`)
    expect(manPayloadOk).toBe(true)
  })
})

describe('WORKBENCH 工作台加价入口与类型提示', () => {
  it('repairing 卡片点击「发起加价」出现表单；adjust_pending 提示含类型', async () => {
    const repairing = {
      id: 'r-working-1', repair_code: 'R3622A', status: 'repairing',
      quote_repair_cents: 20000, quote_logistics_cents: 5000, adjusted_quote_cents: null,
      user_name: '顾客甲', created_at: '2026-12-18T10:00:00Z',
    }
    const pending = {
      id: 'r-working-2', repair_code: 'R3622B', status: 'adjust_pending',
      adjust_type: 'mandatory', adjust_note: '主板损坏',
      quote_repair_cents: 20000, quote_logistics_cents: 5000, adjusted_quote_cents: 30000,
      user_name: '顾客乙', created_at: '2026-12-18T10:00:00Z',
    }
    const fetchMock = vi.fn(async (input) => {
      const url = String(input)
      if (url.includes('/repair-services?')) {
        if (url.includes('status=pending_repair,repairing,adjust_pending')) {
          return ok({ list: [repairing, pending], total: 2 })
        }
        return ok({ list: [], total: 0 })
      }
      return ok({ list: [] })
    })
    vi.stubGlobal('fetch', fetchMock)
    vi.spyOn(dialog, 'alert').mockImplementation(() => {})
    render(<TechRepairSections />)

    const toggleBtn = await screen.findByText('发起加价', {}, { timeout: 5000 })
    fireEvent.click(toggleBtn)
    const panelReachable = !!(await screen.findByText('加价类型（必选）', {}, { timeout: 5000 }))
    emit(`WORKBENCH_ADJUST_PANEL_REACHABLE=${bit(panelReachable)}`)
    expect(panelReachable).toBe(true)

    const pendingHint = screen.getByText((content) => content.includes('加价待用户确认（必选加价）'))
    const hintTypeOk = !!pendingHint
    emit(`WORKBENCH_PENDING_HINT_TYPE=${bit(hintTypeOk)}`)
    expect(hintTypeOk).toBe(true)
  })
})

describe('USER 详情页加价响应卡', () => {
  const REPAIR_ID = 'repair-3622-user'
  const landing = { path: '' }

  const LocationProbe = () => {
    const loc = useLocation()
    landing.path = loc.pathname
    return null
  }

  const renderDetail = () => {
    landing.path = '/repair-service-detail'
    window.history.replaceState({}, '', `/repair-service-detail?order_id=${REPAIR_ID}`)
    return render(
      <MemoryRouter initialEntries={[`/repair-service-detail?order_id=${REPAIR_ID}`]}>
        <Routes>
          <Route path="/repair-service-detail" element={<><LocationProbe /><RepairServiceDetail /></>} />
          <Route path="/my-repairs" element={<LocationProbe />} />
        </Routes>
      </MemoryRouter>
    )
  }

  const mockDetailFetch = (initialRepair) => {
    const state = { repair: { ...initialRepair }, declinePosts: [], gets: 0 }
    const fetchMock = vi.fn(async (input, init) => {
      const url = String(input)
      const method = String(init?.method || 'GET').toUpperCase()
      if (url.includes(`/user/repair-services/${REPAIR_ID}/adjust/decline`) && method === 'POST') {
        state.declinePosts.push(url)
        const isOptional = state.repair.adjust_type === 'optional'
        state.repair = {
          ...state.repair,
          status: isOptional ? 'repairing' : 'done_repair',
          quote_status: 'declined',
        }
        return ok({ id: REPAIR_ID, status: state.repair.status, action: isOptional ? 'continue' : 'stopped' })
      }
      if (url.endsWith(`/user/repair-services/${REPAIR_ID}`) && method === 'GET') {
        state.gets += 1
        return ok({
          repair: state.repair,
          logistics_fees: [],
          timeline: [],
          payments: { made_cents: 25000, pending_shortfall_cents: 0, refund_cents: 0, records: [] },
        })
      }
      return ok({ list: [] })
    })
    vi.stubGlobal('fetch', fetchMock)
    return state
  }

  const baseRepair = {
    id: REPAIR_ID, repair_code: 'R3622U', description: '钢琴维修',
    quote_repair_cents: 20000, quote_logistics_cents: 5000, quote_status: 'pending',
    adjusted_quote_cents: 30000, quote_material_cents: 0,
  }

  it('optional：展示类型/说明/继续基础维修说明与拒绝按钮文案，拒绝后回到 repairing', async () => {
    setCustomerToken()
    const state = mockDetailFetch({
      ...baseRepair, status: 'adjust_pending', adjust_type: 'optional',
      adjust_note: '更换琴桥', incurred_repair_cents: null,
    })
    vi.spyOn(dialog, 'alert').mockImplementation(() => {})
    renderDetail()
    await screen.findByText('维修师发起加价', {}, { timeout: 5000 })
    const text = document.body.textContent || ''
    const cardOk = text.includes('可选增项') && text.includes('更换琴桥') && text.includes('继续按原报价完成基础维修')
    emit(`USER_OPTIONAL_CARD_TYPE_NOTE=${bit(cardOk)}`)
    expect(cardOk).toBe(true)

    const declineLabel = '不继续增项，继续原报价维修'
    const labelOk = !!screen.queryByText(declineLabel)
    emit(`USER_OPTIONAL_DECLINE_LABEL=${bit(labelOk)}`)
    expect(labelOk).toBe(true)

    fireEvent.click(screen.getByText(declineLabel))
    await waitFor(() => {
      expect(state.declinePosts.length).toBe(1)
      expect((document.body.textContent || '').includes('维修进行中')).toBe(true)
    }, { timeout: 5000 })
    const repairingOk = state.repair.status === 'repairing' && state.gets >= 2
    emit(`USER_OPTIONAL_DECLINE_REPAIRING=${bit(repairingOk)}`)
    expect(repairingOk).toBe(true)
  })

  it('mandatory：展示类型/说明/已产生工时费 ¥50.00 与拒绝按钮文案，拒绝后 done_repair', async () => {
    setCustomerToken()
    const state = mockDetailFetch({
      ...baseRepair, status: 'adjust_pending', adjust_type: 'mandatory',
      adjust_note: '主板损坏', incurred_repair_cents: 5000,
    })
    vi.spyOn(dialog, 'alert').mockResolvedValue(undefined)
    renderDetail()
    await screen.findByText('维修师发起加价', {}, { timeout: 5000 })
    const text = document.body.textContent || ''
    const cardOk = text.includes('必选加价') && text.includes('主板损坏') &&
      text.includes('已产生检测/前置工时费') && text.includes('¥50.00')
    emit(`USER_MANDATORY_CARD_INCURRED=${bit(cardOk)}`)
    expect(cardOk).toBe(true)

    const declineLabel = '拒绝加价，终止维修并安排发回'
    const labelOk = !!screen.queryByText(declineLabel)
    emit(`USER_MANDATORY_DECLINE_LABEL=${bit(labelOk)}`)
    expect(labelOk).toBe(true)

    fireEvent.click(screen.getByText(declineLabel))
    await waitFor(() => {
      expect(state.declinePosts.length).toBe(1)
      expect(landing.path).toBe('/my-repairs')
    }, { timeout: 5000 })
    const doneOk = state.repair.status === 'done_repair' && landing.path === '/my-repairs'
    emit(`USER_MANDATORY_DECLINE_DONE_REPAIR=${bit(doneOk)}`)
    expect(doneOk).toBe(true)
  })
})

describe('负例：旧双字段表单缺 adjust_type 可判红', () => {
  it('NaiveLegacyAdjustForm 只提交旧双字段，缺 adjust_type', async () => {
    const bodies = []
    const fetchMock = vi.fn(async (input, init) => {
      bodies.push(JSON.parse(init?.body))
      return ok({ payable_cents: 10000 })
    })
    vi.stubGlobal('fetch', fetchMock)
    vi.spyOn(dialog, 'alert').mockImplementation(() => {})
    function NaiveLegacyAdjustForm() {
      const submit = async () => {
        const res = await fetch('http://localhost/api/repair-services/x/adjust', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ new_quote_cents: 30000, incurred_cents: 5000 }),
        })
        await res.json()
      }
      return (
        <button onClick={submit}>旧表单提交</button>
      )
    }
    render(<NaiveLegacyAdjustForm />)
    fireEvent.click(screen.getByText('旧表单提交'))
    await waitFor(() => { expect(bodies.length).toBe(1) }, { timeout: 5000 })
    const naiveHasType = Object.prototype.hasOwnProperty.call(bodies[0], 'adjust_type')
    const redOk = !naiveHasType
    emit(`ADJ_NEGATIVE_RED=${bit(redOk)}`)
    expect(redOk).toBe(true)
  })
})
