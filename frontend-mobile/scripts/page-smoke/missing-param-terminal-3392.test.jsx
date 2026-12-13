// #3392 R1–R5：H5 缺参直达（手输地址 / 外链被截断 / 分享链接丢参）的终止态契约。
//
// 断言的用户面语义（Accepted Plan #3392 D1–D12，target_semantics）：
//   1. 缺参（无 order_id / 空值 / `null` / `undefined` 字面量）时**零业务请求**；
//   2. 缺参时渲染「订单不存在」，不渲染可交互表单 / 接收面板 / 收据明细；
//   3. 带参主链路零回归，canonical 路由仍指向三个组件本体；
//   4. `/staff/receive` 缺 `instrument` 时从订单推导（不再发空 id 乐器请求）；
//   5. 修前形态（effect 无条件取数 + 直接渲染 / 空收据冒充结果）必须被判据判红。
//
// jsdom 不做布局：本文件证明分支 / 请求 / 文本语义，不证明视觉位置（weapp 真机不在本单）。
// 证据 token 走 process.stdout（page-smoke 的 setup 已 mock console.log）。
import { describe, it, expect, afterEach } from 'vitest'
import { useState, useEffect } from 'react'
import { render, cleanup, waitFor, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useSearchParams } from 'react-router-dom'
import { View, Text } from '@tarojs/components'
import ReturnConfirm from '../../src/pages/ReturnConfirm'
import StaffReceiveConfirm from '../../src/pages/StaffReceiveConfirm'
import ReturnSettlement from '../../src/pages/ReturnSettlement'
import { apiFetch } from '../../src/services/api'
import { env } from '../../src/platform'
import { discoverH5Routes } from './routes'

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
// 修前形态负例（与修复后组件无关，内联复刻 origin/develop 的缺陷分支）
// ---------------------------------------------------------------------------

// 复刻 ReturnConfirm.jsx:40-64 + 渲染分支：effect 无前置（空 id 也请求），
// 缺参后仍渲染完整归还表单。
function NaiveReturnConfirm() {
  const [searchParams] = useSearchParams()
  const orderId = searchParams.get('order_id') || ''
  const [loading, setLoading] = useState(true)
  const [order, setOrder] = useState(null)
  useEffect(() => {
    const fetchData = async () => {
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

// 复刻 StaffReceiveConfirm.jsx:34-49：`Promise.all` 两个请求都无条件。
function NaiveStaffReceiveConfirm() {
  const [searchParams] = useSearchParams()
  const orderId = searchParams.get('order_id') || ''
  const instrumentId = searchParams.get('instrument') || ''
  const [loading, setLoading] = useState(true)
  useEffect(() => {
    const fetchData = async () => {
      try {
        const [orderResp, instResp] = await Promise.all([
          apiFetch(`${env.apiBaseUrl}/orders/${orderId}`),
          apiFetch(`${env.apiBaseUrl}/public/instruments/${instrumentId}`),
        ])
        await orderResp.json()
        await instResp.json()
      } catch (err) {
        void err
      }
      setLoading(false)
    }
    fetchData()
  }, [orderId, instrumentId])
  if (loading) return <View><Text>{SPINNER}</Text></View>
  return (
    <View>
      <Text>接收确认</Text>
      <Text>定损评估</Text>
    </View>
  )
}

// 复刻 ReturnSettlement.jsx:37-43 + 渲染分支：缺参 `else setLoading(false)`，
// 直接把空对象当结算结果渲染空收据。
function NaiveReturnSettlement() {
  const [loading, setLoading] = useState(true)
  useEffect(() => {
    setLoading(false)
  }, [])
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
})

  it('R1 /return 缺参：零业务请求 + 「订单不存在」+ 不渲染归还表单', async () => {
    const entries = ['/return', '/return?order_id=', '/return?order_id=null']
    const observed = []
    for (const entry of entries) {
      renderPage('/return', ReturnConfirm, entry)
      await waitFor(() => {
        expect(screen.getByText(TERMINAL)).toBeTruthy()
      })
      observed.push({
        entry,
        terminal: !!screen.queryByText(TERMINAL),
        spinner: !!screen.queryByText(SPINNER),
        zeroRequests: !endsWithUrl('/orders/') && !endsWithUrl('/public/instruments/'),
        form: !!screen.queryByText('物流信息') || !!screen.queryByText('提交归还'),
      })
    }

    renderPage('/return', NaiveReturnConfirm, '/return')
    await waitFor(() => {
      expect(endsWithUrl('/orders/')).toBe(true)
    })
    await waitFor(() => {
      expect(screen.getByText('物流信息')).toBeTruthy()
    })
    const naive = {
      emptyRequest: endsWithUrl('/orders/'),
      form: !!screen.queryByText('物流信息') && !!screen.queryByText('提交归还'),
      terminal: !!screen.queryByText(TERMINAL),
    }
    cleanup()

    const terminalText = observed.every((o) => o.terminal) ? 1 : 0
    const noSpinner = observed.every((o) => !o.spinner) ? 1 : 0
    const zeroBusiness = observed.every((o) => o.zeroRequests) ? 1 : 0
    const nullLiteral = observed
      .filter((o) => o.entry === '/return?order_id=null')
      .every((o) => o.terminal && o.zeroRequests) ? 1 : 0
    const noSubmit = observed.every((o) => !o.form) ? 1 : 0
    const naiveRed = naive.emptyRequest && naive.form && !naive.terminal ? 1 : 0

    expect(terminalText, '三入口都必须渲染「订单不存在」').toBe(1)
    expect(noSpinner, '终止态不得停留在「加载中...」').toBe(1)
    expect(zeroBusiness, '缺参时不得发 /orders/ 或 /public/instruments/ 空 id 请求').toBe(1)
    expect(nullLiteral, '?order_id=null 归一化后必须同样终止且零请求').toBe(1)
    expect(noSubmit, '缺参时不得渲染物流输入 / 提交归还').toBe(1)
    expect(naiveRed, '修前形态（无条件取数 + 渲染表单）必须被判据判红').toBe(1)

    emit(`R1_TERMINAL_TEXT=${terminalText}`)
    emit(`R1_NO_SPINNER=${noSpinner}`)
    emit(`R1_ZERO_BUSINESS_REQUESTS=${zeroBusiness}`)
    emit(`R1_NULL_LITERAL_TERMINAL=${nullLiteral}`)
    emit(`R1_NO_SUBMIT_CONTROL=${noSubmit}`)
    emit(`R1_NAIVE_PANEL_RED=${naiveRed}`)
  })

  it('R2 /staff/receive 缺参：零业务请求 + 「订单不存在」+ 不渲染接收面板', async () => {
    const entries = ['/staff/receive', '/staff/receive?order_id=', '/staff/receive?order_id=null']
    const observed = []
    for (const entry of entries) {
      renderPage('/staff/receive', StaffReceiveConfirm, entry)
      await waitFor(() => {
        expect(screen.getByText(TERMINAL)).toBeTruthy()
      })
      observed.push({
        entry,
        terminal: !!screen.queryByText(TERMINAL),
        spinner: !!screen.queryByText(SPINNER),
        zeroRequests: !endsWithUrl('/orders/') && !endsWithUrl('/public/instruments/'),
        panel: !!screen.queryByText('接收确认')
          || !!screen.queryByText('定损评估')
          || !!screen.queryByText('请先拍照存档'),
      })
    }

    renderPage('/staff/receive', NaiveStaffReceiveConfirm, '/staff/receive')
    await waitFor(() => {
      expect(endsWithUrl('/orders/')).toBe(true)
    })
    await waitFor(() => {
      expect(endsWithUrl('/public/instruments/')).toBe(true)
    })
    await waitFor(() => {
      expect(screen.getByText('定损评估')).toBeTruthy()
    })
    const naive = {
      emptyRequests: endsWithUrl('/orders/') && endsWithUrl('/public/instruments/'),
      panel: !!screen.queryByText('接收确认') && !!screen.queryByText('定损评估'),
      terminal: !!screen.queryByText(TERMINAL),
    }
    cleanup()

    const terminalText = observed.every((o) => o.terminal) ? 1 : 0
    const noSpinner = observed.every((o) => !o.spinner) ? 1 : 0
    const zeroBusiness = observed.every((o) => o.zeroRequests) ? 1 : 0
    const nullLiteral = observed
      .filter((o) => o.entry === '/staff/receive?order_id=null')
      .every((o) => o.terminal && o.zeroRequests) ? 1 : 0
    const noReceiveControl = observed.every((o) => !o.panel) ? 1 : 0
    const naiveRed = naive.emptyRequests && naive.panel && !naive.terminal ? 1 : 0

    expect(terminalText, '三入口都必须渲染「订单不存在」').toBe(1)
    expect(noSpinner, '终止态不得停留在「加载中...」').toBe(1)
    expect(zeroBusiness, '缺参时不得发订单 / 乐器空 id 请求').toBe(1)
    expect(nullLiteral, '?order_id=null 归一化后必须同样终止且零请求').toBe(1)
    expect(noReceiveControl, '缺参时不得渲染接收面板 / 拍照入口').toBe(1)
    expect(naiveRed, '修前形态（两个无条件请求 + 渲染面板）必须被判据判红').toBe(1)

    emit(`R2_TERMINAL_TEXT=${terminalText}`)
    emit(`R2_NO_SPINNER=${noSpinner}`)
    emit(`R2_ZERO_BUSINESS_REQUESTS=${zeroBusiness}`)
    emit(`R2_NULL_LITERAL_TERMINAL=${nullLiteral}`)
    emit(`R2_NO_RECEIVE_CONTROL=${noReceiveControl}`)
    emit(`R2_NAIVE_PANEL_RED=${naiveRed}`)
  })

  it('R3 /return-settlement 缺参：零结算请求 + 「订单不存在」+ 不渲染空收据', async () => {
    const entries = ['/return-settlement', '/return-settlement?order_id=', '/return-settlement?order_id=null']
    const observed = []
    for (const entry of entries) {
      renderPage('/return-settlement', ReturnSettlement, entry)
      await waitFor(() => {
        expect(screen.getByText(TERMINAL)).toBeTruthy()
      })
      observed.push({
        entry,
        terminal: !!screen.queryByText(TERMINAL),
        spinner: !!screen.queryByText(SPINNER),
        zeroRequests: !containsUrl('/user/settlements/') && !endsWithUrl('/orders/'),
        receipt: !!screen.queryByText('归还申请已提交')
          || !!screen.queryByText('暂无差额')
          || !!screen.queryByText('实际租金'),
      })
    }

    renderPage('/return-settlement', NaiveReturnSettlement, '/return-settlement')
    await waitFor(() => {
      expect(screen.getByText('归还申请已提交')).toBeTruthy()
    })
    const naive = {
      receipt: !!screen.queryByText('归还申请已提交') && !!screen.queryByText('暂无差额'),
      terminal: !!screen.queryByText(TERMINAL),
    }
    cleanup()

    const terminalText = observed.every((o) => o.terminal) ? 1 : 0
    const noSpinner = observed.every((o) => !o.spinner) ? 1 : 0
    const zeroSettlement = observed.every((o) => o.zeroRequests) ? 1 : 0
    const nullLiteral = observed
      .filter((o) => o.entry === '/return-settlement?order_id=null')
      .every((o) => o.terminal && o.zeroRequests) ? 1 : 0
    const noReceipt = observed.every((o) => !o.receipt) ? 1 : 0
    const naiveRed = naive.receipt && !naive.terminal ? 1 : 0

    expect(terminalText, '三入口都必须渲染「订单不存在」').toBe(1)
    expect(noSpinner, '终止态不得停留在「加载中...」').toBe(1)
    expect(zeroSettlement, '缺参时不得请求结算 / 订单接口').toBe(1)
    expect(nullLiteral, '?order_id=null 归一化后必须同样终止且零请求').toBe(1)
    expect(noReceipt, '缺参时不得渲染收据（感谢语 / 暂无差额 / 实际租金）').toBe(1)
    expect(naiveRed, '修前形态（直接渲染空收据）必须被判据判红').toBe(1)

    emit(`R3_TERMINAL_TEXT=${terminalText}`)
    emit(`R3_NO_SPINNER=${noSpinner}`)
    emit(`R3_ZERO_SETTLEMENT_REQUESTS=${zeroSettlement}`)
    emit(`R3_NULL_LITERAL_TERMINAL=${nullLiteral}`)
    emit(`R3_NO_RECEIPT=${noReceipt}`)
    emit(`R3_NAIVE_RECEIPT_RED=${naiveRed}`)
  })

  it('R4 带参主链路零回归 + canonical 接线不变', async () => {
    renderPage('/return', ReturnConfirm, '/return?order_id=order-1&instrument=inst-1')
    await waitFor(() => {
      expect(screen.getByText('物流信息')).toBeTruthy()
    })
    const returnWithParam = !!screen.queryByText('归还乐器')
      && endsWithUrl('/orders/order-1')
      && endsWithUrl('/public/instruments/inst-1')
      ? 1 : 0

    renderPage('/staff/receive', StaffReceiveConfirm, '/staff/receive?order_id=order-1&instrument=inst-1')
    await waitFor(() => {
      expect(screen.getByText('定损评估')).toBeTruthy()
    })
    const staffReceiveWithParam = !!screen.queryByText('接收确认')
      && endsWithUrl('/orders/order-1')
      && endsWithUrl('/public/instruments/inst-1')
      ? 1 : 0

    renderPage('/return-settlement', ReturnSettlement, '/return-settlement?order_id=order-1')
    await waitFor(() => {
      expect(screen.getByText('暂无差额')).toBeTruthy()
    })
    const settlementWithParam = !!screen.queryByText('归还申请已提交')
      && endsWithUrl('/user/settlements/order-1/calculate')
      && endsWithUrl('/orders/order-1')
      ? 1 : 0
    cleanup()

    const expected = {
      '/return': 'ReturnConfirm',
      '/staff/receive': 'StaffReceiveConfirm',
      '/return-settlement': 'ReturnSettlement',
    }
    const routes = discoverH5Routes()
    const wired = Object.entries(expected).filter(([path, component]) => {
      const hit = routes.find((r) => r.path === path)
      return !!hit && hit.component === component
    }).length

    expect(returnWithParam, '带参 /return 主链路必须仍渲染归还页并发正确请求').toBe(1)
    expect(staffReceiveWithParam, '带参 /staff/receive 主链路必须仍渲染接收页').toBe(1)
    expect(settlementWithParam, '带参 /return-settlement 主链路必须仍渲染收据').toBe(1)
    expect(wired, '三条 canonical 路由必须仍指向本单三个组件').toBe(3)

    emit(`R4_RETURN_WITH_PARAM=${returnWithParam}`)
    emit(`R4_STAFF_RECEIVE_WITH_PARAM=${staffReceiveWithParam}`)
    emit(`R4_SETTLEMENT_WITH_PARAM=${settlementWithParam}`)
    emit(`R4_CANONICAL_ROUTES_WIRED=${wired}`)
  })

  it('R5 /staff/receive 缺 instrument：不发空 id 乐器请求，从订单推导上下文', async () => {
    renderPage('/staff/receive', StaffReceiveConfirm, '/staff/receive?order_id=order-1')
    await waitFor(() => {
      expect(screen.getByText('SN-SMOKE-1')).toBeTruthy()
    })
    const noEmptyInstrumentRequest = !endsWithUrl('/public/instruments/') ? 1 : 0
    const derivedInstrumentRequest = fetchUrls()
      .filter((url) => url.endsWith('/public/instruments/inst-1')).length === 1 ? 1 : 0
    const instrumentContext = !!screen.queryByText('SN-SMOKE-1') ? 1 : 0
    cleanup()

    expect(noEmptyInstrumentRequest, '不得出现尾部为空的 /public/instruments/ 请求').toBe(1)
    expect(derivedInstrumentRequest, '必须按订单 instrument_id 请求 /public/instruments/inst-1').toBe(1)
    expect(instrumentContext, '必须渲染推导出的乐器上下文（SN）').toBe(1)

    emit(`R5_NO_EMPTY_INSTRUMENT_REQUEST=${noEmptyInstrumentRequest}`)
    emit(`R5_DERIVED_INSTRUMENT_REQUEST=${derivedInstrumentRequest}`)
    emit(`R5_INSTRUMENT_CONTEXT=${instrumentContext}`)
  })
