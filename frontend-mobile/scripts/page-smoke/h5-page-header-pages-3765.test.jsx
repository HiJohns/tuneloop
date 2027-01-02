// #3765 R2: H5 non-entry pages have a unified title bar + working back control;
// entry tabs have no back control; weapp shared pages do not render the H5 header.
import { describe, it, expect, afterEach, afterAll, beforeEach, vi } from 'vitest'
import { render, cleanup, fireEvent, screen, waitFor } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import Taro from '@tarojs/taro'
import { customerToken } from './mock-platform'
import { env, navigation } from '../../src/platform'

import Setting from '../../src/pages/Setting'
import AccountCancel from '../../src/pages/AccountCancel'
import Invoice from '../../src/pages/Invoice'
import EditProfile from '../../src/pages-weapp/profile/edit/EditProfile'
import ReturnSettlement from '../../src/pages/ReturnSettlement'
import PaymentComplete from '../../src/pages/PaymentComplete'
import RepairPaymentComplete from '../../src/pages/RepairPaymentComplete'
import Success from '../../src/pages/Success'
import Register from '../../src/pages/Register'
import AccountSelect from '../../src/pages/account-select/index'
import TransitWorkbench from '../../src/pages/TransitWorkbench'
import TransitReceive from '../../src/pages/TransitReceive'
import TransitShip from '../../src/pages/TransitShip'
import StaffOrders from '../../src/pages/StaffOrders'
import MembershipCenter from '../../src/pages/MembershipCenter'
import About from '../../src/pages/About'
import Home from '../../src/pages/Home'
import Profile from '../../src/pages/Profile'
import Mall from '../../src/pages/Mall'
import MyRepairs from '../../src/pages/MyRepairs'
import TechList from '../../src/pages/TechList'

const emit = (token) => process.stdout.write(`${token}\n`)
const bit = (v) => (v ? '1' : '0')

const pageResults = {}
const recordPage = (name, result) => { pageResults[name] = result }

const withRouting = (entry, path, Component, extraRoutes = []) => render(
  <MemoryRouter initialEntries={[entry]}>
    <Routes>
      <Route path={path} element={<Component />} />
      {extraRoutes.map(([p, el]) => <Route key={p} path={p} element={el} />)}
    </Routes>
  </MemoryRouter>,
)

const HOME_STUB = <div>HOME_STUB_3765</div>
const PROFILE_STUB = <div>PROFILE_STUB_3765</div>

const PAGES = [
  { name: 'Setting', Component: Setting, entry: '/setting', path: '/setting', title: '平台规则', category: 'missing-title', back: { type: 'safeBack', fallback: '/profile' } },
  { name: 'AccountCancel', Component: AccountCancel, entry: '/account-cancel', path: '/account-cancel', title: '注销账号', category: 'missing-title', back: { type: 'safeBack', fallback: '/membership' } },
  { name: 'Invoice', Component: Invoice, entry: '/invoice', path: '/invoice', title: '申请发票', category: 'missing-title', back: { type: 'safeBack', fallback: '/profile' } },
  { name: 'EditProfile', Component: EditProfile, entry: '/profile/edit', path: '/profile/edit', title: '编辑资料', category: 'missing-title', back: { type: 'safeBack', fallback: '/profile' } },
  { name: 'ReturnSettlement', Component: ReturnSettlement, entry: '/return-settlement?order_id=order-1', path: '/return-settlement', title: '费用更新', category: 'missing-title', back: { type: 'safeBack', fallback: '/order/order-1' } },
  { name: 'PaymentComplete', Component: PaymentComplete, entry: { pathname: '/payment-complete', state: { paymentAmount: 100, damageAmount: 0, orderId: 'abcdef123456', merchantName: 'Test' } }, path: '/payment-complete', title: '支付完成', category: 'missing-title', back: { type: 'safeBack', fallback: '/profile' } },
  { name: 'RepairPaymentComplete', Component: RepairPaymentComplete, entry: { pathname: '/repair-payment-complete', state: { amount: 100, requestId: 'req-1' } }, path: '/repair-payment-complete', title: '支付完成', category: 'missing-title', back: { type: 'safeBack', fallback: '/my-repairs' } },
  { name: 'Success', Component: Success, entry: '/success', path: '/success', title: '支付成功', category: 'missing-title', back: { type: 'route', stub: HOME_STUB } },
  { name: 'Register', Component: Register, entry: '/register', path: '/register', title: '注册账号', category: 'missing-title', back: { type: 'safeBack', fallback: '/' } },
  { name: 'AccountSelect', Component: AccountSelect, entry: '/account-select', path: '/account-select', title: '选择登录点', category: 'missing-title', back: { type: 'route', to: '/profile', stub: PROFILE_STUB, marker: 'PROFILE_STUB_3765' } },
  { name: 'TransitWorkbench', Component: TransitWorkbench, entry: '/transit-workbench', path: '/transit-workbench', title: '中转工作台', category: 'missing-back', back: { type: 'safeBack', fallback: '/profile' } },
  { name: 'TransitReceive', Component: TransitReceive, entry: '/transit-receive?session=s1', path: '/transit-receive', title: '中转收货', category: 'missing-back', back: { type: 'safeBack', fallback: '/transit-workbench' } },
  { name: 'TransitShip', Component: TransitShip, entry: '/transit-ship?session=s1', path: '/transit-ship', title: '中转发货', category: 'missing-back', back: { type: 'safeBack', fallback: '/transit-workbench' } },
  { name: 'StaffOrders', Component: StaffOrders, entry: '/staff/orders', path: '/staff/orders', title: '订单管理', category: 'missing-back', back: { type: 'safeBack', fallback: '/profile' } },
  { name: 'MembershipCenter', Component: MembershipCenter, entry: '/membership', path: '/membership', title: '会员中心', category: 'membership', back: { type: 'safeBack', fallback: '/profile' } },
]

let safeBackSpy = null
let baseFetch = null

const jsonArray = (data) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => ({ code: 20000, data, message: 'success' }),
  text: async () => JSON.stringify({ code: 20000, data, message: 'success' }),
  clone() { return this },
})

beforeEach(() => {
  safeBackSpy = vi.spyOn(navigation, 'safeBack').mockImplementation(() => {})
  baseFetch = globalThis.fetch
  globalThis.fetch = vi.fn(async (input, options) => {
    const url = String(input)
    if (url.includes('/user/invoices')) return jsonArray([])
    return baseFetch(input, options)
  })
})

afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
  if (baseFetch) globalThis.fetch = baseFetch
  baseFetch = null
  safeBackSpy = null
})

describe('#3765 PAGES non-entry title bar and back', () => {
  for (const page of PAGES) {
    it(`renders title + back for ${page.name}`, async () => {
      const result = { render: false, title: false, back: false }
      recordPage(page.name, result)

      const extraRoutes = page.back.type === 'route' ? [[page.back.to || '/', page.back.stub]] : []
      withRouting(page.entry, page.path, page.Component, extraRoutes)

      await waitFor(() => {
        expect(screen.getByTestId('h5-page-header')).toBeTruthy()
      })
      const titleEl = screen.getByTestId('h5-page-title')
      const backEl = screen.getByTestId('h5-page-back')
      result.render = Boolean(titleEl && backEl)
      result.title = titleEl.textContent === page.title
      expect(result.title, `${page.name} title`).toBe(true)

      const leafOk = backEl.textContent.trim() === '‹'
      expect(leafOk, `${page.name} back leaf ‹`).toBe(true)

      if (page.back.type === 'safeBack') {
        fireEvent.click(backEl)
        const calls = safeBackSpy.mock.calls
        result.back = calls.length === 1 && calls[0][0] === page.back.fallback
        expect(calls.length, `${page.name} safeBack call count`).toBe(1)
        expect(calls[0][0], `${page.name} safeBack fallback`).toBe(page.back.fallback)
      } else {
        const marker = page.back.marker || 'HOME_STUB_3765'
        fireEvent.click(backEl)
        await waitFor(() => {
          expect(document.body.textContent).toContain(marker)
        })
        result.back = document.body.textContent.includes(marker)
      }
      expect(result.render).toBe(true)
      expect(result.back, `${page.name} back action`).toBe(true)
    })
  }

  afterAll(() => {
    const done = PAGES.filter((p) => pageResults[p.name])
    const missingTitle = PAGES.filter((p) => p.category === 'missing-title')
    const missingBack = PAGES.filter((p) => p.category === 'missing-back')
    const membership = PAGES.filter((p) => p.category === 'membership')
    const countPassed = (list, field) => list.filter((p) => pageResults[p.name]?.[field]).length

    emit(`R2_MISSING_TITLE_PAGES=${countPassed(missingTitle, 'title')}`)
    emit(`R2_MISSING_BACK_PAGES=${countPassed(missingBack, 'back')}`)
    emit(`R2_MIGRATED_MEMBERSHIP=${countPassed(membership, 'back')}`)
    emit(`R2_PAGE_OK=${done.filter((p) => pageResults[p.name].render && pageResults[p.name].back).length}`)
    emit(`R2_PAGE_TITLES_OK=${done.filter((p) => pageResults[p.name].title).length}`)
    emit(`R2_PAGE_BACK_OK=${done.filter((p) => pageResults[p.name].back).length}`)
  })
})

describe('#3765 ENTRY tab pages have no back control', () => {
  const results = { noBack: false, headerOk: false }

  const entryCases = [
    { name: 'Home', Component: Home, entry: '/', token: null, title: null },
    { name: 'Profile', Component: Profile, entry: '/profile', token: null, title: null },
    { name: 'Mall', Component: Mall, entry: '/mall', token: null, title: '商城' },
    { name: 'MyRepairs', Component: MyRepairs, entry: '/my-repairs', token: 'customer', title: '我的维修服务' },
    { name: 'TechList', Component: TechList, entry: '/tech-list', token: 'customer', title: '维修' },
  ]

  it('renders all five entry tabs without h5-page-back', async () => {
    let allNoBack = true
    let allHeader = true
    for (const c of entryCases) {
      cleanup()
      if (c.token === 'customer') {
        window.localStorage.setItem('token', customerToken())
        window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
      } else {
        window.localStorage.setItem('token', `smoke.${btoa(JSON.stringify({ sub: 'user-1', user_id: 'user-1', role: 'STAFF', oid: 'org-1', tid: 'tenant-1', exp: Math.floor(Date.now() / 1000) + 86400 }))}.signature`)
      }
      const Comp = c.Component
      render(
        <MemoryRouter initialEntries={[c.entry]}>
          <Routes>
            <Route path="*" element={<Comp />} />
          </Routes>
        </MemoryRouter>,
      )
      await waitFor(() => {
        expect(document.body.textContent.length).toBeGreaterThan(0)
      })
      const back = document.querySelector('[data-testid="h5-page-back"]')
      if (back) allNoBack = false
      if (c.title) {
        const header = screen.queryByTestId('h5-page-header')
        const titleEl = screen.queryByTestId('h5-page-title')
        const ok = Boolean(header && titleEl && titleEl.textContent === c.title)
        if (!ok) allHeader = false
        expect(ok, `${c.name} header + title`).toBe(true)
      } else {
        const header = screen.queryByTestId('h5-page-header')
        if (header) allHeader = false
      }
    }
    results.noBack = allNoBack
    results.headerOk = allHeader
    expect(allNoBack).toBe(true)
    expect(allHeader).toBe(true)
  })

  afterAll(() => {
    emit(`R2_ENTRY_NO_BACK=${bit(results.noBack)}`)
    emit(`R2_ENTRY_HEADER_OK=${bit(results.headerOk)}`)
  })
})

describe('#3765 WEAPP shared pages do not render the H5 header', () => {
  let noHeader = false
  let techEntryOk = false

  it('renders null header for shared pages when env.isMiniProgram is true', async () => {
    const descriptor = Object.getOwnPropertyDescriptor(env, 'isMiniProgram')
    Object.defineProperty(env, 'isMiniProgram', { value: true, configurable: true, writable: true })
    try {
      const sharedPages = [
        { Component: Setting, entry: '/setting', path: '/setting' },
        { Component: AccountCancel, entry: '/account-cancel', path: '/account-cancel' },
        { Component: Invoice, entry: '/invoice', path: '/invoice' },
        { Component: About, entry: '/about', path: '/about' },
      ]
      let ok = true
      for (const p of sharedPages) {
        cleanup()
        withRouting(p.entry, p.path, p.Component)
        await waitFor(() => {
          expect(document.body.textContent.length).toBeGreaterThan(0)
        })
        if (document.querySelector('[data-testid="h5-page-header"]')) ok = false
        expect(document.querySelector('[data-testid="h5-page-header"]'), `${p.path} weapp no header`).toBeNull()
      }
      noHeader = ok
      expect(ok).toBe(true)
    } finally {
      if (descriptor) Object.defineProperty(env, 'isMiniProgram', descriptor)
    }
  })

  it('keeps the weapp TechList 我的维修 entry clickable with active count and no H5 header', async () => {
    const descriptor = Object.getOwnPropertyDescriptor(env, 'isMiniProgram')
    const navSpy = vi.spyOn(Taro, 'navigateTo').mockImplementation(() => {})
    const prevFetch = globalThis.fetch
    try {
      Object.defineProperty(env, 'isMiniProgram', { value: true, configurable: true, writable: true })
      window.localStorage.setItem('token', customerToken())
      window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
      globalThis.fetch = vi.fn(async (input, options) => {
        const url = String(input)
        if (url.includes('/common/repair-technicians/active-session-count')) {
          return jsonArray({ count: 2 })
        }
        if (url.includes('/common/repair-technicians')) return jsonArray({ list: [] })
        return prevFetch ? prevFetch(input, options) : jsonArray({ list: [] })
      })

      render(
        <MemoryRouter initialEntries={['/tech-list']}>
          <Routes>
            <Route path="*" element={<TechList />} />
          </Routes>
        </MemoryRouter>,
      )

      const entry = await screen.findByTestId('tech-my-repairs-entry')
      await waitFor(() => {
        expect(entry.textContent).toContain('我的维修')
        expect(entry.textContent).toContain('2')
      })
      const headerAbsent = document.querySelector('[data-testid="h5-page-header"]') === null
      const labelOk = entry.textContent.includes('我的维修') && entry.textContent.includes('2')

      fireEvent.click(entry)
      const navOk = navSpy.mock.calls.some(([opts]) => opts && opts.url === '/pages-weapp/my-repairs/index')

      techEntryOk = headerAbsent && labelOk && navOk
      expect(headerAbsent, 'weapp TechList no h5-page-header').toBe(true)
      expect(labelOk, 'weapp TechList 我的维修 + activeCount').toBe(true)
      expect(navOk, 'weapp TechList navigates to /pages-weapp/my-repairs/index').toBe(true)
    } finally {
      if (descriptor) Object.defineProperty(env, 'isMiniProgram', descriptor)
      navSpy.mockRestore()
      if (prevFetch) globalThis.fetch = prevFetch
    }
  })

  afterAll(() => {
    emit(`R2_WEAPP_NO_HEADER=${bit(noHeader)}`)
    emit(`R2_WEAPP_TECH_ENTRY=${bit(techEntryOk)}`)
  })
})
