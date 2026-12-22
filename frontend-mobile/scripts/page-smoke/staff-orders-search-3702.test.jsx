// #3702：订单管理搜索框跨端输入/提交 render 断言。
//
// R1（H5，env.isMiniProgram=false）：受控输入、点击「搜索」与 Enter 进入 H5 详情路由；
//   空白输入不跳转（负例）。
// R2（weapp，env.isMiniProgram=true）：受控输入、点击可见「搜索」按钮调用
//   Taro.navigateTo('/pages-weapp/order-detail/index?id=order-3702')；空白输入不调用（负例）。
//
// token（contract 唯一源 docs/evidence/3702/plan.md）：
//   H5_INPUT_ACCEPTS_TEXT / H5_BUTTON_SEARCH_NAV / H5_ENTER_SEARCH_NAV / H5_BLANK_NO_NAV
//   WEAPP_INPUT_ACCEPTS_TEXT / WEAPP_BUTTON_SEARCH_NAV / WEAPP_BLANK_NO_NAV
import { appendFileSync } from 'node:fs'
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, fireEvent, screen, waitFor, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useParams } from 'react-router-dom'
import Taro from '@tarojs/taro'

import StaffOrders from '../../src/pages/StaffOrders'
import { env } from '../../src/platform'
import { makeToken } from './mock-platform'

const emit = (line) => {
  process.stdout.write(`${line}\n`)
  const target = typeof process !== 'undefined' && process.env ? process.env.VERIFY_TOKEN_FILE : ''
  if (target) {
    try { appendFileSync(target, `${line}\n`) } catch { /* evidence mirror is best-effort */ }
  }
}

const jsonResponse = (payload, status = 200) => ({
  ok: status < 400,
  status,
  headers: { get: () => 'application/json' },
  json: async () => payload,
  text: async () => JSON.stringify(payload),
  clone() { return this },
})

const DetailProbe = () => {
  const { id } = useParams()
  return <div data-testid="detail-probe">{id}</div>
}

const setMiniProgram = (value) => {
  Object.defineProperty(env, 'isMiniProgram', {
    value,
    configurable: true,
    writable: true,
  })
}

let originalFetch = null

const installStub = () => {
  const original = globalThis.fetch
  globalThis.fetch = vi.fn(async (input) => {
    const url = String(input)
    if (url.includes('/warehouse/orders')) {
      return jsonResponse({ code: 20000, data: { list: [], total: 0 } })
    }
    return jsonResponse({ code: 20000, data: { list: [], total: 0 } })
  })
  originalFetch = original
}

const renderOrders = () => render(
  <MemoryRouter initialEntries={['/staff/orders']}>
    <Routes>
      <Route path="/staff/orders" element={<StaffOrders />} />
      <Route path="/staff/orders/:id" element={<DetailProbe />} />
    </Routes>
  </MemoryRouter>,
)

const waitForSearchInput = async () => {
  const input = await waitFor(() => screen.getByPlaceholderText('输入订单号搜索'), { timeout: 5000 })
  expect(input).toBeTruthy()
  return input
}

beforeEach(() => {
  window.localStorage.clear()
  window.localStorage.setItem('token', makeToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
  installStub()
})

afterEach(() => {
  cleanup()
  if (originalFetch) {
    globalThis.fetch = originalFetch
    originalFetch = null
  }
  setMiniProgram(false)
  vi.restoreAllMocks()
})

describe('#3702 H5', () => {
  it('H5-1 输入框受控接受文本输入', async () => {
    setMiniProgram(false)
    renderOrders()
    const input = await waitForSearchInput()
    fireEvent.input(input, { target: { value: 'order-3702' } })
    await waitFor(() => expect(input.value).toBe('order-3702'), { timeout: 5000 })
    emit('H5_INPUT_ACCEPTS_TEXT=1')
  })

  it('H5-2 点击「搜索」按钮进入 H5 订单详情路由', async () => {
    setMiniProgram(false)
    const view = renderOrders()
    const input = await waitForSearchInput()
    fireEvent.input(input, { target: { value: 'order-3702' } })
    await waitFor(() => expect(input.value).toBe('order-3702'), { timeout: 5000 })
    fireEvent.click(screen.getByText('搜索'))
    await waitFor(() => {
      const probe = view.container.querySelector('[data-testid="detail-probe"]')
      expect(probe).toBeTruthy()
      expect(probe.textContent).toBe('order-3702')
    }, { timeout: 5000 })
    emit('H5_BUTTON_SEARCH_NAV=1')
  })

  it('H5-3 按 Enter 进入 H5 订单详情路由', async () => {
    setMiniProgram(false)
    const view = renderOrders()
    const input = await waitForSearchInput()
    fireEvent.input(input, { target: { value: 'order-3702' } })
    await waitFor(() => expect(input.value).toBe('order-3702'), { timeout: 5000 })
    fireEvent.keyDown(input, { key: 'Enter' })
    await waitFor(() => {
      const probe = view.container.querySelector('[data-testid="detail-probe"]')
      expect(probe).toBeTruthy()
      expect(probe.textContent).toBe('order-3702')
    }, { timeout: 5000 })
    emit('H5_ENTER_SEARCH_NAV=1')
  })

  it('H5-4 负例：空白输入点击搜索/Enter 不跳转详情', async () => {
    setMiniProgram(false)
    const view = renderOrders()
    const input = await waitForSearchInput()
    fireEvent.input(input, { target: { value: '   ' } })
    await waitFor(() => expect(input.value).toBe('   '), { timeout: 5000 })
    fireEvent.click(screen.getByText('搜索'))
    fireEvent.keyDown(input, { key: 'Enter' })
    await waitFor(() => {
      expect(view.container.querySelector('[data-testid="detail-probe"]')).toBeNull()
      expect(screen.getByPlaceholderText('输入订单号搜索')).toBeTruthy()
    }, { timeout: 5000 })
    emit('H5_BLANK_NO_NAV=1')
  })
})

describe('#3702 WEAPP', () => {
  it('WEAPP-1 输入框受控接受文本输入', async () => {
    setMiniProgram(true)
    renderOrders()
    const input = await waitForSearchInput()
    fireEvent.input(input, { target: { value: 'order-3702' } })
    await waitFor(() => expect(input.value).toBe('order-3702'), { timeout: 5000 })
    emit('WEAPP_INPUT_ACCEPTS_TEXT=1')
  })

  it('WEAPP-2 点击可见「搜索」按钮调用 Taro.navigateTo 到 weapp 详情页', async () => {
    setMiniProgram(true)
    const navigateTo = vi.spyOn(Taro, 'navigateTo').mockImplementation(() => {})
    renderOrders()
    const input = await waitForSearchInput()
    fireEvent.input(input, { target: { value: 'order-3702' } })
    await waitFor(() => expect(input.value).toBe('order-3702'), { timeout: 5000 })
    fireEvent.click(screen.getByText('搜索'))
    await waitFor(() => {
      expect(navigateTo).toHaveBeenCalledWith({ url: '/pages-weapp/order-detail/index?id=order-3702' })
    }, { timeout: 5000 })
    emit('WEAPP_BUTTON_SEARCH_NAV=1')
  })

  it('WEAPP-3 负例：空白输入不调用 Taro.navigateTo', async () => {
    setMiniProgram(true)
    const navigateTo = vi.spyOn(Taro, 'navigateTo').mockImplementation(() => {})
    renderOrders()
    const input = await waitForSearchInput()
    fireEvent.input(input, { target: { value: '   ' } })
    await waitFor(() => expect(input.value).toBe('   '), { timeout: 5000 })
    fireEvent.click(screen.getByText('搜索'))
    await new Promise((resolve) => setTimeout(resolve, 50))
    expect(navigateTo).not.toHaveBeenCalled()
    emit('WEAPP_BLANK_NO_NAV=1')
  })
})
