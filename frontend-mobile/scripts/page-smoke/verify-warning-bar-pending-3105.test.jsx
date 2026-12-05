// #3105 R1/R2/R3：`pending_review` 核身提示条（jsdom 真实 render）。
//
// 契约（Accepted Plan #3105 §B1–B6 / Decision Lock D1–D3、D8、D9）：
//   R1 H5 `/checkout` + pending_review → 长文案 +「查看审核状态」→ `/profile/edit`；
//      该条内不得出现「去核身」；verified 零条；rejected 仍为既有红条（#2837 回归）。
//   R2 weapp 结算页（单件 SingleCheckout + 批量 BatchCheckout）同样出现长文案与按钮；
//      点击走 `Taro.navigateTo('/pages-weapp/profile/edit/index')`（不得落 H5 短路径）；
//      uploaded 仍走 #2040 既有文案。
//   R3 订单详情两端（H5 `/order/:id` + weapp）只出短文案「实名认证审核中」，
//      无 checkout 长文案、无「查看审核状态」；已发货（shipped）零条。
//
// 证据 token 走 process.stdout（setup.js 已 mock console.log）。
import { describe, it, expect, afterAll, afterEach, beforeEach, vi } from 'vitest'
import { render, fireEvent, screen, cleanup, waitFor } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation } from 'react-router-dom'
import Taro from '@tarojs/taro'
import * as platformMock from '../../src/platform'
import { installFetchMock, customerToken } from './mock-platform'
import { fixtures } from './fixtures'
import {
  PENDING_REVIEW_TEXT,
  PENDING_REVIEW_ACTION,
} from '../../src/components/VerifyWarningBar'

// 平台抽象：默认按浏览器实现（jsdom 数据面），`env.isMiniProgram` 逐用例可切换
// （沿用 identity-browse-3004 / face-verify-exit-3006 手法，不改产品代码）。
vi.mock('../../src/platform', async () => {
  const weapp = await import('../../src/platform/index.weapp')
  const browser = await import('../../src/platform/browser')
  const state = { miniProgram: false }
  const env = { ...browser.env }
  Object.defineProperty(env, 'isMiniProgram', { get: () => state.miniProgram, configurable: true })
  return { ...weapp, ...browser, env, __envState: state }
})

const emit = (line) => process.stdout.write(`${line}\n`)

const LONG_TEXT = PENDING_REVIEW_TEXT
const SHORT_TEXT = '实名认证审核中'
const ACTION = PENDING_REVIEW_ACTION
const UPLOADED_TEXT = '实名认证审核中，审核通过后才能下单'
const REJECTED_TEXT = '实名核身审核未通过，请重新采集后下单'

// 渲染期 fatal console 错误计数（React act 警告与 React 自带 Warning: 前缀不计）。
let renderErrors = []
const errorSpy = () => vi.spyOn(console, 'error').mockImplementation((...args) => {
  const text = args.map(a => String(a)).join(' ')
  if (/not wrapped in act/i.test(text)) return
  if (/^Warning:/.test(text)) return
  renderErrors.push(text)
})

const json = (data, code = 20000) => ({
  ok: code === 20000,
  status: code === 20000 ? 200 : 400,
  statusText: '',
  headers: { get: () => 'application/json' },
  json: async () => ({ code, data, message: code === 20000 ? 'success' : 'mock error' }),
  text: async () => JSON.stringify({ code, data }),
  clone() { return this },
})

// 在 page-smoke 默认 mock 之上覆盖指定 URL（前缀顺序敏感：更长的 needle 先匹配）。
const stubWith = (overrides) => {
  const baseFetch = installFetchMock()
  vi.stubGlobal('fetch', vi.fn(async (input, init) => {
    const url = String(input)
    for (const [needle, payload] of overrides) {
      if (url.includes(needle)) return json(payload)
    }
    return baseFetch(input, init)
  }))
}

const useCustomerToken = () => {
  window.localStorage.setItem('token', customerToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const bodyHas = (text) => document.body.textContent.includes(text)

const LocationProbe = () => {
  const loc = useLocation()
  return <div data-testid="loc">{loc.pathname}</div>
}

const renderH5Checkout = async (status) => {
  useCustomerToken()
  stubWith([['/users/me', { ...fixtures.user, role: 'USER', oid: '', tid: '', id_verify_status: status }]])
  window.history.replaceState({}, '', '/checkout?id=inst-1')
  const { default: Page } = await import('../../src/pages/Checkout')
  const view = render(
    <MemoryRouter initialEntries={['/checkout?id=inst-1']}>
      <LocationProbe />
      <Routes>
        <Route path="/checkout" element={<Page />} />
        <Route path="/profile/edit" element={<div data-testid="route-profile-edit" />} />
        <Route path="*" element={<div data-testid="elsewhere" />} />
      </Routes>
    </MemoryRouter>
  )
  await waitFor(() => expect(bodyHas('租赁乐器')).toBe(true), { timeout: 20000 })
  return view
}

const renderWeappCheckout = async ({ status, entry }) => {
  useCustomerToken()
  stubWith([['/users/me', { ...fixtures.user, role: 'USER', oid: '', tid: '', id_verify_status: status }]])
  window.history.replaceState({}, '', entry)
  const { default: Page } = await import('../../src/pages-weapp/Checkout')
  const view = render(
    <MemoryRouter initialEntries={[entry]}>
      <Page />
    </MemoryRouter>
  )
  await waitFor(() => expect(bodyHas(entry.includes('id=') ? '租赁乐器' : '应付合计')).toBe(true), { timeout: 20000 })
  return view
}

const orderFixture = (status, verifyStatus) => ({
  ...fixtures.order,
  status,
  user_id_verify_status: verifyStatus,
})

const stubOrder = (status, verifyStatus) => {
  useCustomerToken()
  stubWith([
    ['/orders/order-1/logs', { logs: [], total: 0 }],
    ['/orders/order-1', orderFixture(status, verifyStatus)],
  ])
}

const renderH5OrderDetail = async (status, verifyStatus) => {
  stubOrder(status, verifyStatus)
  window.history.replaceState({}, '', '/order/order-1')
  const { default: Page } = await import('../../src/pages/OrderDetail')
  const view = render(
    <MemoryRouter initialEntries={['/order/order-1']}>
      <Routes>
        <Route path="/order/:id" element={<Page />} />
        <Route path="*" element={<div data-testid="elsewhere" />} />
      </Routes>
    </MemoryRouter>
  )
  await waitFor(() => expect(bodyHas('订单编号')).toBe(true), { timeout: 20000 })
  return view
}

const renderWeappOrderDetail = async (status, verifyStatus) => {
  stubOrder(status, verifyStatus)
  window.history.replaceState({}, '', '/weapp-order-detail?id=order-1')
  const { default: Page } = await import('../../src/pages-weapp/order-detail/OrderDetail')
  const view = render(
    <MemoryRouter initialEntries={['/weapp-order-detail?id=order-1']}>
      <Page />
    </MemoryRouter>
  )
  await waitFor(() => expect(bodyHas('订单编号')).toBe(true), { timeout: 20000 })
  return view
}

// 修前形态自证伪：同一「修前 guard」的朴素副本对 pending_review 必须零渲染，
// 证明 R1/R2 的正向断言不是恒真（D5 historical_baseline 只作负例）。
const NaivePreFixBar = ({ status = '' }) => {
  if (status === 'verified' || status === 'pending_review') return null
  return <span>{LONG_TEXT}</span>
}

beforeEach(() => {
  platformMock.__envState.miniProgram = false
  errorSpy()
})

afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})

describe('R1 H5 /checkout + pending_review (#3105)', () => {
  it('长文案 +「查看审核状态」可点跳 /profile/edit，且不出现「去核身」', async () => {
    const view = await renderH5Checkout('pending_review')

    expect(bodyHas(LONG_TEXT), 'H5 结算页必须出现审核中长文案').toBe(true)
    emit('H5_PENDING_BAR=1')
    emit('H5_PENDING_TEXT=1')

    const action = screen.getByText(ACTION)
    expect(action, '「查看审核状态」控件必须可见').toBeTruthy()
    emit('H5_PENDING_ACTION=1')

    expect(bodyHas('去核身'), 'pending_review 不得复用「去核身」按钮').toBe(false)
    emit('H5_PENDING_GOVERIFY_ABSENT=1')

    fireEvent.click(action)
    await waitFor(() => expect(screen.getByTestId('loc').textContent).toBe('/profile/edit'))
    emit('H5_PENDING_NAV=1')

    view.unmount()
  })

  it('verified 零条；rejected 仍为既有红条（#2837 回归）', async () => {
    const verified = await renderH5Checkout('verified')
    const verifiedBars = [LONG_TEXT, SHORT_TEXT, '去核身', ACTION].filter(bodyHas).length
    expect(verifiedBars, 'verified 不得渲染任何警告条').toBe(0)
    emit('H5_VERIFIED_BAR=0')
    verified.unmount()
    cleanup()

    await renderH5Checkout('rejected')
    expect(bodyHas(REJECTED_TEXT), 'rejected 文案必须保持 #2040 语义').toBe(true)
    expect(bodyHas('去核身'), 'rejected 必须保留「去核身」按钮').toBe(true)
    expect(bodyHas(LONG_TEXT), 'rejected 不得出现 pending 长文案').toBe(false)
    emit('H5_REJECTED_BAR=1')
  })

  it('负例自证伪：修前 guard 的朴素副本对 pending_review 零渲染', () => {
    render(<NaivePreFixBar status="pending_review" />)
    expect(bodyHas(LONG_TEXT), '修前形态不得出现长文案（否则断言无鉴别力）').toBe(false)
    emit('H5_PREFIX_RED=1')
  })
})

describe('R2 weapp 结算页（单件 + 批量）+ pending_review (#3105)', () => {
  beforeEach(() => {
    platformMock.__envState.miniProgram = true
    useCustomerToken()
    vi.spyOn(Taro, 'navigateTo').mockImplementation(() => {})
  })

  it('单件结算页出现长文案与按钮，点击走完整 weapp 路径', async () => {
    await renderWeappCheckout({ status: 'pending_review', entry: '/weapp-checkout?id=inst-1' })

    expect(bodyHas(LONG_TEXT), 'weapp 单件结算页必须出现长文案').toBe(true)
    emit('WEAPP_SINGLE_BAR=1')
    emit('WEAPP_PENDING_TEXT=1')

    const action = screen.getByText(ACTION)
    expect(action).toBeTruthy()
    emit('WEAPP_PENDING_ACTION=1')

    fireEvent.click(action)
    await waitFor(() => expect(Taro.navigateTo).toHaveBeenCalled())
    const url = Taro.navigateTo.mock.calls[0][0]?.url
    expect(url, 'weapp 跳转必须是完整页面路径').toBe('/pages-weapp/profile/edit/index')
    emit('WEAPP_PENDING_NAV=1')
  })

  it('批量结算页同样出现长文案与按钮', async () => {
    platformMock.__envState.miniProgram = true
    await renderWeappCheckout({ status: 'pending_review', entry: '/weapp-checkout' })

    expect(bodyHas(LONG_TEXT), 'weapp 批量结算页必须出现长文案').toBe(true)
    expect(screen.getByText(ACTION)).toBeTruthy()
    emit('WEAPP_BATCH_BAR=1')
  })

  it('uploaded 仍走 #2040 既有文案（条不是 pending-only 特例）', async () => {
    await renderWeappCheckout({ status: 'uploaded', entry: '/weapp-checkout?id=inst-1' })

    expect(bodyHas(UPLOADED_TEXT), 'uploaded 必须保持既有文案').toBe(true)
    expect(bodyHas(LONG_TEXT), 'uploaded 不得出现 pending 长文案').toBe(false)
    emit('WEAPP_UPLOADED_BAR=1')
  })

  it('负例自证伪：修前 guard 的朴素副本对 pending_review 零渲染', () => {
    render(<NaivePreFixBar status="pending_review" />)
    expect(bodyHas(LONG_TEXT)).toBe(false)
    emit('WEAPP_PREFIX_RED=1')
  })
})

describe('R3 订单详情两端 + pending_review：短文案、无按钮 (#3105)', () => {
  it('H5 /order/:id 只出现短文案', async () => {
    await renderH5OrderDetail('paid', 'pending_review')

    expect(bodyHas(SHORT_TEXT), 'H5 订单详情必须出现短文案').toBe(true)
    emit('ORDER_H5_BAR=1')
    emit('ORDER_SHORT_TEXT=1')
    expect(bodyHas(LONG_TEXT), 'H5 订单详情不得出现 checkout 长文案').toBe(false)
    emit('ORDER_NO_LONG_TEXT=1')
    expect(bodyHas(ACTION), '订单详情不得出现「查看审核状态」').toBe(false)
    emit('ORDER_ACTION_ABSENT=1')
  })

  it('weapp 订单详情只出现短文案（无按钮）', async () => {
    await renderWeappOrderDetail('paid', 'pending_review')

    expect(bodyHas(SHORT_TEXT), 'weapp 订单详情必须出现短文案').toBe(true)
    emit('ORDER_WEAPP_BAR=1')
    expect(bodyHas(LONG_TEXT), 'weapp 订单详情不得出现 checkout 长文案').toBe(false)
    expect(bodyHas(ACTION), 'weapp 订单详情不得出现「查看审核状态」').toBe(false)
  })

  it('已发货（shipped）两端零条', async () => {
    const h5 = await renderH5OrderDetail('shipped', 'pending_review')
    const shippedHits = [SHORT_TEXT, LONG_TEXT, ACTION].filter(bodyHas).length
    expect(shippedHits, 'H5 已发货订单不得出现核身条').toBe(0)
    h5.unmount()
    cleanup()

    await renderWeappOrderDetail('shipped', 'pending_review')
    const weappShippedHits = [SHORT_TEXT, LONG_TEXT, ACTION].filter(bodyHas).length
    expect(weappShippedHits, 'weapp 已发货订单不得出现核身条').toBe(0)
    emit('ORDER_SHIPPED_BAR=0')
  })
})

afterAll(() => {
  emit(`H5_RENDER_ERRORS=${renderErrors.length}`)
  emit(`WEAPP_RENDER_ERRORS=${renderErrors.length}`)
  emit(`ORDER_RENDER_ERRORS=${renderErrors.length}`)
})
