// #3389 R1–R3：H5 `/staff/instrument/:id`（路径参数形态）不得永久停在「加载中...」。
//
// 用户契约（Decision Lock D1/D2/D3）：
//   * 路径参数旧链接（收藏夹/外链/手输）经 H5 路由层 PathParamRedirect 落回唯一 query 形态；
//   * 无 id（无 query / 空段）落到既有终止态「乐器不存在」，不再空转；
//   * `?id=` 主链路与 `/staff/instrument/new`（静态段优先）零回退；
//   * 共享页面 .jsx 不引入 useParams（weapp 无路径参数，见 AGENTS.md #1674）。
//
// 证据形态：@testing-library 真实 render（非源码 grep），并内置可证伪负例
// （修前形态：`:id` 直挂组件、effect 早退 + loading 恒 true）证明断言不是恒真。
// 证据 token 走 process.stdout（setup.js 已 mock console.log）。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, waitFor } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useSearchParams } from 'react-router-dom'
import { useEffect, useState } from 'react'
import { View, Text } from '@tarojs/components'
import { installFetchMock } from './mock-platform'
import { discoverH5Routes } from './routes'
import PathParamRedirect from '../../src/routes/PathParamRedirect'
import StaffInstrumentDetail from '../../src/pages/StaffInstrumentDetail'

const emit = (token) => process.stdout.write(`${token}\n`)

const SN = '32143124153'

// G0 夹具（计划 R1/R2/R3 共用）
const INSTRUMENT = {
  id: 'inst-1',
  sn: SN,
  name: '演奏级小提琴',
  stock_status: 'available',
  category_name: '小提琴',
  level_name: '专业',
  site_name: '朝阳网点',
  pricing: '[]',
  properties: {},
  images: [],
}

const jsonResp = (data) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => ({ code: 20000, data, message: 'success' }),
  text: async () => '',
  clone() { return this },
})

let fetchCalls = []

// /api/instruments/<id> 与 /api/instruments/<id>/activity-log 必须有确定性响应：
// 缺后者会落到 installFetchMock 的通用桩 {list:[]}，使 sessions 分支失真。
const stubStaffApis = () => {
  const baseFetch = installFetchMock()
  fetchCalls = []
  const wrapped = vi.fn(async (input, init) => {
    const url = String(input)
    fetchCalls.push(url)
    if (/\/instruments\/inst-1\/activity-log$/.test(url)) return jsonResp({ sessions: [] })
    if (/\/instruments\/inst-1$/.test(url)) return jsonResp(INSTRUMENT)
    return baseFetch(input, init)
  })
  vi.stubGlobal('fetch', wrapped)
  return wrapped
}

const text = () => document.body.textContent || ''
const spins = () => /加载中/.test(text())
const detailRendered = () => text().includes(SN)
const instrumentCalls = () => fetchCalls.filter((u) => u.includes('/instruments/'))

// 修前形态负例 A：路径参数路由直接挂组件本体（路由匹配、参数丢失）。
const NaivePathForm = () => (
  <MemoryRouter initialEntries={['/staff/instrument/inst-1']}>
    <Routes>
      <Route path="/staff/instrument/:id" element={<StaffInstrumentDetail />} />
    </Routes>
  </MemoryRouter>
)

// 修前形态负例 B：effect 遇空 id 直接 return，loading 恒 true（#3389 原始缺陷形态）。
const NaiveLegacyDetail = () => {
  const [searchParams] = useSearchParams()
  const id = searchParams.get('id') || ''
  const [loading] = useState(true)
  useEffect(() => {
    if (!id) return
  }, [id])
  if (loading) {
    return (
      <View>
        <Text>加载中...</Text>
      </View>
    )
  }
  return (
    <View>
      <Text>乐器不存在</Text>
    </View>
  )
}

beforeEach(() => {
  stubStaffApis()
})

afterEach(() => {
  cleanup()
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
})

describe('#3389 R1 路径参数形态经路由层兼容后加载出该乐器详情', () => {
  it('R1-1 App-H5 接线：/staff/instrument/:id 指向 PathParamRedirect', () => {
    const routes = discoverH5Routes()
    const pathRoute = routes.find((r) => r.path === '/staff/instrument/:id')
    expect(pathRoute).toBeTruthy()
    expect(pathRoute.component).toBe('PathParamRedirect')
    expect(routes.find((r) => r.path === '/staff/instrument').component).toBe('StaffInstrumentDetail')
    emit('R1_ROUTE_WIRED=1')
  })

  it('R1-2 /staff/instrument/inst-1 重定向到 query 形态并渲染该乐器 SN', async () => {
    render(
      <MemoryRouter initialEntries={['/staff/instrument/inst-1']}>
        <Routes>
          <Route path="/staff/instrument/:id" element={<PathParamRedirect to="/staff/instrument" />} />
          <Route path="/staff/instrument" element={<StaffInstrumentDetail />} />
        </Routes>
      </MemoryRouter>
    )

    await waitFor(() => {
      expect(detailRendered()).toBe(true)
    })
    expect(instrumentCalls().some((u) => /\/instruments\/inst-1(\?|$)/.test(u))).toBe(true)
    expect(spins()).toBe(false)
    emit('R1_FETCH_USED_ID=1')
    emit('R1_DETAIL_RENDERED=1')
  })

  it('R1-3 可证伪负例：修前形态（:id 直挂组件）不发请求、无 SN，证明断言非恒真', async () => {
    render(<NaivePathForm />)
    // 修前形态下 id 恒为空：既不会发出 /instruments/<id> 请求，也渲染不出 SN
    // （D3 之后落到终止态，修前为永久「加载中」，两者都不是详情）。
    await waitFor(() => {
      expect(text()).toContain('乐器不存在')
    })
    expect(detailRendered()).toBe(false)
    expect(instrumentCalls().length).toBe(0)
    emit('R1_NAIVE_PATH_FORM_RED=1')
  })
})

describe('#3389 R2 缺 id 不再永久加载，落到终止态', () => {
  it('R2-1 /staff/instrument（无 query）渲染「乐器不存在」且无「加载中」', async () => {
    render(
      <MemoryRouter initialEntries={['/staff/instrument']}>
        <Routes>
          <Route path="/staff/instrument" element={<StaffInstrumentDetail />} />
        </Routes>
      </MemoryRouter>
    )
    await waitFor(() => {
      expect(text()).toContain('乐器不存在')
    })
    expect(spins()).toBe(false)
    emit('R2_EMPTY_ID_TERMINAL=1')
    emit('R2_NO_SPINNER=1')
  })

  it('R2-2 /staff/instrument/（空段）同样落到终止态', async () => {
    render(
      <MemoryRouter initialEntries={['/staff/instrument/']}>
        <Routes>
          <Route path="/staff/instrument" element={<StaffInstrumentDetail />} />
        </Routes>
      </MemoryRouter>
    )
    await waitFor(() => {
      expect(text()).toContain('乐器不存在')
    })
    expect(spins()).toBe(false)
    emit('R2_TRAILING_SLASH_TERMINAL=1')
  })

  it('R2-3 可证伪负例：修前 effect 形态（if (!id) return）仍转圈', async () => {
    render(
      <MemoryRouter initialEntries={['/staff/instrument']}>
        <Routes>
          <Route path="/staff/instrument" element={<NaiveLegacyDetail />} />
        </Routes>
      </MemoryRouter>
    )
    await waitFor(() => {
      expect(spins()).toBe(true)
    })
    expect(text()).not.toContain('乐器不存在')
    emit('R2_NAIVE_SPINNER_RED=1')
  })
})

describe('#3389 R3 唯一 query 形态与静态段不回退', () => {
  it('R3-1 /staff/instrument?id=inst-1 仍加载详情', async () => {
    render(
      <MemoryRouter initialEntries={['/staff/instrument?id=inst-1']}>
        <Routes>
          <Route path="/staff/instrument" element={<StaffInstrumentDetail />} />
        </Routes>
      </MemoryRouter>
    )
    await waitFor(() => {
      expect(detailRendered()).toBe(true)
    })
    emit('R3_QUERY_FORM_LOADS=1')
  })

  it('R3-2 canonical /staff/instrument 仍是组件本体（不是重定向，避免自跳循环）', () => {
    const routes = discoverH5Routes()
    const canonical = routes.find((r) => r.path === '/staff/instrument')
    expect(canonical).toBeTruthy()
    expect(canonical.component).not.toBe('PathParamRedirect')
    expect(canonical.component).toBe('StaffInstrumentDetail')
    emit('R3_CANONICAL_NOT_REDIRECT=1')
  })

  it('R3-3 /staff/instrument/new 静态段仍映射表单页，未被 :id 抢占', () => {
    const routes = discoverH5Routes()
    const form = routes.find((r) => r.path === '/staff/instrument/new')
    expect(form).toBeTruthy()
    expect(form.component).toBe('StaffInstrumentForm')
    emit('R3_NEW_ROUTE_IS_FORM=1')
  })
})
