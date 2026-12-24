// #3718：维修服务详情费用明细报价合计（H5/weapp 共用 RepairServiceDetail）。
// 覆盖：16337E 初始双合计 / 拆分加价双合计 / 历史加价双合计 / 物料费 null / 旧渲染负例。
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, cleanup, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import RepairServiceDetail from '../../src/pages/RepairServiceDetail'
import { makeToken } from './mock-platform'

const emit = (token) => process.stdout.write(`${token}\n`)
const bit = (v) => (v ? '1' : '0')

const REPAIR_ID = 'repair-3718-detail'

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
  window.localStorage.setItem('token', makeToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const baseRepair = (extra = {}) => ({
  id: REPAIR_ID,
  repair_code: '16337E',
  description: '钢琴维修 16337E',
  status: 'pending_payment',
  quote_status: 'pending',
  quote_repair_cents: 50000,
  quote_material_cents: 100000,
  quote_logistics_cents: 5000,
  ...extra,
})

const renderDetail = (repair) => {
  const detailData = {
    repair,
    logistics_fees: [],
    timeline: [],
    payments: { made_cents: 0, pending_shortfall_cents: 0, refund_cents: 0, records: [] },
  }
  const fetchMock = vi.fn(async (input) => {
    const url = String(input)
    if (url.includes(`/user/repair-services/${REPAIR_ID}`)) return ok(detailData)
    return ok({ list: [] })
  })
  vi.stubGlobal('fetch', fetchMock)
  window.history.replaceState({}, '', `/repair-service-detail?order_id=${REPAIR_ID}`)
  return render(
    <MemoryRouter initialEntries={[`/repair-service-detail?order_id=${REPAIR_ID}`]}>
      <Routes>
        <Route path="/repair-service-detail" element={<RepairServiceDetail />} />
      </Routes>
    </MemoryRouter>
  )
}

// 每个 label 可能因费用明细与响应卡各出现一次；任一处所在行同时含金额即满足。
const hasRow = (label, amount) => {
  const nodes = screen.queryAllByText(label)
  return nodes.some((n) => (n.parentElement?.textContent || '').includes(amount))
}

const cardByHeading = (heading) => {
  const node = screen.getByText(heading)
  return node.parentElement
}

afterEach(() => {
  cleanup()
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
})

describe('#3718 维修服务详情费用明细报价合计', () => {
  it('16337E 初始报价：3 分项 + 不含/含物流费双合计，旧术语不出现', async () => {
    setToken()
    renderDetail(baseRepair())
    await screen.findByText('16337E', {}, { timeout: 5000 })
    const body = document.body.textContent || ''
    const okRows = body.includes('16337E') &&
      hasRow('修理费', '¥500.00') &&
      hasRow('物料费', '¥1000.00') &&
      hasRow('物流费/上门费预估', '¥50.00') &&
      hasRow('报价合计（不含物流费）', '¥1500.00') &&
      hasRow('报价合计（含物流费）', '¥1550.00') &&
      !body.includes('物流费预估')
    emit(`DETAIL_INITIAL_BREAKDOWN=${bit(okRows)}`)
    expect(okRows).toBe(true)
  })

  it('16337E 拆分加价：加价后工时费/物料费 + 新总价（不含物流费）+ 加价后合计（含物流费），费用明细与响应卡均可见', async () => {
    setToken()
    renderDetail(baseRepair({
      status: 'adjust_pending',
      adjust_type: 'mandatory',
      adjust_note: '主板损坏',
      adjust_labor_cents: 60000,
      adjust_material_cents: 110000,
      adjusted_quote_cents: 170000,
      incurred_repair_cents: 0,
    }))
    await screen.findByText('维修师发起加价', {}, { timeout: 5000 })
    const feeCard = cardByHeading('费用明细')
    const responseCard = cardByHeading('维修师发起加价')
    const feeText = feeCard ? (feeCard.textContent || '') : ''
    const responseText = responseCard ? (responseCard.textContent || '') : ''
    const okRows = hasRow('加价后工时费', '¥600.00') &&
      hasRow('加价后物料费', '¥1100.00') &&
      hasRow('新总价（不含物流费）', '¥1700.00') &&
      hasRow('加价后合计（含物流费）', '¥1750.00') &&
      feeText.includes('新总价（不含物流费）') &&
      feeText.includes('加价后合计（含物流费）') &&
      responseText.includes('新总价（不含物流费）') &&
      responseText.includes('加价后合计（含物流费）') &&
      !(document.body.textContent || '').includes('物流费预估')
    emit(`DETAIL_SPLIT_ADJUST_TOTAL=${bit(okRows)}`)
    expect(okRows).toBe(true)
  })

  it('历史加价：保留加价后修理费/新修理费总价，新总价（不含物流费）含原物料费，不渲染拆分行', async () => {
    setToken()
    renderDetail(baseRepair({
      status: 'adjust_pending',
      adjust_type: 'mandatory',
      adjust_note: '历史记录',
      adjusted_quote_cents: 60000,
      incurred_repair_cents: 0,
    }))
    await screen.findByText('维修师发起加价', {}, { timeout: 5000 })
    const body = document.body.textContent || ''
    const okRows = hasRow('加价后修理费', '¥600.00') &&
      body.includes('新修理费总价') &&
      hasRow('新总价（不含物流费）', '¥1600.00') &&
      hasRow('加价后合计（含物流费）', '¥1650.00') &&
      !body.includes('加价后工时费') &&
      !body.includes('加价后物料费')
    emit(`DETAIL_LEGACY_ADJUST_TOTAL=${bit(okRows)}`)
    expect(okRows).toBe(true)
  })

  it('物料费 null：按 0 展示并参与合计', async () => {
    setToken()
    renderDetail(baseRepair({ quote_material_cents: null }))
    await screen.findByText('16337E', {}, { timeout: 5000 })
    const okRows = hasRow('物料费', '¥0.00') &&
      hasRow('报价合计（不含物流费）', '¥500.00') &&
      hasRow('报价合计（含物流费）', '¥550.00')
    emit(`DETAIL_NULL_MATERIAL_TOTAL=${bit(okRows)}`)
    expect(okRows).toBe(true)
  })

  it('可证伪负例：旧版纯文本形态（无报价合计（含物流费）行）不满足新断言', () => {
    render(
      <div>
        <span>修理费</span><span>¥500.00</span>
        <span>物流费/上门费预估</span><span>¥50.00</span>
      </div>
    )
    const text = document.body.textContent || ''
    const newAssertOk = text.includes('报价合计（不含物流费）') &&
      text.includes('报价合计（含物流费）') &&
      text.includes('¥1500.00') &&
      text.includes('¥1550.00')
    const rejected = !newAssertOk
    emit(`NEGATIVE_OLD_MISSING_TOTAL_REJECTED=${bit(rejected)}`)
    expect(rejected).toBe(true)
  })
})
