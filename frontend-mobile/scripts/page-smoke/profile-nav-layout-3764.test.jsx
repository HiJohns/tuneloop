// #3764：H5 个人中心金刚区单行均布布局（与 weapp 一致），保持点击导航与角标。
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, fireEvent, waitFor, cleanup, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation } from 'react-router-dom'
import Taro from '@tarojs/taro'

import Profile from '../../src/pages/Profile'
import WeappProfile from '../../src/pages-weapp/Profile'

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

const staffToken = () => makeJwt({
  sub: 'staff-3764', role: 'STAFF', fn_roles: ['site_member'], oid: 'site-1', tid: 'merchant-a',
})
const staffTechToken = () => makeJwt({
  sub: 'staff-tech-3764', role: 'STAFF', fn_roles: ['site_member', 'repair_technician'], oid: 'site-1', tid: 'merchant-a',
})
const pureTechToken = () => makeJwt({
  sub: 'pure-tech-3764', role: 'STAFF', fn_roles: ['repair_technician'], oid: 'site-1', tid: 'merchant-a',
})
const customerToken = () => makeJwt({
  sub: 'customer-3764', role: 'USER',
})

const normalSite = { site_id: 'site-1', role: 'site_member', roles: ['site_member'], site_type: 'normal' }
const transitSite = { site_id: 'site-2', role: 'site_member', roles: ['site_member'], site_type: 'transit' }

let originalFetch = null
let fetchMock = null
let fetchCalls = []

function installStub(handler) {
  if (!originalFetch) originalFetch = globalThis.fetch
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
        <Route path="*" element={<LandingEcho />} />
      </Routes>
    </MemoryRouter>,
  )
}

function profileStubFor(fixture) {
  return (url) => {
    if (url.includes('/site-members/me')) {
      return jsonResponse({
        roles: fixture.roles || [],
        sites: fixture.sites || [],
        repair_access: fixture.repair_access,
      })
    }
    if (url.includes('/repair-services')) return jsonResponse({ list: [], total: fixture.pendingQuoteTotal || 0 })
    if (url.includes('/notifications/unread-count')) return jsonResponse({ count: 0 })
    if (url.includes('/user/orders/counts')) {
      return jsonResponse({ reserved: 0, in_lease: 0, returning: 0, completed: 0, ...(fixture.orderCounts || {}) })
    }
    if (url.includes('/user/invitations/pending')) return jsonResponse({ list: [], count: 0 })
    if (url.includes('/users/me')) return jsonResponse({ id: 'u-3764', name: '测试用户', phone: '13800000000' })
    if (url.includes('/user/pending-orders')) return jsonResponse({ list: [] })
    return jsonResponse({ list: [] })
  }
}

const isZero = (value) => value === '0' || value === '0px'

const childFlexOk = (el) => {
  const flex = el.style.flex || ''
  if (flex === '1 1 0%') return true
  const grow = el.style.flexGrow || ''
  const shrink = el.style.flexShrink || ''
  const basis = el.style.flexBasis || ''
  return (grow === '1' || grow === '') && (shrink === '1' || shrink === '') && basis === '0%'
}

const isSingleRowGrid = (el, expectedCount) => {
  if (!el) return false
  if (el.style.display !== 'flex') return false
  if (el.style.flexWrap !== 'nowrap') return false
  if (!el.style.justifyContent || el.style.justifyContent !== 'space-around') return false
  const classes = String(el.className || '').split(/\s+/).filter(Boolean)
  if (classes.includes('grid') || classes.some((c) => /^grid-cols-\d+$/.test(c))) return false
  if (classes.includes('justify-around')) return false
  if (el.children.length !== expectedCount) return false
  for (const child of Array.from(el.children)) {
    if (!childFlexOk(child)) return false
    if (!isZero(child.style.minWidth)) return false
  }
  return true
}

function makeNegativeGrid3() {
  const el = document.createElement('div')
  el.className = 'grid grid-cols-3'
  el.style.display = 'flex'
  el.style.flexWrap = 'nowrap'
  el.style.justifyContent = 'space-around'
  for (let i = 0; i < 4; i += 1) {
    const child = document.createElement('div')
    child.style.flex = '1 1 0%'
    child.style.minWidth = '0'
    el.appendChild(child)
  }
  return el
}

function makeNegativeJustifyAroundClass() {
  const el = document.createElement('div')
  el.className = 'flex justify-around'
  el.style.display = 'flex'
  el.style.flexWrap = 'nowrap'
  el.style.justifyContent = 'space-around'
  for (let i = 0; i < 4; i += 1) {
    const child = document.createElement('div')
    child.style.flex = '1 1 0%'
    child.style.minWidth = '0'
    el.appendChild(child)
  }
  return el
}

function makeNegativeMissingMinWidth() {
  const el = document.createElement('div')
  el.style.display = 'flex'
  el.style.flexWrap = 'nowrap'
  el.style.justifyContent = 'space-around'
  for (let i = 0; i < 4; i += 1) {
    const child = document.createElement('div')
    child.style.flex = '1 1 0%'
    if (i !== 2) child.style.minWidth = '0'
    el.appendChild(child)
  }
  return el
}

async function renderH5Fixture(fixture, waitForText) {
  window.localStorage.setItem('token', fixture.token)
  installStub(profileStubFor(fixture))
  const view = renderH5ProfileRoute()
  await screen.findByTestId('profile-nav-grid', {}, { timeout: 5000 })
  if (waitForText) await screen.findByText(waitForText, {}, { timeout: 5000 })
  return view
}

function itemLabels(grid) {
  return Array.from(grid.children).map((child) => {
    const span = child.querySelector('span')
    return String(span ? span.textContent : child.textContent || '').trim()
  })
}

function entryFor(label) {
  const textEl = screen.getAllByText(label)[0]
  const entry = textEl.parentElement
  if (!entry) throw new Error(`entry not found for ${label}`)
  return entry
}

describe('#3764 LAYOUT H5', () => {
  it('员工 4 项单行均布，不再 grid-cols-3 换行', async () => {
    await renderH5Fixture({
      token: staffToken(),
      roles: ['site_member'],
      sites: [normalSite],
    }, '发货')
    const grid = screen.getByTestId('profile-nav-grid')
    const ok = isSingleRowGrid(grid, 4) && itemLabels(grid).join('|') === '订单管理|乐器管理|接收|发货'
    emit(`R1_STAFF_4_ITEMS_SINGLE_ROW=${bit(ok)}`)
    expect(ok).toBe(true)
  })

  it('员工兼师傅 5 项单行均布', async () => {
    await renderH5Fixture({
      token: staffTechToken(),
      roles: ['site_member', 'repair_technician'],
      sites: [normalSite],
      pendingQuoteTotal: 2,
    }, '待报价')
    const grid = screen.getByTestId('profile-nav-grid')
    const ok = isSingleRowGrid(grid, 5)
    emit(`R1_STAFF_TECH_5_ITEMS_SINGLE_ROW=${bit(ok)}`)
    expect(ok).toBe(true)
  })

  it('中转员工 5 项单行均布', async () => {
    await renderH5Fixture({
      token: staffToken(),
      roles: ['site_member'],
      sites: [normalSite, transitSite],
    }, '中转工作台')
    const grid = screen.getByTestId('profile-nav-grid')
    const ok = isSingleRowGrid(grid, 5)
    emit(`R1_STAFF_TRANSIT_5_ITEMS_SINGLE_ROW=${bit(ok)}`)
    expect(ok).toBe(true)
  })

  it('员工兼师傅 + 中转 6 项单行均布', async () => {
    await renderH5Fixture({
      token: staffTechToken(),
      roles: ['site_member', 'repair_technician'],
      sites: [normalSite, transitSite],
      pendingQuoteTotal: 1,
    }, '中转工作台')
    const grid = screen.getByTestId('profile-nav-grid')
    const ok = isSingleRowGrid(grid, 6)
    emit(`R1_STAFF_TECH_TRANSIT_6_ITEMS_SINGLE_ROW=${bit(ok)}`)
    expect(ok).toBe(true)
  })

  it('纯维修师 4 项文案/顺序保持且单行均布', async () => {
    await renderH5Fixture({
      token: pureTechToken(),
      roles: ['repair_technician'],
      sites: [],
    }, '待报价')
    const grid = screen.getByTestId('profile-nav-grid')
    const ok = isSingleRowGrid(grid, 4) && itemLabels(grid).join('|') === '待报价|维修中|已完成|系统通知'
    emit(`R1_PURE_TECH_4_ITEMS_PRESERVED=${bit(ok)}`)
    expect(ok).toBe(true)
  })

  it('顾客 4 项文案/顺序保持且单行均布', async () => {
    await renderH5Fixture({
      token: customerToken(),
      roles: [],
      sites: [],
    }, '租赁中')
    const grid = screen.getByTestId('profile-nav-grid')
    const ok = isSingleRowGrid(grid, 4) && itemLabels(grid).join('|') === '租赁记录|维修记录|待支付|租赁中'
    emit(`R1_CUSTOMER_4_ITEMS_PRESERVED=${bit(ok)}`)
    expect(ok).toBe(true)
  })

  it('负例守卫拒绝 grid-cols-3 容器、justify-around class 与缺 minWidth:0 子项', () => {
    const grid3Rejected = !isSingleRowGrid(makeNegativeGrid3(), 4)
    const justifyAroundRejected = !isSingleRowGrid(makeNegativeJustifyAroundClass(), 4)
    const minWidthRejected = !isSingleRowGrid(makeNegativeMissingMinWidth(), 4)
    const ok = grid3Rejected && justifyAroundRejected && minWidthRejected
    emit(`R1_NEGATIVE_GRID3_GUARD_REJECTS=${bit(ok)}`)
    expect(ok).toBe(true)
  })

  it('六个角色容器均无 grid 换行类且均具窄屏收缩契约', async () => {
    const cases = [
      { token: staffToken(), roles: ['site_member'], sites: [normalSite], wait: '发货', count: 4 },
      { token: staffTechToken(), roles: ['site_member', 'repair_technician'], sites: [normalSite], pendingQuoteTotal: 1, wait: '待报价', count: 5 },
      { token: staffToken(), roles: ['site_member'], sites: [normalSite, transitSite], wait: '中转工作台', count: 5 },
      { token: staffTechToken(), roles: ['site_member', 'repair_technician'], sites: [normalSite, transitSite], pendingQuoteTotal: 1, wait: '中转工作台', count: 6 },
      { token: pureTechToken(), roles: ['repair_technician'], sites: [], wait: '待报价', count: 4 },
      { token: customerToken(), roles: [], sites: [], wait: '租赁中', count: 4 },
    ]
    let noGrid3 = 1
    let noJustifyAround = 1
    let shrink = 1
    for (const fixture of cases) {
      const view = await renderH5Fixture(fixture, fixture.wait)
      const grid = screen.getByTestId('profile-nav-grid')
      const classes = String(grid.className || '').split(/\s+/).filter(Boolean)
      if (classes.some((c) => c === 'grid' || /^grid-cols-\d+$/.test(c))) noGrid3 = 0
      if (classes.includes('justify-around')) noJustifyAround = 0
      if (!isSingleRowGrid(grid, fixture.count)) shrink = 0
      view.unmount()
    }
    emit(`R1_NO_GRID3_CONTAINER=${bit(noGrid3)}`)
    emit(`R1_NO_JUSTIFY_AROUND_CLASS=${bit(noJustifyAround)}`)
    emit(`R1_NARROW_SHRINK_CONTRACT=${bit(shrink)}`)
    expect(noGrid3).toBe(1)
    expect(noJustifyAround).toBe(1)
    expect(shrink).toBe(1)
  })
})

describe('#3764 INTERACTION', () => {
  it('员工点击订单管理/乐器管理跳转既有路由', async () => {
    const view = await renderH5Fixture({
      token: staffToken(),
      roles: ['site_member'],
      sites: [normalSite],
    }, '发货')
    fireEvent.click(screen.getByText('订单管理'))
    const orders = await screen.findByTestId('landing', {}, { timeout: 5000 })
    const ordersOk = orders.textContent === '/staff/orders'
    view.unmount()

    await renderH5Fixture({
      token: staffToken(),
      roles: ['site_member'],
      sites: [normalSite],
    }, '发货')
    fireEvent.click(screen.getByText('乐器管理'))
    const instruments = await screen.findByTestId('landing', {}, { timeout: 5000 })
    const instrumentsOk = instruments.textContent === '/staff/instruments'
    cleanup()
    const ok = ordersOk && instrumentsOk
    emit(`R2_CLICK_NAV_PRESERVED=${bit(ok)}`)
    expect(ok).toBe(true)
  })

  it('员工兼师傅待报价角标与点击跳转保持', async () => {
    const view = await renderH5Fixture({
      token: staffTechToken(),
      roles: ['site_member', 'repair_technician'],
      sites: [normalSite],
      pendingQuoteTotal: 2,
    }, '待报价')
    const entryText = String(entryFor('待报价').textContent || '')
    const badgeOk = entryText.includes('2')
    fireEvent.click(screen.getByText('待报价'))
    const landing = await screen.findByTestId('landing', {}, { timeout: 5000 })
    const navOk = landing.textContent === '/my-repairs?tab=service&group=pending_quote'
    view.unmount()
    const ok = badgeOk && navOk
    emit(`R2_STAFF_BADGE_PRESERVED=${bit(ok)}`)
    expect(ok).toBe(true)
  })

  it('顾客待支付/租赁中角标与点击跳转保持', async () => {
    await renderH5Fixture({
      token: customerToken(),
      roles: [],
      sites: [],
      orderCounts: { reserved: 3, in_lease: 1, returning: 0, completed: 0 },
    }, '租赁中')
    const reservedOk = String(entryFor('待支付').textContent || '').includes('3')
    const inLeaseOk = String(entryFor('租赁中').textContent || '').includes('1')
    fireEvent.click(screen.getByText('待支付'))
    const landing = await screen.findByTestId('landing', {}, { timeout: 5000 })
    const navOk = landing.textContent === '/my-leases?status=reserved'
    const ok = reservedOk && inLeaseOk && navOk
    emit(`R2_CUSTOMER_BADGE_PRESERVED=${bit(ok)}`)
    expect(ok).toBe(true)
  })

  it('weapp 金刚区仍为单行 flex 且无 H5 testid', async () => {
    const navSpy = vi.spyOn(Taro, 'navigateTo').mockImplementation(() => {})
    window.localStorage.setItem('token', staffToken())
    installStub(profileStubFor({ roles: ['site_member'], sites: [normalSite] }))
    render(<WeappProfile />)
    await screen.findByText('发货', {}, { timeout: 5000 })
    const entry = entryFor('订单管理')
    const container = entry.parentElement
    const children = container ? Array.from(container.children) : []
    const isFlex = !!container && container.style.display === 'flex' && container.style.justifyContent === 'space-around'
    const countOk = children.length === 4
    const noH5TestId = !!container && !container.hasAttribute('data-testid') && !document.querySelector('[data-testid="profile-nav-grid"]')
    fireEvent.click(entry)
    await waitFor(() => expect(navSpy.mock.calls.length).toBeGreaterThan(0), { timeout: 2000 })
    const ok = isFlex && countOk && noH5TestId
    emit(`R2_WEAPP_SINGLE_ROW_UNCHANGED=${bit(ok)}`)
    expect(ok).toBe(true)
  })
})
