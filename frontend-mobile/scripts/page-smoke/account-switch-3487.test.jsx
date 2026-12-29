// #3487 R1/R2：纯顾客「切换登录点」入口 + 登录点选择页账密登录（jsdom 真实 render）。
// #3805 翻转：入口收窄为当前账号多登录点（contexts.length > 1）；账号选择页不再内嵌
// 用户名密码登录面板（认证归登录页 pages-weapp/login/index）。
//
// R1：顾客 / 员工 Profile 仅在 /api/auth/login-contexts 返回 >1 contexts 时显示入口；
//     单上下文 / 游客不显示。
// R2：未登录 account-select 不再渲染「用户名密码登录」面板，仍渲染微信绑定登录点。
//
// 机器可判定 token（scripts/verify-3487.sh r1/r2）：
//   PROFILE_CUSTOMER_SWITCH / PROFILE_SWITCH_NAV / PROFILE_STAFF_SWITCH / PROFILE_GUEST_NO_SWITCH
//   PROFILE_SINGLE_NO_SWITCH / ACCOUNT_SELECT_CUSTOMER_PWD_LINK / ACCOUNT_SELECT_STAFF_LINK
//   ACCOUNT_SELECT_STAFF_ITEMS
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

const twoContexts = [
  { type: 'org', org_id: 'org-3487', label: '卡丹萨', rank: 0, role_badges: ['员工'] },
  { type: 'customer', label: '顾客', rank: 1, role_badges: ['顾客'] },
]
const singleContext = [{ type: 'customer', label: '顾客', rank: 1, role_badges: ['顾客'] }]

const installProfileFetch = (contexts = twoContexts) => {
  globalThis.fetch = vi.fn(async (input) => {
    const url = String(input)
    if (url.includes('/auth/login-contexts')) {
      return jsonResponse({ user_id: 'user-3487-c', contexts })
    }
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

describe('R1 profile switch entry (#3487 / #3805)', () => {
  it('R1 customer/staff see switch entry with >1 contexts, single context and guest do not', async () => {
    originalFetch = globalThis.fetch
    installProfileFetch(twoContexts)
    const navigateSpy = vi.spyOn(Taro, 'navigateTo').mockImplementation(() => {})

    // 1) 纯顾客 + 2 个登录点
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

    // 2) 员工 token + 2 个登录点
    window.localStorage.clear()
    window.localStorage.setItem('token', staffToken())
    window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
    const second = render(<WeappProfile />)
    await waitFor(() => expect(screen.getByText('切换登录点')).toBeTruthy())
    const staffSwitch = screen.queryByText('切换登录点') ? 1 : 0
    out('PROFILE_STAFF_SWITCH', staffSwitch)
    expect(staffSwitch).toBe(1)
    second.unmount()

    // 3) 单登录点：不显示入口
    installProfileFetch(singleContext)
    const single = render(<WeappProfile />)
    await waitFor(() => expect(screen.queryByText('加载中...')).toBeNull())
    await waitFor(() => expect(single.container.textContent).toContain('退出登录'))
    const singleHidden = screen.queryByText('切换登录点') ? 0 : 1
    out('PROFILE_SINGLE_NO_SWITCH', singleHidden)
    expect(singleHidden).toBe(1)
    single.unmount()

    // 4) 游客（无 token）不显示切换按钮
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

describe('R2 account-select password login removed (#3487 / #3805)', () => {
  it('R2 unlogged account-select has no password panel; staff/mixed 4 login points regress', async () => {
    originalFetch = globalThis.fetch

    // 1) 纯顾客单上下文预取
    globalThis.fetch = vi.fn(async () => jsonResponse({ list: [] }))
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

    render(<AccountSelect />)
    await waitFor(() => expect(screen.getAllByText('顾客').length).toBeGreaterThan(0))

    const pwdLinkAbsent = screen.queryByText('用户名密码登录') ? 0 : 1
    out('ACCOUNT_SELECT_CUSTOMER_PWD_LINK', pwdLinkAbsent)
    expect(pwdLinkAbsent).toBe(1)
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
    expect(staffLink).toBe(0)
    expect(staffItems).toBe(4)
  })
})
