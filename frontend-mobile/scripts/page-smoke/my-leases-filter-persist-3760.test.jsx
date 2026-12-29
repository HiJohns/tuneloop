// #3760 R1/R2: MyLeases filter persistence across order-detail return.
// H5: URL query (`tab`/`status`) keeps the selection; weapp: validated
// localStorage pair `my_leases_filter`; explicit `?status=` entries win.
// Real render( + fireEvent + screen + waitFor; tokens emitted to stdout and
// $VERIFY_TOKEN_FILE (single source of truth: docs/evidence/3760/plan.md).
import { appendFileSync } from 'node:fs'
import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest'
import { render, fireEvent, screen, waitFor, act, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation, useNavigate } from 'react-router-dom'
import MyLeases from '../../src/pages/MyLeases'
import WeappMyLeases from '../../src/pages-weapp/MyLeases'
import Taro from '@tarojs/taro'
import { customerToken } from './mock-platform'

const emit = (line) => {
  process.stdout.write(`${line}\n`)
  const target = typeof process !== 'undefined' && process.env ? process.env.VERIFY_TOKEN_FILE : ''
  if (target) {
    try { appendFileSync(target, `${line}\n`) } catch { /* evidence mirror is best-effort */ }
  }
}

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
  { id: 'ord-h5-act', status: 'in_lease' },
  { id: 'ord-h5-cmp', status: 'completed' },
  { id: 'ord-h5-cnl', status: 'cancelled' },
  { id: 'ord-h5-rsv', status: 'reserved' },
].map((order) => ({
  ...order,
  instrument_name: '冒烟乐器',
  instrument_id: `inst-${order.id}`,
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
      const parsed = new URL(url, 'http://localhost')
      const status = parsed.searchParams.get('status') || ''
      const list = status ? FIXTURES.filter((o) => o.status === status) : FIXTURES
      return okResp({ list, total: list.length })
    }
    return okResp({ list: [], total: 0 })
  })
  vi.stubGlobal('fetch', mock)
  return { calls, mock }
}

const LocationProbe = () => {
  const location = useLocation()
  return <div data-testid="location-probe">{`${location.pathname}${location.search}`}</div>
}

const DetailStub = () => {
  const navigate = useNavigate()
  return (
    <div>
      <div data-testid="detail-stub">订单详情</div>
      <button type="button" onClick={() => navigate(-1)}>返回</button>
    </div>
  )
}

const renderH5 = (path) => render(
  <MemoryRouter initialEntries={[path]}>
    <Routes>
      <Route path="/my-leases" element={<><MyLeases /><LocationProbe /></>} />
      <Route path="/order/:id" element={<><DetailStub /><LocationProbe /></>} />
    </Routes>
  </MemoryRouter>,
)

const probeText = () => screen.getByTestId('location-probe').textContent || ''
const activeOf = (testId) => screen.getByTestId(testId).getAttribute('data-active')
const requestHas = (calls, needle, fromIndex = 0) =>
  calls.slice(fromIndex).some((u) => u.includes(needle))

const waitForFilters = async (view) => {
  await waitFor(() => {
    expect(view.container.querySelector('[data-testid="leases-filter-bar"]')).toBeTruthy()
  }, { timeout: 5000 })
}

beforeEach(() => {
  window.localStorage.clear()
  window.localStorage.setItem('token', customerToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
  window.history.replaceState({}, '', '/')
})

afterEach(() => {
  cleanup()
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
})

describe('#3760 H5 MyLeases filter persistence', () => {
  it('completed tab + subfilter -> order detail -> back keeps filter', async () => {
    const { calls } = installOrderFetch()
    const view = renderH5('/my-leases')
    await waitForFilters(view)
    await waitFor(() => expect(screen.getByTestId('lease-order-ord-h5-act')).toBeTruthy(), { timeout: 5000 })
    expect(activeOf('leases-main-tab-active')).toBe('1')
    expect(screen.queryByTestId('lease-order-ord-h5-cmp')).toBeNull()

    fireEvent.click(screen.getByTestId('leases-main-tab-completed'))
    await waitFor(() => expect(activeOf('leases-main-tab-completed')).toBe('1'), { timeout: 5000 })
    await waitFor(() => expect(probeText()).toContain('tab=completed'), { timeout: 5000 })
    await waitFor(() => expect(screen.getByTestId('lease-order-ord-h5-cmp')).toBeTruthy(), { timeout: 5000 })
    expect(screen.queryByTestId('lease-order-ord-h5-act')).toBeNull()

    fireEvent.click(screen.getByTestId('leases-subfilter-completed'))
    await waitFor(() => expect(requestHas(calls, 'status=completed')).toBe(true), { timeout: 5000 })
    await waitFor(() => expect(activeOf('leases-subfilter-completed')).toBe('1'), { timeout: 5000 })
    expect(probeText()).toContain('tab=completed')
    expect(probeText()).toContain('status=completed')
    await waitFor(() => expect(screen.getByTestId('lease-order-ord-h5-cmp')).toBeTruthy(), { timeout: 5000 })
    expect(screen.queryByTestId('lease-order-ord-h5-act')).toBeNull()

    fireEvent.click(screen.getByTestId('lease-order-ord-h5-cmp'))
    await waitFor(() => expect(screen.getByTestId('detail-stub')).toBeTruthy(), { timeout: 5000 })
    expect(probeText()).toBe('/order/ord-h5-cmp')

    const beforeReturn = calls.length
    fireEvent.click(screen.getByText('返回'))
    await waitFor(() => expect(probeText()).toContain('/my-leases'), { timeout: 5000 })
    await waitForFilters(view)
    await waitFor(() => expect(activeOf('leases-main-tab-completed')).toBe('1'), { timeout: 5000 })
    await waitFor(() => expect(activeOf('leases-subfilter-completed')).toBe('1'), { timeout: 5000 })
    await waitFor(() => expect(requestHas(calls, 'status=completed', beforeReturn)).toBe(true), { timeout: 5000 })
    await waitFor(() => expect(screen.getByTestId('lease-order-ord-h5-cmp')).toBeTruthy(), { timeout: 5000 })

    const returnedSearch = probeText()
    const returnTabPersisted = returnedSearch.includes('tab=completed')
      && activeOf('leases-main-tab-completed') === '1'
    const returnSubfilterPersisted = returnedSearch.includes('status=completed')
      && activeOf('leases-subfilter-completed') === '1'
      && requestHas(calls, 'status=completed', beforeReturn)
    const returnNotActive = Boolean(screen.getByTestId('lease-order-ord-h5-cmp'))
      && screen.queryByTestId('lease-order-ord-h5-act') === null
    emit(`H5_RETURN_TAB_PERSISTED=${bit(returnTabPersisted)}`)
    emit(`H5_RETURN_SUBFILTER_PERSISTED=${bit(returnSubfilterPersisted)}`)
    expect(returnTabPersisted).toBe(true)
    expect(returnSubfilterPersisted).toBe(true)
    expect(returnNotActive).toBe(true)
    emit(`H5_RETURN_NOT_ACTIVE=${bit(returnNotActive)}`)
  })

  it('stale ?status=in_lease is cleared when switching tab and stays cleared after return', async () => {
    const { calls } = installOrderFetch()
    const view = renderH5('/my-leases?status=in_lease')
    await waitForFilters(view)
    await waitFor(() => expect(requestHas(calls, 'status=in_lease')).toBe(true), { timeout: 5000 })
    await waitFor(() => expect(activeOf('leases-main-tab-active')).toBe('1'), { timeout: 5000 })
    await waitFor(() => expect(activeOf('leases-subfilter-in_lease')).toBe('1'), { timeout: 5000 })
    const entryInLease = probeText().includes('status=in_lease')
      && requestHas(calls, 'status=in_lease')
      && activeOf('leases-main-tab-active') === '1'
      && activeOf('leases-subfilter-in_lease') === '1'
    expect(entryInLease).toBe(true)
    emit(`H5_ENTRY_IN_LEASE=${bit(entryInLease)}`)

    fireEvent.click(screen.getByTestId('leases-main-tab-completed'))
    await waitFor(() => expect(activeOf('leases-main-tab-completed')).toBe('1'), { timeout: 5000 })
    await waitFor(() => expect(probeText()).toContain('tab=completed'), { timeout: 5000 })
    await waitFor(() => expect(probeText()).not.toContain('in_lease'), { timeout: 5000 })
    const searchAfterTab = probeText()

    await waitFor(() => expect(screen.getByTestId('lease-order-ord-h5-cmp')).toBeTruthy(), { timeout: 5000 })
    fireEvent.click(screen.getByTestId('lease-order-ord-h5-cmp'))
    await waitFor(() => expect(screen.getByTestId('detail-stub')).toBeTruthy(), { timeout: 5000 })
    fireEvent.click(screen.getByText('返回'))
    await waitFor(() => expect(probeText()).toContain('/my-leases'), { timeout: 5000 })
    await waitForFilters(view)
    await waitFor(() => expect(activeOf('leases-main-tab-completed')).toBe('1'), { timeout: 5000 })
    await waitFor(() => expect(screen.getByTestId('lease-order-ord-h5-cmp')).toBeTruthy(), { timeout: 5000 })

    const returnedSearch = probeText()
    const staleCleared = searchAfterTab.includes('tab=completed')
      && !searchAfterTab.includes('in_lease')
      && !returnedSearch.includes('in_lease')
      && activeOf('leases-main-tab-completed') === '1'
      && screen.queryByTestId('lease-order-ord-h5-act') === null
    emit(`H5_STALE_STATUS_CLEARED=${bit(staleCleared)}`)
    expect(staleCleared).toBe(true)
  })

  it('?status=completed entry initializes completed tab and subfilter', async () => {
    const { calls } = installOrderFetch()
    const view = renderH5('/my-leases?status=completed')
    await waitForFilters(view)
    await waitFor(() => expect(requestHas(calls, 'status=completed')).toBe(true), { timeout: 5000 })
    await waitFor(() => expect(activeOf('leases-main-tab-completed')).toBe('1'), { timeout: 5000 })
    await waitFor(() => expect(activeOf('leases-subfilter-completed')).toBe('1'), { timeout: 5000 })
    await waitFor(() => expect(screen.getByTestId('lease-order-ord-h5-cmp')).toBeTruthy(), { timeout: 5000 })
    const entryCompleted = activeOf('leases-main-tab-completed') === '1'
      && activeOf('leases-subfilter-completed') === '1'
      && requestHas(calls, 'status=completed')
    emit(`H5_ENTRY_COMPLETED=${bit(entryCompleted)}`)
    expect(entryCompleted).toBe(true)
  })
})

describe('#3760 WEAPP MyLeases filter persistence', () => {
  beforeEach(() => {
    window.localStorage.removeItem('my_leases_filter')
  })

  it('fresh default, interaction, detail navigation and stack return keep filter', async () => {
    const { calls } = installOrderFetch()
    window.history.replaceState({}, '', '/pages-weapp/my-leases/index')
    const view = render(<WeappMyLeases />)
    await waitForFilters(view)
    await waitFor(() => expect(screen.getByTestId('lease-order-ord-h5-act')).toBeTruthy(), { timeout: 5000 })
    const freshDefault = activeOf('leases-main-tab-active') === '1'
      && activeOf('leases-subfilter-all') === '1'
      && !calls.some((u) => u.includes('status='))
    emit(`WEAPP_FRESH_DEFAULT_ALL=${bit(freshDefault)}`)
    expect(freshDefault).toBe(true)

    fireEvent.click(screen.getByTestId('leases-main-tab-completed'))
    await waitFor(() => expect(activeOf('leases-main-tab-completed')).toBe('1'), { timeout: 5000 })
    fireEvent.click(screen.getByTestId('leases-subfilter-completed'))
    await waitFor(() => expect(requestHas(calls, 'status=completed')).toBe(true), { timeout: 5000 })
    await waitFor(() => expect(activeOf('leases-subfilter-completed')).toBe('1'), { timeout: 5000 })
    await waitFor(() => expect(screen.getByTestId('lease-order-ord-h5-cmp')).toBeTruthy(), { timeout: 5000 })
    expect(screen.queryByTestId('lease-order-ord-h5-act')).toBeNull()

    const navSpy = vi.spyOn(Taro, 'navigateTo')
    fireEvent.click(screen.getByTestId('lease-order-ord-h5-cmp'))
    expect(navSpy).toHaveBeenCalledWith({ url: '/pages-weapp/order-detail/index?id=ord-h5-cmp' })

    const beforeShow = calls.length
    act(() => Taro.__fireDidShow())
    await waitFor(() => expect(requestHas(calls, 'status=completed', beforeShow)).toBe(true), { timeout: 5000 })
    await waitFor(() => expect(activeOf('leases-main-tab-completed')).toBe('1'), { timeout: 5000 })
    await waitFor(() => expect(activeOf('leases-subfilter-completed')).toBe('1'), { timeout: 5000 })
    await waitFor(() => expect(screen.getByTestId('lease-order-ord-h5-cmp')).toBeTruthy(), { timeout: 5000 })
    const stackReturn = activeOf('leases-main-tab-completed') === '1'
      && activeOf('leases-subfilter-completed') === '1'
      && requestHas(calls, 'status=completed', beforeShow)
      && screen.queryByTestId('lease-order-ord-h5-act') === null
    emit(`WEAPP_STACK_RETURN_KEEPS_FILTER=${bit(stackReturn)}`)
    expect(stackReturn).toBe(true)
  })

  it('remount restores stored completed pair', async () => {
    const { calls } = installOrderFetch()
    window.history.replaceState({}, '', '/pages-weapp/my-leases/index')
    const view = render(<WeappMyLeases />)
    await waitForFilters(view)
    await waitFor(() => expect(screen.getByTestId('lease-order-ord-h5-act')).toBeTruthy(), { timeout: 5000 })

    fireEvent.click(screen.getByTestId('leases-main-tab-completed'))
    await waitFor(() => expect(activeOf('leases-main-tab-completed')).toBe('1'), { timeout: 5000 })
    fireEvent.click(screen.getByTestId('leases-subfilter-completed'))
    await waitFor(() => expect(requestHas(calls, 'status=completed')).toBe(true), { timeout: 5000 })
    await waitFor(() => expect(activeOf('leases-subfilter-completed')).toBe('1'), { timeout: 5000 })
    await waitFor(() => {
      const stored = window.localStorage.getItem('my_leases_filter') || ''
      expect(stored).toContain('"mainTab":"completed"')
      expect(stored).toContain('"subFilter":"completed"')
    }, { timeout: 5000 })

    cleanup()
    const remountFetch = installOrderFetch()
    const remount = render(<WeappMyLeases />)
    await waitForFilters(remount)
    await waitFor(() => expect(remountFetch.calls.some((u) => u.includes('status=completed'))).toBe(true), { timeout: 5000 })
    await waitFor(() => expect(activeOf('leases-main-tab-completed')).toBe('1'), { timeout: 5000 })
    await waitFor(() => expect(activeOf('leases-subfilter-completed')).toBe('1'), { timeout: 5000 })
    await waitFor(() => expect(screen.getByTestId('lease-order-ord-h5-cmp')).toBeTruthy(), { timeout: 5000 })
    const remountRestores = activeOf('leases-main-tab-completed') === '1'
      && activeOf('leases-subfilter-completed') === '1'
      && remountFetch.calls.some((u) => u.includes('status=completed'))
      && screen.queryByTestId('lease-order-ord-h5-act') === null
    emit(`WEAPP_REMOUNT_RESTORES_FILTER=${bit(remountRestores)}`)
    expect(remountRestores).toBe(true)
  })

  it('explicit ?status= overrides stored filter', async () => {
    window.localStorage.setItem(
      'my_leases_filter',
      JSON.stringify({ mainTab: 'completed', subFilter: 'completed' }),
    )
    window.history.replaceState({}, '', '/pages-weapp/my-leases/index?status=in_lease')
    const { calls } = installOrderFetch()
    const view = render(<WeappMyLeases />)
    await waitForFilters(view)
    await waitFor(() => expect(requestHas(calls, 'status=in_lease')).toBe(true), { timeout: 5000 })
    await waitFor(() => expect(activeOf('leases-main-tab-active')).toBe('1'), { timeout: 5000 })
    await waitFor(() => expect(activeOf('leases-subfilter-in_lease')).toBe('1'), { timeout: 5000 })
    await waitFor(() => expect(screen.getByTestId('lease-order-ord-h5-act')).toBeTruthy(), { timeout: 5000 })
    const paramOverrides = activeOf('leases-main-tab-active') === '1'
      && activeOf('leases-subfilter-in_lease') === '1'
      && requestHas(calls, 'status=in_lease')
      && Boolean(screen.getByTestId('lease-order-ord-h5-act'))
    const staleNotUsed = !calls.some((u) => u.includes('status=completed'))
      && screen.queryByTestId('lease-order-ord-h5-cmp') === null
    emit(`WEAPP_PARAM_OVERRIDES_STORED=${bit(paramOverrides)}`)
    emit(`WEAPP_STALE_FILTER_NOT_USED=${bit(staleNotUsed)}`)
    expect(paramOverrides).toBe(true)
    expect(staleNotUsed).toBe(true)
  })

  it('invalid stored value falls back to active/all without dirty status request', async () => {
    window.localStorage.setItem('my_leases_filter', 'bogus_status')
    window.history.replaceState({}, '', '/pages-weapp/my-leases/index')
    const { calls } = installOrderFetch()
    const view = render(<WeappMyLeases />)
    await waitForFilters(view)
    await waitFor(() => expect(screen.getByTestId('lease-order-ord-h5-act')).toBeTruthy(), { timeout: 5000 })
    await waitFor(() => expect(activeOf('leases-main-tab-active')).toBe('1'), { timeout: 5000 })
    await waitFor(() => expect(activeOf('leases-subfilter-all')).toBe('1'), { timeout: 5000 })
    const fallback = activeOf('leases-main-tab-active') === '1'
      && activeOf('leases-subfilter-all') === '1'
      && !calls.some((u) => u.includes('status='))
      && !calls.some((u) => u.includes('bogus_status'))
    emit(`WEAPP_INVALID_STORAGE_FALLBACK=${bit(fallback)}`)
    expect(fallback).toBe(true)
  })
})
