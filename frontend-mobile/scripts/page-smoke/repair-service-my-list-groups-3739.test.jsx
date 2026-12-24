// #3739：移动端 MyRepairs 顾客「我的维修服务」列表分组补齐
//   pending_repair → 进行中（显示「待维修」）；cancelled → 已完成（显示「已取消」）。
// 真实 render(MyRepairs) + 顾客 token；断言中文可见、三组计数/顺序正确、无 raw status key，
// 并用旧 svcGroups 匹配函数（缺 pending_repair/cancelled）做可证伪负例。
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, cleanup, screen, waitFor } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import MyRepairs from '../../src/pages/MyRepairs'
import { customerToken } from './mock-platform'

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

const setCustomerToken = () => {
  const token = customerToken()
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

const ROWS = [
  serviceRow('svc-3739-todo', 'R3739T', 'pending_payment', '待支付服务单'),
  serviceRow('svc-3739-pending', 'R3739P', 'pending_repair', '员工已代收待维修'),
  serviceRow('svc-3739-repairing', 'R3739R', 'repairing', '维修中服务单'),
  serviceRow('svc-3739-closed', 'R3739D', 'closed', '已结算服务单'),
  serviceRow('svc-3739-cancelled', 'R3739C', 'cancelled', '拒绝报价后已取消'),
]

// 旧 svcGroups（修前）：doing 不含 pending_repair、done 仅 closed。
const oldGroups = [
  { key: 'todo', match: s => ['pending_quote', 'pending_payment', 'adjust_pending'].includes(s.status) },
  { key: 'doing', match: s => ['paid', 'shipping', 'repairing', 'done_repair'].includes(s.status) },
  { key: 'done', match: s => s.status === 'closed' },
]

const rawKeysInText = (text) => STATUSES.filter((key) => text.includes(key))

describe('#3739 移动端 MyRepairs 顾客「我的维修服务」列表分组', () => {
  it('顾客列表渲染 pending_repair（进行中/待维修）与 cancelled（已完成/已取消），无 raw status key', async () => {
    setCustomerToken()
    vi.stubGlobal('fetch', vi.fn(async (input) => {
      const url = String(input)
      if (url.includes('/user/repair-services')) return ok({ list: ROWS, total: ROWS.length })
      if (url.includes('/repair-requests')) return ok({ list: [], total: 0 })
      return ok({ list: [], total: 0 })
    }))

    const view = render(
      <MemoryRouter initialEntries={['/my-repairs']}>
        <Routes>
          <Route path="/my-repairs" element={<MyRepairs />} />
        </Routes>
      </MemoryRouter>,
    )
    await waitFor(() => expect(view.container.textContent).toContain('R3739T'), { timeout: 5000 })

    const bodyText = document.body.textContent || ''
    const pendingVisible = !!screen.queryByText('待维修')
    const cancelledVisible = !!screen.queryByText('已取消')

    const groupOrder = [
      '待我处理（1）',
      'R3739T',
      '进行中（2）',
      'R3739P',
      'R3739R',
      '已完成（2）',
      'R3739D',
      'R3739C',
    ]
    const idx = groupOrder.map((needle) => bodyText.indexOf(needle))
    const groupsAssigned = idx.every((v, i) => v >= 0 && (i === 0 || v > idx[i - 1]))

    const countsCorrect = bodyText.includes('待我处理（1）')
      && bodyText.includes('进行中（2）')
      && bodyText.includes('已完成（2）')
      && !bodyText.includes('待我处理（0）')
      && !bodyText.includes('进行中（3）')
      && !bodyText.includes('已完成（1）')

    const rawFound = rawKeysInText(bodyText)
    const noRaw = rawFound.length === 0
      && screen.queryByText('pending_repair') === null
      && screen.queryByText('cancelled') === null

    const oldVisible = oldGroups.flatMap(g => ROWS.filter(g.match))
    const oldDropsNew = !oldVisible.some(r => r.repair_code === 'R3739P')
      && !oldVisible.some(r => r.repair_code === 'R3739C')
      && bodyText.includes('R3739P')
      && bodyText.includes('R3739C')

    emit(`CUSTOMER_PENDING_REPAIR_VISIBLE=${bit(pendingVisible)}`)
    emit(`CUSTOMER_CANCELLED_VISIBLE=${bit(cancelledVisible)}`)
    emit(`CUSTOMER_GROUPS_ASSIGNED=${bit(groupsAssigned)}`)
    emit(`CUSTOMER_GROUP_COUNTS_CORRECT=${bit(countsCorrect)}`)
    emit(`CUSTOMER_NO_RAW_STATUS_KEY=${bit(noRaw)}`)
    emit(`CUSTOMER_OLD_GROUPS_NEGATIVE_DETECTED=${bit(oldDropsNew)}`)

    expect(pendingVisible).toBe(true)
    expect(cancelledVisible).toBe(true)
    expect(groupsAssigned).toBe(true)
    expect(countsCorrect).toBe(true)
    expect(noRaw).toBe(true)
    expect(oldDropsNew).toBe(true)
  })
})
