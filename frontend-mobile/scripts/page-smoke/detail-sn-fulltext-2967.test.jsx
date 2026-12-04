// #2967 R1/R2：乐器详情页「识别码」全文可读（jsdom 真实渲染，H5 + weapp 两种页面实现）。
//
// 断言的用户契约（Decision Lock D1/D2/D3/D4/D6）：
//   1) 信息卡新增只读「识别码」行（`data-testid="detail-sn"`），展示完整 `sn`：
//      无 truncate + `whiteSpace:normal` + `wordBreak:break-all`（长码即使无断点也折行）。
//   2) 标题保持单行省略（H5 `truncate` / weapp `nowrap+ellipsis`），#1842「标题与押金不交叠」不回退。
//   3) 旧形态（truncate + nowrap）必须被判假 —— 用例不得自证真。
//
// fixture 口径（D3）：`/api/public/instruments/:id` 的生产响应**不返回 name**
// （`backend/handlers/public.go`），因此顾客端标题实际渲染 `sn`；本用例打桩的乐器
// 必须同样**没有 name**，否则断言会被 `fixtures.instrument.name` 掩盖而恒真。
//
// 同一文件覆盖两端形态：`platform` mock 取 `index.weapp` 实现并暴露可切换的
// `__envState.miniProgram`（沿用 cart-item-nav-2963 写法）；R1 渲染
// `pages/Detail.jsx`（H5，MemoryRouter 真实路由），R2 渲染 `pages-weapp/Detail.jsx`
// （weapp 页面实现，路由参数经 taro-stub 的 `window.location.search` 注入）。
// 证据 token 走 process.stdout（page-smoke 的 setup 已 mock console.log）。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, waitFor } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import * as platformMock from '../../src/platform'
import DetailH5 from '../../src/pages/Detail'
import DetailWeapp from '../../src/pages-weapp/Detail'
import { fixtures } from './fixtures'
import { customerToken, installFetchMock } from './mock-platform'

vi.mock('../../src/platform', async () => {
  const weapp = await import('../../src/platform/index.weapp')
  const browser = await import('../../src/platform/browser')
  const state = { miniProgram: false }
  // env 取 weapp 形态并暴露可切换的 isMiniProgram；其余 API 取浏览器实现，
  // 使 jsdom 下的数据链路仍走真实 `fetch`（由用例 stubGlobal 打桩）。
  const env = { ...weapp.env, apiBaseUrl: '/api' }
  Object.defineProperty(env, 'isMiniProgram', { get: () => state.miniProgram, configurable: true })
  return { ...weapp, ...browser, env, __envState: state }
})

const emit = (token) => process.stdout.write(`${token}\n`)

// 与 #2963 同一 fixture：无可断点的长识别码（保证「即便无断点也折行」的语义被真实覆盖）。
const LONG_SN = 'TL-2026-0001234567890-ABCDEFG'

// 生产契约：公开详情响应无 `name` 字段（见文件头 fixture 口径）。
const longInstrument = {
  id: 'inst-long',
  sn: LONG_SN,
  category_name: '吉他',
  level_name: '专业',
  deposit: 10000,
  daily_rent: 1000,
  images: [],
  cover_image: '',
  poster: '',
  stock_status: 'available',
  site_name: '测试网点',
  site_address: '测试地址',
  site_phone: '13800000000',
  description: '长识别码详情页渲染',
}

const jsonResponse = (data, code = 20000) => ({
  ok: code === 20000,
  status: code === 20000 ? 200 : 400,
  headers: { get: () => 'application/json' },
  json: async () => ({ code, data, message: code === 20000 ? 'success' : 'mock error' }),
  text: async () => '',
  clone() { return this },
})

// 详情页三段并行请求（instruments / display-media / pricing-v2）+ 登录身份链路。
// 未命中的 URL 回落到 page-smoke 的默认 mock（保持既有用例口径）。
const stubDetailFetch = () => {
  const baseFetch = installFetchMock()
  vi.stubGlobal('fetch', vi.fn(async (input, init) => {
    const url = String(input)
    if (url.includes('/public/instruments/inst-long/pricing-v2')) return jsonResponse(fixtures.pricingV2)
    if (url.includes('/public/instruments/inst-long/display-media')) return jsonResponse({ images: [] })
    if (url.includes('/public/instruments/inst-long')) return jsonResponse(longInstrument)
    if (url.includes('/orders/by-instrument-sn')) return jsonResponse(null)
    if (url.includes('/users/me')) return jsonResponse({ ...fixtures.user, role: 'USER', oid: '', tid: '' })
    return baseFetch(input, init)
  }))
}

// 识别码「全文可见」的可执行判定（R1-3 用它证伪旧形态，避免断言恒真）。
const fullCodeVisible = (el) => {
  if (!el) return false
  if (/\btruncate\b/.test(String(el.className || ''))) return false
  if (el.style.whiteSpace !== 'normal') return false
  if (el.style.wordBreak !== 'break-all') return false
  return true
}

const byTestId = (container, id) => Array.from(container.querySelectorAll(`[data-testid="${id}"]`))

// 等待锚点渲染：详情页要等三段并行请求落地后才有信息卡，默认 1s 的 waitFor
// 在全量 `npm run smoke` 的并行 worker 下会偶发超时（flaky），故显式放宽。
const waitForNode = (container, id) => waitFor(() => {
  const el = container.querySelector(`[data-testid="${id}"]`)
  expect(el).toBeTruthy()
  return el
}, { timeout: 15000 })

const renderH5Detail = () => render(
  <MemoryRouter initialEntries={['/instrument?id=inst-long']}>
    <Routes>
      <Route path="/instrument" element={<DetailH5 />} />
    </Routes>
  </MemoryRouter>
)

describe('乐器详情页识别码全文 (#2967 R1 H5)', () => {
  beforeEach(() => {
    platformMock.__envState.miniProgram = false
    stubDetailFetch()
    // 详情页/加购属顾客域（#2962）：显式使用顾客 token。
    window.localStorage.setItem('token', customerToken())
    window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
  })
  afterEach(() => {
    cleanup()
    vi.unstubAllGlobals()
    vi.restoreAllMocks()
  })

  it('R1-1 长识别码全文可见：文本一致 + 无 truncate + 可换行', async () => {
    const { container } = renderH5Detail()
    const sn = await waitForNode(container, 'detail-sn')
    expect(sn.textContent.trim()).toBe(LONG_SN)
    expect(sn.textContent.trim().length).toBe(LONG_SN.length)
    expect(String(sn.className)).not.toContain('truncate')
    expect(sn.style.whiteSpace).toBe('normal')
    expect(sn.style.wordBreak).toBe('break-all')
    expect(fullCodeVisible(sn)).toBe(true)
    emit('H5_SN_FULL_TEXT=1')
    emit('H5_SN_NO_TRUNCATE=1')
    emit(`H5_SN_WORD_BREAK=${sn.style.wordBreak}`)
  })

  it('R1-2 #1842 不回退：标题仍是独立节点且单行省略，押金仍在信息卡', async () => {
    const { container } = renderH5Detail()
    const sn = await waitForNode(container, 'detail-sn')
    const title = await waitForNode(container, 'detail-title')
    expect(title).not.toBe(sn)
    expect(byTestId(container, 'detail-sn').length).toBe(1)
    expect(byTestId(container, 'detail-title').length).toBe(1)
    expect(String(title.className)).toContain('truncate')
    expect(String(sn.className)).not.toContain('truncate')
    expect(container.textContent).toContain('押金 ¥')
    emit('H5_TITLE_SINGLE_LINE=1')
    emit('H5_DEPOSIT_PRESENT=1')
  })

  it('R1-3 旧形态负例：truncate + nowrap 节点必须判假（断言不自证真）', async () => {
    const old = document.createElement('span')
    old.className = 'text-2xl font-black text-black tracking-wide truncate block'
    old.style.whiteSpace = 'nowrap'
    document.body.appendChild(old)
    expect(fullCodeVisible(old)).toBe(false)
    // 只把内联换行打开、className 仍带 truncate → 依旧判假（单行省略仍生效）
    old.style.whiteSpace = 'normal'
    old.style.wordBreak = 'break-all'
    expect(fullCodeVisible(old)).toBe(false)
    old.className = 'text-2xl font-black text-black tracking-wide block'
    expect(fullCodeVisible(old)).toBe(true)
    document.body.removeChild(old)
    emit('NAIVE_TRUNCATE_RED=1')
  })
})

describe('乐器详情页识别码全文 (#2967 R2 weapp)', () => {
  beforeEach(() => {
    platformMock.__envState.miniProgram = true
    stubDetailFetch()
    window.localStorage.setItem('token', customerToken())
    window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
    // weapp 页面经 Taro.getCurrentInstance().router.params 读取 id（taro-stub 从 search 解析）。
    window.history.replaceState({}, '', '/?id=inst-long')
  })
  afterEach(() => {
    cleanup()
    vi.unstubAllGlobals()
    vi.restoreAllMocks()
  })

  it('R2-1 weapp 详情页：识别码全文可读，标题单行省略保留，押金仍在', async () => {
    const { container } = render(<DetailWeapp />)
    const sn = await waitForNode(container, 'detail-sn')
    const title = await waitForNode(container, 'detail-title')
    expect(sn.textContent.trim()).toBe(LONG_SN)
    expect(sn.textContent.trim().length).toBe(LONG_SN.length)
    expect(sn.style.whiteSpace).toBe('normal')
    expect(sn.style.wordBreak).toBe('break-all')
    expect(fullCodeVisible(sn)).toBe(true)
    // #1842：标题仍是 nowrap + ellipsis 单行省略
    expect(String(sn.className || '')).not.toContain('truncate')
    expect(title.style.whiteSpace).toBe('nowrap')
    expect(title.style.textOverflow).toBe('ellipsis')
    expect(container.textContent).toContain('押金 ¥')
    emit('WEAPP_SN_FULL_TEXT=1')
    emit(`WEAPP_SN_WORD_BREAK=${sn.style.wordBreak}`)
    emit('WEAPP_TITLE_ELLIPSIS_KEPT=1')
    emit('WEAPP_DEPOSIT_PRESENT=1')
  })
})
