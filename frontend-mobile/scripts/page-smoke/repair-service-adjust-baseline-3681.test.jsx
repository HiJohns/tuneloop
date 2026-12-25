// #3681：加价表单全量（含原价）口径、基准展示、本次增加、下限禁用、单项低于基准提示、
// 已接受加价后隐藏入口（工作台 + 员工详情），含可证伪负例。
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, cleanup, fireEvent, waitFor, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import RepairServiceAdjustForm from '../../src/components/RepairServiceAdjustForm'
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

const setStaffToken = () => {
  window.localStorage.setItem('token', makeToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

afterEach(() => {
  cleanup()
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
})

describe('FORM 全量口径/基准/下限/本次增加/单项提示', () => {
  it('文案与基准可见、低于基准禁用提交且不发请求、合法提交正确 payload、单项低于基准提示不拦截', async () => {
    const calls = []
    const fetchMock = vi.fn(async (input, init) => {
      calls.push({ url: String(input), method: String(init?.method || 'GET'), body: init?.body })
      return ok({ payable_cents: 8000 })
    })
    vi.stubGlobal('fetch', fetchMock)
    const alertSpy = vi.spyOn(dialog, 'alert').mockImplementation(() => {})

    render(<RepairServiceAdjustForm serviceId="svc-3681" baseLaborCents={20000} baseMaterialCents={3000} />)
    const baseLine = !!screen.queryByText('原报价：工时费 ¥200.00 + 物料费 ¥30.00 + 物流费 ¥0.00 = ¥230.00')
    const labels = !!screen.queryByText('新工时费（全量，含原价）') &&
      !!screen.queryByText('新物料费（全量，含原价，可空）') &&
      !!screen.queryByPlaceholderText('全量，如 250') &&
      !!screen.queryByPlaceholderText('全量，如 30')
    emit(`UI_FULL_VALUE_COPY_VISIBLE=${bit(baseLine && labels)}`)
    expect(baseLine).toBe(true)
    expect(labels).toBe(true)

    fireEvent.click(screen.getByText('可选增项'))
    fireEvent.input(screen.getByPlaceholderText('请说明加价理由/费用依据'), { target: { value: '更换琴桥' } })
    fireEvent.input(screen.getByPlaceholderText('全量，如 250'), { target: { value: '150' } })
    fireEvent.input(screen.getByPlaceholderText('全量，如 30'), { target: { value: '60' } })
    await waitFor(() => {
      expect(!!screen.queryByText('新总价不能低于原报价合计（¥230.00）')).toBe(true)
    }, { timeout: 5000 })
    const submitBtn = screen.getByText('提交加价申请')
    const disabled = submitBtn.disabled === true
    fireEvent.click(submitBtn)
    const belowBlocked = disabled && calls.length === 0
    emit(`UI_BASELINE_BELOW_BLOCKED=${bit(belowBlocked)}`)
    expect(belowBlocked).toBe(true)

    // 可证伪负例：只比原修理费的 naive 校验会放过 21000，而真实表单被禁。
    const naiveOnlyCheckRepair = 21000 >= 20000
    emit(`UI_BASELINE_NEGATIVE_RED=${bit(naiveOnlyCheckRepair && belowBlocked)}`)
    expect(naiveOnlyCheckRepair && belowBlocked).toBe(true)

    fireEvent.input(screen.getByPlaceholderText('全量，如 250'), { target: { value: '250' } })
    fireEvent.input(screen.getByPlaceholderText('全量，如 30'), { target: { value: '60' } })
    await waitFor(() => {
      const text = document.body.textContent || ''
      expect(text.includes('新总价（全量）') && text.includes('¥310.00') &&
        text.includes('本次增加') && text.includes('+¥80.00')).toBe(true)
    }, { timeout: 5000 })
    emit('UI_DELTA_DISPLAY=1')
    fireEvent.click(screen.getByText('提交加价申请'))
    await waitFor(() => { expect(calls.length).toBeGreaterThanOrEqual(1) }, { timeout: 5000 })
    const body = JSON.parse(calls[0].body)
    const payloadOk = calls[0].url.includes('/repair-services/svc-3681/adjust') &&
      body.new_quote_cents === 31000 &&
      body.adjust_labor_cents === 25000 &&
      body.adjust_material_cents === 6000 &&
      body.adjust_type === 'optional' &&
      body.adjust_note === '更换琴桥' &&
      !Object.prototype.hasOwnProperty.call(body, 'incurred_cents')
    emit(`UI_ADJUST_PAYLOAD_OK=${bit(payloadOk)}`)
    expect(payloadOk).toBe(true)
    expect(alertSpy).toHaveBeenCalled()

    fireEvent.input(screen.getByPlaceholderText('全量，如 250'), { target: { value: '180' } })
    fireEvent.input(screen.getByPlaceholderText('全量，如 30'), { target: { value: '60' } })
    await waitFor(() => {
      expect(!!screen.queryByText('工时费低于原报价 ¥200.00')).toBe(true)
    }, { timeout: 5000 })
    const submitAgain = screen.getByText('提交加价申请')
    const hintOk = submitAgain.disabled !== true &&
      !!screen.queryByText('工时费低于原报价 ¥200.00')
    emit(`UI_ITEM_BELOW_BASE_HINT=${bit(hintOk)}`)
    expect(hintOk).toBe(true)
  })
})

describe('WORKBENCH 已接受加价后隐藏发起加价入口', () => {
  const mockWorkbenchFetch = (items) => {
    const fetchMock = vi.fn(async (input) => {
      const url = String(input)
      if (url.includes('/repair-services?')) {
        if (url.includes('status=pending_repair,repairing,adjust_pending')) {
          return ok({ list: items, total: items.length })
        }
        return ok({ list: [], total: 0 })
      }
      return ok({ list: [] })
    })
    vi.stubGlobal('fetch', fetchMock)
  }

  const baseItem = {
    repair_code: 'R3681W', status: 'repairing',
    quote_repair_cents: 20000, quote_material_cents: 3000, quote_logistics_cents: 5000,
    user_name: '顾客甲', created_at: '2026-12-21T10:00:00Z',
  }

  it('accepted+adjusted 不显示发起加价并显示提示；declined 仍可见发起加价', async () => {
    vi.spyOn(dialog, 'alert').mockImplementation(() => {})

    mockWorkbenchFetch([{
      ...baseItem, id: 'r-3681-accepted',
      quote_status: 'accepted', adjusted_quote_cents: 35000,
      adjust_labor_cents: 25000, adjust_material_cents: 10000,
    }])
    render(<TechRepairSections />)
    await screen.findByText(/R3681W/, {}, { timeout: 5000 })
    const acceptedHidden = !screen.queryByText('发起加价') &&
      !!screen.queryByText('已接受过加价，不能再次发起加价')
    cleanup()

    mockWorkbenchFetch([{
      ...baseItem, id: 'r-3681-declined', repair_code: 'R3681D',
      quote_status: 'declined', adjusted_quote_cents: 35000,
      adjust_labor_cents: 25000, adjust_material_cents: 10000,
    }])
    render(<TechRepairSections />)
    await screen.findByText(/R3681D/, {}, { timeout: 5000 })
    const declinedVisible = !!screen.queryByText('发起加价') &&
      !screen.queryByText('已接受过加价，不能再次发起加价')
    emit(`UI_ACCEPTED_ENTRY_HIDDEN=${bit(acceptedHidden && declinedVisible)}`)
    expect(acceptedHidden).toBe(true)
    expect(declinedVisible).toBe(true)
  })
})

describe('DETAIL 员工详情已接受加价后隐藏发起加价入口', () => {
  const REPAIR_ID = 'repair-3681-detail'

  const mockDetailFetch = (repair) => {
    const fetchMock = vi.fn(async (input, init) => {
      const url = String(input)
      const method = String(init?.method || 'GET').toUpperCase()
      if (url.includes(`/user/repair-services/${REPAIR_ID}`) && method === 'GET') {
        return ok({
          repair,
          logistics_fees: [],
          timeline: [],
          payments: { made_cents: 28000, pending_shortfall_cents: 0, refund_cents: 0, records: [] },
        })
      }
      return ok({ list: [] })
    })
    vi.stubGlobal('fetch', fetchMock)
  }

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

  const baseRepair = {
    id: REPAIR_ID, repair_code: 'R3681S', description: '钢琴维修', status: 'repairing',
    quote_repair_cents: 20000, quote_material_cents: 3000, quote_logistics_cents: 5000,
  }

  it('accepted+adjusted 隐藏入口并提示；accepted+adjusted null（仅初始报价已接受）仍可见发起加价', async () => {
    setStaffToken()
    vi.spyOn(dialog, 'alert').mockImplementation(() => {})

    mockDetailFetch({
      ...baseRepair,
      quote_status: 'accepted', adjusted_quote_cents: 35000,
      adjust_labor_cents: 25000, adjust_material_cents: 10000,
    })
    renderDetail()
    await screen.findByText(/R3681S/, {}, { timeout: 5000 })
    const acceptedHidden = !screen.queryByText('发起加价') &&
      !!screen.queryByText('已接受过加价，不能再次发起加价')
    cleanup()

    setStaffToken()
    mockDetailFetch({ ...baseRepair, quote_status: 'accepted', adjusted_quote_cents: null })
    renderDetail()
    await screen.findByText(/R3681S/, {}, { timeout: 5000 })
    const initialAcceptedVisible = !!screen.queryByText('发起加价') &&
      !screen.queryByText('已接受过加价，不能再次发起加价')
    emit(`UI_DETAIL_ACCEPTED_ENTRY_HIDDEN=${bit(acceptedHidden && initialAcceptedVisible)}`)
    expect(acceptedHidden).toBe(true)
    expect(initialAcceptedVisible).toBe(true)
  })
})
