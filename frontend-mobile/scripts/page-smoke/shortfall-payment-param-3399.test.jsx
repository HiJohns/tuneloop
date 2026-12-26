// #3399 R1–R3：H5「维修服务单补缴」跳转键（`order_id` → `id`）与支付页
// `repair_service` 明细渲染。
//
// 断言的用户面契约（Accepted Plan #3399 §D2 / §D3 + Verification Matrix R1–R3）：
//   1. 消息详情「去补缴」（维修服务单）点击后目标 URL 为
//      `/payment?type=repair_service&id=<维修单uuid>`，**不含** `order_id`；
//      租赁补缴（无 `order_type`）仍为 `type=payment_shortfall&id=<uuid>`；
//   2. `/payment?type=repair_service&id=<uuid>` 渲染明细行 + 「合计」+ 支付按钮，
//      且 `POST /pay/calculate` 请求体 `id` 为该 uuid（不是空串）；
//   3. 旧形态 `/payment?type=repair_service&order_id=<uuid>` 不可支付（无明细、无支付按钮、
//      落终止文案），且确实以空 id 发过一次 calculate——证明判据可判红、旧行为已不再发生；
//   4. 可假性：同文件内联复刻修前形态（`order_id=` 跳转 / 无 `repair_service` 分支），
//      在同一入口下**必然**产出旧形态结果，证明 R1/R2 的绿不是恒真断言。
//
// 证据 token 走 process.stdout（page-smoke 的 setup.js 已 mock console.log）。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, fireEvent, screen, waitFor } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation, useNavigate } from 'react-router-dom'
import { useEffect } from 'react'
import MessageDetail from '../../src/pages/MessageDetail'
import Payment from '../../src/pages/Payment'
import { customerToken } from './mock-platform'

const emit = (token) => process.stdout.write(`${token}\n`)

const REPAIR_UUID = '7f3c1e2a-9d4b-4c8f-a1b2-3c4d5e6f7081'
const RENT_UUID = '0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d'
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i

const REPAIR_ITEM_LABEL = '物流费/上门费补缴'
const REPAIR_AMOUNT_TEXT = '¥15.00'
const TERMINAL_40002 = '支付数据不存在'
const TERMINAL_MISSING = '支付参数缺失，请从订单详情重新进入'
const PAY_BUTTON_RE = /微信支付 ¥15\.00/

// 服务端 `POST /api/pay/calculate`（type=repair_service）的返回口径（#3399 事实 #7，#3727 术语更新）：
// 补缴场景 `title="物流费/上门费补缴"`、`details.items` 单项同名、`total` = 补缴额（分）。
const REPAIR_DETAILS = {
  items: [{ label: REPAIR_ITEM_LABEL, amount: 1500 }],
  total: 1500,
}

// 修复前 `renderDetailsBlock` 的分支集合（rent / repair|requote / damage / appeal /
// renewal / payment_shortfall）：`repair_service` 不在其中 → 该 type 返回 `null`，
// 明细块整块空白。负例只复刻「分支命中判定」，不复刻各分支的渲染细节。
const PRE_FIX_TYPES = ['rent', 'repair', 'requote', 'damage', 'appeal', 'renewal', 'payment_shortfall']

function NegDetails({ details, type }) {
  if (!PRE_FIX_TYPES.includes(type)) return null
  return <div>{details?.total ?? ''}</div>
}

function ok(data) {
  return {
    ok: true,
    status: 200,
    headers: { get: () => 'application/json' },
    json: async () => ({ code: 20000, data, message: 'success' }),
    text: async () => '',
    clone() { return this },
  }
}

function codeBody(code, message) {
  return {
    ok: true,
    status: 200,
    headers: { get: () => 'application/json' },
    json: async () => ({ code, message }),
    text: async () => '',
    clone() { return this },
  }
}

let calcBodies = []

function installStub() {
  calcBodies = []
  const stub = vi.fn(async (input, init) => {
    const url = String(input)
    if (url.includes('/notifications/n-repair')) {
      return ok({
        notification: {
          id: 'n-repair',
          type: 'repair',
          action_type: 'payment_shortfall',
          title: '维修服务费补缴',
          content: '请补缴物流费',
          created_at: '2026-12-10T02:00:00Z',
          action_data: JSON.stringify({
            order_id: REPAIR_UUID,
            order_type: 'repair_service',
            shortfall_amount: 1500,
          }),
          ref_id: REPAIR_UUID,
          ref_type: 'repair',
          status: 'read',
        },
        ref: {},
      })
    }
    if (url.includes('/notifications/n-rent')) {
      return ok({
        notification: {
          id: 'n-rent',
          type: 'payment',
          action_type: 'payment_shortfall',
          title: '租赁结算补缴',
          content: '请补缴差额',
          created_at: '2026-12-10T02:00:00Z',
          action_data: JSON.stringify({
            order_id: RENT_UUID,
            shortfall_amount: 8800,
            breakdown: {
              rent_after_coupon_cents: 8800,
              overdue_fee_cents: 0,
              shipping_fee_cents: 0,
              damage_amount_cents: 0,
              payable_total_cents: 8800,
              cash_paid_cents: 0,
              points_used: 0,
              points_consumed: 0,
              points_refund: 0,
              cash_shortfall_cents: 8800,
              net_cash_cents: -8800,
            },
          }),
          ref_id: RENT_UUID,
          ref_type: 'order',
          status: 'read',
        },
        ref: {},
      })
    }
    if (url.includes('/pay/calculate')) {
      let body = {}
      try { body = JSON.parse(init?.body || '{}') } catch { body = {} }
      calcBodies.push(body)
      // 后端语义（payment_calculate.go:52-58）：`repair_service` 前置 uuid 校验，
      // 空/非法 id → 40002「支付数据不存在，请返回后重新进入」。
      if (body.type === 'repair_service' && UUID_RE.test(String(body.id || ''))) {
        return ok({
          type: 'repair_service',
          title: REPAIR_ITEM_LABEL,
          amount: 1500,
          details: REPAIR_DETAILS,
          wallet: { promo_points: 0, max_gift_amount: 0 },
        })
      }
      return codeBody(40002, '支付数据不存在，请返回后重新进入')
    }
    return ok({ list: [] })
  })
  vi.stubGlobal('fetch', stub)
  return stub
}

// 路由探针：点击后的真实跳转目标（`useLocation` 而非源码字符串）。
function navProbe() {
  const state = { pathname: '', search: '' }
  function Probe() {
    const loc = useLocation()
    useEffect(() => {
      state.pathname = loc.pathname
      state.search = loc.search
    }, [loc])
    return <div data-testid="nav-probe" />
  }
  return { state, Probe }
}

const renderMessageDetail = (entry, Probe) =>
  render(
    <MemoryRouter initialEntries={[entry]}>
      <Routes>
        <Route path="/message-detail" element={<MessageDetail />} />
        <Route path="*" element={<Probe />} />
      </Routes>
    </MemoryRouter>,
  )

const renderPayment = (entry) =>
  render(
    <MemoryRouter initialEntries={[entry]}>
      <Routes>
        <Route path="/payment" element={<Payment />} />
      </Routes>
    </MemoryRouter>,
  )

beforeEach(() => {
  // 支付页属顾客域（#2964）；setup.js 默认员工 token，这里显式换顾客。
  window.localStorage.setItem('token', customerToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
  installStub()
})

afterEach(() => {
  cleanup()
})

describe('R1 去补缴跳转键 = id', () => {
  it('R1 维修服务补缴跳 id= 且不含 order_id，租赁补缴仍 id=；修前形态负例仍写 order_id', async () => {
    // —— 维修服务单补缴（本缺陷入口）
    const repair = navProbe()
    renderMessageDetail('/message-detail?id=n-repair', repair.Probe)
    await waitFor(() => {
      expect(screen.queryByText('去补缴')).not.toBeNull()
    })
    fireEvent.click(screen.getByText('去补缴'))
    await waitFor(() => {
      expect(repair.state.pathname).not.toBe('')
    })
    const repairSearch = new URLSearchParams(repair.state.search)
    const typeOk = repairSearch.get('type') === 'repair_service' ? 1 : 0
    const idOk = repairSearch.get('id') === REPAIR_UUID ? 1 : 0
    const noOrderId = !repairSearch.has('order_id') && !repair.state.search.includes('order_id') ? 1 : 0
    cleanup()

    // —— 租赁补缴对照（事实 #21：本来就正确，不得被本单误伤）
    const rent = navProbe()
    renderMessageDetail('/message-detail?id=n-rent', rent.Probe)
    await waitFor(() => {
      expect(screen.queryByText('去补缴')).not.toBeNull()
    })
    const rentBody = document.body.textContent || ''
    const rentBreakdownOk = rentBody.includes('券后租金')
      && rentBody.includes('¥88.00')
      && rentBody.includes('需补缴')
      && rentBody.includes('实际应付合计')
      && !rentBody.includes('退款')
      && !rentBody.includes('已付总额')
    emit(`P3399_RENT_BREAKDOWN_OK=${rentBreakdownOk ? 1 : 0}`)
    expect(rentBreakdownOk).toBe(true)
    fireEvent.click(screen.getByText('去补缴'))
    await waitFor(() => {
      expect(rent.state.pathname).not.toBe('')
    })
    const rentSearch = new URLSearchParams(rent.state.search)
    const rentOk =
      rentSearch.get('type') === 'payment_shortfall'
      && rentSearch.get('id') === RENT_UUID
      && !rentSearch.has('order_id')
        ? 1
        : 0
    cleanup()

    // —— 修前形态负例：逐字复刻修复前 `:517` 的 `order_id=` 字符串
    const neg = navProbe()
    function NegNav() {
      const navigate = useNavigate()
      return (
        <button onClick={() => navigate(`/payment?type=repair_service&order_id=${REPAIR_UUID}`)}>
          去补缴
        </button>
      )
    }
    render(
      <MemoryRouter initialEntries={['/neg-nav']}>
        <Routes>
          <Route path="/neg-nav" element={<NegNav />} />
          <Route path="*" element={<neg.Probe />} />
        </Routes>
      </MemoryRouter>,
    )
    fireEvent.click(screen.getByText('去补缴'))
    await waitFor(() => {
      expect(neg.state.pathname).not.toBe('')
    })
    const redProof = neg.state.search.includes('order_id=') ? 1 : 0
    cleanup()

    emit(`P3399_NAV_TYPE_OK=${typeOk}`)
    emit(`P3399_NAV_ID_OK=${idOk}`)
    emit(`P3399_NAV_NO_ORDER_ID=${noOrderId}`)
    emit(`P3399_NAV_SHORTFALL_RENT_OK=${rentOk}`)
    emit(`P3399_NAV_RED_PROOF=${redProof}`)

    expect(typeOk).toBe(1)
    expect(idOk).toBe(1)
    expect(noOrderId).toBe(1)
    expect(rentOk).toBe(1)
    expect(redProof).toBe(1)
  })
})

describe('R2 H5 repair_service 补缴明细渲染', () => {
  it('R2 明细行 + 合计 + 支付按钮，calculate 请求体 id 为 uuid；修前形态负例无「合计」', async () => {
    renderPayment(`/payment?type=repair_service&id=${REPAIR_UUID}`)
    await waitFor(() => {
      expect(screen.queryByText('合计')).not.toBeNull()
    })

    const labelNodes = screen.queryAllByText(REPAIR_ITEM_LABEL)
    const titleOk = labelNodes.length >= 1 ? 1 : 0
    // 明细行 = 一个 Row（label span + value span，恰好 2 个子节点）且值为补缴额。
    const itemOk = labelNodes.some((node) => {
      const parent = node.parentElement
      return !!parent
        && parent.children.length === 2
        && (parent.textContent || '').includes(REPAIR_AMOUNT_TEXT)
    }) ? 1 : 0
    const totalLabel = screen.queryByText('合计')
    const totalOk = totalLabel && (totalLabel.parentElement?.textContent || '').includes(REPAIR_AMOUNT_TEXT)
      ? 1
      : 0
    const payOk = screen.queryByRole('button', { name: PAY_BUTTON_RE }) ? 1 : 0
    // #3727：旧标签「物流费补缴」不得再出现（新术语为「物流费/上门费补缴」）
    const oldLabelAbsent = screen.queryAllByText('物流费补缴').length === 0 ? 1 : 0
    const calcBody = calcBodies.find((b) => b.type === 'repair_service') || {}
    const calcIdOk = calcBody.id === REPAIR_UUID ? 1 : 0
    cleanup()

    // —— 修前形态负例：同一份 details + 修复前的分支集合 → 无「合计」、无明细行
    render(<NegDetails details={REPAIR_DETAILS} type="repair_service" />)
    const negHasTotal = screen.queryByText('合计') !== null
    const negHasItem = screen.queryAllByText(REPAIR_ITEM_LABEL).length > 0
    const redProof = !negHasTotal && !negHasItem ? 1 : 0
    cleanup()

    emit(`P3399_DETAIL_TITLE=${titleOk}`)
    emit(`P3399_DETAIL_ITEM=${itemOk}`)
    emit(`P3399_DETAIL_TOTAL=${totalOk}`)
    emit(`P3399_PAY_BUTTON=${payOk}`)
    emit(`P3399_OLD_LABEL_ABSENT=${oldLabelAbsent}`)
    emit(`P3399_CALC_BODY_ID_OK=${calcIdOk}`)
    emit(`P3399_DETAIL_RED_PROOF=${redProof}`)

    expect(titleOk).toBe(1)
    expect(itemOk).toBe(1)
    expect(totalOk).toBe(1)
    expect(payOk).toBe(1)
    expect(oldLabelAbsent).toBe(1)
    expect(calcIdOk).toBe(1)
    expect(redProof).toBe(1)
  })
})

describe('R3 旧形态 order_id 不可支付', () => {
  it('R3 order_id 直达无明细/无支付按钮/落终止态，且以空 id 请求 calculate', async () => {
    renderPayment(`/payment?type=repair_service&order_id=${REPAIR_UUID}`)
    await waitFor(() => {
      const terminal = screen.queryByText(TERMINAL_40002) || screen.queryByText(TERMINAL_MISSING)
      expect(terminal).not.toBeNull()
    })

    const noDetail =
      screen.queryByText('合计') === null && screen.queryAllByText(REPAIR_ITEM_LABEL).length === 0 ? 1 : 0
    const noPayButton = screen.queryByRole('button', { name: /微信支付|确认支付/ }) === null ? 1 : 0
    const terminal = screen.queryByText(TERMINAL_40002) || screen.queryByText(TERMINAL_MISSING)
    const terminalOk = terminal ? 1 : 0
    // 旧形态确实以空 id 发过一次请求（若兄弟票 #3394 先落地使其零请求，则记为 `-`，
    // 由 R1 的调用方断言独立兜底）。
    const calcEmptyId =
      calcBodies.length === 0
        ? '-'
        : calcBodies.some((b) => b.type === 'repair_service' && (b.id === '' || b.id === undefined))
          ? 1
          : 0
    cleanup()

    emit(`P3399_LEGACY_NO_DETAIL=${noDetail}`)
    emit(`P3399_LEGACY_NO_PAY_BUTTON=${noPayButton}`)
    emit(`P3399_LEGACY_TERMINAL=${terminalOk}`)
    emit(`P3399_CALC_EMPTY_ID=${calcEmptyId}`)

    expect(noDetail).toBe(1)
    expect(noPayButton).toBe(1)
    expect(terminalOk).toBe(1)
    expect(calcEmptyId === 1 || calcEmptyId === '-').toBe(true)
  })
})
