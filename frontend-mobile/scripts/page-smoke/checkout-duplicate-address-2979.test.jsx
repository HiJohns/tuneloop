// #2979 R4 / #3727 R7：weapp 副本（pages-weapp/Checkout）的重复地址渲染与交互证据。
//
// 与 H5 同一套判定（共享 AddressSelector + src/utils/addressFlow.mjs），但副本独立，必须单独证明：
//   - 409/40900 重复地址 → 弹窗文案「该地址已存在，已为您选中」；
//   - 弹窗（dialog.alert）**未确认前**不建单、也不提前选中（await 生效）；
//   - 确认后自动选中既有地址（内联显示当前地址摘要 + 修改），仍不建单；
//   - 按钮从「处理中...」恢复为「提交订单」。
import { describe, it, expect, afterEach, beforeEach, vi, afterAll } from 'vitest'
import { render, fireEvent, screen, waitFor, cleanup } from '@testing-library/react'
import { dialog } from '../../src/platform'
import { installFetchMock, customerToken } from './mock-platform'

const emit = (line) => process.stdout.write(`${line}\n`)
const observed = {}

const jsonResponse = (payload, status = 200) => ({
  ok: status < 400,
  status,
  headers: { get: () => 'application/json' },
  json: async () => payload,
  text: async () => JSON.stringify(payload),
  clone() { return this },
})

const existingAddress = () => ({
  id: 'addr-1',
  recipient_name: '张三',
  phone: '13800000000',
  province: '北京市',
  city: '东城区',
  district: '',
  detail: '某路1号',
  is_default: false,
})

function stubApi({ onAddressPost, addressList = [] } = {}) {
  const calls = []
  const baseFetch = global.fetch
  const fetchMock = vi.fn(async (input, init = {}) => {
    const url = String(input)
    const method = String(init.method || 'GET').toUpperCase()
    calls.push({ url, method })
    if (url.includes('/user/addresses')) {
      if (method === 'POST') return onAddressPost ? onAddressPost() : jsonResponse({ code: 20000, data: { id: 'addr-new' } })
      if (method === 'GET') {
        const list = typeof addressList === 'function' ? addressList() : addressList
        return jsonResponse({ code: 20000, data: { list } })
      }
    }
    if (url.includes('/user/orders') && method === 'POST') {
      return jsonResponse({ code: 20000, data: { order_id: 'order-1', requires_assessment: false } })
    }
    return baseFetch(input, init)
  })
  vi.stubGlobal('fetch', fetchMock)
  return {
    calls,
    postCount: (fragment) => calls.filter(c => c.method === 'POST' && c.url.includes(fragment)).length,
  }
}

async function renderWeappCheckout() {
  window.history.replaceState({}, '', '/checkout?id=inst-1')
  const { default: Page } = await import('../../src/pages-weapp/Checkout')
  const view = render(<Page />)
  await waitFor(() => expect(screen.getByText('选择收货地址')).toBeTruthy(), { timeout: 5000 })
  return view
}

const fillAddress = async () => {
  fireEvent.change(screen.getByPlaceholderText('姓名'), { target: { value: '张三' } })
  fireEvent.change(screen.getByPlaceholderText('手机号'), { target: { value: '13800000000' } })
  const selects = () => Array.from(document.querySelectorAll('[data-testid="address-selector-modal"] select'))
  fireEvent.change(selects()[0], { target: { value: '北京市' } })
  await waitFor(() => expect(selects()[1].options.length).toBeGreaterThan(1), { timeout: 5000 })
  fireEvent.change(selects()[1], { target: { value: '东城区' } })
  fireEvent.change(screen.getByPlaceholderText('详细地址'), { target: { value: '某路1号' } })
}

const payButton = () => {
  const btns = Array.from(document.querySelectorAll('button'))
  const target = btns.find(b => String(b.textContent || '').includes('提交订单'))
  if (!target) throw new Error('BUTTONS=' + btns.map(b => JSON.stringify(b.textContent)).join('|'))
  return target
}

describe('#2979 weapp 下单页重复地址：提示、等待确认、自动选中、不建单', () => {
  beforeEach(() => {
    installFetchMock()
    window.localStorage.setItem('token', customerToken())
  })
  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
    vi.unstubAllGlobals()
  })
  afterAll(() => {
    emit(`WEAPP_409_ALERT_TEXT=${observed.alertText ? 1 : 0}`)
    emit(`WEAPP_409_ALERT_AWAITED=${observed.alertAwaited ? 1 : 0}`)
    emit(`WEAPP_409_NO_ORDER=${observed.noOrder ? 1 : 0}`)
    emit(`WEAPP_409_SELECTED=${observed.selected ? 1 : 0}`)
    emit(`WEAPP_409_BUTTON_RESTORED=${observed.buttonRestored ? 1 : 0}`)
  })

  it('409/40900（带 data.address_id）→ 弹窗等待确认 → 自动选中 → 不建单', async () => {
    const existing = existingAddress()
    const api = stubApi({
      addressList: [existing],
      onAddressPost: () => jsonResponse({
        code: 40900,
        message: '该收货地址已存在',
        data: { address_id: existing.id, address: existing },
      }, 409),
    })

    await renderWeappCheckout()
    fireEvent.click(screen.getByText('选择收货地址'))
    await waitFor(() => expect(screen.getByText('+ 新增地址')).toBeTruthy(), { timeout: 5000 })
    fireEvent.click(screen.getByText('+ 新增地址'))
    await waitFor(() => expect(screen.getByPlaceholderText('姓名')).toBeTruthy(), { timeout: 5000 })
    await fillAddress()

    const alertTexts = []
    let resolveAlert = null
    vi.spyOn(dialog, 'alert').mockImplementation((msg) => {
      alertTexts.push(String(msg))
      return new Promise((resolve) => { resolveAlert = resolve })
    })

    fireEvent.click(screen.getByText('保存地址'))

    await waitFor(() => expect(alertTexts.length).toBe(1), { timeout: 5000 })
    observed.alertText = alertTexts[0] === '该地址已存在，已为您选中'

    // 弹窗未确认：不得建单，也不得提前把表单换成已选地址
    await new Promise((resolve) => { setTimeout(resolve, 50) })
    const noOrderWhilePending = api.postCount('/user/orders') === 0
    const stillEditingAddress = Boolean(screen.queryByPlaceholderText('姓名'))
    expect(stillEditingAddress).toBe(true)

    // 用户点「确定」→ 弹窗 Promise resolve → 自动选中既有地址
    resolveAlert()
    await waitFor(() => expect(screen.queryByText('修改')).toBeTruthy(), { timeout: 5000 })

    observed.alertAwaited = noOrderWhilePending && Boolean(screen.queryByText('修改'))
    observed.noOrder = api.postCount('/user/orders') === 0
    observed.selected = Boolean(screen.queryByText('修改')) &&
      (document.body.textContent || '').includes('某路1号') &&
      !screen.queryByPlaceholderText('姓名')
    observed.buttonRestored = String(payButton().textContent || '') === '提交订单'

    expect(api.postCount('/user/addresses')).toBe(1)
    expect(observed.alertText).toBe(true)
    expect(observed.alertAwaited).toBe(true)
    expect(observed.noOrder).toBe(true)
    expect(observed.selected).toBe(true)
    expect(observed.buttonRestored).toBe(true)
  })
})
