// #3546 R2/R3：个人中心移除独立「设置登录账号」行；入口并入个人资料页（weapp-only 员工上下文）。
//
// R2：员工与纯顾客 Profile（needs_credentials=true）均不出现「设置登录账号」；「个人资料」菜单仍在。
// R3：员工 + weapp + needs_credentials=true → 个人资料页出现「设置登录账号」，点击跳凭据页；
//     纯顾客 / needs_credentials=false / H5 三类负例均不渲染入口。
//
// 机器可判定 token（scripts/verify-3546.sh r2/r3）：
//   PROFILE_STANDALONE_CREDENTIALS_ROW / PROFILE_MENU_PRESENT
//   EDIT_CREDENTIAL_ENTRY_STAFF / EDIT_CREDENTIAL_ENTRY_CLICK_NAV
//   EDIT_CREDENTIAL_ENTRY_CUSTOMER / EDIT_CREDENTIAL_ENTRY_NEEDS_FALSE / EDIT_CREDENTIAL_ENTRY_H5
import { describe, it, expect, vi, afterEach } from 'vitest'
import { render, screen, fireEvent, waitFor, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import Taro from '@tarojs/taro'
import * as platformMock from '../../src/platform'
import WeappProfile from '../../src/pages-weapp/Profile'
import EditProfile from '../../src/pages-weapp/profile/edit/EditProfile'

vi.mock('../../src/platform', async () => {
  const actual = await import('../../src/platform/browser')
  const state = { miniProgram: true }
  const env = { ...actual.env, apiBaseUrl: '/api' }
  Object.defineProperty(env, 'isMiniProgram', { get: () => state.miniProgram, configurable: true })
  return { ...actual, env, __envState: state }
})

vi.mock('../../src/components/IdPhotoUploader', () => ({ default: () => null }))
vi.mock('../../src/components/AddressManager', () => ({ default: () => null }))

const out = (key, value) => process.stdout.write(`${key}=${value}\n`)

const jsonResponse = (data, code = 20000) => ({
  ok: code === 20000,
  status: code === 20000 ? 200 : 400,
  headers: { get: () => 'application/json' },
  json: async () => ({ code, data, message: code === 20000 ? 'success' : 'mock error' }),
  text: async () => '',
  clone() { return this },
})

const makeToken = (role) => `smoke.${btoa(JSON.stringify({
  sub: role === 'USER' ? 'user-3546-c' : 'user-3546-s',
  user_id: role === 'USER' ? 'user-3546-c' : 'user-3546-s',
  role,
  ...(role === 'USER' ? {} : { oid: 'org-3546', tid: 'tenant-3546' }),
  exp: Math.floor(Date.now() / 1000) + 86400,
}))}.signature`

const setToken = (role) => {
  window.localStorage.clear()
  window.sessionStorage.clear()
  window.localStorage.setItem('token', makeToken(role))
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const installFetch = (meData) => {
  globalThis.fetch = vi.fn(async (input) => {
    const url = String(input)
    if (url.includes('/users/me')) return jsonResponse(meData)
    if (url.includes('/notifications/unread-count')) return jsonResponse({ count: 0 })
    if (url.includes('/site-members/me')) return jsonResponse({ roles: [], sites: [] })
    if (url.includes('/user/invitations/pending')) return jsonResponse({ list: [] })
    if (url.includes('/user/orders/counts')) return jsonResponse({ reserved: 0, in_lease: 0, returning: 0, completed: 0 })
    if (url.includes('/user/pending-orders')) return jsonResponse({ list: [] })
    if (url.includes('/repair-services')) return jsonResponse({ total: 0, list: [] })
    return jsonResponse({ list: [] })
  })
  return globalThis.fetch
}

let originalFetch

afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
  if (originalFetch) {
    globalThis.fetch = originalFetch
    originalFetch = undefined
  }
})

describe('R2 profile standalone credentials row removed (#3546)', () => {
  it('R2 staff and customer profiles hide standalone row; profile menu remains', async () => {
    originalFetch = globalThis.fetch
    let standalone = 0
    let menuPresent = 1

    for (const role of ['STAFF', 'USER']) {
      setToken(role)
      platformMock.__envState.miniProgram = true
      installFetch({ id: 'user-3546', name: '测试用户3546', needs_credentials: true })
      const view = render(<WeappProfile />)
      await waitFor(() => expect(document.body.textContent).toContain('测试用户3546'))

      if (screen.queryByText('设置登录账号')) standalone = 1
      if (!screen.queryByText('个人资料')) menuPresent = 0
      view.unmount()
    }

    out('PROFILE_STANDALONE_CREDENTIALS_ROW', standalone)
    out('PROFILE_MENU_PRESENT', menuPresent)
    expect(standalone).toBe(0)
    expect(menuPresent).toBe(1)
  })
})

describe('R3 edit profile staff credentials entry (#3546)', () => {
  const renderEditProfile = () => render(
    <MemoryRouter initialEntries={['/profile/edit']}>
      <Routes>
        <Route path="/profile/edit" element={<EditProfile />} />
      </Routes>
    </MemoryRouter>,
  )

  const waitProfileLoaded = async () => {
    await waitFor(() => expect(screen.getAllByDisplayValue('测试用户3546').length).toBeGreaterThan(0))
  }

  it('R3 staff weapp entry visible and navigates; negative cases hidden', async () => {
    originalFetch = globalThis.fetch

    // Positive: staff + weapp + needs_credentials=true
    setToken('STAFF')
    platformMock.__envState.miniProgram = true
    installFetch({ id: 'user-3546', name: '测试用户3546', needs_credentials: true })
    const navSpy = vi.spyOn(Taro, 'navigateTo').mockImplementation(() => {})
    let positive = renderEditProfile()
    await waitFor(() => expect(screen.getByText('设置登录账号')).toBeTruthy())
    const entryStaff = screen.queryByText('设置登录账号') ? 1 : 0
    fireEvent.click(screen.getByTestId('edit-credentials-entry'))
    const navCall = navSpy.mock.calls.find((c) => c[0] && c[0].url === '/pages-weapp/credentials/index')
    const clickNav = navCall ? 1 : 0
    positive.unmount()

    // Negative 1: pure customer + needs_credentials=true
    setToken('USER')
    platformMock.__envState.miniProgram = true
    installFetch({ id: 'user-3546-c', name: '测试用户3546', needs_credentials: true })
    let view = renderEditProfile()
    await waitProfileLoaded()
    const customerEntry = screen.queryByText('设置登录账号') ? 1 : 0
    view.unmount()

    // Negative 2: staff + needs_credentials=false
    setToken('STAFF')
    platformMock.__envState.miniProgram = true
    installFetch({ id: 'user-3546', name: '测试用户3546', needs_credentials: false })
    view = renderEditProfile()
    await waitProfileLoaded()
    const needsFalseEntry = screen.queryByText('设置登录账号') ? 1 : 0
    view.unmount()

    // Negative 3: staff + H5
    setToken('STAFF')
    platformMock.__envState.miniProgram = false
    installFetch({ id: 'user-3546', name: '测试用户3546', needs_credentials: true })
    view = renderEditProfile()
    await waitProfileLoaded()
    const h5Entry = screen.queryByText('设置登录账号') ? 1 : 0
    view.unmount()

    out('EDIT_CREDENTIAL_ENTRY_STAFF', entryStaff)
    out('EDIT_CREDENTIAL_ENTRY_CLICK_NAV', clickNav)
    out('EDIT_CREDENTIAL_ENTRY_CUSTOMER', customerEntry)
    out('EDIT_CREDENTIAL_ENTRY_NEEDS_FALSE', needsFalseEntry)
    out('EDIT_CREDENTIAL_ENTRY_H5', h5Entry)

    expect(entryStaff).toBe(1)
    expect(clickNav).toBe(1)
    expect(customerEntry).toBe(0)
    expect(needsFalseEntry).toBe(0)
    expect(h5Entry).toBe(0)
  })
})
