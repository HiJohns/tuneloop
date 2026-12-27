// #3756 R2: mobile H5 + weapp order detail error states and historical
// fee_detail without split accounts. Real vitest jsdom render() with
// screen/fireEvent/waitFor assertions.
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, fireEvent, waitFor, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { fixtures } from './fixtures'
import { customerToken } from './mock-platform'
import { dialog } from '../../src/platform'

const emit = (token) => process.stdout.write(`${token}\n`)
const bit = (v) => (v ? '1' : '0')
const ORDER_ID = 'order-3756'

const bodyText = () => document.body.textContent || ''

const jsonResponse = (status, body) => ({
  ok: status >= 200 && status < 300,
  status,
  headers: { get: () => 'application/json' },
  json: async () => body,
  text: async () => JSON.stringify(body),
  clone() { return this },
})

const legacyOrder = () => ({
  ...fixtures.order,
  id: ORDER_ID,
  order_no: 'YL20261215-001',
  status: 'completed',
  start_date: '2026-12-01',
  end_date: '2026-12-10',
  delivered_at: '2026-12-15T10:00:00Z',
  returned_at: '2026-12-15T12:00:00Z',
  lease_term: 10,
  deposit: 200,
  settlement: {
    id: 's-3756',
    actual_rent_days: 1,
    actual_rent_amount: 100,
    refund_method: 'wechat_pay',
    refund_status: 'completed',
    payable_shortfall: 0,
    cash_refundable: 0,
  },
  fee_detail: {
    paid_block: {
      contract_rent: { amount: 1000, date: '2026-12-01', tiers: [{ tier: 1, rate: 100, days: 10, subtotal: 1000 }] },
      deposit: { amount: 200 },
      renewals: [],
      subtotal: 1200,
    },
    payable_block: {
      actual_rent: { amount: 100, days: 1, tiers: [{ tier: 1, rate: 100, days: 1, subtotal: 100 }] },
      discount_amount: 0,
      overdue_fee: { amount: 0, days: 0 },
      shipping_fee: { amount: 0 },
      damage_fee: { amount: 0 },
      subtotal: 100,
    },
    net_block: { direction: 'refund', amount: 200, items: [] },
  },
  payment_records: [],
  refund_records: [],
})

const setIdentity = () => {
  window.localStorage.setItem('token', customerToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const scenarioBody = (scenario) => {
  if (scenario === '500') {
    return { status: 500, body: { code: 50000, message: '结算计算失败，请稍后重试' } }
  }
  if (scenario === '404') {
    return { status: 404, body: { code: 40400, message: '订单不存在' } }
  }
  return { status: 200, body: { code: 20000, data: legacyOrder(), message: 'success' } }
}

const stubH5Fetch = (scenario) => {
  const state = { getCount: 0 }
  const fetchMock = vi.fn(async (input, init) => {
    const url = String(input)
    const method = String((init && init.method) || 'GET').toUpperCase()
    if (url.endsWith(`/orders/${ORDER_ID}`) && method === 'GET') {
      state.getCount += 1
      const entry = scenarioBody(scenario)
      return jsonResponse(entry.status, entry.body)
    }
    if (url.includes(`/orders/${ORDER_ID}/logs`)) {
      return jsonResponse(200, { code: 20000, data: { logs: [], total: 0 }, message: 'success' })
    }
    if (url.includes(`/orders/${ORDER_ID}/agreement`)) {
      return jsonResponse(200, { code: 20000, data: { required: false }, message: 'success' })
    }
    if (url.includes('/public/instruments/')) {
      return jsonResponse(200, { code: 20000, data: fixtures.instrument, message: 'success' })
    }
    return jsonResponse(200, { code: 20000, data: { list: [] }, message: 'success' })
  })
  vi.stubGlobal('fetch', fetchMock)
  return state
}

const renderH5 = async (scenario) => {
  setIdentity()
  const state = stubH5Fetch(scenario)
  window.history.replaceState({}, '', `/order?id=${ORDER_ID}`)
  const { default: OrderDetail } = await import('../../src/pages/OrderDetail')
  render(
    <MemoryRouter initialEntries={[`/order?id=${ORDER_ID}`]}>
      <Routes>
        <Route path="/order" element={<OrderDetail />} />
        <Route path="/order/:id" element={<OrderDetail />} />
      </Routes>
    </MemoryRouter>,
  )
  return state
}

const stubWeappRequest = (taro, scenario) => {
  const state = { getCount: 0 }
  vi.spyOn(taro, 'request').mockImplementation((req = {}) => {
    const url = String(req.url || '')
    const method = String(req.method || 'GET').toUpperCase()
    let statusCode = 200
    let payload = { code: 20000, data: { list: [] }, message: 'success' }
    if (url.endsWith(`/orders/${ORDER_ID}`) && method === 'GET') {
      state.getCount += 1
      const entry = scenarioBody(scenario)
      statusCode = entry.status
      payload = entry.body
    } else if (url.includes(`/orders/${ORDER_ID}/logs`)) {
      payload = { code: 20000, data: { logs: [], total: 0 }, message: 'success' }
    } else if (url.includes(`/orders/${ORDER_ID}/agreement`)) {
      payload = { code: 20000, data: { required: false }, message: 'success' }
    } else if (url.includes('/public/instruments/')) {
      payload = { code: 20000, data: fixtures.instrument, message: 'success' }
    }
    if (typeof req.success === 'function') {
      req.success({ statusCode, data: payload, header: { 'content-type': 'application/json' } })
    }
    return Promise.resolve({ statusCode, data: payload })
  })
  return state
}

const renderWeapp = async (scenario) => {
  setIdentity()
  window.history.replaceState({}, '', `/weapp-order-detail?id=${ORDER_ID}`)
  vi.resetModules()
  vi.doMock('../../src/platform', async () => {
    const mod = await import('../../src/platform/index.weapp.js')
    return mod
  })
  const taro = (await import('@tarojs/taro')).default
  const state = stubWeappRequest(taro, scenario)
  const { default: WeappOrderDetail } = await import('../../src/pages-weapp/order-detail/OrderDetail')
  setIdentity()
  render(<WeappOrderDetail />)
  return state
}

beforeEach(() => {
  vi.spyOn(window, 'confirm').mockReturnValue(true)
  vi.spyOn(window, 'alert').mockImplementation(() => {})
  vi.spyOn(dialog, 'confirm').mockResolvedValue(true)
  vi.spyOn(dialog, 'toast').mockImplementation(() => {})
  vi.spyOn(dialog, 'alert').mockImplementation(() => {})
})

afterEach(() => {
  cleanup()
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
  vi.doUnmock('../../src/platform')
  vi.resetModules()
})

describe('#3756 H5 order detail error and legacy account fallback', () => {
  it('500 shows retryable error (not 订单不存在) and retry re-requests', async () => {
    const state = await renderH5('500')
    await waitFor(() => expect(bodyText()).toContain('结算计算失败，请稍后重试'), { timeout: 20000 })
    const errorVisible = bodyText().includes('结算计算失败，请稍后重试')
    const notNotFound = !bodyText().includes('订单不存在')
    const retry = screen.getByText('重试')
    const before = state.getCount
    fireEvent.click(retry)
    await waitFor(() => expect(state.getCount).toBeGreaterThan(before), { timeout: 20000 })
    const retryVisible = state.getCount > before
    emit(`H5_500_ERROR_VISIBLE=${bit(errorVisible)}`)
    emit(`H5_500_NOT_NOT_FOUND=${bit(notNotFound)}`)
    emit(`H5_500_RETRY_VISIBLE=${bit(retryVisible)}`)
    expect(errorVisible && notNotFound && retryVisible).toBe(true)
  })

  it('404 shows 订单不存在', async () => {
    await renderH5('404')
    await waitFor(() => expect(bodyText()).toContain('订单不存在'), { timeout: 20000 })
    const ok = bodyText().includes('订单不存在')
    emit(`H5_404_NOT_FOUND=${bit(ok)}`)
    expect(ok).toBe(true)
  })

  it('200 legacy fee_detail without accounts renders normally', async () => {
    await renderH5('200')
    await waitFor(() => expect(bodyText()).toContain('费用信息'), { timeout: 20000 })
    const ok = bodyText().includes('费用信息') && !bodyText().includes('订单不存在') && !bodyText().includes('订单加载失败')
    emit(`H5_LEGACY_NO_ACCOUNTS_OK=${bit(ok)}`)
    expect(ok).toBe(true)
  })
})

describe('#3756 weapp order detail error and legacy account fallback', () => {
  it('500 shows retryable error (not 订单不存在) and retry re-requests', async () => {
    const state = await renderWeapp('500')
    await waitFor(() => expect(bodyText()).toContain('结算计算失败，请稍后重试'), { timeout: 20000 })
    const errorVisible = bodyText().includes('结算计算失败，请稍后重试')
    const notNotFound = !bodyText().includes('订单不存在')
    const retry = screen.getByText('重试')
    const before = state.getCount
    fireEvent.click(retry)
    await waitFor(() => expect(state.getCount).toBeGreaterThan(before), { timeout: 20000 })
    const retryVisible = state.getCount > before
    emit(`WEAPP_500_ERROR_VISIBLE=${bit(errorVisible)}`)
    emit(`WEAPP_500_NOT_NOT_FOUND=${bit(notNotFound)}`)
    emit(`WEAPP_500_RETRY_VISIBLE=${bit(retryVisible)}`)
    expect(errorVisible && notNotFound && retryVisible).toBe(true)
  })

  it('404 shows 订单不存在', async () => {
    await renderWeapp('404')
    await waitFor(() => expect(bodyText()).toContain('订单不存在'), { timeout: 20000 })
    const ok = bodyText().includes('订单不存在')
    emit(`WEAPP_404_NOT_FOUND=${bit(ok)}`)
    expect(ok).toBe(true)
  })

  it('200 legacy fee_detail without accounts renders normally', async () => {
    await renderWeapp('200')
    await waitFor(() => expect(bodyText()).toContain('费用明细'), { timeout: 20000 })
    const ok = bodyText().includes('费用明细') && !bodyText().includes('订单不存在') && !bodyText().includes('订单加载失败')
    emit(`WEAPP_LEGACY_NO_ACCOUNTS_OK=${bit(ok)}`)
    expect(ok).toBe(true)
  })
})
