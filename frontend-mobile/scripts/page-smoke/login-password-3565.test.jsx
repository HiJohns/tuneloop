// #3565 R6：登录页账密多上下文 UI 流程（jsdom 真实 render + fireEvent + screen）。
//
// 机器可判定 token（scripts/verify-3565.sh r6）：
//   LOGIN_NEEDS_SELECTION_NO_TOKEN / LOGIN_PENDING_SAVED / LOGIN_NAVIGATE_ACCOUNT_SELECT
//   LOGIN_DIRECT_TOKEN_OK / LOGIN_DIRECT_CONTEXT_SAVED / LOGIN_PLACEHOLDER_USERNAME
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

const orgA = 'org-3565-a'
const orgB = 'org-3565-b'
const orgC = 'org-3565-c'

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

describe('R6 login password multi-context (#3565)', () => {
  it('R6 multi-context returns pending selection; direct token stores context', async () => {
    // Fixture A: needs_context_selection
    const requests = []
    globalThis.fetch = vi.fn(async (input, opts) => {
      const url = String(input)
      requests.push({ url, body: opts?.body ? JSON.parse(opts.body) : null })
      if (url.includes('/auth/login')) {
        return jsonResponse({
          code: 20000,
          data: {
            needs_context_selection: true,
            user_id: 'u3565',
            exchange_token: 'ex-3565',
            contexts: pendingContexts,
          },
        })
      }
      return jsonResponse({ code: 20000, data: {} })
    })

    const viewA = await renderAndSubmitLogin('linwx1978@163.com', 'secret123')
    await waitFor(() => expect(requests.length).toBe(1))
    await waitFor(() => expect(Taro.redirectTo).toHaveBeenCalled())

    const noToken = window.localStorage.getItem('token') === null ? 1 : 0
    const rawPending = window.sessionStorage.getItem('pwd_login_pending')
    let pending = null
    try { pending = JSON.parse(rawPending || 'null') } catch { pending = null }
    const pendingSaved = (
      pending
      && pending.exchange_token === 'ex-3565'
      && Array.isArray(pending.contexts)
      && pending.contexts.length === 4
    ) ? 1 : 0
    const redirectCall = Taro.redirectTo.mock.calls.find(c => c[0] && String(c[0].url || '').includes('/pages-weapp/account-select/index?mode=pwd-select'))
    const navOK = redirectCall ? 1 : 0
    const placeholderOK = screen.queryByPlaceholderText('用户名 / 邮箱 / 手机号') ? 1 : 0

    out('LOGIN_NEEDS_SELECTION_NO_TOKEN', noToken)
    out('LOGIN_PENDING_SAVED', pendingSaved)
    out('LOGIN_NAVIGATE_ACCOUNT_SELECT', navOK)
    out('LOGIN_PLACEHOLDER_USERNAME', placeholderOK)

    expect(noToken).toBe(1)
    expect(pendingSaved).toBe(1)
    expect(navOK).toBe(1)
    expect(placeholderOK).toBe(1)
    viewA.unmount()
    cleanup()

    // Fixture B: direct access_token response
    window.localStorage.clear()
    window.sessionStorage.clear()
    window.localStorage.setItem('agreement_consent_result', 'agree')
    const orgToken = makeToken({
      sub: 'u3565', user_id: 'u3565', role: 'STAFF', oid: orgA, tid: 'tenant-3565',
      fn_roles: ['site_member'], exp: Math.floor(Date.now() / 1000) + 3600,
    })
    const requestsB = []
    globalThis.fetch = vi.fn(async (input, opts) => {
      const url = String(input)
      requestsB.push({ url, body: opts?.body ? JSON.parse(opts.body) : null })
      if (url.includes('/auth/login')) {
        return jsonResponse({
          code: 20000,
          data: { access_token: orgToken, refresh_token: 'refresh-3565', expires_in: 3600, token_type: 'Bearer' },
        })
      }
      return jsonResponse({ code: 20000, data: {} })
    })

    const viewB = await renderAndSubmitLogin('linwx1978@163.com', 'secret123')
    await waitFor(() => expect(requestsB.length).toBe(1))
    await waitFor(() => expect(window.localStorage.getItem('token')).toBe(orgToken))

    const tokenStored = window.localStorage.getItem('token') === orgToken ? 1 : 0
    let savedContext = null
    try { savedContext = JSON.parse(window.localStorage.getItem('login_context') || 'null') } catch { savedContext = null }
    const contextSaved = (savedContext && savedContext.type === 'org' && savedContext.context === orgA) ? 1 : 0
    const refreshStored = window.localStorage.getItem('refresh_token') === 'refresh-3565' ? 1 : 0

    out('LOGIN_DIRECT_TOKEN_OK', tokenStored)
    out('LOGIN_DIRECT_CONTEXT_SAVED', contextSaved)

    expect(tokenStored).toBe(1)
    expect(contextSaved).toBe(1)
    expect(refreshStored).toBe(1)
    viewB.unmount()
  })
})
