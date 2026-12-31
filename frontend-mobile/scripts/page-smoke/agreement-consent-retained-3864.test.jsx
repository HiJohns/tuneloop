// #3864 R2：首次注册/补全仍保留显性阅读同意流与 15s 门控
// （H5 Register + ContentPage + weapp ProfileComplete，jsdom 真实 render + fireEvent + DOM）。
//
// 机器可判定 token（scripts/verify-3864.sh r2）：
//   REGISTER_CONSENT_CHECKBOX_PRESENT / REGISTER_CONSENT_REQUIRED / REGISTER_CONSENT_OPENS_FLOW
//   PROFILE_COMPLETE_CONSENT_REQUIRED / CONTENT_CONSENT_15S_GATE / R2_VITEST_EXIT
import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { act, render, screen, fireEvent, waitFor, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation } from 'react-router-dom'
import { dialog } from '../../src/platform'
import * as platformMock from '../../src/platform'
import Register from '../../src/pages/Register'
import ContentPage from '../../src/pages/ContentPage'
import ProfileComplete from '../../src/pages-weapp/profile-complete/ProfileComplete'

vi.mock('../../src/platform', async () => {
  const browser = await import('../../src/platform/browser')
  const state = { miniProgram: false }
  const env = { ...browser.env, apiBaseUrl: '/api' }
  Object.defineProperty(env, 'isMiniProgram', { get: () => state.miniProgram, configurable: true })
  return { ...browser, env, __envState: state }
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

const jsonResponse = (body, status = 200) => ({
  ok: status < 400,
  status,
  headers: { get: () => 'application/json' },
  json: async () => body,
  text: async () => JSON.stringify(body),
  clone() { return this },
})

function LocationProbe() {
  const loc = useLocation()
  return <div data-testid="location-probe">{loc.pathname + loc.search}</div>
}

describe('R2 agreement consent retained for first-time registration/completion (#3864)', () => {
  beforeEach(() => {
    platformMock.__envState.miniProgram = false
    window.localStorage.clear()
    window.sessionStorage.clear()
    vi.spyOn(dialog, 'toast').mockImplementation(() => {})
    vi.spyOn(dialog, 'alert').mockImplementation(() => Promise.resolve())
  })

  afterEach(() => {
    cleanup()
    vi.useRealTimers()
    vi.restoreAllMocks()
    vi.unstubAllGlobals()
  })

  it('H5 Register keeps consent checkbox, disabled submit, and opens consent flow', async () => {
    const view = render(
      <MemoryRouter initialEntries={['/register']}>
        <Routes>
          <Route path="/register" element={<Register />} />
          <Route path="/content" element={<><LocationProbe /><ContentPage /></>} />
        </Routes>
      </MemoryRouter>,
    )
    const text = String(view.container.textContent || '')
    const hasConsentText = text.includes('我已阅读并同意所有「') && text.includes('相关协议')
    const registerBtn = Array.from(document.querySelectorAll('button'))
      .find((b) => String(b.textContent || '').replace(/\s+/g, '') === '注册')
    const required = !!registerBtn && registerBtn.disabled === true
    emit('REGISTER_CONSENT_CHECKBOX_PRESENT', hasConsentText ? 1 : 0)
    emit('REGISTER_CONSENT_REQUIRED', required ? 1 : 0)
    expect(hasConsentText).toBe(true)
    expect(required).toBe(true)

    const consentTextEl = Array.from(view.container.querySelectorAll('span'))
      .find((el) => String(el.textContent || '').includes('我已阅读并同意所有「'))
    expect(consentTextEl).toBeTruthy()
    const box = consentTextEl.parentElement.firstElementChild
    fireEvent.click(box)
    await waitFor(() => expect(String(screen.getByTestId('location-probe').textContent || ''))
      .toBe('/content?key=related_agreements&consent=1'))
    emit('REGISTER_CONSENT_OPENS_FLOW', 1)
    view.unmount()
    cleanup()
  })

  it('ContentPage consent mode gates Agree behind 15s countdown', async () => {
    vi.stubGlobal('fetch', vi.fn(async () => jsonResponse({ code: 20000, data: { value: '<p>agreement</p>' } })))
    vi.useFakeTimers()
    const view = render(
      <MemoryRouter initialEntries={['/content?key=related_agreements&consent=1']}>
        <Routes>
          <Route path="/content" element={<ContentPage />} />
        </Routes>
      </MemoryRouter>,
    )
    await act(async () => { for (let i = 0; i < 12; i += 1) await Promise.resolve() })
    const initial = screen.getByText('同意(15)')
    expect(initial).toBeTruthy()
    fireEvent.click(initial)
    await act(async () => { await Promise.resolve() })
    const blockedBefore = window.localStorage.getItem('agreement_consent_result') === null
    act(() => { vi.advanceTimersByTime(15000) })
    const readyBtn = screen.getByText('同意')
    fireEvent.click(readyBtn)
    await act(async () => { await Promise.resolve() })
    const wroteAgree = window.localStorage.getItem('agreement_consent_result') === 'agree'
    emit('CONTENT_CONSENT_15S_GATE', (blockedBefore && wroteAgree) ? 1 : 0)
    expect(blockedBefore).toBe(true)
    expect(wroteAgree).toBe(true)
    view.unmount()
  })

  it('weapp ProfileComplete still blocks submit without agreement', async () => {
    platformMock.__envState.miniProgram = true
    const fetchCalls = []
    vi.stubGlobal('fetch', vi.fn(async (input) => {
      fetchCalls.push(String(input))
      return jsonResponse({ code: 20000, data: {} })
    }))
    const view = render(
      <MemoryRouter initialEntries={['/profile-complete']}>
        <Routes>
          <Route path="/profile-complete" element={<ProfileComplete />} />
        </Routes>
      </MemoryRouter>,
    )
    await setTaroInput(screen.getByPlaceholderText('姓名'), '测试用户')
    await setTaroInput(screen.getByPlaceholderText('手机号'), '13800138664')
    fireEvent.click(screen.getByText('支付会员费'))
    await waitFor(() => expect(dialog.toast).toHaveBeenCalled())
    const toastCalls = dialog.toast.mock.calls.map((c) => String(c[0]))
    const blocked = toastCalls.some((m) => m.includes('请阅读并同意《相关协议》'))
    const sessionRequests = fetchCalls.filter((u) => u.includes('/auth/registration-sessions')).length
    emit('PROFILE_COMPLETE_CONSENT_REQUIRED', (blocked && sessionRequests === 0) ? 1 : 0)
    expect(blocked).toBe(true)
    expect(sessionRequests).toBe(0)
    view.unmount()
  })
})
