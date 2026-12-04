// #2980：信用评测页「零押金死路」回归（真实渲染，不是源码 grep）。
//
// 现场（修复前）：
//   - 评估金额恒 0 → 显示「—」；
//   - `requires_assessment=false`（历史零押金单）仍自动补建评测 → 40002 错误态；
//   - 底部只有 disabled「评测进行中」，错误态/无需评测态都没有出口。
//
// 本文件用 jsdom + `render(` / `screen` / `fireEvent.click` 覆盖四个 fixture，
// 并把机器可判定的 R4_* token 写入 `R4_TOKEN_FILE`（verify-2980.sh r4 采集）。
import { describe, it, expect, vi, afterEach, beforeEach } from 'vitest'
import { render, cleanup, screen, fireEvent, waitFor } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation } from 'react-router-dom'
import { writeFileSync } from 'node:fs'

// 让 H5 走「微信内浏览器」分支（canLaunch=true），否则评测页只能展示 disabled 占位。
// 必须在本文件首次 import 页面/平台模块之前设置（env.isWechatBrowser 在模块加载时求值）。
try {
  Object.defineProperty(window.navigator, 'userAgent', {
    value: 'Mozilla/5.0 (iPhone) MicroMessenger/8.0.0',
    configurable: true,
  })
} catch { /* 已只读时忽略：仍可用其余断言判定 */ }

const orderId = 'o2980'
const FATAL = /TypeError|ReferenceError|is not a function|The above error occurred|Cannot read propert/i

const jsonResp = (body, status = 200) => ({
  ok: status < 400,
  status,
  headers: { get: () => 'application/json' },
  json: async () => body,
  clone: async () => jsonResp(body, status),
})

const creditPayload = (over = {}) => ({
  code: 20000,
  data: {
    order_id: orderId,
    deposit_tier: 'zero',
    deposit_credit_path: 'payscore',
    credit_state: 'pending',
    risk_amount_cents: 100000,
    service_order_no: 's-2980',
    mock: false,
    requires_assessment: true,
    credit_package: 'pkg-2980',
    order_status: 'reserved',
    payment_deadline: null,
    credit_package_expire_at: null,
    ...over,
  },
})

function PaymentProbe() {
  const location = useLocation()
  return <div data-testid="payment-route">{`${location.pathname}${location.search}`}</div>
}

async function renderPage(url, fetchImpl) {
  globalThis.fetch = fetchImpl
  window.history.replaceState({}, '', url)
  const { default: Page } = await import('../../src/pages/CreditAssessment')
  render(
    <MemoryRouter initialEntries={[url]}>
      <Routes>
        <Route path="/credit-assessment" element={<Page />} />
        <Route path="/payment" element={<PaymentProbe />} />
      </Routes>
    </MemoryRouter>
  )
  await waitFor(() => expect(screen.queryByText('加载中...')).toBeNull())
}

const texts = {}
let renderErrors = []
let errorSpy
let notifiedTokens = false

let clickNavigated = 0

function record(key, value) {
  texts[key] = value
}

function emitTokens() {
  const lines = Object.entries(texts).map(([k, v]) => `${k}=${v}`)
  lines.push(`R4_RENDER_ERRORS=${renderErrors.length}`)
  lines.push('R4_OK=1')
  if (process.env.R4_TOKEN_FILE) {
    writeFileSync(process.env.R4_TOKEN_FILE, lines.join('\n') + '\n')
  }
  for (const line of lines) process.stdout.write(line + '\n')
  notifiedTokens = true
}

describe('credit assessment page — zero deposit exits (#2980)', () => {
  beforeEach(() => {
    renderErrors = []
    clickNavigated = 0
    errorSpy = vi.spyOn(console, 'error').mockImplementation((...args) => {
      const text = args.map((a) => (a && a.stack) || String(a)).join(' ')
      if (FATAL.test(text)) renderErrors.push(text)
    })
  })

  afterEach(() => {
    cleanup()
    if (errorSpy) errorSpy.mockRestore()
  })

  it('A: zero+pending shows the instrument price, never a dash, and no "return to payment"', async () => {
    await renderPage(`/credit-assessment?order_id=${orderId}`, async (url) => {
      const u = String(url)
      if (u.includes('/credit-status')) return jsonResp(creditPayload())
      throw new Error(`unexpected fetch: ${u}`)
    })

    await waitFor(() => expect(document.body.textContent).toContain('¥1000.00'))
    const body = document.body.textContent
    const amount = body.match(/¥[0-9,]+\.[0-9]{2}/)
    record('R4_AMOUNT', amount ? amount[0] : 'none')
    record('R4_DASH', body.includes('—') ? 1 : 0)
    record('R4_ZERO_PENDING_RETURNPAY', body.includes('返回继续支付') ? 1 : 0)
    record('R4_ZERO_PENDING_LAUNCH', body.includes('去微信完成评测') ? 1 : 0)

    expect(amount ? amount[0] : 'none').toBe('¥1000.00')
    expect(body, '金额不得回退为「—」').not.toContain('—')
    expect(body, 'pending 不得给出「返回继续支付」（二次死路）').not.toContain('返回继续支付')
    expect(body, 'pending 必须给出可点的拉起入口').toContain('去微信完成评测')
  })

  it('B: legacy requires_assessment=false shows the no-assessment terminal state and returns to payment', async () => {
    await renderPage(`/credit-assessment?order_id=${orderId}`, async (url) => {
      const u = String(url)
      if (u.includes('/credit-status')) {
        return jsonResp(creditPayload({
          deposit_credit_path: '',
          credit_state: '',
          risk_amount_cents: 0,
          service_order_no: '',
          requires_assessment: false,
          credit_package: '',
        }))
      }
      // 历史「无需评测」订单不得自动补建评测（否则 40002 把页面变成错误态）。
      throw new Error(`legacy order must not POST credit-assessment: ${u}`)
    })

    await waitFor(() => expect(document.body.textContent).toContain('本单无需信用评测'))
    const body = document.body.textContent
    record('R4_LEGACY_NOASSESS_TEXT', body.includes('本单无需信用评测') ? 1 : 0)
    record('R4_LEGACY_RETURNPAY', body.includes('返回继续支付') ? 1 : 0)

    expect(body).toContain('本单无需信用评测')
    expect(body).toContain('返回继续支付')

    fireEvent.click(screen.getByText('返回继续支付'))
    await waitFor(() => expect(screen.getByTestId('payment-route')).toBeTruthy())
    expect(screen.getByTestId('payment-route').textContent).toBe(`/payment?type=rent&id=${orderId}`)
    clickNavigated = 1
    record('R4_LEGACY_RETURN_CLICK', clickNavigated)
    expect(clickNavigated).toBe(1)
  })

  it('C: full+pending regression — never offers "return to payment"', async () => {
    await renderPage(`/credit-assessment?order_id=${orderId}`, async (url) => {
      const u = String(url)
      if (u.includes('/credit-status')) {
        return jsonResp(creditPayload({ deposit_tier: 'full', service_order_no: 's-full' }))
      }
      throw new Error(`unexpected fetch: ${u}`)
    })

    await waitFor(() => expect(document.body.textContent).toContain('¥1000.00'))
    const body = document.body.textContent
    record('R4_FULL_PENDING_RETURNPAY', body.includes('返回继续支付') ? 1 : 0)
    expect(body).not.toContain('返回继续支付')
  })

  it('D: assessment failure keeps a clickable 返回订单 exit', async () => {
    await renderPage(`/credit-assessment?order_id=${orderId}`, async (url, options) => {
      const u = String(url)
      if (u.includes('/credit-assessment') && (options?.method || 'GET') === 'POST') {
        return jsonResp({ code: 50200, message: '微信支付分服务不可用' }, 502)
      }
      if (u.includes('/credit-status')) {
        return jsonResp(creditPayload({ service_order_no: '' }))
      }
      throw new Error(`unexpected fetch: ${u}`)
    })

    await waitFor(() => expect(document.body.textContent).toContain('微信支付分服务不可用'))
    const body = document.body.textContent
    record('R4_ERROR_RETURN_ORDER', body.includes('返回订单') ? 1 : 0)
    expect(body, '发起评测失败必须给出「返回订单」出口').toContain('返回订单')
  })

  it('emits the R4 evidence tokens', () => {
    expect(notifiedTokens).toBe(false)
    expect(renderErrors, renderErrors.join('\n')).toHaveLength(0)
    expect(texts.R4_AMOUNT).toBe('¥1000.00')
    expect(texts.R4_DASH).toBe(0)
    expect(texts.R4_ZERO_PENDING_RETURNPAY).toBe(0)
    expect(texts.R4_ZERO_PENDING_LAUNCH).toBe(1)
    expect(texts.R4_LEGACY_NOASSESS_TEXT).toBe(1)
    expect(texts.R4_LEGACY_RETURNPAY).toBe(1)
    expect(texts.R4_LEGACY_RETURN_CLICK).toBe(1)
    expect(texts.R4_ERROR_RETURN_ORDER).toBe(1)
    expect(texts.R4_FULL_PENDING_RETURNPAY).toBe(0)
    emitTokens()
  })
})
