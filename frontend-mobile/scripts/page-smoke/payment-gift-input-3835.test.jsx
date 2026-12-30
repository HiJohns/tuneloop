// #3835: H5 payment page "使用乐币" number input lacked explicit height/padding.
// Real jsdom render asserts inline style contract for gift and coupon inputs on
// both H5 and weapp payment pages, plus negative controls for old styles.
import { describe, it, expect, afterEach, beforeEach } from 'vitest'
import { render, cleanup, fireEvent, screen, waitFor } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { Input } from '@tarojs/components'
import { customerToken } from './mock-platform'

const emit = (name, value) => process.stdout.write(`${name}=${value}\n`)

const RENT_ID = '5b3e1d2f-9a8c-4f0e-b1d2-3c4e5f6a7b8c'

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

const installPaymentStub = () => {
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
          details: { pricing_breakdown: '{}', deposit: 0, shipping_fee: 0 },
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
    return original(input, init)
  }
  return () => { globalThis.fetch = original }
}

const styleContract = (el, { fontSize }) => {
  if (!el) return false
  const s = el.style
  return s.height === '38px'
    && s.padding === '8px 12px'
    && s.fontSize === fontSize
    && s.lineHeight === '20px'
    && s.boxSizing === 'border-box'
}

const consistent = (giftEl, couponEl) => {
  if (!giftEl || !couponEl) return false
  const fields = ['height', 'padding', 'fontSize', 'lineHeight', 'boxSizing']
  return fields.every((f) => giftEl.style[f] === couponEl.style[f])
}

describe('#3835 H5', () => {
  beforeEach(() => { useCustomerToken() })
  afterEach(() => {
    cleanup()
    window.history.replaceState({}, '', '/')
  })

  it('H5 支付确认页乐币输入框显式样式契约、与优惠码一致、可输入数值；旧样式负例判红', async () => {
    const restore = installPaymentStub()
    try {
      window.history.replaceState({}, '', `/payment?type=rent&id=${RENT_ID}`)
      const { default: Payment } = await import('../../src/pages/Payment')
      render(
        <MemoryRouter initialEntries={[`/payment?type=rent&id=${RENT_ID}`]}>
          <Routes>
            <Route path="/payment" element={<Payment />} />
          </Routes>
        </MemoryRouter>
      )

      const gift = await waitFor(() => {
        const el = document.querySelector('[data-testid="payment-gift-input"]')
        if (!el) throw new Error('H5 gift input not rendered')
        return el
      })
      const coupon = await waitFor(() => {
        const el = document.querySelector('[data-testid="payment-coupon-input"]')
        if (!el) throw new Error('H5 coupon input not rendered')
        return el
      })

      const giftStyleOk = styleContract(gift, { fontSize: '14px' }) && gift.style.textAlign === 'right'
      const couponStyleOk = styleContract(coupon, { fontSize: '14px' })
      const consistentOk = consistent(gift, coupon)
      emit('R1_H5_GIFT_INPUT_STYLE_CONTRACT', giftStyleOk && couponStyleOk ? 1 : 0)
      emit('R1_H5_GIFT_COUPON_CONSISTENT', consistentOk ? 1 : 0)
      expect(giftStyleOk, 'H5 gift input style contract').toBe(true)
      expect(couponStyleOk, 'H5 coupon input style contract').toBe(true)
      expect(consistentOk, 'H5 gift/coupon style consistency').toBe(true)

      fireEvent.change(gift, { target: { value: '12' } })
      const acceptsValue = gift.value === '12' && styleContract(gift, { fontSize: '14px' })
      emit('R1_H5_GIFT_INPUT_ACCEPTS_VALUE', acceptsValue ? 1 : 0)
      expect(gift.value, 'H5 gift input accepts value 12').toBe('12')
      expect(acceptsValue, 'H5 gift input style survives value change').toBe(true)
    } finally {
      restore()
      cleanup()
    }

    const { container } = render(
      <input
        type="number"
        className="flex-1 border border-zinc-200 rounded-lg px-2 py-1 text-right"
      />
    )
    const old = container.querySelector('input')
    const oldPasses = styleContract(old, { fontSize: '14px' })
    emit('R1_H5_NEGATIVE_OLD_STYLE_RED', oldPasses ? 0 : 1)
    expect(oldPasses, 'old class-only H5 input must fail style contract').toBe(false)
  })
})

describe('#3835 WEAPP', () => {
  beforeEach(() => { useCustomerToken() })
  afterEach(() => {
    cleanup()
    window.history.replaceState({}, '', '/')
  })

  it('weapp 支付页乐币输入框样式同步契约、与优惠码一致；旧内联样式负例判红', async () => {
    const restore = installPaymentStub()
    try {
      window.history.replaceState({}, '', `/weapp-payment?type=rent&id=${RENT_ID}`)
      const { default: Payment } = await import('../../src/pages-weapp/payment/Payment')
      render(
        <MemoryRouter initialEntries={[`/weapp-payment?type=rent&id=${RENT_ID}`]}>
          <Routes>
            <Route path="/weapp-payment" element={<Payment />} />
          </Routes>
        </MemoryRouter>
      )

      const gift = await waitFor(() => {
        const el = document.querySelector('[data-testid="payment-gift-input"]')
        if (!el) throw new Error('weapp gift input not rendered')
        return el
      })
      const coupon = await waitFor(() => {
        const el = document.querySelector('[data-testid="payment-coupon-input"]')
        if (!el) throw new Error('weapp coupon input not rendered')
        return el
      })

      const giftStyleOk = styleContract(gift, { fontSize: '13px' }) && gift.style.textAlign === 'right'
      const couponStyleOk = styleContract(coupon, { fontSize: '13px' })
      const consistentOk = consistent(gift, coupon)
      emit('R2_WEAPP_GIFT_INPUT_STYLE_CONTRACT', giftStyleOk && couponStyleOk ? 1 : 0)
      emit('R2_WEAPP_GIFT_COUPON_CONSISTENT', consistentOk ? 1 : 0)
      expect(giftStyleOk, 'weapp gift input style contract').toBe(true)
      expect(couponStyleOk, 'weapp coupon input style contract').toBe(true)
      expect(consistentOk, 'weapp gift/coupon style consistency').toBe(true)
    } finally {
      restore()
      cleanup()
    }

    const { container } = render(
      <Input
        type="number"
        data-testid="weapp-old-gift-input"
        style={{ flex: 1, border: '1px solid #e4e4e7', borderRadius: 8, padding: '6px 10px', fontSize: 13, textAlign: 'right' }}
      />
    )
    const old = container.querySelector('input')
    const oldPasses = styleContract(old, { fontSize: '13px' })
    emit('R2_WEAPP_NEGATIVE_OLD_STYLE_RED', oldPasses ? 0 : 1)
    expect(oldPasses, 'old weapp inline style must fail style contract').toBe(false)
  })
})
