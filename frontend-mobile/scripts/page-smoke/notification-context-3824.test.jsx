// #3824 R3：移动端消息页双视图/来源/筛选/标记已读 + Profile 当前上下文角标刷新。
// 真实 render + fireEvent + screen + waitFor；tokens:
//   R3_CURRENT_DEFAULT R3_ALL_TAB_SCOPE R3_SOURCE_GROUP_RENDER R3_GROUP_FILTER
//   R3_MARK_ALL_CURRENT R3_MARK_ALL_ALL R3_H5_AND_WEAPP R3_PROFILE_BADGE_REFRESH
import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { render, screen, fireEvent, waitFor, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import Messages from '../../src/pages/Messages'
import H5Profile from '../../src/pages/Profile'
import WeappProfile from '../../src/pages-weapp/Profile'

const out = (key, value) => process.stdout.write(`${key}=${value}\n`)

const ok = (data) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => ({ code: 20000, message: 'success', data }),
  text: async () => '',
  clone() { return this },
})

const makeToken = (payload) => `smoke.${btoa(JSON.stringify(payload))}.signature`
const customerToken = makeToken({
  sub: 'u-3824', user_id: 'u-3824', role: 'USER',
  exp: Math.floor(Date.now() / 1000) + 86400,
})

const setToken = (token) => {
  window.localStorage.setItem('token', token)
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const notif = (id, title, audience, sourceGroup, sourceName, extra = {}) => ({
  id,
  title,
  content: `${title} 内容`,
  audience,
  source_group: sourceGroup,
  source_type: sourceGroup === 'customer' ? 'customer' : sourceGroup === 'legacy' ? 'legacy' : 'site',
  source_name: sourceName,
  source_id: '',
  status: 'unread',
  type: 'order',
  created_at: '2026-12-30T00:00:00Z',
  ...extra,
})

const ALL_LIST = [
  notif('c1', '顾客通知', 'customer', 'customer', '顾客'),
  notif('s1', '网点通知', 'staff', 'org', '卡丹萨西铁营'),
  notif('l1', '历史通知', 'legacy', 'legacy', '历史通知'),
]
const CURRENT_LIST = [ALL_LIST[0]]

const parseUrl = (url) => {
  const [path, query = ''] = String(url).split('?')
  const params = new URLSearchParams(query)
  return { path, params }
}

const installFetch = (state = {}) => {
  const calls = []
  const fn = vi.fn(async (input, opts = {}) => {
    const url = String(input)
    const method = (opts.method || 'GET').toUpperCase()
    const { path, params } = parseUrl(url)
    calls.push({ url, path, method, params: Object.fromEntries(params.entries()) })
    if (path.includes('/notifications/unread-count')) {
      if (params.get('scope') === 'all') return ok({ count: 3 })
      return ok({ count: state.unreadValue ?? 1 })
    }
    if (path.endsWith('/notifications') && method === 'GET') {
      if (params.get('scope') === 'all') {
        const group = params.get('group')
        if (group === 'customer') return ok({ list: ALL_LIST.filter(n => n.source_group === 'customer') })
        if (group === 'org') return ok({ list: ALL_LIST.filter(n => n.source_group === 'org') })
        if (group === 'legacy') return ok({ list: ALL_LIST.filter(n => n.source_group === 'legacy') })
        return ok({ list: ALL_LIST })
      }
      return ok({ list: CURRENT_LIST })
    }
    if (path.endsWith('/notifications/mark-all-read') && method === 'POST') {
      return ok({})
    }
    if (path.includes('/notifications/') && path.endsWith('/read') && method === 'POST') {
      return ok({})
    }
    if (path.includes('/users/me')) {
      return ok({ id: 'u-3824', name: '上下文测试用户', phone: '13800003824', tenant_name: '卡丹萨', site_name: '卡丹萨西铁营' })
    }
    if (path.includes('/auth/login-contexts')) return ok({ user_id: 'u-3824', contexts: [] })
    if (path.includes('/site-members/me')) return ok({ roles: [], sites: [] })
    if (path.includes('/user/invitations/pending')) return ok({ list: [] })
    if (path.includes('/user/orders/counts')) return ok({ reserved: 0, in_lease: 0, returning: 0, completed: 0 })
    if (path.includes('/user/pending-orders')) return ok({ list: [] })
    return ok({ list: [] })
  })
  globalThis.fetch = fn
  return { fn, calls }
}

const flush = () => new Promise((resolve) => setTimeout(resolve, 20))

let originalFetch

beforeEach(() => {
  originalFetch = globalThis.fetch
  window.localStorage.clear()
  window.sessionStorage.clear()
  window.history.replaceState({}, '', '/')
  setToken(customerToken)
})

afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
  if (originalFetch) {
    globalThis.fetch = originalFetch
    originalFetch = undefined
  }
})

describe('R3 notification context mobile (#3824)', () => {
  it('R3 Messages current default / all tab / source labels / group filters / mark-all scopes', async () => {
    const { calls } = installFetch()
    render(
      <MemoryRouter initialEntries={['/messages']}>
        <Routes>
          <Route path="/messages" element={<Messages />} />
          <Route path="/message-detail" element={<div>detail</div>} />
        </Routes>
      </MemoryRouter>,
    )

    await screen.findByText('顾客通知')
    await flush()

    const listCalls = () => calls.filter(c => c.path.endsWith('/notifications') && c.method === 'GET')
    const markCalls = () => calls.filter(c => c.path.endsWith('/notifications/mark-all-read') && c.method === 'POST')

    const defaultCall = listCalls()[0]
    const currentDefault = !!defaultCall
      && defaultCall.params.scope === 'current'
      && !listCalls().some(c => c.params.scope === 'all')
      && screen.queryByText('历史通知') === null
    out('R3_CURRENT_DEFAULT', currentDefault ? 1 : 0)

    // Switch to all messages
    fireEvent.click(screen.getByTestId('messages-tab-all'))
    await screen.findByText('卡丹萨西铁营')
    await waitFor(() => expect(listCalls().some(c => c.params.scope === 'all')).toBe(true))
    const allCall = listCalls().find(c => c.params.scope === 'all')
    const allTabOk = !!allCall && screen.getByText('卡丹萨西铁营') !== null && screen.getAllByText('历史通知').length > 0
    out('R3_ALL_TAB_SCOPE', allTabOk ? 1 : 0)

    const bodyText = document.body.textContent || ''
    const sourceRendered = bodyText.includes('顾客') && bodyText.includes('卡丹萨西铁营') && bodyText.includes('历史通知')
    out('R3_SOURCE_GROUP_RENDER', sourceRendered ? 1 : 0)

    // Source group filters
    fireEvent.click(screen.getByTestId('messages-group-customer'))
    await waitFor(() => expect(listCalls().some(c => c.params.scope === 'all' && c.params.group === 'customer')).toBe(true))
    fireEvent.click(screen.getByTestId('messages-group-org'))
    await waitFor(() => expect(listCalls().some(c => c.params.scope === 'all' && c.params.group === 'org')).toBe(true))
    fireEvent.click(screen.getByTestId('messages-group-legacy'))
    await waitFor(() => expect(listCalls().some(c => c.params.scope === 'all' && c.params.group === 'legacy')).toBe(true))
    const groupFilterOk = listCalls().some(c => c.params.group === 'customer')
      && listCalls().some(c => c.params.group === 'org')
      && listCalls().some(c => c.params.group === 'legacy')
    out('R3_GROUP_FILTER', groupFilterOk ? 1 : 0)

    // Mark-all while on all view -> explicit scope=all (+ current group filter)
    fireEvent.click(screen.getByTestId('messages-mark-all-read'))
    await waitFor(() => expect(markCalls().length).toBeGreaterThan(0))
    const allMark = markCalls()[markCalls().length - 1]
    const markAllOk = allMark.params.scope === 'all'
    out('R3_MARK_ALL_ALL', markAllOk ? 1 : 0)

    // Back to current view -> mark-all must send scope=current only
    fireEvent.click(screen.getByTestId('messages-tab-current'))
    await waitFor(() => expect(screen.queryByTestId('messages-group-all')).toBeNull())
    await flush()
    const beforeCurrent = markCalls().length
    fireEvent.click(screen.getByTestId('messages-mark-all-read'))
    await waitFor(() => expect(markCalls().length).toBeGreaterThan(beforeCurrent))
    const currentMark = markCalls()[markCalls().length - 1]
    const markCurrentOk = currentMark.params.scope === 'current' && !currentMark.params.group
    out('R3_MARK_ALL_CURRENT', markCurrentOk ? 1 : 0)

    expect(currentDefault).toBe(true)
    expect(allTabOk).toBe(true)
    expect(sourceRendered).toBe(true)
    expect(groupFilterOk).toBe(true)
    expect(markAllOk).toBe(true)
    expect(markCurrentOk).toBe(true)
  })

  it('R3 H5 + weapp Profile badge refreshes on loginSuccess with current-context unread', async () => {
    const state = { unreadValue: 1 }
    const { calls } = installFetch(state)

    // H5 Profile
    const h5 = render(
      <MemoryRouter initialEntries={['/profile']}>
        <Routes>
          <Route path="/profile" element={<H5Profile />} />
          <Route path="/account-select" element={<div>account-select</div>} />
        </Routes>
      </MemoryRouter>,
    )
    await screen.findByText('1条未读')
    state.unreadValue = 5
    window.dispatchEvent(new Event('loginSuccess'))
    await screen.findByText('5条未读')
    const h5Rendered = (h5.container.textContent || '').includes('系统通知')
    cleanup()

    // weapp Profile
    state.unreadValue = 1
    const weapp = render(<WeappProfile />)
    await screen.findByText('1条未读')
    state.unreadValue = 5
    window.dispatchEvent(new Event('loginSuccess'))
    await screen.findByText('5条未读')
    const weappRendered = (weapp.container.textContent || '').includes('系统通知')
    cleanup()

    const profileUnreadCalls = calls.filter(c => c.path.endsWith('/notifications/unread-count'))
    const currentOnly = profileUnreadCalls.length > 0 && !profileUnreadCalls.some(c => c.params.scope === 'all')
    out('R3_H5_AND_WEAPP', h5Rendered && weappRendered ? 1 : 0)
    out('R3_PROFILE_BADGE_REFRESH', (h5Rendered && weappRendered && currentOnly) ? 1 : 0)
    expect(h5Rendered).toBe(true)
    expect(weappRendered).toBe(true)
    expect(currentOnly).toBe(true)
  })
})
