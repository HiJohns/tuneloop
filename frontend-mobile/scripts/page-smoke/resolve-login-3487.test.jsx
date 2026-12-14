// #3487 R3：resolveLogin 登录路由回归（mock platform，weapp 逻辑层）。
//
// 单上下文：直登成功、写 login_context / login_contexts、清 wx_accounts_prefetched、
//           不导航 account-select。
// 多上下文：不调 /auth/wx-login-select，导航 /pages-weapp/account-select/index 并保留预取。
//
// 机器可判定 token（scripts/verify-3487.sh r3）：
//   LOGIN_SINGLE_AUTO / LOGIN_SINGLE_CONTEXT_SAVED / LOGIN_PREFETCH_CLEARED
//   LOGIN_MULTI_SELECT_PAGE / LOGIN_MULTI_NO_AUTO
import { describe, it, expect, beforeEach, vi } from 'vitest'

const h = vi.hoisted(() => {
  const makeStore = () => {
    const m = new Map()
    return {
      getItem: (k) => (m.has(k) ? m.get(k) : null),
      setItem: (k, v) => m.set(k, String(v)),
      removeItem: (k) => m.delete(k),
      clear: () => m.clear(),
    }
  }
  const state = {
    storage: makeStore(),
    session: makeStore(),
    cookies: new Map(),
    requests: [],
    navCalls: [],
    alerts: [],
    requestImpl: null,
    env: { isMiniProgram: true, apiBaseUrl: '/api', isDev: false },
    wxLogin: async () => 'wx-code-3487',
    eventBus: { emit: () => {}, on: () => {}, off: () => {} },
  }
  state.cookie = {
    get: (k) => (state.cookies.has(k) ? state.cookies.get(k) : null),
    set: (k, v) => state.cookies.set(k, String(v)),
    remove: (k) => state.cookies.delete(k),
  }
  state.dialog = {
    alert: (m) => state.alerts.push(m),
    confirm: async () => false,
    toast: (m) => state.alerts.push(m),
  }
  state.navigation = {
    navigateTo: (u) => state.navCalls.push(['navigateTo', u]),
    redirectTo: (u) => state.navCalls.push(['redirectTo', u]),
    switchTab: (u) => state.navCalls.push(['switchTab', u]),
    reLaunch: (u) => state.navCalls.push(['reLaunch', u]),
    resetToHome: () => state.navCalls.push(['home']),
    getCurrentPath: () => '/profile',
    getOrigin: () => 'http://localhost',
    redirect: () => {},
    safeBack: () => {},
  }
  return state
})

vi.mock('../../src/platform', () => ({
  storage: h.storage,
  session: h.session,
  cookie: h.cookie,
  request: (...args) => h.requestImpl(...args),
  dialog: h.dialog,
  navigation: h.navigation,
  env: h.env,
  wxLogin: (...args) => h.wxLogin(...args),
  eventBus: h.eventBus,
}))

import { resolveLogin } from '../../src/services/api'

const out = (key, value) => process.stdout.write(`${key}=${value}\n`)

const makeToken = (payload) => `smoke.${btoa(JSON.stringify(payload))}.signature`

const respondWith = (handler) => {
  h.requestImpl = async (url, opts = {}) => {
    h.requests.push({ url: String(url), opts })
    const body = await handler(String(url), opts)
    return { json: async () => body }
  }
}

beforeEach(() => {
  h.storage.clear()
  h.session.clear()
  h.cookies.clear()
  h.requests.length = 0
  h.navCalls.length = 0
  h.alerts.length = 0
  h.env.isMiniProgram = true
})

describe('R3 resolveLogin routing (#3487)', () => {
  it('R3 single context auto-login saves context and clears prefetch; multi context goes to account-select', async () => {
    // Fixture A：1 个顾客上下文
    const singleToken = makeToken({ sub: 'u1', user_id: 'u1', role: 'USER', exp: Math.floor(Date.now() / 1000) + 86400 })
    const singleAccounts = {
      code: 20000,
      data: {
        accounts: [
          {
            user_id: 'u1',
            name: '纯顾客',
            is_customer: true,
            contexts: [{ type: 'customer', label: '顾客', rank: 1, role_badges: ['顾客'] }],
          },
        ],
        exchange_token: 'exchange-single-3487',
      },
    }
    respondWith(async (url) => {
      if (url.includes('/auth/wx-accounts')) return singleAccounts
      if (url.includes('/auth/wx-login-select')) {
        return { code: 20000, data: { access_token: singleToken, expires_in: 3600, refresh_token: 'rf-single' } }
      }
      return { code: 20000, data: {} }
    })

    const singleResult = await resolveLogin('profile')
    const singleSelectCalls = h.requests.filter((r) => r.url.includes('/auth/wx-login-select'))
    const singleNav = h.navCalls.filter((c) => String(c[1]).includes('/pages-weapp/account-select/index'))
    const singleAuto = singleResult === true && singleSelectCalls.length === 1 && singleNav.length === 0 ? 1 : 0
    out('LOGIN_SINGLE_AUTO', singleAuto)
    expect(singleAuto).toBe(1)

    let savedContext = null
    let savedContexts = null
    try { savedContext = JSON.parse(h.storage.getItem('login_context') || 'null') } catch {}
    try { savedContexts = JSON.parse(h.storage.getItem('login_contexts') || 'null') } catch {}
    const contextSaved = savedContext
      && savedContext.type === 'customer'
      && savedContext.context === 'customer'
      && Array.isArray(savedContexts)
      && savedContexts.length === 1
      && savedContexts[0].type === 'customer'
      && savedContexts[0].label === '顾客'
      ? 1
      : 0
    out('LOGIN_SINGLE_CONTEXT_SAVED', contextSaved)
    expect(contextSaved).toBe(1)

    const prefetchCleared = h.session.getItem('wx_accounts_prefetched') === null ? 1 : 0
    out('LOGIN_PREFETCH_CLEARED', prefetchCleared)
    expect(prefetchCleared).toBe(1)

    // Fixture B：2 个登录点（org + customer）
    h.storage.clear()
    h.session.clear()
    h.requests.length = 0
    h.navCalls.length = 0
    const multiAccounts = {
      code: 20000,
      data: {
        accounts: [
          {
            user_id: 'u2',
            name: '员工甲',
            is_customer: false,
            contexts: [
              { type: 'customer', label: '顾客', rank: 1, role_badges: ['顾客'] },
              { type: 'org', org_id: 'org-3487', label: '卡丹萨', rank: 0, role: 'STAFF', role_badges: ['员工'] },
            ],
          },
        ],
        exchange_token: 'exchange-multi-3487',
      },
    }
    respondWith(async (url) => {
      if (url.includes('/auth/wx-accounts')) return multiAccounts
      if (url.includes('/auth/wx-login-select')) {
        return { code: 20000, data: { access_token: singleToken, expires_in: 3600 } }
      }
      return { code: 20000, data: {} }
    })

    const multiResult = await resolveLogin('profile')
    const multiSelectCalls = h.requests.filter((r) => r.url.includes('/auth/wx-login-select'))
    const multiNav = h.navCalls.filter((c) => c[0] === 'navigateTo' && c[1] === '/pages-weapp/account-select/index')
    const multiSelectPage = multiResult === false && multiNav.length === 1 ? 1 : 0
    out('LOGIN_MULTI_SELECT_PAGE', multiSelectPage)
    expect(multiSelectPage).toBe(1)

    const multiKeepsPrefetch = h.session.getItem('wx_accounts_prefetched') !== null ? 1 : 0
    const multiNoAuto = multiSelectCalls.length === 0 && multiKeepsPrefetch === 1 ? 1 : 0
    out('LOGIN_MULTI_NO_AUTO', multiNoAuto)
    expect(multiNoAuto).toBe(1)
  })
})
