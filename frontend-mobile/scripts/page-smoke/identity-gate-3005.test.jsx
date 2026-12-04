// #3005 R1/R2：40310 下单拦截 → 先暂存再询问（可关闭对话框）+ reasons 分流 + 会员落点。
//
// 两端同一组业务断言（H5 `src/pages/Checkout.jsx` / weapp `src/pages-weapp/Checkout.jsx`）：
//   - `POST /api/user/pending-orders` 必须**先于**对话框（暂存事实先成立，文案才可信）；
//   - 用户取消 → 零导航（URL/页面不变，表单仍在）；
//   - 确认 → 按 `data.reasons` 分流：no_id_photo → profile/edit；not_verified → face-verify；
//   - 暂存失败（500）→ 文案含「暂存失败」且**不含**「已为您暂存」。
//
// 证据 token 走 stdout（setup.js 已 mock console.log），由 scripts/verify-3005.sh 收集。
import { describe, it, expect, afterEach, beforeEach, afterAll, vi } from 'vitest'
import { render, fireEvent, screen, waitFor, cleanup, act } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation } from 'react-router-dom'
import Taro from '@tarojs/taro'
import { dialog } from '../../src/platform'
import { installFetchMock, customerToken } from './mock-platform'
import regions from '../../src/data/regions.json'

const emit = (line) => process.stdout.write(`${line}\n`)
const observed = { h5: {}, weapp: {} }

// #2964：确认订单页属顾客域——员工 token 只会渲染阻断视图，本文件必须显式用顾客身份。
const useCustomerToken = () => {
  window.localStorage.setItem('token', customerToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const defaultAddress = {
  id: 'addr-1',
  recipient_name: '张三',
  phone: '13800000000',
  province: '北京市',
  city: '东城区',
  district: '',
  detail: '某路1号',
  is_default: true,
}

const jsonResponse = (payload, status = 200) => ({
  ok: status < 400,
  status,
  headers: { get: () => 'application/json' },
  json: async () => payload,
  text: async () => JSON.stringify(payload),
  clone() { return this },
})

// fetch 打桩：地址读写 + 下单 + 待提交订单暂存；其余交给 smoke 基线 mock。
// `timeline` 记录关键调用的先后顺序（暂存 < 对话框的判据）。
function stubApi({ reasons = ['not_verified'], pendingStatus = 200, timeline }) {
  const calls = []
  const baseFetch = global.fetch
  const fetchMock = vi.fn(async (input, init = {}) => {
    const url = String(input)
    const method = String(init.method || 'GET').toUpperCase()
    calls.push({ url, method })
    if (url.includes('/user/addresses')) {
      if (method === 'POST') return jsonResponse({ code: 20000, data: { id: 'addr-new' } })
      if (method === 'GET') return jsonResponse({ code: 20000, data: { list: [defaultAddress] } })
    }
    if (url.includes('/user/pending-orders') && method === 'POST') {
      timeline.push('pending')
      if (pendingStatus >= 400) return jsonResponse({ code: 50000, message: 'stub failure' }, pendingStatus)
      return jsonResponse({ code: 20000, data: { id: 'pending-1' } })
    }
    if (url.includes('/user/orders') && method === 'POST') {
      return jsonResponse({ code: 40310, message: '请先完成实名认证', data: { reasons } }, 403)
    }
    return baseFetch(input, init)
  })
  vi.stubGlobal('fetch', fetchMock)
  return { calls }
}

// ---- 表单驱动（taro-shim 下 Picker/Input 是原生元素，回调读 event.detail.value）----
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
// 两端输入形态不同：weapp 页面读 `e.detail.value`（Taro 语义），H5 页面是原生 onChange。
// 助手同时兼容：优先按 Taro 事件回调驱动，否则退回 React 原生 fireEvent。
const taroInput = async (placeholder, value) => {
  const el = screen.getByPlaceholderText(placeholder)
  const props = reactProps(el) || {}
  if (typeof props.onInput === 'function') {
    await act(async () => { props.onInput({ detail: { value }, target: { value } }) })
    return
  }
  await act(async () => { fireEvent.change(el, { target: { value } }) })
}
const taroPick = async (selectIndex, optionIndex) => {
  const el = document.querySelectorAll('select')[selectIndex]
  const props = reactProps(el) || {}
  if (typeof props.onChange === 'function' && /detail/.test(String(props.onChange))) {
    await act(async () => { props.onChange({ detail: { value: optionIndex } }) })
    return
  }
  await act(async () => { fireEvent.change(el, { target: { value: String(optionIndex) } }) })
}

const fillAddress = async () => {
  await taroInput('姓名', '张三')
  await taroInput('手机号', '13800000000')
  await taroPick(0, provinceIndex('北京市'))
  await waitFor(() => expect(screen.getByText('北京市')).toBeTruthy())
  const cityIdx = cityIndex('北京市', '东城区')
  await taroPick(1, cityIdx)
  await waitFor(() => expect(screen.getByText(cityNameAt('北京市', cityIdx))).toBeTruthy())
  await taroInput('详细地址', '某路1号')
}

const submitButton = () => {
  const btns = Array.from(document.querySelectorAll('button'))
  const target = btns.find(b => String(b.textContent || '').includes('提交订单'))
  if (!target) throw new Error('BUTTONS=' + btns.map(b => JSON.stringify(b.textContent)).join('|'))
  return target
}

const LocationProbe = () => {
  const loc = useLocation()
  return <div data-testid="loc">{loc.pathname}</div>
}

async function renderH5Checkout() {
  useCustomerToken()
  const { default: Page } = await import('../../src/pages/Checkout')
  const view = render(
    <MemoryRouter initialEntries={['/checkout?id=inst-1']}>
      <LocationProbe />
      <Routes>
        <Route path="/checkout" element={<Page />} />
        <Route path="*" element={<div data-testid="elsewhere" />} />
      </Routes>
    </MemoryRouter>
  )
  await waitFor(() => expect(screen.getByText(/某路1号/)).toBeTruthy())
  return view
}

async function renderWeappCheckout() {
  useCustomerToken()
  window.history.replaceState({}, '', '/weapp-checkout?id=inst-1')
  const { default: Page } = await import('../../src/pages-weapp/Checkout')
  const view = render(
    <MemoryRouter initialEntries={['/weapp-checkout?id=inst-1']}>
      <Page />
    </MemoryRouter>
  )
  await waitFor(() => expect(screen.getByText(/某路1号/)).toBeTruthy())
  return view
}

// 打开「可关闭对话框」的可控 confirm：返回 Promise，用例决定用户点确定/取消。
function spyConfirm() {
  const alerts = []
  vi.spyOn(dialog, 'alert').mockImplementation((m) => { alerts.push(String(m)); process.stderr.write('ALERT=' + m + '\n'); return Promise.resolve() })
  const seen = []
  let resolveConfirm = null
  const spy = vi.spyOn(dialog, 'confirm').mockImplementation((msg) => {
    seen.push(String(msg))
    return new Promise((resolve) => { resolveConfirm = resolve })
  })
  return { spy, seen, alerts, resolve: (v) => resolveConfirm(v) }
}

afterAll(() => {
  const h5 = observed.h5
  const weapp = observed.weapp
  emit(`H5_CACHE_BEFORE_DIALOG=${h5.cacheBefore ? 1 : 0}`)
  emit(`H5_CANCEL_NO_NAV=${h5.cancelNoNav ? 1 : 0}`)
  emit(`H5_TARGET_FACE=${h5.targetFace ? 1 : 0}`)
  emit(`H5_TARGET_IDPHOTO=${h5.targetIdPhoto ? 1 : 0}`)
  emit(`H5_CACHE_FAIL_MSG=${h5.cacheFailMsg ? 1 : 0}`)
  const h5Ok = h5.cacheBefore && h5.cancelNoNav && h5.targetFace && h5.targetIdPhoto && h5.cacheFailMsg
  emit(`R1_OK=${h5Ok ? 1 : 0}`)

  emit(`WEAPP_CACHE_BEFORE_DIALOG=${weapp.cacheBefore ? 1 : 0}`)
  emit(`WEAPP_CANCEL_NO_NAV=${weapp.cancelNoNav ? 1 : 0}`)
  emit(`WEAPP_TARGET_FACE=${weapp.targetFace ? 1 : 0}`)
  emit(`WEAPP_TARGET_IDPHOTO=${weapp.targetIdPhoto ? 1 : 0}`)
  const weappOk = weapp.cacheBefore && weapp.cancelNoNav && weapp.targetFace && weapp.targetIdPhoto
  emit(`R2_OK=${weappOk ? 1 : 0}`)
})

describe('#3005 H5 下单 40310：先暂存 → 可关闭对话框 → reasons 分流', () => {
  beforeEach(() => { installFetchMock(); useCustomerToken() })
  afterEach(() => { cleanup(); vi.restoreAllMocks(); vi.unstubAllGlobals() })

  it('未实名 → 暂存先于对话框；取消零导航；确认跳核身', async () => {
    const timeline = []
    const api = stubApi({ reasons: ['not_verified'], timeline })
    const confirm = spyConfirm()

    await renderH5Checkout()
    const before = screen.getByTestId('loc').textContent

    fireEvent.click(submitButton())
    await new Promise(r => setTimeout(r, 300))
    await waitFor(() => expect(confirm.seen.length).toBe(1))
    timeline.push('confirm')
    expect(confirm.seen[0]).toContain('已为您暂存')

    // 取消（关闭对话框）→ 零导航，表单仍在
    await act(async () => { confirm.resolve(false) })
    await waitFor(() => expect(screen.getByText(/某路1号/)).toBeTruthy())
    const afterCancel = screen.getByTestId('loc').textContent
    observed.h5.cacheBefore = timeline[0] === 'pending' && timeline[1] === 'confirm'
    observed.h5.cancelNoNav = before === afterCancel && afterCancel === '/checkout'

    expect(observed.h5.cacheBefore).toBe(true)
    expect(observed.h5.cancelNoNav).toBe(true)
  })

  it('reasons=not_verified → 确认后跳 /face-verify；no_id_photo → /profile/edit', async () => {
    // 第一次：not_verified
    let timeline = []
    stubApi({ reasons: ['not_verified'], timeline })
    let confirm = spyConfirm()
    let view = await renderH5Checkout()
    fireEvent.click(submitButton())
    await waitFor(() => expect(confirm.seen.length).toBe(1))
    await act(async () => { confirm.resolve(true) })
    await waitFor(() => expect(screen.getByTestId('loc').textContent).toBe('/face-verify'))
    observed.h5.targetFace = screen.getByTestId('loc').textContent === '/face-verify'
    view.unmount()
    vi.restoreAllMocks()

    // 第二次：no_id_photo
    timeline = []
    stubApi({ reasons: ['no_id_photo'], timeline })
    confirm = spyConfirm()
    view = await renderH5Checkout()
    fireEvent.click(submitButton())
    await waitFor(() => expect(confirm.seen.length).toBe(1))
    await act(async () => { confirm.resolve(true) })
    await waitFor(() => expect(screen.getByTestId('loc').textContent).toBe('/profile/edit'))
    observed.h5.targetIdPhoto = screen.getByTestId('loc').textContent === '/profile/edit'
    view.unmount()
    expect(observed.h5.targetFace).toBe(true)
    expect(observed.h5.targetIdPhoto).toBe(true)
  })

  it('暂存失败（500）→ 文案含「暂存失败」且不含「已为您暂存」', async () => {
    const timeline = []
    stubApi({ reasons: ['not_verified'], pendingStatus: 500, timeline })
    const confirm = spyConfirm()
    await renderH5Checkout()
    fireEvent.click(submitButton())
    await waitFor(() => expect(confirm.seen.length).toBe(1))
    const msg = confirm.seen[0]
    observed.h5.cacheFailMsg = msg.includes('暂存失败') && !msg.includes('已为您暂存')
    expect(observed.h5.cacheFailMsg).toBe(true)
    await act(async () => { confirm.resolve(false) })
  })
})

describe('#3005 weapp 下单 40310：同一口径（Taro.navigateTo 到 pages-weapp/*）', () => {
  beforeEach(() => { installFetchMock(); useCustomerToken() })
  afterEach(() => { cleanup(); vi.restoreAllMocks(); vi.unstubAllGlobals() })

  it('暂存先于对话框；取消零导航；确认按 reasons 跳对应 pages-weapp 路径', async () => {
    // 取消
    let timeline = []
    stubApi({ reasons: ['not_verified'], timeline })
    let confirm = spyConfirm()
    const navSpy = vi.spyOn(Taro, 'navigateTo').mockImplementation(() => {})
    let view = await renderWeappCheckout()
    fireEvent.click(submitButton())
    await new Promise(r => setTimeout(r, 300))
    await waitFor(() => expect(confirm.seen.length).toBe(1))
    timeline.push('confirm')
    observed.weapp.cacheBefore = timeline[0] === 'pending' && timeline[1] === 'confirm'
    await act(async () => { confirm.resolve(false) })
    await waitFor(() => expect(screen.getByText(/某路1号/)).toBeTruthy())
    observed.weapp.cancelNoNav = navSpy.mock.calls.length === 0
    view.unmount()
    vi.restoreAllMocks()

    // 确认（not_verified）
    timeline = []
    stubApi({ reasons: ['not_verified'], timeline })
    confirm = spyConfirm()
    const navSpyFace = vi.spyOn(Taro, 'navigateTo').mockImplementation(() => {})
    view = await renderWeappCheckout()
    fireEvent.click(submitButton())
    await waitFor(() => expect(confirm.seen.length).toBe(1))
    await act(async () => { confirm.resolve(true) })
    await waitFor(() => expect(navSpyFace.mock.calls.length).toBe(1))
    observed.weapp.targetFace = navSpyFace.mock.calls[0][0]?.url === '/pages-weapp/face-verify/index'
    view.unmount()
    vi.restoreAllMocks()

    // 确认（no_id_photo）
    timeline = []
    stubApi({ reasons: ['no_id_photo'], timeline })
    confirm = spyConfirm()
    const navSpyPhoto = vi.spyOn(Taro, 'navigateTo').mockImplementation(() => {})
    view = await renderWeappCheckout()
    fireEvent.click(submitButton())
    await waitFor(() => expect(confirm.seen.length).toBe(1))
    await act(async () => { confirm.resolve(true) })
    await waitFor(() => expect(navSpyPhoto.mock.calls.length).toBe(1))
    observed.weapp.targetIdPhoto = navSpyPhoto.mock.calls[0][0]?.url === '/pages-weapp/profile/edit/index'
    view.unmount()

    expect(observed.weapp.cacheBefore).toBe(true)
    expect(observed.weapp.cancelNoNav).toBe(true)
    expect(observed.weapp.targetFace).toBe(true)
    expect(observed.weapp.targetIdPhoto).toBe(true)
  })
})
