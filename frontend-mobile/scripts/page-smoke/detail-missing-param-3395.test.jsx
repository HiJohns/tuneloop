// #3395 R1–R3：H5 /instrument 与 weapp 详情页「缺参直达」终止态（jsdom 真实渲染）。
//
// 用户契约（Accepted Plan D1–D4）：
//   1) 缺参（无 id / `?id=` / `?id=null` / `?id=undefined`）→ 渲染既有终止文案
//      「乐器不存在」，**零业务请求**（含 staff 的 audit-logs），不渲染「加载中...」、
//      不渲染详情/可交互区块。
//   2) 带参主链路零回归：`/instrument?id=inst-1` 正常渲染详情，三段请求各命中一次。
//   3) 可证伪：同文件内联复刻「修前形态」（无条件取数 + 渲染详情）必须被探针判红。
//
// 证据 token 走 process.stdout（page-smoke 的 setup 已 mock console.log）。
import { useState, useEffect } from 'react'
import { describe, it, expect, afterEach, beforeEach } from 'vitest'
import { render, cleanup, waitFor, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useSearchParams } from 'react-router-dom'
import Taro from '@tarojs/taro'
import { View, Text } from '@tarojs/components'
import DetailH5 from '../../src/pages/Detail'
import DetailWeapp from '../../src/pages-weapp/Detail'
import { apiFetch, getToken } from '../../src/services/api'
import { env } from '../../src/platform'
import { installFetchMock } from './mock-platform'
import { discoverH5Routes } from './routes'

const emit = (token) => process.stdout.write(`${token}\n`)

let fetchMock = null

// 请求判定一律用 URL 精确形态：无效 id 请求的 id 段为空、`undefined` 或 `null`
// （修前的 weapp 取参得 undefined，会请求 `/public/instruments/undefined`）。
const INVALID_ID_RE = /\/public\/instruments\/(?:undefined|null)?(?:\/|$)/
const calls = () => (fetchMock ? fetchMock.mock.calls : [])
const urlOf = (call) => String(call[0])
const invalidIdCalls = () => calls().filter((c) => INVALID_ID_RE.test(urlOf(c)))
const suffixCalls = (suffix) => calls().filter((c) => urlOf(c).endsWith(suffix))

// ---------------------------------------------------------------------------
// 修前形态负例：复刻「effect 无条件取数 + 渲染详情」的老实现。
// 与生产实现无共享代码，只用于证明判据可证伪（R1/R3 NAIVE_PANEL_RED）。
// ---------------------------------------------------------------------------
function NaiveH5Detail() {
  const [searchParams] = useSearchParams()
  const id = searchParams.get('id') || ''
  const [loading, setLoading] = useState(true)
  useEffect(() => {
    const run = async () => {
      try {
        await Promise.all([
          apiFetch(`${env.apiBaseUrl}/public/instruments/${id}`),
          apiFetch(`${env.apiBaseUrl}/public/instruments/${id}/display-media`),
          apiFetch(`${env.apiBaseUrl}/public/instruments/${id}/pricing-v2`),
        ])
      } catch {}
      setLoading(false)
    }
    run()
  }, [id])
  if (loading) return <View className="p-4">加载中...</View>
  return <View className="p-4"><Text>乐器详情</Text></View>
}

function NaiveWeappDetail() {
  const instance = Taro.getCurrentInstance()
  const { id } = instance.router?.params || {}
  const [loading, setLoading] = useState(true)
  useEffect(() => {
    const run = async () => {
      try {
        await Promise.all([
          apiFetch(`${env.apiBaseUrl}/public/instruments/${id}`),
          apiFetch(`${env.apiBaseUrl}/public/instruments/${id}/display-media`),
          apiFetch(`${env.apiBaseUrl}/public/instruments/${id}/pricing-v2`),
        ])
      } catch {}
      setLoading(false)
    }
    run()
  }, [id])
  if (loading) return <View style={{ padding: 16 }}>加载中...</View>
  return <View style={{ padding: 16 }}><Text>立即租赁</Text></View>
}

const renderH5 = (entry) => render(
  <MemoryRouter initialEntries={[entry]}>
    <Routes>
      <Route path="/instrument" element={<DetailH5 />} />
    </Routes>
  </MemoryRouter>,
)

describe('R1 H5 /instrument 缺参终止态 (#3395)', () => {
  beforeEach(() => { fetchMock = installFetchMock() })
  afterEach(() => { cleanup() })

  it('R1-1 无 id：终止文案 + 零请求 + 无 spinner/详情区块', async () => {
    renderH5('/instrument')
    await waitFor(() => { expect(screen.getByText('乐器不存在')).toBeTruthy() })
    expect(screen.queryByText('加载中...')).toBe(null)
    expect(screen.queryByText('乐器详情')).toBe(null)
    expect(screen.queryByTestId('detail-title')).toBe(null)
    expect(screen.queryByTestId('detail-cart-entry')).toBe(null)
    expect(calls().length).toBe(0)
    emit('R1_TERMINAL_TEXT=1')
    emit('R1_NO_SPINNER=1')
    emit('R1_NO_DETAIL_CONTROLS=1')
    emit('R1_ZERO_FETCH_CALLS=1')
  })

  it('R1-2 空 id（`?id=`）：同终止态，零请求', async () => {
    renderH5('/instrument?id=')
    await waitFor(() => { expect(screen.getByText('乐器不存在')).toBeTruthy() })
    expect(calls().length).toBe(0)
    emit('R1_EMPTY_ID_TERMINAL=1')
  })

  it('R1-3 `?id=null` 字面量：归一化为缺参，不发 `/public/instruments/null`', async () => {
    renderH5('/instrument?id=null')
    await waitFor(() => { expect(screen.getByText('乐器不存在')).toBeTruthy() })
    expect(calls().length).toBe(0)
    expect(calls().some((c) => urlOf(c).endsWith('/public/instruments/null'))).toBe(false)
    emit('R1_NULL_LITERAL_TERMINAL=1')
  })

  it('R1-4 `?id=undefined` 字面量：归一化为缺参，不发 `/public/instruments/undefined`', async () => {
    renderH5('/instrument?id=undefined')
    await waitFor(() => { expect(screen.getByText('乐器不存在')).toBeTruthy() })
    expect(calls().length).toBe(0)
    expect(calls().some((c) => urlOf(c).endsWith('/public/instruments/undefined'))).toBe(false)
    emit('R1_UNDEFINED_LITERAL_TERMINAL=1')
  })

  it('R1-5 可证伪负例：修前形态（无条件取数 + 渲染详情）被探针判红', async () => {
    render(<MemoryRouter initialEntries={['/instrument']}><NaiveH5Detail /></MemoryRouter>)
    await waitFor(() => { expect(screen.getByText('乐器详情')).toBeTruthy() })
    expect(invalidIdCalls().length).toBeGreaterThanOrEqual(3)
    expect(screen.queryByText('乐器不存在')).toBe(null)
    emit('R1_NAIVE_PANEL_RED=1')
    emit(`R1_NAIVE_INVALID_ID_CALLS=${invalidIdCalls().length}`)
  })
})

describe('R2 H5 带参主链路零回归 (#3395)', () => {
  beforeEach(() => { fetchMock = installFetchMock() })
  afterEach(() => { cleanup() })

  it('R2-1 `/instrument?id=inst-1` 渲染详情，三段请求各一次，canonical 路由仍接线', async () => {
    renderH5('/instrument?id=inst-1')
    await waitFor(() => { expect(screen.getByTestId('detail-title')).toBeTruthy() })
    expect(screen.getByText('乐器详情')).toBeTruthy()
    expect(suffixCalls('/public/instruments/inst-1').length).toBe(1)
    expect(suffixCalls('/display-media').length).toBe(1)
    expect(suffixCalls('/pricing-v2').length).toBe(1)
    const wired = discoverH5Routes().filter((r) => r.path === '/instrument' && r.component === 'Detail')
    expect(wired.length).toBe(1)
    expect(getToken()).toBeTruthy()
    emit('R2_DETAIL_RENDERED=1')
    emit('R2_INSTRUMENT_REQUEST=1')
    emit('R2_DISPLAY_MEDIA_REQUEST=1')
    emit('R2_PRICING_V2_REQUEST=1')
    emit('R2_ROUTE_WIRED=1')
  })
})

describe('R3 weapp 详情页对等面 (#3395)', () => {
  beforeEach(() => { fetchMock = installFetchMock() })
  afterEach(() => { cleanup() })

  it('R3-1 缺参：终止文案 + 零请求（mount 与 useDidShow 均被拦住）', async () => {
    window.history.replaceState({}, '', '/pages-weapp/detail/index')
    render(<DetailWeapp />)
    await waitFor(() => { expect(screen.getByText('乐器不存在')).toBeTruthy() })
    expect(screen.queryByText('加载中...')).toBe(null)
    expect(screen.queryByTestId('detail-title')).toBe(null)
    expect(screen.queryByText('立即租赁')).toBe(null)
    expect(calls().length).toBe(0)
    emit('R3_WEAPP_TERMINAL_TEXT=1')
    emit('R3_WEAPP_NO_SPINNER=1')
    emit('R3_WEAPP_NO_DETAIL_CONTROLS=1')
    emit('R3_WEAPP_ZERO_FETCH_CALLS=1')
  })

  it('R3-2 带参回归：`?id=inst-1` 正常渲染详情', async () => {
    window.history.replaceState({}, '', '/?id=inst-1')
    render(<DetailWeapp />)
    await waitFor(() => { expect(screen.getByTestId('detail-title')).toBeTruthy() })
    expect(screen.queryByText('乐器不存在')).toBe(null)
    emit('R3_WEAPP_WITH_PARAM_DETAIL=1')
  })

  it('R3-3 可证伪负例：修前形态（无条件取数 + 渲染详情）被探针判红', async () => {
    window.history.replaceState({}, '', '/pages-weapp/detail/index')
    render(<NaiveWeappDetail />)
    await waitFor(() => { expect(screen.getByText('立即租赁')).toBeTruthy() })
    expect(invalidIdCalls().length).toBeGreaterThanOrEqual(1)
    expect(screen.queryByText('乐器不存在')).toBe(null)
    emit('R3_WEAPP_NAIVE_PANEL_RED=1')
    emit(`R3_WEAPP_NAIVE_INVALID_ID_CALLS=${invalidIdCalls().length}`)
  })
})
