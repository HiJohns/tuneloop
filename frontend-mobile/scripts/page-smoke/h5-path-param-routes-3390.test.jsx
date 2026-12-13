// #3390 R1–R3：H5 其余 7 条路径参数路由必须把路径参数（旧链接/收藏/外链）交给页面。
//
// 用户契约（Decision Lock D1/D2/D3）：
//   * 路径参数旧链接经 H5 路由层唯一 owner `routes/PathParamRedirect` 落回 canonical query；
//   * 重定向必须保留既有 query（instrument / resume_pending / consent），页面真的收到；
//   * canonical query 入口不回退、canonical 路由仍挂页面本体（不自跳循环）；
//   * `#3389` 的 `/staff/instrument/:id` 在扩展 owner 后仍可用；
//   * 共享页面 .jsx 不引入 useParams（weapp 无路径参数，见 AGENTS.md #1674）。
//
// 证据形态：@testing-library 真实 render（非源码 grep），每条都内置可证伪负例
// （修前形态：`:param` 直挂页面组件 / 丢 search 的 naive 重定向）。
// 证据 token 走 process.stdout（setup.js 已 mock console.log）。
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, waitFor } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation, Navigate } from 'react-router-dom'
import { Text } from '@tarojs/components'
import { installFetchMock, makeToken, customerToken } from './mock-platform'
import { fixtures } from './fixtures'
import { discoverH5Routes } from './routes'
import PathParamRedirect from '../../src/routes/PathParamRedirect'
import ContentPage from '../../src/pages/ContentPage'
import Checkout from '../../src/pages/Checkout'
import ReceiveConfirm from '../../src/pages/ReceiveConfirm'
import ReturnConfirm from '../../src/pages/ReturnConfirm'
import MessageDetail from '../../src/pages/MessageDetail'
import StaffReceiveConfirm from '../../src/pages/StaffReceiveConfirm'
import ReturnSettlement from '../../src/pages/ReturnSettlement'
import StaffInstrumentDetail from '../../src/pages/StaffInstrumentDetail'

const emit = (token) => process.stdout.write(`${token}\n`)

const SRC = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../src')
const readSrc = (rel) => fs.readFileSync(path.join(SRC, rel), 'utf8')
const APP_SRC = readSrc('App-H5.jsx')

// G0 夹具：7 条路由的 path 形态 / canonical 形态 / 目标 id / 页面标记。
const ROUTES = [
  {
    key: 'content',
    path: '/content/:key',
    to: '/content',
    pathParam: 'key',
    queryParam: 'key',
    Page: ContentPage,
    entry: '/content/contact_us',
    canonical: '/content?key=contact_us',
    needleRe: /\/public\/settings\/contact_us(\?|$)/,
    marker: '联系我们',
  },
  {
    key: 'checkout',
    path: '/checkout/:id',
    to: '/checkout',
    pathParam: 'id',
    queryParam: 'id',
    Page: Checkout,
    entry: '/checkout/inst-1',
    canonical: '/checkout?id=inst-1',
    needleRe: /\/public\/instruments\/inst-1(\?|$)/,
    marker: '费用明细',
    customer: true,
  },
  {
    key: 'receive',
    path: '/receive/:orderId',
    to: '/receive',
    pathParam: 'orderId',
    queryParam: 'order_id',
    Page: ReceiveConfirm,
    entry: '/receive/order-1?instrument=inst-1',
    canonical: '/receive?order_id=order-1&instrument=inst-1',
    needleRe: /\/orders\/order-1(\?|$)/,
    marker: '确认收货',
  },
  {
    key: 'return',
    path: '/return/:orderId',
    to: '/return',
    pathParam: 'orderId',
    queryParam: 'order_id',
    Page: ReturnConfirm,
    entry: '/return/order-1?instrument=inst-1',
    canonical: '/return?order_id=order-1&instrument=inst-1',
    needleRe: /\/orders\/order-1(\?|$)/,
    marker: '归还乐器',
  },
  {
    key: 'message',
    path: '/messages/:id',
    to: '/message-detail',
    pathParam: 'id',
    queryParam: 'id',
    Page: MessageDetail,
    entry: '/messages/msg-1',
    canonical: '/message-detail?id=msg-1',
    needleRe: /\/notifications\/msg-1(\?|$)/,
    marker: 'MSG-TITLE-3390',
  },
  {
    key: 'staff-receive',
    path: '/staff/receiving/:orderId',
    to: '/staff/receive',
    pathParam: 'orderId',
    queryParam: 'order_id',
    Page: StaffReceiveConfirm,
    entry: '/staff/receiving/order-1?instrument=inst-1',
    canonical: '/staff/receive?order_id=order-1&instrument=inst-1',
    needleRe: /\/orders\/order-1(\?|$)/,
    marker: '接收确认',
  },
  {
    key: 'settlement',
    path: '/return-settlement/:orderId',
    to: '/return-settlement',
    pathParam: 'orderId',
    queryParam: 'order_id',
    Page: ReturnSettlement,
    entry: '/return-settlement/order-1',
    canonical: '/return-settlement?order_id=order-1',
    needleRe: /\/user\/settlements\/order-1\/calculate(\?|$)/,
    marker: '归还申请已提交',
  },
]

const jsonResp = (data) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => ({ code: 20000, data, message: 'success' }),
  text: async () => '',
  clone() { return this },
})

let fetchCalls = []

// 页面级确定性桩：内容页 / 通知详情 / 结算 / 员工乐器详情（#3389 回归）。
const stubApis = () => {
  const baseFetch = installFetchMock()
  fetchCalls = []
  const wrapped = vi.fn(async (input, init) => {
    const url = String(input)
    fetchCalls.push(url)
    if (url.includes('/public/settings/contact_us')) return jsonResp({ value: 'CONTACT-US-BODY' })
    if (/\/notifications\/msg-1(\?|$)/.test(url)) {
      return jsonResp({
        notification: {
          id: 'msg-1',
          type: 'order',
          title: 'MSG-TITLE-3390',
          content: '3390 fixture',
          status: 'read',
          created_at: '2026-12-01T00:00:00Z',
        },
      })
    }
    if (url.includes('/user/settlements/order-1/calculate')) {
      return jsonResp({ fee_items: [], actual_rent_amount: 0, actual_rent_days: 0 })
    }
    if (/\/orders\/order-1\/outbound-photos(\?|$)/.test(url)) return jsonResp({ outbound_photos: [] })
    if (url.includes('/instrument-photo-specs/')) return jsonResp({ photo_requirements: [] })
    if (/\/instruments\/inst-1\/activity-log(\?|$)/.test(url)) return jsonResp({ sessions: [] })
    if (/\/instruments\/inst-1(\?|$)/.test(url)) return jsonResp(fixtures.instrument)
    return baseFetch(input, init)
  })
  vi.stubGlobal('fetch', wrapped)
  return wrapped
}

const text = () => document.body.textContent || ''
const hit = (re) => fetchCalls.some((u) => re.test(u))
const setIdentity = (customer) => {
  window.localStorage.setItem('token', customer ? customerToken() : makeToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const pathForm = (route) => (
  <MemoryRouter initialEntries={[route.entry]}>
    <Routes>
      <Route
        path={route.path}
        element={<PathParamRedirect to={route.to} pathParam={route.pathParam} queryParam={route.queryParam} />}
      />
      <Route path={route.to} element={<route.Page />} />
    </Routes>
  </MemoryRouter>
)

// 修前形态：路径参数路由直接挂页面组件（路由匹配、参数丢失）。
const naivePathForm = (route) => (
  <MemoryRouter initialEntries={[route.entry]}>
    <Routes>
      <Route path={route.path} element={<route.Page />} />
    </Routes>
  </MemoryRouter>
)

const canonicalForm = (route) => (
  <MemoryRouter initialEntries={[route.canonical]}>
    <Routes>
      <Route path={route.to} element={<route.Page />} />
    </Routes>
  </MemoryRouter>
)

const LocationProbe = () => {
  const loc = useLocation()
  return <Text data-testid="probe-loc">{`${loc.pathname}${loc.search || ''}`}</Text>
}
const probeText = () => {
  const el = document.body.querySelector('[data-testid="probe-loc"]')
  return el ? el.textContent || '' : ''
}

const stats = {
  r1Cases: 0,
  r1Hits: 0,
  r1Wiring: 0,
  r1NaiveRed: 0,
  r1WeappImports: null,
  r2Preserved: 0,
  r2Instrument: 0,
  r2NaiveRed: 0,
  r3Hits: 0,
  r3Identity: 0,
  r3Regression: 0,
}

beforeEach(() => {
  stubApis()
})

afterEach(() => {
  cleanup()
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
})

// ---------------------------------------------------------------------------
// R1 — 7 条路径参数路由经路由层重定向后加载目标对象（每条含接线 + 真实渲染）
// ---------------------------------------------------------------------------
describe('#3390 R1 路径参数形态加载目标对象 + 接线 props', () => {
  it('R1-wiring 7 条路由接线到唯一 owner 且 props 与映射表一致', () => {
    const discovered = discoverH5Routes()
    const routeLines = APP_SRC.split('\n').filter((line) => line.includes('<Route '))
    let wired = 0
    for (const route of ROUTES) {
      const found = discovered.find((r) => r.path === route.path)
      const canonical = discovered.find((r) => r.path === route.to)
      const line = routeLines.find((l) => l.includes(`path="${route.path}"`)) || ''
      const ok = Boolean(found)
        && found.component === 'PathParamRedirect'
        && Boolean(canonical)
        && canonical.component !== 'PathParamRedirect'
        && line.includes('<PathParamRedirect')
        && line.includes(`to="${route.to}"`)
        && line.includes(`pathParam="${route.pathParam}"`)
        && line.includes(`queryParam="${route.queryParam}"`)
      if (ok) wired += 1
    }
    stats.r1Wiring = wired
    expect(wired).toBe(ROUTES.length)
  })

  for (const route of ROUTES) {
    it(`R1-${route.key} ${route.entry} 经重定向后加载目标对象`, async () => {
      setIdentity(Boolean(route.customer))
      render(pathForm(route))
      await waitFor(() => {
        expect(text()).toContain(route.marker)
      }, { timeout: 15000 })
      const usedTargetId = hit(route.needleRe)
      stats.r1Cases += 1
      if (usedTargetId) stats.r1Hits += 1
      expect(usedTargetId).toBe(true)
    })

    it(`R1-${route.key}-naive 修前形态（:param 直挂页面）不发目标 id 请求`, async () => {
      // 清空购物车：`/checkout/:id` 修前会落到批量结算，购物车条目会自带乐器请求，
      // 与「路径 id 是否被读取」无关（避免把无关请求算作命中）。
      window.localStorage.clear()
      setIdentity(Boolean(route.customer))
      render(naivePathForm(route))
      // 给 effect 一个真实的执行窗口（不是立即断言，避免「假红」）。
      await new Promise((resolve) => setTimeout(resolve, 400))
      const usedTargetId = hit(route.needleRe)
      if (!usedTargetId) stats.r1NaiveRed += 1
      expect(usedTargetId, `fetchCalls=${JSON.stringify(fetchCalls)}`).toBe(false)
    })
  }

  it('R1-weapp 被改文件不在 weapp 入口图（app.tsx 零引用 + App-H5 之外零引用）', () => {
    const entry = readSrc('app.tsx')
    const entryHits = (entry.match(/App-H5|PathParamRedirect/g) || []).length
    const all = fs.readdirSync(SRC, { recursive: true })
      .filter((rel) => typeof rel === 'string' && /\.(jsx?|tsx?)$/.test(rel))
      .filter((rel) => rel !== 'App-H5.jsx' && rel !== path.join('routes', 'PathParamRedirect.jsx'))
      .filter((rel) => {
        try {
          return /PathParamRedirect/.test(fs.readFileSync(path.join(SRC, rel), 'utf8'))
        } catch {
          return false
        }
      })
    stats.r1WeappImports = entryHits + all.length
    expect(entryHits).toBe(0)
    expect(all).toEqual([])
  })

  it('R1-summary 汇总 R1 token', () => {
    emit(`R1_CASES=${stats.r1Cases}`)
    emit(`R1_ID_FETCH_HITS=${stats.r1Hits}`)
    emit(`R1_WIRING_PROPS=${stats.r1Wiring}`)
    emit(`R1_NAIVE_PATH_FORM_RED=${stats.r1NaiveRed}`)
    emit(`R1_WEAPP_IMPORT_HITS=${stats.r1WeappImports}`)
    expect(stats.r1Cases).toBe(ROUTES.length)
    expect(stats.r1Hits).toBe(ROUTES.length)
    expect(stats.r1Wiring).toBe(ROUTES.length)
    expect(stats.r1NaiveRed).toBe(ROUTES.length)
    expect(stats.r1WeappImports).toBe(0)
  })
})

// ---------------------------------------------------------------------------
// R2 — 路径参数形态下既有 query 串保留（instrument / resume_pending / consent）
// ---------------------------------------------------------------------------
describe('#3390 R2 重定向保留既有 query 串', () => {
  it('R2-receive /receive/order-1?instrument=inst-1 同时保留 order_id 与 instrument', async () => {
    setIdentity(false)
    render(
      <MemoryRouter initialEntries={['/receive/order-1?instrument=inst-1']}>
        <Routes>
          <Route
            path="/receive/:orderId"
            element={<PathParamRedirect to="/receive" pathParam="orderId" queryParam="order_id" />}
          />
          <Route path="/receive" element={<><LocationProbe /><ReceiveConfirm /></>} />
        </Routes>
      </MemoryRouter>
    )
    await waitFor(() => {
      expect(probeText()).toContain('order_id=order-1')
    }, { timeout: 15000 })
    expect(probeText()).toContain('instrument=inst-1')
    stats.r2Preserved += 1
    // 页面真的收到 instrument：只来自 search 的乐器信息被请求出来
    await waitFor(() => {
      expect(hit(/\/public\/instruments\/inst-1(\?|$)/)).toBe(true)
    }, { timeout: 15000 })
    stats.r2Instrument += 1
  })

  it('R2-checkout /checkout/inst-1?resume_pending=p1 保留 resume_pending', async () => {
    setIdentity(true)
    render(
      <MemoryRouter initialEntries={['/checkout/inst-1?resume_pending=p1']}>
        <Routes>
          <Route path="/checkout/:id" element={<PathParamRedirect to="/checkout" pathParam="id" queryParam="id" />} />
          <Route path="/checkout" element={<LocationProbe />} />
        </Routes>
      </MemoryRouter>
    )
    await waitFor(() => {
      expect(probeText()).toContain('id=inst-1')
    })
    expect(probeText()).toContain('resume_pending=p1')
    stats.r2Preserved += 1
  })

  it('R2-content /content/contact_us?consent=1 保留 consent', async () => {
    setIdentity(false)
    render(
      <MemoryRouter initialEntries={['/content/contact_us?consent=1']}>
        <Routes>
          <Route path="/content/:key" element={<PathParamRedirect to="/content" pathParam="key" queryParam="key" />} />
          <Route path="/content" element={<LocationProbe />} />
        </Routes>
      </MemoryRouter>
    )
    await waitFor(() => {
      expect(probeText()).toContain('key=contact_us')
    })
    expect(probeText()).toContain('consent=1')
    stats.r2Preserved += 1
  })

  it('R2-naive 可证伪负例：丢 search 的 naive 重定向后探针无 instrument', async () => {
    setIdentity(false)
    const NaiveDropSearchRedirect = () => <Navigate to="/receive" replace />
    render(
      <MemoryRouter initialEntries={['/receive/order-1?instrument=inst-1']}>
        <Routes>
          <Route path="/receive/:orderId" element={<NaiveDropSearchRedirect />} />
          <Route path="/receive" element={<LocationProbe />} />
        </Routes>
      </MemoryRouter>
    )
    await waitFor(() => {
      expect(probeText()).toContain('/receive')
    })
    expect(probeText()).not.toContain('instrument=inst-1')
    stats.r2NaiveRed += 1
  })

  it('R2-summary 汇总 R2 token', () => {
    emit(`R2_SEARCH_PRESERVED=${stats.r2Preserved}`)
    emit(`R2_PAGE_RECEIVES_INSTRUMENT=${stats.r2Instrument}`)
    emit(`R2_NAIVE_DROP_SEARCH_RED=${stats.r2NaiveRed}`)
    expect(stats.r2Preserved).toBe(3)
    expect(stats.r2Instrument).toBe(1)
    expect(stats.r2NaiveRed).toBe(1)
  })
})

// ---------------------------------------------------------------------------
// R3 — canonical query 不回退 + canonical 路由身份 + #3389 回归
// ---------------------------------------------------------------------------
describe('#3390 R3 query 形态不回退 + canonical 身份 + #3389 回归', () => {
  for (const route of ROUTES) {
    it(`R3-${route.key} ${route.canonical} 仍加载目标对象`, async () => {
      setIdentity(Boolean(route.customer))
      render(canonicalForm(route))
      await waitFor(() => {
        expect(text()).toContain(route.marker)
      }, { timeout: 15000 })
      const usedTargetId = hit(route.needleRe)
      if (usedTargetId) stats.r3Hits += 1
      expect(usedTargetId).toBe(true)
    })
  }

  it('R3-identity 7 条 canonical 路由仍解析为页面本体（非重定向）', () => {
    const discovered = discoverH5Routes()
    let identity = 0
    for (const route of ROUTES) {
      const canonical = discovered.find((r) => r.path === route.to)
      if (canonical && canonical.component === route.Page.name) identity += 1
    }
    stats.r3Identity = identity
    expect(identity).toBe(ROUTES.length)
  })

  it('R3-3389 /staff/instrument/inst-1 在扩展 owner 后仍可用', async () => {
    setIdentity(false)
    render(
      <MemoryRouter initialEntries={['/staff/instrument/inst-1']}>
        <Routes>
          <Route path="/staff/instrument/:id" element={<PathParamRedirect to="/staff/instrument" />} />
          <Route path="/staff/instrument" element={<StaffInstrumentDetail />} />
        </Routes>
      </MemoryRouter>
    )
    await waitFor(() => {
      expect(text()).toContain(fixtures.instrument.sn)
    }, { timeout: 15000 })
    stats.r3Regression = 1
  })

  it('R3-summary 汇总 R3 token', () => {
    emit(`R3_QUERY_FETCH_HITS=${stats.r3Hits}`)
    emit(`R3_CANONICAL_IDENTITY=${stats.r3Identity}`)
    emit(`R3_3389_REGRESSION=${stats.r3Regression}`)
    expect(stats.r3Hits).toBe(ROUTES.length)
    expect(stats.r3Identity).toBe(ROUTES.length)
    expect(stats.r3Regression).toBe(1)
  })
})
