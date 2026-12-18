// #3601 R5：登录页 pending 校验与 stale 残留清理（jsdom 真实 render + fireEvent + screen）。
//
// 机器可判定 token（scripts/verify-3601.sh r5）：
//   LOGIN_PENDING_CLEARS_WX_PREFETCH / LOGIN_INVALID_PENDING_BLOCKED /
//   LOGIN_DIRECT_CLEARS_STALE_CONTEXTS / LOGIN_DIRECT_TOKEN_OK / LOGIN_PENDING_NO_TOKEN /
//   LOGIN_DIRECT_CONTEXT_USER_ID
import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { act, render, screen, fireEvent, waitFor, cleanup } from '@testing-library/react'
import Taro from '@tarojs/taro'
import Login from '../../src/pages-weapp/login/Login'
import { dialog } from '../../src/platform'

const out = (key, value) => process.stdout.write(`${key}=${value}\n`)

const reactProps = (el) => {
  const key = Object.keys(el).find(k => k.startsWith('__reactProps$'))
  return key ? el[key] : null
}

const setTaroInput = async (input, value) => {
  await act(async () => {
    const props = reactProps(input)
    props.onInput({ detail: { value }, target: { value } })
  })
}

const jsonResponse = (body, status = 200) => ({
  ok: status < 400,
  status,
  headers: { get: () => 'application/json' },
  json: async () => body,
  text: async () => JSON.stringify(body),
  clone() { return this },
})

const makeToken = (payload) => `smoke.${btoa(JSON.stringify(payload))}.signature`

const orgA = 'org-3601-a'
const orgB = 'org-3601-b'
const orgC = 'org-3601-c'

const pendingContexts = [
  { type: 'org', org_id: orgA, org_name: '卡丹萨西铁营', role: 'STAFF', functional_roles: ['site_member'], label: '卡丹萨西铁营', rank: 0, role_badges: ['员工'] },
  { type: 'org', org_id: orgB, org_name: '海淀店', role: 'ADMIN', functional_roles: [], label: '海淀店', rank: 0, role_badges: ['网点管理员'] },
  { type: 'org', org_id: orgC, org_name: 'cadenza', role: 'OWNER', functional_roles: [], label: 'cadenza', rank: 0, role_badges: ['商户管理员'] },
  { type: 'customer', label: '顾客', rank: 1, role_badges: ['顾客'] },
]

let originalFetch

beforeEach(() => {
  originalFetch = globalThis.fetch
  window.localStorage.clear()
  window.sessionStorage.clear()
  window.localStorage.setItem('agreement_consent_result', 'agree')
  vi.spyOn(dialog, 'toast').mockImplementation(() => {})
  vi.spyOn(Taro, 'redirectTo').mockImplementation(() => {})
  vi.spyOn(Taro, 'switchTab').mockImplementation(() => {})
})

afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
  if (originalFetch) {
    globalThis.fetch = originalFetch
    originalFetch = undefined
  }
})

async function renderAndSubmitLogin(identifier, password) {
  const view = render(<Login />)
  // AgreementCheckbox applies the stored consent result on mount.
  await waitFor(() => expect(window.localStorage.getItem('agreement_consent_result')).toBeNull())
  const inputs = document.querySelectorAll('input')
  expect(inputs.length).toBeGreaterThanOrEqual(2)
  await setTaroInput(inputs[0], identifier)
  await setTaroInput(inputs[1], password)
  const loginButton = Array.from(document.querySelectorAll('button'))
    .find(b => (b.textContent || '').trim() === '登录')
  expect(loginButton).toBeTruthy()
  fireEvent.click(loginButton)
  return view
}

describe('R5 login password pending validation and stale cleanup (#3601)', () => {
  it('R5 valid selection clears wx residue, invalid selection blocked, direct token clears stale contexts', async () => {
    // Fixture A: valid needs_context_selection with stale WeChat residue.
    window.sessionStorage.setItem('wx_accounts_prefetched', JSON.stringify({ accounts: [], ts: Date.now() }))
    window.sessionStorage.setItem('wx_login_token', 'stale-wx-token')
    const requestsA = []
    globalThis.fetch = vi.fn(async (input, opts) => {
      const url = String(input)
      requestsA.push({ url, body: opts?.body ? JSON.parse(opts.body) : null })
      if (url.includes('/auth/login')) {
        return jsonResponse({
          code: 20000,
          data: {
            needs_context_selection: true,
            user_id: 'u3601',
            exchange_token: 'ex-3601',
            contexts: pendingContexts,
          },
        })
      }
      return jsonResponse({ code: 20000, data: {} })
    })

    const viewA = await renderAndSubmitLogin('linwx1978@163.com', 'secret123')
    await waitFor(() => expect(requestsA.length).toBe(1))
    await waitFor(() => expect(Taro.redirectTo).toHaveBeenCalled())

    const noToken = window.localStorage.getItem('token') === null ? 1 : 0
    const clearsWxPrefetch = (
      window.sessionStorage.getItem('wx_accounts_prefetched') === null
      && window.sessionStorage.getItem('wx_login_token') === null
    ) ? 1 : 0
    let pendingA = null
    try { pendingA = JSON.parse(window.sessionStorage.getItem('pwd_login_pending') || 'null') } catch { pendingA = null }
    expect(pendingA && pendingA.exchange_token).toBe('ex-3601')
    viewA.unmount()
    cleanup()

    // Fixture B: needs_context_selection with empty contexts -> blocked, no pending/redirect.
    window.localStorage.clear()
    window.sessionStorage.clear()
    window.localStorage.setItem('agreement_consent_result', 'agree')
    Taro.redirectTo.mockClear()
    dialog.toast.mockClear()
    const requestsB = []
    globalThis.fetch = vi.fn(async (input, opts) => {
      const url = String(input)
      requestsB.push({ url, body: opts?.body ? JSON.parse(opts.body) : null })
      if (url.includes('/auth/login')) {
        return jsonResponse({
          code: 20000,
          data: {
            needs_context_selection: true,
            user_id: 'u3601',
            exchange_token: 'ex-empty',
            contexts: [],
          },
        })
      }
      return jsonResponse({ code: 20000, data: {} })
    })

    const viewB = await renderAndSubmitLogin('linwx1978@163.com', 'secret123')
    await waitFor(() => expect(requestsB.length).toBe(1))
    await waitFor(() => expect(dialog.toast).toHaveBeenCalled())
    await new Promise(resolve => setTimeout(resolve, 0))
    const invalidBlocked = (
      window.sessionStorage.getItem('pwd_login_pending') === null
      && Taro.redirectTo.mock.calls.length === 0
      && window.localStorage.getItem('token') === null
    ) ? 1 : 0
    viewB.unmount()
    cleanup()

    // Fixture C: direct access_token clears stale account contexts/prefetch/wx token.
    window.localStorage.clear()
    window.sessionStorage.clear()
    window.localStorage.setItem('agreement_consent_result', 'agree')
    window.localStorage.setItem('login_contexts', JSON.stringify([{ type: 'customer', label: '顾客' }]))
    window.sessionStorage.setItem('wx_accounts_prefetched', JSON.stringify({ accounts: [{ user_id: 'old' }], ts: Date.now() }))
    window.sessionStorage.setItem('wx_login_token', 'stale-wx-token-c')
    const orgToken = makeToken({
      sub: 'u3601', user_id: 'u3601', role: 'STAFF', oid: orgA, tid: 'tenant-3601',
      fn_roles: ['site_member'], exp: Math.floor(Date.now() / 1000) + 3600,
    })
    const requestsC = []
    globalThis.fetch = vi.fn(async (input, opts) => {
      const url = String(input)
      requestsC.push({ url, body: opts?.body ? JSON.parse(opts.body) : null })
      if (url.includes('/auth/login')) {
        return jsonResponse({
          code: 20000,
          data: { access_token: orgToken, refresh_token: 'refresh-3601', expires_in: 3600, token_type: 'Bearer' },
        })
      }
      return jsonResponse({ code: 20000, data: {} })
    })

    const viewC = await renderAndSubmitLogin('linwx1978@163.com', 'secret123')
    await waitFor(() => expect(requestsC.length).toBe(1))
    await waitFor(() => expect(window.localStorage.getItem('token')).toBe(orgToken))

    const tokenStored = window.localStorage.getItem('token') === orgToken ? 1 : 0
    const directClears = (
      window.localStorage.getItem('login_contexts') === null
      && window.sessionStorage.getItem('wx_accounts_prefetched') === null
      && window.sessionStorage.getItem('wx_login_token') === null
    ) ? 1 : 0
    let loginContextC = null
    try { loginContextC = JSON.parse(window.localStorage.getItem('login_context') || 'null') } catch { loginContextC = null }
    const contextUserId = (loginContextC && loginContextC.user_id === 'u3601') ? 1 : 0

    out('LOGIN_PENDING_CLEARS_WX_PREFETCH', clearsWxPrefetch)
    out('LOGIN_INVALID_PENDING_BLOCKED', invalidBlocked)
    out('LOGIN_DIRECT_CLEARS_STALE_CONTEXTS', directClears)
    out('LOGIN_DIRECT_TOKEN_OK', tokenStored)
    out('LOGIN_PENDING_NO_TOKEN', noToken)
    out('LOGIN_DIRECT_CONTEXT_USER_ID', contextUserId)

    expect(clearsWxPrefetch).toBe(1)
    expect(invalidBlocked).toBe(1)
    expect(directClears).toBe(1)
    expect(tokenStored).toBe(1)
    expect(noToken).toBe(1)
    expect(contextUserId).toBe(1)
    viewC.unmount()
  })
})
