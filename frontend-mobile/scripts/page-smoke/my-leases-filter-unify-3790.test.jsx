// #3790 R2: H5/weapp MyLeases unified filter bar (main tabs + horizontal chips),
// real render() + fireEvent + screen + waitFor. Both platforms render the same
// options in the same order; weapp Picker removed; ?status= entries preserved.
import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest'
import { render, fireEvent, screen, waitFor, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import MyLeases from '../../src/pages/MyLeases'
import WeappMyLeases from '../../src/pages-weapp/MyLeases'
import { customerToken } from './mock-platform'

const emit = (token) => process.stdout.write(`${token}\n`)
const bit = (v) => (v ? 1 : 0)

const okResp = (data) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => ({ code: 20000, data, message: 'success' }),
  text: async () => JSON.stringify({ code: 20000, data }),
  clone() { return this },
})

const FIXTURES = [
  { id: 'ord-r', status: 'reserved' },
  { id: 'ord-p', status: 'paid' },
  { id: 'ord-l', status: 'in_lease' },
  { id: 'ord-c', status: 'completed' },
  { id: 'ord-ret', status: 'returned' },
  { id: 'ord-can', status: 'cancelled' },
  { id: 'ord-t', status: 'transferred' },
].map((o) => ({
  ...o,
  instrument_name: '冒烟乐器',
  instrument_id: `inst-${o.id}`,
  created_at: '2026-12-01T00:00:00Z',
  deposit: 10000,
  pricing_breakdown: { total_amount: 30000 },
}))

const installOrderFetch = () => {
  const calls = []
  const mock = vi.fn(async (input) => {
    const url = String(input)
    calls.push(url)
    if (url.includes('/orders')) {
      const u = new URL(url, 'http://localhost')
      const status = u.searchParams.get('status') || ''
      const list = status ? FIXTURES.filter((o) => o.status === status) : FIXTURES
      return okResp({ list, total: list.length })
    }
    return okResp({ list: [], total: 0 })
  })
  vi.stubGlobal('fetch', mock)
  return { calls, mock }
}

const mainTexts = (container) => Array.from(
  container.querySelectorAll('[data-testid^="leases-main-tab-"]'),
).map((el) => el.textContent.trim())

const chipTexts = (container) => Array.from(
  container.querySelectorAll('[data-testid^="leases-subfilter-"][data-active]'),
).map((el) => el.textContent.trim())

const ACTIVE_CHIPS = ['全部', '未支付', '待发货', '已发货', '租赁中', '已超期', '归还中']
const COMPLETED_CHIPS = ['全部', '已完成', '已取消', '已归还', '已过户']
const MAIN_TABS = ['进行中', '已完成']

const renderH5 = (path) => render(
  <MemoryRouter initialEntries={[path]}>
    <Routes>
      <Route path="/my-leases" element={<MyLeases />} />
    </Routes>
  </MemoryRouter>,
)

const waitBar = async (view) => {
  await waitFor(() => {
    expect(view.container.querySelector('[data-testid="leases-filter-bar"]')).toBeTruthy()
  }, { timeout: 5000 })
}

const lastRequestStatus = (calls) => {
  const last = calls[calls.length - 1]
  if (!last) return null
  return new URL(last, 'http://localhost').searchParams.get('status')
}

beforeEach(() => {
  window.localStorage.setItem('token', customerToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
  window.history.replaceState({}, '', '/')
})

afterEach(() => {
  cleanup()
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
})

describe('#3790 R2 unified lease filters (H5 + weapp)', () => {
  it('H5 render: layout/options/scroll contract + interactions + ?status= entries', async () => {
    let calls
    ;({ calls } = installOrderFetch())
    const h5 = renderH5('/my-leases')
    await waitBar(h5)
    await waitFor(() => expect(h5.container.textContent).toContain('订单 #ord-r'), { timeout: 5000 })

    const h5Main = mainTexts(h5.container)
    const h5Active = chipTexts(h5.container)
    expect(h5Main).toEqual(MAIN_TABS)
    expect(h5Active).toEqual(ACTIVE_CHIPS)
    expect(screen.getByTestId('leases-main-tab-active').getAttribute('data-active')).toBe('1')

    const bar = screen.getByTestId('leases-filter-bar')
    const scroll = screen.getByTestId('my-leases-scroll')
    const barOutsideScroll = !scroll.contains(bar)
      && (bar.compareDocumentPosition(scroll) & Node.DOCUMENT_POSITION_FOLLOWING) !== 0
    const subScroll = screen.getByTestId('leases-subfilter-scroll')
    const scrollXContract = subScroll.getAttribute('data-scroll-x') === '1'
      && subScroll.style.overflowX === 'auto'
    expect(barOutsideScroll).toBe(true)
    expect(scrollXContract).toBe(true)
    emit(`H5_FILTER_LAYOUT_OK=${bit(barOutsideScroll && scrollXContract)}`)

    // Interaction: pick active sub filter -> status request + active highlight + filtered list.
    fireEvent.click(screen.getByTestId('leases-subfilter-in_lease'))
    await waitFor(() => expect(calls.some((u) => u.includes('status=in_lease'))).toBe(true), { timeout: 5000 })
    await waitFor(() => {
      expect(screen.getByTestId('leases-subfilter-in_lease').getAttribute('data-active')).toBe('1')
    })
    await waitFor(() => expect(h5.container.textContent).toContain('订单 #ord-l'))
    expect(h5.container.textContent).not.toContain('订单 #ord-r')

    // Switch main tab -> reset sub filter to 全部, drop old status param, show completed group.
    fireEvent.click(screen.getByTestId('leases-main-tab-completed'))
    await waitFor(() => expect(chipTexts(h5.container)).toEqual(COMPLETED_CHIPS), { timeout: 5000 })
    expect(screen.getByTestId('leases-subfilter-all').getAttribute('data-active')).toBe('1')
    await waitFor(() => expect(lastRequestStatus(calls)).toBeNull())
    await waitFor(() => expect(h5.container.textContent).toContain('订单 #ord-ret'))
    expect(h5.container.textContent).not.toContain('订单 #ord-l')
    const h5Completed = chipTexts(h5.container)

    // Pick completed sub filter -> status request + active highlight.
    fireEvent.click(screen.getByTestId('leases-subfilter-returned'))
    await waitFor(() => expect(calls.some((u) => u.includes('status=returned'))).toBe(true), { timeout: 5000 })
    await waitFor(() => {
      expect(screen.getByTestId('leases-subfilter-returned').getAttribute('data-active')).toBe('1')
    })
    await waitFor(() => expect(h5.container.textContent).toContain('订单 #ord-ret'))
    expect(screen.getByTestId('leases-main-tab-completed').getAttribute('data-active')).toBe('1')
    emit('H5_FILTER_INTERACTION_OK=1')
    cleanup()

    // ?status= entry points (reserved/in_lease/completed/transferred).
    const entries = [
      { path: '/my-leases?status=reserved', main: 'active', chip: 'reserved', status: 'reserved' },
      { path: '/my-leases?status=in_lease', main: 'active', chip: 'in_lease', status: 'in_lease' },
      { path: '/my-leases?status=completed', main: 'completed', chip: 'completed', status: 'completed' },
      { path: '/my-leases?status=transferred', main: 'completed', chip: 'transferred', status: 'transferred' },
    ]
    for (const entry of entries) {
      const { calls: entryCalls } = installOrderFetch()
      const view = renderH5(entry.path)
      await waitBar(view)
      await waitFor(() => expect(entryCalls.some((u) => u.includes(`status=${entry.status}`))).toBe(true), { timeout: 5000 })
      expect(screen.getByTestId(`leases-main-tab-${entry.main}`).getAttribute('data-active')).toBe('1')
      expect(screen.getByTestId(`leases-subfilter-${entry.chip}`).getAttribute('data-active')).toBe('1')
      cleanup()
    }
    emit('H5_ENTRY_STATUS_OK=1')

    // ---------- weapp ----------
    const weappFetch = installOrderFetch()
    window.history.replaceState({}, '', '/pages-weapp/my-leases/index')
    const weapp = render(<WeappMyLeases />)
    await waitBar(weapp)
    await waitFor(() => expect(weapp.container.textContent).toContain('订单 #ord-r'), { timeout: 5000 })

    const weappMain = mainTexts(weapp.container)
    const weappActive = chipTexts(weapp.container)
    expect(weappMain).toEqual(MAIN_TABS)
    expect(weappActive).toEqual(ACTIVE_CHIPS)
    expect(screen.getByTestId('leases-main-tab-active').getAttribute('data-active')).toBe('1')

    // Layout: same bar before scroll; old Picker/<select>/全部订单 gone.
    const noPicker = weapp.container.querySelector('select') === null
    const noLegacyLabel = !weapp.container.textContent.includes('全部订单')
    expect(noPicker).toBe(true)
    expect(noLegacyLabel).toBe(true)
    emit(`WEAPP_PICKER_REMOVED=${bit(noPicker && noLegacyLabel)}`)
    emit('WEAPP_FILTER_LAYOUT_OK=1')

    // weapp interaction mirrors H5.
    fireEvent.click(screen.getByTestId('leases-subfilter-in_lease'))
    await waitFor(() => expect(weappFetch.calls.some((u) => u.includes('status=in_lease'))).toBe(true), { timeout: 5000 })
    await waitFor(() => {
      expect(screen.getByTestId('leases-subfilter-in_lease').getAttribute('data-active')).toBe('1')
    })
    await waitFor(() => expect(weapp.container.textContent).toContain('订单 #ord-l'))
    expect(weapp.container.textContent).not.toContain('订单 #ord-r')

    fireEvent.click(screen.getByTestId('leases-main-tab-completed'))
    await waitFor(() => expect(chipTexts(weapp.container)).toEqual(COMPLETED_CHIPS), { timeout: 5000 })
    expect(screen.getByTestId('leases-subfilter-all').getAttribute('data-active')).toBe('1')
    await waitFor(() => expect(lastRequestStatus(weappFetch.calls)).toBeNull())
    await waitFor(() => expect(weapp.container.textContent).toContain('订单 #ord-ret'))
    expect(weapp.container.textContent).not.toContain('订单 #ord-l')
    const weappCompleted = chipTexts(weapp.container)

    fireEvent.click(screen.getByTestId('leases-subfilter-returned'))
    await waitFor(() => expect(weappFetch.calls.some((u) => u.includes('status=returned'))).toBe(true), { timeout: 5000 })
    await waitFor(() => {
      expect(screen.getByTestId('leases-subfilter-returned').getAttribute('data-active')).toBe('1')
    })
    await waitFor(() => expect(weapp.container.textContent).toContain('订单 #ord-ret'))
    expect(screen.getByTestId('leases-main-tab-completed').getAttribute('data-active')).toBe('1')
    emit('WEAPP_FILTER_INTERACTION_OK=1')
    cleanup()

    // Cross-platform option parity (main tabs + both tab chip sequences).
    expect(weappMain).toEqual(h5Main)
    expect(weappActive).toEqual(h5Active)
    expect(weappCompleted).toEqual(h5Completed)
    emit('FILTER_OPTIONS_PARITY_OK=1')

    // weapp ?status= entry points.
    const weappEntries = [
      { path: '/pages-weapp/my-leases/index?status=in_lease', main: 'active', chip: 'in_lease', status: 'in_lease' },
      { path: '/pages-weapp/my-leases/index?status=completed', main: 'completed', chip: 'completed', status: 'completed' },
      { path: '/pages-weapp/my-leases/index?status=transferred', main: 'completed', chip: 'transferred', status: 'transferred' },
    ]
    for (const entry of weappEntries) {
      const { calls: entryCalls } = installOrderFetch()
      window.history.replaceState({}, '', entry.path)
      const view = render(<WeappMyLeases />)
      await waitBar(view)
      await waitFor(() => expect(entryCalls.some((u) => u.includes(`status=${entry.status}`))).toBe(true), { timeout: 5000 })
      expect(screen.getByTestId(`leases-main-tab-${entry.main}`).getAttribute('data-active')).toBe('1')
      expect(screen.getByTestId(`leases-subfilter-${entry.chip}`).getAttribute('data-active')).toBe('1')
      cleanup()
    }
    emit('WEAPP_ENTRY_STATUS_OK=1')
  })
})
