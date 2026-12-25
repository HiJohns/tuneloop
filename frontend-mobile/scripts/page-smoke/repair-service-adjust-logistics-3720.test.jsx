// #3720：维修服务加价支持修改物流费（共享表单物流费输入/预填/基准/全量总价/校验/payload）；
// 详情费用明细与响应卡展示加价后物流费/全量新总价/补差；MyRepairs 列表补差同源；含回落与负例。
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

describe('FORM 新物流费输入/预填/基准/全量总价/校验/payload', () => {
  it('预填与基准、低于基准禁用且无请求、非法物流拦截、合法总价与 payload、单项低提示', async () => {
    const calls = []
    const fetchMock = vi.fn(async (input, init) => {
      calls.push({ url: String(input), method: String(init?.method || 'GET'), body: init?.body })
      return ok({ payable_cents: 11000 })
    })
    vi.stubGlobal('fetch', fetchMock)
    const alertSpy = vi.spyOn(dialog, 'alert').mockImplementation(() => {})

    render(
      <RepairServiceAdjustForm
        serviceId="svc-3720"
        baseLaborCents={20000}
        baseMaterialCents={3000}
        baseLogisticsCents={5000}
      />
    )

    const baseLine = !!screen.queryByText('原报价：工时费 ¥200.00 + 物料费 ¥30.00 + 物流费 ¥50.00 = ¥280.00')
    const logisticsLabel = !!screen.queryByText('新物流费（全量，含原预估）')
    const logisticsInput = screen.getByPlaceholderText('全量，如 50')
    const prefilled = logisticsInput.value === '50.00'
    const prefillOk = baseLine && logisticsLabel && prefilled
    emit(`UI_LOGISTICS_FIELD_PREFILL=${bit(prefillOk)}`)
    expect(prefillOk).toBe(true)

    // 低基准：工时 200 + 物料 30 + 物流 20 = 250 < 280，红字 + 按钮禁用 + 点击无请求。
    fireEvent.click(screen.getByText('可选增项'))
    fireEvent.input(screen.getByPlaceholderText('请说明加价理由/费用依据'), { target: { value: '调整物流' } })
    fireEvent.input(screen.getByPlaceholderText('全量，如 250'), { target: { value: '200' } })
    fireEvent.input(screen.getByPlaceholderText('全量，如 30'), { target: { value: '30' } })
    fireEvent.input(logisticsInput, { target: { value: '20' } })
    await waitFor(() => {
      expect(!!screen.queryByText('新总价不能低于原报价合计（¥280.00）')).toBe(true)
    }, { timeout: 5000 })
    const submitBtn = screen.getByText('提交加价申请')
    const disabled = submitBtn.disabled === true
    fireEvent.click(submitBtn)
    const belowBlocked = disabled && calls.length === 0
    emit(`UI_LOGISTICS_BELOW_BLOCKED=${bit(belowBlocked)}`)
    expect(belowBlocked).toBe(true)

    // 负例：naive 只比修理费+物料费（20000+3000 >= 20000+3000 为 true）会放过，而真实表单被禁。
    const naiveCheckPasses = 20000 + 3000 >= 20000 + 3000
    emit(`UI_LOGISTICS_NEGATIVE_RED=${bit(naiveCheckPasses && belowBlocked)}`)
    expect(naiveCheckPasses && belowBlocked).toBe(true)

    // 非法物流：清空 → 提交 alert 请填写正确的物流费，无请求。
    fireEvent.input(screen.getByPlaceholderText('全量，如 250'), { target: { value: '300' } })
    fireEvent.input(screen.getByPlaceholderText('全量，如 30'), { target: { value: '100' } })
    fireEvent.input(logisticsInput, { target: { value: '' } })
    await waitFor(() => { expect(screen.getByText('提交加价申请').disabled !== true).toBe(true) }, { timeout: 5000 })
    alertSpy.mockClear()
    fireEvent.click(screen.getByText('提交加价申请'))
    await waitFor(() => { expect(alertSpy).toHaveBeenCalled() }, { timeout: 5000 })
    const emptyBlocked = calls.length === 0 &&
      alertSpy.mock.calls.some((args) => String(args[0] || '').includes('请填写正确的物流费'))

    // 非法物流：-1 → 同样拦截。
    fireEvent.input(logisticsInput, { target: { value: '-1' } })
    alertSpy.mockClear()
    fireEvent.click(screen.getByText('提交加价申请'))
    await waitFor(() => { expect(alertSpy).toHaveBeenCalled() }, { timeout: 5000 })
    const negativeBlocked = calls.length === 0 &&
      alertSpy.mock.calls.some((args) => String(args[0] || '').includes('请填写正确的物流费'))
    const invalidBlocked = emptyBlocked && negativeBlocked
    emit(`UI_LOGISTICS_INVALID_BLOCKED=${bit(invalidBlocked)}`)
    expect(invalidBlocked).toBe(true)

    // 合法：工时 250 + 物料 60 + 物流 80 = 390，delta +110。
    fireEvent.input(screen.getByPlaceholderText('全量，如 250'), { target: { value: '250' } })
    fireEvent.input(screen.getByPlaceholderText('全量，如 30'), { target: { value: '60' } })
    fireEvent.input(logisticsInput, { target: { value: '80' } })
    await waitFor(() => {
      const text = document.body.textContent || ''
      expect(text.includes('新总价（全量）') && text.includes('¥390.00') &&
        text.includes('本次增加') && text.includes('+¥110.00')).toBe(true)
    }, { timeout: 5000 })
    emit('UI_LOGISTICS_TOTAL_DELTA=1')

    fireEvent.click(screen.getByText('提交加价申请'))
    await waitFor(() => { expect(calls.length).toBeGreaterThanOrEqual(1) }, { timeout: 5000 })
    const body = JSON.parse(calls[0].body)
    const payloadOk = calls[0].url.includes('/repair-services/svc-3720/adjust') &&
      body.new_quote_cents === 31000 &&
      body.adjust_labor_cents === 25000 &&
      body.adjust_material_cents === 6000 &&
      body.adjust_logistics_cents === 8000 &&
      body.adjust_type === 'optional' &&
      body.adjust_note === '调整物流' &&
      !Object.prototype.hasOwnProperty.call(body, 'incurred_cents')
    emit(`UI_LOGISTICS_PAYLOAD_OK=${bit(payloadOk)}`)
    expect(payloadOk).toBe(true)

    // 单项低于基准（总价达标）：工时 180 + 60 + 80 = 320 ≥ 280 → 工时提示且不拦截。
    fireEvent.input(screen.getByPlaceholderText('全量，如 250'), { target: { value: '180' } })
    await waitFor(() => {
      expect(!!screen.queryByText('工时费低于原报价 ¥200.00')).toBe(true)
    }, { timeout: 5000 })
    const laborHintOk = screen.getByText('提交加价申请').disabled !== true &&
      !!screen.queryByText('工时费低于原报价 ¥200.00')

    // 物流低于基准（总价达标）：工时 300 + 60 + 20 = 380 ≥ 280 → 物流提示且不拦截。
    fireEvent.input(screen.getByPlaceholderText('全量，如 250'), { target: { value: '300' } })
    fireEvent.input(logisticsInput, { target: { value: '20' } })
    await waitFor(() => {
      expect(!!screen.queryByText('物流费低于原报价 ¥50.00')).toBe(true)
    }, { timeout: 5000 })
    const logisticsHintOk = screen.getByText('提交加价申请').disabled !== true &&
      !!screen.queryByText('物流费低于原报价 ¥50.00')
    const itemHintOk = laborHintOk && logisticsHintOk
    emit(`UI_LOGISTICS_ITEM_BELOW_HINT=${bit(itemHintOk)}`)
    expect(itemHintOk).toBe(true)
  })
})

describe('DETAIL 费用明细/响应卡展示加价后物流费与全量新总价', () => {
  const REPAIR_ID = 'repair-3720-detail'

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
    const fetchMock = vi.fn(async (input, init) => {
      const url = String(input)
      const method = String(init?.method || 'GET').toUpperCase()
      if (url.endsWith(`/user/repair-services/${REPAIR_ID}`) && method === 'GET') {
        return ok({
          repair: { ...initialRepair },
          logistics_fees: [],
          timeline: [],
          payments: { made_cents: 30000, pending_shortfall_cents: 0, refund_cents: 0, records: [] },
        })
      }
      return ok({ list: [] })
    })
    vi.stubGlobal('fetch', fetchMock)
  }

  const splitBase = {
    id: REPAIR_ID, repair_code: 'R3720U', description: '钢琴维修',
    status: 'adjust_pending', adjust_type: 'mandatory', adjust_note: '调整物流',
    quote_repair_cents: 20000, quote_material_cents: 5000, quote_logistics_cents: 5000,
    adjust_labor_cents: 25000, adjust_material_cents: 10000, adjusted_quote_cents: 35000,
    incurred_repair_cents: 6000, quote_status: 'pending',
  }

  const diffOf = () => {
    const label = screen.getByText('继续需补差价')
    return label.parentElement ? label.parentElement.textContent || '' : ''
  }

  it('拆分夹具带 adjust_logistics_cents：加价后物流费 ¥80.00、新总价 ¥430.00、补差 ¥130.00', async () => {
    setCustomerToken()
    vi.spyOn(dialog, 'alert').mockImplementation(() => {})
    mockDetailFetch({ ...splitBase, adjust_logistics_cents: 8000 })
    renderDetail()
    await screen.findByText('维修师发起加价', {}, { timeout: 5000 })
    const text = document.body.textContent || ''
    const detailOk = text.includes('加价后物流费') && text.includes('¥80.00') &&
      text.includes('新总价') && text.includes('¥430.00') &&
      diffOf().includes('¥130.00')
    emit(`UI_LOGISTICS_DETAIL_DIFF=${bit(detailOk)}`)
    expect(detailOk).toBe(true)
  })

  it('回落夹具无 adjust_logistics_cents：沿用 quote_logistics 显示 ¥50.00、新总价 ¥400.00、补差 ¥100.00', async () => {
    setCustomerToken()
    vi.spyOn(dialog, 'alert').mockImplementation(() => {})
    mockDetailFetch({ ...splitBase })
    renderDetail()
    await screen.findByText('维修师发起加价', {}, { timeout: 5000 })
    const text = document.body.textContent || ''
    const fallbackOk = text.includes('加价后物流费') && text.includes('¥50.00') &&
      text.includes('¥400.00') && diffOf().includes('¥100.00')
    emit(`UI_LOGISTICS_FALLBACK=${bit(fallbackOk)}`)
    expect(fallbackOk).toBe(true)
  })

  it('历史非拆分夹具：保留新修理费总价/加价后修理费标签，不出现新标签，补差 ¥100.00', async () => {
    setCustomerToken()
    vi.spyOn(dialog, 'alert').mockImplementation(() => {})
    mockDetailFetch({
      id: REPAIR_ID, repair_code: 'R3720L', description: '钢琴维修',
      status: 'adjust_pending', adjust_type: 'mandatory', adjust_note: '历史加价',
      quote_repair_cents: 20000, quote_material_cents: 0, quote_logistics_cents: 5000,
      adjusted_quote_cents: 30000, incurred_repair_cents: 5000, quote_status: 'pending',
    })
    renderDetail()
    await screen.findByText('维修师发起加价', {}, { timeout: 5000 })
    const text = document.body.textContent || ''
    const legacyOk = text.includes('新修理费总价') && text.includes('加价后修理费') &&
      !text.includes('加价后工时费') && !text.includes('加价后物料费') && !text.includes('加价后物流费') &&
      diffOf().includes('¥100.00')
    emit(`UI_LOGISTICS_LEGACY_COMPAT=${bit(legacyOk)}`)
    expect(legacyOk).toBe(true)
  })
})

describe('MYREPAIRS 列表待补差价含有效物流费', () => {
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

  it('拆分夹具含 adjust_logistics_cents=8000：显示待补差 ¥130.00 且不含旧公式 ¥100.00', async () => {
    setCustomerToken()
    const splitService = {
      id: 'rs-3720-list-split', repair_code: 'R3720LS', status: 'adjust_pending',
      description: '钢琴维修', quote_repair_cents: 20000, quote_material_cents: 5000,
      quote_logistics_cents: 5000, adjust_labor_cents: 25000, adjust_material_cents: 10000,
      adjust_logistics_cents: 8000, adjusted_quote_cents: 35000,
      incurred_repair_cents: 6000, adjust_type: 'mandatory',
    }
    mockMyRepairsFetch([splitService])
    renderMyRepairs()
    await waitFor(() => { expect(document.body.textContent || '').toContain('R3720LS') }, { timeout: 5000 })
    const text = document.body.textContent || ''
    const listOk = text.includes('待决定：继续需补差价 ¥130.00') && !text.includes('¥100.00')
    emit(`UI_LOGISTICS_MYREPAIRS_DIFF=${bit(listOk)}`)
    expect(listOk).toBe(true)

    // 负例：naive 旧公式（adjusted_quote − quote_repair − quote_material = ¥100.00）不在页面。
    const naiveDiff = (splitService.adjusted_quote_cents || 0) -
      (splitService.quote_repair_cents || 0) - (splitService.quote_material_cents || 0)
    expect(`待决定：继续需补差价 ¥${(naiveDiff / 100).toFixed(2)}`).toBe('待决定：继续需补差价 ¥100.00')
    expect(text.includes('待决定：继续需补差价 ¥100.00')).toBe(false)
  })
})
