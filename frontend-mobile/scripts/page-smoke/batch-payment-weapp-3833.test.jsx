// #3833 R3: weapp 批量下单路由 + 汇总页真实渲染与 Taro 导航。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, waitFor, fireEvent } from '@testing-library/react'
import { MemoryRouter } from 'react-router-dom'
import Taro from '@tarojs/taro'
import { installFetchMock, customerToken } from './mock-platform'
import { fixtures } from './fixtures'

vi.mock('../../src/platform', async (importOriginal) => {
  const actual = await importOriginal()
  return { ...actual, env: { ...actual.env, isMiniProgram: true } }
})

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
  o1: { id: 'o1', order_no: 'YL-002', instrument_name: 'CV-08', status: 'reserved', payable_amount: 3000, requires_assessment: false, credit_state: '' },
  o2: { id: 'o2', order_no: 'YL-003', instrument_name: 'CV-L65', status: 'reserved', payable_amount: 627000, requires_assessment: true, credit_state: 'pending' },
  o3: { id: 'o3', order_no: 'YL-004', instrument_name: 'CV-L17', status: 'reserved', payable_amount: 939000, requires_assessment: true, credit_state: 'approved' },
  o4: { id: 'o4', order_no: 'YL-005', instrument_name: 'CV-L92', status: 'reserved', payable_amount: 627000, requires_assessment: true, credit_state: '' },
}

function stubApi({ overrideDetail = null } = {}) {
  installFetchMock()
  const baseFetch = globalThis.fetch
  vi.stubGlobal('fetch', vi.fn(async (input, init = {}) => {
    const url = String(input)
    const method = String(init.method || 'GET').toUpperCase()
    if (method === 'POST' && url.includes('/user/orders/batch')) {
      return json({ code: 20000, message: 'success', data: { orders: BATCH_ORDERS } })
    }
    const m = url.match(/\/orders\/([^/?]+)/)
    if (m && method === 'GET') {
      const id = decodeURIComponent(m[1])
      if (overrideDetail && Object.prototype.hasOwnProperty.call(overrideDetail, id)) {
        return json({ code: 20000, message: 'success', data: overrideDetail[id] })
      }
      if (ORDER_DETAILS[id]) return json({ code: 20000, message: 'success', data: ORDER_DETAILS[id] })
    }
    return baseFetch(input, init)
  }))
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

async function renderBatchPage(entry) {
  window.history.replaceState({}, '', entry)
  const { default: Page } = await import('../../src/pages/BatchPayment')
  render(
    <MemoryRouter initialEntries={[entry]}>
      <Page />
    </MemoryRouter>,
  )
}

describe('#3833 R3 weapp 批量支付', () => {
  beforeEach(() => {
    window.localStorage.setItem('token', customerToken())
    window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
  })
  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
    vi.unstubAllGlobals()
  })

  it('R3-1 weapp 批量下单 4 单 → redirectTo /pages-weapp/batch-payment/index?order_ids=...', async () => {
    stubApi()
    const redirect = vi.spyOn(Taro, 'redirectTo')
    window.history.replaceState({}, '', '/weapp-checkout')
    const { default: Page } = await import('../../src/pages-weapp/Checkout')
    render(<Page />)
    await waitForCheckoutReady()
    clickButtonMatching(/确认支付/)
    await waitFor(() => expect(redirect).toHaveBeenCalled(), { timeout: 5000 })
    const url = redirect.mock.calls[0][0].url
    expect(url).toBe('/pages-weapp/batch-payment/index?order_ids=o1,o2,o3,o4')
    expect(url).not.toContain('/pages-weapp/payment/index')
    emit('WEAPP_CHECKOUT_BATCH_ROUTE=1')
    emit('WEAPP_CHECKOUT_NOT_FIRST_ONLY=1')
  })

  it('R3-2 汇总页 4 行 + ¥21960.00 + Taro.navigateTo 支付/评测（带 return_path）', async () => {
    stubApi()
    await renderBatchPage('/batch-payment?order_ids=o1,o2,o3,o4')
    await waitFor(() => {
      expect(document.querySelectorAll('[data-testid="batch-order-row"]').length).toBe(4)
    }, { timeout: 5000 })
    expect(document.body.textContent || '').toContain('¥21960.00')
    expect(document.querySelectorAll('[data-testid="batch-order-action-pay"]').length).toBe(2)
    expect(document.querySelectorAll('[data-testid="batch-order-action-assess"]').length).toBe(2)
    emit('WEAPP_BATCH_ROWS=4')
    emit('WEAPP_BATCH_TOTAL_OK=1')

    const navigateTo = vi.spyOn(Taro, 'navigateTo')
    fireEvent.click(document.querySelectorAll('[data-testid="batch-order-action-pay"]')[0])
    await waitFor(() => expect(navigateTo).toHaveBeenCalled(), { timeout: 5000 })
    const payUrl = navigateTo.mock.calls[0][0].url
    expect(payUrl.startsWith('/pages-weapp/payment/index?')).toBe(true)
    expect(payUrl).toContain('type=rent')
    expect(payUrl).toContain('id=o1')
    expect(decodeURIComponent(payUrl)).toContain('/batch-payment?order_ids=o1,o2,o3,o4')
    emit('WEAPP_BATCH_PAY_NAV=1')

    cleanup()
    vi.restoreAllMocks()
    stubApi()
    await renderBatchPage('/batch-payment?order_ids=o1,o2,o3,o4')
    await waitFor(() => {
      expect(document.querySelectorAll('[data-testid="batch-order-action-assess"]').length).toBe(2)
    }, { timeout: 5000 })
    const navigateTo2 = vi.spyOn(Taro, 'navigateTo')
    fireEvent.click(document.querySelectorAll('[data-testid="batch-order-action-assess"]')[0])
    await waitFor(() => expect(navigateTo2).toHaveBeenCalled(), { timeout: 5000 })
    const assessUrl = navigateTo2.mock.calls[0][0].url
    expect(assessUrl.startsWith('/pages-weapp/credit-assessment/index?')).toBe(true)
    expect(assessUrl).toContain('order_id=o2')
    expect(decodeURIComponent(assessUrl)).toContain('/batch-payment?order_ids=o1,o2,o3,o4')
    emit('WEAPP_BATCH_ASSESS_NAV=1')
  })

  it('R3-3 已支付行无支付动作', async () => {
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
    emit('WEAPP_BATCH_PAID_ROW=1')
  })
})
