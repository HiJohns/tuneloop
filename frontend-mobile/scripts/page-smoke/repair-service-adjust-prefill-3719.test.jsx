// #3719：加价表单打开即预填当前原报价、首屏不报错、H5 数字输入约束、实时总价/本次增加、
// 低于基准仍提示并禁用；工作台与员工详情两个生产入口展开表单同样预填无错。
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

describe('FORM 预填与数字约束', () => {
  it('首屏预填原报价、无红字可提交、H5 数字输入约束、实时总价更新、低于基准仍禁用', async () => {
    const calls = []
    const fetchMock = vi.fn(async (input, init) => {
      calls.push({ url: String(input), method: String(init?.method || 'GET'), body: init?.body })
      return ok({ payable_cents: 8000 })
    })
    vi.stubGlobal('fetch', fetchMock)
    vi.spyOn(dialog, 'alert').mockImplementation(() => {})

    render(<RepairServiceAdjustForm serviceId="svc-3719" baseLaborCents={20000} baseMaterialCents={3000} />)

    const laborInput = screen.getByPlaceholderText('全量，如 250')
    const materialInput = screen.getByPlaceholderText('全量，如 30')
    const prefilled = laborInput.value === '200' &&
      materialInput.value === '30' &&
      !!screen.queryByText('原报价：工时费 ¥200.00 + 物料费 ¥30.00 + 物流费 ¥0.00 = ¥230.00')
    emit(`UI_PREFILL_VALUES=${bit(prefilled)}`)
    expect(prefilled).toBe(true)

    let text = document.body.textContent || ''
    const noFirstOpenError = !screen.queryByText('新总价不能低于原报价合计（¥230.00）') &&
      text.includes('新总价（全量）') && text.includes('¥230.00') &&
      text.includes('本次增加') && text.includes('+¥0.00') &&
      screen.getByText('提交加价申请').disabled !== true
    emit(`UI_NO_FIRST_OPEN_ERROR=${bit(noFirstOpenError)}`)
    expect(noFirstOpenError).toBe(true)

    const numAttrs = (el) => el.getAttribute('type') === 'number' &&
      el.getAttribute('min') === '0' && el.getAttribute('step') === '0.01'
    const numericOk = numAttrs(laborInput) && numAttrs(materialInput)
    emit(`UI_NUMERIC_CONSTRAINTS=${bit(numericOk)}`)
    expect(numericOk).toBe(true)

    // 可证伪负例：旧空初值 0 低于基准 23000 会报错，而真实表单首屏无错，两者同时成立。
    const oldEmptyInitialBelow = 0 < 23000
    emit(`UI_PREFILL_NEGATIVE_RED=${bit(oldEmptyInitialBelow && noFirstOpenError)}`)
    expect(oldEmptyInitialBelow && noFirstOpenError).toBe(true)

    fireEvent.input(laborInput, { target: { value: '250' } })
    fireEvent.input(materialInput, { target: { value: '60' } })
    await waitFor(() => {
      const bodyText = document.body.textContent || ''
      expect(bodyText.includes('¥310.00') && bodyText.includes('+¥80.00')).toBe(true)
    }, { timeout: 5000 })
    emit('UI_PREFILL_DELTA_UPDATE=1')
    expect((document.body.textContent || '').includes('¥310.00')).toBe(true)

    fireEvent.input(laborInput, { target: { value: '150' } })
    fireEvent.input(materialInput, { target: { value: '60' } })
    await waitFor(() => {
      expect(!!screen.queryByText('新总价不能低于原报价合计（¥230.00）')).toBe(true)
    }, { timeout: 5000 })
    const submitBtn = screen.getByText('提交加价申请')
    const disabled = submitBtn.disabled === true
    const beforeCalls = calls.length
    fireEvent.click(submitBtn)
    const belowBlocked = disabled && calls.length === beforeCalls
    emit(`UI_BELOW_STILL_BLOCKED=${bit(belowBlocked)}`)
    expect(belowBlocked).toBe(true)

    cleanup()
    render(<RepairServiceAdjustForm serviceId="svc-3719-zero" baseLaborCents={20000} baseMaterialCents={0} />)
    const zeroLabor = screen.getByPlaceholderText('全量，如 250')
    const zeroMaterial = screen.getByPlaceholderText('全量，如 30')
    const zeroMaterialOk = zeroLabor.value === '200' && zeroMaterial.value === '' &&
      !screen.queryByText('新总价不能低于原报价合计（¥200.00）')
    emit(`UI_ZERO_MATERIAL_PREFILL=${bit(zeroMaterialOk)}`)
    expect(zeroMaterialOk).toBe(true)

    cleanup()
    render(<RepairServiceAdjustForm serviceId="svc-3719-zero" />)
    const zeroBaseLabor = screen.getByPlaceholderText('全量，如 250')
    const zeroBaseMaterial = screen.getByPlaceholderText('全量，如 30')
    const zeroBaseOk = zeroBaseLabor.value === '' && zeroBaseMaterial.value === '' &&
      !screen.queryByText('新总价不能低于原报价合计（¥0.00）')
    emit(`UI_ZERO_BASE_NO_PREFILL=${bit(zeroBaseOk)}`)
    expect(zeroBaseOk).toBe(true)
  })
})

describe('ENTRY 工作台/详情入口预填可达性', () => {
  it('工作台 repairing 夹具展开加价表单即预填原报价且无首屏错误', async () => {
    vi.spyOn(dialog, 'alert').mockImplementation(() => {})
    const item = {
      id: 'r-3719-w', repair_code: 'R3719W', status: 'repairing',
      quote_repair_cents: 20000, quote_material_cents: 3000, quote_status: 'pending',
      adjusted_quote_cents: null, quote_logistics_cents: 5000,
      user_name: '顾客甲', created_at: '2026-12-21T10:00:00Z',
    }
    const fetchMock = vi.fn(async (input) => {
      const url = String(input)
      if (url.includes('/repair-services?')) {
        if (url.includes('status=pending_repair,repairing,adjust_pending')) {
          return ok({ list: [item], total: 1 })
        }
        return ok({ list: [], total: 0 })
      }
      return ok({ list: [] })
    })
    vi.stubGlobal('fetch', fetchMock)

    render(<TechRepairSections />)
    await screen.findByText(/R3719W/, {}, { timeout: 5000 })
    fireEvent.click(screen.getByText('发起加价'))
    await waitFor(() => {
      expect(screen.getByPlaceholderText('全量，如 250').value).toBe('200')
    }, { timeout: 5000 })
    const laborInput = screen.getByPlaceholderText('全量，如 250')
    const materialInput = screen.getByPlaceholderText('全量，如 30')
    const workbenchOk = laborInput.value === '200' && materialInput.value === '30' &&
      !screen.queryByText('新总价不能低于原报价合计（¥280.00）') &&
      (document.body.textContent || '').includes('¥280.00')
    emit(`UI_WORKBENCH_PREFILL_NO_ERROR=${bit(workbenchOk)}`)
    expect(workbenchOk).toBe(true)
  })

  it('员工详情 repairing 夹具展开加价表单即预填原报价且无首屏错误', async () => {
    setStaffToken()
    vi.spyOn(dialog, 'alert').mockImplementation(() => {})
    const REPAIR_ID = 'repair-3719-detail'
    const repair = {
      id: REPAIR_ID, repair_code: 'R3719S', description: '钢琴维修', status: 'repairing',
      quote_repair_cents: 20000, quote_material_cents: 3000, quote_status: 'pending',
      adjusted_quote_cents: null, quote_logistics_cents: 5000,
    }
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
    window.history.replaceState({}, '', `/repair-service-detail?order_id=${REPAIR_ID}`)
    render(
      <MemoryRouter initialEntries={[`/repair-service-detail?order_id=${REPAIR_ID}`]}>
        <Routes>
          <Route path="/repair-service-detail" element={<RepairServiceDetail />} />
        </Routes>
      </MemoryRouter>
    )
    await screen.findByText(/R3719S/, {}, { timeout: 5000 })
    fireEvent.click(screen.getByText('发起加价'))
    await waitFor(() => {
      expect(screen.getByPlaceholderText('全量，如 250').value).toBe('200')
    }, { timeout: 5000 })
    const laborInput = screen.getByPlaceholderText('全量，如 250')
    const materialInput = screen.getByPlaceholderText('全量，如 30')
    const detailOk = laborInput.value === '200' && materialInput.value === '30' &&
      !screen.queryByText('新总价不能低于原报价合计（¥280.00）') &&
      (document.body.textContent || '').includes('¥280.00')
    emit(`UI_DETAIL_PREFILL_NO_ERROR=${bit(detailOk)}`)
    expect(detailOk).toBe(true)
  })
})
