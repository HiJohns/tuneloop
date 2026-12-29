// #3792 R1-R4：H5 个人中心「切换登录点」入口 + H5 登录点选择页 + 切换后缓存刷新（jsdom 真实 render）。
//
// 机器可判定 token（scripts/verify-3792.sh r1 / r2 / r3 / r4）：
//   R1: H5_PROFILE_MULTI_SWITCH / H5_PROFILE_SWITCH_NAV / H5_PROFILE_SINGLE_NO_SWITCH /
//       H5_PROFILE_GUEST_NO_SWITCH / H5_PROFILE_FAIL_NO_SWITCH
//   R2: H5_ACCOUNT_SELECT_CONTEXTS / H5_ACCOUNT_SELECT_CURRENT_BADGE / H5_ACCOUNT_SELECT_POST_BEARER /
//       H5_ACCOUNT_SELECT_POST_CONTEXT / H5_ACCOUNT_SELECT_TOKEN_SAVED / H5_ACCOUNT_SELECT_REFRESH_CLEARED /
//       H5_ACCOUNT_SELECT_CONTEXT_SAVED / H5_ACCOUNT_SELECT_STORED_COUNT / H5_ACCOUNT_SELECT_PERMS_UPDATED /
//       H5_ACCOUNT_SELECT_LOGIN_EVENT / H5_ACCOUNT_SELECT_NAV_PROFILE
//   R3: H5_ACCOUNT_SELECT_ERROR_TEXT / H5_ACCOUNT_SELECT_RETRY_OK / H5_ACCOUNT_SELECT_GUEST_NO_FETCH
//   R4: H5_E2E_SWITCH_PROFILE_BADGE / H5_E2E_SWITCH_ROLES_REFRESHED / H5_E2E_SWITCH_MEMBERSHIP_HIDDEN /
//       H5_E2E_SWITCH_OLD_PERMS_REPLACED
//   （#3805 Rev 2 翻转：STAFF 组织上下文按 #3791 的 !isStaff 门控隐藏会员行）
import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { render, screen, fireEvent, waitFor, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation } from 'react-router-dom'
import Profile from '../../src/pages/Profile'
import AccountSelect from '../../src/pages/AccountSelect'
import { parseJWT } from '../../src/platform/init'
import { loginContextFromClaims } from '../../src/utils/accountSelect.mjs'

const out = (key, value = 1) => process.stdout.write(`${key}=${value}\n`)

const jsonResponse = (body, status = 200) => ({
  ok: status < 400,
  status,
  headers: { get: () => 'application/json' },
  json: async () => body,
  text: async () => JSON.stringify(body),
  clone() { return this },
})

const ok = (data) => jsonResponse({ code: 20000, message: 'success', data })
const fail = (code = 50001, status = 500) => jsonResponse({ code, message: 'mock error' }, status)

const makeToken = (payload) => `smoke.${btoa(JSON.stringify(payload))}.signature`

const userId = 'u-3792'
const orgA = 'org-3792-a'
const orgB = 'org-3792-b'
const orgC = 'org-3792-c'

const customerCtx = { type: 'customer', label: '顾客', rank: 1, role_badges: ['顾客'] }
const orgCtxA = { type: 'org', org_id: orgA, org_name: '卡丹萨西铁营', role: 'STAFF', functional_roles: ['site_member'], label: '卡丹萨西铁营', rank: 0, role_badges: ['员工'] }
const orgCtxB = { type: 'org', org_id: orgB, org_name: '海淀店', role: 'ADMIN', functional_roles: [], label: '海淀店', rank: 0, role_badges: ['网点管理员'] }
const orgCtxC = { type: 'org', org_id: orgC, org_name: 'cadenza', role: 'OWNER', functional_roles: [], label: 'cadenza', rank: 0, role_badges: ['商户管理员'] }
// 故意乱序（顾客在最前）——页面必须按 sortLoginPoints（rank → label → user_id）重排。
const unorderedContexts = [customerCtx, orgCtxC, orgCtxA, orgCtxB]

const customerToken = makeToken({
  sub: userId, user_id: userId, role: 'USER',
  exp: Math.floor(Date.now() / 1000) + 86400,
})
const guestToken = makeToken({
  sub: 'guest-3792', user_id: 'guest-3792', role: 'GUEST',
  exp: Math.floor(Date.now() / 1000) + 86400,
})
const newOrgToken = makeToken({
  sub: userId, user_id: userId, role: 'STAFF', oid: orgA, tid: 'tenant-3792',
  sys_perm: 7, cus_perm: 3,
  exp: Math.floor(Date.now() / 1000) + 86400,
})

const setToken = (token) => {
  window.localStorage.setItem('token', token)
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const Probe = () => {
  const location = useLocation()
  return <div data-testid="probe-route">{`${location.pathname}${location.search}`}</div>
}

const renderProfileWithProbe = () => render(
  <MemoryRouter initialEntries={['/profile']}>
    <Routes>
      <Route path="/profile" element={<Profile />} />
      <Route path="/account-select" element={<Probe />} />
      <Route path="/" element={<Probe />} />
    </Routes>
  </MemoryRouter>
)

const renderAccountSelectWithProbe = () => render(
  <MemoryRouter initialEntries={['/account-select']}>
    <Routes>
      <Route path="/account-select" element={<AccountSelect />} />
      <Route path="/profile" element={<Probe />} />
    </Routes>
  </MemoryRouter>
)

const flush = () => new Promise((resolve) => setTimeout(resolve, 20))

let originalFetch

beforeEach(() => {
  originalFetch = globalThis.fetch
  window.localStorage.clear()
  window.sessionStorage.clear()
  window.history.replaceState({}, '', '/')
})

afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
  if (originalFetch) {
    globalThis.fetch = originalFetch
    originalFetch = undefined
  }
})

function baseProfileRoutes(url, loginContexts) {
  if (url.includes('/auth/login-contexts')) return loginContexts
  if (url.includes('/users/me')) {
    return ok({ id: userId, nickname: '测试用户', name: '测试用户', phone: '13800000000' })
  }
  if (url.includes('/site-members/me')) return ok({ sites: [], roles: [] })
  if (url.includes('/user/orders/counts')) return ok({ reserved: 0, in_lease: 0, returning: 0, completed: 0 })
  if (url.includes('/notifications/unread-count')) return ok({ count: 0 })
  if (url.includes('/user/invitations/pending')) return ok({ list: [] })
  if (url.includes('/user/pending-orders')) return ok({ list: [] })
  if (url.includes('/repair-services')) return ok({ list: [], total: 0 })
  return ok({ list: [] })
}

describe('R1 H5 profile switch-login-point entry (#3792)', () => {
  it('R1 multi-point shows entry and navigates; single/guest/failure hide it', async () => {
    // --- multi (4 contexts) ---
    setToken(customerToken)
    globalThis.fetch = vi.fn(async (input) => {
      const url = String(input)
      return baseProfileRoutes(url, ok({ user_id: userId, contexts: unorderedContexts }))
    })
    const multi = renderProfileWithProbe()
    await screen.findByText('切换登录点')
    out('H5_PROFILE_MULTI_SWITCH', 1)
    fireEvent.click(screen.getByText('切换登录点'))
    await waitFor(() => {
      expect(multi.container.querySelector('[data-testid="probe-route"]').textContent).toBe('/account-select')
    })
    out('H5_PROFILE_SWITCH_NAV', 1)
    cleanup()

    // --- single (1 context) ---
    setToken(customerToken)
    let singleCalls = 0
    globalThis.fetch = vi.fn(async (input) => {
      const url = String(input)
      if (url.includes('/auth/login-contexts')) singleCalls += 1
      return baseProfileRoutes(url, ok({ user_id: userId, contexts: [customerCtx] }))
    })
    renderProfileWithProbe()
    await screen.findByText('退出登录')
    await waitFor(() => expect(singleCalls).toBeGreaterThan(0))
    await flush()
    expect(screen.queryByText('切换登录点')).toBeNull()
    out('H5_PROFILE_SINGLE_NO_SWITCH', 1)
    cleanup()

    // --- guest (no token): must not request login-contexts ---
    window.localStorage.clear()
    let guestCalls = 0
    globalThis.fetch = vi.fn(async (input) => {
      const url = String(input)
      if (url.includes('/auth/login-contexts')) guestCalls += 1
      return baseProfileRoutes(url, ok({ user_id: userId, contexts: unorderedContexts }))
    })
    renderProfileWithProbe()
    await screen.findByText('退出登录')
    await flush()
    expect(guestCalls).toBe(0)
    expect(screen.queryByText('切换登录点')).toBeNull()
    out('H5_PROFILE_GUEST_NO_SWITCH', 1)
    cleanup()

    // --- guest token (role=GUEST): hidden and no request ---
    setToken(guestToken)
    let guestTokenCalls = 0
    globalThis.fetch = vi.fn(async (input) => {
      const url = String(input)
      if (url.includes('/auth/login-contexts')) guestTokenCalls += 1
      return baseProfileRoutes(url, ok({ user_id: userId, contexts: unorderedContexts }))
    })
    renderProfileWithProbe()
    await screen.findByText('退出登录')
    await flush()
    expect(guestTokenCalls).toBe(0)
    expect(screen.queryByText('切换登录点')).toBeNull()
    out('H5_PROFILE_GUEST_NO_SWITCH', 1)
    cleanup()

    // --- failure (500): fail-closed, no entry ---
    setToken(customerToken)
    let failCalls = 0
    globalThis.fetch = vi.fn(async (input) => {
      const url = String(input)
      if (url.includes('/auth/login-contexts')) {
        failCalls += 1
        return fail(50001, 500)
      }
      return baseProfileRoutes(url, ok({ user_id: userId, contexts: unorderedContexts }))
    })
    renderProfileWithProbe()
    await screen.findByText('退出登录')
    await waitFor(() => expect(failCalls).toBeGreaterThan(0))
    await flush()
    expect(screen.queryByText('切换登录点')).toBeNull()
    out('H5_PROFILE_FAIL_NO_SWITCH', 1)
  })
})

describe('R2 H5 account-select render and context switch (#3792)', () => {
  it('R2 renders 4 sorted contexts, posts bearer + context, stores token/context/perms, navigates', async () => {
    setToken(customerToken)
    window.localStorage.setItem('login_context', JSON.stringify({ type: 'customer', context: 'customer', user_id: userId }))
    window.localStorage.setItem('refresh_token', 'old-refresh-3792')
    const requests = []
    globalThis.fetch = vi.fn(async (input, opts) => {
      const url = String(input)
      if (url.includes('/auth/login-contexts')) {
        return ok({ user_id: userId, contexts: unorderedContexts })
      }
      if (url.includes('/auth/login-select')) {
        requests.push({
          url,
          method: (opts?.method || 'GET').toUpperCase(),
          auth: opts?.headers?.Authorization || '',
          body: opts?.body ? JSON.parse(opts.body) : null,
        })
        return ok({ access_token: newOrgToken, expires_in: 3600, token_type: 'Bearer' })
      }
      return ok({ list: [] })
    })

    let loginEventFired = 0
    const onLogin = () => { loginEventFired += 1 }
    window.addEventListener('loginSuccess', onLogin)

    const view = renderAccountSelectWithProbe()
    await screen.findByText('当前账号有 4 个登录点')
    const rows = screen.getAllByTestId('account-select-row')
    expect(rows.map(r => r.textContent)).toHaveLength(4)
    // 排序断言：cadenza < 卡丹萨西铁营 < 海淀店 < 顾客（code point）
    const texts = rows.map(r => r.textContent)
    const indexOfLabel = (label) => texts.findIndex(t => t.includes(label))
    expect(indexOfLabel('cadenza')).toBe(0)
    expect(indexOfLabel('卡丹萨西铁营')).toBe(1)
    expect(indexOfLabel('海淀店')).toBe(2)
    expect(indexOfLabel('顾客')).toBe(3)
    out('H5_ACCOUNT_SELECT_CONTEXTS', 4)

    // 当前登录点徽标在顾客行
    expect(rows[3].textContent).toContain('当前登录点')
    out('H5_ACCOUNT_SELECT_CURRENT_BADGE', 1)

    fireEvent.click(screen.getByTestId(`account-select-action-${orgA}`))
    await waitFor(() => {
      expect(view.container.querySelector('[data-testid="probe-route"]')?.textContent).toBe('/profile')
    })
    window.removeEventListener('loginSuccess', onLogin)

    expect(requests).toHaveLength(1)
    expect(requests[0].method).toBe('POST')
    expect(requests[0].auth).toBe(`Bearer ${customerToken}`)
    out('H5_ACCOUNT_SELECT_POST_BEARER', requests[0].auth === `Bearer ${customerToken}` ? 1 : 0)
    out('H5_ACCOUNT_SELECT_POST_CONTEXT', requests[0].body?.context === orgA ? 1 : 0)

    expect(window.localStorage.getItem('token')).toBe(newOrgToken)
    out('H5_ACCOUNT_SELECT_TOKEN_SAVED', 1)

    expect(window.localStorage.getItem('refresh_token')).toBeNull()
    out('H5_ACCOUNT_SELECT_REFRESH_CLEARED', 1)

    const savedCtx = JSON.parse(window.localStorage.getItem('login_context') || 'null')
    expect(savedCtx).toEqual({ type: 'org', context: orgA, user_id: userId })
    out('H5_ACCOUNT_SELECT_CONTEXT_SAVED', 1)

    const savedList = JSON.parse(window.localStorage.getItem('login_contexts') || 'null')
    expect(Array.isArray(savedList) ? savedList.length : 0).toBe(4)
    out('H5_ACCOUNT_SELECT_STORED_COUNT', Array.isArray(savedList) ? savedList.length : 0)

    const claims = parseJWT(newOrgToken)
    expect(window.localStorage.getItem('user_sys_perm')).toBe(String(claims.sys_perm))
    expect(window.localStorage.getItem('user_cus_perm')).toBe(String(claims.cus_perm))
    out('H5_ACCOUNT_SELECT_PERMS_UPDATED', 1)

    expect(loginEventFired).toBeGreaterThan(0)
    out('H5_ACCOUNT_SELECT_LOGIN_EVENT', 1)

    expect(view.container.querySelector('[data-testid="probe-route"]').textContent).toBe('/profile')
    out('H5_ACCOUNT_SELECT_NAV_PROFILE', 1)
  })
})

describe('R3 H5 account-select failure retry and guest guard (#3792)', () => {
  it('R3 failure shows exact error text and retry recovers list', async () => {
    setToken(customerToken)
    let contextCalls = 0
    globalThis.fetch = vi.fn(async (input) => {
      const url = String(input)
      if (url.includes('/auth/login-contexts')) {
        contextCalls += 1
        if (contextCalls === 1) return fail(50001, 500)
        return ok({ user_id: userId, contexts: [orgCtxA, customerCtx] })
      }
      return ok({ list: [] })
    })
    renderAccountSelectWithProbe()
    await screen.findByText('无法加载当前账号登录点，请重试')
    out('H5_ACCOUNT_SELECT_ERROR_TEXT', 1)

    fireEvent.click(screen.getByText('重试'))
    await waitFor(() => {
      expect(screen.getAllByTestId('account-select-row')).toHaveLength(2)
    })
    expect(contextCalls).toBe(2)
    expect(screen.getByText('卡丹萨西铁营')).toBeTruthy()
    out('H5_ACCOUNT_SELECT_RETRY_OK', 1)
  })

  it('R3 guest/no token shows login prompt and never requests login-contexts', async () => {
    let contextCalls = 0
    globalThis.fetch = vi.fn(async (input) => {
      const url = String(input)
      if (url.includes('/auth/login-contexts')) contextCalls += 1
      return ok({ list: [] })
    })
    renderAccountSelectWithProbe()
    await screen.findByText('请先登录')
    await flush()
    expect(contextCalls).toBe(0)
    expect(screen.queryAllByTestId('account-select-row')).toHaveLength(0)
    out('H5_ACCOUNT_SELECT_GUEST_NO_FETCH', 1)
  })
})

describe('R4 H5 switch end-to-end cache/identity/membership/role refresh (#3792)', () => {
  it('R4 customer -> org switch refreshes profile badge, roles, membership and perms', async () => {
    setToken(customerToken)
    window.localStorage.setItem('login_context', JSON.stringify({ type: 'customer', context: 'customer', user_id: userId }))
    window.localStorage.setItem('user_sys_perm', '0')
    window.localStorage.setItem('user_cus_perm', '9')

    let siteMemberCalls = []
    let usersMeCalls = []
    globalThis.fetch = vi.fn(async (input, opts) => {
      const url = String(input)
      const auth = opts?.headers?.Authorization || ''
      if (url.includes('/auth/login-contexts')) {
        return ok({ user_id: userId, contexts: [orgCtxA, customerCtx] })
      }
      if (url.includes('/auth/login-select')) {
        return ok({ access_token: newOrgToken, expires_in: 3600, token_type: 'Bearer' })
      }
      if (url.includes('/users/me')) {
        usersMeCalls.push(auth)
        if (auth === `Bearer ${newOrgToken}`) {
          return ok({
            id: userId, nickname: '测试用户', phone: '13800000000',
            tenant_name: '卡丹萨', site_name: '西铁营',
            membership_level_id: 'lvl-b', membership_level_name: '会员B',
          })
        }
        return ok({
          id: userId, nickname: '测试用户', phone: '13800000000',
          membership_level_id: 'lvl-a', membership_level_name: '会员A',
        })
      }
      if (url.includes('/site-members/me')) {
        siteMemberCalls.push(auth)
        if (auth === `Bearer ${newOrgToken}`) {
          return ok({ sites: [{ site_type: 'normal' }], roles: ['site_admin'] })
        }
        return ok({ sites: [], roles: [] })
      }
      if (url.includes('/user/orders/counts')) return ok({ reserved: 0, in_lease: 0, returning: 0, completed: 0 })
      if (url.includes('/notifications/unread-count')) return ok({ count: 0 })
      if (url.includes('/user/invitations/pending')) return ok({ list: [] })
      if (url.includes('/user/pending-orders')) return ok({ list: [] })
      if (url.includes('/repair-services')) return ok({ list: [], total: 0 })
      return ok({ list: [] })
    })

    const e2e = render(
      <MemoryRouter initialEntries={['/profile']}>
        <Routes>
          <Route path="/profile" element={<Profile />} />
          <Route path="/account-select" element={<AccountSelect />} />
        </Routes>
      </MemoryRouter>,
    )

    // customer state: membership A, customer grid
    await screen.findByText('会员A')
    expect(screen.getByText('租赁记录')).toBeTruthy()
    fireEvent.click(screen.getByText('切换登录点'))

    await screen.findByText('当前账号有 2 个登录点')
    fireEvent.click(screen.getByTestId(`account-select-action-${orgA}`))

    // back on profile with new context: STAFF role hides membership row (#3791)
    await waitFor(() => {
      expect(screen.getByText(/卡丹萨 · 西铁营 · 管理员/)).toBeTruthy()
    })
    expect(screen.queryByText('会员A')).toBeNull()
    expect(screen.queryByText('会员B')).toBeNull()
    expect(usersMeCalls.some(a => a === `Bearer ${newOrgToken}`)).toBe(true)
    out('H5_E2E_SWITCH_MEMBERSHIP_HIDDEN', 1)
    out('H5_E2E_SWITCH_PROFILE_BADGE', 1)

    expect(siteMemberCalls.some(a => a === `Bearer ${newOrgToken}`)).toBe(true)
    expect(screen.getByText('订单管理')).toBeTruthy()
    out('H5_E2E_SWITCH_ROLES_REFRESHED', 1)

    const claims = parseJWT(newOrgToken)
    expect(window.localStorage.getItem('user_sys_perm')).toBe(String(claims.sys_perm))
    expect(window.localStorage.getItem('user_cus_perm')).toBe(String(claims.cus_perm))
    expect(window.localStorage.getItem('user_cus_perm')).not.toBe('9')
    out('H5_E2E_SWITCH_OLD_PERMS_REPLACED', 1)

    expect(e2e).toBeTruthy()
  })
})

describe('#3792 shared pure function loginContextFromClaims', () => {
  it('derives org/customer context from claims and rejects empty input', () => {
    expect(loginContextFromClaims({ user_id: 'u1', oid: 'org-1' })).toEqual({ type: 'org', context: 'org-1', user_id: 'u1' })
    expect(loginContextFromClaims({ sub: 'u2' })).toEqual({ type: 'customer', context: 'customer', user_id: 'u2' })
    expect(loginContextFromClaims({})).toBeNull()
    expect(loginContextFromClaims(null)).toBeNull()
    expect(loginContextFromClaims([])).toBeNull()
  })
})
