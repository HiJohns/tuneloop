// #3582 R4: gift-point entry is shown only for rent/renewal on both H5 and weapp,
// and disallowed payment types never submit a non-zero gift_used.
import { describe, it, expect, afterEach, beforeEach } from 'vitest'
import { render, cleanup, screen, waitFor, fireEvent } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { customerToken } from './mock-platform'

const emit = (name, value) => process.stdout.write(`${name}=${value}\n`)

const ORDER_ID = '7d2c8e5f-1a9b-4c3d-8e7f-2a4b6c8d9e0f'

const TYPES = ['rent', 'renewal', 'repair', 'repair_service', 'damage', 'payment_shortfall', 'loss']
const TOKEN_SUFFIX = {
  rent: 'RENT',
  renewal: 'RENEWAL',
  repair: 'REPAIR',
  repair_service: 'REPAIR_SERVICE',
  damage: 'DAMAGE',
  payment_shortfall: 'PAYMENT_SHORTFALL',
  loss: 'LOSS',
  membership: 'MEMBERSHIP',
}

const okJson = (payload) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => payload,
  text: async () => JSON.stringify(payload),
  clone() { return this },
})

const useCustomerToken = () => {
  window.localStorage.setItem('token', customerToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

function installPaymentStub(record = { prepayCalls: [] }) {
  const original = globalThis.fetch
  globalThis.fetch = async (input, init) => {
    const url = String(input)
    if (url.includes('/pay/calculate')) {
      return okJson({
        code: 20000,
        message: 'success',
        data: {
          type: 'rent',
          title: '支付确认',
          amount: 10000,
          details: {},
          wallet: { promo_points: 10000, max_gift_amount: 10000, max_gift_ratio: 1 },
        },
      })
    }
    if (url.includes('/credit-status')) {
      return okJson({
        code: 20000,
        message: 'success',
        data: { requires_assessment: false, credit_state: 'approved' },
      })
    }
    if (url.includes('/pay/prepay')) {
      let body = {}
      try { body = JSON.parse(init?.body || '{}') } catch { body = {} }
      record.prepayCalls.push(body)
      return okJson({
        code: 20000,
        message: 'success',
        data: { success: true, data: { out_trade_no: 'gift3582', code_url: 'weixin://wxpay/bizpayurl?pr=3582' } },
      })
    }
    if (url.includes('/pay/query')) {
      return okJson({ code: 20000, message: 'success', data: { paid: false } })
    }
    return original(input, init)
  }
  return () => { globalThis.fetch = original }
}

const paymentSearch = (type) => type === 'membership'
  ? '?type=membership&amount=10000'
  : `?type=${type}&id=${ORDER_ID}`

async function renderH5(type) {
  const search = paymentSearch(type)
  window.history.replaceState({}, '', `/payment${search}`)
  const { default: Payment } = await import('../../src/pages/Payment')
  render(
    <MemoryRouter initialEntries={[`/payment${search}`]}>
      <Routes>
        <Route path="/payment" element={<Payment />} />
      </Routes>
    </MemoryRouter>
  )
  await waitFor(() => {
    expect(document.body.textContent || '').toMatch(/支付确认|会员入会费|补缴确认|支付数据不存在/)
  })
}

async function renderWeapp(type) {
  const search = paymentSearch(type)
  window.history.replaceState({}, '', `/weapp-payment${search}`)
  const { default: Payment } = await import('../../src/pages-weapp/payment/Payment')
  render(<Payment />)
  await waitFor(() => {
    expect(document.body.textContent || '').toMatch(/支付确认|会员入会费|补缴确认|支付数据不存在/)
  })
}

const giftEntryVisible = () => {
  const text = document.body.textContent || ''
  return text.includes('使用乐币') && !!document.querySelector('input[type="number"]')
}

describe('#3582 R4 gift entry types (H5 + weapp)', () => {
  beforeEach(() => { useCustomerToken() })
  afterEach(() => {
    cleanup()
    window.history.replaceState({}, '', '/')
  })

  it('H5 matrix + disallowed prepay gift_used=0', async () => {
    const results = {}
    for (const type of [...TYPES, 'membership']) {
      const restore = installPaymentStub()
      try {
        await renderH5(type)
        results[type] = giftEntryVisible() ? 1 : 0
      } finally {
        cleanup()
        restore()
      }
    }

    const record = { prepayCalls: [] }
    const restore = installPaymentStub(record)
    let disallowedGiftUsedZero = 0
    try {
      await renderH5('repair')
      const payButton = await screen.findByRole('button', { name: /微信支付 ¥100\.00/ })
      fireEvent.click(payButton)
      await waitFor(() => expect(record.prepayCalls.length).toBe(1))
      const body = record.prepayCalls[0] || {}
      disallowedGiftUsedZero = Number(body.gift_used) === 0 && body.order_type === 'repair' ? 1 : 0
    } finally {
      cleanup()
      restore()
    }

    for (const type of Object.keys(TOKEN_SUFFIX)) {
      emit(`H5_${TOKEN_SUFFIX[type]}_GIFT_ENTRY`, results[type] ?? 0)
    }
    emit('H5_DISALLOWED_GIFT_USED_ZERO', disallowedGiftUsedZero)

    const expected = {
      rent: 1, renewal: 1, repair: 0, repair_service: 0,
      damage: 0, payment_shortfall: 0, loss: 0, membership: 0,
    }
    for (const [type, want] of Object.entries(expected)) {
      expect(results[type], `H5 ${type} gift entry`).toBe(want)
    }
    expect(disallowedGiftUsedZero, 'repair prepay must submit gift_used=0').toBe(1)
  })

  it('weapp matrix', async () => {
    const results = {}
    for (const type of [...TYPES, 'membership']) {
      const restore = installPaymentStub()
      try {
        await renderWeapp(type)
        results[type] = giftEntryVisible() ? 1 : 0
      } finally {
        cleanup()
        restore()
      }
    }

    for (const type of Object.keys(TOKEN_SUFFIX)) {
      emit(`WEAPP_${TOKEN_SUFFIX[type]}_GIFT_ENTRY`, results[type] ?? 0)
    }

    const expected = {
      rent: 1, renewal: 1, repair: 0, repair_service: 0,
      damage: 0, payment_shortfall: 0, loss: 0, membership: 0,
    }
    for (const [type, want] of Object.entries(expected)) {
      expect(results[type], `weapp ${type} gift entry`).toBe(want)
    }
  })
})
