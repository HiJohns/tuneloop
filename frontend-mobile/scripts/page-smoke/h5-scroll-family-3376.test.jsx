// #3376 R1–R4：h-screen 根层 + 纵向 ScrollView 缺 overflow 契约（H5 专有缺陷族）。
//
// 断言的用户契约（Accepted Plan #3376 F1/F2/F3 + Decision Lock D1/D2/D3）：
//   1. H5 的纵向滚动容器自身必须带三项显式契约：`flex: '1 1 0%'` + `minHeight: 0`
//      + `overflowY: 'auto'`（`taro-shim.js` 把 ScrollView 映射为 `div`，`scrollY` 失效）；
//   2. 页首标题条 / 主 Tab 必须在该容器**之外**（否则整页滚动会把它们卷走）；
//   3. 容器内 DOM 顺序最后一个操作控件必须可点（点击后路由探针命中）；
//   4. 两条等价容器负例（缺 overflowY / 缺 minHeight）必须被同一守卫判假，
//      证明守卫可证伪，不是恒真断言。
//
// jsdom 不做布局：本文件证明的是**可滚动所需的显式契约**、**控件归属**与**可点行为**，
// 像素观感由验收阶段人力回执承接（计划 D9）。证据 token 走 process.stdout
// （page-smoke 的 setup 已 mock console.log）。
import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest'
import { render, fireEvent, cleanup, waitFor, within, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation } from 'react-router-dom'
import MyLeases from '../../src/pages/MyLeases'
import Search from '../../src/pages/Search'
import RepairQuote from '../../src/pages/RepairQuote'
import RepairRequestDetail from '../../src/pages/RepairRequestDetail'
import { customerToken } from './mock-platform'

const emit = (token) => process.stdout.write(`${token}\n`)

const useToken = (token) => {
  window.localStorage.setItem('token', token)
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

// 与 mock-platform 的 json() 同形：apiFetch 只读取 code/data（401 才 clone）。
const ok = (data) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => ({ code: 20000, data, message: 'success' }),
  text: async () => JSON.stringify({ code: 20000, data }),
  clone() { return this },
})

// routes: [[urlSubstring, data], ...]；未命中的请求回落空列表（与既有 harness 一致）。
const stubFetch = (routes) => {
  const mock = vi.fn(async (input) => {
    const url = String(input)
    for (const [needle, data] of routes) {
      if (url.includes(needle)) return ok(data)
    }
    return ok({ list: [] })
  })
  vi.stubGlobal('fetch', mock)
  return mock
}

// 导航探针：回读 pathname+search，证明「可点」不是 no-op。
const Probe = () => {
  const location = useLocation()
  return <div data-testid="probe-route">{`${location.pathname}${location.search}`}</div>
}

// 唯一滚动契约判定（计划 D1）：三轴 AND，缺一即判假。
const isScrollableContainer = (el) => {
  if (!el) return false
  const computed = window.getComputedStyle(el)
  const basis = el.style.flexBasis
  const minHeight = parseFloat(el.style.minHeight)
  return computed.overflowY === 'auto'
    && basis === '0%'
    && !Number.isNaN(minHeight)
    && minHeight === 0
}

const scrollBox = (testId) => document.querySelector(`[data-testid="${testId}"]`)

const emitScrollContract = (prefix, el) => {
  expect(el).toBeTruthy()
  emit(`${prefix}_SCROLL_PRESENT=1`)
  expect(el.style.flexBasis).toBe('0%')
  emit(`${prefix}_SCROLL_FLEX_BASIS_0=1`)
  expect(parseFloat(el.style.minHeight)).toBe(0)
  emit(`${prefix}_SCROLL_MIN_HEIGHT_0=1`)
  expect(window.getComputedStyle(el).overflowY).toBe('auto')
  emit(`${prefix}_SCROLL_OVERFLOW_AUTO=1`)
}

const lastButton = (el) => {
  const buttons = within(el).getAllByRole('button')
  expect(buttons.length).toBeGreaterThan(0)
  return buttons[buttons.length - 1]
}

// 负例组件：与产品容器等价的两种「假修复」形态，必须被同一守卫判假。
const NoOverflowProbe = () => (
  <div data-testid="probe-no-overflow" style={{ flex: '1 1 0%', minHeight: 0 }} />
)
const NoMinHeightProbe = () => (
  <div data-testid="probe-no-min-height" style={{ flex: '1 1 0%', overflowY: 'auto' }} />
)

const renderNegatives = () => {
  render(
    <div>
      <NoOverflowProbe />
      <NoMinHeightProbe />
    </div>
  )
  return {
    noOverflow: scrollBox('probe-no-overflow'),
    noMinHeight: scrollBox('probe-no-min-height'),
  }
}

describe('h5-scroll-3376: MyLeases', () => {
  beforeEach(() => {
    useToken(customerToken())
    stubFetch([
      ['/orders?page=1&page_size=10', {
        list: [{
          id: 'ord-1',
          status: 'in_lease',
          instrument_name: '冒烟乐器',
          instrument_id: 'inst-1',
          created_at: '2026-12-01T00:00:00Z',
          deposit: 10000,
          pricing_breakdown: { total_amount: 30000 },
        }],
        total: 1,
      }],
    ])
  })
  afterEach(() => {
    cleanup()
    vi.unstubAllGlobals()
    vi.restoreAllMocks()
  })

  it('R1 滚动容器三件套 + 「归还」为容器内最后一个可点控件 + 页首/Tab 在容器外 + 两条负例', async () => {
    const { container } = render(
      <MemoryRouter initialEntries={['/my-leases']}>
        <Routes>
          <Route path="/my-leases" element={<MyLeases />} />
          <Route path="/return" element={<Probe />} />
          <Route path="/order/:id" element={<Probe />} />
        </Routes>
      </MemoryRouter>
    )

    const header = await screen.findByText('我的租赁')
    const scroll = await waitFor(() => {
      const el = scrollBox('my-leases-scroll')
      expect(el).toBeTruthy()
      return el
    })

    emitScrollContract('MYLEASES', scroll)

    // 页首与主 Tab 必须在容器之外（否则 h-screen 的固定页首意图失效）。
    expect(header.closest('[data-testid="my-leases-scroll"]')).toBeNull()
    emit('MYLEASES_HEADER_OUTSIDE=1')
    expect(screen.getByText('进行中').closest('[data-testid="my-leases-scroll"]')).toBeNull()
    emit('MYLEASES_TABS_OUTSIDE=1')

    const action = lastButton(scroll)
    expect(action.textContent.trim()).toBe('归还')
    emit('MYLEASES_LAST_ACTION_IN_SCROLL=1')

    fireEvent.click(action)
    const hit = await waitFor(() => {
      const probe = container.querySelector('[data-testid="probe-route"]')
      expect(probe).toBeTruthy()
      return probe
    })
    expect(hit.textContent).toBe('/return?order_id=ord-1&instrument=inst-1')
    emit('MYLEASES_LAST_ACTION_CLICK_OK=1')

    cleanup()
    const { noOverflow, noMinHeight } = renderNegatives()
    expect(isScrollableContainer(noOverflow)).toBe(false)
    emit('MYLEASES_NO_OVERFLOW_RED=1')
    expect(isScrollableContainer(noMinHeight)).toBe(false)
    emit('MYLEASES_NO_MIN_HEIGHT_RED=1')
  })
})

describe('h5-scroll-3376: Search', () => {
  beforeEach(() => {
    useToken(customerToken())
    window.localStorage.setItem('search_history', JSON.stringify(['吉他', '泰勒']))
    stubFetch([])
  })
  afterEach(() => {
    cleanup()
    vi.unstubAllGlobals()
    vi.restoreAllMocks()
  })

  it('R2 滚动容器三件套 + 最后一项历史搜索项可点 + 页首在容器外 + 两条负例', async () => {
    render(
      <MemoryRouter initialEntries={['/search']}>
        <Routes>
          <Route path="/search" element={<Search />} />
          <Route path="/instrument" element={<Probe />} />
        </Routes>
      </MemoryRouter>
    )

    await screen.findByText('历史搜索')
    const scroll = await waitFor(() => {
      const el = scrollBox('search-scroll')
      expect(el).toBeTruthy()
      return el
    })

    emitScrollContract('SEARCH', scroll)

    // 历史项是 Text（shim 下为 span，无 button role）→ 文本定位 + fetch 探针。
    const historyItem = within(scroll).getByText('泰勒')
    expect(scroll.contains(historyItem)).toBe(true)
    emit('SEARCH_LAST_ITEM_IN_SCROLL=1')

    fireEvent.click(historyItem)
    await waitFor(() => {
      const calls = window.fetch.mock.calls.map(([input]) => String(input))
      expect(calls.some((url) => url.includes('/public/instruments/search?q=泰勒'))).toBe(true)
    })
    emit('SEARCH_LAST_ITEM_CLICK_OK=1')

    const input = screen.getByPlaceholderText('搜索乐器 SN')
    expect(input.closest('[data-testid="search-scroll"]')).toBeNull()
    emit('SEARCH_HEADER_OUTSIDE=1')

    cleanup()
    const { noOverflow, noMinHeight } = renderNegatives()
    expect(isScrollableContainer(noOverflow)).toBe(false)
    emit('SEARCH_NO_OVERFLOW_RED=1')
    expect(isScrollableContainer(noMinHeight)).toBe(false)
    emit('SEARCH_NO_MIN_HEIGHT_RED=1')
  })
})

describe('h5-scroll-3376: RepairQuote', () => {
  beforeEach(() => {
    useToken(customerToken())
    stubFetch([
      ['/repair-requests/rq-1/quotes', {
        list: [{
          id: 'q-1',
          status: 'accepted',
          material_fee: 1000,
          service_fee: 2000,
          logistics_fee: 0,
          total_amount: 3000,
        }],
        accepted_quote: null,
      }],
      ['/repair-requests/rq-1', { id: 'rq-1', status: 'pending_payment', merchant_type: 'direct' }],
    ])
  })
  afterEach(() => {
    cleanup()
    vi.unstubAllGlobals()
    vi.restoreAllMocks()
  })

  it('R3 滚动容器三件套 + 「确认支付」为容器内最后一个可点控件 + 页首在容器外 + 两条负例', async () => {
    const { container } = render(
      <MemoryRouter initialEntries={['/repair-quote?request_id=rq-1']}>
        <Routes>
          <Route path="/repair-quote" element={<RepairQuote />} />
          <Route path="/payment" element={<Probe />} />
        </Routes>
      </MemoryRouter>
    )

    await screen.findByText('费用明细')
    const scroll = await waitFor(() => {
      const el = scrollBox('repair-quote-scroll')
      expect(el).toBeTruthy()
      return el
    })

    emitScrollContract('RQUOTE', scroll)

    // 页首（H5 手写标题条）必须在容器之外；导航前断言，避免 click 后页面卸载。
    expect(screen.getByText('维修报价').closest('[data-testid="repair-quote-scroll"]')).toBeNull()
    emit('RQUOTE_HEADER_OUTSIDE=1')

    const action = lastButton(scroll)
    expect(action.textContent.trim()).toBe('确认支付')
    emit('RQUOTE_LAST_ACTION_IN_SCROLL=1')

    fireEvent.click(action)
    const hit = await waitFor(() => {
      const probe = container.querySelector('[data-testid="probe-route"]')
      expect(probe).toBeTruthy()
      return probe
    })
    expect(hit.textContent).toBe('/payment?type=repair&id=rq-1')
    emit('RQUOTE_LAST_ACTION_CLICK_OK=1')

    cleanup()
    const { noOverflow, noMinHeight } = renderNegatives()
    expect(isScrollableContainer(noOverflow)).toBe(false)
    emit('RQUOTE_NO_OVERFLOW_RED=1')
    expect(isScrollableContainer(noMinHeight)).toBe(false)
    emit('RQUOTE_NO_MIN_HEIGHT_RED=1')
  })
})

describe('h5-scroll-3376: RepairRequestDetail', () => {
  beforeEach(() => {
    useToken(customerToken())
    stubFetch([
      ['/repair-requests/rq-1/records', { records: [] }],
      ['/repair-requests/rq-1/quotes', { list: [], accepted_quote: null }],
      ['/site-members/me', { roles: [], sites: [] }],
      ['/repair-requests/rq-1', {
        id: 'rq-1',
        status: 'pending_payment',
        instrument_sn: 'SN-1',
        merchant_type: 'direct',
      }],
    ])
  })
  afterEach(() => {
    cleanup()
    vi.unstubAllGlobals()
    vi.restoreAllMocks()
  })

  it('R4 滚动容器三件套 + 「去支付」为容器内最后一个可点控件 + 页首在容器外 + 两条负例', async () => {
    const { container } = render(
      <MemoryRouter initialEntries={['/repair-request?request_id=rq-1']}>
        <Routes>
          <Route path="/repair-request" element={<RepairRequestDetail />} />
          <Route path="/repair-quote" element={<Probe />} />
        </Routes>
      </MemoryRouter>
    )

    await screen.findByText('维修工单信息')
    const scroll = await waitFor(() => {
      const el = scrollBox('repair-request-scroll')
      expect(el).toBeTruthy()
      return el
    })

    emitScrollContract('RREQ', scroll)

    // 页首（H5 手写标题条）必须在容器之外；导航前断言，避免 click 后页面卸载。
    expect(screen.getByText('维修工单详情').closest('[data-testid="repair-request-scroll"]')).toBeNull()
    emit('RREQ_HEADER_OUTSIDE=1')

    const action = lastButton(scroll)
    expect(action.textContent.trim()).toBe('去支付')
    emit('RREQ_LAST_ACTION_IN_SCROLL=1')

    fireEvent.click(action)
    const hit = await waitFor(() => {
      const probe = container.querySelector('[data-testid="probe-route"]')
      expect(probe).toBeTruthy()
      return probe
    })
    expect(hit.textContent).toBe('/repair-quote?request_id=rq-1')
    emit('RREQ_LAST_ACTION_CLICK_OK=1')

    cleanup()
    const { noOverflow, noMinHeight } = renderNegatives()
    expect(isScrollableContainer(noOverflow)).toBe(false)
    emit('RREQ_NO_OVERFLOW_RED=1')
    expect(isScrollableContainer(noMinHeight)).toBe(false)
    emit('RREQ_NO_MIN_HEIGHT_RED=1')
  })
})
