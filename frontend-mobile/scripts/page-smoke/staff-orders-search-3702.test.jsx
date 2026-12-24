// #3732：订单管理搜索框跨端输入/搜索语义 render 断言（翻转 #3702 的「搜索跳详情」旧期望）。
//
// R5（H5，env.isMiniProgram=false）：受控输入、点击「搜索」/Enter 触发带
//   order_prefix 的列表请求且不进入详情路由；空白输入不触发请求（负例）。
// R5（weapp，env.isMiniProgram=true）：受控输入、点击可见「搜索」按钮触发
//   order_prefix 列表请求且不调用 Taro.navigateTo；空白不触发（负例）。
//
// token（contract 唯一源 docs/evidence/3732/plan.md）：
//   H5_INPUT_ACCEPTS_TEXT / H5_BUTTON_SEARCH_REQUEST / H5_ENTER_SEARCH_REQUEST / H5_BLANK_NO_SEARCH
//   WEAPP_INPUT_ACCEPTS_TEXT / WEAPP_BUTTON_SEARCH_REQUEST / WEAPP_BLANK_NO_SEARCH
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

let restoreFetch = null

const installStub = () => {
  const requests = []
  const original = globalThis.fetch
  globalThis.fetch = vi.fn(async (input) => {
    const url = String(input)
    requests.push(url)
    if (url.includes('/warehouse/orders')) {
      return jsonResponse({ code: 20000, data: { list: [], total: 0 } })
    }
    return jsonResponse({ code: 20000, data: { list: [], total: 0 } })
  })
  restoreFetch = () => { globalThis.fetch = original }
  return { requests }
}

const orderRequests = (requests) => requests.filter((u) => u.includes('/warehouse/orders'))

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
})

afterEach(() => {
  cleanup()
  if (restoreFetch) {
    restoreFetch()
    restoreFetch = null
  }
  setMiniProgram(false)
  vi.restoreAllMocks()
})

describe('#3702 H5', () => {
  it('H5-1 输入框受控接受文本输入', async () => {
    setMiniProgram(false)
    installStub()
    renderOrders()
    const input = await waitForSearchInput()
    fireEvent.input(input, { target: { value: 'order-3702' } })
    await waitFor(() => expect(input.value).toBe('order-3702'), { timeout: 5000 })
    emit('H5_INPUT_ACCEPTS_TEXT=1')
  })

  it('H5-2 点击「搜索」按钮触发列表前缀请求且不进入详情路由', async () => {
    setMiniProgram(false)
    const { requests } = installStub()
    const view = renderOrders()
    const input = await waitForSearchInput()
    fireEvent.input(input, { target: { value: 'order-3702' } })
    await waitFor(() => expect(input.value).toBe('order-3702'), { timeout: 5000 })
    fireEvent.click(screen.getByText('搜索'))
    await waitFor(() => {
      expect(orderRequests(requests).some((u) => u.includes('order_prefix=order-3702'))).toBe(true)
    }, { timeout: 5000 })
    expect(view.container.querySelector('[data-testid="detail-probe"]')).toBeNull()
    expect(requests.some((u) => u.includes('/staff/orders/'))).toBe(false)
    emit('H5_BUTTON_SEARCH_REQUEST=1')
  })

  it('H5-3 按 Enter 触发列表前缀请求且不进入详情路由', async () => {
    setMiniProgram(false)
    const { requests } = installStub()
    const view = renderOrders()
    const input = await waitForSearchInput()
    fireEvent.input(input, { target: { value: 'order-3702' } })
    await waitFor(() => expect(input.value).toBe('order-3702'), { timeout: 5000 })
    fireEvent.keyDown(input, { key: 'Enter' })
    await waitFor(() => {
      expect(orderRequests(requests).some((u) => u.includes('order_prefix=order-3702'))).toBe(true)
    }, { timeout: 5000 })
    expect(view.container.querySelector('[data-testid="detail-probe"]')).toBeNull()
    emit('H5_ENTER_SEARCH_REQUEST=1')
  })

  it('H5-4 负例：空白输入点击搜索/Enter 不请求、不跳详情', async () => {
    setMiniProgram(false)
    const { requests } = installStub()
    const view = renderOrders()
    const input = await waitForSearchInput()
    await waitFor(() => {
      expect(orderRequests(requests).length).toBeGreaterThanOrEqual(1)
    }, { timeout: 5000 })
    const before = orderRequests(requests).length
    fireEvent.input(input, { target: { value: '   ' } })
    await waitFor(() => expect(input.value).toBe('   '), { timeout: 5000 })
    fireEvent.click(screen.getByText('搜索'))
    fireEvent.keyDown(input, { key: 'Enter' })
    await new Promise((resolve) => setTimeout(resolve, 100))
    expect(orderRequests(requests).length).toBe(before)
    expect(requests.some((u) => u.includes('order_prefix='))).toBe(false)
    expect(view.container.querySelector('[data-testid="detail-probe"]')).toBeNull()
    emit('H5_BLANK_NO_SEARCH=1')
  })
})

describe('#3702 WEAPP', () => {
  it('WEAPP-1 输入框受控接受文本输入', async () => {
    setMiniProgram(true)
    installStub()
    renderOrders()
    const input = await waitForSearchInput()
    fireEvent.input(input, { target: { value: 'order-3702' } })
    await waitFor(() => expect(input.value).toBe('order-3702'), { timeout: 5000 })
    emit('WEAPP_INPUT_ACCEPTS_TEXT=1')
  })

  it('WEAPP-2 点击可见「搜索」按钮触发列表前缀请求且不调用 Taro.navigateTo', async () => {
    setMiniProgram(true)
    const navigateTo = vi.spyOn(Taro, 'navigateTo').mockImplementation(() => {})
    const { requests } = installStub()
    const view = renderOrders()
    const input = await waitForSearchInput()
    fireEvent.input(input, { target: { value: 'order-3702' } })
    await waitFor(() => expect(input.value).toBe('order-3702'), { timeout: 5000 })
    fireEvent.click(screen.getByText('搜索'))
    await waitFor(() => {
      expect(orderRequests(requests).some((u) => u.includes('order_prefix=order-3702'))).toBe(true)
    }, { timeout: 5000 })
    await new Promise((resolve) => setTimeout(resolve, 50))
    expect(navigateTo).not.toHaveBeenCalled()
    expect(view.container.querySelector('[data-testid="detail-probe"]')).toBeNull()
    emit('WEAPP_BUTTON_SEARCH_REQUEST=1')
  })

  it('WEAPP-3 负例：空白输入不请求且不调用 Taro.navigateTo', async () => {
    setMiniProgram(true)
    const navigateTo = vi.spyOn(Taro, 'navigateTo').mockImplementation(() => {})
    const { requests } = installStub()
    renderOrders()
    const input = await waitForSearchInput()
    await waitFor(() => {
      expect(orderRequests(requests).length).toBeGreaterThanOrEqual(1)
    }, { timeout: 5000 })
    const before = orderRequests(requests).length
    fireEvent.input(input, { target: { value: '   ' } })
    await waitFor(() => expect(input.value).toBe('   '), { timeout: 5000 })
    fireEvent.click(screen.getByText('搜索'))
    await new Promise((resolve) => setTimeout(resolve, 100))
    expect(orderRequests(requests).length).toBe(before)
    expect(requests.some((u) => u.includes('order_prefix='))).toBe(false)
    expect(navigateTo).not.toHaveBeenCalled()
    emit('WEAPP_BLANK_NO_SEARCH=1')
  })
})
