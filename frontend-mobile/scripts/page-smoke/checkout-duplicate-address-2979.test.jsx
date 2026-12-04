// #2979 R4：weapp 副本（pages-weapp/Checkout）的重复地址渲染与交互证据。
//
// 与 H5 同一套判定（src/utils/addressFlow.mjs），但副本独立，必须单独证明：
//   - 409/40900 重复地址 → 弹窗文案「该地址已存在，已为您选中」；
//   - 弹窗（Taro.showModal）**未确认前**不建单、也不提前选中（await 生效）；
//   - 确认后自动选中既有地址（`+ 使用新地址` 出现 = 已回到地址选择态），仍不建单；
//   - 按钮从「处理中...」恢复为「确认支付 ¥…」。
import { describe, it, expect, afterEach, beforeEach, vi, afterAll } from 'vitest'
import { render, fireEvent, screen, waitFor, cleanup, act } from '@testing-library/react'
import { MemoryRouter } from 'react-router-dom'
import { dialog } from '../../src/platform'
import { installFetchMock, customerToken } from './mock-platform'
import regions from '../../src/data/regions.json'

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

// fetch 打桩：地址读写 + 下单；其余交给 smoke 基线 mock。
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

// taro-shim 下 Picker/Input 是原生 <select>/<input>，但 weapp 页面的回调读
// `e.detail.value`（原生小程序事件语义）。React 合成事件不代理自定义字段，因此
// 这里直接调用组件的 Taro 事件回调，喂真实事件形状（等价于真机 onInput/onChange）。
const provinceIndex = (name) => regions.findIndex(r => r.name === name)
const cityIndex = (province, name) => {
  const prov = regions.find(r => r.name === province)
  return prov ? prov.children.findIndex(c => c.name === name) : -1
}
const cityNameAt = (province, index) => {
  const prov = regions.find(r => r.name === province)
  return prov ? prov.children[index]?.name : ''
}

const reactProps = (el) => {
  const key = Object.keys(el).find(k => k.startsWith('__reactProps$'))
  return key ? el[key] : null
}
const taroInput = async (placeholder, value) => {
  const el = screen.getByPlaceholderText(placeholder)
  await act(async () => { reactProps(el).onInput({ detail: { value }, target: { value } }) })
}
const taroPick = async (selectIndex, optionIndex) => {
  const el = document.querySelectorAll('select')[selectIndex]
  await act(async () => { reactProps(el).onChange({ detail: { value: optionIndex } }) })
}

async function renderWeappCheckout() {
  window.history.replaceState({}, '', '/weapp-checkout?id=inst-1')
  const { default: Page } = await import('../../src/pages-weapp/Checkout')
  const view = render(
    <MemoryRouter initialEntries={['/weapp-checkout?id=inst-1']}>
      <Page />
    </MemoryRouter>
  )
  await waitFor(() => expect(screen.getByPlaceholderText('姓名')).toBeTruthy())
  return view
}

const fillAddress = async () => {
  await taroInput('姓名', '张三')
  await taroInput('手机号', '13800000000')
  // taro-shim 的 <select> 不渲染 option（子节点是 Picker 的 View），只能按顺序驱动
  // 省 → 市；每次 act 后 React 会以新 state 重新渲染，回调闭包随之更新。
  await taroPick(0, provinceIndex('北京市'))
  await waitFor(() => expect(screen.getByText('北京市')).toBeTruthy())
  await taroPick(1, cityIndex('北京市', cityNameAt('北京市', cityIndex('北京市', '东城区'))))
  await waitFor(() => expect(screen.getByText(cityNameAt('北京市', cityIndex('北京市', '东城区')))).toBeTruthy())
  await taroInput('详细地址', '某路1号')
}

// weapp SingleCheckout 的提交按钮文案是「提交订单」（批量页才是「确认支付 ¥…」）。
const payButton = () => {
  const btns = Array.from(document.querySelectorAll('button'))
  const target = btns.find(b => String(b.textContent || '').includes('提交订单'))
  if (!target) throw new Error('BUTTONS=' + btns.map(b => JSON.stringify(b.textContent)).join('|'))
  return target
}
const clickPay = () => fireEvent.click(payButton())

describe('#2979 weapp 下单页重复地址：提示、等待确认、自动选中、不建单', () => {
  beforeEach(() => {
    installFetchMock()
    // #3031：确认订单页属顾客域（#2964 员工门控）——本文件必须显式声明顾客令牌，
    // 否则 setup.js 的全局员工令牌会让页面渲染 checkout-staff-blocked 阻断视图。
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
    let listCalls = 0
    const api = stubApi({
      addressList: () => (listCalls++ === 0 ? [] : [existing]),
      onAddressPost: () => jsonResponse({
        code: 40900,
        message: '该收货地址已存在',
        data: { address_id: existing.id, address: existing },
      }, 409),
    })

    const { container } = await renderWeappCheckout()
    await fillAddress()

    // 受控弹窗：alert 的 Promise 由用例决定何时 resolve（等价于用户点「确定」）。
    // 注意：vitest 下平台层解析到 browser 实现（Taro 的 .weapp 变体是构建期替换），
    // 因此这里控制 `dialog.alert` 本身而不是 Taro.showModal。
    const alertTexts = []
    let resolveAlert = null
    vi.spyOn(dialog, 'alert').mockImplementation((msg) => {
      alertTexts.push(String(msg))
      return new Promise((resolve) => { resolveAlert = resolve })
    })

    clickPay()

    await waitFor(() => expect(alertTexts.length).toBe(1))
    observed.alertText = alertTexts[0] === '该地址已存在，已为您选中'

    // 弹窗未确认：不得建单，也不得提前把表单换成已选地址
    await new Promise((resolve) => { setTimeout(resolve, 50) })
    const noOrderWhilePending = api.postCount('/user/orders') === 0
    const stillEditingAddress = Boolean(screen.queryByPlaceholderText('姓名'))
    expect(stillEditingAddress).toBe(true)

    // 用户点「确定」→ 弹窗 Promise resolve → 自动选中既有地址
    resolveAlert()
    await waitFor(() => expect(screen.queryByText('+ 使用新地址')).toBeTruthy())

    observed.alertAwaited = noOrderWhilePending && Boolean(screen.queryByText('+ 使用新地址'))
    observed.noOrder = api.postCount('/user/orders') === 0
    observed.selected = Boolean(screen.queryByText('+ 使用新地址')) && !screen.queryByPlaceholderText('姓名')
    observed.buttonRestored = String(payButton().textContent || '') === '提交订单'

    expect(api.postCount('/user/addresses')).toBe(1)
    expect(observed.alertText).toBe(true)
    expect(observed.alertAwaited).toBe(true)
    expect(observed.noOrder).toBe(true)
    expect(observed.selected).toBe(true)
    expect(observed.buttonRestored).toBe(true)
  })
})
