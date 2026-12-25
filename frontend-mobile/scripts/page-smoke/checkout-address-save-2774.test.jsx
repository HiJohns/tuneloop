// #2774 R2 / #2979 R3 / #3727 R7：H5 下单页共享地址选择器（弹窗选择 + 新增即保存）真实渲染与交互。
//
// 口径（#3727 需求 3 / 计划 §7 翻转）：
//   1. 内联先显示「选择收货地址」；弹窗内无地址时进入新建表单；必填校验；保存成功自动选中回填后才能下单
//   2. 保存返回 40002 → 弹窗表单 alert + 保留表单 + 不选中；取消后未选地址提交 `请选择收货地址`
//   3. 保存返回 409/40900（重复地址）→ alert  awaited `该地址已存在，已为您选中` + 自动选中既有地址回填 + 不建单
//   4. 保存网络错误 → alert awaited 后保留表单、不选中、不建单；取消后未选地址提交被拦截
import { describe, it, expect, afterEach, beforeEach, vi, afterAll } from 'vitest'
import { render, fireEvent, screen, waitFor, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { installFetchMock, customerToken } from './mock-platform'
import { dialog } from '../../src/platform'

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

const isCJK = (text) => /[\u4e00-\u9fff]/.test(String(text || ''))

function stubApi({ onAddressPost, addressList = [] } = {}) {
  const calls = []
  const baseFetch = global.fetch
  const fetchMock = vi.fn(async (input, init = {}) => {
    const url = String(input)
    const method = String(init.method || 'GET').toUpperCase()
    let body = null
    if (typeof init.body === 'string') {
      try { body = JSON.parse(init.body) } catch { body = init.body }
    }
    calls.push({ url, method, body })
    if (url.includes('/user/addresses')) {
      if (method === 'POST') return onAddressPost ? onAddressPost(body) : jsonResponse({ code: 20000, data: { id: 'addr-new' } })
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
    lastOrderBody: () => {
      const c = calls.filter(x => x.method === 'POST' && x.url.includes('/user/orders')).pop()
      return c ? c.body : null
    },
  }
}

const alerts = []
const stubAlert = () => {
  alerts.length = 0
  vi.spyOn(window, 'alert').mockImplementation((message) => { alerts.push(String(message)) })
}

async function renderCheckout() {
  const { default: Page } = await import('../../src/pages/Checkout')
  const view = render(
    <MemoryRouter initialEntries={['/checkout?id=inst-1']}>
      <Routes>
        <Route path="/checkout" element={<Page />} />
      </Routes>
    </MemoryRouter>
  )
  await waitFor(() => {
    expect(screen.getByText('选择收货地址')).toBeTruthy()
  }, { timeout: 5000 })
  return view
}

const openModal = async () => {
  fireEvent.click(screen.getByText('选择收货地址'))
  await waitFor(() => expect(screen.getByTestId('address-selector-modal')).toBeTruthy(), { timeout: 5000 })
}

const fillForm = async () => {
  fireEvent.change(screen.getByPlaceholderText('姓名'), { target: { value: '张三' } })
  fireEvent.change(screen.getByPlaceholderText('手机号'), { target: { value: '13800000000' } })
  const selects = () => Array.from(document.querySelectorAll('[data-testid="address-selector-modal"] select'))
  fireEvent.change(selects()[0], { target: { value: '北京市' } })
  await waitFor(() => expect(selects()[1].options.length).toBeGreaterThan(1), { timeout: 5000 })
  fireEvent.change(selects()[1], { target: { value: '东城区' } })
  fireEvent.change(screen.getByPlaceholderText('详细地址'), { target: { value: '某路1号' } })
}

const clickSubmit = () => fireEvent.click(screen.getByText('提交订单'))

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

describe('#2774/#2979/#3727 H5 下单页地址必填、失败分流与重复地址', () => {
  beforeEach(() => {
    window.localStorage.setItem('token', customerToken())
    installFetchMock()
    stubAlert()
  })
  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
    vi.unstubAllGlobals()
  })
  afterAll(() => {
    emit(`H5_PREVALIDATE_MSG=${observed.prevalidateMessage || ''}`)
    emit(`H5_PREVALIDATE_NO_ORDER=${observed.prevalidateNoOrder ? 1 : 0}`)
    emit(`H5_40002_ALERT_CJK=${observed.blockedAlertCJK ? 1 : 0}`)
    emit(`H5_40002_NO_ORDER=${observed.blockedNoOrder ? 1 : 0}`)
    emit(`H5_409_ALERT_CJK=${observed.duplicateAlertCJK ? 1 : 0}`)
    emit(`H5_409_ALERT_TEXT=${observed.duplicateAlertText ? 1 : 0}`)
    emit(`H5_409_NO_ORDER=${observed.duplicateNoOrder ? 1 : 0}`)
    emit(`H5_409_SELECTED=${observed.duplicateSelected ? 1 : 0}`)
    emit(`H5_409_BUTTON_RESTORED=${observed.duplicateButtonRestored ? 1 : 0}`)
    emit(`H5_NET_ALERT_AWAITED=${observed.netAlertAwaited ? 1 : 0}`)
    emit(`H5_SAVE_UNCHECKED_NO_POST=${observed.uncheckedNoPost ? 1 : 0}`)
    emit(`H5_SUBMIT_RECOVERED=${observed.submitRecovered ? 1 : 0}`)
    emit(`H5_CASES=${observed.cases || 0}`)
  })

  it('场景 1：弹窗内新增必填校验 → 保存成功自动选中回填 → 下单 delivery_address 快照', async () => {
    const api = stubApi({})
    await renderCheckout()
    await openModal()
    await waitFor(() => expect(screen.getByPlaceholderText('姓名')).toBeTruthy(), { timeout: 5000 })
    fireEvent.click(screen.getByText('保存地址'))
    await waitFor(() => expect(alerts.length).toBeGreaterThan(0))
    observed.prevalidateMessage = alerts[alerts.length - 1]
    observed.prevalidateNoOrder = api.postCount('/user/orders') === 0
    observed.uncheckedNoPost = api.postCount('/user/addresses') === 0
    observed.cases = (observed.cases || 0) + 1
    expect(observed.prevalidateMessage).toBe('请填写收货人')
    expect(observed.prevalidateNoOrder).toBe(true)
    expect(api.postCount('/user/addresses')).toBe(0)

    await fillForm()
    fireEvent.click(screen.getByText('保存地址'))
    await waitFor(() => expect(screen.queryByText('修改')).toBeTruthy(), { timeout: 5000 })
    const selected = api.postCount('/user/addresses') === 1 &&
      (document.body.textContent || '').includes('某路1号') &&
      screen.queryByTestId('address-selector-modal') === null
    observed.submitRecovered = Boolean(screen.getByText('提交订单'))
    expect(selected).toBe(true)

    clickSubmit()
    await waitFor(() => expect(api.postCount('/user/orders')).toBe(1), { timeout: 5000 })
    const body = api.lastOrderBody()
    expect(body.delivery_address).toBe('张三 13800000000 北京市东城区 某路1号')
    observed.cases = (observed.cases || 0) + 1
  })

  it('场景 2：保存返回 40002 → 中文提示、保留表单、不下单', async () => {
    const api = stubApi({
      onAddressPost: () => jsonResponse({ code: 40002, message: '参数不合法：省份不能为空' }, 400),
    })
    await renderCheckout()
    await openModal()
    await waitFor(() => expect(screen.getByPlaceholderText('姓名')).toBeTruthy(), { timeout: 5000 })
    await fillForm()
    fireEvent.click(screen.getByText('保存地址'))

    await waitFor(() => expect(alerts.length).toBeGreaterThan(0))
    await waitFor(() => expect(screen.getByPlaceholderText('姓名')).toBeTruthy())

    observed.blockedAlertCJK = isCJK(alerts[alerts.length - 1])
    observed.blockedNoOrder = api.postCount('/user/orders') === 0
    observed.submitRecovered = Boolean(screen.getByText('提交订单'))
    observed.cases = (observed.cases || 0) + 1

    expect(api.postCount('/user/addresses')).toBe(1)
    expect(observed.blockedAlertCJK).toBe(true)
    expect(observed.blockedNoOrder).toBe(true)
    expect(observed.submitRecovered).toBe(true)

    // 取消弹窗后未选地址提交 → 提示请选择收货地址，不建单
    fireEvent.click(screen.getByText('取消'))
    await waitFor(() => expect(screen.queryByTestId('address-selector-modal')).toBeNull())
    const before = alerts.length
    clickSubmit()
    await waitFor(() => expect(alerts.length).toBe(before + 1))
    expect(alerts[alerts.length - 1]).toBe('请选择收货地址')
    expect(api.postCount('/user/orders')).toBe(0)
  })

  // #2979 翻转：旧断言 DOM 用 radio / + 使用新地址；新 UI 是内联摘要 + 弹窗。
  it('场景 3：保存返回 409/40900（重复地址）→ 提示已选中 + 自动选中回填摘要 + 不建单', async () => {
    const existing = existingAddress()
    const api = stubApi({
      addressList: [existing],
      onAddressPost: () => jsonResponse({
        code: 40900,
        message: '该收货地址已存在',
        data: { address_id: existing.id, address: existing },
      }, 409),
    })
    await renderCheckout()
    await openModal()
    await waitFor(() => expect(screen.getByText('+ 新增地址')).toBeTruthy(), { timeout: 5000 })
    fireEvent.click(screen.getByText('+ 新增地址'))
    await waitFor(() => expect(screen.getByPlaceholderText('姓名')).toBeTruthy(), { timeout: 5000 })
    await fillForm()
    fireEvent.click(screen.getByText('保存地址'))

    await waitFor(() => expect(alerts.length).toBeGreaterThan(0), { timeout: 5000 })
    await waitFor(() => expect(screen.queryByText('修改')).toBeTruthy(), { timeout: 5000 })
    await waitFor(() => expect(screen.queryByTestId('address-selector-modal')).toBeNull(), { timeout: 5000 })

    const last = alerts[alerts.length - 1]
    observed.duplicateAlertCJK = isCJK(last)
    observed.duplicateAlertText = last === '该地址已存在，已为您选中'
    observed.duplicateNoOrder = api.postCount('/user/orders') === 0
    observed.duplicateSelected = (document.body.textContent || '').includes('某路1号') &&
      document.querySelectorAll('input[type="radio"]').length === 0 &&
      !(document.body.textContent || '').includes('+ 使用新地址')
    observed.duplicateButtonRestored = Boolean(screen.getByText('提交订单'))
    observed.cases = (observed.cases || 0) + 1

    expect(api.postCount('/user/addresses')).toBe(1)
    expect(observed.duplicateAlertCJK).toBe(true)
    expect(observed.duplicateAlertText).toBe(true)
    expect(observed.duplicateNoOrder).toBe(true)
    expect(observed.duplicateSelected).toBe(true)
    expect(observed.duplicateButtonRestored).toBe(true)
    expect((observed.cases || 0)).toBeGreaterThanOrEqual(4)
  })

  it('场景 4：保存网络错误 → 弹窗提示保留表单、不选中不建单；取消后未选地址提交被拦截', async () => {
    const api = stubApi({
      onAddressPost: () => { throw new TypeError('Failed to fetch') },
    })
    await renderCheckout()
    await openModal()
    await waitFor(() => expect(screen.getByPlaceholderText('姓名')).toBeTruthy(), { timeout: 5000 })
    await fillForm()

    const alertTexts = []
    let resolveAlert = null
    vi.spyOn(dialog, 'alert').mockImplementation((msg) => {
      alertTexts.push(String(msg))
      return new Promise((resolve) => { resolveAlert = resolve })
    })

    fireEvent.click(screen.getByText('保存地址'))
    await waitFor(() => expect(alertTexts.length).toBe(1), { timeout: 5000 })
    await new Promise((resolve) => { setTimeout(resolve, 50) })
    const formKeptWhilePending = Boolean(screen.queryByPlaceholderText('姓名'))
    const noOrderWhilePending = api.postCount('/user/orders') === 0

    resolveAlert()
    await new Promise((resolve) => { setTimeout(resolve, 50) })
    const formKeptAfter = Boolean(screen.queryByPlaceholderText('姓名'))
    const notSelected = screen.queryByText('修改') === null

    fireEvent.click(screen.getByText('取消'))
    await waitFor(() => expect(screen.queryByTestId('address-selector-modal')).toBeNull())
    const before = alertTexts.length
    clickSubmit()
    await waitFor(() => expect(alertTexts.length).toBe(before + 1), { timeout: 5000 })
    const blockedAlert = alertTexts[alertTexts.length - 1]

    observed.netAlertAwaited = isCJK(alertTexts[0]) && noOrderWhilePending && formKeptWhilePending &&
      formKeptAfter && notSelected && blockedAlert === '请选择收货地址' && api.postCount('/user/orders') === 0
    observed.cases = (observed.cases || 0) + 1

    expect(observed.netAlertAwaited).toBe(true)
    expect(api.postCount('/user/addresses')).toBe(1)
  })
})
