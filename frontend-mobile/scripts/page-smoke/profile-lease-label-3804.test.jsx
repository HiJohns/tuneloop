// #3804: H5/weapp 个人中心顾客金刚区租赁入口文案统一为「租赁中」
// （原「服务中」），点击仍进入 in_lease 筛选并高亮「租赁中」；weapp 访客
// 灰态分支同步改名；角标逻辑保持；源码不得残留旧文案。
//
// 该文件是 R1 的唯一可执行断言源：每个用例通过 process.stdout.write 输出
// `KEY=value` 机器行（scripts/page-smoke/setup.js 已把 console.log 打桩），
// 由 scripts/verify-3804.sh 逐行 grep。

import fs from 'node:fs'
import path from 'node:path'
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, fireEvent, screen, waitFor, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation } from 'react-router-dom'
import Taro from '@tarojs/taro'

import Profile from '../../src/pages/Profile'
import WeappProfile from '../../src/pages-weapp/Profile'
import MyLeases from '../../src/pages/MyLeases'
import WeappMyLeases from '../../src/pages-weapp/MyLeases'

const emit = (key, value) => process.stdout.write(`${key}=${value}\n`)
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

const customerToken = () => makeJwt({ sub: 'customer-3804', role: 'USER' })

const ORDER_COUNTS = { reserved: 3, in_lease: 2, returning: 0, completed: 0 }

let originalFetch = null

function installStub(handler) {
  if (!originalFetch) originalFetch = globalThis.fetch
  globalThis.fetch = vi.fn(async (input) => {
    const url = String(input)
    if (handler) {
      const result = handler(url)
      if (result) return result
    }
    if (url.includes('/site-members/me')) return jsonResponse({ roles: [], sites: [] })
    if (url.includes('/users/me')) {
      return jsonResponse({ id: 'customer-3804', name: '顾客甲', phone: '13800000000' })
    }
    if (url.includes('/user/orders/counts')) return jsonResponse(ORDER_COUNTS)
    if (url.includes('/notifications/unread-count')) return jsonResponse({ count: 0 })
    if (url.includes('/user/invitations/pending')) return jsonResponse({ list: [], count: 0 })
    if (url.includes('/user/pending-orders')) return jsonResponse({ list: [] })
    if (url.includes('/repair-services')) return jsonResponse({ list: [], total: 0 })
    if (url.includes('/orders')) return jsonResponse({ list: [], total: 0 })
    return jsonResponse({ list: [] })
  })
}

afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
  if (originalFetch) {
    globalThis.fetch = originalFetch
    originalFetch = null
  }
  window.history.replaceState({}, '', '/')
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

function weappGridFor(label) {
  const textEl = screen.getAllByText(label)[0]
  const item = textEl.parentElement
  if (!item || !item.parentElement) throw new Error(`grid not found for ${label}`)
  return item.parentElement
}

function hasOldLeaseLabel(source) {
  return source.includes('服务中')
}

describe('#3804 lease label unified on H5/weapp profile', () => {
  it('TestProfileLeaseLabelH5Customer_3804 renders 租赁中 and navigates to in_lease filter', async () => {
    window.localStorage.setItem('token', customerToken())
    installStub()

    renderH5ProfileRoute()
    await screen.findByText('租赁记录', {}, { timeout: 5000 })

    const grid = screen.getByTestId('profile-nav-grid')
    const labels = itemLabels(grid).join('|')
    const labelOk = labels === '租赁记录|维修记录|待支付|租赁中' && !String(grid.textContent || '').includes('服务中')
    expect(labelOk).toBe(true)
    emit('R1_H5_CUSTOMER_LABEL', bit(labelOk))

    fireEvent.click(screen.getByText('租赁中'))
    const landing = await screen.findByTestId('landing', {}, { timeout: 5000 })
    const landingOk = landing.textContent === '/my-leases?status=in_lease'
    expect(landingOk).toBe(true)
    cleanup()

    installStub()
    render(
      <MemoryRouter initialEntries={['/my-leases?status=in_lease']}>
        <Routes>
          <Route path="/my-leases" element={<MyLeases />} />
        </Routes>
      </MemoryRouter>,
    )
    await waitFor(() => {
      expect(screen.getByTestId('leases-filter-bar')).toBeTruthy()
    }, { timeout: 5000 })
    const chip = screen.getByTestId('leases-subfilter-in_lease')
    const chipOk = chip.getAttribute('data-active') === '1' && (chip.textContent || '').trim() === '租赁中'
    expect(chipOk).toBe(true)
    const navOk = landingOk && chipOk
    emit('R1_H5_CLICK_NAV', bit(navOk))
  })

  it('TestProfileLeaseLabelWeappCustomer_3804 renders 租赁中 and navigates to in_lease filter', async () => {
    window.localStorage.setItem('token', customerToken())
    installStub()
    const navSpy = vi.spyOn(Taro, 'navigateTo').mockImplementation(() => {})
    window.history.replaceState({}, '', '/pages-weapp/profile/index')

    render(<WeappProfile />)
    await screen.findByText('租赁记录', {}, { timeout: 5000 })

    const grid = weappGridFor('租赁记录')
    const labels = itemLabels(grid).join('|')
    const labelOk = labels === '租赁记录|维修记录|待支付|租赁中' && !String(grid.textContent || '').includes('服务中')
    expect(labelOk).toBe(true)
    emit('R1_WEAPP_CUSTOMER_LABEL', bit(labelOk))

    fireEvent.click(screen.getByText('租赁中'))
    await waitFor(() => expect(navSpy.mock.calls.length).toBeGreaterThan(0), { timeout: 2000 })
    const navUrl = navSpy.mock.calls[0][0]?.url || ''
    const navOk = navUrl === '/pages-weapp/my-leases/index?status=in_lease'
    expect(navOk).toBe(true)
    cleanup()

    const weappNavSpy = vi.spyOn(Taro, 'navigateTo').mockImplementation(() => {})
    installStub()
    window.history.replaceState({}, '', '/pages-weapp/my-leases/index?status=in_lease')
    render(<WeappMyLeases />)
    await waitFor(() => {
      expect(screen.getByTestId('leases-filter-bar')).toBeTruthy()
    }, { timeout: 5000 })
    const chip = screen.getByTestId('leases-subfilter-in_lease')
    const chipOk = chip.getAttribute('data-active') === '1' && (chip.textContent || '').trim() === '租赁中'
    expect(chipOk).toBe(true)
    expect(weappNavSpy).toBeTruthy()
    emit('R1_WEAPP_CLICK_NAV', bit(navOk && chipOk))
  })

  it('TestProfileLeaseLabelWeappGuest_3804 renders 租赁中 in guest grey branch', async () => {
    window.localStorage.clear()
    installStub()

    render(<WeappProfile />)
    await screen.findByText('待付款', {}, { timeout: 5000 })

    const grid = weappGridFor('待付款')
    const labels = itemLabels(grid).join('|')
    const ok = labels === '待付款|租赁中|维修中' && !String(grid.textContent || '').includes('服务中')
    expect(ok).toBe(true)
    emit('R1_WEAPP_GUEST_LABEL', bit(ok))
  })

  it('TestProfileLeaseLabelBadges_3804 preserves in_lease and reserved badges', async () => {
    window.localStorage.setItem('token', customerToken())
    installStub()

    renderH5ProfileRoute()
    await screen.findByText('租赁记录', {}, { timeout: 5000 })
    const h5Lease = String(entryFor('租赁中').textContent || '')
    const h5Reserved = String(entryFor('待支付').textContent || '')
    const h5Ok = h5Lease.includes('2') && h5Reserved.includes('3')
    cleanup()

    installStub()
    render(<WeappProfile />)
    await screen.findByText('租赁记录', {}, { timeout: 5000 })
    const weappLease = String(entryFor('租赁中').textContent || '')
    const weappReserved = String(entryFor('待支付').textContent || '')
    const weappOk = weappLease.includes('2') && weappReserved.includes('3')

    const ok = h5Ok && weappOk
    expect(ok).toBe(true)
    emit('R1_BADGE_PRESERVED', bit(ok))
  })

  it('TestProfileLeaseLabelSource_3804 has no old label and negative guard rejects old snippet', () => {
    const h5Source = fs.readFileSync(path.resolve(process.cwd(), 'src/pages/Profile.jsx'), 'utf8')
    const weappSource = fs.readFileSync(path.resolve(process.cwd(), 'src/pages-weapp/Profile.jsx'), 'utf8')
    const sourceOk = !hasOldLeaseLabel(h5Source) && !hasOldLeaseLabel(weappSource)
    expect(sourceOk).toBe(true)
    emit('R1_SOURCE_OLD_LABEL_ABSENT', bit(sourceOk))

    const syntheticOld = '<Text className="text-xs font-bold text-zinc-700">服务中</Text>'
    const rejected = hasOldLeaseLabel(syntheticOld)
    expect(rejected).toBe(true)
    emit('R1_NEGATIVE_OLD_LABEL_GUARD_REJECTS', bit(rejected))
  })
})
