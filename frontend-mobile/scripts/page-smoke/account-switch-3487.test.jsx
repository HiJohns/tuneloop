// #3487 R1/R2：纯顾客「切换登录点」入口 + 登录点选择页账密登录（jsdom 真实 render）。
//
// R1：顾客（无 login_contexts）/ 员工 Profile 均显示「切换登录点」并可进入
//     /pages-weapp/account-select/index；游客不显示。
// R2：纯顾客 account-select 显示并提交「用户名密码登录」→ POST /api/auth/login、
//     落盘 token、清旧 login_contexts 与 wx_accounts_prefetched；员工/混合 4 登录点回归。
//
// 机器可判定 token（scripts/verify-3487.sh r1/r2）：
//   PROFILE_CUSTOMER_SWITCH / PROFILE_SWITCH_NAV / PROFILE_STAFF_SWITCH / PROFILE_GUEST_NO_SWITCH
//   ACCOUNT_SELECT_CUSTOMER_PWD_LINK / ACCOUNT_SELECT_PWD_SUBMIT / ACCOUNT_SELECT_PWD_TOKEN
//   ACCOUNT_SELECT_STALE_CONTEXTS_CLEARED / ACCOUNT_SELECT_STAFF_LINK / ACCOUNT_SELECT_STAFF_ITEMS
import { describe, it, expect, vi, afterEach } from 'vitest'
import { render, screen, fireEvent, waitFor, cleanup } from '@testing-library/react'
import Taro from '@tarojs/taro'
import WeappProfile from '../../src/pages-weapp/Profile'
import AccountSelect from '../../src/pages-weapp/account-select/AccountSelect'

const out = (key, value) => process.stdout.write(`${key}=${value}\n`)

const jsonResponse = (data, code = 20000) => ({
  ok: code === 20000,
  status: code === 20000 ? 200 : 400,
  headers: { get: () => 'application/json' },
  json: async () => ({ code, data, message: code === 20000 ? 'success' : 'mock error' }),
  text: async () => '',
  clone() { return this },
})

const makeToken = (payload) => `smoke.${btoa(JSON.stringify(payload))}.signature`
const customerToken = () => makeToken({
  sub: 'user-3487-c',
  user_id: 'user-3487-c',
  role: 'USER',
  exp: Math.floor(Date.now() / 1000) + 86400,
})
const staffToken = () => makeToken({
  sub: 'user-3487-s',
  user_id: 'user-3487-s',
  role: 'STAFF',
  oid: 'org-3487',
  tid: 'tenant-3487',
  exp: Math.floor(Date.now() / 1000) + 86400,
})

const installProfileFetch = () => {
  globalThis.fetch = vi.fn(async (input) => {
    const url = String(input)
    if (url.includes('/users/me')) return jsonResponse({ id: 'user-3487-c', name: '纯顾客', phone: '13800000000' })
    if (url.includes('/notifications/unread-count')) return jsonResponse({ count: 0 })
    if (url.includes('/site-members/me')) return jsonResponse({ roles: [], sites: [] })
    if (url.includes('/user/invitations/pending')) return jsonResponse({ list: [] })
    if (url.includes('/user/orders/counts')) return jsonResponse({ reserved: 0, in_lease: 0 })
    if (url.includes('/user/pending-orders')) return jsonResponse({ list: [] })
    if (url.includes('/repair-services')) return jsonResponse({ total: 0, list: [] })
    return jsonResponse({ list: [] })
  })
  return globalThis.fetch
}

let originalFetch

afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
  if (originalFetch) {
    globalThis.fetch = originalFetch
    originalFetch = undefined
  }
})

describe('R1 profile switch entry (#3487)', () => {
  it('R1 customer/staff see switch entry, guest does not', async () => {
    originalFetch = globalThis.fetch
    installProfileFetch()
    const navigateSpy = vi.spyOn(Taro, 'navigateTo').mockImplementation(() => {})

    // 1) 纯顾客（role=USER，无 oid，无 login_contexts）
    window.localStorage.clear()
    window.sessionStorage.clear()
    window.localStorage.setItem('token', customerToken())
    window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
    const first = render(<WeappProfile />)
    await waitFor(() => expect(screen.getByText('切换登录点')).toBeTruthy())
    const customerSwitch = screen.queryByText('切换登录点') ? 1 : 0
    out('PROFILE_CUSTOMER_SWITCH', customerSwitch)
    expect(customerSwitch).toBe(1)

    navigateSpy.mockClear()
    fireEvent.click(screen.getByText('切换登录点'))
    const navCall = navigateSpy.mock.calls.find((c) => c[0] && c[0].url === '/pages-weapp/account-select/index')
    const switchNav = navCall ? 1 : 0
    out('PROFILE_SWITCH_NAV', switchNav)
    expect(switchNav).toBe(1)
    first.unmount()

    // 2) 员工 token
    window.localStorage.clear()
    window.localStorage.setItem('token', staffToken())
    window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
    const second = render(<WeappProfile />)
    await waitFor(() => expect(screen.getByText('切换登录点')).toBeTruthy())
    const staffSwitch = screen.queryByText('切换登录点') ? 1 : 0
    out('PROFILE_STAFF_SWITCH', staffSwitch)
    expect(staffSwitch).toBe(1)
    second.unmount()

    // 3) 游客（无 token）不显示切换按钮
    window.localStorage.clear()
    window.sessionStorage.clear()
    const third = render(<WeappProfile />)
    await waitFor(() => expect(screen.queryByText('加载中...')).toBeNull())
    const guestSwitch = screen.queryByText('切换登录点') ? 1 : 0
    const guestNoSwitch = guestSwitch === 0 ? 1 : 0
    out('PROFILE_GUEST_NO_SWITCH', guestNoSwitch)
    expect(guestSwitch).toBe(0)
    expect(guestNoSwitch).toBe(1)
    third.unmount()
  })
})

describe('R2 account-select password login (#3487)', () => {
  it('R2 pure customer can use password login; staff/mixed 4 login points regress', async () => {
    originalFetch = globalThis.fetch

    // 1) 纯顾客单上下文预取 + 旧 login_contexts 残留
    const loginRequests = []
    globalThis.fetch = vi.fn(async (input, opts) => {
      const url = String(input)
      if (url.includes('/auth/login')) {
        loginRequests.push(JSON.parse(opts.body || '{}'))
        return jsonResponse({
          access_token: customerToken(),
          expires_in: 3600,
          refresh_token: 'refresh-3487',
        })
      }
      return jsonResponse({ list: [] })
    })
    window.localStorage.clear()
    window.sessionStorage.clear()
    window.sessionStorage.setItem('wx_accounts_prefetched', JSON.stringify({
      accounts: [
        {
          user_id: 'user-3487-c',
          name: '纯顾客',
          is_customer: true,
          contexts: [{ type: 'customer', label: '顾客', rank: 1, role_badges: ['顾客'] }],
        },
      ],
      exchange_token: 'exchange-3487',
      ts: Date.now(),
    }))
    window.localStorage.setItem('login_contexts', JSON.stringify([{ type: 'org', label: '旧组织' }]))

    render(<AccountSelect />)
    await waitFor(() => expect(screen.getAllByText('顾客').length).toBeGreaterThan(0))

    const link = screen.queryByText('用户名密码登录')
    const customerPwdLink = link ? 1 : 0
    out('ACCOUNT_SELECT_CUSTOMER_PWD_LINK', customerPwdLink)
    expect(customerPwdLink).toBe(1)

    fireEvent.click(link)
    const inputs = document.querySelectorAll('input')
    expect(inputs.length).toBe(2)
    fireEvent.input(inputs[0], { target: { value: 'linwx1978@163.com' } })
    fireEvent.input(inputs[1], { target: { value: 'Secret1234' } })
    const loginButtons = screen.getAllByText('登录')
    fireEvent.click(loginButtons[loginButtons.length - 1])

    await waitFor(() => expect(loginRequests.length).toBe(1))
    const pwdSubmit = loginRequests.length === 1 && loginRequests[0].identifier === 'linwx1978@163.com' ? 1 : 0
    out('ACCOUNT_SELECT_PWD_SUBMIT', pwdSubmit)
    expect(pwdSubmit).toBe(1)

    await waitFor(() => expect(window.localStorage.getItem('token')).toBeTruthy())
    const storedToken = window.localStorage.getItem('token')
    const pwdToken = storedToken && storedToken.split('.')[1] === customerToken().split('.')[1] ? 1 : 0
    out('ACCOUNT_SELECT_PWD_TOKEN', pwdToken)
    expect(pwdToken).toBe(1)

    const staleCleared = window.localStorage.getItem('login_contexts') === null ? 1 : 0
    const prefetchCleared = window.sessionStorage.getItem('wx_accounts_prefetched') === null ? 1 : 0
    const staleToken = window.sessionStorage.getItem('wx_login_token') === null ? 1 : 0
    const staleResult = staleCleared && prefetchCleared && staleToken ? 1 : 0
    out('ACCOUNT_SELECT_STALE_CONTEXTS_CLEARED', staleResult)
    expect(staleResult).toBe(1)
    cleanup()

    // 2) 员工/混合 4 登录点回归
    window.localStorage.clear()
    window.sessionStorage.clear()
    window.sessionStorage.setItem('wx_accounts_prefetched', JSON.stringify({
      accounts: [
        {
          user_id: 'user-3487-s',
          name: '员工甲',
          is_customer: false,
          contexts: [
            { type: 'customer', label: '顾客', rank: 1, role_badges: ['顾客'] },
            { type: 'org', org_id: 'org-C', role: 'repair_technician', functional_roles: [], label: '卡丹萨', rank: 0 },
            { type: 'org', org_id: 'org-A', role: 'STAFF', functional_roles: ['repair_technician'], label: '西铁营店', rank: 0, role_badges: ['员工', '维修师傅'] },
            { type: 'org', org_id: 'org-B', role: 'ADMIN', functional_roles: [], label: '海淀店', rank: 0, role_badges: ['网点管理员'] },
          ],
        },
      ],
      exchange_token: 'exchange-3487-staff',
      ts: Date.now(),
    }))

    render(<AccountSelect />)
    await waitFor(() => expect(screen.getByText('西铁营店')).toBeTruthy())
    const staffLink = screen.queryByText('用户名密码登录') ? 1 : 0
    const staffItems = screen.queryAllByText(/^(登录|当前)$/).length
    out('ACCOUNT_SELECT_STAFF_LINK', staffLink)
    out('ACCOUNT_SELECT_STAFF_ITEMS', staffItems)
    expect(staffLink).toBe(1)
    expect(staffItems).toBe(4)
  })
})
