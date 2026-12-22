// #3679：个人中心「待报价/维修中/已完成」入口携带目标 group，工作台按 group 选中初始分组。
// 覆盖：H5/weapp Profile 四入口 URL、MyRepairs 多组同时非空按 group 选中、旧首个非空负例、
// 无/非法 group 回退首个非空、用户手动点选后刷新不被覆盖。
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, fireEvent, waitFor, cleanup, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation } from 'react-router-dom'
import Taro from '@tarojs/taro'

import Profile from '../../src/pages/Profile'
import WeappProfile from '../../src/pages-weapp/Profile'
import MyRepairs from '../../src/pages/MyRepairs'

const emit = (token) => process.stdout.write(`${token}\n`)
const bit = (v) => (v ? '1' : '0')

const jsonResponse = (data) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => ({ code: 20000, data }),
  text: async () => '',
  clone() { return this },
})

const makeJwt = (payload) => {
  const body = { exp: Math.floor(Date.now() / 1000) + 86400, ...payload }
  return `smoke.${btoa(JSON.stringify(body))}.signature`
}

const techToken = () => makeJwt({
  sub: 'tech-3679', role: 'STAFF', fn_roles: ['repair_technician'], oid: 'merchant-a', tid: 'merchant-a',
})
const employeeTechToken = () => makeJwt({
  sub: 'combo-3679', role: 'STAFF', fn_roles: ['site_member', 'repair_technician'], oid: 'site-1', tid: 'merchant-a',
})

const techAccess = {
  context: 'merchant',
  roles: ['repair_technician'],
  tabs: ['service', 'warranty'],
  default_tab: 'service',
  work_scopes: ['mine', 'unassigned'],
  default_work_scope: 'mine',
  service_scopes: ['mine'],
  default_service_scope: 'mine',
  can_claim: true,
}

let originalFetch = null
let fetchMock = null
let fetchCalls = []

function installStub(handler) {
  originalFetch = globalThis.fetch
  fetchCalls = []
  fetchMock = vi.fn(async (input) => {
    const url = String(input)
    fetchCalls.push(url)
    return handler(url)
  })
  globalThis.fetch = fetchMock
}

afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
  if (originalFetch) {
    globalThis.fetch = originalFetch
    originalFetch = null
    fetchMock = null
  }
  fetchCalls = []
})

function LandingEcho() {
  const loc = useLocation()
  return <div data-testid="landing">{`${loc.pathname}${loc.search}`}</div>
}

function renderH5ProfileRoute() {
  return render(
    <MemoryRouter initialEntries={['/profile']}>
      <Routes>
        <Route path="/profile" element={<Profile />} />
        <Route path="/my-repairs" element={<LandingEcho />} />
      </Routes>
    </MemoryRouter>,
  )
}

function profileStubFor(getFixture) {
  return (url) => {
    const fixture = getFixture()
    if (url.includes('/site-members/me')) {
      return jsonResponse({ roles: fixture.roles, sites: fixture.sites, repair_access: fixture.repair_access })
    }
    if (url.includes('/repair-services')) return jsonResponse({ list: [], total: 0 })
    if (url.includes('/notifications/unread-count')) return jsonResponse({ count: 0 })
    if (url.includes('/user/orders/counts')) return jsonResponse({ reserved: 0, in_lease: 0, returning: 0, completed: 0 })
    if (url.includes('/user/invitations/pending')) return jsonResponse({ list: [], count: 0 })
    if (url.includes('/users/me')) return jsonResponse({ id: 'u-3679', name: '测试维修师', phone: '13800000000' })
    if (url.includes('/user/pending-orders')) return jsonResponse({ list: [] })
    return jsonResponse({ list: [] })
  }
}

const serviceItem = (id, code, status) => ({
  id,
  repair_code: code,
  status,
  description: '琴键维修',
  user_name: '顾客甲',
  created_at: '2026-12-20T10:00:00Z',
  photos: [],
})

const allGroupsNonEmpty = () => ({
  pending_quote: [serviceItem('s-pq', 'R-PQ', 'pending_quote')],
  pending_payment: [serviceItem('s-pp', 'R-PP', 'pending_payment')],
  shipping: [serviceItem('s-ship', 'R-SHIP', 'shipping')],
  work: [serviceItem('s-work', 'R-WORK', 'repairing')],
  done_repair: [serviceItem('s-pret', 'R-PRET', 'done_repair')],
  closed: [serviceItem('s-done', 'R-DONE', 'closed')],
})

function myRepairsStubFor(getGroups) {
  return (url) => {
    if (url.includes('/site-members/me')) {
      return jsonResponse({
        roles: ['repair_technician'],
        sites: [],
        repair_access: techAccess,
      })
    }
    if (url.includes('/repair/mine')) return jsonResponse({ list: [] })
    if (url.includes('/repair/pending')) return jsonResponse({ list: [] })
    if (url.includes('/repair/acceptance')) return jsonResponse({ list: [] })
    if (url.includes('/repair-requests')) return jsonResponse({ list: [] })
    if (url.includes('/repair-services')) {
      const groups = getGroups()
      if (url.includes('status=pending_quote')) return jsonResponse({ list: groups.pending_quote, total: groups.pending_quote.length })
      if (url.includes('status=pending_payment')) return jsonResponse({ list: groups.pending_payment, total: groups.pending_payment.length })
      if (url.includes('status=shipping')) return jsonResponse({ list: groups.shipping, total: groups.shipping.length })
      if (url.includes('status=pending_repair,repairing,adjust_pending')) return jsonResponse({ list: groups.work, total: groups.work.length })
      if (url.includes('status=done_repair')) return jsonResponse({ list: groups.done_repair, total: groups.done_repair.length })
      if (url.includes('status=closed')) return jsonResponse({ list: groups.closed, total: groups.closed.length })
      return jsonResponse({ list: [], total: 0 })
    }
    return jsonResponse({ list: [] })
  }
}

function renderMyRepairsRoute(path) {
  return render(
    <MemoryRouter initialEntries={[path]}>
      <Routes>
        <Route path="/my-repairs" element={<MyRepairs />} />
      </Routes>
    </MemoryRouter>,
  )
}

async function clickH5EntryAndReadLanding(label) {
  const view = renderH5ProfileRoute()
  await screen.findByText(label, {}, { timeout: 5000 })
  fireEvent.click(screen.getAllByText(label)[0])
  const landing = await screen.findByTestId('landing', {}, { timeout: 5000 })
  const text = landing.textContent || ''
  view.unmount()
  return text
}

describe('#3679 个人中心入口 group 与工作台初始分组', () => {
  it('H5 Profile 纯维修师三入口携带对应 group', async () => {
    window.localStorage.setItem('token', techToken())
    const fixture = { roles: ['repair_technician'], sites: [], repair_access: techAccess }
    installStub(profileStubFor(() => fixture))

    const pendingSearch = await clickH5EntryAndReadLanding('待报价')
    const workingSearch = await clickH5EntryAndReadLanding('维修中')
    const doneSearch = await clickH5EntryAndReadLanding('已完成')

    const pendingOk = pendingSearch === '/my-repairs?tab=service&group=pending_quote'
    const workingOk = workingSearch === '/my-repairs?tab=service&group=working'
    const doneOk = doneSearch === '/my-repairs?tab=service&group=done'
    emit(`PROFILE_H5_GROUP_PENDING_QUOTE=${bit(pendingOk)}`)
    emit(`PROFILE_H5_GROUP_WORKING=${bit(workingOk)}`)
    emit(`PROFILE_H5_GROUP_DONE=${bit(doneOk)}`)
    expect(pendingOk).toBe(true)
    expect(workingOk).toBe(true)
    expect(doneOk).toBe(true)
  })

  it('H5 Profile 员工兼师傅待报价入口携带 group=pending_quote', async () => {
    window.localStorage.setItem('token', employeeTechToken())
    const fixture = {
      roles: ['site_member', 'repair_technician'],
      sites: [{ site_id: 'site-1', role: 'site_member', roles: ['site_member'], site_type: 'normal' }],
      repair_access: techAccess,
    }
    installStub(profileStubFor(() => fixture))

    const search = await clickH5EntryAndReadLanding('待报价')
    const ok = search === '/my-repairs?tab=service&group=pending_quote'
    emit(`PROFILE_H5_EMPLOYEE_TECH_PENDING_QUOTE=${bit(ok)}`)
    expect(ok).toBe(true)
  })

  it('weapp Profile 纯维修师三入口与员工兼师傅待报价入口携带对应 group', async () => {
    const navSpy = vi.spyOn(Taro, 'navigateTo').mockImplementation(() => {})
    window.localStorage.setItem('token', techToken())
    const fixture = { roles: ['repair_technician'], sites: [], repair_access: techAccess }
    installStub(profileStubFor(() => fixture))

    render(<WeappProfile />)
    await screen.findByText('待报价', {}, { timeout: 5000 })

    const urls = {}
    for (const [label, key] of [['待报价', 'pending_quote'], ['维修中', 'working'], ['已完成', 'done']]) {
      navSpy.mockClear()
      fireEvent.click(screen.getAllByText(label)[0])
      await waitFor(() => expect(navSpy.mock.calls.length).toBeGreaterThan(0), { timeout: 2000 })
      urls[key] = String(navSpy.mock.calls[0][0]?.url || '')
    }
    cleanup()

    const pendingOk = urls.pending_quote === '/pages-weapp/my-repairs/index?tab=service&group=pending_quote'
    const workingOk = urls.working === '/pages-weapp/my-repairs/index?tab=service&group=working'
    const doneOk = urls.done === '/pages-weapp/my-repairs/index?tab=service&group=done'
    emit(`PROFILE_WEAPP_GROUP_PENDING_QUOTE=${bit(pendingOk)}`)
    emit(`PROFILE_WEAPP_GROUP_WORKING=${bit(workingOk)}`)
    emit(`PROFILE_WEAPP_GROUP_DONE=${bit(doneOk)}`)
    expect(pendingOk).toBe(true)
    expect(workingOk).toBe(true)
    expect(doneOk).toBe(true)

    window.localStorage.setItem('token', employeeTechToken())
    fixture.roles = ['site_member', 'repair_technician']
    fixture.sites = [{ site_id: 'site-1', role: 'site_member', roles: ['site_member'], site_type: 'normal' }]
    navSpy.mockClear()
    render(<WeappProfile />)
    await screen.findByText('待报价', {}, { timeout: 5000 })
    fireEvent.click(screen.getAllByText('待报价')[0])
    await waitFor(() => expect(navSpy.mock.calls.length).toBeGreaterThan(0), { timeout: 2000 })
    const employeeUrl = String(navSpy.mock.calls[0][0]?.url || '')
    const employeeOk = employeeUrl === '/pages-weapp/my-repairs/index?tab=service&group=pending_quote'
    emit(`PROFILE_WEAPP_EMPLOYEE_TECH_PENDING_QUOTE=${bit(employeeOk)}`)
    expect(employeeOk).toBe(true)
  })

  it('MyRepairs 多组同时非空按 group 选中且旧首个非空首选不生效', async () => {
    window.localStorage.setItem('token', techToken())
    const groups = allGroupsNonEmpty()
    installStub(myRepairsStubFor(() => groups))

    const renderAndWait = async (path, expectedCode) => {
      const view = renderMyRepairsRoute(path)
      await waitFor(() => expect(view.container.textContent).toContain('维修师工作台'), { timeout: 5000 })
      await waitFor(() => expect(view.container.textContent).toContain(expectedCode), { timeout: 5000 })
      const text = view.container.textContent
      view.unmount()
      return text
    }

    const pqText = await renderAndWait('/my-repairs?tab=service&group=pending_quote', 'R-PQ')
    const pqOk = pqText.includes('R-PQ') && !['R-PP', 'R-SHIP', 'R-WORK', 'R-PRET', 'R-DONE'].some((c) => pqText.includes(c))
    emit(`MYREPAIRS_GROUP_PENDING_QUOTE_SELECTED=${bit(pqOk)}`)
    expect(pqOk).toBe(true)

    const workText = await renderAndWait('/my-repairs?tab=service&group=working', 'R-WORK')
    const workOk = workText.includes('R-WORK') && !['R-PQ', 'R-PP', 'R-SHIP', 'R-PRET', 'R-DONE'].some((c) => workText.includes(c))
    const negativeOk = workText.includes('R-WORK') && !workText.includes('R-PQ') && !workText.includes('R-SHIP')
    emit(`MYREPAIRS_GROUP_WORKING_SELECTED=${bit(workOk)}`)
    emit(`NEGATIVE_OLD_FIRST_NONEMPTY=${bit(negativeOk)}`)
    expect(workOk).toBe(true)
    expect(negativeOk).toBe(true)

    const doneText = await renderAndWait('/my-repairs?tab=service&group=done', 'R-DONE')
    const doneOk = doneText.includes('R-DONE') && !['R-PQ', 'R-PP', 'R-SHIP', 'R-WORK', 'R-PRET'].some((c) => doneText.includes(c))
    emit(`MYREPAIRS_GROUP_DONE_SELECTED=${bit(doneOk)}`)
    expect(doneOk).toBe(true)
  })

  it('MyRepairs 无 group 与非法 group 回退首个非空组（shipping）', async () => {
    window.localStorage.setItem('token', techToken())
    const groups = {
      pending_quote: [],
      pending_payment: [],
      shipping: [serviceItem('s-ship', 'R-SHIP', 'shipping')],
      work: [serviceItem('s-work', 'R-WORK', 'repairing')],
      done_repair: [serviceItem('s-pret', 'R-PRET', 'done_repair')],
      closed: [serviceItem('s-done', 'R-DONE', 'closed')],
    }
    installStub(myRepairsStubFor(() => groups))

    const renderAndCheck = async (path) => {
      const view = renderMyRepairsRoute(path)
      await waitFor(() => expect(view.container.textContent).toContain('R-SHIP'), { timeout: 5000 })
      await waitFor(() => expect(view.container.textContent).not.toContain('加载中...'), { timeout: 5000 })
      const text = view.container.textContent
      view.unmount()
      return text.includes('R-SHIP') && !text.includes('R-WORK')
    }

    const noGroupOk = await renderAndCheck('/my-repairs?tab=service')
    emit(`NO_GROUP_FIRST_NONEMPTY_PRESERVED=${bit(noGroupOk)}`)
    expect(noGroupOk).toBe(true)

    const invalidGroupOk = await renderAndCheck('/my-repairs?tab=service&group=bogus')
    emit(`INVALID_GROUP_FALLBACK_FIRST_NONEMPTY=${bit(invalidGroupOk)}`)
    expect(invalidGroupOk).toBe(true)
  })

  it('MyRepairs 用户手动点选「已完成」后刷新不被初始 group 覆盖', async () => {
    window.localStorage.setItem('token', techToken())
    const groups = allGroupsNonEmpty()
    installStub(myRepairsStubFor(() => groups))

    const view = renderMyRepairsRoute('/my-repairs?tab=service&group=working')
    await waitFor(() => expect(view.container.textContent).toContain('R-WORK'), { timeout: 5000 })

    fireEvent.click(screen.getByText('已完成'))
    await waitFor(() => expect(view.container.textContent).toContain('R-DONE'), { timeout: 5000 })
    expect(view.container.textContent).not.toContain('R-WORK')

    const serviceCalls = () => fetchCalls.filter((u) => u.includes('/repair-services')).length
    const before = serviceCalls()
    fireEvent.click(screen.getByText('刷新'))
    await waitFor(() => expect(serviceCalls()).toBeGreaterThan(before), { timeout: 5000 })
    await waitFor(() => {
      expect(view.container.textContent).not.toContain('加载中...')
      expect(view.container.textContent).toContain('R-DONE')
    }, { timeout: 5000 })
    const afterRefresh = view.container.textContent
    const ok = afterRefresh.includes('R-DONE') && !afterRefresh.includes('R-WORK')
    emit(`MANUAL_PICK_NOT_OVERRIDDEN=${bit(ok)}`)
    expect(ok).toBe(true)
  })
})
