// #3722: BottomNav role refresh lifecycle (weapp + H5 real render).
//
// Contract tokens (docs/evidence/3722/plan.md):
//   WEAPP_TECH_HOME_LABELS=3 WEAPP_TECH_HOME_MALL=0 WEAPP_TECH_ACTIVE_PAGES_OK=1
//   WEAPP_GUEST_MALL=1 WEAPP_REFRESH_ON_LOGIN=1 WEAPP_REFRESH_ON_SHOW=1
//   WEAPP_LOGOUT_RESET=1 WEAPP_STALE_RESPONSE_DROPPED=1 WEAPP_STAFF_MALL=1
//   WEAPP_CUSTOMER_MALL=1
//   H5_* mirrors the same ten tokens.

import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest'
import { render, cleanup, within, waitFor, act } from '@testing-library/react'
import Taro from '@tarojs/taro'

import WeappBottomNav from '../../src/components-weapp/BottomNav'
import H5BottomNav from '../../src/components/BottomNav'
import WeappHome from '../../src/pages-weapp/Home'
import { resetSiteRolesCache } from '../../src/hooks/useSiteRoles'

const emit = (key, value) => process.stdout.write(`${key}=${value}\n`)

const makeToken = (sub, role = 'USER') => {
  const payload = { sub, role, exp: Math.floor(Date.now() / 1000) + 86400 }
  return `h.${btoa(JSON.stringify(payload))}.s`
}

const TECH_TOKEN = makeToken('tech-user', 'USER')
const STAFF_TECH_TOKEN = makeToken('staff-tech-user', 'STAFF')
const CUSTOMER_TOKEN = makeToken('customer-user', 'USER')
const TOKEN_A = makeToken('customer-a', 'USER')
const TOKEN_B = makeToken('tech-b', 'USER')

const setAuth = (token) => {
  window.localStorage.setItem('token', token)
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}
const clearAuth = () => {
  window.localStorage.removeItem('token')
  window.localStorage.removeItem('token_expiry')
  window.localStorage.removeItem('refresh_token')
  window.sessionStorage.removeItem('token')
}

const jsonResponse = (payload) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => payload,
  text: async () => JSON.stringify(payload),
  clone() { return this },
})

let roleMap
let pendingMap
let roleResponses
let siteMemberRequests

const installFetch = () => {
  globalThis.fetch = vi.fn(async (url, options = {}) => {
    const target = String(url)
    const headers = options.headers || {}
    const auth = headers.Authorization || headers.authorization || ''
    const token = auth.replace(/^Bearer\s+/, '')
    if (target.includes('/site-members/me')) {
      siteMemberRequests.push(token)
      if (pendingMap.has(token)) return pendingMap.get(token)
      if (roleMap.has(token)) {
        roleResponses += 1
        return jsonResponse({ code: 20000, data: { roles: roleMap.get(token) }, message: 'success' })
      }
      roleResponses += 1
      return jsonResponse({ code: 20000, data: { roles: [] }, message: 'success' })
    }
    return jsonResponse({ code: 20000, data: { list: [], total: 0, page: 1, pageSize: 20 }, message: 'success' })
  })
}

const dispatchLoginSuccess = () => {
  act(() => { window.dispatchEvent(new Event('loginSuccess')) })
}

const dispatchPageShow = () => {
  const ev = new Event('pageshow')
  Object.defineProperty(ev, 'persisted', { value: true })
  act(() => { window.dispatchEvent(ev) })
}

const navLabels = (scope) => ['首页', '商城', '维修', '我的'].filter((label) => !!within(scope).queryByText(label))
const mallCount = (scope) => within(scope).queryAllByText('商城').length

beforeEach(() => {
  resetSiteRolesCache()
  window.localStorage.clear()
  window.sessionStorage.clear()
  window.history.replaceState({}, '', '/')
  roleMap = new Map()
  pendingMap = new Map()
  roleResponses = 0
  siteMemberRequests = []
  installFetch()
  vi.spyOn(Taro, 'switchTab').mockImplementation(() => {})
})

afterEach(() => {
  cleanup()
  resetSiteRolesCache()
  vi.restoreAllMocks()
})

describe('#3722 weapp BottomNav role refresh', () => {
  it('pure technician sees 3 tabs on home/service/profile and Home integration hides mall', async () => {
    roleMap.set(TECH_TOKEN, ['repair_technician'])
    setAuth(TECH_TOKEN)

    const home = render(<WeappHome />)
    await waitFor(() => expect(mallCount(home.container)).toBe(0))
    const homeNav = home.container.querySelector('#bottom-nav')
    expect(homeNav).toBeTruthy()
    const homeLabels = navLabels(homeNav)
    expect(homeLabels).toEqual(['首页', '维修', '我的'])
    emit('WEAPP_TECH_HOME_LABELS', homeLabels.length)
    emit('WEAPP_TECH_HOME_MALL', mallCount(homeNav))
    cleanup()

    let activePagesOk = 1
    for (const active of ['home', 'service', 'profile']) {
      const view = render(<WeappBottomNav active={active} />)
      await waitFor(() => expect(mallCount(view.container)).toBe(0))
      const labels = navLabels(view.container)
      if (labels.join(',') !== '首页,维修,我的') activePagesOk = 0
      cleanup()
    }
    expect(activePagesOk).toBe(1)
    emit('WEAPP_TECH_ACTIVE_PAGES_OK', activePagesOk)
  })

  it('guest without token shows mall tab and does not request site roles', async () => {
    clearAuth()
    const view = render(<WeappBottomNav active="home" />)
    await waitFor(() => expect(within(view.container).queryByText('商城')).toBeTruthy())
    expect(siteMemberRequests.length).toBe(0)
    emit('WEAPP_GUEST_MALL', mallCount(view.container))
  })

  it('refreshes roles after loginSuccess on an already mounted nav', async () => {
    clearAuth()
    const view = render(<WeappBottomNav active="home" />)
    expect(within(view.container).queryByText('商城')).toBeTruthy()
    roleMap.set(TECH_TOKEN, ['repair_technician'])
    setAuth(TECH_TOKEN)
    dispatchLoginSuccess()
    await waitFor(() => expect(mallCount(view.container)).toBe(0))
    expect(navLabels(view.container)).toEqual(['首页', '维修', '我的'])
    emit('WEAPP_REFRESH_ON_LOGIN', 1)
  })

  it('refreshes roles when the tab page is shown again (useDidShow/pageshow)', async () => {
    clearAuth()
    const view = render(<WeappBottomNav active="home" />)
    expect(within(view.container).queryByText('商城')).toBeTruthy()
    roleMap.set(TECH_TOKEN, ['repair_technician'])
    setAuth(TECH_TOKEN)
    dispatchPageShow()
    await waitFor(() => expect(mallCount(view.container)).toBe(0))
    emit('WEAPP_REFRESH_ON_SHOW', 1)
  })

  it('resets to customer tabs after logout and page show', async () => {
    roleMap.set(TECH_TOKEN, ['repair_technician'])
    setAuth(TECH_TOKEN)
    const view = render(<WeappBottomNav active="home" />)
    await waitFor(() => expect(mallCount(view.container)).toBe(0))
    clearAuth()
    dispatchPageShow()
    await waitFor(() => expect(mallCount(view.container)).toBe(1))
    expect(navLabels(view.container)).toEqual(['首页', '商城', '维修', '我的'])
    emit('WEAPP_LOGOUT_RESET', 1)
  })

  it('staff+technician and customer still see mall tab', async () => {
    roleMap.set(STAFF_TECH_TOKEN, ['site_member', 'repair_technician'])
    setAuth(STAFF_TECH_TOKEN)
    const staffView = render(<WeappBottomNav active="home" />)
    await waitFor(() => expect(roleResponses).toBeGreaterThan(0))
    await waitFor(() => expect(mallCount(staffView.container)).toBe(1))
    emit('WEAPP_STAFF_MALL', mallCount(staffView.container))
    cleanup()

    resetSiteRolesCache()
    roleResponses = 0
    roleMap.set(CUSTOMER_TOKEN, [])
    setAuth(CUSTOMER_TOKEN)
    const customerView = render(<WeappBottomNav active="home" />)
    await waitFor(() => expect(roleResponses).toBeGreaterThan(0))
    await waitFor(() => expect(mallCount(customerView.container)).toBe(1))
    emit('WEAPP_CUSTOMER_MALL', mallCount(customerView.container))
  })

  it('drops a stale role response from the previous token', async () => {
    let resolveA
    const pendingA = new Promise((resolve) => { resolveA = resolve })
    pendingMap.set(TOKEN_A, pendingA)
    roleMap.set(TOKEN_A, [])
    setAuth(TOKEN_A)
    const view = render(<WeappBottomNav active="home" />)
    await waitFor(() => expect(siteMemberRequests).toContain(TOKEN_A))

    roleMap.set(TOKEN_B, ['repair_technician'])
    setAuth(TOKEN_B)
    dispatchLoginSuccess()
    await waitFor(() => expect(mallCount(view.container)).toBe(0))

    await act(async () => {
      resolveA(jsonResponse({ code: 20000, data: { roles: [] }, message: 'success' }))
      await Promise.resolve()
      await Promise.resolve()
    })
    expect(mallCount(view.container)).toBe(0)
    emit('WEAPP_STALE_RESPONSE_DROPPED', 1)
  })
})

describe('#3722 H5 BottomNav role refresh', () => {
  const renderH5 = (props = {}) => render(<H5BottomNav active="home" navigate={vi.fn()} {...props} />)

  it('pure technician sees 3 tabs on home/service/profile', async () => {
    roleMap.set(TECH_TOKEN, ['repair_technician'])
    setAuth(TECH_TOKEN)
    const home = renderH5()
    await waitFor(() => expect(mallCount(home.container)).toBe(0))
    const labels = navLabels(home.container)
    expect(labels).toEqual(['首页', '维修', '我的'])
    emit('H5_TECH_HOME_LABELS', labels.length)
    emit('H5_TECH_HOME_MALL', mallCount(home.container))
    cleanup()

    let activePagesOk = 1
    for (const active of ['home', 'service', 'profile']) {
      const view = renderH5({ active })
      await waitFor(() => expect(mallCount(view.container)).toBe(0))
      if (navLabels(view.container).join(',') !== '首页,维修,我的') activePagesOk = 0
      cleanup()
    }
    expect(activePagesOk).toBe(1)
    emit('H5_TECH_ACTIVE_PAGES_OK', activePagesOk)
  })

  it('guest without token shows mall tab and does not request site roles', async () => {
    clearAuth()
    const view = renderH5()
    await waitFor(() => expect(within(view.container).queryByText('商城')).toBeTruthy())
    expect(siteMemberRequests.length).toBe(0)
    emit('H5_GUEST_MALL', mallCount(view.container))
  })

  it('refreshes roles after loginSuccess on an already mounted nav', async () => {
    clearAuth()
    const view = renderH5()
    expect(within(view.container).queryByText('商城')).toBeTruthy()
    roleMap.set(TECH_TOKEN, ['repair_technician'])
    setAuth(TECH_TOKEN)
    dispatchLoginSuccess()
    await waitFor(() => expect(mallCount(view.container)).toBe(0))
    expect(navLabels(view.container)).toEqual(['首页', '维修', '我的'])
    emit('H5_REFRESH_ON_LOGIN', 1)
  })

  it('refreshes roles when the page is shown again (pageshow persisted)', async () => {
    clearAuth()
    const view = renderH5()
    expect(within(view.container).queryByText('商城')).toBeTruthy()
    roleMap.set(TECH_TOKEN, ['repair_technician'])
    setAuth(TECH_TOKEN)
    dispatchPageShow()
    await waitFor(() => expect(mallCount(view.container)).toBe(0))
    emit('H5_REFRESH_ON_SHOW', 1)
  })

  it('resets to customer tabs after logout and page show', async () => {
    roleMap.set(TECH_TOKEN, ['repair_technician'])
    setAuth(TECH_TOKEN)
    const view = renderH5()
    await waitFor(() => expect(mallCount(view.container)).toBe(0))
    clearAuth()
    dispatchPageShow()
    await waitFor(() => expect(mallCount(view.container)).toBe(1))
    expect(navLabels(view.container)).toEqual(['首页', '商城', '维修', '我的'])
    emit('H5_LOGOUT_RESET', 1)
  })

  it('staff+technician and customer still see mall tab', async () => {
    roleMap.set(STAFF_TECH_TOKEN, ['site_member', 'repair_technician'])
    setAuth(STAFF_TECH_TOKEN)
    const staffView = renderH5()
    await waitFor(() => expect(roleResponses).toBeGreaterThan(0))
    await waitFor(() => expect(mallCount(staffView.container)).toBe(1))
    emit('H5_STAFF_MALL', mallCount(staffView.container))
    cleanup()

    resetSiteRolesCache()
    roleResponses = 0
    roleMap.set(CUSTOMER_TOKEN, [])
    setAuth(CUSTOMER_TOKEN)
    const customerView = renderH5()
    await waitFor(() => expect(roleResponses).toBeGreaterThan(0))
    await waitFor(() => expect(mallCount(customerView.container)).toBe(1))
    emit('H5_CUSTOMER_MALL', mallCount(customerView.container))
  })

  it('drops a stale role response from the previous token', async () => {
    let resolveA
    const pendingA = new Promise((resolve) => { resolveA = resolve })
    pendingMap.set(TOKEN_A, pendingA)
    roleMap.set(TOKEN_A, [])
    setAuth(TOKEN_A)
    const view = renderH5()
    await waitFor(() => expect(siteMemberRequests).toContain(TOKEN_A))

    roleMap.set(TOKEN_B, ['repair_technician'])
    setAuth(TOKEN_B)
    dispatchLoginSuccess()
    await waitFor(() => expect(mallCount(view.container)).toBe(0))

    await act(async () => {
      resolveA(jsonResponse({ code: 20000, data: { roles: [] }, message: 'success' }))
      await Promise.resolve()
      await Promise.resolve()
    })
    expect(mallCount(view.container)).toBe(0)
    emit('H5_STALE_RESPONSE_DROPPED', 1)
  })
})
