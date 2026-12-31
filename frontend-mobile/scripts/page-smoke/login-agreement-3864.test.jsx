// #3864 R1：weapp 登录页不再强制协议勾选，微信/账密登录无同意键均可提交（jsdom 真实 render + fireEvent + DOM）。
//
// 机器可判定 token（scripts/verify-3864.sh r1）：
//   LOGIN_NO_AGREEMENT_CHECKBOX / LOGIN_NO_CONSENT_GATE_WX / LOGIN_NO_CONSENT_GATE_PWD
//   LOGIN_NO_BLOCK_TOAST / LOGIN_NO_CONSENT_REDIRECT / R1_VITEST_EXIT
import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { act, render, screen, fireEvent, waitFor, cleanup } from '@testing-library/react'
import Taro from '@tarojs/taro'
import Login from '../../src/pages-weapp/login/Login'
import { dialog } from '../../src/platform'

vi.mock('../../src/platform', async () => {
  const actual = await import('../../src/platform/index.weapp')
  const env = { ...actual.env, apiBaseUrl: '/api' }
  return { ...actual, env }
})

const emit = (key, value) => process.stdout.write(`${key}=${value}\n`)

const reactProps = (el) => {
  const key = Object.keys(el).find((k) => k.startsWith('__reactProps$'))
  return key ? el[key] : null
}

const setTaroInput = async (input, value) => {
  await act(async () => {
    const props = reactProps(input)
    props.onInput({ detail: { value }, target: { value } })
  })
}

const makeToken = (payload) => `smoke.${btoa(JSON.stringify(payload))}.signature`

// Taro spies shared by the network tests; `request` response is supplied per test.
const setupTaro = (requestHandler) => {
  const requests = []
  vi.spyOn(Taro, 'login').mockImplementation((opts = {}) => {
    opts.success?.({ code: 'wx-3864' })
    return Promise.resolve({})
  })
  vi.spyOn(Taro, 'request').mockImplementation((opts = {}) => {
    const url = String(opts.url || '')
    const data = opts.data
    requests.push({ url, data })
    requestHandler(opts, url, data)
    return Promise.resolve({})
  })
  vi.spyOn(Taro, 'navigateTo').mockImplementation(() => {})
  vi.spyOn(Taro, 'redirectTo').mockImplementation(() => {})
  vi.spyOn(Taro, 'switchTab').mockImplementation(() => {})
  vi.spyOn(Taro, 'showLoading').mockImplementation(() => {})
  vi.spyOn(Taro, 'hideLoading').mockImplementation(() => {})
  vi.spyOn(Taro, 'getCurrentPages').mockReturnValue([])
  return requests
}

const blockedToastCalls = () => (dialog.toast.mock.calls || [])
  .map((c) => String(c[0]))
  .filter((m) => m.includes('请阅读并同意'))

describe('R1 login page removes forced agreement (#3864)', () => {
  beforeEach(() => {
    window.localStorage.clear()
    window.sessionStorage.clear()
    vi.spyOn(dialog, 'toast').mockImplementation(() => {})
  })

  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
  })

  it('renders no agreement checkbox and keeps guest browse entry', () => {
    const { container } = render(<Login />)
    const text = String(container.textContent || '')
    const hasAgreementText = text.includes('我已阅读并同意所有「')
    const hasCheckMark = text.includes('✓')
    const guestVisible = !!screen.queryByText('👀 随便看看')
    emit('LOGIN_NO_AGREEMENT_CHECKBOX', (!hasAgreementText && !hasCheckMark) ? 1 : 0)
    expect(hasAgreementText).toBe(false)
    expect(hasCheckMark).toBe(false)
    expect(guestVisible).toBe(true)
  })

  it('WeChat one-click login submits without any consent key', async () => {
    const requests = setupTaro((opts, url) => {
      if (url.includes('/auth/wx-login')) {
        opts.success?.({
          statusCode: 200,
          header: { 'content-type': 'application/json' },
          data: { code: 20000, data: { token: 'tok-3864', expires_in: 3600, is_new: false } },
        })
      }
    })
    render(<Login />)
    const wxButton = Array.from(document.querySelectorAll('button'))
      .find((b) => String(b.textContent || '').includes('微信用户一键登录'))
    expect(wxButton).toBeTruthy()
    fireEvent.click(wxButton)
    await waitFor(() => expect(window.localStorage.getItem('token')).toBe('tok-3864'))
    const wxRequested = requests.some((r) => r.url.includes('/auth/wx-login'))
    const blocked = blockedToastCalls().length > 0
    const consentNav = Taro.navigateTo.mock.calls.some((c) => String(c[0]?.url || '').includes('consent=1'))
    emit('LOGIN_NO_CONSENT_GATE_WX', wxRequested ? 1 : 0)
    emit('LOGIN_NO_CONSENT_REDIRECT', consentNav ? 0 : 1)
    emit('LOGIN_NO_BLOCK_TOAST', blocked ? 0 : 1)
    expect(wxRequested).toBe(true)
    expect(blocked).toBe(false)
    expect(consentNav).toBe(false)
  })

  it('password login submits without any consent key', async () => {
    const accessToken = makeToken({
      sub: 'u3864', user_id: 'u3864', role: 'USER', exp: Math.floor(Date.now() / 1000) + 3600,
    })
    const requests = setupTaro((opts, url) => {
      if (url.includes('/auth/login')) {
        opts.success?.({
          statusCode: 200,
          header: { 'content-type': 'application/json' },
          data: { code: 20000, data: { access_token: accessToken, refresh_token: 'refresh-3864', expires_in: 3600, token_type: 'Bearer' } },
        })
      }
    })
    render(<Login />)
    const inputs = document.querySelectorAll('input')
    expect(inputs.length).toBeGreaterThanOrEqual(2)
    await setTaroInput(inputs[0], 'login3864')
    await setTaroInput(inputs[1], 'secret3864')
    const loginButton = Array.from(document.querySelectorAll('button'))
      .find((b) => String(b.textContent || '').trim() === '登录')
    expect(loginButton).toBeTruthy()
    fireEvent.click(loginButton)
    await waitFor(() => expect(window.localStorage.getItem('token')).toBe(accessToken))
    const loginReq = requests.find((r) => r.url.includes('/auth/login'))
    let body = null
    try { body = typeof loginReq?.data === 'string' ? JSON.parse(loginReq.data) : loginReq?.data } catch { body = null }
    const gateOk = !!loginReq && body?.identifier === 'login3864' && body?.password === 'secret3864'
    const blocked = blockedToastCalls().length > 0
    const consentNav = Taro.navigateTo.mock.calls.some((c) => String(c[0]?.url || '').includes('consent=1'))
    emit('LOGIN_NO_CONSENT_GATE_PWD', gateOk ? 1 : 0)
    emit('LOGIN_NO_BLOCK_TOAST', blocked ? 0 : 1)
    emit('LOGIN_NO_CONSENT_REDIRECT', consentNav ? 0 : 1)
    expect(gateOk).toBe(true)
    expect(blocked).toBe(false)
    expect(consentNav).toBe(false)
  })
})
