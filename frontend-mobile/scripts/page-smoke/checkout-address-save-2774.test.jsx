// #2774 R2：H5 下单页「使用新地址 + 保存地址」的真实渲染与交互（vitest + jsdom）。
//
// 缺陷形态：勾了「设置为我的收货地址」但 `POST /user/addresses` 失败被 `console.error`
// 静默吞掉；同时提交前只校验收货人，空省/市也能提交 → 后端 #2765 的 40002 被吃掉。
//
// 四个场景（D2 的分流口径）：
//   1. 空省份 → 本地拦截（提示「请填写省份」），不发下单请求
//   2. 保存返回 40002 → 中文提示 + **不**下单 + 按钮恢复可点
//   3. 保存返回 409/40900（重复地址）→ 中文提示 + **继续**下单
//   4. 取消勾选「设置为我的收货地址」→ 不发保存请求，直接下单
import { describe, it, expect, afterEach, beforeEach, vi, afterAll } from 'vitest'
import { render, fireEvent, screen, waitFor, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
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

const isCJK = (text) => /[\u4e00-\u9fff]/.test(String(text || ''))

// fetch 打桩：拦截地址读写与下单，其余（乐器详情、用户信息等）交给 smoke 基线 mock。
function stubApi({ onAddressPost }) {
  const calls = []
  const baseFetch = global.fetch
  const fetchMock = vi.fn(async (input, init = {}) => {
    const url = String(input)
    const method = String(init.method || 'GET').toUpperCase()
    calls.push({ url, method })
    if (url.includes('/user/addresses')) {
      if (method === 'POST') return onAddressPost ? onAddressPost() : jsonResponse({ code: 20000, data: { id: 'addr-new' } })
      if (method === 'GET') return jsonResponse({ code: 20000, data: { list: [] } })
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

describe('#2774 H5 下单页地址必填与保存失败分流', () => {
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
    emit(`H5_409_CONTINUE_ORDER=${observed.duplicateContinueOrder ? 1 : 0}`)
    emit(`H5_SAVE_UNCHECKED_NO_POST=${observed.uncheckedNoPost ? 1 : 0}`)
    emit(`H5_SUBMIT_RECOVERED=${observed.submitRecovered ? 1 : 0}`)
    emit(`H5_CASES=${observed.cases || 0}`)
  })

  it('场景 1：未填省份 → 本地拦截，不发下单请求', async () => {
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

  it('场景 3：保存返回 409/40900（重复地址）→ 中文提示后继续下单', async () => {
    const api = stubApi({
      onAddressPost: () => jsonResponse({ code: 40900, message: '该地址已存在' }, 409),
    })
    const { container } = await renderCheckout()
    fillBasic()
    await fillRegionAndDetail(container)
    clickSubmit()

    await waitFor(() => expect(api.postCount('/user/orders')).toBe(1))

    observed.duplicateAlertCJK = alerts.some(isCJK)
    observed.duplicateContinueOrder = api.postCount('/user/orders') === 1
    observed.cases = (observed.cases || 0) + 1

    expect(api.postCount('/user/addresses')).toBe(1)
    expect(observed.duplicateAlertCJK).toBe(true)
    expect(observed.duplicateContinueOrder).toBe(true)
  })

  it('场景 4：取消勾选保存地址 → 不保存、直接下单', async () => {
    const api = stubApi({})
    const { container } = await renderCheckout()
    fillBasic()
    await fillRegionAndDetail(container)
    fireEvent.click(screen.getByRole('checkbox'))
    clickSubmit()

    await waitFor(() => expect(api.postCount('/user/orders')).toBe(1))

    observed.uncheckedNoPost = api.postCount('/user/addresses') === 0
    observed.cases = (observed.cases || 0) + 1

    expect(observed.uncheckedNoPost).toBe(true)
  })
})
