// #3657：维修师/员工查看维修服务详情不得渲染顾客 CTA（H5/weapp 共用 RepairServiceDetail）。
// 覆盖：pending_payment（pending/accepted）、pending_quote 未指派、paid、adjust_pending、
// closed 待补缴的正负角色断言 + 遗留员工 token（role=USER, oid/tid）+ 可证伪未门控负例。
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, cleanup, fireEvent, waitFor, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import RepairServiceDetail from '../../src/pages/RepairServiceDetail'
import { dialog } from '../../src/platform'
import { isStaffRole } from '../../src/utils/role'
import { makeToken, customerToken } from './mock-platform'

const emit = (token) => process.stdout.write(`${token}\n`)
const bit = (v) => (v ? '1' : '0')

const REPAIR_ID = 'repair-3657-detail'

const jsonResp = (payload) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => payload,
  text: async () => JSON.stringify(payload),
  clone() { return this },
})
const ok = (data) => jsonResp({ code: 20000, data, message: 'success' })

const b64 = (obj) => `smoke.${btoa(JSON.stringify(obj))}.signature`
const legacyStaffToken = () => b64({
  sub: 'user-1', user_id: 'user-1', id: 'user-1',
  role: 'USER', oid: 'org-1', tid: 'tenant-1',
  exp: Math.floor(Date.now() / 1000) + 86400,
})

const setToken = (token) => {
  window.localStorage.setItem('token', token)
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const baseRepair = (status, extra = {}) => ({
  id: REPAIR_ID,
  repair_code: 'R3657',
  description: '钢琴维修',
  status,
  quote_repair_cents: 20000,
  quote_material_cents: 0,
  quote_logistics_cents: 8000,
  quote_status: 'pending',
  ...extra,
})

const buildDetail = (repair, payments = {}) => ({
  repair,
  logistics_fees: [],
  timeline: [],
  payments: {
    made_cents: 0,
    pending_shortfall_cents: 0,
    refund_cents: 0,
    records: [],
    ...payments,
  },
})

const installDetailFetch = (detailData) => {
  const calls = []
  const fetchMock = vi.fn(async (input, init) => {
    const url = String(input)
    const method = String(init?.method || 'GET').toUpperCase()
    calls.push({ url, method })
    if (url.includes(`/user/repair-services/${REPAIR_ID}/accept`) && method === 'POST') {
      return ok({ payable_cents: 0 })
    }
    if (url.includes(`/user/repair-services/${REPAIR_ID}`) && method === 'GET') {
      return ok(detailData)
    }
    return ok({ list: [] })
  })
  vi.stubGlobal('fetch', fetchMock)
  return calls
}

const renderDetail = () => {
  window.history.replaceState({}, '', `/repair-service-detail?order_id=${REPAIR_ID}`)
  return render(
    <MemoryRouter initialEntries={[`/repair-service-detail?order_id=${REPAIR_ID}`]}>
      <Routes>
        <Route path="/repair-service-detail" element={<RepairServiceDetail />} />
      </Routes>
    </MemoryRouter>
  )
}

const hasCustomerPaymentCta = () => Boolean(
  screen.queryByText(/接受报价并支付/) ||
  screen.queryByText(/拒绝报价/) ||
  screen.queryByText(/去支付/)
)

afterEach(() => {
  cleanup()
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
})

describe('#3657 员工视角顾客动作门控', () => {
  it('STAFF pending_payment(pending)：无顾客 CTA，显示只读提示与应付金额', async () => {
    vi.spyOn(dialog, 'alert').mockImplementation(() => {})
    setToken(makeToken())
    const calls = installDetailFetch(buildDetail(baseRepair('pending_payment', { quote_status: 'pending' })))
    renderDetail()
    await screen.findByText('待支付', {}, { timeout: 5000 })
    const body = document.body.textContent || ''
    const noCta = !hasCustomerPaymentCta() && !calls.some((c) => c.method === 'POST')
    const hint = !!screen.queryByText('已报价，等待顾客确认报价并支付') &&
      !!screen.queryByText('合计应付') && body.includes('¥280.00')
    emit(`STAFF_PENDING_PAYMENT_NO_CTA=${bit(noCta)}`)
    emit(`STAFF_PENDING_PAYMENT_HINT=${bit(hint)}`)
    expect(noCta).toBe(true)
    expect(hint).toBe(true)
  })

  it('STAFF pending_payment(accepted)：无「去支付」，显示等待顾客支付提示', async () => {
    vi.spyOn(dialog, 'alert').mockImplementation(() => {})
    setToken(makeToken())
    installDetailFetch(buildDetail(baseRepair('pending_payment', { quote_status: 'accepted' })))
    renderDetail()
    await screen.findByText('待支付', {}, { timeout: 5000 })
    const noCta = !screen.queryByText(/去支付/) &&
      !screen.queryByText(/接受报价并支付/) && !screen.queryByText(/拒绝报价/)
    const hint = !!screen.queryByText('顾客已接受报价，等待顾客支付')
    emit(`STAFF_ACCEPTED_PAYMENT_NO_CTA=${bit(noCta && hint)}`)
    expect(noCta).toBe(true)
    expect(hint).toBe(true)
  })

  it('CUSTOMER pending_payment(pending/accepted)：保留顾客 CTA 且接受报价发出 POST', async () => {
    vi.spyOn(dialog, 'alert').mockImplementation(() => {})
    setToken(customerToken())
    const calls = installDetailFetch(buildDetail(baseRepair('pending_payment', { quote_status: 'pending' })))
    renderDetail()
    const acceptBtn = await screen.findByText(/接受报价并支付/, {}, { timeout: 5000 })
    const pendingOk = (document.body.textContent || '').includes('¥280.00') &&
      !!screen.queryByText('拒绝报价')
    fireEvent.click(acceptBtn)
    await waitFor(() => {
      expect(calls.some((c) => c.method === 'POST' && c.url.includes(`/user/repair-services/${REPAIR_ID}/accept`))).toBe(true)
    }, { timeout: 5000 })
    const postOk = calls.some((c) => c.method === 'POST' && c.url.includes(`/user/repair-services/${REPAIR_ID}/accept`))
    cleanup()

    setToken(customerToken())
    installDetailFetch(buildDetail(baseRepair('pending_payment', { quote_status: 'accepted' })))
    renderDetail()
    await screen.findByText(/去支付/, {}, { timeout: 5000 })
    const acceptedPayVisible = !!screen.queryByText(/去支付/)
    emit(`CUSTOMER_PENDING_PAYMENT_CTA=${bit(pendingOk && acceptedPayVisible)}`)
    emit(`CUSTOMER_ACCEPT_POST=${bit(postOk)}`)
    expect(pendingOk).toBe(true)
    expect(acceptedPayVisible).toBe(true)
    expect(postOk).toBe(true)
  })

  it('STAFF pending_quote 未指派：无选技师控件，显示等待顾客选择提示', async () => {
    vi.spyOn(dialog, 'alert').mockImplementation(() => {})
    setToken(makeToken())
    installDetailFetch(buildDetail(baseRepair('pending_quote', { technician_id: null })))
    renderDetail()
    await screen.findByText('等待顾客选择维修师', {}, { timeout: 5000 })
    const noSelector = !screen.queryByText('选择维修师') &&
      !screen.queryByText('加载可选择的维修师') &&
      !screen.queryByText('选择') && !screen.queryByText('暂无可选维修师')
    const hint = !!screen.queryByText('顾客尚未选择维修师，暂无可执行操作。')
    emit(`STAFF_PENDING_QUOTE_NO_SELECTOR=${bit(noSelector && hint)}`)
    expect(noSelector).toBe(true)
    expect(hint).toBe(true)
  })

  it('CUSTOMER pending_quote 未指派：保留选择维修师与加载按钮', async () => {
    vi.spyOn(dialog, 'alert').mockImplementation(() => {})
    setToken(customerToken())
    installDetailFetch(buildDetail(baseRepair('pending_quote', { technician_id: null })))
    renderDetail()
    await screen.findByText('选择维修师', {}, { timeout: 5000 })
    const ok = !!screen.queryByText('加载可选择的维修师')
    emit(`CUSTOMER_SELECT_TECH_VISIBLE=${bit(ok)}`)
    expect(ok).toBe(true)
  })

  it('STAFF paid：无寄出表单/确认按钮，显示等待顾客寄出', async () => {
    vi.spyOn(dialog, 'alert').mockImplementation(() => {})
    setToken(makeToken())
    installDetailFetch(buildDetail(baseRepair('paid')))
    renderDetail()
    await screen.findByText('等待顾客寄出', {}, { timeout: 5000 })
    const noShip = !screen.queryByText('寄出乐器') && !screen.queryByText('确认寄出') &&
      !screen.queryByPlaceholderText('如 顺丰速运') && !screen.queryByPlaceholderText('运单号')
    const hint = !!screen.queryByText('顾客已支付，等待顾客填写物流信息并寄出乐器。')
    emit(`STAFF_PAID_NO_SHIP=${bit(noShip && hint)}`)
    expect(noShip).toBe(true)
    expect(hint).toBe(true)
  })

  it('CUSTOMER paid：保留寄出乐器表单', async () => {
    vi.spyOn(dialog, 'alert').mockImplementation(() => {})
    setToken(customerToken())
    installDetailFetch(buildDetail(baseRepair('paid')))
    renderDetail()
    await screen.findByText('寄出乐器', {}, { timeout: 5000 })
    const form = !!screen.queryByText('确认寄出') &&
      !!screen.queryByPlaceholderText('如 顺丰速运') && !!screen.queryByPlaceholderText('运单号')
    emit(`CUSTOMER_SHIP_FORM=${bit(form)}`)
    expect(form).toBe(true)
  })

  it('STAFF adjust_pending：无加价响应按钮，显示等待顾客确认加价', async () => {
    vi.spyOn(dialog, 'alert').mockImplementation(() => {})
    setToken(makeToken())
    installDetailFetch(buildDetail(baseRepair('adjust_pending', {
      adjust_type: 'mandatory', adjust_note: '主板损坏',
      adjusted_quote_cents: 30000, incurred_repair_cents: 5000,
    })))
    renderDetail()
    await screen.findByText('维修师发起加价', {}, { timeout: 5000 })
    const noDecision = !screen.queryByText(/继续修理并补差价/) &&
      !screen.queryByText('拒绝加价，终止维修并安排发回') &&
      !screen.queryByText('不继续增项，继续原报价维修')
    const hint = !!screen.queryByText('等待顾客确认加价')
    emit(`STAFF_ADJUST_NO_DECISION=${bit(noDecision && hint)}`)
    expect(noDecision).toBe(true)
    expect(hint).toBe(true)
  })

  it('CUSTOMER adjust_pending：保留加价响应按钮', async () => {
    vi.spyOn(dialog, 'alert').mockImplementation(() => {})
    setToken(customerToken())
    installDetailFetch(buildDetail(baseRepair('adjust_pending', {
      adjust_type: 'mandatory', adjust_note: '主板损坏',
      adjusted_quote_cents: 30000, incurred_repair_cents: 5000,
    })))
    renderDetail()
    await screen.findByText('维修师发起加价', {}, { timeout: 5000 })
    const decision = !!screen.queryByText(/继续修理并补差价/) &&
      !!screen.queryByText('拒绝加价，终止维修并安排发回')
    emit(`CUSTOMER_ADJUST_DECISION=${bit(decision)}`)
    expect(decision).toBe(true)
  })

  it('STAFF closed 待补缴：无「去补缴」，显示等待顾客补缴', async () => {
    vi.spyOn(dialog, 'alert').mockImplementation(() => {})
    setToken(makeToken())
    installDetailFetch(buildDetail(baseRepair('closed'), { pending_shortfall_cents: 8000 }))
    renderDetail()
    await screen.findByText('维修服务补缴', {}, { timeout: 5000 })
    const noPay = !screen.queryByText(/去补缴/) && (document.body.textContent || '').includes('¥80.00')
    const hint = !!screen.queryByText('等待顾客补缴')
    emit(`STAFF_SHORTFALL_NO_PAY=${bit(noPay && hint)}`)
    expect(noPay).toBe(true)
    expect(hint).toBe(true)
  })

  it('CUSTOMER closed 待补缴：保留「去补缴」按钮', async () => {
    vi.spyOn(dialog, 'alert').mockImplementation(() => {})
    setToken(customerToken())
    installDetailFetch(buildDetail(baseRepair('closed'), { pending_shortfall_cents: 8000 }))
    renderDetail()
    await screen.findByText('维修服务补缴', {}, { timeout: 5000 })
    const pay = !!screen.queryByText(/去补缴/) && (document.body.textContent || '').includes('¥80.00')
    emit(`CUSTOMER_SHORTFALL_PAY=${bit(pay)}`)
    expect(pay).toBe(true)
  })

  it('LEGACY STAFF token（role=USER, oid/tid 非空）：按员工门控，无顾客 CTA', async () => {
    vi.spyOn(dialog, 'alert').mockImplementation(() => {})
    const token = legacyStaffToken()
    setToken(token)
    expect(isStaffRole(token)).toBe(true)
    const calls = installDetailFetch(buildDetail(baseRepair('pending_payment', { quote_status: 'pending' })))
    renderDetail()
    await screen.findByText('待支付', {}, { timeout: 5000 })
    const gated = !hasCustomerPaymentCta() && !calls.some((c) => c.method === 'POST') &&
      !!screen.queryByText('已报价，等待顾客确认报价并支付')
    emit(`LEGACY_STAFF_GATE=${bit(gated)}`)
    expect(gated).toBe(true)
  })
})

describe('#3657 可证伪负例：未门控顾客按钮片段被检出', () => {
  function NaiveUngatedPaymentCard({ repair }) {
    if (repair.status !== 'pending_payment') return null
    return (
      <div>
        {repair.quote_status === 'pending' && (
          <>
            <button>接受报价并支付 ¥280.00</button>
            <button>拒绝报价</button>
          </>
        )}
      </div>
    )
  }

  it('NaiveUngatedPaymentCard 在员工场景被同组断言判红，而真实组件通过', async () => {
    vi.spyOn(dialog, 'alert').mockImplementation(() => {})
    render(<NaiveUngatedPaymentCard repair={baseRepair('pending_payment', { quote_status: 'pending' })} />)
    const naiveDetected = hasCustomerPaymentCta()
    expect(naiveDetected).toBe(true)
    cleanup()

    setToken(makeToken())
    installDetailFetch(buildDetail(baseRepair('pending_payment', { quote_status: 'pending' })))
    renderDetail()
    await screen.findByText('待支付', {}, { timeout: 5000 })
    const realDetected = hasCustomerPaymentCta()
    emit(`NEGATIVE_UNGATED_RED=${bit(naiveDetected && !realDetected)}`)
    expect(realDetected).toBe(false)
  })
})
