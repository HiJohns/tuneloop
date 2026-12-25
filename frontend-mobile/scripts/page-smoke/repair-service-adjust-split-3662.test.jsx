// #3662：维修服务加价表单拆分「加工时费」与「物料费」。
// 覆盖：共享表单拆分字段/实时总价/payload 校验；用户详情拆分展示与历史兼容；可证伪负例。
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, cleanup, fireEvent, waitFor, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import RepairServiceAdjustForm from '../../src/components/RepairServiceAdjustForm'
import RepairServiceDetail from '../../src/pages/RepairServiceDetail'
import MyRepairs from '../../src/pages/MyRepairs'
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

describe('TECH 拆分加价表单', () => {
  it('展示工时费/物料费/实时新总价并提交拆分 payload；必选缺工时费被阻塞且合法提交含 incurred', async () => {
    const calls = []
    const fetchMock = vi.fn(async (input, init) => {
      calls.push({ url: String(input), method: String(init?.method || 'GET'), body: init?.body })
      return ok({ payable_cents: 10000 })
    })
    vi.stubGlobal('fetch', fetchMock)
    const alertSpy = vi.spyOn(dialog, 'alert').mockImplementation(() => {})

    // --- 可选增项：字段可见 + 实时总价 ---
    render(<RepairServiceAdjustForm serviceId="svc-split-opt" />)
    const fieldsVisible = !!screen.queryByText('新工时费（全量，含原价）') &&
      !!screen.queryByText('新物料费（全量，含原价，可空）') &&
      !!screen.queryByText('新总价（全量）') &&
      !!screen.queryByPlaceholderText('全量，如 250') &&
      !!screen.queryByPlaceholderText('全量，如 30')
    emit(`TECH_SPLIT_FIELDS_VISIBLE=${bit(fieldsVisible)}`)
    expect(fieldsVisible).toBe(true)

    fireEvent.click(screen.getByText('可选增项'))
    fireEvent.input(screen.getByPlaceholderText('请说明加价理由/费用依据'), { target: { value: '更换琴桥' } })
    fireEvent.input(screen.getByPlaceholderText('全量，如 250'), { target: { value: '250' } })
    fireEvent.input(screen.getByPlaceholderText('全量，如 30'), { target: { value: '100' } })
    const totalDisplayed = (document.body.textContent || '').includes('¥350.00')
    emit(`TECH_SPLIT_TOTAL_DISPLAY=${bit(totalDisplayed)}`)
    expect(totalDisplayed).toBe(true)

    fireEvent.click(screen.getByText('提交加价申请'))
    await waitFor(() => { expect(calls.length).toBeGreaterThanOrEqual(1) }, { timeout: 5000 })
    const optBody = JSON.parse(calls[0].body)
    const optPayloadOk = calls[0].url.includes('/repair-services/svc-split-opt/adjust') &&
      optBody.new_quote_cents === 35000 &&
      optBody.adjust_labor_cents === 25000 &&
      optBody.adjust_material_cents === 10000 &&
      optBody.adjust_type === 'optional' &&
      optBody.adjust_note === '更换琴桥' &&
      optBody.incurred_cents === undefined
    emit(`TECH_SPLIT_OPTIONAL_PAYLOAD=${bit(optPayloadOk)}`)
    expect(optPayloadOk).toBe(true)
    cleanup()

    // --- 必选加价：缺工时费阻塞；合法提交 ---
    calls.length = 0
    alertSpy.mockClear()
    render(<RepairServiceAdjustForm serviceId="svc-split-man" />)
    fireEvent.click(screen.getByText('必选加价'))
    await waitFor(() => { expect(!!screen.queryByPlaceholderText('如 50')).toBe(true) }, { timeout: 5000 })
    fireEvent.input(screen.getByPlaceholderText('请说明加价理由/费用依据'), { target: { value: '主板损坏' } })
    fireEvent.input(screen.getByPlaceholderText('全量，如 30'), { target: { value: '100' } })
    fireEvent.click(screen.getByText('提交加价申请'))
    await waitFor(() => { expect(alertSpy).toHaveBeenCalled() }, { timeout: 5000 })
    const blocked = calls.length === 0 &&
      alertSpy.mock.calls.some((args) => String(args[0] || '').includes('请填写正确的工时费'))
    emit(`TECH_SPLIT_MANDATORY_VALIDATION=${bit(blocked)}`)
    expect(blocked).toBe(true)

    alertSpy.mockClear()
    fireEvent.input(screen.getByPlaceholderText('全量，如 250'), { target: { value: '250' } })
    fireEvent.input(screen.getByPlaceholderText('如 50'), { target: { value: '50' } })
    fireEvent.click(screen.getByText('提交加价申请'))
    await waitFor(() => { expect(calls.length).toBeGreaterThanOrEqual(1) }, { timeout: 5000 })
    const manBody = JSON.parse(calls[0].body)
    const manPayloadOk = calls[0].url.includes('/repair-services/svc-split-man/adjust') &&
      manBody.new_quote_cents === 35000 &&
      manBody.adjust_labor_cents === 25000 &&
      manBody.adjust_material_cents === 10000 &&
      manBody.adjust_type === 'mandatory' &&
      manBody.adjust_note === '主板损坏' &&
      manBody.incurred_cents === 5000
    emit(`TECH_SPLIT_MANDATORY_PAYLOAD=${bit(manPayloadOk)}`)
    expect(manPayloadOk).toBe(true)
  })
})

describe('USER 详情页拆分加价展示与历史兼容', () => {
  const REPAIR_ID = 'repair-3662-user'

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

  const mockDetailFetch = (initialRepair) => {
    const state = { repair: { ...initialRepair }, gets: 0 }
    const fetchMock = vi.fn(async (input, init) => {
      const url = String(input)
      const method = String(init?.method || 'GET').toUpperCase()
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

  const splitBase = {
    id: REPAIR_ID, repair_code: 'R3662U', description: '钢琴维修',
    status: 'adjust_pending', adjust_type: 'mandatory', adjust_note: '主板损坏',
    quote_repair_cents: 20000, quote_material_cents: 5000, quote_logistics_cents: 5000,
    adjust_labor_cents: 25000, adjust_material_cents: 10000, adjusted_quote_cents: 35000,
    incurred_repair_cents: 6000, quote_status: 'pending',
  }

  it('拆分夹具展示加价后工时费/物料费/新总价与补差 ¥100.00', async () => {
    setCustomerToken()
    mockDetailFetch({ ...splitBase })
    vi.spyOn(dialog, 'alert').mockImplementation(() => {})
    renderDetail()
    await screen.findByText('维修师发起加价', {}, { timeout: 5000 })
    const text = document.body.textContent || ''
    const breakdownOk = text.includes('加价后工时费') && text.includes('加价后物料费') &&
      text.includes('加价后物流费') && text.includes('¥50.00') &&
      text.includes('新总价') && text.includes('¥250.00') && text.includes('¥100.00') &&
      text.includes('¥400.00')
    emit(`USER_SPLIT_BREAKDOWN_VISIBLE=${bit(breakdownOk)}`)
    expect(breakdownOk).toBe(true)

    const diffLabel = screen.getByText('继续需补差价')
    const diffParentText = diffLabel.parentElement ? diffLabel.parentElement.textContent || '' : ''
    const diffOk = diffParentText.includes('¥100.00')
    emit(`USER_SPLIT_DIFF_FROM_TOTAL=${bit(diffOk)}`)
    expect(diffOk).toBe(true)
  })

  it('历史夹具（无 split 字段）保留旧标签与补差 ¥100.00', async () => {
    setCustomerToken()
    mockDetailFetch({
      id: REPAIR_ID, repair_code: 'R3662L', description: '钢琴维修',
      status: 'adjust_pending', adjust_type: 'mandatory', adjust_note: '主板损坏',
      quote_repair_cents: 20000, quote_material_cents: 0, quote_logistics_cents: 5000,
      adjusted_quote_cents: 30000, incurred_repair_cents: 5000, quote_status: 'pending',
    })
    vi.spyOn(dialog, 'alert').mockImplementation(() => {})
    renderDetail()
    await screen.findByText('维修师发起加价', {}, { timeout: 5000 })
    const text = document.body.textContent || ''
    const diffLabel = screen.getByText('继续需补差价')
    const diffParentText = diffLabel.parentElement ? diffLabel.parentElement.textContent || '' : ''
    const legacyOk = text.includes('新修理费总价') && text.includes('加价后修理费') &&
      !text.includes('加价后工时费') && !text.includes('加价后物料费') &&
      diffParentText.includes('¥100.00')
    emit(`USER_SPLIT_LEGACY_COMPAT=${bit(legacyOk)}`)
    expect(legacyOk).toBe(true)
  })
})

function formatYuan(cents) {
  return (Number(cents || 0) / 100).toFixed(2)
}

describe('MYREPAIRS 我的维修服务列表待补差价（Rev 2 同源公式）', () => {
  const mockMyRepairsFetch = (services) => {
    const fetchMock = vi.fn(async (input) => {
      const url = String(input)
      if (url.includes('/user/repair-services')) return ok({ list: services, total: services.length })
      if (url.includes('/repair-requests')) return ok({ list: [] })
      return ok({ list: [] })
    })
    vi.stubGlobal('fetch', fetchMock)
  }

  const renderMyRepairs = () => {
    window.history.replaceState({}, '', '/my-repairs')
    return render(
      <MemoryRouter initialEntries={['/my-repairs']}>
        <Routes>
          <Route path="/my-repairs" element={<MyRepairs />} />
        </Routes>
      </MemoryRouter>
    )
  }

  const splitService = {
    id: 'rs-3662-list-split', repair_code: 'R3662LS', status: 'adjust_pending',
    description: '钢琴维修', quote_repair_cents: 20000, quote_material_cents: 5000,
    adjust_labor_cents: 25000, adjust_material_cents: 10000, adjusted_quote_cents: 35000,
    incurred_repair_cents: 6000, adjust_type: 'mandatory',
  }

  const legacyService = {
    id: 'rs-3662-list-legacy', repair_code: 'R3662LL', status: 'adjust_pending',
    description: '钢琴维修', quote_repair_cents: 20000, quote_material_cents: 5000,
    adjusted_quote_cents: 30000, incurred_repair_cents: 5000, adjust_type: 'mandatory',
  }

  it('拆分夹具显示待补差价 ¥100.00 且不出现旧公式 ¥150.00；历史夹具保持 ¥100.00', async () => {
    setCustomerToken()
    mockMyRepairsFetch([{ ...splitService }])
    renderMyRepairs()
    await waitFor(() => { expect(document.body.textContent || '').toContain('R3662LS') }, { timeout: 5000 })
    const splitText = document.body.textContent || ''
    const splitOk = splitText.includes('待决定：继续需补差价 ¥100.00') && !splitText.includes('¥150.00')
    emit(`MYREPAIRS_SPLIT_DIFF_FROM_TOTAL=${bit(splitOk)}`)
    expect(splitOk).toBe(true)

    // 可证伪负例：旧公式对拆分夹具得 ¥150.00，与渲染结果不一致
    const naiveDiff = (splitService.adjusted_quote_cents || 0) - (splitService.quote_repair_cents || 0)
    const naiveText = `待决定：继续需补差价 ¥${formatYuan(naiveDiff)}`
    const redOk = naiveText.includes('¥150.00') && !splitText.includes(naiveText)
    emit(`MYREPAIRS_SPLIT_NEGATIVE_RED=${bit(redOk)}`)
    expect(redOk).toBe(true)
    cleanup()

    setCustomerToken()
    mockMyRepairsFetch([{ ...legacyService }])
    renderMyRepairs()
    await waitFor(() => { expect(document.body.textContent || '').toContain('R3662LL') }, { timeout: 5000 })
    const legacyText = document.body.textContent || ''
    const legacyOk = legacyText.includes('待决定：继续需补差价 ¥100.00')
    emit(`MYREPAIRS_LEGACY_COMPAT=${bit(legacyOk)}`)
    expect(legacyOk).toBe(true)
  })
})

describe('负例：旧 payload 缺拆分字段可判红', () => {
  it('NaiveSplitForm 只提交旧字段，在新拆分断言下判红', async () => {
    const bodies = []
    const fetchMock = vi.fn(async (input, init) => {
      bodies.push(JSON.parse(init?.body))
      return ok({ payable_cents: 10000 })
    })
    vi.stubGlobal('fetch', fetchMock)
    vi.spyOn(dialog, 'alert').mockImplementation(() => {})
    function NaiveSplitForm() {
      const submit = async () => {
        const res = await fetch('http://localhost/api/repair-services/x/adjust', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            new_quote_cents: 35000,
            adjust_type: 'mandatory',
            adjust_note: '主板损坏',
            incurred_cents: 6000,
          }),
        })
        await res.json()
      }
      return <button onClick={submit}>旧字段提交</button>
    }
    render(<NaiveSplitForm />)
    fireEvent.click(screen.getByText('旧字段提交'))
    await waitFor(() => { expect(bodies.length).toBe(1) }, { timeout: 5000 })
    const body = bodies[0]
    const matchesSplitContract = body.new_quote_cents === 35000 &&
      body.adjust_labor_cents === 25000 && body.adjust_material_cents === 10000
    const redOk = !matchesSplitContract
    emit(`SPLIT_UI_NEGATIVE_RED=${bit(redOk)}`)
    expect(redOk).toBe(true)
  })
})
