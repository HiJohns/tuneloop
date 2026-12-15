// #3400 R3/R4: H5 会员费支付页（`/payment?type=membership&amount=<分>`）。
//
// 断言的用户契约（Accepted Plan #3400 §1.2 + R3/R4 合同行）：
//   R3 正向：装载「会员入会费」+「VIP 会员注册」+ 合计 ¥99.00；**不请求** `/pay/calculate`
//            （后端不支持该 type）；点「微信支付」提交 `order_type=membership`、空 `order_id`、
//            `amount=99`（元）；`code_url` 回来后渲染二维码浮层「微信扫码支付」。
//   R4 终止态：缺 `amount` / `amount=0` / 小数 `amount=99.5` 一律「支付数据不存在」，
//            且不请求 `/pay/calculate`、不渲染支付按钮。
//
// 证据 token 走 process.stdout（page-smoke 的 setup 已 mock console.log）；token 唯一源是
// 计划合同，verify-3400.sh r3/r4 只做 grep。
import { describe, it, expect, beforeEach, afterEach } from 'vitest'
import { render, cleanup, fireEvent, waitFor } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { customerToken } from './mock-platform'

const emit = (token, value) => process.stdout.write(`${token}=${value}\n`)

const okJson = (payload) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => payload,
  text: async () => JSON.stringify(payload),
  clone() { return this },
})

// instrumentFetch：记录 /pay/calculate 次数与 /pay/prepay 请求体，prepay 返回 Native code_url。
const instrumentFetch = () => {
  const original = globalThis.fetch
  const record = { calculate: 0, prepay: [], query: 0 }
  globalThis.fetch = async (input, init) => {
    const url = String(input)
    if (url.includes('/pay/calculate')) {
      record.calculate += 1
      return okJson({ code: 40002, message: '不支持的计算类型，请检查后重试' })
    }
    if (url.includes('/pay/prepay')) {
      try { record.prepay.push(JSON.parse(init?.body || '{}')) } catch { record.prepay.push({}) }
      return okJson({
        code: 20000,
        data: {
          success: true,
          data: { out_trade_no: 'mem3400', code_url: 'weixin://wxpay/bizpayurl?pr=mock' },
        },
      })
    }
    if (url.includes('/pay/query')) {
      record.query += 1
      return okJson({ code: 20000, data: { paid: false } })
    }
    return original(input, init)
  }
  return { record, restore: () => { globalThis.fetch = original } }
}

const useCustomerToken = () => {
  window.localStorage.setItem('token', customerToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const renderPayment = async (search) => {
  window.history.replaceState({}, '', `/payment${search}`)
  const { default: Payment } = await import('../../src/pages/Payment')
  render(
    <MemoryRouter initialEntries={[`/payment${search}`]}>
      <Routes>
        <Route path="/payment" element={<Payment />} />
      </Routes>
    </MemoryRouter>
  )
}

const bodyText = () => document.body.textContent || ''

const hasPayButton = () => Array.from(document.querySelectorAll('button'))
  .some(b => (b.textContent || '').includes('微信支付'))

// details 区块「合计」行的分值（formatCents(9900) → "99.00"）。
const totalCents = () => {
  const labels = Array.from(document.querySelectorAll('span'))
    .filter(el => (el.textContent || '').trim() === '合计')
  const leaf = labels[labels.length - 1]
  if (!leaf) return -1
  const row = leaf.parentElement
  const valueEl = Array.from(row.querySelectorAll('span')).find(el => (el.textContent || '').includes('¥'))
  const m = (valueEl?.textContent || '').match(/¥([0-9]+\.[0-9]{2})/)
  return m ? Math.round(Number(m[1]) * 100) : -1
}

describe('M3400P 会员费支付页正向（#3400 R3）', () => {
  beforeEach(() => { useCustomerToken() })
  afterEach(() => { cleanup() })

  it('M3400P-1 装载会员入会费明细 + 不请求 calculate + 提交 membership prepay + 二维码浮层', async () => {
    const { record, restore } = instrumentFetch()
    try {
      await renderPayment('?type=membership&amount=9900')
      await waitFor(() => expect(bodyText()).toContain('会员入会费'))
      const text = bodyText()
      const titleOk = text.includes('会员入会费')
      const itemOk = text.includes('VIP 会员注册')
      const cents = totalCents()

      const payButton = Array.from(document.querySelectorAll('button'))
        .find(b => (b.textContent || '').includes('微信支付'))
      expect(payButton, '会员费页必须渲染可点击的「微信支付」按钮').toBeTruthy()
      fireEvent.click(payButton)

      await waitFor(() => expect(record.prepay.length).toBe(1))
      const prepay = record.prepay[0]

      await waitFor(() => expect(bodyText()).toContain('微信扫码支付'))

      emit('M3400_RENDER_TITLE', titleOk ? 1 : 0)
      emit('M3400_RENDER_ITEM', itemOk ? 1 : 0)
      emit('M3400_RENDER_TOTAL_CENTS', cents)
      emit('M3400_CALCULATE_CALLS', record.calculate)
      emit('M3400_PREPAY_ORDER_TYPE_MEMBERSHIP', prepay.order_type === 'membership' ? 1 : 0)
      emit('M3400_PREPAY_ORDER_ID_EMPTY', prepay.order_id === '' ? 1 : 0)
      emit('M3400_PREPAY_AMOUNT_YUAN', Number(prepay.amount))
      emit('M3400_PREPAY_QR_OVERLAY', bodyText().includes('微信扫码支付') ? 1 : 0)

      expect(titleOk, '标题必须是「会员入会费」').toBe(true)
      expect(itemOk, '明细必须含「VIP 会员注册」').toBe(true)
      expect(cents, '合计必须是 9900 分（¥99.00）').toBe(9900)
      expect(record.calculate, '会员费页不得请求 /pay/calculate（后端不支持该 type）').toBe(0)
      expect(prepay.order_type, 'prepay order_type 必须是 membership').toBe('membership')
      expect(prepay.order_id, 'membership prepay 的 order_id 必须为空串').toBe('')
      expect(Number(prepay.amount), 'prepay amount 必须是 99 元（分/100）').toBe(99)
      expect(bodyText(), 'code_url 回来后必须渲染二维码浮层').toContain('微信扫码支付')
    } finally {
      restore()
    }
  })
})

describe('M3400N 会员费支付页终止态（#3400 R4）', () => {
  beforeEach(() => { useCustomerToken() })
  afterEach(() => { cleanup() })

  const renderTerminal = async (search) => {
    const { record, restore } = instrumentFetch()
    try {
      await renderPayment(search)
      await waitFor(() => expect(bodyText()).toContain('支付数据不存在'))
      return {
        terminal: bodyText().includes('支付数据不存在'),
        payButton: hasPayButton(),
        calculate: record.calculate,
      }
    } finally {
      restore()
    }
  }

  it('M3400N-1 缺 amount / amount=0 / amount=99.5 一律终止态且不请求 calculate', async () => {
    const missing = await renderTerminal('?type=membership')
    cleanup()
    const zero = await renderTerminal('?type=membership&amount=0')
    cleanup()
    const fraction = await renderTerminal('?type=membership&amount=99.5')

    const calculateTotal = missing.calculate + zero.calculate + fraction.calculate
    emit('M3400_TERMINAL_MISSING', missing.terminal && !missing.payButton ? 1 : 0)
    emit('M3400_TERMINAL_ZERO', zero.terminal && !zero.payButton ? 1 : 0)
    emit('M3400_TERMINAL_FRACTION', fraction.terminal && !fraction.payButton ? 1 : 0)
    emit('M3400_CALCULATE_CALLS_NEG', calculateTotal)

    expect(missing.terminal, '缺 amount 必须落终止态').toBe(true)
    expect(zero.terminal, 'amount=0 必须落终止态').toBe(true)
    expect(fraction.terminal, '小数 amount 必须落终止态（拒绝非整数分）').toBe(true)
    expect(missing.payButton || zero.payButton || fraction.payButton, '终止态不得渲染支付按钮').toBe(false)
    expect(calculateTotal, '终止态不得请求 /pay/calculate').toBe(0)
  })
})
