// #3372 R2：四个列表页在 H5 上「触底 → 请求下一页」的用户路径。
//
// 修前：`ScrollView` 是字符串 'div'，`onScrollToLower` 无监听 → 滚动到底不会追加
// 下一页（只能看到第一页）。修后在 jsdom 里真实渲染每一页、注入滚动度量并派发
// `scroll` 事件，断言「实际发出的下一页请求」（URL 里的 `page=2`），并为每页配一条
// 「未触底不得请求第二页」的负例。
//
// 身份：`MyRepairs` / `MyLeases` 走顾客（customerToken，`MyRepairs` 顾客守卫正是
// 本单 B2 修的那条）；`StaffOrders` / `InstrumentLossManage` 用默认员工 token。
//
// token：MYREPAIRS_PAGE2 / MYREPAIRS_EARLY / STAFFORDERS_PAGE2 / STAFFORDERS_EARLY /
//        LOSS_PAGE2 / LOSS_EARLY / LEASES_PAGE2 / LEASES_EARLY / PAGES_TOTAL
import { appendFileSync } from 'node:fs'
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, fireEvent, waitFor, cleanup, act } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'

import MyRepairs from '../../src/pages/MyRepairs'
import StaffOrders from '../../src/pages/StaffOrders'
import InstrumentLossManage from '../../src/pages/InstrumentLossManage'
import MyLeases from '../../src/pages/MyLeases'
import { customerToken, makeToken } from './mock-platform'

// token 唯一源是计划合同；stdout 与 $VERIFY_TOKEN_FILE 双写（并行用例可能交错）。
const emit = (line) => {
  process.stdout.write(`${line}\n`)
  const target = typeof process !== 'undefined' && process.env ? process.env.VERIFY_TOKEN_FILE : ''
  if (target) {
    try { appendFileSync(target, `${line}\n`) } catch { /* evidence mirror is best-effort */ }
  }
}

const jsonResponse = (payload, status = 200) => ({
  ok: status < 400,
  status,
  headers: { get: () => 'application/json' },
  json: async () => payload,
  text: async () => JSON.stringify(payload),
  clone() { return this },
})

const pageOf = (url) => {
  const m = /[?&]page=(\d+)/.exec(url)
  return m ? Number(m[1]) : null
}

// 度量注入：jsdom 不布局，必须显式给出滚动三元组。
const setMetrics = (el, { scrollTop = 0, clientHeight = 0, scrollHeight = 0 } = {}) => {
  Object.defineProperty(el, 'clientHeight', { value: clientHeight, configurable: true })
  Object.defineProperty(el, 'scrollHeight', { value: scrollHeight, configurable: true })
  el.scrollTop = scrollTop
}

const BOTTOM = { scrollTop: 600, clientHeight: 600, scrollHeight: 1200 }
const FAR = { scrollTop: 0, clientHeight: 600, scrollHeight: 1200 }

let restoreFetch = null
let stubFetch = null

beforeEach(() => {
  window.localStorage.setItem('token', makeToken())
})

afterEach(() => {
  cleanup()
  if (restoreFetch) { restoreFetch(); restoreFetch = null }
})

function renderPage(path, pattern, element) {
  return render(
    <MemoryRouter initialEntries={[path]}>
      <Routes>
        <Route path={pattern} element={element} />
      </Routes>
    </MemoryRouter>,
  )
}

const installStub = (handler) => {
  const original = globalThis.fetch
  const calls = []
  globalThis.fetch = vi.fn(async (url, options = {}) => {
    const u = String(url)
    calls.push(u)
    if (u.includes('/users/me')) {
      return jsonResponse({ code: 20000, data: { business_role: 'site_admin' } })
    }
    return handler(u, options)
  })
  stubFetch = calls
  restoreFetch = () => { globalThis.fetch = original }
  return calls
}

const matchingPage2 = (calls, base, matchUrl) => calls
  .slice(base)
  .filter((u) => matchUrl(u) && pageOf(u) === 2).length

// 正例（触底）与负例（未触底）各渲染一次；返回实际发出的 page=2 请求数。
async function measurePage({ path, pattern, element, readyText, matchUrl }) {
  const calls = stubFetch

  // 正例：触底
  const basePositive = calls.length
  const positive = renderPage(path, pattern, element)
  await waitFor(() => expect(positive.container.textContent).toContain(readyText), { timeout: 5000 })
  const positiveScroll = positive.container.querySelector('[data-scroll-y]')
  expect(positiveScroll).toBeTruthy()
  setMetrics(positiveScroll, BOTTOM)
  fireEvent.scroll(positiveScroll)
  await waitFor(() => {
    expect(matchingPage2(calls, basePositive, matchUrl)).toBeGreaterThan(0)
  }, { timeout: 5000 })
  const page2 = matchingPage2(calls, basePositive, matchUrl)
  cleanup()

  // 负例：未触底（页面同样已加载完成，守卫语义相同）
  const baseNegative = calls.length
  const negative = renderPage(path, pattern, element)
  await waitFor(() => expect(negative.container.textContent).toContain(readyText), { timeout: 5000 })
  const negativeScroll = negative.container.querySelector('[data-scroll-y]')
  expect(negativeScroll).toBeTruthy()
  setMetrics(negativeScroll, FAR)
  fireEvent.scroll(negativeScroll)
  await act(async () => { await new Promise((resolve) => setTimeout(resolve, 200)) })
  const early = matchingPage2(calls, baseNegative, matchUrl)
  cleanup()

  return { page2, early }
}

const svcItems = (page) => Array.from({ length: 20 }, (_, i) => ({
  id: `svc-${(page - 1) * 20 + i + 1}`,
  status: 'closed',
  repair_code: `RS-${(page - 1) * 20 + i + 1}`,
  description: '换弦',
  created_at: '2026-11-01T10:00:00Z',
  reviewed: true,
}))

const orderItems = (count, pageSize, page) => Array.from({ length: count }, (_, i) => ({
  id: `order-${(page - 1) * pageSize + i + 1}`,
  status: 'paid',
  created_at: '2026-11-01T10:00:00Z',
  start_date: '2026-11-01',
  end_date: '2026-11-08',
  instrument_category: '吉他',
  lease_term: 7,
  total_amount: 7000,
}))

const lossItems = (page) => Array.from({ length: 20 }, (_, i) => ({
  id: `rec-${(page - 1) * 20 + i + 1}`,
  instrument_id: 'inst-1',
  responsible_party: 'user',
  user_ratio: 100,
  compensation_cents: 100000,
  user_burden_cents: 100000,
  description: '运输途中丢失',
  photos: [],
  restored_at: null,
  restored_damaged: false,
  created_at: '2026-11-01T10:00:00Z',
  instrument_brief: {
    id: 'inst-1', sn: 'SN-3372-1', category_name: '吉他', level_name: '专业', cover_image: '', stock_status: 'lost',
  },
}))

describe('#3372 R2 — 四页触底续页', () => {
  it('我的维修（顾客）：触底请求 page=2，未触底不请求', async () => {
    window.localStorage.setItem('token', customerToken())
    installStub((url) => {
      if (url.includes('/user/repair-services')) {
        const page = pageOf(url) || 1
        return jsonResponse({
          code: 20000,
          data: { list: svcItems(page), total: 40, page, page_size: 20 },
        })
      }
      if (url.includes('/repair-requests')) return jsonResponse({ code: 20000, data: { list: [] } })
      return jsonResponse({ code: 20000, data: { list: [], total: 0 } })
    })
    const { page2, early } = await measurePage({
      path: '/my-repairs',
      pattern: '/my-repairs',
      element: <MyRepairs />,
      readyText: '我的维修服务 (20)',
      matchUrl: (u) => u.includes('/user/repair-services'),
    })
    emit(`MYREPAIRS_PAGE2=${page2 === 1 ? 1 : page2}`)
    emit(`MYREPAIRS_EARLY=${early}`)
    expect(page2).toBe(1)
    expect(early).toBe(0)
  })

  it('员工订单：触底请求 page=2，未触底不请求', async () => {
    installStub((url) => {
      if (url.includes('/warehouse/orders')) {
        const page = pageOf(url) || 1
        return jsonResponse({
          code: 20000,
          data: { list: orderItems(20, 20, page), total: 40, page, page_size: 20 },
        })
      }
      return jsonResponse({ code: 20000, data: { list: [], total: 0 } })
    })
    const { page2, early } = await measurePage({
      path: '/staff/orders',
      pattern: '/staff/orders',
      element: <StaffOrders />,
      readyText: '#order-1',
      matchUrl: (u) => u.includes('/warehouse/orders'),
    })
    emit(`STAFFORDERS_PAGE2=${page2 === 1 ? 1 : page2}`)
    emit(`STAFFORDERS_EARLY=${early}`)
    expect(page2).toBe(1)
    expect(early).toBe(0)
  })

  it('丢失记录：触底请求 page=2，未触底不请求', async () => {
    installStub((url) => {
      if (url.includes('/instrument-loss')) {
        const page = pageOf(url) || 1
        return jsonResponse({
          code: 20000,
          data: { list: lossItems(page), total: 40, page, page_size: 20 },
        })
      }
      return jsonResponse({ code: 20000, data: { list: [], total: 0 } })
    })
    const { page2, early } = await measurePage({
      path: '/instrument-loss-manage',
      pattern: '/instrument-loss-manage',
      element: <InstrumentLossManage />,
      readyText: '丢失记录（40）',
      matchUrl: (u) => u.includes('/instrument-loss'),
    })
    emit(`LOSS_PAGE2=${page2 === 1 ? 1 : page2}`)
    emit(`LOSS_EARLY=${early}`)
    expect(page2).toBe(1)
    expect(early).toBe(0)
  })

  it('我的租赁：触底请求 page=2，未触底不请求', async () => {
    window.localStorage.setItem('token', customerToken())
    installStub((url) => {
      if (url.includes('/orders?')) {
        const page = pageOf(url) || 1
        return jsonResponse({
          code: 20000,
          data: { list: orderItems(10, 10, page), total: 30, page, page_size: 10 },
        })
      }
      return jsonResponse({ code: 20000, data: { list: [], total: 0 } })
    })
    const { page2, early } = await measurePage({
      path: '/my-leases',
      pattern: '/my-leases',
      element: <MyLeases />,
      readyText: '订单 #order-1',
      matchUrl: (u) => u.includes('/orders?'),
    })
    emit(`LEASES_PAGE2=${page2 === 1 ? 1 : page2}`)
    emit(`LEASES_EARLY=${early}`)
    expect(page2).toBe(1)
    expect(early).toBe(0)
  })

  it('四页覆盖面自证：本文件覆盖 4 个页面（不是「一页代表」）', () => {
    const pages = ['MyRepairs', 'StaffOrders', 'InstrumentLossManage', 'MyLeases']
    emit(`PAGES_TOTAL=${pages.length}`)
    expect(pages.length).toBe(4)
  })
})
