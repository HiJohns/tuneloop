// #3172 R3: 支付页「微信信用评测」入口按 credit_assessment.enabled 隐藏（两端真实渲染）。
// 停用：区块不渲染 + 支付按钮可点；启用/缺 key：区块可见且按钮拦截（对照组）。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, waitFor } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { installFetchMock, customerToken } from './mock-platform'
import { fixtures } from './fixtures'

const emit = (token) => process.stdout.write(`${token}\n`)

const json = (body, status = 200) => ({
  ok: status < 400,
  status,
  headers: { get: () => 'application/json' },
  json: async () => body,
  text: async () => JSON.stringify(body),
  clone() { return this },
})

const setConfig = (config) => {
  if (config === undefined) window.localStorage.removeItem('app_config')
  else window.localStorage.setItem('app_config', JSON.stringify(config))
}

function stubPaymentApi({ calculateCode = 20000 } = {}) {
  installFetchMock()
  const baseFetch = globalThis.fetch
  vi.stubGlobal('fetch', vi.fn(async (input, init) => {
    const url = String(input)
    if (url.includes('/pay/calculate')) {
      if (calculateCode === 40320) {
        return json({ code: 40320, message: '支付分档位未通过信用评测', data: null })
      }
      return json({ code: 20000, message: 'success', data: fixtures.payment })
    }
    if (url.includes('/credit-status')) {
      return json({
        code: 20000,
        message: 'success',
        data: {
          order_id: 'o-3172',
          requires_assessment: true,
          credit_state: 'pending',
          deposit_tier: 'full',
          risk_amount_cents: 100000,
        },
      })
    }
    return baseFetch(input, init)
  }))
}

async function renderH5() {
  window.history.replaceState({}, '', '/payment?type=rent&id=o-3172')
  const { default: Page } = await import('../../src/pages/Payment')
  render(
    <MemoryRouter initialEntries={['/payment?type=rent&id=o-3172']}>
      <Routes>
        <Route path="/payment" element={<Page />} />
      </Routes>
    </MemoryRouter>,
  )
  await waitFor(() => expect(document.body.textContent).not.toContain('加载中...'))
  await waitFor(() => expect(document.body.textContent).toMatch(/微信支付 ¥|请先完成微信信用评测|支付数据不存在/))
}

function h5PayButton() {
  return Array.from(document.querySelectorAll('button'))
    .find(b => /微信支付 ¥|请先完成微信信用评测/.test(b.textContent || ''))
}

async function renderWeapp() {
  window.history.replaceState({}, '', '/weapp-payment?type=rent&id=o-3172')
  const { default: Page } = await import('../../src/pages-weapp/payment/Payment')
  render(<Page />)
  await waitFor(() => expect(document.body.textContent).not.toContain('加载中...'))
  await waitFor(() => expect(document.body.textContent).toMatch(/发起支付 ¥|请先完成微信信用评测|支付数据不存在/))
}

function weappPayControl() {
  return Array.from(document.querySelectorAll('div')).find((el) => {
    const text = (el.textContent || '').trim()
    const isPay = text.startsWith('发起支付 ¥') || text === '请先完成微信信用评测'
    return isPay && el.style && el.style.opacity !== ''
  })
}

describe('#3172 R3 支付页评测入口能力位（隐藏 + 对照组）', () => {
  beforeEach(() => {
    window.localStorage.setItem('token', customerToken())
    window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
  })
  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
    vi.unstubAllGlobals()
  })

  it('R3-1 weapp 停用：区块缺席 + 支付按钮可点', async () => {
    setConfig({ credit_assessment: { enabled: false } })
    stubPaymentApi()
    await renderWeapp()
    const text = document.body.textContent || ''
    const control = weappPayControl()
    const enabled = !!control && control.style.opacity !== '0.6' && !text.includes('请先完成微信信用评测')
    expect(text).not.toContain('微信信用评测')
    expect(enabled).toBe(true)
    emit('WEAPP_BLOCK_ABSENT=1')
    emit('WEAPP_PAY_ENABLED=1')
  })

  it('R3-2 weapp 启用：区块可见 + 支付按钮拦截（对照组）', async () => {
    setConfig({ credit_assessment: { enabled: true } })
    stubPaymentApi()
    await renderWeapp()
    await waitFor(() => expect(document.body.textContent).toContain('微信信用评测'))
    const text = document.body.textContent || ''
    const control = weappPayControl()
    expect(control && control.style.opacity === '0.6').toBe(true)
    expect(text).toContain('请先完成微信信用评测')
    emit('WEAPP_BLOCK_PRESENT=1')
  })

  it('R3-3 weapp 停用 + /pay/calculate 40320：入口不复活', async () => {
    setConfig({ credit_assessment: { enabled: false } })
    stubPaymentApi({ calculateCode: 40320 })
    await renderWeapp()
    await waitFor(() => expect(document.body.textContent).toContain('支付数据不存在'))
    expect(document.body.textContent || '').not.toContain('微信信用评测')
    emit('WEAPP_40320_BLOCK_ABSENT=1')
  })

  it('R3-4 weapp 缺 key：按启用处理（区块可见）', async () => {
    setConfig({})
    stubPaymentApi()
    await renderWeapp()
    await waitFor(() => expect(document.body.textContent).toContain('微信信用评测'))
    expect(document.body.textContent || '').toContain('微信信用评测')
    emit('WEAPP_DEFAULT_BLOCK_PRESENT=1')
  })

  it('R3-5 H5 停用：区块缺席 + 支付按钮可点', async () => {
    setConfig({ credit_assessment: { enabled: false } })
    stubPaymentApi()
    await renderH5()
    const text = document.body.textContent || ''
    const button = h5PayButton()
    expect(text).not.toContain('微信信用评测')
    expect(button && !button.disabled).toBe(true)
    emit('H5_BLOCK_ABSENT=1')
    emit('H5_PAY_ENABLED=1')
  })

  it('R3-6 H5 启用：区块可见 + 支付按钮拦截（对照组）', async () => {
    setConfig({ credit_assessment: { enabled: true } })
    stubPaymentApi()
    await renderH5()
    await waitFor(() => expect(document.body.textContent).toContain('微信信用评测'))
    const button = h5PayButton()
    expect(button && button.disabled).toBe(true)
    expect(document.body.textContent || '').toContain('请先完成微信信用评测')
    emit('H5_BLOCK_PRESENT=1')
  })

  it('R3-7 H5 停用 + /pay/calculate 40320：入口不复活', async () => {
    setConfig({ credit_assessment: { enabled: false } })
    stubPaymentApi({ calculateCode: 40320 })
    await renderH5()
    await waitFor(() => expect(document.body.textContent).toContain('支付数据不存在'))
    expect(document.body.textContent || '').not.toContain('微信信用评测')
    emit('H5_40320_BLOCK_ABSENT=1')
  })

  it('R3-8 H5 缺 key：按启用处理（区块可见）', async () => {
    setConfig({})
    stubPaymentApi()
    await renderH5()
    await waitFor(() => expect(document.body.textContent).toContain('微信信用评测'))
    expect(document.body.textContent || '').toContain('微信信用评测')
    emit('H5_DEFAULT_BLOCK_PRESENT=1')
  })
})
