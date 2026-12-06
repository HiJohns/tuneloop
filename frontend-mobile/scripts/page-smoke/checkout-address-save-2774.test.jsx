// #2774 R2 / #2979 R3：H5 下单页「使用新地址 + 保存地址」的真实渲染与交互（vitest + jsdom）。
//
// 缺陷形态（#2774）：勾了「设置为我的收货地址」但 `POST /user/addresses` 失败被
// `console.error` 静默吞掉。缺陷形态（#2979）：重复地址只弹「数据冲突」且 `dialog.alert`
// 未 await → 弹窗还在屏幕上，订单已经创建并跳到信用评测页。
//
// 四个场景（D2 的分流口径 + #2979 收紧）：
//   1. 空省份 → 本地拦截（提示「请填写省份」）；不勾选「设置为我的收货地址」→ 不保存、直接下单
//   2. 保存返回 40002 → 中文提示 + **不**下单 + 按钮恢复可点
//   3. 保存返回 409/40900（重复地址）→ 提示「该地址已存在，已为您选中」+ 自动选中既有地址
//      + **不**下单（#2979 翻转：旧断言是「继续下单」）
//   4. 保存网络错误 → 弹窗未确认前 `POST /user/orders` 计数保持 0，确认后才建单（await 证明）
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

// fetch 打桩：拦截地址读写与下单，其余（乐器详情、用户信息等）交给 smoke 基线 mock。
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
      return jsonResponse({ code: 20000, data: { order_id: 'order-1' } })
    }
    return baseFetch(input, init)
  })
  vi.stubGlobal('fetch', fetchMock)
  return {
    calls,
    postCount: (fragment) => calls.filter(c => c.method === 'POST' && c.url.includes(fragment)).length,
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
  // 等页面加载完乐器与地址（地址列表为空 → 直接露出新地址表单）
  await waitFor(() => {
    expect(screen.getByPlaceholderText('姓名')).toBeTruthy()
  })
  return view
}

const fillBasic = () => {
  fireEvent.input(screen.getByPlaceholderText('姓名'), { target: { value: '张三' } })
  fireEvent.input(screen.getByPlaceholderText('手机号'), { target: { value: '13800000000' } })
}

// 直辖市夹具：province=北京市，city=东城区（regions 里直辖市下一级即区），district 留空 → 合规
const fillRegionAndDetail = async (container) => {
  let selects = container.querySelectorAll('select')
  fireEvent.change(selects[0], { target: { value: '北京市' } })
  await waitFor(() => {
    selects = container.querySelectorAll('select')
    expect(selects[1].querySelectorAll('option').length).toBeGreaterThan(1)
  })
  fireEvent.change(container.querySelectorAll('select')[1], { target: { value: '东城区' } })
  fireEvent.input(screen.getByPlaceholderText('详细地址'), { target: { value: '某路1号' } })
}

const clickSubmit = () => fireEvent.click(screen.getByText('提交订单'))

// #2979 夹具：既有地址（后端 409 时下发的同一条）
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

describe('#2774/#2979 H5 下单页地址必填、失败分流与重复地址', () => {
  // afterEach 会 unstubAllGlobals（连同 setup.js 的基线 mock），因此每个用例先重装基线再叠加本用例的拦截。
  beforeEach(() => {
    // #2964：确认订单页属顾客域（默认 token 仍是员工），本用例显式顾客身份；四个场景断言不变。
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

  it('场景 1：未填省份 → 本地拦截；不勾选保存 → 不保存、直接下单', async () => {
    const api = stubApi({})
    const { container } = await renderCheckout()
    fillBasic()
    await fillRegionAndDetail(container)
    // 清空省份，回到缺失态
    fireEvent.change(container.querySelectorAll('select')[0], { target: { value: '' } })
    clickSubmit()

    await waitFor(() => expect(alerts.length).toBeGreaterThan(0))
    observed.prevalidateMessage = alerts[alerts.length - 1]
    observed.prevalidateNoOrder = api.postCount('/user/orders') === 0
    observed.cases = (observed.cases || 0) + 1

    expect(observed.prevalidateMessage).toBe('请填写省份')
    expect(observed.prevalidateNoOrder).toBe(true)
    expect(api.postCount('/user/addresses')).toBe(0)

    // 补回省份后取消勾选「设置为我的收货地址」→ 不保存、直接下单（#2774 D2 保持不变）
    fireEvent.change(container.querySelectorAll('select')[0], { target: { value: '北京市' } })
    await waitFor(() => {
      expect(container.querySelectorAll('select')[1].querySelectorAll('option').length).toBeGreaterThan(1)
    })
    fireEvent.change(container.querySelectorAll('select')[1], { target: { value: '东城区' } })
    fireEvent.input(screen.getByPlaceholderText('详细地址'), { target: { value: '某路1号' } })
    fireEvent.click(screen.getByRole('checkbox'))
    clickSubmit()

    await waitFor(() => expect(api.postCount('/user/orders')).toBe(1))
    observed.uncheckedNoPost = api.postCount('/user/addresses') === 0
    expect(observed.uncheckedNoPost).toBe(true)
  })

  it('场景 2：保存返回 40002 → 中文提示、不下单、按钮恢复', async () => {
    const api = stubApi({
      onAddressPost: () => jsonResponse({ code: 40002, message: '参数不合法：省份不能为空' }, 400),
    })
    const { container } = await renderCheckout()
    fillBasic()
    await fillRegionAndDetail(container)
    clickSubmit()

    await waitFor(() => expect(alerts.length).toBeGreaterThan(0))
    await waitFor(() => expect(screen.getByText('提交订单')).toBeTruthy())

    observed.blockedAlertCJK = isCJK(alerts[alerts.length - 1])
    observed.blockedNoOrder = api.postCount('/user/orders') === 0
    observed.submitRecovered = Boolean(screen.getByText('提交订单'))
    observed.cases = (observed.cases || 0) + 1

    expect(api.postCount('/user/addresses')).toBe(1)
    expect(observed.blockedAlertCJK).toBe(true)
    expect(observed.blockedNoOrder).toBe(true)
    expect(observed.submitRecovered).toBe(true)
  })

  // #2979 翻转：旧断言是「重复地址 → 中文提示后继续下单（POST /user/orders = 1）」。
  it('场景 3：保存返回 409/40900（重复地址）→ 提示已选中 + 自动选中 + 不建单', async () => {
    const existing = existingAddress()
    let listCalls = 0
    const api = stubApi({
      // 首次加载地址簿为空（露出新地址表单），重复失败后刷新时必须能看到既有地址
      addressList: () => (listCalls++ === 0 ? [] : [existing]),
      onAddressPost: () => jsonResponse({
        code: 40900,
        message: '该收货地址已存在',
        data: { address_id: existing.id, address: existing },
      }, 409),
    })
    const { container } = await renderCheckout()
    fillBasic()
    await fillRegionAndDetail(container)
    clickSubmit()

    await waitFor(() => expect(alerts.length).toBeGreaterThan(0))
    await waitFor(() => {
      const radios = container.querySelectorAll('input[type="radio"]')
      expect(radios.length).toBe(1)
      expect(radios[0].checked).toBe(true)
    })
    await waitFor(() => expect(screen.getByText('提交订单')).toBeTruthy())

    const last = alerts[alerts.length - 1]
    observed.duplicateAlertCJK = isCJK(last)
    observed.duplicateAlertText = last === '该地址已存在，已为您选中'
    observed.duplicateNoOrder = api.postCount('/user/orders') === 0
    observed.duplicateSelected = container.querySelectorAll('input[type="radio"]')[0].checked === true
    observed.duplicateButtonRestored = Boolean(screen.getByText('提交订单'))
    observed.cases = (observed.cases || 0) + 1

    expect(api.postCount('/user/addresses')).toBe(1)
    expect(observed.duplicateAlertCJK).toBe(true)
    expect(observed.duplicateAlertText).toBe(true)
    expect(observed.duplicateNoOrder).toBe(true)
    expect(observed.duplicateSelected).toBe(true)
    expect(observed.duplicateButtonRestored).toBe(true)
  })

  it('场景 4：保存网络错误 → 弹窗未确认前不建单，确认后才继续（await 证明）', async () => {
    const api = stubApi({
      onAddressPost: () => { throw new TypeError('Failed to fetch') },
    })
    const { container } = await renderCheckout()
    fillBasic()
    await fillRegionAndDetail(container)

    // 受控弹窗：alert 的 Promise 由用例决定何时 resolve（等价于「用户点确定」）
    const alertTexts = []
    let resolveAlert = null
    vi.spyOn(dialog, 'alert').mockImplementation((msg) => {
      alertTexts.push(String(msg))
      return new Promise((resolve) => { resolveAlert = resolve })
    })

    clickSubmit()
    await waitFor(() => expect(alertTexts.length).toBe(1))
    // 弹窗未确认：订单 POST 必须仍为 0（旧代码此处已建单并跳评测页）
    await new Promise((resolve) => { setTimeout(resolve, 50) })
    const noOrderWhilePending = api.postCount('/user/orders') === 0

    resolveAlert()
    await waitFor(() => expect(api.postCount('/user/orders')).toBe(1))

    observed.netAlertAwaited = noOrderWhilePending && api.postCount('/user/orders') === 1
    observed.cases = (observed.cases || 0) + 1

    expect(isCJK(alertTexts[0])).toBe(true)
    expect(noOrderWhilePending).toBe(true)
    expect(api.postCount('/user/addresses')).toBe(1)
    expect(observed.netAlertAwaited).toBe(true)
  })
})
