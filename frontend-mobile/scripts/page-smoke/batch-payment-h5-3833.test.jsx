// #3833 R2: H5 批量下单路由 + 批量支付汇总页真实渲染。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, waitFor, fireEvent, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation } from 'react-router-dom'
import { DialogHost, __resetDialogQueueForTest } from '../../src/components/AppDialog'
import { installFetchMock, customerToken } from './mock-platform'
import { fixtures } from './fixtures'

const emit = (token) => process.stdout.write(`${token}\n`)

const json = (body, status = 200) => ({
  ok: status < 400,
  status,
  headers: { get: () => 'application/json' },
  json: async () => body,
  text: async () => JSON.stringify(body),
  clone() { return this },
})

const BATCH_ORDERS = [
  { order_id: 'o1', amount: 30, status: 'reserved', requires_assessment: false },
  { order_id: 'o2', amount: 6270, status: 'reserved', requires_assessment: true },
  { order_id: 'o3', amount: 9390, status: 'reserved', requires_assessment: true },
  { order_id: 'o4', amount: 6270, status: 'reserved', requires_assessment: true },
]

const ORDER_DETAILS = {
  o1: { id: 'o1', order_no: 'YL-002', instrument_name: 'CV-08', status: 'reserved', payable_amount: 3000, requires_assessment: false, credit_state: '', payment_deadline: '2026-12-30T10:00:00Z' },
  o2: { id: 'o2', order_no: 'YL-003', instrument_name: 'CV-L65', status: 'reserved', payable_amount: 627000, requires_assessment: true, credit_state: 'pending', payment_deadline: '2026-12-30T10:00:00Z' },
  o3: { id: 'o3', order_no: 'YL-004', instrument_name: 'CV-L17', status: 'reserved', payable_amount: 939000, requires_assessment: true, credit_state: 'approved', payment_deadline: '2026-12-30T10:00:00Z' },
  o4: { id: 'o4', order_no: 'YL-005', instrument_name: 'CV-L92', status: 'reserved', payable_amount: 627000, requires_assessment: true, credit_state: '', payment_deadline: '2026-12-30T10:00:00Z' },
}

function stubApi({ batchOrders = BATCH_ORDERS, details = ORDER_DETAILS, overrideDetail = null } = {}) {
  installFetchMock()
  const baseFetch = globalThis.fetch
  vi.stubGlobal('fetch', vi.fn(async (input, init = {}) => {
    const url = String(input)
    const method = String(init.method || 'GET').toUpperCase()
    if (method === 'POST' && url.includes('/user/orders/batch')) {
      return json({ code: 20000, message: 'success', data: { orders: batchOrders } })
    }
    const m = url.match(/\/orders\/([^/?]+)/)
    if (m && method === 'GET') {
      const id = decodeURIComponent(m[1])
      if (overrideDetail && Object.prototype.hasOwnProperty.call(overrideDetail, id)) {
        return json({ code: 20000, message: 'success', data: overrideDetail[id] })
      }
      if (details[id]) return json({ code: 20000, message: 'success', data: details[id] })
    }
    return baseFetch(input, init)
  }))
}

function LocationProbe() {
  const loc = useLocation()
  return <div data-testid="loc">{`${loc.pathname}${loc.search}`}</div>
}

async function waitForCheckoutReady() {
  await waitFor(() => {
    const text = document.body.textContent || ''
    expect(text).toContain('应付')
    expect(text).toContain(fixtures.address.recipient_name)
    expect(text).toContain('修改')
  }, { timeout: 5000 })
}

const clickButtonMatching = (pattern) => {
  const button = Array.from(document.querySelectorAll('button'))
    .find(b => pattern.test(b.textContent || ''))
  expect(button, `button matching ${pattern}`).toBeTruthy()
  fireEvent.click(button)
  return button
}

function renderBatchPage(entry, { routePattern = '/batch-payment' } = {}) {
  window.history.replaceState({}, '', entry)
  return import('../../src/pages/BatchPayment').then(({ default: Page }) => {
    render(
      <MemoryRouter initialEntries={[entry]}>
        <DialogHost />
        <Routes>
          <Route path={routePattern} element={<Page />} />
          <Route path="*" element={<LocationProbe />} />
        </Routes>
      </MemoryRouter>,
    )
  })
}

describe('#3833 R2 H5 批量支付', () => {
  beforeEach(() => {
    window.localStorage.setItem('token', customerToken())
    window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
  })
  afterEach(() => {
    cleanup()
    __resetDialogQueueForTest()
    vi.restoreAllMocks()
    vi.unstubAllGlobals()
  })

  it('R2-1 H5 批量下单 4 单 → /batch-payment?order_ids=o1,o2,o3,o4（非首单支付）', async () => {
    stubApi()
    window.history.replaceState({}, '', '/checkout')
    const { default: Page } = await import('../../src/pages/Checkout')
    render(
      <MemoryRouter initialEntries={['/checkout']}>
        <DialogHost />
        <Routes>
          <Route path="/checkout" element={<Page />} />
          <Route path="/batch-payment" element={<LocationProbe />} />
          <Route path="/payment" element={<LocationProbe />} />
          <Route path="/credit-assessment" element={<LocationProbe />} />
        </Routes>
      </MemoryRouter>,
    )
    await waitForCheckoutReady()
    clickButtonMatching(/确认支付/)
    await waitFor(() => {
      expect(document.body.textContent).toContain('/batch-payment?order_ids=o1,o2,o3,o4')
    }, { timeout: 5000 })
    const loc = document.body.textContent || ''
    expect(loc).not.toContain('/payment?type=rent&id=o1')
    emit('H5_CHECKOUT_BATCH_ROUTE=1')
    emit('H5_CHECKOUT_NOT_FIRST_ONLY=1')
  })

  it('R2-2 汇总页渲染 4 行 + 合计 ¥21960.00 + 2 去支付 + 2 去评测', async () => {
    stubApi()
    await renderBatchPage('/batch-payment?order_ids=o1,o2,o3,o4')
    await waitFor(() => {
      expect(document.querySelectorAll('[data-testid="batch-order-row"]').length).toBe(4)
    }, { timeout: 5000 })
    const text = document.body.textContent || ''
    expect(text).toContain('¥21960.00')
    const payButtons = document.querySelectorAll('[data-testid="batch-order-action-pay"]')
    const assessButtons = document.querySelectorAll('[data-testid="batch-order-action-assess"]')
    expect(payButtons.length).toBe(2)
    expect(assessButtons.length).toBe(2)
    emit('H5_BATCH_ROWS=4')
    emit('H5_BATCH_TOTAL_OK=1')
    emit('H5_BATCH_PAY_ACTIONS=2')
    emit('H5_BATCH_ASSESS_ACTIONS=2')

    // 点击去支付 → /payment?type=rent&id=o1&return_path=...（编码回汇总页，含全部 4 单）
    fireEvent.click(payButtons[0])
    await waitFor(() => {
      const locText = document.querySelector('[data-testid="loc"]')?.textContent || ''
      expect(locText).toContain('/payment?')
    }, { timeout: 5000 })
    const locText = document.querySelector('[data-testid="loc"]').textContent
    expect(locText).toContain('type=rent')
    expect(locText).toContain('id=o1')
    expect(locText).toContain('return_path=')
    expect(decodeURIComponent(locText)).toContain('/batch-payment?order_ids=o1,o2,o3,o4')
    emit('H5_BATCH_PAY_RETURN_PATH=1')
  })

  it('R2-3 点击去评测 → /credit-assessment?order_id=o2&return_path=...', async () => {
    stubApi()
    await renderBatchPage('/batch-payment?order_ids=o1,o2,o3,o4')
    await waitFor(() => {
      expect(document.querySelectorAll('[data-testid="batch-order-action-assess"]').length).toBe(2)
    }, { timeout: 5000 })
    fireEvent.click(document.querySelectorAll('[data-testid="batch-order-action-assess"]')[0])
    await waitFor(() => {
      const locText = document.querySelector('[data-testid="loc"]')?.textContent || ''
      expect(locText).toContain('/credit-assessment?')
    }, { timeout: 5000 })
    const locText = document.querySelector('[data-testid="loc"]').textContent
    expect(locText).toContain('order_id=o2')
    expect(decodeURIComponent(locText)).toContain('/batch-payment?order_ids=o1,o2,o3,o4')
  })

  it('R2-4 已支付行无支付/评测动作', async () => {
    stubApi({
      overrideDetail: {
        o1: { id: 'o1', order_no: 'YL-001', instrument_name: 'CV-08', status: 'paid', payable_amount: 3000, requires_assessment: false, credit_state: '' },
      },
    })
    await renderBatchPage('/batch-payment?order_ids=o1')
    await waitFor(() => {
      expect(document.querySelectorAll('[data-testid="batch-order-row"]').length).toBe(1)
    }, { timeout: 5000 })
    expect(document.querySelector('[data-testid="batch-order-action-pay"]')).toBeNull()
    expect(document.querySelector('[data-testid="batch-order-action-assess"]')).toBeNull()
    expect(document.body.textContent || '').toContain('已支付')
    emit('H5_BATCH_PAID_ROW=1')
  })

  it('R2-5 缺失 order_ids → 缺少订单信息 + 返回我的订单', async () => {
    stubApi()
    await renderBatchPage('/batch-payment')
    await waitFor(() => {
      expect(document.body.textContent || '').toContain('缺少订单信息')
    }, { timeout: 5000 })
    expect(document.querySelector('[data-testid="batch-back-my-leases"]')).toBeTruthy()
    emit('H5_BATCH_MISSING_IDS=1')
  })
})
