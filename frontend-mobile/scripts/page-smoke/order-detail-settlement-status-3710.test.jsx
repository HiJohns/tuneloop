// #3710 R7：前端标签 / 退款状态 / 完成后补缴 / 注销逾期标签（H5 + weapp + PC 静态）。
// 证据 token 走 process.stdout（setup.js 已 mock console.log）。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, fireEvent, waitFor } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { installFetchMock, makeToken, customerToken } from './mock-platform'
import { fixtures } from './fixtures'
import { dialog } from '../../src/platform'

const emit = (token) => process.stdout.write(`${token}\n`)
const bit = (v) => (v ? '1' : '0')
const ORDER_ID = 'order-3710'

const jsonPayload = (data) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => ({ code: 20000, data, message: 'success' }),
  text: async () => JSON.stringify({ code: 20000, data, message: 'success' }),
  clone() { return this },
})

const errorPayload = (status, body) => ({
  ok: false,
  status,
  headers: { get: () => 'application/json' },
  json: async () => body,
  text: async () => JSON.stringify(body),
  clone() { return this },
})

const setIdentity = (kind = 'customer') => {
  window.localStorage.setItem('token', kind === 'customer' ? customerToken() : makeToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const queryTestId = (id) => document.body.querySelector(`[data-testid="${id}"]`)
const bodyText = () => document.body.textContent || ''

const makeOrder = ({ status, settlement }) => ({
  ...fixtures.order,
  id: ORDER_ID,
  order_no: 'ORDER-3710',
  status,
  settlement,
})

const stubOrderDetailApis = (orderObj) => {
  const base = installFetchMock()
  const fetchMock = vi.fn(async (input, init) => {
    const url = String(input)
    if (url.includes(`/orders/${ORDER_ID}/logs`)) return jsonPayload({ logs: [], total: 0 })
    if (url.includes(`/orders/${ORDER_ID}/agreement`)) return jsonPayload({ required: false })
    if (url.endsWith(`/orders/${ORDER_ID}`)) return jsonPayload(orderObj)
    return base(input, init)
  })
  vi.stubGlobal('fetch', fetchMock)
  return fetchMock
}

const renderH5OrderDetail = async () => {
  window.history.replaceState({}, '', `/order?id=${ORDER_ID}`)
  const { default: OrderDetail } = await import('../../src/pages/OrderDetail')
  return render(
    <MemoryRouter initialEntries={[`/order?id=${ORDER_ID}`]}>
      <Routes>
        <Route path="/order" element={<OrderDetail />} />
        <Route path="/order/:id" element={<OrderDetail />} />
        <Route path="*" element={<div>OTHER</div>} />
      </Routes>
    </MemoryRouter>,
  )
}

const renderWeappOrderDetail = async () => {
  window.history.replaceState({}, '', `/weapp-order-detail?id=${ORDER_ID}`)
  const { default: WeappOrderDetail } = await import('../../src/pages-weapp/order-detail/OrderDetail')
  return render(<WeappOrderDetail />)
}

const waitForText = async (text) => {
  await waitFor(() => {
    expect(bodyText()).toContain(text)
  }, { timeout: 20000 })
}

beforeEach(() => {
  setIdentity('customer')
  vi.spyOn(dialog, 'confirm').mockResolvedValue(true)
  vi.spyOn(dialog, 'toast').mockImplementation(() => {})
  vi.spyOn(dialog, 'alert').mockImplementation(() => {})
})

afterEach(() => {
  cleanup()
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
})

describe('OD3710 结算状态/退款状态标签（H5 + weapp）', () => {
  it('deposit_refunding → 结算处理中；refunding/failed 文案正确', async () => {
    const refundingOrder = makeOrder({
      status: 'deposit_refunding',
      settlement: {
        refund_method: 'wechat_pay', refund_status: 'refunding', total_refund: 50000,
        payable_shortfall: 0, cash_refundable: 50000, gift_points_refunded: 0,
      },
    })
    stubOrderDetailApis(refundingOrder)
    await renderH5OrderDetail()
    await waitForText('结算处理中')
    const h5Refunding = bodyText().includes('结算处理中')
      && bodyText().includes('退款处理中')
      && !bodyText().includes('押金退款中')
      && !bodyText().includes('押金退还中')
    cleanup()

    stubOrderDetailApis(refundingOrder)
    await renderWeappOrderDetail()
    await waitForText('结算处理中')
    const weappRefunding = bodyText().includes('结算处理中')
      && bodyText().includes('退款处理中')
      && !bodyText().includes('押金退款中')
      && !bodyText().includes('押金退还中')
    cleanup()

    const failedOrder = makeOrder({
      status: 'deposit_refunding',
      settlement: {
        refund_method: 'wechat_pay', refund_status: 'failed', total_refund: 50000,
        payable_shortfall: 0, cash_refundable: 50000, gift_points_refunded: 0,
      },
    })
    stubOrderDetailApis(failedOrder)
    await renderH5OrderDetail()
    await waitForText('退款失败')
    const h5Failed = bodyText().includes('退款失败') && bodyText().includes('结算处理中')
    cleanup()

    stubOrderDetailApis(failedOrder)
    await renderWeappOrderDetail()
    await waitForText('退款失败')
    const weappFailed = bodyText().includes('退款失败') && bodyText().includes('结算处理中')

    emit(`STATUS_LABEL_SETTLING=${bit(h5Refunding && weappRefunding)}`)
    emit(`REFUND_STATUS_PROCESSING=${bit(h5Refunding && weappRefunding)}`)
    emit(`REFUND_STATUS_FAILED=${bit(h5Failed && weappFailed)}`)
    expect(h5Refunding && weappRefunding).toBe(true)
    expect(h5Failed && weappFailed).toBe(true)
  })

  it('completed + payable_shortfall > 0 仍展示需补缴与去补缴 CTA', async () => {
    const completedShortfall = makeOrder({
      status: 'completed',
      settlement: {
        refund_method: 'wechat_pay', refund_status: 'completed', total_refund: 0,
        payable_shortfall: 2500, cash_refundable: 0, gift_points_refunded: 0,
      },
    })
    stubOrderDetailApis(completedShortfall)
    await renderH5OrderDetail()
    await waitForText('需补缴')
    const h5Ok = bodyText().includes('无需退款')
      && bodyText().includes('需补缴')
      && bodyText().includes('去补缴 ¥25.00')
      && !!queryTestId('shortfall-pay-cta')
    cleanup()

    stubOrderDetailApis(completedShortfall)
    await renderWeappOrderDetail()
    await waitForText('需补缴')
    const weappOk = bodyText().includes('无需退款')
      && bodyText().includes('需补缴')
      && bodyText().includes('去补缴 ¥25.00')
      && !!queryTestId('shortfall-pay-cta')

    emit(`SHORTFALL_VISIBLE_COMPLETED=${bit(h5Ok && weappOk)}`)
    expect(h5Ok && weappOk).toBe(true)
  })
})

describe('AC3710 账号注销 40922 逾期未还标签', () => {
  it('renders overdue_order as 逾期未还 / 已逾期', async () => {
    const base = installFetchMock()
    const fetchMock = vi.fn(async (input, init) => {
      const url = String(input)
      const method = String((init && init.method) || 'GET').toUpperCase()
      if (url.includes('/user/account/cancel') && method === 'POST') {
        return errorPayload(409, {
          code: 40922,
          message: '存在未结清的账单，请先处理',
          data: {
            reason: 'unsettled_bills',
            count: 1,
            items: [{ type: 'overdue_order', order_id: ORDER_ID, amount: 0, status: 'expired' }],
          },
        })
      }
      return base(input, init)
    })
    vi.stubGlobal('fetch', fetchMock)
    window.history.replaceState({}, '', '/account-cancel')
    const { default: AccountCancel } = await import('../../src/pages/AccountCancel')
    render(
      <MemoryRouter initialEntries={['/account-cancel']}>
        <Routes>
          <Route path="/account-cancel" element={<AccountCancel />} />
          <Route path="*" element={<div>OTHER</div>} />
        </Routes>
      </MemoryRouter>,
    )
    await waitFor(() => {
      expect(queryTestId('account-cancel-submit')).toBeTruthy()
    }, { timeout: 20000 })
    fireEvent.click(queryTestId('account-cancel-submit'))
    await waitFor(() => {
      expect(bodyText()).toContain('逾期未还')
      expect(bodyText()).toContain('已逾期')
    }, { timeout: 20000 })
    const ok = bodyText().includes('逾期未还') && bodyText().includes('已逾期')
    emit(`ACCOUNT_CANCEL_OVERDUE_LABEL=${bit(ok)}`)
    expect(ok).toBe(true)
  })
})

describe('PC/后端标签静态断言', () => {
  it('PC status map and backend order_events use 结算处理中 and no 押金退款中', () => {
    const root = resolve(process.cwd(), '..')
    const pcStatus = readFileSync(resolve(root, 'frontend-pc/src/utils/orderStatus.js'), 'utf8')
    const pcWarehouse = readFileSync(resolve(root, 'frontend-pc/src/pages/WarehouseManagement.jsx'), 'utf8')
    const pcDetail = readFileSync(resolve(root, 'frontend-pc/src/pages/OrderDetail.jsx'), 'utf8')
    const backendEvents = readFileSync(resolve(root, 'backend/handlers/order_events.go'), 'utf8')
    const ok = pcStatus.includes("deposit_refunding: { color: 'orange', text: '结算处理中' }")
      && pcStatus.includes("deposit_refunding: '结算处理中'")
      && pcWarehouse.includes("'deposit_refunding': { text: '结算处理中'")
      && pcDetail.includes("settlement.refund_status === 'refunding') return '退款处理中'")
      && pcDetail.includes("settlement.refund_status === 'failed') return '退款失败'")
      && backendEvents.includes('"结算处理中"')
      && !pcStatus.includes('押金退款中')
      && !pcWarehouse.includes('押金退款中')
      && !backendEvents.includes('押金退款中')
    emit(`PC_LABEL_SETTLING=${bit(ok)}`)
    expect(ok).toBe(true)
  })
})
