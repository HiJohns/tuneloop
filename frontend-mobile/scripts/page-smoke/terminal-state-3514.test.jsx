// #3514 R1：H5 /instrument、/receive、/content、/return、/staff/receive、
// /return-settlement 与 weapp 详情页的终止态统一为同一 TerminalState
// （全屏 #FDFBF7 居中 + text-zinc-400 font-medium），文案与请求语义不变。
//
// 证据 token 走 process.stdout（page-smoke 的 setup.js 已 mock console.log）。
import { describe, it, expect, afterEach } from 'vitest'
import { render, cleanup, waitFor, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { View } from '@tarojs/components'
import DetailH5 from '../../src/pages/Detail'
import DetailWeapp from '../../src/pages-weapp/Detail'
import ReceiveConfirm from '../../src/pages/ReceiveConfirm'
import ContentPage from '../../src/pages/ContentPage'
import ReturnConfirm from '../../src/pages/ReturnConfirm'
import StaffReceiveConfirm from '../../src/pages/StaffReceiveConfirm'
import ReturnSettlement from '../../src/pages/ReturnSettlement'
import { fixtures } from './fixtures'
import { installFetchMock } from './mock-platform'

const emit = (token) => process.stdout.write(`${token}\n`)

const SPINNER = '加载中...'

const normalizeColor = (value) => String(value || '').replace(/\s+/g, '').toLowerCase()
const isTerminalBackground = (value) => {
  const normalized = normalizeColor(value)
  return normalized === '#fdfbf7' || normalized === 'rgb(253,251,247)'
}

const classList = (el) => String(el?.className || '').split(/\s+/).filter(Boolean)

// 统一终止态判据：同一判定同时用于真实页面与裸样式负例（可证伪）。
const assertUnifiedTerminal = (textNode) => {
  if (!textNode || typeof textNode.closest !== 'function') return false
  const root = textNode.closest('[data-testid="terminal-state"]')
  if (!root) return false
  const rootClasses = classList(root)
  const textClasses = classList(textNode)

  const hasScreenRoot = rootClasses.includes('min-h-screen') && rootClasses.includes('flex')
  const directCenter = rootClasses.includes('items-center') && rootClasses.includes('justify-center')
  let nestedCenter = false
  if (rootClasses.includes('flex-col')) {
    const inner = Array.from(root.querySelectorAll('*')).find((el) => {
      const cls = classList(el)
      return cls.includes('flex-1') && cls.includes('items-center') && cls.includes('justify-center')
    })
    nestedCenter = !!inner
  }
  const backgroundOk = isTerminalBackground(root.style.backgroundColor)
  const textStyleOk = textClasses.includes('text-zinc-400') && textClasses.includes('font-medium')
  return hasScreenRoot && (directCenter || nestedCenter) && backgroundOk && textStyleOk
}

const renderH5At = (entry, path, Component) => render(
  <MemoryRouter initialEntries={[entry]}>
    <Routes>
      <Route path={path} element={<Component />} />
    </Routes>
  </MemoryRouter>,
)
const renderWeappDetail = () => {
  window.history.replaceState({}, '', '/pages-weapp/detail/index')
  return render(<DetailWeapp />)
}

const fetchUrls = () => (global.fetch?.mock?.calls || []).map((call) => String(call[0]))

const notFoundResponse = () => ({
  ok: false,
  status: 404,
  headers: { get: () => 'application/json' },
  json: async () => ({ code: 40400, data: null, message: '未找到' }),
  text: async () => JSON.stringify({ code: 40400, message: '未找到' }),
  clone() { return this },
})
const okResponse = (data) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => ({ code: 20000, data, message: 'success' }),
  text: async () => JSON.stringify({ code: 20000 }),
  clone() { return this },
})

const installFailureStub = () => {
  const fetchMock = installFetchMock()
  fetchMock.mockImplementation(async (input) => {
    const url = String(input)
    if (url.includes('/public/instruments/missing-id')) return notFoundResponse()
    if (url.includes('/orders/missing-id')) return notFoundResponse()
    if (url.includes('/user/settlements/missing-id/calculate')) return notFoundResponse()
    if (url.includes('/public/instruments/')) return okResponse(fixtures.instrument)
    if (url.includes('/orders/')) return okResponse(fixtures.order)
    return okResponse({ list: [] })
  })
  return fetchMock
}

const missingCases = [
  {
    label: 'h5-instrument-no-id',
    text: '乐器不存在',
    render: () => renderH5At('/instrument', '/instrument', DetailH5),
  },
  {
    label: 'h5-instrument-id-null',
    text: '乐器不存在',
    render: () => renderH5At('/instrument?id=null', '/instrument', DetailH5),
  },
  {
    label: 'weapp-detail-no-id',
    text: '乐器不存在',
    weapp: true,
    render: renderWeappDetail,
  },
  {
    label: 'receive-no-order-id',
    text: '订单不存在',
    render: () => renderH5At('/receive', '/receive', ReceiveConfirm),
  },
  {
    label: 'content-no-key',
    text: '暂无内容',
    render: () => renderH5At('/content', '/content', ContentPage),
  },
  {
    label: 'return-empty-order-id',
    text: '订单不存在',
    render: () => renderH5At('/return?order_id=', '/return', ReturnConfirm),
  },
  {
    label: 'staff-receive-empty-order-id',
    text: '订单不存在',
    render: () => renderH5At('/staff/receive?order_id=', '/staff/receive', StaffReceiveConfirm),
  },
  {
    label: 'return-settlement-empty-order-id',
    text: '订单不存在',
    render: () => renderH5At('/return-settlement?order_id=', '/return-settlement', ReturnSettlement),
  },
]

const failureCases = [
  {
    label: 'h5-instrument-missing-id',
    entry: '/instrument?id=missing-id',
    path: '/instrument',
    Component: DetailH5,
    text: '乐器不存在',
    requestNeedle: '/public/instruments/missing-id',
    forbiddenTexts: ['加载中...'],
    forbiddenTestIds: ['detail-title', 'detail-cart-entry'],
  },
  {
    label: 'return-missing-id',
    entry: '/return?order_id=missing-id',
    path: '/return',
    Component: ReturnConfirm,
    text: '订单不存在',
    requestNeedle: '/orders/missing-id',
    forbiddenTexts: [SPINNER, '归还乐器', '物流信息', '提交归还'],
    forbiddenTestIds: [],
  },
  {
    label: 'staff-receive-missing-id',
    entry: '/staff/receive?order_id=missing-id',
    path: '/staff/receive',
    Component: StaffReceiveConfirm,
    text: '订单不存在',
    requestNeedle: '/orders/missing-id',
    forbiddenTexts: [SPINNER, '接收确认', '定损评估', '确认接收', '拍照留档'],
    forbiddenTestIds: [],
  },
  {
    label: 'return-settlement-missing-id',
    entry: '/return-settlement?order_id=missing-id',
    path: '/return-settlement',
    Component: ReturnSettlement,
    text: '订单不存在',
    requestNeedle: '/user/settlements/missing-id/calculate',
    forbiddenTexts: [SPINNER, '归还申请已提交', '暂无差额', '实际租金', '费用更新（预估）'],
    forbiddenTestIds: [],
  },
]

// 修前裸样式负例（与生产实现无共享代码）。
function NaiveP4Terminal() {
  return <View className="p-4">乐器不存在</View>
}
function NaivePaddedTerminal() {
  return <View style={{ padding: 16 }}>乐器不存在</View>
}

afterEach(() => {
  cleanup()
})

describe('R1 统一终止态', () => {
  it('R1 缺参 + 取数失败入口统一渲染 TerminalState，文案/请求语义不变，裸样式负例判红', async () => {
    let unifiedCount = 0
    let textCount = 0
    let missingZeroFetchCount = 0
    let missingSpinnerCount = 0
    let weappParity = 0
    const total = missingCases.length
    const failureTotal = failureCases.length
    let failureCount = 0

    for (const c of missingCases) {
      installFetchMock()
      const view = c.render()
      await waitFor(() => {
        expect(screen.queryByText(c.text)).not.toBeNull()
      })
      await new Promise((resolve) => setTimeout(resolve, 0))
      const node = screen.queryByText(c.text)
      const unified = assertUnifiedTerminal(node)
      if (unified) unifiedCount += 1
      if (node) textCount += 1
      if (fetchUrls().length === 0 && screen.queryByText(SPINNER) === null) {
        missingZeroFetchCount += 1
      }
      if (screen.queryByText(SPINNER) !== null) missingSpinnerCount += 1
      if (c.weapp && unified && node && node.textContent === '乐器不存在') weappParity = 1
      view.unmount()
      cleanup()
    }

    for (const c of failureCases) {
      const fetchMock = installFailureStub()
      const view = renderH5At(c.entry, c.path, c.Component)
      await waitFor(() => {
        expect(screen.queryByText(c.text)).not.toBeNull()
      })
      await new Promise((resolve) => setTimeout(resolve, 0))
      const node = screen.queryByText(c.text)
      const unified = assertUnifiedTerminal(node)
      const called = fetchUrls().includes(c.requestNeedle)
        || fetchUrls().some((url) => url.endsWith(c.requestNeedle) || url.includes(c.requestNeedle))
      const forbiddenPresent = c.forbiddenTexts.some((text) => screen.queryByText(text) !== null)
        || c.forbiddenTestIds.some((id) => screen.queryByTestId(id) !== null)
      if (unified && called && !forbiddenPresent) failureCount += 1
      if (unified) unifiedCount += 1
      if (node) textCount += 1
      void fetchMock
      view.unmount()
      cleanup()
    }

    // 负例：修前裸样式必须被同一判据判红（可证伪）。
    render(<NaiveP4Terminal />)
    const naiveP4Node = screen.queryByText('乐器不存在')
    const naiveP4Unified = assertUnifiedTerminal(naiveP4Node)
    cleanup()
    render(<NaivePaddedTerminal />)
    const naivePaddedNode = screen.queryByText('乐器不存在')
    const naivePaddedUnified = assertUnifiedTerminal(naivePaddedNode)
    cleanup()
    const naiveRejected = !!naiveP4Node && !!naivePaddedNode && !naiveP4Unified && !naivePaddedUnified

    const unifiedTerminal = unifiedCount === total + failureTotal ? 1 : 0
    const textsPreserved = textCount === total + failureTotal ? 1 : 0
    const zeroFetchMissing = missingZeroFetchCount === total && missingSpinnerCount === 0 ? 1 : 0
    const fetchFailureTerminal = failureCount === failureTotal ? 1 : 0
    const naiveTerminalRed = naiveRejected ? 1 : 0

    emit(`R1_UNIFIED_TERMINAL=${unifiedTerminal}`)
    emit(`R1_TEXTS_PRESERVED=${textsPreserved}`)
    emit(`R1_ZERO_FETCH_MISSING_PARAM=${zeroFetchMissing}`)
    emit(`R1_FETCH_FAILURE_TERMINAL=${fetchFailureTerminal}`)
    emit(`R1_WEAPP_DETAIL_PARITY=${weappParity}`)
    emit(`R1_NAIVE_TERMINAL_RED=${naiveTerminalRed}`)

    expect(unifiedCount, '每个终止态入口都必须渲染统一的 TerminalState').toBe(total + failureTotal)
    expect(textCount, '既有终止文案必须保持不变').toBe(total + failureTotal)
    expect(missingZeroFetchCount, '缺参入口必须零业务请求且无 spinner').toBe(total)
    expect(missingSpinnerCount, '缺参入口不得出现「加载中...」').toBe(0)
    expect(failureCount, '取数失败入口必须请求已发 + 终止态 + 不渲染表单/收据').toBe(failureTotal)
    expect(weappParity, 'weapp 详情页必须与 H5 共享同一终止态').toBe(1)
    expect(naiveTerminalRed, '修前裸样式负例必须被同一判据判红').toBe(1)
  })
})
