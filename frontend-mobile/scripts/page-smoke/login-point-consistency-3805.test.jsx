// #3805 R1/R2：两端登录点入口门槛统一 + 已登录 account-select 职责分离（jsdom 真实 render）。
//
// 机器可判定 token（scripts/verify-3805.sh r1/r2）：
//   R1: R1_WEAPP_MULTI_SWITCH / R1_WEAPP_SWITCH_NAV / R1_WEAPP_SINGLE_HIDDEN /
//       R1_WEAPP_GUEST_HIDDEN / R1_WEAPP_FAIL_HIDDEN / R1_GUEST_PWD_LOGIN_NAV /
//       R1_PROFILE_COMPLETE_PWD_NAV / R1_H5_MULTI_SWITCH / R1_H5_SINGLE_HIDDEN
//   R2: R2_SELECT_CURRENT_ROWS / R2_SELECT_NO_WX_CALL / R2_SELECT_NO_WX_SECTION /
//       R2_SELECT_NO_PWD_FORM / R2_SELECT_NO_REGISTER / R2_SELECT_SWITCH_BEARER /
//       R2_SELECT_SWITCH_SAVED / R2_UNLOGGED_NO_PWD / R2_UNLOGGED_ROWS /
//       R2_PENDING_SELECT_OK
import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { render, screen, fireEvent, waitFor, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation } from 'react-router-dom'
import Taro from '@tarojs/taro'
import WeappProfile from '../../src/pages-weapp/Profile'
import ProfileComplete from '../../src/pages-weapp/profile-complete/ProfileComplete'
import H5Profile from '../../src/pages/Profile'
import AccountSelect from '../../src/pages-weapp/account-select/AccountSelect'
import { wxLogin } from '../../src/platform'

vi.mock('../../src/platform', async () => {
  const actual = await import('../../src/platform/browser')
  return {
    ...actual,
    wxLogin: vi.fn(async () => ''),
  }
})

const out = (key, value) => process.stdout.write(`${key}=${value}\n`)

const ok = (data) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => ({ code: 20000, message: 'success', data }),
  text: async () => '',
  clone() { return this },
})
const fail = (code = 50001, status = 500) => ({
  ok: false,
  status,
  headers: { get: () => 'application/json' },
  json: async () => ({ code, message: 'mock error' }),
  text: async () => '',
  clone() { return this },
})

const makeToken = (payload) => `smoke.${btoa(JSON.stringify(payload))}.signature`
const userToken = makeToken({
  sub: 'u-3805', user_id: 'u-3805', role: 'USER',
  exp: Math.floor(Date.now() / 1000) + 86400,
})
const staffToken = makeToken({
  sub: 'staff-3805', user_id: 'staff-3805', role: 'STAFF', oid: 'org-3805-a', tid: 'tenant-3805',
  exp: Math.floor(Date.now() / 1000) + 86400,
})
const guestToken = makeToken({
  sub: 'guest-3805', user_id: 'guest-3805', role: 'GUEST',
  exp: Math.floor(Date.now() / 1000) + 86400,
})

const customerCtx = { type: 'customer', label: '顾客', rank: 1, role_badges: ['顾客'] }
const orgCtxA = { type: 'org', org_id: 'org-3805-a', org_name: '卡丹萨西铁营', role: 'STAFF', functional_roles: ['site_member'], label: '卡丹萨西铁营', rank: 0, role_badges: ['员工'] }
const orgCtxB = { type: 'org', org_id: 'org-3805-b', org_name: '海淀店', role: 'ADMIN', functional_roles: [], label: '海淀店', rank: 0, role_badges: ['网点管理员'] }
const orgCtxC = { type: 'org', org_id: 'org-3805-c', org_name: 'cadenza', role: 'OWNER', functional_roles: [], label: 'cadenza', rank: 0, role_badges: ['商户管理员'] }
const twoContexts = [customerCtx, orgCtxA]

const setToken = (token) => {
  window.localStorage.setItem('token', token)
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const jsonCalls = (fn) => fn.mock.calls.map((c) => ({ url: String(c[0]), opts: c[1] || {} }))

const installProfileFetch = (loginContextsHandler) => {
  const fn = vi.fn(async (input) => {
    const url = String(input)
    if (url.includes('/auth/login-contexts')) return loginContextsHandler()
    if (url.includes('/users/me')) return ok({ id: 'u-3805', name: '测试用户', phone: '13800000000' })
    if (url.includes('/notifications/unread-count')) return ok({ count: 0 })
    if (url.includes('/site-members/me')) return ok({ roles: [], sites: [] })
    if (url.includes('/user/invitations/pending')) return ok({ list: [] })
    if (url.includes('/user/orders/counts')) return ok({ reserved: 0, in_lease: 0, returning: 0, completed: 0 })
    if (url.includes('/user/pending-orders')) return ok({ list: [] })
    if (url.includes('/repair-services')) return ok({ list: [], total: 0 })
    if (url.includes('/auth/wx-accounts')) return ok({ accounts: [], exchange_token: '' })
    return ok({ list: [] })
  })
  globalThis.fetch = fn
  return fn
}

const Probe = () => {
  const loc = useLocation()
  return <div data-testid="probe-route">{`${loc.pathname}${loc.search}`}</div>
}

const renderH5Profile = () => render(
  <MemoryRouter initialEntries={['/profile']}>
    <Routes>
      <Route path="/profile" element={<H5Profile />} />
      <Route path="/account-select" element={<Probe />} />
    </Routes>
  </MemoryRouter>,
)

const flush = () => new Promise((resolve) => setTimeout(resolve, 20))

let originalFetch

beforeEach(() => {
  originalFetch = globalThis.fetch
  window.localStorage.clear()
  window.sessionStorage.clear()
  window.history.replaceState({}, '', '/')
  wxLogin.mockClear()
  vi.spyOn(Taro, 'navigateTo').mockImplementation(() => {})
  vi.spyOn(Taro, 'redirectTo').mockImplementation(() => {})
})

afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
  if (originalFetch) {
    globalThis.fetch = originalFetch
    originalFetch = undefined
  }
})

describe('R1 login-point entry consistency (#3805)', () => {
  it('R1 weapp Profile multi shows switch + navigates, single hides', async () => {
    setToken(userToken)
    installProfileFetch(() => ok({ user_id: 'u-3805', contexts: twoContexts }))
    render(<WeappProfile />)
    await screen.findByText('切换登录点')
    out('R1_WEAPP_MULTI_SWITCH', 1)
    fireEvent.click(screen.getByText('切换登录点'))
    const navCall = Taro.navigateTo.mock.calls.find((c) => c[0] && c[0].url === '/pages-weapp/account-select/index')
    out('R1_WEAPP_SWITCH_NAV', navCall ? 1 : 0)
    expect(navCall).toBeTruthy()
    cleanup()

    setToken(userToken)
    const calls = []
    const singleFetch = installProfileFetch(() => {
      calls.push('login-contexts')
      return ok({ user_id: 'u-3805', contexts: [customerCtx] })
    })
    expect(singleFetch).toBeTruthy()
    render(<WeappProfile />)
    await screen.findByText('退出登录')
    await waitFor(() => expect(calls.length).toBeGreaterThan(0))
    await flush()
    expect(screen.queryByText('切换登录点')).toBeNull()
    out('R1_WEAPP_SINGLE_HIDDEN', 1)
  })

  it('R1 weapp Profile guest/GUEST hidden + guest password-login navigates to login page', async () => {
    // No token guest: no login-contexts request; password-login link -> login page.
    const guestFetch = installProfileFetch(() => ok({ contexts: twoContexts }))
    render(<WeappProfile />)
    await screen.findByText('用户名密码登录')
    await flush()
    const guestCalls = jsonCalls(guestFetch).filter((c) => c.url.includes('/auth/login-contexts'))
    expect(guestCalls.length).toBe(0)
    expect(screen.queryByText('切换登录点')).toBeNull()
    fireEvent.click(screen.getByText('用户名密码登录'))
    const loginNav = Taro.navigateTo.mock.calls.find((c) => c[0] && c[0].url === '/pages-weapp/login/index')
    out('R1_GUEST_PWD_LOGIN_NAV', loginNav ? 1 : 0)
    expect(loginNav).toBeTruthy()
    cleanup()

    // GUEST token: still hidden and no login-contexts request.
    setToken(guestToken)
    const guestTokenFetch = installProfileFetch(() => ok({ contexts: twoContexts }))
    render(<WeappProfile />)
    await waitFor(() => expect(screen.queryByText('加载中...')).toBeNull())
    await flush()
    const guestTokenCalls = jsonCalls(guestTokenFetch).filter((c) => c.url.includes('/auth/login-contexts'))
    expect(guestTokenCalls.length).toBe(0)
    expect(screen.queryByText('切换登录点')).toBeNull()
    out('R1_WEAPP_GUEST_HIDDEN', 1)
  })

  it('R1 weapp Profile login-contexts 500 fails closed hidden', async () => {
    setToken(userToken)
    let calls = 0
    installProfileFetch(() => {
      calls += 1
      return fail()
    })
    render(<WeappProfile />)
    await screen.findByText('退出登录')
    await waitFor(() => expect(calls).toBeGreaterThan(0))
    await flush()
    expect(screen.queryByText('切换登录点')).toBeNull()
    out('R1_WEAPP_FAIL_HIDDEN', 1)
  })

  it('R1 ProfileComplete password-login link redirects to login page', async () => {
    render(<ProfileComplete />)
    const link = await screen.findByText('用户名密码登录')
    fireEvent.click(link)
    await waitFor(() => expect(Taro.redirectTo).toHaveBeenCalled())
    const call = Taro.redirectTo.mock.calls.find((c) => c[0] && c[0].url === '/pages-weapp/login/index')
    out('R1_PROFILE_COMPLETE_PWD_NAV', call ? 1 : 0)
    expect(call).toBeTruthy()
  })

  it('R1 H5 Profile multi shows switch + navigates, single hides', async () => {
    setToken(userToken)
    installProfileFetch(() => ok({ user_id: 'u-3805', contexts: twoContexts }))
    const view = renderH5Profile()
    await screen.findByText('切换登录点')
    fireEvent.click(screen.getByText('切换登录点'))
    await waitFor(() => {
      expect(view.container.querySelector('[data-testid="probe-route"]').textContent).toBe('/account-select')
    })
    out('R1_H5_MULTI_SWITCH', 1)
    cleanup()

    setToken(userToken)
    let calls = 0
    installProfileFetch(() => {
      calls += 1
      return ok({ user_id: 'u-3805', contexts: [customerCtx] })
    })
    renderH5Profile()
    await screen.findByText('退出登录')
    await waitFor(() => expect(calls).toBeGreaterThan(0))
    await flush()
    expect(screen.queryByText('切换登录点')).toBeNull()
    out('R1_H5_SINGLE_HIDDEN', 1)
  })
})

describe('R2 logged-in account-select scope (#3805)', () => {
  it('R2 logged-in renders only current account points, no wx/pwd/register; click posts bearer login-select', async () => {
    setToken(staffToken)
    window.localStorage.setItem('login_context', JSON.stringify({ type: 'org', context: 'org-3805-c', user_id: 'staff-3805' }))
    const unordered = [customerCtx, orgCtxC, orgCtxA, orgCtxB]
    const newToken = makeToken({
      sub: 'staff-3805', user_id: 'staff-3805', role: 'STAFF', oid: 'org-3805-a', tid: 'tenant-3805',
      exp: Math.floor(Date.now() / 1000) + 86400,
    })
    const calls = []
    globalThis.fetch = vi.fn(async (input, opts) => {
      const url = String(input)
      const body = opts?.body ? JSON.parse(opts.body) : null
      calls.push({ url, method: (opts?.method || 'GET').toUpperCase(), body, headers: opts?.headers || {} })
      if (url.includes('/auth/login-contexts')) {
        return ok({ user_id: 'staff-3805', contexts: unordered })
      }
      if (url.includes('/auth/login-select')) {
        return ok({ access_token: newToken, refresh_token: 'r-3805', expires_in: 3600, token_type: 'Bearer' })
      }
      if (url.includes('/auth/wx-accounts')) {
        return ok({
          accounts: [{
            user_id: 'other-user',
            name: '其他账号',
            is_customer: true,
            contexts: [customerCtx],
          }],
          exchange_token: 'wx-ex-3805',
        })
      }
      if (url.includes('/auth/wx-login-select')) {
        return ok({ access_token: newToken, expires_in: 3600, token_type: 'Bearer' })
      }
      return ok({})
    })

    let loginEventFired = 0
    const onLogin = () => { loginEventFired += 1 }
    window.addEventListener('loginSuccess', onLogin)

    render(<AccountSelect />)
    await screen.findByText('当前账号有 4 个登录点')
    const rows = screen.queryAllByText(/^(登录|当前)$/)
    out('R2_SELECT_CURRENT_ROWS', rows.length)
    expect(rows.length).toBe(4)

    const noWxAccountsCall = calls.some((c) => c.url.includes('/auth/wx-accounts')) ? 0 : 1
    const noWxLoginCall = wxLogin.mock.calls.length === 0 ? 1 : 0
    out('R2_SELECT_NO_WX_CALL', noWxAccountsCall && noWxLoginCall ? 1 : 0)
    const bodyText = document.body.textContent || ''
    const noWxSection = (
      !bodyText.includes('当前微信绑定账号')
      && !bodyText.includes('该微信绑定账号与当前登录账号不同')
    ) ? 1 : 0
    out('R2_SELECT_NO_WX_SECTION', noWxSection)
    const noPwdForm = (
      !bodyText.includes('用户名密码登录')
      && document.querySelectorAll('input').length === 0
    ) ? 1 : 0
    out('R2_SELECT_NO_PWD_FORM', noPwdForm)
    const noRegister = bodyText.includes('注册为顾客') ? 0 : 1
    out('R2_SELECT_NO_REGISTER', noRegister)
    expect(noWxAccountsCall).toBe(1)
    expect(noWxLoginCall).toBe(1)
    expect(noWxSection).toBe(1)
    expect(noPwdForm).toBe(1)
    expect(noRegister).toBe(1)

    fireEvent.click(screen.getByText('卡丹萨西铁营'))
    await waitFor(() => expect(calls.some((c) => c.url.includes('/auth/login-select'))).toBe(true))
    const selectCall = calls.find((c) => c.url.includes('/auth/login-select'))
    const switchBearer = (
      selectCall
      && selectCall.method === 'POST'
      && selectCall.body
      && selectCall.body.context === 'org-3805-a'
      && !selectCall.body.exchange_token
      && String(selectCall.headers?.Authorization || '') === `Bearer ${staffToken}`
    ) ? 1 : 0
    out('R2_SELECT_SWITCH_BEARER', switchBearer)
    expect(switchBearer).toBe(1)

    await waitFor(() => expect(window.localStorage.getItem('token')).toBe(newToken))
    let savedContext = null
    let savedContexts = []
    try { savedContext = JSON.parse(window.localStorage.getItem('login_context') || 'null') } catch { savedContext = null }
    try { savedContexts = JSON.parse(window.localStorage.getItem('login_contexts') || '[]') } catch { savedContexts = [] }
    const switchSaved = (
      window.localStorage.getItem('token') === newToken
      && savedContext && savedContext.type === 'org' && savedContext.context === 'org-3805-a'
      && savedContext.user_id === 'staff-3805'
      && Array.isArray(savedContexts) && savedContexts.length === 4
      && loginEventFired > 0
      && !calls.some((c) => c.url.includes('/auth/wx-login-select'))
    ) ? 1 : 0
    out('R2_SELECT_SWITCH_SAVED', switchSaved)
    expect(switchSaved).toBe(1)
    window.removeEventListener('loginSuccess', onLogin)
  })

  it('R2 unlogged account-select renders wx login points without password form', async () => {
    window.sessionStorage.setItem('wx_accounts_prefetched', JSON.stringify({
      accounts: [
        {
          user_id: 'staff-3805',
          name: '员工甲',
          is_customer: false,
          contexts: [orgCtxA],
        },
        {
          user_id: 'customer-3805',
          name: '顾客甲',
          is_customer: true,
          contexts: [customerCtx],
        },
      ],
      exchange_token: 'ex-unlogged-3805',
      ts: Date.now(),
    }))
    globalThis.fetch = vi.fn(async () => ok({}))
    render(<AccountSelect />)
    await screen.findByText('卡丹萨西铁营')
    const rows = screen.queryAllByText(/^(登录|当前)$/)
    const bodyText = document.body.textContent || ''
    const noPwd = (!bodyText.includes('用户名密码登录') && document.querySelectorAll('input').length === 0) ? 1 : 0
    out('R2_UNLOGGED_NO_PWD', noPwd)
    out('R2_UNLOGGED_ROWS', rows.length)
    expect(noPwd).toBe(1)
    expect(rows.length).toBe(2)
  })

  it('R2 pending pwd-select renders points and posts login-select with exchange_token', async () => {
    window.history.replaceState({}, '', '/pages-weapp/account-select/index?mode=pwd-select')
    window.sessionStorage.setItem('pwd_login_pending', JSON.stringify({
      exchange_token: 'ex-pending-3805',
      user_id: 'staff-3805',
      contexts: [orgCtxA, customerCtx],
    }))
    const newToken = makeToken({
      sub: 'staff-3805', user_id: 'staff-3805', role: 'STAFF', oid: 'org-3805-a', tid: 'tenant-3805',
      exp: Math.floor(Date.now() / 1000) + 86400,
    })
    const calls = []
    globalThis.fetch = vi.fn(async (input, opts) => {
      const url = String(input)
      const body = opts?.body ? JSON.parse(opts.body) : null
      calls.push({ url, method: (opts?.method || 'GET').toUpperCase(), body })
      if (url.includes('/auth/login-select')) {
        return ok({ access_token: newToken, refresh_token: 'r-pending-3805', expires_in: 3600, token_type: 'Bearer' })
      }
      return ok({})
    })
    render(<AccountSelect />)
    await screen.findByText('卡丹萨西铁营')
    fireEvent.click(screen.getByText('卡丹萨西铁营'))
    await waitFor(() => expect(calls.some((c) => c.url.includes('/auth/login-select'))).toBe(true))
    const selectCall = calls.find((c) => c.url.includes('/auth/login-select'))
    await waitFor(() => expect(window.sessionStorage.getItem('pwd_login_pending')).toBeNull())
    const pendingOk = (
      selectCall
      && selectCall.method === 'POST'
      && selectCall.body
      && selectCall.body.exchange_token === 'ex-pending-3805'
      && selectCall.body.context === 'org-3805-a'
      && window.sessionStorage.getItem('pwd_login_pending') === null
      && window.localStorage.getItem('token') === newToken
    ) ? 1 : 0
    out('R2_PENDING_SELECT_OK', pendingOk)
    expect(pendingOk).toBe(1)
  })
})
