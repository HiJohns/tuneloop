// #3172 R8: 评测停用期间若用户经历史链接进入评测页，40002 必须落到既有
// 「失败出口 → 返回订单/支付」路径（不改判定逻辑，仅验证可达可点）。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, waitFor, fireEvent } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation } from 'react-router-dom'
import { installFetchMock, customerToken } from './mock-platform'

const emit = (token) => process.stdout.write(`${token}\n`)

const json = (body, status = 200) => ({
  ok: status < 400,
  status,
  headers: { get: () => 'application/json' },
  json: async () => body,
  text: async () => JSON.stringify(body),
  clone() { return this },
})

function LocationProbe() {
  const loc = useLocation()
  return <div data-testid="loc">{`${loc.pathname}${loc.search}`}</div>
}

describe('#3172 R8 评测页停用兜底（40002 失败出口）', () => {
  beforeEach(() => {
    window.localStorage.setItem('token', customerToken())
    window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
  })
  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
    vi.unstubAllGlobals()
  })

  it('R8-1 40002 → 显示停用文案 + 返回订单出口可点', async () => {
    installFetchMock()
    const baseFetch = globalThis.fetch
    vi.stubGlobal('fetch', vi.fn(async (input, init = {}) => {
      const url = String(input)
      if (url.includes('/credit-status')) {
        return json({
          code: 20000,
          message: 'success',
          data: {
            order_id: 'o-3172',
            requires_assessment: true,
            credit_state: '',
            service_order_no: '',
            deposit_tier: 'full',
            risk_amount_cents: 100000,
            mock: false,
            credit_package: 'pkg-3172',
            order_status: 'reserved',
            payment_deadline: null,
          },
        })
      }
      if (url.includes('/orders/o-3172/credit-assessment')) {
        return json({ code: 40002, message: '信用评测已停用', data: null })
      }
      return baseFetch(input, init)
    }))

    window.history.replaceState({}, '', '/credit-assessment?order_id=o-3172')
    const { default: Page } = await import('../../src/pages/CreditAssessment')
    render(
      <MemoryRouter
        initialEntries={['/payment?type=rent&id=o-3172', '/credit-assessment?order_id=o-3172']}
        initialIndex={1}
      >
        <Routes>
          <Route path="/credit-assessment" element={<Page />} />
          <Route path="/payment" element={<LocationProbe />} />
        </Routes>
      </MemoryRouter>,
    )

    await waitFor(() => expect(document.body.textContent).toContain('信用评测已停用'))
    const button = Array.from(document.querySelectorAll('button'))
      .find(b => (b.textContent || '').includes('返回订单'))
    expect(button).toBeTruthy()
    emit('ASSESS_40002_TEXT=1')
    emit('ASSESS_40002_EXIT_PRESENT=1')

    fireEvent.click(button)
    await waitFor(() => {
      expect(document.querySelector('[data-testid="loc"]')?.textContent).toBe('/payment?type=rent&id=o-3172')
    })
    emit('ASSESS_40002_EXIT_CLICKABLE=1')
  })
})
