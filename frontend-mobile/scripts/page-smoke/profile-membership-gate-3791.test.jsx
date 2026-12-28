// #3791: H5 个人中心头部会员等级行必须与 weapp #2117 同口径——仅顾客上下文显示；
// 员工/商户/网点登录点隐藏（会员中心入口同样仅顾客）。
//
// 该文件是 R1 的唯一可执行断言源：每个用例通过 process.stdout.write 输出
// `KEY=value` 机器行（scripts/page-smoke/setup.js 已把 console.log 打桩），
// 由 scripts/verify-3791.sh 逐行 grep。

import fs from 'node:fs'
import path from 'node:path'
import { describe, it, expect, vi, afterEach } from 'vitest'
import { render, screen, waitFor, cleanup } from '@testing-library/react'
import { MemoryRouter } from 'react-router-dom'
import Profile from '../../src/pages/Profile'
import WeappProfile from '../../src/pages-weapp/Profile'

const out = (key, value) => process.stdout.write(`${key}=${value}\n`)

const jsonResponse = (data) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => ({ code: 20000, data }),
  text: async () => '',
  clone() { return this },
})

const makeToken = (payload) => `smoke.${btoa(JSON.stringify(payload))}.signature`

const staffToken = () => makeToken({
  sub: 'user-3791-staff',
  user_id: 'user-3791-staff',
  role: 'STAFF',
  oid: 'org-3791',
  tid: 'tenant-3791',
  exp: Math.floor(Date.now() / 1000) + 86400,
})

const customerToken = () => makeToken({
  sub: 'user-3791-customer',
  user_id: 'user-3791-customer',
  role: 'USER',
  exp: Math.floor(Date.now() / 1000) + 86400,
})

const STAFF_USER = {
  id: 'user-3791-staff',
  name: '员工甲',
  membership_level_id: 3,
  membership_level_name: '演奏家会员',
  tenant_name: '卡丹萨',
  site_name: '卡丹萨西铁营',
}

const CUSTOMER_USER = {
  id: 'user-3791-customer',
  name: '顾客乙',
  membership_level_id: 3,
  membership_level_name: '演奏家会员',
}

const STAFF_MEMBER = { roles: ['site_admin'], sites: [] }
const CUSTOMER_MEMBER = { roles: [], sites: [] }

let originalFetch

function installFetch({ user, member }) {
  originalFetch = globalThis.fetch
  globalThis.fetch = vi.fn(async (input) => {
    const url = String(input)
    if (url.includes('/site-members/me')) return jsonResponse(member)
    if (url.includes('/users/me')) return jsonResponse(user)
    if (url.includes('/notifications/unread-count')) return jsonResponse({ count: 0 })
    if (url.includes('/user/orders/counts')) return jsonResponse({ reserved: 0, in_lease: 0, returning: 0, completed: 0 })
    if (url.includes('/repair-services')) return jsonResponse({ list: [], total: 0 })
    if (url.includes('/user/invitations/pending')) return jsonResponse({ list: [] })
    if (url.includes('/user/pending-orders')) return jsonResponse({ list: [] })
    if (url.includes('/auth/login-contexts')) return jsonResponse({ contexts: [] })
    return jsonResponse({ list: [] })
  })
}

const renderH5 = () => render(
  <MemoryRouter initialEntries={['/profile']}>
    <Profile />
  </MemoryRouter>,
)

const renderWeapp = () => render(<WeappProfile />)

function hasMembershipGate(source) {
  return source.includes('!isStaff && user?.membership_level_id &&') &&
    !source.includes('{user?.membership_level_id && (')
}

describe('profile membership gate (#3791)', () => {
  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
    if (originalFetch) {
      globalThis.fetch = originalFetch
      originalFetch = undefined
    }
  })

  it('TestProfileMembershipH5Staff_3791 hides membership level for staff', async () => {
    window.localStorage.setItem('token', staffToken())
    installFetch({ user: STAFF_USER, member: STAFF_MEMBER })

    renderH5()
    await waitFor(() => expect(screen.getByText('员工甲')).toBeTruthy())

    const text = document.body.textContent || ''
    expect(text).not.toContain('演奏家会员')
    expect(text).not.toContain('Level 3')
    expect(text).not.toContain('会员中心')

    out('R1_H5_STAFF_MEMBERSHIP_HIDDEN', text.includes('演奏家会员') || text.includes('Level 3') ? 0 : 1)
    out('R1_H5_STAFF_MEMBER_CENTER_HIDDEN', text.includes('会员中心') ? 0 : 1)
  })

  it('TestProfileMembershipCustomer_3791 shows membership level for customers', async () => {
    window.localStorage.setItem('token', customerToken())
    installFetch({ user: CUSTOMER_USER, member: CUSTOMER_MEMBER })

    renderH5()
    await waitFor(() => expect(screen.getByText('顾客乙')).toBeTruthy())

    const text = document.body.textContent || ''
    expect(text).toContain('演奏家会员')
    expect(text).toContain('会员中心')

    out('R1_H5_CUSTOMER_MEMBERSHIP_SHOWN', text.includes('演奏家会员') ? 1 : 0)
    out('R1_H5_CUSTOMER_MEMBER_CENTER_SHOWN', text.includes('会员中心') ? 1 : 0)
  })

  it('TestProfileMembershipWeappStaff_3791 hides membership level for staff', async () => {
    window.localStorage.setItem('token', staffToken())
    installFetch({ user: STAFF_USER, member: STAFF_MEMBER })

    renderWeapp()
    await waitFor(() => expect(screen.getByText('员工甲')).toBeTruthy())

    const text = document.body.textContent || ''
    expect(text).not.toContain('演奏家会员')
    expect(text).not.toContain('会员中心')

    out('R1_WEAPP_STAFF_MEMBERSHIP_HIDDEN', text.includes('演奏家会员') ? 0 : 1)
  })

  it('TestProfileMembershipWeappCustomer_3791 shows membership level for customers', async () => {
    window.localStorage.setItem('token', customerToken())
    installFetch({ user: CUSTOMER_USER, member: CUSTOMER_MEMBER })

    renderWeapp()
    await waitFor(() => expect(screen.getByText('顾客乙')).toBeTruthy())

    const text = document.body.textContent || ''
    expect(text).toContain('演奏家会员')
    expect(text).toContain('会员中心')

    out('R1_WEAPP_CUSTOMER_MEMBERSHIP_SHOWN', text.includes('演奏家会员') ? 1 : 0)
  })

  it('TestProfileMembershipSourceGate_3791 requires !isStaff gate and rejects ungated form', () => {
    const source = fs.readFileSync(
      path.resolve(process.cwd(), 'src/pages/Profile.jsx'),
      'utf8',
    )
    expect(hasMembershipGate(source)).toBe(true)

    const syntheticOld = '{user?.membership_level_id && ('
    expect(syntheticOld.includes('!isStaff && user?.membership_level_id &&')).toBe(false)
    expect(hasMembershipGate(syntheticOld)).toBe(false)

    out('R1_SOURCE_GATE_PRESENT', hasMembershipGate(source) ? 1 : 0)
    out('R1_NEGATIVE_UNGATED_GUARD_REJECTS', hasMembershipGate(syntheticOld) ? 0 : 1)
  })
})
