// #3565 R7/R8：登录点选择页 pending 账密选择 + 已登录账号上下文切换（jsdom 真实 render）。
//
// 机器可判定 token（scripts/verify-3565.sh r7 / r8）：
//   R7: PENDING_RENDERS_ORG_COUNT / PENDING_CUSTOMER_ROW / PENDING_CLICK_ORG_LOGIN_SELECT /
//       PENDING_STAFF_TOKEN_STORED / PENDING_LOGIN_CONTEXT_ORG / PENDING_LOGIN_CONTEXTS_SAVED /
//       PENDING_CLEARED / PENDING_NO_WX_ACCOUNTS_CALL / PENDING_EXPIRED_MESSAGE
//   R8: SWITCH_CURRENT_CONTEXTS_FETCHED / SWITCH_CURRENT_ORG_COUNT / SWITCH_WX_DISTINCT_SECTION /
//       SWITCH_WX_SAME_USER_HIDDEN / SWITCH_CLICK_ORG_LOGIN_SELECT / SWITCH_CLICK_WX_SELECT
import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { render, screen, fireEvent, waitFor, cleanup } from '@testing-library/react'
import AccountSelect from '../../src/pages-weapp/account-select/AccountSelect'
import { dialog } from '../../src/platform'

vi.mock('../../src/platform', async () => {
  const actual = await import('../../src/platform/browser')
  return {
    ...actual,
    wxLogin: vi.fn(async () => 'wx-code-3565'),
  }
})

const out = (key, value) => process.stdout.write(`${key}=${value}\n`)

const jsonResponse = (body, status = 200) => ({
  ok: status < 400,
  status,
  headers: { get: () => 'application/json' },
  json: async () => body,
  text: async () => JSON.stringify(body),
  clone() { return this },
})

const orgA = 'org-3565-a'
const orgB = 'org-3565-b'
const orgC = 'org-3565-c'
const userA = 'user-3565-a'
const userB = 'user-3565-b'

const currentContexts = [
  { type: 'org', org_id: orgA, org_name: '卡丹萨西铁营', role: 'STAFF', functional_roles: ['site_member'], label: '卡丹萨西铁营', rank: 0, role_badges: ['员工'] },
  { type: 'org', org_id: orgB, org_name: '海淀店', role: 'ADMIN', functional_roles: [], label: '海淀店', rank: 0, role_badges: ['网点管理员'] },
  { type: 'org', org_id: orgC, org_name: 'cadenza', role: 'OWNER', functional_roles: [], label: 'cadenza', rank: 0, role_badges: ['商户管理员'] },
]

const pendingContexts = [
  ...currentContexts,
  { type: 'customer', label: '顾客', rank: 1, role_badges: ['顾客'] },
]

const makeToken = (payload) => `smoke.${btoa(JSON.stringify(payload))}.signature`
const staffToken = makeToken({
  sub: userA, user_id: userA, role: 'STAFF', oid: orgA, tid: 'tenant-3565',
  fn_roles: ['site_member'], exp: Math.floor(Date.now() / 1000) + 86400,
})
const switchedToken = makeToken({
  sub: userA, user_id: userA, role: 'STAFF', oid: orgA, tid: 'tenant-3565',
  fn_roles: ['site_member'], exp: Math.floor(Date.now() / 1000) + 86400,
})

let originalFetch

beforeEach(() => {
  originalFetch = globalThis.fetch
  window.localStorage.clear()
  window.sessionStorage.clear()
  vi.spyOn(dialog, 'toast').mockImplementation(() => {})
})

afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
  if (originalFetch) {
    globalThis.fetch = originalFetch
    originalFetch = undefined
  }
})

describe('R7 account-select pending password selection (#3565)', () => {
  it('R7 pending renders org+customer, login-select stores token, clears pending, no wx call; 40110 expires', async () => {
    window.sessionStorage.setItem('pwd_login_pending', JSON.stringify({
      exchange_token: 'ex-3565',
      user_id: userA,
      contexts: pendingContexts,
    }))
    // Stale keys that must be cleared on success.
    window.sessionStorage.setItem('wx_accounts_prefetched', JSON.stringify({ accounts: [], ts: Date.now() }))
    window.sessionStorage.setItem('wx_login_token', 'stale-wx-token')

    const calls = []
    globalThis.fetch = vi.fn(async (input, opts) => {
      const url = String(input)
      const body = opts?.body ? JSON.parse(opts.body) : null
      calls.push({ url, body, headers: opts?.headers || {} })
      if (url.includes('/auth/login-select')) {
        return jsonResponse({
          code: 20000,
          data: { access_token: staffToken, refresh_token: 'refresh-3565', expires_in: 3600, token_type: 'Bearer' },
        })
      }
      return jsonResponse({ code: 20000, data: {} })
    })

    const view = render(<AccountSelect />)
    await waitFor(() => expect(screen.getByText('卡丹萨西铁营')).toBeTruthy())

    const orgCount = ['卡丹萨西铁营', '海淀店', 'cadenza'].filter(l => screen.queryByText(l)).length
    const customerRow = screen.queryAllByText('顾客').length > 0 ? 1 : 0
    out('PENDING_RENDERS_ORG_COUNT', orgCount)
    out('PENDING_CUSTOMER_ROW', customerRow)
    expect(orgCount).toBe(3)
    expect(customerRow).toBe(1)

    fireEvent.click(screen.getByText('卡丹萨西铁营'))
    await waitFor(() => expect(calls.some(c => c.url.includes('/auth/login-select'))).toBe(true))
    await waitFor(() => expect(window.localStorage.getItem('token')).toBe(staffToken))

    const loginSelectCall = calls.find(c => c.url.includes('/auth/login-select'))
    const clickOK = (loginSelectCall && loginSelectCall.body && loginSelectCall.body.exchange_token === 'ex-3565' && loginSelectCall.body.context === orgA) ? 1 : 0
    const tokenStored = window.localStorage.getItem('token') === staffToken ? 1 : 0
    let loginContext = null
    try { loginContext = JSON.parse(window.localStorage.getItem('login_context') || 'null') } catch { loginContext = null }
    const contextOrg = (loginContext && loginContext.type === 'org' && loginContext.context === orgA) ? 1 : 0
    let savedContexts = []
    try { savedContexts = JSON.parse(window.localStorage.getItem('login_contexts') || '[]') } catch { savedContexts = [] }
    const contextsSaved = (Array.isArray(savedContexts) && savedContexts.length === 4) ? 1 : 0
    const cleared = (
      window.sessionStorage.getItem('pwd_login_pending') === null
      && window.sessionStorage.getItem('wx_accounts_prefetched') === null
      && window.sessionStorage.getItem('wx_login_token') === null
    ) ? 1 : 0
    const noWxAccountsCall = calls.some(c => c.url.includes('/auth/wx-accounts')) ? 0 : 1

    out('PENDING_CLICK_ORG_LOGIN_SELECT', clickOK)
    out('PENDING_STAFF_TOKEN_STORED', tokenStored)
    out('PENDING_LOGIN_CONTEXT_ORG', contextOrg)
    out('PENDING_LOGIN_CONTEXTS_SAVED', contextsSaved)
    out('PENDING_CLEARED', cleared)
    out('PENDING_NO_WX_ACCOUNTS_CALL', noWxAccountsCall)

    expect(clickOK).toBe(1)
    expect(tokenStored).toBe(1)
    expect(contextOrg).toBe(1)
    expect(contextsSaved).toBe(1)
    expect(cleared).toBe(1)
    expect(noWxAccountsCall).toBe(1)
    view.unmount()
    cleanup()

    // 40110 expired path: show expired message and clear pending.
    window.localStorage.clear()
    window.sessionStorage.clear()
    window.sessionStorage.setItem('pwd_login_pending', JSON.stringify({
      exchange_token: 'expired-ex-3565',
      user_id: userA,
      contexts: pendingContexts,
    }))
    const expiredCalls = []
    globalThis.fetch = vi.fn(async (input, opts) => {
      const url = String(input)
      expiredCalls.push({ url, body: opts?.body ? JSON.parse(opts.body) : null })
      if (url.includes('/auth/login-select')) {
        return jsonResponse({ code: 40110, message: '登录凭证已过期，请重新登录' })
      }
      return jsonResponse({ code: 20000, data: {} })
    })
    render(<AccountSelect />)
    await waitFor(() => expect(screen.getByText('卡丹萨西铁营')).toBeTruthy())
    fireEvent.click(screen.getByText('卡丹萨西铁营'))
    await waitFor(() => expect(expiredCalls.some(c => c.url.includes('/auth/login-select'))).toBe(true))
    await waitFor(() => expect(window.sessionStorage.getItem('pwd_login_pending')).toBeNull())
    await waitFor(() => expect(document.body.textContent || '').toContain('过期'))
    const expiredOK = (window.sessionStorage.getItem('pwd_login_pending') === null && (document.body.textContent || '').includes('过期')) ? 1 : 0
    out('PENDING_EXPIRED_MESSAGE', expiredOK)
    expect(expiredOK).toBe(1)
  })
})

describe('R8 account-select logged-in context switch (#3565)', () => {
  const setLoggedInUser = () => {
    window.localStorage.setItem('token', staffToken)
    window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
  }

  it('R8 current account contexts shown, distinct wx accounts section, clicks route to correct endpoints; same user hidden', async () => {
    // Fixture A: wx accounts belong to a different user (userB customer).
    setLoggedInUser()
    const callsA = []
    globalThis.fetch = vi.fn(async (input, opts) => {
      const url = String(input)
      const body = opts?.body ? JSON.parse(opts.body) : null
      const headers = opts?.headers || {}
      callsA.push({ url, method: (opts?.method || 'GET').toUpperCase(), body, headers })
      if (url.includes('/auth/login-contexts')) {
        return jsonResponse({ code: 20000, data: { user_id: userA, contexts: currentContexts } })
      }
      if (url.includes('/auth/wx-accounts')) {
        return jsonResponse({
          code: 20000,
          data: {
            openid: 'openid-3565',
            accounts: [{
              user_id: userB,
              name: '顾客乙',
              is_customer: true,
              contexts: [{ type: 'customer', label: '顾客', rank: 1, role_badges: ['顾客'] }],
            }],
            exchange_token: 'wx-ex-3565',
          },
        })
      }
      if (url.includes('/auth/login-select')) {
        return jsonResponse({
          code: 20000,
          data: { access_token: switchedToken, refresh_token: 'r-switch', expires_in: 3600, token_type: 'Bearer' },
        })
      }
      if (url.includes('/auth/wx-login-select')) {
        return jsonResponse({
          code: 20000,
          data: { access_token: switchedToken, refresh_token: 'r-wx', expires_in: 3600, token_type: 'Bearer' },
        })
      }
      return jsonResponse({ code: 20000, data: {} })
    })

    const viewA = render(<AccountSelect />)
    await waitFor(() => expect(screen.getByText('当前账号登录点')).toBeTruthy())
    await waitFor(() => expect(screen.getByText('当前微信绑定账号')).toBeTruthy())

    const contextsFetched = callsA.some(c => c.url.includes('/auth/login-contexts')) ? 1 : 0
    const curOrgCount = ['卡丹萨西铁营', '海淀店', 'cadenza'].filter(l => screen.queryByText(l)).length
    const distinctWx = (document.body.textContent || '').includes('当前微信绑定账号') && screen.queryAllByText('顾客').length > 0 ? 1 : 0
    out('SWITCH_CURRENT_CONTEXTS_FETCHED', contextsFetched)
    out('SWITCH_CURRENT_ORG_COUNT', curOrgCount)
    out('SWITCH_WX_DISTINCT_SECTION', distinctWx)
    expect(contextsFetched).toBe(1)
    expect(curOrgCount).toBe(3)
    expect(distinctWx).toBe(1)

    // Click current account org -> POST /auth/login-select {context} with bearer.
    fireEvent.click(screen.getByText('卡丹萨西铁营'))
    await waitFor(() => expect(callsA.some(c => c.url.includes('/auth/login-select'))).toBe(true))
    const selectCall = callsA.find(c => c.url.includes('/auth/login-select'))
    const clickOrg = (
      selectCall
      && selectCall.method === 'POST'
      && selectCall.body && selectCall.body.context === orgA
      && !selectCall.body.exchange_token
      && selectCall.headers && String(selectCall.headers.Authorization || '').startsWith('Bearer ')
    ) ? 1 : 0
    out('SWITCH_CLICK_ORG_LOGIN_SELECT', clickOrg)
    expect(clickOrg).toBe(1)

    // Click wx-bound customer -> existing /auth/wx-login-select path.
    const customerNodes = screen.queryAllByText('顾客')
    expect(customerNodes.length).toBeGreaterThan(0)
    fireEvent.click(customerNodes[0])
    await waitFor(() => expect(callsA.some(c => c.url.includes('/auth/wx-login-select'))).toBe(true))
    const wxCall = callsA.find(c => c.url.includes('/auth/wx-login-select'))
    const clickWx = (
      wxCall
      && wxCall.body
      && wxCall.body.exchange_token === 'wx-ex-3565'
      && wxCall.body.context === 'customer'
    ) ? 1 : 0
    out('SWITCH_CLICK_WX_SELECT', clickWx)
    expect(clickWx).toBe(1)
    viewA.unmount()
    cleanup()

    // Fixture B: wx account belongs to the same user (userA) -> hidden.
    window.localStorage.clear()
    window.sessionStorage.clear()
    setLoggedInUser()
    globalThis.fetch = vi.fn(async (input) => {
      const url = String(input)
      if (url.includes('/auth/login-contexts')) {
        return jsonResponse({ code: 20000, data: { user_id: userA, contexts: currentContexts } })
      }
      if (url.includes('/auth/wx-accounts')) {
        return jsonResponse({
          code: 20000,
          data: {
            openid: 'openid-3565',
            accounts: [{ user_id: userA, name: '员工甲', contexts: currentContexts }],
            exchange_token: 'wx-ex-same',
          },
        })
      }
      return jsonResponse({ code: 20000, data: {} })
    })
    render(<AccountSelect />)
    await waitFor(() => expect(screen.getByText('当前账号登录点')).toBeTruthy())
    await waitFor(() => expect(window.sessionStorage.getItem('wx_login_token')).toBe('wx-ex-same'))
    const sameHidden = (!(document.body.textContent || '').includes('当前微信绑定账号') && screen.queryByText('顾客') === null) ? 1 : 0
    out('SWITCH_WX_SAME_USER_HIDDEN', sameHidden)
    expect(sameHidden).toBe(1)
  })
})
