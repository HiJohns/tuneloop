// #3880 R2: H5 批量支付汇总页真实渲染 + 一键合并支付（合单 Native）流程。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, waitFor, fireEvent, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { DialogHost, __resetDialogQueueForTest } from '../../src/components/AppDialog'
import { dialog } from '../../src/platform'
import { customerToken } from './mock-platform'

const emit = (token) => process.stdout.write(`${token}\n`)

const json = (body, status = 200) => ({
  ok: status < 400,
  status,
  headers: { get: () => 'application/json' },
  json: async () => body,
  text: async () => JSON.stringify(body),
  clone() { return this },
})

const BASE_DETAILS = {
  o1: { id: 'o1', order_no: 'YL-002', instrument_name: 'CV-08', status: 'reserved', payable_amount: 3000, requires_assessment: false, credit_state: '' },
  o2: { id: 'o2', order_no: 'YL-003', instrument_name: 'CV-L65', status: 'reserved', payable_amount: 627000, requires_assessment: false, credit_state: '' },
  o3: { id: 'o3', order_no: 'YL-004', instrument_name: 'CV-L17', status: 'reserved', payable_amount: 939000, requires_assessment: false, credit_state: '' },
  o4: { id: 'o4', order_no: 'YL-005', instrument_name: 'CV-L92', status: 'reserved', payable_amount: 627000, requires_assessment: false, credit_state: '' },
}

function stubApi({ details = BASE_DETAILS } = {}) {
  const state = {
    prepayCalls: [],
    queryCalls: 0,
    detailCalls: 0,
    paid: false,
    resolveQuery: null,
  }
  const queryGate = new Promise((resolve) => { state.resolveQuery = resolve })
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
            out_trade_no: 'cb3880h5',
            combine: true,
            code_url: 'weixin://wxpay/bizpayurl?pr=combine3880',
            sub_orders: [
              { order_id: 'o1', out_trade_no: 'rent_s1', amount: 3000 },
              { order_id: 'o2', out_trade_no: 'rent_s2', amount: 627000 },
              { order_id: 'o3', out_trade_no: 'rent_s3', amount: 939000 },
              { order_id: 'o4', out_trade_no: 'rent_s4', amount: 627000 },
            ],
          },
        },
      })
    }
    if (method === 'POST' && url.includes('/pay/query')) {
      state.queryCalls += 1
      if (state.queryCalls === 1 && !state.paid) await queryGate
      return json({ code: 20000, message: 'success', data: { paid: state.paid } })
    }
    const m = url.match(/\/orders\/([^/?]+)/)
    if (m && method === 'GET' && !url.includes('/logs')) {
      state.detailCalls += 1
      const id = decodeURIComponent(m[1])
      const base = details[id]
      if (!base) return json({ code: 40400, message: 'not found' })
      const detail = state.paid && base.status === 'reserved'
        ? { ...base, status: 'paid' }
        : base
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
      <DialogHost />
      <Routes>
        <Route path="/batch-payment" element={<Page />} />
      </Routes>
    </MemoryRouter>,
  )
}

describe('#3880 R2 H5 批量支付一键合并支付', () => {
  beforeEach(() => {
    window.localStorage.setItem('token', customerToken())
    window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
    vi.spyOn(dialog, 'alert').mockImplementation(() => Promise.resolve())
    vi.spyOn(dialog, 'toast').mockImplementation(() => Promise.resolve())
  })
  afterEach(() => {
    cleanup()
    __resetDialogQueueForTest()
    vi.restoreAllMocks()
    vi.unstubAllGlobals()
  })

  it('R2-1 4 单全 pay → 一键按钮金额/点击请求/二维码/轮询重载/防重复提交', async () => {
    const state = stubApi()
    await renderBatchPage('/batch-payment?order_ids=o1,o2,o3,o4')
    const button = await screen.findByTestId('batch-pay-all', {}, { timeout: 5000 })
    const buttonText = button.textContent || ''
    const hasButton = buttonText.includes('一键支付全部') && buttonText.includes('（4单）')
    const amountOk = buttonText.includes('¥21960.00')

    // 连续两次点击只发 1 次 prepay。
    fireEvent.click(button)
    fireEvent.click(button)
    await waitFor(() => expect(state.prepayCalls.length).toBeGreaterThanOrEqual(1), { timeout: 5000 })
    await new Promise((resolve) => setTimeout(resolve, 80))
    const prepayCalls = state.prepayCalls
    const call = prepayCalls[0]
    const ids = Array.isArray(call?.body?.order_ids) ? call.body.order_ids : []
    const bodyOk = call?.body?.order_type === 'rent' && ids.length === 4
      && ids[0] === 'o1' && ids[1] === 'o2' && ids[2] === 'o3' && ids[3] === 'o4'
    const headerH5 = call?.platformHeader === 'h5'

    await waitFor(() => expect(document.querySelector('[data-testid="pay-qr-overlay"]')).toBeTruthy(), { timeout: 5000 })
    const qrOverlay = (document.body.textContent || '').includes('微信扫码支付')
      && (document.body.textContent || '').includes('取消支付')

    // 放行查单 → paid=true → 浮层关闭 + 重载订单 → 全部订单已支付。
    state.paid = true
    state.resolveQuery()
    await waitFor(() => {
      expect(document.body.textContent || '').includes('全部订单已支付')
    }, { timeout: 5000 })
    const paidReload = state.detailCalls >= 8
    const allPaid = document.querySelector('[data-testid="batch-complete"]') !== null
      && document.querySelector('[data-testid="batch-pay-all"]') === null

    expect(hasButton).toBe(true)
    expect(amountOk).toBe(true)
    expect(ids.length).toBe(4)
    expect(bodyOk).toBe(true)
    expect(headerH5).toBe(true)
    expect(qrOverlay).toBe(true)
    expect(paidReload).toBe(true)
    expect(allPaid).toBe(true)
    expect(prepayCalls.length).toBe(1)

    emit('H5_COMBINE_BUTTON=1')
    emit(`H5_COMBINE_AMOUNT_OK=${amountOk ? 1 : 0}`)
    emit(`H5_COMBINE_PREPAY_IDS=${ids.length}`)
    emit(`H5_COMBINE_PREPAY_BODY_OK=${bodyOk ? 1 : 0}`)
    emit(`H5_COMBINE_HEADER_H5=${headerH5 ? 1 : 0}`)
    emit(`H5_COMBINE_QR_OVERLAY=${qrOverlay ? 1 : 0}`)
    emit(`H5_COMBINE_PAID_RELOAD=${paidReload ? 1 : 0}`)
    emit(`H5_COMBINE_ALL_PAID=${allPaid ? 1 : 0}`)
    emit(`H5_COMBINE_NO_DOUBLE_SUBMIT=${prepayCalls.length === 1 ? 1 : 0}`)
  })

  it('R2-2 2 pay + 2 assess → 不显示一键按钮 + 明确评测提示 + 逐行入口仍可达', async () => {
    const details = {
      ...BASE_DETAILS,
      o2: { ...BASE_DETAILS.o2, requires_assessment: true, credit_state: 'pending' },
      o4: { ...BASE_DETAILS.o4, requires_assessment: true, credit_state: '' },
    }
    stubApi({ details })
    await renderBatchPage('/batch-payment?order_ids=o1,o2,o3,o4')
    await waitFor(() => {
      expect(document.querySelectorAll('[data-testid="batch-order-row"]').length).toBe(4)
    }, { timeout: 5000 })
    const hint = await screen.findByTestId('batch-combine-hint', {}, { timeout: 5000 })
    const hintText = hint.textContent || ''
    const assessHint = hintText.includes('请先完成 2 单信用评测')
      && document.querySelector('[data-testid="batch-pay-all"]') === null
    const perRowOk = document.querySelectorAll('[data-testid="batch-order-action-pay"]').length === 2
      && document.querySelectorAll('[data-testid="batch-order-action-assess"]').length === 2

    expect(assessHint).toBe(true)
    expect(perRowOk).toBe(true)
    emit(`H5_COMBINE_ASSESS_HINT=${assessHint ? 1 : 0}`)
    emit(`H5_COMBINE_PER_ROW_OK=${perRowOk ? 1 : 0}`)
  })
})
