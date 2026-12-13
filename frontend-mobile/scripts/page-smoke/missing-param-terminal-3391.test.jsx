// #3391 R1–R3：`/receive` 与 `/content` 缺参直达（手输地址 / 外链 / 截断分享）时的
// 「缺参终止态」契约。
//
// 断言的用户面契约（Accepted Plan #3391 §D2 / §D3 + Verification Matrix R1–R3）：
//   1. `/receive` 缺 `order_id`（含 `?order_id=`、`?order_id=null`）不得出现「加载中...」，
//      必须渲染既有终止文案「订单不存在」，且**零**业务请求（`/orders/`、`/public/instruments/`）；
//   2. `/content` 缺 `key`（含 `?key=`）同样不得停在「加载中...」，必须渲染「暂无内容」，
//      且零 `/public/settings/` 请求；
//   3. 带参主链路零回归：`/receive?order_id=…` 仍加载订单费用块、`/content?key=…` 仍渲染正文；
//      canonical 路由仍直接指向两个组件本体（`discoverH5Routes()`）；
//   4. 可假性：同文件内联复刻修前形态（无终止分支）在同一入口下**必然**出现「加载中...」，
//      证明 R1/R2 的判据不是恒真断言。
//
// 证据 token 走 process.stdout（page-smoke 的 setup.js 已 mock console.log）。
import { describe, it, expect, afterEach } from 'vitest'
import { render, cleanup, waitFor, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useSearchParams } from 'react-router-dom'
import { useState, useEffect } from 'react'
import { View, Text } from '@tarojs/components'
import { apiFetch } from '../../src/services/api'
import { env } from '../../src/platform'
import { fixtures } from './fixtures'
import { discoverH5Routes } from './routes'
import ReceiveConfirm from '../../src/pages/ReceiveConfirm'
import ContentPage from '../../src/pages/ContentPage'

const emit = (token) => process.stdout.write(`${token}\n`)

const SPINNER = '加载中...'
const RECEIVE_TERMINAL = '订单不存在'
const CONTENT_TERMINAL = '暂无内容'

// 业务请求判定串（缺参形态必须一次都不发）
const RECEIVE_BUSINESS = ['/orders/', '/public/instruments/']
const CONTENT_BUSINESS = ['/public/settings/']

const fetchCallUrls = () => (global.fetch?.mock?.calls || []).map((call) => String(call[0]))

const isBusinessRequest = (url, needles) => needles.some((needle) => url.includes(needle))

// 单次渲染窗口内命中的业务请求数（按渲染前的水位切分，避免跨用例串扰）。
const businessRequestsSince = (mark, needles) =>
  fetchCallUrls().slice(mark).filter((url) => isBusinessRequest(url, needles)).length

const renderAt = (entry, path, element) =>
  render(
    <MemoryRouter initialEntries={[entry]}>
      <Routes>
        <Route path={path} element={element} />
      </Routes>
    </MemoryRouter>,
  )

afterEach(() => {
  cleanup()
})

// ---------------------------------------------------------------------------
// 修前形态负例：内联复刻修复前的 `ReceiveConfirm`（`useState(true)` +
// 「有参才取数」+ 无缺参终止分支）。若该组件在缺参入口下**不**转圈，说明
// 「永久 spinner」这一判据失效，R1 的绿也就不再可信。
// ---------------------------------------------------------------------------
function NaiveReceiveConfirm() {
  const [searchParams] = useSearchParams()
  const raw = searchParams.get('order_id') || ''
  const orderId = raw === 'null' || raw === 'undefined' ? '' : raw
  const [loading, setLoading] = useState(true)
  useEffect(() => {
    const fetchData = async () => {
      try {
        await apiFetch(`${env.apiBaseUrl}/orders/${orderId}`)
      } catch {
        // 负例只复刻控制流，错误处理与本缺陷无关
      }
      setLoading(false)
    }
    if (orderId) fetchData()
  }, [orderId])
  if (loading) {
    return (
      <View>
        <Text>{SPINNER}</Text>
      </View>
    )
  }
  return (
    <View>
      <Text>订单详情</Text>
    </View>
  )
}

// 修前形态负例：内联复刻修复前的 `ContentPage` 渲染分支（无 `!key` 分支）。
function NaiveContentPage() {
  const [searchParams] = useSearchParams()
  const key = searchParams.get('key') || ''
  const [loading, setLoading] = useState(true)
  useEffect(() => {
    const fetchContent = async () => {
      try {
        await apiFetch(`${env.apiBaseUrl}/public/settings/${key}`)
      } catch {
        // 负例只复刻控制流
      }
      setLoading(false)
    }
    if (key) fetchContent()
  }, [key])
  return (
    <View>
      {loading ? <Text>{SPINNER}</Text> : <Text>{CONTENT_TERMINAL}</Text>}
    </View>
  )
}

describe('R1 /receive 缺参终止态', () => {
  it('R1 三个缺参入口均渲染终止态、无 spinner、零业务请求；修前形态负例仍转圈', async () => {
    const entries = ['/receive', '/receive?order_id=', '/receive?order_id=null']
    let terminalHits = 0
    let spinnerHits = 0
    let businessTotal = 0
    let nullLiteralTerminal = 0

    for (const entry of entries) {
      const mark = fetchCallUrls().length
      renderAt(entry, '/receive', <ReceiveConfirm />)
      await waitFor(() => {
        expect(screen.queryByText(RECEIVE_TERMINAL)).not.toBeNull()
      })
      const hasTerminal = screen.queryByText(RECEIVE_TERMINAL) !== null
      const hasSpinner = screen.queryByText(SPINNER) !== null
      const business = businessRequestsSince(mark, RECEIVE_BUSINESS)
      const hit = hasTerminal && !hasSpinner && business === 0
      if (hit) terminalHits += 1
      if (hasSpinner) spinnerHits += 1
      businessTotal += business
      if (entry === '/receive?order_id=null' && hit) nullLiteralTerminal = 1
      cleanup()
    }

    // 负例：修前形态在缺参入口下必须仍出现 spinner（判据可假）
    renderAt('/receive', '/receive', <NaiveReceiveConfirm />)
    await waitFor(() => {
      expect(screen.queryByText(SPINNER)).not.toBeNull()
    })
    const naiveSpinner = screen.queryByText(SPINNER) !== null
    cleanup()

    emit(`R1_TERMINAL_TEXT=${terminalHits === entries.length ? 1 : 0}`)
    emit(`R1_NO_SPINNER=${spinnerHits === 0 ? 1 : 0}`)
    emit(`R1_ZERO_BUSINESS_REQUESTS=${businessTotal === 0 ? 1 : 0}`)
    emit(`R1_NULL_LITERAL_TERMINAL=${nullLiteralTerminal}`)
    emit(`R1_NAIVE_SPINNER_RED=${naiveSpinner ? 1 : 0}`)

    expect(terminalHits).toBe(entries.length)
    expect(spinnerHits).toBe(0)
    expect(businessTotal).toBe(0)
    expect(nullLiteralTerminal).toBe(1)
    expect(naiveSpinner).toBe(true)
  })
})

describe('R2 /content 缺参终止态', () => {
  it('R2 两个缺参入口均渲染终止态、无 spinner、零 settings 请求；修前形态负例仍转圈', async () => {
    const entries = ['/content', '/content?key=']
    let terminalHits = 0
    let spinnerHits = 0
    let businessTotal = 0

    for (const entry of entries) {
      const mark = fetchCallUrls().length
      renderAt(entry, '/content', <ContentPage />)
      await waitFor(() => {
        expect(screen.queryByText(CONTENT_TERMINAL)).not.toBeNull()
      })
      const hasTerminal = screen.queryByText(CONTENT_TERMINAL) !== null
      const hasSpinner = screen.queryByText(SPINNER) !== null
      const business = businessRequestsSince(mark, CONTENT_BUSINESS)
      if (hasTerminal && !hasSpinner && business === 0) terminalHits += 1
      if (hasSpinner) spinnerHits += 1
      businessTotal += business
      cleanup()
    }

    renderAt('/content', '/content', <NaiveContentPage />)
    await waitFor(() => {
      expect(screen.queryByText(SPINNER)).not.toBeNull()
    })
    const naiveSpinner = screen.queryByText(SPINNER) !== null
    cleanup()

    emit(`R2_TERMINAL_TEXT=${terminalHits === entries.length ? 1 : 0}`)
    emit(`R2_NO_SPINNER=${spinnerHits === 0 ? 1 : 0}`)
    emit(`R2_ZERO_SETTINGS_REQUESTS=${businessTotal === 0 ? 1 : 0}`)
    emit(`R2_NAIVE_SPINNER_RED=${naiveSpinner ? 1 : 0}`)

    expect(terminalHits).toBe(entries.length)
    expect(spinnerHits).toBe(0)
    expect(businessTotal).toBe(0)
    expect(naiveSpinner).toBe(true)
  })
})

describe('R3 带参主链路回归 + canonical 接线', () => {
  it('R3 带参形态仍取数并渲染目标内容，canonical 路由仍指向组件本体', async () => {
    // /receive?order_id=order-1&instrument=inst-1 → 订单费用块 + 两个业务请求
    const receiveMark = fetchCallUrls().length
    renderAt('/receive?order_id=order-1&instrument=inst-1', '/receive', <ReceiveConfirm />)
    await waitFor(() => {
      expect(screen.queryByText('费用信息')).not.toBeNull()
    })
    const receiveUrls = fetchCallUrls().slice(receiveMark)
    const receiveWithParam =
      receiveUrls.some((u) => u.includes('/orders/'))
      && receiveUrls.some((u) => u.includes('/public/instruments/inst-1'))
      && screen.queryByText(RECEIVE_TERMINAL) === null
      ? 1
      : 0
    cleanup()

    // /content?key=contact_us → 渲染 DEFAULT_CONTENT.contact_us（后端无记录时的既有回退）
    renderAt('/content?key=contact_us', '/content', <ContentPage />)
    await waitFor(() => {
      expect(document.body.textContent).toContain('service@cadenzayueqi.com')
    })
    const contentWithParam =
      document.body.textContent.includes('service@cadenzayueqi.com')
      && !document.body.textContent.includes(CONTENT_TERMINAL)
      ? 1
      : 0
    cleanup()

    // canonical 路由接线：真实解析 src/App-H5.jsx
    const routes = discoverH5Routes()
    const receiveRoute = routes.find((r) => r.path === '/receive')
    const contentRoute = routes.find((r) => r.path === '/content')
    const wired =
      (receiveRoute && receiveRoute.component === 'ReceiveConfirm' ? 1 : 0)
      + (contentRoute && contentRoute.component === 'ContentPage' ? 1 : 0)

    emit(`R3_RECEIVE_WITH_PARAM=${receiveWithParam}`)
    emit(`R3_CONTENT_WITH_PARAM=${contentWithParam}`)
    emit(`R3_CANONICAL_ROUTES_WIRED=${wired}`)

    expect(receiveWithParam).toBe(1)
    expect(contentWithParam).toBe(1)
    expect(wired).toBe(2)
  })
})

// 夹具自检：带参回归依赖 setup.js 的 fetch 桩返回真实订单/乐器对象。
describe('R3 夹具自检', () => {
  it('R3 fixtures expose the order and instrument used by the with-param regression', () => {
    expect(fixtures.order?.id).toBe('order-1')
    expect(fixtures.instrument?.id).toBe('inst-1')
  })
})
