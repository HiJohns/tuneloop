// #3880 R3: weapp 批量支付汇总页真实渲染 + 一键合并支付（合单 JSAPI + Taro.requestPayment）。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, waitFor, fireEvent, screen } from '@testing-library/react'
import { MemoryRouter } from 'react-router-dom'
import Taro from '@tarojs/taro'
import { dialog } from '../../src/platform'
import { customerToken } from './mock-platform'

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

const DETAILS = {
  o1: { id: 'o1', order_no: 'YL-002', instrument_name: 'CV-08', status: 'reserved', payable_amount: 3000, requires_assessment: false, credit_state: '' },
  o2: { id: 'o2', order_no: 'YL-003', instrument_name: 'CV-L65', status: 'reserved', payable_amount: 627000, requires_assessment: false, credit_state: '' },
  o3: { id: 'o3', order_no: 'YL-004', instrument_name: 'CV-L17', status: 'reserved', payable_amount: 939000, requires_assessment: false, credit_state: '' },
  o4: { id: 'o4', order_no: 'YL-005', instrument_name: 'CV-L92', status: 'reserved', payable_amount: 627000, requires_assessment: false, credit_state: '' },
}

function stubApi() {
  const state = { prepayCalls: [], paid: false, detailCalls: 0 }
  vi.stubGlobal('fetch', vi.fn(async (input, init = {}) => {
    const url = String(input)
    const method = String(init.method || 'GET').toUpperCase()
    if (method === 'POST' && url.includes('/pay/prepay')) {
      let body = {}
      try { body = JSON.parse(init?.body || '{}') } catch { body = {} }
      const headers = init?.headers || {}
      const platformHeader = String(headers['x-client-platform'] || headers['X-Client-Platform'] || '').toLowerCase()
      state.prepayCalls.push({ body, platformHeader })
      return json({
        code: 20000,
        message: 'success',
        data: {
          success: true,
          data: {
            out_trade_no: 'cb3880weapp',
            combine: true,
            prepay_id: 'wx_combine_prepay_3880',
            app_id: 'wxcb44a1be70e356ed',
            time_stamp: '1750003880',
            nonce_str: 'nonce3880',
            package: 'prepay_id=wx_combine_prepay_3880',
            sign_type: 'RSA',
            pay_sign: 'sign3880',
            sub_orders: [
              { order_id: 'o1', out_trade_no: 'rent_w1', amount: 3000 },
              { order_id: 'o2', out_trade_no: 'rent_w2', amount: 627000 },
              { order_id: 'o3', out_trade_no: 'rent_w3', amount: 939000 },
              { order_id: 'o4', out_trade_no: 'rent_w4', amount: 627000 },
            ],
          },
        },
      })
    }
    const m = url.match(/\/orders\/([^/?]+)/)
    if (m && method === 'GET' && !url.includes('/logs')) {
      state.detailCalls += 1
      const id = decodeURIComponent(m[1])
      const base = DETAILS[id]
      if (!base) return json({ code: 40400, message: 'not found' })
      const detail = state.paid && base.status === 'reserved' ? { ...base, status: 'paid' } : base
      return json({ code: 20000, message: 'success', data: detail })
    }
    return json({ code: 20000, message: 'success', data: {} })
  }))
  return state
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

describe('#3880 R3 weapp 批量支付一键合并支付', () => {
  let requestPayment
  beforeEach(() => {
    window.localStorage.setItem('token', customerToken())
    window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
    vi.spyOn(dialog, 'alert').mockImplementation(() => Promise.resolve())
    vi.spyOn(dialog, 'toast').mockImplementation(() => Promise.resolve())
    requestPayment = vi.fn((opts) => {
      if (opts && typeof opts.success === 'function') opts.success({})
    })
    Taro.requestPayment = requestPayment
  })
  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
    vi.unstubAllGlobals()
  })

  it('R3-1 4 单全 pay → 一键按钮/JSAPI prepay/Taro.requestPayment/成功重载/防重复', async () => {
    const state = stubApi()
    requestPayment = vi.fn((opts) => {
      state.paid = true
      if (opts && typeof opts.success === 'function') opts.success({})
    })
    Taro.requestPayment = requestPayment
    await renderBatchPage('/batch-payment?order_ids=o1,o2,o3,o4')
    const button = await screen.findByTestId('batch-pay-all', {}, { timeout: 5000 })
    const text = button.textContent || ''
    const hasButton = text.includes('一键支付全部') && text.includes('（4单）')
    const amountOk = text.includes('¥21960.00')

    fireEvent.click(button)
    fireEvent.click(button)
    await waitFor(() => expect(requestPayment).toHaveBeenCalled(), { timeout: 5000 })
    await waitFor(() => {
      expect(document.body.textContent || '').includes('全部订单已支付')
    }, { timeout: 5000 })

    const call = state.prepayCalls[0] || {}
    const ids = Array.isArray(call.body?.order_ids) ? call.body.order_ids : []
    const headerWeapp = call.platformHeader === 'weapp'
    const paymentArgs = requestPayment.mock.calls[0]?.[0] || {}
    const requestParamsOk = Boolean(
      paymentArgs.appId && paymentArgs.timeStamp && paymentArgs.nonceStr
      && paymentArgs.package && paymentArgs.signType && paymentArgs.paySign,
    )
    const paidReload = state.detailCalls >= 8
    const allPaid = document.querySelector('[data-testid="batch-complete"]') !== null
      && document.querySelector('[data-testid="batch-pay-all"]') === null
    const noDoubleSubmit = state.prepayCalls.length === 1 && requestPayment.mock.calls.length === 1

    expect(hasButton).toBe(true)
    expect(amountOk).toBe(true)
    expect(ids.length).toBe(4)
    expect(headerWeapp).toBe(true)
    expect(requestPayment).toHaveBeenCalledTimes(1)
    expect(requestParamsOk).toBe(true)
    expect(paidReload).toBe(true)
    expect(allPaid).toBe(true)
    expect(noDoubleSubmit).toBe(true)

    emit('WEAPP_COMBINE_BUTTON=1')
    emit(`WEAPP_COMBINE_AMOUNT_OK=${amountOk ? 1 : 0}`)
    emit(`WEAPP_COMBINE_PREPAY_IDS=${ids.length}`)
    emit(`WEAPP_COMBINE_HEADER_WEAPP=${headerWeapp ? 1 : 0}`)
    emit(`WEAPP_COMBINE_REQUEST_PAYMENT=${requestPayment.mock.calls.length >= 1 ? 1 : 0}`)
    emit(`WEAPP_COMBINE_REQUEST_PARAMS_OK=${requestParamsOk ? 1 : 0}`)
    emit(`WEAPP_COMBINE_PAID_RELOAD=${paidReload ? 1 : 0}`)
    emit(`WEAPP_COMBINE_ALL_PAID=${allPaid ? 1 : 0}`)
    emit(`WEAPP_COMBINE_NO_DOUBLE_SUBMIT=${noDoubleSubmit ? 1 : 0}`)
  })
})
