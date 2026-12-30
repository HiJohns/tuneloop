// #3838 R2：单实例页面栈导航 + 登录入口双击防重（纯函数断言 + 真实 render/fireEvent）。
//
// 机器可判定 token（scripts/verify-3838.sh r2）：
//   R2_DUP_TOP_NOOP / R2_DUP_BELOW_BACK / R2_OPEN_ABSENT_NAVIGATE / R2_REPLACE_ABSENT_REDIRECT
//   R2_OPEN_SINGLE_PAGE_NO_DUP / R2_RESOLVE_LOGIN_REUSES_STACK / R2_LOGIN_DOUBLE_TAP_SINGLE_REQUEST
import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest'
import { render, fireEvent, cleanup, waitFor, act } from '@testing-library/react'
import Taro from '@tarojs/taro'
import { decideSinglePageNav, openSinglePage, resolveLogin } from '../../src/services/api'
import Login from '../../src/pages-weapp/login/Login'

vi.mock('../../src/platform', async () => {
  const actual = await import('../../src/platform/index.weapp')
  const env = { ...actual.env, apiBaseUrl: '/api' }
  return { ...actual, env }
})

const emit = (key, value) => process.stdout.write(`${key}=${value}\n`)

describe('R2 single page navigation and login double-tap (#3838)', () => {
  beforeEach(() => {
    window.localStorage.clear()
    window.sessionStorage.clear()
  })

  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
  })

  it('decideSinglePageNav / openSinglePage / resolveLogin reuse stack', async () => {
    const top = decideSinglePageNav(
      ['pages-weapp/profile/index', 'pages-weapp/profile-complete/index'],
      '/pages-weapp/profile-complete/index',
    )
    const below = decideSinglePageNav(
      ['pages-weapp/profile-complete/index', 'pages-weapp/profile/index'],
      '/pages-weapp/profile-complete/index',
    )
    const absent = decideSinglePageNav(['pages-weapp/profile/index'], '/pages-weapp/profile-complete/index')
    const absentReplace = decideSinglePageNav(
      ['pages-weapp/profile/index'],
      '/pages-weapp/profile-complete/index',
      { replace: true },
    )
    emit('R2_DUP_TOP_NOOP', top.type === 'noop' ? 1 : 0)
    emit('R2_DUP_BELOW_BACK', below.type === 'back' && below.delta === 1 ? 1 : 0)
    emit('R2_OPEN_ABSENT_NAVIGATE', absent.type === 'navigate' ? 1 : 0)
    emit('R2_REPLACE_ABSENT_REDIRECT', absentReplace.type === 'redirect' ? 1 : 0)
    expect(top.type).toBe('noop')
    expect(below).toEqual({ type: 'back', delta: 1 })
    expect(absent.type).toBe('navigate')
    expect(absentReplace.type).toBe('redirect')

    const navigateTo = vi.spyOn(Taro, 'navigateTo').mockImplementation(() => {})
    const redirectTo = vi.spyOn(Taro, 'redirectTo').mockImplementation(() => {})
    const navigateBack = vi.spyOn(Taro, 'navigateBack').mockImplementation(() => {})
    vi.spyOn(Taro, 'getCurrentPages').mockReturnValue([
      { route: 'pages-weapp/profile/index' },
      { route: 'pages-weapp/profile-complete/index' },
    ])
    const actionPresent = openSinglePage('/pages-weapp/profile-complete/index')
    const noDupCall = navigateTo.mock.calls.length === 0 && actionPresent.type === 'noop'

    navigateTo.mockClear()
    redirectTo.mockClear()
    vi.spyOn(Taro, 'getCurrentPages').mockReturnValue([{ route: 'pages-weapp/profile/index' }])
    openSinglePage('/pages-weapp/profile-complete/index')
    const navAbsent = navigateTo.mock.calls.length === 1

    navigateTo.mockClear()
    redirectTo.mockClear()
    openSinglePage('/pages-weapp/profile-complete/index', { replace: true })
    const redirectAbsent = redirectTo.mock.calls.length === 1 && navigateTo.mock.calls.length === 0

    navigateTo.mockClear()
    navigateBack.mockClear()
    vi.spyOn(Taro, 'getCurrentPages').mockReturnValue([
      { route: 'pages-weapp/profile-complete/index' },
      { route: 'pages-weapp/profile/index' },
    ])
    const backAction = openSinglePage('/pages-weapp/profile-complete/index')
    const backOk = backAction.type === 'back' && backAction.delta === 1 && navigateBack.mock.calls.length === 1
    emit('R2_OPEN_SINGLE_PAGE_NO_DUP', noDupCall && navAbsent && redirectAbsent && backOk ? 1 : 0)
    expect(noDupCall).toBe(true)
    expect(navAbsent).toBe(true)
    expect(redirectAbsent).toBe(true)
    expect(backOk).toBe(true)

    // resolveLogin('profile') 0 contexts + stack already contains profile-complete → no new navigateTo
    navigateTo.mockClear()
    vi.spyOn(Taro, 'getCurrentPages').mockReturnValue([
      { route: 'pages-weapp/profile/index' },
      { route: 'pages-weapp/profile-complete/index' },
    ])
    vi.spyOn(Taro, 'login').mockImplementation((opts = {}) => {
      opts.success?.({ code: 'wx-3838' })
      return Promise.resolve({})
    })
    vi.spyOn(Taro, 'request').mockImplementation((opts = {}) => {
      const url = String(opts.url || '')
      if (url.includes('/auth/wx-accounts')) {
        opts.success?.({
          statusCode: 200,
          header: { 'content-type': 'application/json' },
          data: { code: 20000, data: { accounts: [], exchange_token: 'ex-3838' } },
        })
      }
      return Promise.resolve({})
    })
    await resolveLogin('profile')
    const reused = navigateTo.mock.calls.length === 0
    emit('R2_RESOLVE_LOGIN_REUSES_STACK', reused ? 1 : 0)
    expect(reused).toBe(true)
  })

  it('Login double tap sends only one wx-login request and one redirect', async () => {
    window.localStorage.setItem('token', 'smoke.token')
    window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
    window.localStorage.setItem('agreement_consent_result', 'agree')

    const requests = []
    vi.spyOn(Taro, 'login').mockImplementation((opts = {}) => {
      opts.success?.({ code: 'wx-3838' })
      return Promise.resolve({})
    })
    vi.spyOn(Taro, 'request').mockImplementation((opts = {}) => {
      const url = String(opts.url || '')
      requests.push(url)
      if (url.includes('/auth/wx-login')) {
        setTimeout(() => {
          opts.success?.({
            statusCode: 200,
            header: { 'content-type': 'application/json' },
            data: { code: 20000, data: { token: 'tok-3838', expires_in: 3600, is_new: true } },
          })
        }, 0)
      }
      return Promise.resolve({})
    })
    const redirectTo = vi.spyOn(Taro, 'redirectTo').mockImplementation(() => {})
    const navigateTo = vi.spyOn(Taro, 'navigateTo').mockImplementation(() => {})
    vi.spyOn(Taro, 'showLoading').mockImplementation(() => {})
    vi.spyOn(Taro, 'hideLoading').mockImplementation(() => {})
    vi.spyOn(Taro, 'getCurrentPages').mockReturnValue([])

    render(<Login />)
    await waitFor(() => expect(window.localStorage.getItem('agreement_consent_result')).toBeNull())
    const wxButton = Array.from(document.querySelectorAll('button'))
      .find((b) => String(b.textContent || '').includes('微信用户一键登录'))
    expect(wxButton).toBeTruthy()

    fireEvent.click(wxButton)
    fireEvent.click(wxButton)
    await waitFor(() => expect(requests.filter((u) => u.includes('/auth/wx-login')).length).toBe(1))
    await waitFor(() => expect(redirectTo).toHaveBeenCalled())
    await act(async () => { await Promise.resolve() })

    const wxCalls = requests.filter((u) => u.includes('/auth/wx-login'))
    const redirects = redirectTo.mock.calls.filter((c) => String(c[0]?.url || '').includes('/pages-weapp/profile-complete/index'))
    const single = wxCalls.length === 1 && redirects.length === 1 && navigateTo.mock.calls.length === 0
    emit('R2_LOGIN_DOUBLE_TAP_SINGLE_REQUEST', single ? 1 : 0)
    expect(single).toBe(true)
  })
})
