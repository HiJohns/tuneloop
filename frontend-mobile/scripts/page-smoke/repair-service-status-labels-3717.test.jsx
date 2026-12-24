// #3717：移动端维修服务单状态标签本地化（cancelled → 已取消，pending_repair → 待维修）。
// 覆盖：真实 render(MyRepairs) 与 render(TechRepairSections) 断言中文文案可见、无英文 status key；
// 可证伪负例：缺 cancelled 映射的 Naive 旧映射渲染出英文 cancelled。
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, cleanup, screen, waitFor } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import MyRepairs from '../../src/pages/MyRepairs'
import TechRepairSections from '../../src/components/TechRepairSections'

const emit = (token) => process.stdout.write(`${token}\n`)
const bit = (v) => (v ? '1' : '0')

const STATUSES = [
  'pending_quote', 'pending_payment', 'paid', 'shipping', 'pending_repair',
  'repairing', 'adjust_pending', 'done_repair', 'closed', 'cancelled',
]

const jsonResp = (payload) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => payload,
  text: async () => JSON.stringify(payload),
  clone() { return this },
})
const ok = (data) => jsonResp({ code: 20000, data, message: 'success' })

const makeJwt = (payload) => {
  const body = { exp: Math.floor(Date.now() / 1000) + 86400, ...payload }
  return `smoke.${btoa(JSON.stringify(body))}.signature`
}
const staffToken = () => makeJwt({
  sub: 'staff-3717', role: 'STAFF', fn_roles: ['merchant_admin'], oid: 'merchant-a', tid: 'merchant-a',
})

const setToken = (token) => {
  window.localStorage.setItem('token', token)
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

afterEach(() => {
  cleanup()
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
})

const serviceRow = (id, code, status, description) => ({
  id,
  repair_code: code,
  status,
  description,
  user_name: '顾客甲',
  created_at: '2026-12-20T10:00:00Z',
  photos: [],
})

const staffAccess = {
  context: 'merchant',
  roles: ['merchant_admin'],
  tabs: ['service'],
  default_tab: 'service',
  work_scopes: [],
  default_work_scope: '',
  service_scopes: ['all'],
  default_service_scope: 'all',
  can_claim: false,
}

const rawKeysInBody = () => {
  const text = document.body.textContent || ''
  return STATUSES.filter((key) => text.includes(key))
}

const renderMyRepairs = () => render(
  <MemoryRouter initialEntries={['/my-repairs']}>
    <Routes>
      <Route path="/my-repairs" element={<MyRepairs />} />
    </Routes>
  </MemoryRouter>,
)

describe('#3717 移动端 MyRepairs 服务单状态标签本地化', () => {
  it('员工服务单列表渲染 cancelled / pending_repair 中文且无英文 key', async () => {
    setToken(staffToken())
    const rows = [
      serviceRow('svc-3717-cancelled', '91C0AC', 'cancelled', '顾客拒绝报价后取消'),
      serviceRow('svc-3717-pending', '91C0AC2', 'pending_repair', '员工已代收待维修'),
    ]
    vi.stubGlobal('fetch', vi.fn(async (input) => {
      const url = String(input)
      if (url.includes('/site-members/me')) {
        return ok({ roles: ['merchant_admin'], sites: [], repair_access: staffAccess })
      }
      if (url.includes('/admin/repair-services')) return ok({ list: rows, total: rows.length })
      return ok({ list: [], total: 0 })
    }))

    const view = renderMyRepairs()
    await waitFor(() => expect(view.container.textContent).toContain('91C0AC'), { timeout: 5000 })

    const cancelledVisible = !!screen.queryByText('已取消')
    const pendingVisible = !!screen.queryByText('待维修')
    const rawFound = rawKeysInBody()
    const noRaw = rawFound.length === 0 && screen.queryByText('cancelled') === null
      && screen.queryByText('pending_repair') === null

    emit(`MOBILE_CANCELLED_LABEL_VISIBLE=${bit(cancelledVisible)}`)
    expect(cancelledVisible).toBe(true)
    emit(`MOBILE_PENDING_REPAIR_LABEL_VISIBLE=${bit(pendingVisible)}`)
    expect(pendingVisible).toBe(true)
    emit(`MOBILE_NO_RAW_STATUS_KEY=${bit(noRaw)}`)
    expect(noRaw).toBe(true)
  })
})

describe('#3717 移动端 TechRepairSections 状态标签本地化', () => {
  it('技师工作台行渲染 cancelled / pending_repair 中文且无英文 key', async () => {
    const rows = [
      serviceRow('tech-3717-cancelled', '91C0AC', 'cancelled', '门店工作台取消单'),
      serviceRow('tech-3717-pending', 'T-3717-2', 'pending_repair', '门店工作台待维修单'),
    ]
    vi.stubGlobal('fetch', vi.fn(async (input) => {
      const url = String(input)
      if (url.includes('/repair-services')) {
        if (url.includes('scope=mine')) return ok({ list: rows, total: rows.length })
      }
      return ok({ list: [], total: 0 })
    }))

    const view = render(<TechRepairSections initialGroup="working" />)
    await waitFor(() => expect(view.container.textContent).toContain('91C0AC'), { timeout: 5000 })

    const cancelledVisible = !!screen.queryByText('已取消')
    const pendingVisible = !!screen.queryByText('待维修')
    const rawFound = rawKeysInBody()
    const noRaw = rawFound.length === 0 && screen.queryByText('cancelled') === null
      && screen.queryByText('pending_repair') === null

    emit(`MOBILE_TECH_CANCELLED_LABEL_VISIBLE=${bit(cancelledVisible)}`)
    expect(cancelledVisible).toBe(true)
    expect(pendingVisible).toBe(true)
    emit(`MOBILE_NO_RAW_STATUS_KEY=${bit(noRaw)}`)
    expect(noRaw).toBe(true)
  })
})

// 可证伪负例：旧映射缺 cancelled 时直接渲染英文 key。
function NaiveOldStatusBadge() {
  const oldMap = { pending_repair: '待维修' }
  const status = 'cancelled'
  return <div>{oldMap[status] || status}</div>
}

describe('#3717 可证伪负例', () => {
  it('旧映射缺 cancelled 时 DOM 出现英文 cancelled', () => {
    render(<NaiveOldStatusBadge />)
    const rawVisible = (document.body.textContent || '').includes('cancelled')
      && !!screen.queryByText('cancelled')
    emit(`MOBILE_NEGATIVE_RAW_STATUS_DETECTED=${bit(rawVisible)}`)
    expect(rawVisible).toBe(true)
  })
})
