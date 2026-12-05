// #3072：评测页「支付截止」提示的可见性回归（真实渲染，不是源码 grep）。
//
// 现场（修复前）：提示条只看 `credit?.payment_deadline`，而该字段在建单时写入、
// 支付成功后并不清空 → `credit_state=approved` 的顾客仍看到
// 「请在 HH:MM（约 N 分钟）前完成信用评测与支付，超时订单将自动取消」，
// 误以为还要评测、且订单会取消。
//
// 本文件用 jsdom + `render(` / `screen` 覆盖 5 个 fixture：
//   pending/                 → 提示条仍显示（正向不回归）
//   settled/approved         → 无倒计时，但保留「评测通过」+「返回继续支付」
//   settled/rejected         → 无倒计时
//   settled/expired          → 无倒计时
//   settled/no-assessment    → 无倒计时，仍显示「本单无需信用评测」
//
// token 供 `scripts/verify-3072.sh r2|r3` 采集（先写 token 再断言：用例失败时 token 仍可判读）。
import { describe, it, expect, vi, afterEach, beforeEach } from 'vitest'
import { render, cleanup, screen, waitFor } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'

const orderId = 'o3072'
const FATAL = /TypeError|ReferenceError|is not a function|The above error occurred|Cannot read propert/i

const out = (line) => process.stdout.write(`${line}\n`)

// 截止时间必须非空且未过期：否则「修前也不显示」，测试没有鉴别力。
const deadline = () => new Date(Date.now() + 10 * 60 * 1000).toISOString()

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
    service_order_no: 's-3072',
    mock: false,
    requires_assessment: true,
    credit_package: 'pkg-3072',
    order_status: 'reserved',
    payment_deadline: deadline(),
    credit_package_expire_at: null,
    ...over,
  },
})

async function renderPage(payload) {
  globalThis.fetch = async (url, options) => {
    const u = String(url)
    if (u.includes('/credit-status')) return jsonResp(payload)
    if (u.includes('/credit-assessment') && (options?.method || 'GET') === 'POST') {
      // 过期态会补建评测：桩返回同一载荷，页面仍停在 expired。
      return jsonResp(payload)
    }
    throw new Error(`unexpected fetch: ${u}`)
  }
  const url = `/credit-assessment?order_id=${orderId}`
  window.history.replaceState({}, '', url)
  const { default: Page } = await import('../../src/pages/CreditAssessment')
  render(
    <MemoryRouter initialEntries={[url]}>
      <Routes>
        <Route path="/credit-assessment" element={<Page />} />
      </Routes>
    </MemoryRouter>
  )
  await waitFor(() => expect(screen.queryByText('加载中...')).toBeNull())
}

function bodyText() {
  return document.body.textContent || ''
}

let renderErrors = []
let errorSpy

beforeEach(() => {
  renderErrors = []
  errorSpy = vi.spyOn(console, 'error').mockImplementation((...args) => {
    const text = args.map((a) => (a && a.stack) || String(a)).join(' ')
    if (FATAL.test(text)) renderErrors.push(text)
  })
})

afterEach(() => {
  cleanup()
  if (errorSpy) errorSpy.mockRestore()
})

describe('pending/deadline hint still shows while assessment is running (#3072)', () => {
  it('pending: banner and cancellation warning are rendered', async () => {
    await renderPage(creditPayload({ credit_state: 'pending' }))
    const body = bodyText()
    const banner = body.includes('超时订单将自动取消') ? 1 : 0
    const cancelText = body.includes('前完成信用评测与支付') ? 1 : 0
    out(`HINT_PENDING_BANNER=${banner}`)
    out(`HINT_PENDING_CANCEL_TEXT=${cancelText}`)

    expect(banner, 'pending 时截止提示必须继续显示（正向不回归）').toBe(1)
    expect(cancelText, 'pending 时「完成信用评测与支付」文案必须继续显示').toBe(1)
    expect(renderErrors, renderErrors.join('\n')).toHaveLength(0)
  })
})

describe('settled/approved: no countdown, payment exit kept (#3072)', () => {
  it('approved: issue negative — no cancellation warning, keeps 返回继续支付', async () => {
    await renderPage(creditPayload({ credit_state: 'approved' }))
    const body = bodyText()
    const banner = body.includes('超时订单将自动取消') ? 1 : 0
    const cancelText = body.includes('前完成信用评测与支付') ? 1 : 0
    const payCta = body.includes('返回继续支付') ? 1 : 0
    out(`HINT_APPROVED_BANNER=${banner}`)
    out(`HINT_APPROVED_CANCEL_TEXT=${cancelText}`)
    out(`HINT_APPROVED_PAY_CTA=${payCta}`)

    expect(banner, '评测通过后不得再出现「超时订单将自动取消」').toBe(0)
    expect(cancelText, '评测通过后不得再出现「完成信用评测与支付」').toBe(0)
    expect(body, '评测通过状态行必须保留').toContain('评测通过')
    expect(payCta, 'approved 必须保留「返回继续支付」出口').toBe(1)
    expect(renderErrors, renderErrors.join('\n')).toHaveLength(0)
  })
})

describe('settled/rejected: no countdown (#3072)', () => {
  it('rejected: no countdown banner', async () => {
    await renderPage(creditPayload({ credit_state: 'rejected' }))
    const body = bodyText()
    const banner = body.includes('超时订单将自动取消') ? 1 : 0
    out(`HINT_REJECTED_BANNER=${banner}`)

    expect(banner, '驳回后不得再出现倒计时').toBe(0)
    expect(body, '驳回原因仍必须展示').toContain('信用评测未通过')
    expect(renderErrors, renderErrors.join('\n')).toHaveLength(0)
  })
})

describe('settled/expired: no countdown (#3072)', () => {
  it('expired: no countdown banner', async () => {
    await renderPage(creditPayload({ credit_state: 'expired' }))
    const body = bodyText()
    const banner = body.includes('超时订单将自动取消') ? 1 : 0
    out(`HINT_EXPIRED_BANNER=${banner}`)

    expect(banner, '过期后不得再出现倒计时').toBe(0)
    expect(renderErrors, renderErrors.join('\n')).toHaveLength(0)
  })
})

describe('settled/no-assessment: legacy order shows no countdown (#3072)', () => {
  it('requires_assessment=false: no countdown, keeps 本单无需信用评测', async () => {
    await renderPage(creditPayload({
      deposit_credit_path: '',
      credit_state: '',
      risk_amount_cents: 0,
      service_order_no: '',
      requires_assessment: false,
      credit_package: '',
    }))
    const body = bodyText()
    const banner = body.includes('超时订单将自动取消') ? 1 : 0
    out(`HINT_NOASSESS_BANNER=${banner}`)

    expect(banner, '历史「无需评测」单不得出现倒计时（否则与「无需评测」自相矛盾）').toBe(0)
    expect(body).toContain('本单无需信用评测')
    expect(renderErrors, renderErrors.join('\n')).toHaveLength(0)
  })
})
