// #3601 R2/R3/R4：登录点选择页当前账号加载失败隔离、pwd-select 失效态、跨账号提示（jsdom 真实 render）。
//
// 机器可判定 token（scripts/verify-3601.sh r2 / r3 / r4）：
//   R2: CURRENT_FAIL_ERROR_SHOWN / CURRENT_FAIL_NO_WX_CALL / CURRENT_FAIL_NO_OTHER_ACCOUNT /
//       CURRENT_RETRY_RECOVERED / CURRENT_RETRY_ORG_COUNT
//   R3: PWD_MODE_MISSING_EXPIRED_SHOWN / PWD_MODE_MISSING_NO_WX_CALL /
//       PWD_MODE_MISSING_NO_OTHER_ACCOUNT / PWD_MODE_INVALID_PENDING_CLEARED /
//       PWD_MODE_BACK_TO_LOGIN / PWD_MODE_PENDING_NO_STALE_BADGE
//   R4: WX_DIFF_CURRENT_ORG_COUNT / WX_DIFF_SECTION_TITLE / WX_DIFF_WARNING_SHOWN /
//       WX_DIFF_WX_CUSTOMER_ROW / WX_DIFF_WX_CLICK_ENDPOINT / WX_SAME_HIDDEN_NO_HINT /
//       WX_DIFF_GREETING_ISOLATED / WX_DIFF_SUBTITLE_CURRENT / WX_DIFF_WX_ACCOUNT_NAME /
//       WX_DIFF_BADGE_SINGLE / WX_DIFF_BADGE_ISOLATED / WX_DIFF_BADGE_USER_SCOPED
import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { render, screen, fireEvent, waitFor, cleanup } from '@testing-library/react'
import Taro from '@tarojs/taro'
import AccountSelect from '../../src/pages-weapp/account-select/AccountSelect'
import { dialog } from '../../src/platform'
import { currentLoginPointKey, isCurrentLoginPoint } from '../../src/utils/accountSelect.mjs'

vi.mock('../../src/platform', async () => {
  const actual = await import('../../src/platform/browser')
  return {
    ...actual,
    wxLogin: vi.fn(async () => 'wx-code-3601'),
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

const orgA = 'org-3601-a'
const orgB = 'org-3601-b'
const orgC = 'org-3601-c'
const userA = 'user-3601-a'
const userB = 'user-3601-b'

const currentOrgContexts = [
  { type: 'org', org_id: orgA, org_name: '卡丹萨西铁营', role: 'STAFF', functional_roles: ['site_member'], label: '卡丹萨西铁营', rank: 0, role_badges: ['员工'] },
  { type: 'org', org_id: orgB, org_name: '海淀店', role: 'ADMIN', functional_roles: [], label: '海淀店', rank: 0, role_badges: ['网点管理员'] },
  { type: 'org', org_id: orgC, org_name: 'cadenza', role: 'OWNER', functional_roles: [], label: 'cadenza', rank: 0, role_badges: ['商户管理员'] },
]
const currentContextsWithCustomer = [
  ...currentOrgContexts,
  { type: 'customer', label: '顾客', rank: 1, role_badges: ['顾客'] },
]
const wxUserB = {
  user_id: userB,
  name: '林维训',
  is_customer: true,
  contexts: [{ type: 'customer', label: '顾客', rank: 1, role_badges: ['顾客'] }],
}

const makeToken = (payload) => `smoke.${btoa(JSON.stringify(payload))}.signature`
const staffToken = makeToken({
  sub: userA, user_id: userA, role: 'STAFF', oid: orgA, tid: 'tenant-3601',
  fn_roles: ['site_member'], exp: Math.floor(Date.now() / 1000) + 86400,
})
const switchedToken = makeToken({
  sub: userA, user_id: userA, role: 'STAFF', oid: orgA, tid: 'tenant-3601',
  fn_roles: ['site_member'], exp: Math.floor(Date.now() / 1000) + 86400,
})

const setLoggedInUser = () => {
  window.localStorage.setItem('token', staffToken)
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const CURRENT_ERROR_TEXT = '无法加载当前账号登录点，请重试'
const EXPIRED_TEXT = '登录选择已失效，请返回重新登录'
const WX_DIFF_HINT = '该微信绑定账号与当前登录账号不同，切换后将使用该账号登录'

let originalFetch

beforeEach(() => {
  originalFetch = globalThis.fetch
  window.localStorage.clear()
  window.sessionStorage.clear()
  window.history.replaceState({}, '', '/')
  vi.spyOn(dialog, 'toast').mockImplementation(() => {})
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

describe('R2 account-select current-login-contexts failure isolation (#3601)', () => {
  it('R2 current contexts failure shows error, no wx fallback, retry recovers', async () => {
    setLoggedInUser()
    let contextCalls = 0
    const calls = []
    globalThis.fetch = vi.fn(async (input, opts) => {
      const url = String(input)
      calls.push({ url, method: (opts?.method || 'GET').toUpperCase(), body: opts?.body ? JSON.parse(opts.body) : null })
      if (url.includes('/auth/login-contexts')) {
        contextCalls += 1
        if (contextCalls === 1) {
          return jsonResponse({ code: 50001, message: '登录服务暂不可用，请稍后重试' }, 500)
        }
        return jsonResponse({ code: 20000, data: { user_id: userA, contexts: currentContextsWithCustomer } })
      }
      if (url.includes('/auth/wx-accounts')) {
        return jsonResponse({
          code: 20000,
          data: { openid: 'openid-3601', accounts: [wxUserB], exchange_token: 'wx-ex-3601' },
        })
      }
      return jsonResponse({ code: 20000, data: {} })
    })

    render(<AccountSelect />)
    await waitFor(() => expect(screen.getByText(CURRENT_ERROR_TEXT)).toBeTruthy())

    const errorShown = screen.queryByText(CURRENT_ERROR_TEXT) ? 1 : 0
    const noWxCall = calls.some(c => c.url.includes('/auth/wx-accounts')) ? 0 : 1
    const failureBody = document.body.textContent || ''
    const noOtherAccount = (!failureBody.includes('顾客') && screen.queryByText('当前账号登录点') === null) ? 1 : 0

    expect(errorShown).toBe(1)
    expect(noWxCall).toBe(1)
    expect(noOtherAccount).toBe(1)

    fireEvent.click(screen.getByText('重试'))
    await waitFor(() => expect(contextCalls).toBe(2))
    await waitFor(() => expect(screen.getByText('卡丹萨西铁营')).toBeTruthy())
    await waitFor(() => expect(screen.queryByText(CURRENT_ERROR_TEXT)).toBeNull())

    const orgCount = ['卡丹萨西铁营', '海淀店', 'cadenza'].filter(l => screen.queryByText(l)).length
    const retryRecovered = (screen.queryByText(CURRENT_ERROR_TEXT) === null && orgCount === 3) ? 1 : 0

    out('CURRENT_FAIL_ERROR_SHOWN', errorShown)
    out('CURRENT_FAIL_NO_WX_CALL', noWxCall)
    out('CURRENT_FAIL_NO_OTHER_ACCOUNT', noOtherAccount)
    out('CURRENT_RETRY_RECOVERED', retryRecovered)
    out('CURRENT_RETRY_ORG_COUNT', orgCount)

    expect(retryRecovered).toBe(1)
    expect(orgCount).toBe(3)
  })
})

describe('R3 account-select pwd-select pending missing/corrupt (#3601)', () => {
  it('R3 missing or corrupt pending shows expired state and returns to login without wx call', async () => {
    // Fixture A: ?mode=pwd-select with no pending payload.
    window.history.replaceState({}, '', '/pages-weapp/account-select/index?mode=pwd-select')
    const callsA = []
    globalThis.fetch = vi.fn(async (input, opts) => {
      callsA.push({ url: String(input), body: opts?.body ? JSON.parse(opts.body) : null })
      return jsonResponse({ code: 20000, data: {} })
    })

    const viewA = render(<AccountSelect />)
    await waitFor(() => expect(screen.getByText(EXPIRED_TEXT)).toBeTruthy())
    const expiredShown = screen.queryByText(EXPIRED_TEXT) ? 1 : 0
    const noWxCallA = callsA.some(c => c.url.includes('/auth/wx-accounts')) ? 0 : 1
    const bodyA = document.body.textContent || ''
    const noOtherAccount = (!bodyA.includes('顾客') && screen.queryByText('当前账号登录点') === null) ? 1 : 0

    fireEvent.click(screen.getByText('返回登录'))
    await waitFor(() => expect(Taro.redirectTo).toHaveBeenCalled())
    const backCall = Taro.redirectTo.mock.calls.find(c => c[0] && c[0].url === '/pages-weapp/login/index')
    const backToLogin = backCall ? 1 : 0

    expect(expiredShown).toBe(1)
    expect(noWxCallA).toBe(1)
    expect(noOtherAccount).toBe(1)
    expect(backToLogin).toBe(1)
    viewA.unmount()
    cleanup()

    // Fixture B: corrupt pending payload must be cleared, no wx call, expired shown.
    Taro.redirectTo.mockClear()
    window.history.replaceState({}, '', '/pages-weapp/account-select/index?mode=pwd-select')
    window.sessionStorage.setItem('pwd_login_pending', '{bad')
    const callsB = []
    globalThis.fetch = vi.fn(async (input, opts) => {
      callsB.push({ url: String(input), body: opts?.body ? JSON.parse(opts.body) : null })
      return jsonResponse({ code: 20000, data: {} })
    })

    const viewB = render(<AccountSelect />)
    await waitFor(() => expect(screen.getByText(EXPIRED_TEXT)).toBeTruthy())
    await waitFor(() => expect(window.sessionStorage.getItem('pwd_login_pending')).toBeNull())
    const invalidCleared = window.sessionStorage.getItem('pwd_login_pending') === null ? 1 : 0
    const noWxCallB = callsB.some(c => c.url.includes('/auth/wx-accounts')) ? 0 : 1
    const noWxCall = (noWxCallA && noWxCallB) ? 1 : 0
    viewB.unmount()
    cleanup()

    // Fixture C: valid pending + stale login_context from a previous account.
    // Pending rows must not inherit the old badge and must stay clickable.
    window.localStorage.clear()
    window.sessionStorage.clear()
    window.history.replaceState({}, '', '/pages-weapp/account-select/index?mode=pwd-select')
    window.localStorage.setItem('login_context', JSON.stringify({ type: 'customer', context: 'customer' }))
    window.sessionStorage.setItem('pwd_login_pending', JSON.stringify({
      exchange_token: 'ex-r3-3601',
      user_id: userA,
      contexts: currentContextsWithCustomer,
    }))
    const callsC = []
    globalThis.fetch = vi.fn(async (input, opts) => {
      const url = String(input)
      const body = opts?.body ? JSON.parse(opts.body) : null
      callsC.push({ url, method: (opts?.method || 'GET').toUpperCase(), body })
      if (url.includes('/auth/login-select')) {
        return jsonResponse({
          code: 20000,
          data: { access_token: staffToken, refresh_token: 'r-r3', expires_in: 3600, token_type: 'Bearer' },
        })
      }
      return jsonResponse({ code: 20000, data: {} })
    })
    render(<AccountSelect />)
    await waitFor(() => expect(screen.queryAllByText('顾客').length).toBeGreaterThan(0))
    const pendingBadgeCount = screen.queryAllByText('当前登录点').length
    fireEvent.click(screen.queryAllByText('顾客')[0])
    await waitFor(() => expect(callsC.some(c => c.url.includes('/auth/login-select'))).toBe(true))
    const pendingSelect = callsC.find(c => c.url.includes('/auth/login-select'))
    const pendingClickOk = (
      pendingSelect
      && pendingSelect.body
      && pendingSelect.body.exchange_token === 'ex-r3-3601'
      && pendingSelect.body.context === 'customer'
    ) ? 1 : 0
    const pendingNoStaleBadge = (pendingBadgeCount === 0 && pendingClickOk === 1) ? 1 : 0

    out('PWD_MODE_MISSING_EXPIRED_SHOWN', expiredShown)
    out('PWD_MODE_MISSING_NO_WX_CALL', noWxCall)
    out('PWD_MODE_MISSING_NO_OTHER_ACCOUNT', noOtherAccount)
    out('PWD_MODE_INVALID_PENDING_CLEARED', invalidCleared)
    out('PWD_MODE_BACK_TO_LOGIN', backToLogin)
    out('PWD_MODE_PENDING_NO_STALE_BADGE', pendingNoStaleBadge)

    expect(noWxCall).toBe(1)
    expect(invalidCleared).toBe(1)
    expect(pendingNoStaleBadge).toBe(1)
  })
})

describe('R4 account-select cross-account warning (#3601)', () => {
  it('R4 distinct wx account shows warning and wx click routes to wx-login-select; same user hidden', async () => {
    // Fixture A: logged-in userA; WeChat-bound account belongs to userB.
    setLoggedInUser()
    window.localStorage.setItem('login_context', JSON.stringify({
      type: 'customer', context: 'customer', user_id: userA,
    }))
    const callsA = []
    globalThis.fetch = vi.fn(async (input, opts) => {
      const url = String(input)
      const body = opts?.body ? JSON.parse(opts.body) : null
      callsA.push({ url, method: (opts?.method || 'GET').toUpperCase(), body })
      if (url.includes('/auth/login-contexts')) {
        return jsonResponse({ code: 20000, data: { user_id: userA, contexts: currentContextsWithCustomer } })
      }
      if (url.includes('/auth/wx-accounts')) {
        return jsonResponse({
          code: 20000,
          data: { openid: 'openid-3601', accounts: [wxUserB], exchange_token: 'wx-ex-3601' },
        })
      }
      if (url.includes('/auth/wx-login-select')) {
        return jsonResponse({
          code: 20000,
          data: { access_token: switchedToken, refresh_token: 'r-wx', expires_in: 3600, token_type: 'Bearer' },
        })
      }
      if (url.includes('/auth/login-select')) {
        return jsonResponse({
          code: 20000,
          data: { access_token: switchedToken, refresh_token: 'r-cur', expires_in: 3600, token_type: 'Bearer' },
        })
      }
      return jsonResponse({ code: 20000, data: {} })
    })

    const viewA = render(<AccountSelect />)
    await waitFor(() => expect(screen.getByText('当前账号登录点')).toBeTruthy())
    await waitFor(() => expect(screen.getByText('当前微信绑定账号')).toBeTruthy())
    await waitFor(() => expect(screen.getByText(WX_DIFF_HINT)).toBeTruthy())

    const bodyTextA = document.body.textContent || ''
    const orgCount = ['卡丹萨西铁营', '海淀店', 'cadenza'].filter(l => screen.queryByText(l)).length
    const sectionTitle = bodyTextA.includes('当前微信绑定账号') ? 1 : 0
    const warningShown = screen.queryByText(WX_DIFF_HINT) ? 1 : 0
    const wxAccountName = bodyTextA.includes('微信账号：林维训') ? 1 : 0
    const greetingIsolated = (
      screen.queryByText('选择登录点') !== null
      && !bodyTextA.includes('欢迎 林维训')
    ) ? 1 : 0
    const subtitleCurrent = (
      screen.queryByText('当前账号有 4 个登录点') !== null
      && !bodyTextA.includes('该微信关联了')
    ) ? 1 : 0
    const customerRows = screen.queryAllByText('顾客')
    const wxCustomerRow = customerRows.length > 0 ? 1 : 0
    const rowTextFor = (el) => {
      let node = el
      while (node && node.parentElement) {
        const txt = node.textContent || ''
        if (txt.includes('登录') && txt.length < 100) return txt
        node = node.parentElement
      }
      return ''
    }
    const rowTexts = customerRows.map(rowTextFor)
    const badgeCount = screen.queryAllByText('当前登录点').length
    const currentRowHasBadge = (rowTexts[0] || '').includes('当前登录点')
    const wxRowText = rowTexts[rowTexts.length - 1] || ''
    const badgeSingle = (badgeCount === 1 && currentRowHasBadge) ? 1 : 0
    const badgeIsolated = (badgeCount === 1 && !wxRowText.includes('当前登录点')) ? 1 : 0

    const keyA = currentLoginPointKey({ type: 'customer', context: 'customer', user_id: userA })
    const keyB = currentLoginPointKey({ type: 'customer', context: 'customer', user_id: userB })
    const badgeUserScoped = (
      keyA !== keyB
      && isCurrentLoginPoint({ type: 'customer', context: 'customer', user_id: userA }, keyA)
      && !isCurrentLoginPoint({ type: 'customer', context: 'customer', user_id: userB }, keyA)
    ) ? 1 : 0

    expect(orgCount).toBe(3)
    expect(sectionTitle).toBe(1)
    expect(warningShown).toBe(1)
    expect(wxCustomerRow).toBe(1)
    expect(wxAccountName).toBe(1)
    expect(greetingIsolated).toBe(1)
    expect(subtitleCurrent).toBe(1)
    expect(badgeSingle).toBe(1)
    expect(badgeIsolated).toBe(1)
    expect(badgeUserScoped).toBe(1)

    // Current-account customer row renders first; last matching row is the wx-bound section.
    fireEvent.click(customerRows[customerRows.length - 1])
    await waitFor(() => expect(callsA.some(c => c.url.includes('/auth/wx-login-select'))).toBe(true))
    const wxCall = callsA.find(c => c.url.includes('/auth/wx-login-select'))
    const wxClickEndpoint = (
      wxCall
      && wxCall.method === 'POST'
      && wxCall.body
      && wxCall.body.exchange_token === 'wx-ex-3601'
      && wxCall.body.context === 'customer'
    ) ? 1 : 0

    out('WX_DIFF_CURRENT_ORG_COUNT', orgCount)
    out('WX_DIFF_SECTION_TITLE', sectionTitle)
    out('WX_DIFF_WARNING_SHOWN', warningShown)
    out('WX_DIFF_WX_CUSTOMER_ROW', wxCustomerRow)
    out('WX_DIFF_WX_CLICK_ENDPOINT', wxClickEndpoint)
    out('WX_DIFF_GREETING_ISOLATED', greetingIsolated)
    out('WX_DIFF_SUBTITLE_CURRENT', subtitleCurrent)
    out('WX_DIFF_WX_ACCOUNT_NAME', wxAccountName)
    out('WX_DIFF_BADGE_SINGLE', badgeSingle)
    out('WX_DIFF_BADGE_ISOLATED', badgeIsolated)
    out('WX_DIFF_BADGE_USER_SCOPED', badgeUserScoped)
    expect(wxClickEndpoint).toBe(1)

    viewA.unmount()
    cleanup()

    // Fixture B: WeChat-bound account belongs to the same userA -> hidden, no hint.
    window.localStorage.clear()
    window.sessionStorage.clear()
    setLoggedInUser()
    globalThis.fetch = vi.fn(async (input) => {
      const url = String(input)
      if (url.includes('/auth/login-contexts')) {
        return jsonResponse({ code: 20000, data: { user_id: userA, contexts: currentContextsWithCustomer } })
      }
      if (url.includes('/auth/wx-accounts')) {
        return jsonResponse({
          code: 20000,
          data: {
            openid: 'openid-3601',
            accounts: [{ user_id: userA, name: '员工甲', contexts: currentContextsWithCustomer }],
            exchange_token: 'wx-ex-same',
          },
        })
      }
      return jsonResponse({ code: 20000, data: {} })
    })

    render(<AccountSelect />)
    await waitFor(() => expect(screen.getByText('当前账号登录点')).toBeTruthy())
    await waitFor(() => expect(window.sessionStorage.getItem('wx_login_token')).toBe('wx-ex-same'))
    const sameBody = document.body.textContent || ''
    const sameHidden = (!sameBody.includes('当前微信绑定账号') && screen.queryByText(WX_DIFF_HINT) === null) ? 1 : 0

    out('WX_SAME_HIDDEN_NO_HINT', sameHidden)
    expect(sameHidden).toBe(1)
  })
})
