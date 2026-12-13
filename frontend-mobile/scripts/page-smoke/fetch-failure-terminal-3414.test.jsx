// #3414 R1–R4：H5 三页在「order_id 存在但取数失败」（伪 id / 已删除 / 跨租户 /
// 网络异常）时的终止态契约。
//
// 断言的用户面语义（Accepted Plan #3414 D1–D14，target_semantics）：
//   1. 取数已结束（loading=false）但核心对象为空（`order` / `settlement`）时
//      渲染「订单不存在」，不渲染可交互空表单 / 接收面板 / 伪收据；
//   2. 判定量是「请求已发出 → 结果无效」，与 #3392 的「缺参 → 零业务请求」判据区分，
//      因此必须显式断言请求 URL 已出现在 fetch 调用中；
//   3. 带参主链路零回归（R4），防止早退写错位置把正常入口一起终止；
//   4. 修前形态（`if (loading)` 之后直接渲染）必须被判据判红。
//
// jsdom 不做布局：本文件证明分支 / 请求 / 文本语义，不证明视觉位置（weapp 真机不在本单）。
// 证据 token 走 process.stdout（page-smoke 的 setup 已 mock console.log）。
import { it, expect, afterEach } from 'vitest'
import { useState, useEffect } from 'react'
import { render, cleanup, waitFor, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useSearchParams } from 'react-router-dom'
import { View, Text } from '@tarojs/components'
import ReturnConfirm from '../../src/pages/ReturnConfirm'
import StaffReceiveConfirm from '../../src/pages/StaffReceiveConfirm'
import ReturnSettlement from '../../src/pages/ReturnSettlement'
import { api, apiFetch } from '../../src/services/api'
import { env } from '../../src/platform'
import { installFetchMock } from './mock-platform'
import { fixtures } from './fixtures'

const emit = (token) => process.stdout.write(`${token}\n`)

const TERMINAL = '订单不存在'
const SPINNER = '加载中...'

const fetchUrls = () => global.fetch.mock.calls.map(([input]) => String(input))
const endsWithUrl = (suffix) => fetchUrls().some((url) => url.endsWith(suffix))
const containsUrl = (needle) => fetchUrls().some((url) => url.includes(needle))

const renderPage = (path, Component, entry) => {
  cleanup()
  global.fetch.mockClear()
  render(
    <MemoryRouter initialEntries={[entry]}>
      <Routes>
        <Route path={path} element={<Component />} />
      </Routes>
    </MemoryRouter>
  )
}

// ---------------------------------------------------------------------------
// 取数失败桩：只拦响应、不阻止请求（伪 id 场景必须真的发出请求）
// ---------------------------------------------------------------------------

const notFoundResponse = () => ({
  ok: false,
  status: 404,
  headers: { get: () => 'application/json' },
  json: async () => ({ code: 40400, data: null, message: '未找到订单' }),
  text: async () => JSON.stringify({ code: 40400, message: '未找到订单' }),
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

// 失败桩：伪 id 订单 / 伪 id 结算都回 404 `40400`（与 `backend/handlers/order.go`
// 的 `record not found` 语义一致），其余 URL 仍按默认桩兜底。
const installFailureStub = () => {
  global.fetch.mockImplementation(async (input) => {
    const url = String(input)
    if (url.endsWith('/orders/missing-id')) return notFoundResponse()
    if (url.includes('/user/settlements/missing-id/calculate')) return notFoundResponse()
    if (url.includes('/public/instruments/')) return okResponse(fixtures.instrument)
    if (url.includes('/orders/')) return okResponse(fixtures.order)
    return okResponse({ list: [] })
  })
}

// ---------------------------------------------------------------------------
// 修前形态负例（内联复刻 origin/develop 的渲染分支，与修复后组件无关）
// ---------------------------------------------------------------------------

// 复刻 ReturnConfirm：`if (loading)` 之后直接渲染归还表单，不看 `order`。
function NaiveReturnConfirm() {
  const [searchParams] = useSearchParams()
  const orderId = searchParams.get('order_id') || ''
  const [loading, setLoading] = useState(true)
  const [order, setOrder] = useState(null)
  useEffect(() => {
    const fetchData = async () => {
      if (!orderId) { setLoading(false); return }
      try {
        const resp = await apiFetch(`${env.apiBaseUrl}/orders/${orderId}`)
        const result = await resp.json()
        if (result.code === 20000) setOrder(result.data)
      } catch (err) {
        void err
      }
      setLoading(false)
    }
    fetchData()
  }, [orderId])
  if (loading) return <View><Text>{SPINNER}</Text></View>
  return (
    <View>
      <Text>归还乐器</Text>
      <Text>物流信息</Text>
      <Text>提交归还</Text>
      {order && <Text>{order.id}</Text>}
    </View>
  )
}

// 复刻 StaffReceiveConfirm：取数失败后仍渲染接收面板（拍照 + 定损 + 确认接收）。
function NaiveStaffReceiveConfirm() {
  const [searchParams] = useSearchParams()
  const orderId = searchParams.get('order_id') || ''
  const [loading, setLoading] = useState(true)
  const [order, setOrder] = useState(null)
  useEffect(() => {
    const fetchData = async () => {
      if (!orderId) { setLoading(false); return }
      try {
        const resp = await apiFetch(`${env.apiBaseUrl}/orders/${orderId}`)
        const result = await resp.json()
        if (result.code === 20000) setOrder(result.data)
      } catch (err) {
        void err
      }
      setLoading(false)
    }
    fetchData()
  }, [orderId])
  if (loading) return <View><Text>{SPINNER}</Text></View>
  return (
    <View>
      <Text>接收确认</Text>
      <Text>拍照留档</Text>
      <Text>定损评估</Text>
      <Text>确认接收</Text>
      {order && <Text>{order.id}</Text>}
    </View>
  )
}

// 复刻 ReturnSettlement：`settlement` 为空时仍把 `{}` 渲染成收据（伪收据）。
function NaiveReturnSettlement() {
  const [searchParams] = useSearchParams()
  const orderId = searchParams.get('order_id') || ''
  const [loading, setLoading] = useState(true)
  useEffect(() => {
    const fetchSettlement = async (id) => {
      try {
        const resp = await api.get(`/user/settlements/${id}/calculate`)
        if (resp?.code === 20000) {
          // 修前形态：失败时什么都不设置，等价于 settlement 保持 null
        }
      } catch (err) {
        void err
      }
      setLoading(false)
    }
    if (orderId) fetchSettlement(orderId)
    else setLoading(false)
  }, [orderId])
  if (loading) return <View><Text>{SPINNER}</Text></View>
  return (
    <View>
      <Text>归还申请已提交</Text>
      <Text>暂无差额</Text>
      <Text>¥0.00</Text>
    </View>
  )
}

afterEach(() => {
  cleanup()
  // 还原默认桩，避免失败桩泄漏到后续用例（含其它测试文件）
  installFetchMock()
})

it('R1 /return 伪 id 取数失败：请求已发生 + 「订单不存在」+ 不渲染归还表单', async () => {
  installFailureStub()
  renderPage('/return', ReturnConfirm, '/return?order_id=missing-id')
  await waitFor(() => {
    expect(screen.getByText(TERMINAL)).toBeTruthy()
  })
  const fixed = {
    terminal: !!screen.queryByText(TERMINAL),
    spinner: !!screen.queryByText(SPINNER),
    orderRequest: endsWithUrl('/orders/missing-id'),
    submit: !!screen.queryByText('物流信息')
      || !!screen.queryByText('提交归还')
      || !!screen.queryByText('请先拍照存档'),
  }

  renderPage('/return', NaiveReturnConfirm, '/return?order_id=missing-id')
  await waitFor(() => {
    expect(screen.getByText('物流信息')).toBeTruthy()
  })
  const naive = {
    orderRequest: endsWithUrl('/orders/missing-id'),
    form: !!screen.queryByText('物流信息') && !!screen.queryByText('提交归还'),
    terminal: !!screen.queryByText(TERMINAL),
  }
  cleanup()

  const terminalText = fixed.terminal ? 1 : 0
  const noSpinner = fixed.spinner ? 0 : 1
  const orderRequestFired = fixed.orderRequest ? 1 : 0
  const noSubmitControl = fixed.submit ? 0 : 1
  const naiveRed = naive.orderRequest && naive.form && !naive.terminal ? 1 : 0

  expect(orderRequestFired, '伪 id 场景必须真的发出 /orders/missing-id 请求').toBe(1)
  expect(terminalText, '取数失败必须渲染「订单不存在」').toBe(1)
  expect(noSpinner, '终止态不得停留在「加载中...」').toBe(1)
  expect(noSubmitControl, '取数失败不得渲染物流输入 / 提交归还 / 拍照入口').toBe(1)
  expect(naiveRed, '修前形态（取数失败仍渲染表单）必须被判据判红').toBe(1)

  emit(`R1_TERMINAL_TEXT=${terminalText}`)
  emit(`R1_NO_SPINNER=${noSpinner}`)
  emit(`R1_ORDER_REQUEST_FIRED=${orderRequestFired}`)
  emit(`R1_NO_SUBMIT_CONTROL=${noSubmitControl}`)
  emit(`R1_NAIVE_PANEL_RED=${naiveRed}`)
})

it('R2 /staff/receive 伪 id 取数失败：请求已发生 + 「订单不存在」+ 不渲染接收面板', async () => {
  installFailureStub()
  renderPage('/staff/receive', StaffReceiveConfirm, '/staff/receive?order_id=missing-id')
  await waitFor(() => {
    expect(screen.getByText(TERMINAL)).toBeTruthy()
  })
  const fixed = {
    terminal: !!screen.queryByText(TERMINAL),
    spinner: !!screen.queryByText(SPINNER),
    orderRequest: endsWithUrl('/orders/missing-id'),
    instrumentRequest: containsUrl('/public/instruments/'),
    panel: !!screen.queryByText('接收确认')
      || !!screen.queryByText('定损评估')
      || !!screen.queryByText('确认接收')
      || !!screen.queryByText('拍照留档'),
  }

  renderPage('/staff/receive', NaiveStaffReceiveConfirm, '/staff/receive?order_id=missing-id')
  await waitFor(() => {
    expect(screen.getByText('定损评估')).toBeTruthy()
  })
  const naive = {
    orderRequest: endsWithUrl('/orders/missing-id'),
    panel: !!screen.queryByText('接收确认') && !!screen.queryByText('定损评估'),
    terminal: !!screen.queryByText(TERMINAL),
  }
  cleanup()

  const terminalText = fixed.terminal ? 1 : 0
  const noSpinner = fixed.spinner ? 0 : 1
  const orderRequestFired = fixed.orderRequest && !fixed.instrumentRequest ? 1 : 0
  const noReceiveControl = fixed.panel ? 0 : 1
  const naiveRed = naive.orderRequest && naive.panel && !naive.terminal ? 1 : 0

  expect(orderRequestFired, '必须发出订单请求，且订单失败后不得推导乐器请求').toBe(1)
  expect(terminalText, '取数失败必须渲染「订单不存在」').toBe(1)
  expect(noSpinner, '终止态不得停留在「加载中...」').toBe(1)
  expect(noReceiveControl, '取数失败不得渲染接收面板 / 拍照入口 / 定损区块').toBe(1)
  expect(naiveRed, '修前形态（取数失败仍渲染面板）必须被判据判红').toBe(1)

  emit(`R2_TERMINAL_TEXT=${terminalText}`)
  emit(`R2_NO_SPINNER=${noSpinner}`)
  emit(`R2_ORDER_REQUEST_FIRED=${orderRequestFired}`)
  emit(`R2_NO_RECEIVE_CONTROL=${noReceiveControl}`)
  emit(`R2_NAIVE_PANEL_RED=${naiveRed}`)
})

it('R3 /return-settlement 伪 id 取数失败：请求已发生 + 「订单不存在」+ 不渲染伪收据', async () => {
  installFailureStub()
  renderPage('/return-settlement', ReturnSettlement, '/return-settlement?order_id=missing-id')
  await waitFor(() => {
    expect(screen.getByText(TERMINAL)).toBeTruthy()
  })
  const fixed = {
    terminal: !!screen.queryByText(TERMINAL),
    spinner: !!screen.queryByText(SPINNER),
    settlementRequest: containsUrl('/user/settlements/missing-id/calculate'),
    receipt: !!screen.queryByText('归还申请已提交')
      || !!screen.queryByText('暂无差额')
      || !!screen.queryByText('实际租金')
      || !!screen.queryByText('费用更新（预估）'),
  }

  renderPage('/return-settlement', NaiveReturnSettlement, '/return-settlement?order_id=missing-id')
  await waitFor(() => {
    expect(screen.getByText('归还申请已提交')).toBeTruthy()
  })
  const naive = {
    settlementRequest: containsUrl('/user/settlements/missing-id/calculate'),
    receipt: !!screen.queryByText('归还申请已提交') && !!screen.queryByText('暂无差额'),
    terminal: !!screen.queryByText(TERMINAL),
  }
  cleanup()

  const terminalText = fixed.terminal ? 1 : 0
  const noSpinner = fixed.spinner ? 0 : 1
  const settlementRequestFired = fixed.settlementRequest ? 1 : 0
  const noReceipt = fixed.receipt ? 0 : 1
  const naiveRed = naive.settlementRequest && naive.receipt && !naive.terminal ? 1 : 0

  expect(settlementRequestFired, '必须真的发出结算计算请求（否则退化为缺参场景）').toBe(1)
  expect(terminalText, '取数失败必须渲染「订单不存在」').toBe(1)
  expect(noSpinner, '终止态不得停留在「加载中...」').toBe(1)
  expect(noReceipt, '取数失败不得渲染收据明细（感谢语 / 暂无差额 / 实际租金 / 费用更新）').toBe(1)
  expect(naiveRed, '修前形态（取数失败仍渲染伪收据）必须被判据判红').toBe(1)

  emit(`R3_TERMINAL_TEXT=${terminalText}`)
  emit(`R3_NO_SPINNER=${noSpinner}`)
  emit(`R3_SETTLEMENT_REQUEST_FIRED=${settlementRequestFired}`)
  emit(`R3_NO_RECEIPT=${noReceipt}`)
  emit(`R3_NAIVE_RECEIPT_RED=${naiveRed}`)
})

it('R4 带参主链路零回归：三页正常返回时仍渲染表单 / 面板 / 收据', async () => {
  renderPage('/return', ReturnConfirm, '/return?order_id=order-1&instrument=inst-1')
  await waitFor(() => {
    expect(screen.getByText('物流信息')).toBeTruthy()
  })
  const returnWithParam = !!screen.queryByText('归还乐器')
    && !screen.queryByText(TERMINAL)
    && endsWithUrl('/orders/order-1') ? 1 : 0

  renderPage('/staff/receive', StaffReceiveConfirm, '/staff/receive?order_id=order-1&instrument=inst-1')
  await waitFor(() => {
    expect(screen.getByText('定损评估')).toBeTruthy()
  })
  const staffReceiveWithParam = !!screen.queryByText('接收确认')
    && !screen.queryByText(TERMINAL)
    && endsWithUrl('/orders/order-1') ? 1 : 0

  renderPage('/return-settlement', ReturnSettlement, '/return-settlement?order_id=order-1')
  await waitFor(() => {
    expect(screen.getByText('暂无差额')).toBeTruthy()
  })
  const settlementWithParam = !!screen.queryByText('归还申请已提交')
    && !screen.queryByText(TERMINAL)
    && containsUrl('/user/settlements/order-1/calculate') ? 1 : 0
  // D16：收据必须由响应派生。`实际租期` 只在 `actual_rent_days > 0` 时渲染，
  // `¥300.00` 只可能来自 `actual_rent_amount=30000`——伪造 `s = {}` 的伪收据是
  // `实际租金 ¥0.00` 且没有 `实际租期` 行，因此这两个 token 可判红。
  const settlementReceiptRich = screen.queryByText('实际租期')
    && screen.queryByText('¥300.00') ? 1 : 0
  cleanup()

  // D15/D16：钉住共享桩形态——结算成功体必须是对象且带 `fee_items` 数组。
  // 桩缺失时 `{list: []}` 被折叠成数组（`Array.isArray` 为真、`code` 不存在）→ 0。
  const settleResp = await api.get('/user/settlements/order-1/calculate')
  const settlementStubShape = settleResp
    && typeof settleResp === 'object'
    && !Array.isArray(settleResp)
    && settleResp.code === 20000
    && Array.isArray(settleResp.data?.fee_items) ? 1 : 0

  expect(returnWithParam, '带参 /return 必须仍渲染归还表单（早退不得挡正常入口）').toBe(1)
  expect(staffReceiveWithParam, '带参 /staff/receive 必须仍渲染接收面板').toBe(1)
  expect(settlementWithParam, '带参 /return-settlement 必须仍渲染收据').toBe(1)
  expect(settlementReceiptRich, '带参收据必须由响应派生（实际租期 + ¥300.00）').toBe(1)
  expect(settlementStubShape, '共享结算桩必须返回对象形态（code=20000 + fee_items 数组）').toBe(1)

  emit(`R4_RETURN_WITH_PARAM=${returnWithParam}`)
  emit(`R4_STAFF_RECEIVE_WITH_PARAM=${staffReceiveWithParam}`)
  emit(`R4_SETTLEMENT_WITH_PARAM=${settlementWithParam}`)
  emit(`R4_SETTLEMENT_RECEIPT_RICH=${settlementReceiptRich}`)
  emit(`R4_SETTLEMENT_STUB_SHAPE=${settlementStubShape}`)
})
