// #3394 R1–R3：H5 `/payment` 与 `/repair-quote` 缺参直达（手输地址 / 外链 /
// 截断分享）时的「缺参终止态」契约。
//
// 断言的用户面契约（Accepted Plan #3394 §D2 / §D3 + Verification Matrix R1–R3）：
//   1. `/payment` 缺 `type`（含 `?type=`），或非 `membership` 缺 `id`
//      （`?type=rent`、`?type=rent&id=`、`?type=appeal`）不得出现「加载中...」，
//      必须渲染既有终止文案「支付参数缺失，请从订单详情重新进入」，且**零**业务请求
//      （`/pay/*`、`/orders/`、`/user/settlements/`）；
//   2. `/repair-quote` 缺 `request_id`（含 `?request_id=`）不得停在「加载中...」，
//      必须渲染「维修工单不存在」，且零 `/repair-requests/` 请求；
//   3. 带参主链路零回归：`/payment?type=rent&id=…` 仍走 `/pay/calculate`；
//      `/payment?type=membership&amount=99`（无 `id`，注册漏斗合法形态）按 #3400 翻转后
//      直接装载会员费页（「会员入会费」），不请求 `/pay/calculate` 与 `/pay/prepay`；
//      `/repair-quote?request_id=…` 仍渲染费用明细与确认支付；canonical 路由仍直接指向两个组件本体；
//   4. 可假性：同文件内联复刻修前形态（`useState(true)` + 有参才取数 + 无终止分支）
//      在同一入口下**必然**出现「加载中...」，证明 R1/R2 的判据不是恒真断言。
//
// 证据 token 走 process.stdout（page-smoke 的 setup.js 已 mock console.log）。
import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest'
import { render, cleanup, waitFor, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useSearchParams } from 'react-router-dom'
import { useState, useEffect } from 'react'
import { View, Text } from '@tarojs/components'
import Payment from '../../src/pages/Payment'
import RepairQuote from '../../src/pages/RepairQuote'
import { customerToken, installFetchMock } from './mock-platform'
import { fixtures } from './fixtures'
import { discoverH5Routes } from './routes'

const emit = (token) => process.stdout.write(`${token}\n`)

const SPINNER = '加载中...'
const PAYMENT_TERMINAL = '支付参数缺失，请从订单详情重新进入'
const REPAIR_TERMINAL = '维修工单不存在'

// 业务请求判定串（缺参形态必须一次都不发）。
const PAYMENT_BUSINESS = ['/pay/', '/orders/', '/user/settlements/']
const REPAIR_BUSINESS = ['/repair-requests/']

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

const ok = (data) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => ({ code: 20000, data, message: 'success' }),
  text: async () => '',
  clone() { return this },
})

beforeEach(() => {
  // 两个页面都属顾客域（#2964）；setup.js 默认员工 token，这里显式换顾客。
  window.localStorage.setItem('token', customerToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
})

afterEach(() => {
  cleanup()
})

// ---------------------------------------------------------------------------
// 修前形态负例：内联复刻修复前的 `Payment`（`useState(true)` + `if (!pType) return`
// + 无缺参终止分支）。若该组件在缺参入口下**不**转圈，说明「永久 spinner」这一
// 判据失效，R1 的绿也就不再可信。
// ---------------------------------------------------------------------------
function NaivePayment() {
  const [searchParams] = useSearchParams()
  const pType = searchParams.get('type') || ''
  const [loading, setLoading] = useState(true)
  useEffect(() => {
    if (!pType) return
    setLoading(false)
  }, [pType])
  if (loading) {
    return (
      <div className="h-screen flex items-center justify-center">
        <span className="text-zinc-400">{SPINNER}</span>
      </div>
    )
  }
  return <div>支付数据不存在</div>
}

// 修前形态负例：内联复刻修复前的 `RepairQuote`（`if (!requestId) return` 且
// `if (loading)` 在终止分支之前）。
function NaiveRepairQuote() {
  const [searchParams] = useSearchParams()
  const requestId = searchParams.get('request_id')
  const [loading, setLoading] = useState(true)
  useEffect(() => {
    if (!requestId) return
    setLoading(false)
  }, [requestId])
  if (loading) {
    return (
      <View className="h-screen flex items-center justify-center">
        <Text className="text-zinc-400">{SPINNER}</Text>
      </View>
    )
  }
  return (
    <View>
      <Text>{REPAIR_TERMINAL}</Text>
    </View>
  )
}

describe('R1 /payment 缺参终止态', () => {
  it('R1 五个缺参入口均渲染终止态、无 spinner、零业务请求；修前形态负例仍转圈', async () => {
    const entries = [
      '/payment',
      '/payment?type=',
      '/payment?type=rent',
      '/payment?type=rent&id=',
      '/payment?type=appeal',
    ]
    let terminalHits = 0
    let spinnerHits = 0
    let businessTotal = 0
    let appealNoIdTerminal = 0

    for (const entry of entries) {
      const mark = fetchCallUrls().length
      renderAt(entry, '/payment', <Payment />)
      await waitFor(() => {
        expect(screen.queryByText(PAYMENT_TERMINAL)).not.toBeNull()
      })
      const hasTerminal = screen.queryByText(PAYMENT_TERMINAL) !== null
      const hasSpinner = screen.queryByText(SPINNER) !== null
      const business = businessRequestsSince(mark, PAYMENT_BUSINESS)
      const hit = hasTerminal && !hasSpinner && business === 0
      if (hit) terminalHits += 1
      if (hasSpinner) spinnerHits += 1
      businessTotal += business
      if (entry === '/payment?type=appeal' && hit) appealNoIdTerminal = 1
      cleanup()
    }

    // 负例：修前形态在缺参入口下必须仍出现 spinner（判据可假）
    renderAt('/payment', '/payment', <NaivePayment />)
    await waitFor(() => {
      expect(screen.queryByText(SPINNER)).not.toBeNull()
    })
    const naiveSpinner = screen.queryByText(SPINNER) !== null
    cleanup()

    emit(`R1_TERMINAL_TEXT=${terminalHits === entries.length ? 1 : 0}`)
    emit(`R1_NO_SPINNER=${spinnerHits === 0 ? 1 : 0}`)
    emit(`R1_ZERO_BUSINESS_REQUESTS=${businessTotal === 0 ? 1 : 0}`)
    emit(`R1_APPEAL_NO_ID_TERMINAL=${appealNoIdTerminal}`)
    emit(`R1_NAIVE_SPINNER_RED=${naiveSpinner ? 1 : 0}`)

    expect(terminalHits).toBe(entries.length)
    expect(spinnerHits).toBe(0)
    expect(businessTotal).toBe(0)
    expect(appealNoIdTerminal).toBe(1)
    expect(naiveSpinner).toBe(true)
  })
})

describe('R2 /repair-quote 缺参终止态', () => {
  it('R2 两个缺参入口均渲染终止态、无 spinner、零工单请求；修前形态负例仍转圈', async () => {
    const entries = ['/repair-quote', '/repair-quote?request_id=']
    let terminalHits = 0
    let spinnerHits = 0
    let businessTotal = 0

    for (const entry of entries) {
      const mark = fetchCallUrls().length
      renderAt(entry, '/repair-quote', <RepairQuote />)
      await waitFor(() => {
        expect(screen.queryByText(REPAIR_TERMINAL)).not.toBeNull()
      })
      const hasTerminal = screen.queryByText(REPAIR_TERMINAL) !== null
      const hasSpinner = screen.queryByText(SPINNER) !== null
      const business = businessRequestsSince(mark, REPAIR_BUSINESS)
      if (hasTerminal && !hasSpinner && business === 0) terminalHits += 1
      if (hasSpinner) spinnerHits += 1
      businessTotal += business
      cleanup()
    }

    renderAt('/repair-quote', '/repair-quote', <NaiveRepairQuote />)
    await waitFor(() => {
      expect(screen.queryByText(SPINNER)).not.toBeNull()
    })
    const naiveSpinner = screen.queryByText(SPINNER) !== null
    cleanup()

    emit(`R2_TERMINAL_TEXT=${terminalHits === entries.length ? 1 : 0}`)
    emit(`R2_NO_SPINNER=${spinnerHits === 0 ? 1 : 0}`)
    emit(`R2_ZERO_REPAIR_REQUESTS=${businessTotal === 0 ? 1 : 0}`)
    emit(`R2_NAIVE_SPINNER_RED=${naiveSpinner ? 1 : 0}`)

    expect(terminalHits).toBe(entries.length)
    expect(spinnerHits).toBe(0)
    expect(businessTotal).toBe(0)
    expect(naiveSpinner).toBe(true)
  })
})

describe('R3 带参主链路回归 + membership 豁免 + canonical 接线', () => {
  it('R3 带参支付与报价仍取数渲染，membership 无 id 不落终止态，canonical 路由仍指向组件本体', async () => {
    const baseFetch = installFetchMock()
    const urls = []
    vi.stubGlobal('fetch', vi.fn(async (input, init) => {
      const url = String(input)
      urls.push(url)
      if (url.includes('/repair-requests/req-1/quotes')) {
        return ok({ list: [{ status: 'accepted', material_fee: 1000, service_fee: 2000, logistics_fee: 0, total_amount: 3000 }] })
      }
      if (url.includes('/repair-requests/req-1')) {
        return ok({ id: 'req-1', status: 'pending_payment', merchant_type: 'self' })
      }
      return baseFetch(input, init)
    }))

    // `/payment?type=rent&id=order-1` → 支付确认 + fixtures.payment.amount=40000
    renderAt('/payment?type=rent&id=order-1', '/payment', <Payment />)
    await waitFor(() => {
      expect(screen.queryAllByText('支付确认').length).toBeGreaterThan(0)
    })
    const paymentWithParam =
      screen.queryByText(PAYMENT_TERMINAL) === null
      && (document.body.textContent || '').includes('¥400.00')
      && urls.some((u) => u.includes('/pay/calculate'))
        ? 1
        : 0
    cleanup()

    // `/payment?type=membership&amount=99`（无 `id`）→ membership 豁免 `id` 必填；
    // #3400 翻转：直接装载会员费页（amount=99 分 → ¥0.99），不请求 `/pay/calculate`。
    const membershipMark = urls.length
    renderAt('/payment?type=membership&amount=99', '/payment', <Payment />)
    await waitFor(() => {
      expect(document.body.textContent || '').toContain('会员入会费')
    })
    const membershipWindow = urls.slice(membershipMark)
    const membershipCalculateCalls = membershipWindow.filter((u) => u.includes('/pay/calculate')).length
    const membershipPrepayCalls = membershipWindow.filter((u) => u.includes('/pay/prepay')).length
    const membershipWithoutId =
      screen.queryByText(PAYMENT_TERMINAL) === null
      && screen.queryByText(SPINNER) === null
      && (document.body.textContent || '').includes('会员入会费')
      && membershipCalculateCalls === 0
        ? 1
        : 0
    const membershipNoCalculate =
      membershipCalculateCalls === 0 && membershipPrepayCalls === 0 ? 1 : 0
    cleanup()

    // `/repair-quote?request_id=req-1` → 费用明细 + 合计 + 确认支付按钮
    const repairMark = urls.length
    renderAt('/repair-quote?request_id=req-1', '/repair-quote', <RepairQuote />)
    await waitFor(() => {
      expect(screen.queryByText('费用明细')).not.toBeNull()
    })
    await waitFor(() => {
      expect(screen.queryByText('合计')).not.toBeNull()
    })
    const repairUrls = urls.slice(repairMark)
    const repairQuoteWithParam =
      screen.queryByText(REPAIR_TERMINAL) === null
      && (document.body.textContent || '').includes('¥30.00')
      && screen.queryByText('确认支付') !== null
      && repairUrls.some((u) => u.includes('/repair-requests/req-1/quotes'))
      && repairUrls.some((u) => u.includes('/repair-requests/req-1'))
        ? 1
        : 0
    cleanup()

    // canonical 路由接线：真实解析 src/App-H5.jsx
    const routes = discoverH5Routes()
    const paymentRoute = routes.find((r) => r.path === '/payment')
    const repairQuoteRoute = routes.find((r) => r.path === '/repair-quote')
    const wired =
      (paymentRoute && paymentRoute.component === 'Payment' ? 1 : 0)
      + (repairQuoteRoute && repairQuoteRoute.component === 'RepairQuote' ? 1 : 0)

    emit(`R3_PAYMENT_WITH_PARAM=${paymentWithParam}`)
    emit(`R3_MEMBERSHIP_WITHOUT_ID=${membershipWithoutId}`)
    emit(`R3_MEMBERSHIP_NO_CALCULATE=${membershipNoCalculate}`)
    emit(`R3_REPAIR_QUOTE_WITH_PARAM=${repairQuoteWithParam}`)
    emit(`R3_CANONICAL_ROUTES_WIRED=${wired}`)

    expect(paymentWithParam).toBe(1)
    expect(membershipWithoutId).toBe(1)
    expect(membershipNoCalculate).toBe(1)
    expect(repairQuoteWithParam).toBe(1)
    expect(wired).toBe(2)
  })
})

// 夹具自检：带参回归依赖 setup.js 的 fetch 桩返回真实支付对象。
describe('R3 夹具自检', () => {
  it('R3 fixtures expose the payment amount used by the with-param regression', () => {
    expect(fixtures.payment?.amount).toBe(40000)
  })
})
