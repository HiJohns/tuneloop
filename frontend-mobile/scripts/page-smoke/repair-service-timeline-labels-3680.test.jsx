// #3680：移动端维修服务详情时间线标签本地化（reassigned → 转派）。
// 覆盖：真实 render(RepairServiceDetail) 断言中文文案可见、无英文 record_type；
// 可证伪负例：缺 reassigned 的 Naive 旧映射渲染出英文 key。
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, cleanup, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import RepairServiceDetail from '../../src/pages/RepairServiceDetail'
import { makeToken } from './mock-platform'

const emit = (token) => process.stdout.write(`${token}\n`)
const bit = (v) => (v ? '1' : '0')

const REPAIR_ID = 'repair-3680-detail'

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

afterEach(() => {
  cleanup()
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
})

const REQUIRED_LABELS = ['转派', '维修师收货', '网点代收货', '开始维修', '拒绝报价', '支付超时关闭']
const RAW_KEYS = ['reassigned', 'received_by_tech', 'received_by_staff', 'repair_started', 'quote_declined', 'payment_timeout']

const timeline = [
  { id: 't-1', record_type: 'reassigned', comment: '管理员转派维修师', photos: '[]', created_at: '2026-12-20T10:00:00Z' },
  { id: 't-2', record_type: 'received_by_tech', comment: '技师已收货', photos: '[]', created_at: '2026-12-20T11:00:00Z' },
  { id: 't-3', record_type: 'received_by_staff', comment: '网点已代收', photos: '[]', created_at: '2026-12-20T12:00:00Z' },
  { id: 't-4', record_type: 'repair_started', comment: '师傅开始检查', photos: '[]', created_at: '2026-12-20T13:00:00Z' },
  { id: 't-5', record_type: 'quote_declined', comment: '顾客选择拒绝', photos: '[]', created_at: '2026-12-20T14:00:00Z' },
  { id: 't-6', record_type: 'payment_timeout', comment: '历史超时关闭', photos: '[]', created_at: '2026-12-20T15:00:00Z' },
]

const detail = {
  repair: {
    id: REPAIR_ID,
    repair_code: 'R3680',
    description: '钢琴维修',
    status: 'closed',
    quote_repair_cents: 20000,
    quote_material_cents: 0,
    quote_logistics_cents: 5000,
  },
  logistics_fees: [],
  timeline,
  payments: { made_cents: 25000, pending_shortfall_cents: 0, refund_cents: 0, records: [] },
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

describe('#3680 移动端时间线标签本地化', () => {
  it('渲染 reassigned 等 6 种记录为中文文案且不出现英文 record_type', async () => {
    setToken(makeToken())
    vi.stubGlobal('fetch', vi.fn(async (input) => {
      const url = String(input)
      if (url.includes(`/user/repair-services/${REPAIR_ID}`)) return ok(detail)
      return ok({ list: [] })
    }))

    renderDetail()
    await screen.findByText('管理员转派维修师', {}, { timeout: 5000 })

    const reassignedVisible = !!screen.queryByText('转派')
    emit(`MOBILE_REASSIGNED_LABEL_VISIBLE=${bit(reassignedVisible)}`)
    expect(reassignedVisible).toBe(true)

    const missingLabels = REQUIRED_LABELS.filter((label) => !screen.queryByText(label))
    expect(missingLabels).toEqual([])

    const bodyText = document.body.textContent || ''
    const rawFound = RAW_KEYS.filter((key) => bodyText.includes(key))
    const noRaw = rawFound.length === 0
    emit(`MOBILE_NO_RAW_RECORD_TYPE=${bit(noRaw)}`)
    expect(noRaw).toBe(true)
  })
})

// 可证伪负例：旧映射缺 reassigned 时直接渲染英文 key。
function NaiveOldTimeline() {
  const oldMap = { received_by_tech: '维修师收货' }
  return (
    <div>
      {['reassigned'].map((type) => (
        <span key={type}>{oldMap[type] || type}</span>
      ))}
    </div>
  )
}

describe('#3680 可证伪负例', () => {
  it('旧映射缺 reassigned 时 DOM 出现英文 reassigned', () => {
    render(<NaiveOldTimeline />)
    const rawVisible = (document.body.textContent || '').includes('reassigned') &&
      !!screen.queryByText('reassigned')
    emit(`MOBILE_NEGATIVE_RAW_LABEL_DETECTED=${bit(rawVisible)}`)
    expect(rawVisible).toBe(true)
  })
})
