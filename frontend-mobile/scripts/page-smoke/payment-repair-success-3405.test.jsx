// #3405 R1：维修服务单支付成功落点（H5 与 weapp 等价）。
//
// 断言的用户面契约（Accepted Plan #3405 §D1/§D4 + Verification Matrix R1）：
//   1. `/payment?type=repair_service&id=<uuid>` + `amount=0` 点击主按钮后，
//      **真实路由**必须落在 `/repair-service-detail?order_id=<uuid>`——不是源码字符串，
//      而是 `useLocation()` 观察到的 `pathname` 与 `search`；
//   2. 不得落通用 `/success`（该页是租赁口径文案 + 仅「返回首页」）；
//   3. 其它支付类型（`damage`）保持落 `/success`（守护 D4，防止误伤）；
//   4. 可假性：内联 `LegacyLanding` 复刻修前 `:399` 的 `/success` 目标，点击后
//      **必然**落 `/success` → 证明「落点 !== /success」不是恒真断言。
//
// 证据 token 走 process.stdout（page-smoke 的 setup.js 已 mock console.log）。
import { describe, it, expect, afterEach } from 'vitest'
import { render, cleanup, waitFor, screen, fireEvent } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation, useNavigate } from 'react-router-dom'
import { customerToken } from './mock-platform'
import { DialogHost, __resetDialogQueueForTest } from '../../src/components/AppDialog'
import Payment from '../../src/pages/Payment'

const emit = (token) => process.stdout.write(`${token}\n`)

// 维修单 uuid 与对照单 id（键必须是 `id`，与支付页 `pId` 解析一致）。
const REPAIR_ID = '9a2f1c34-0b7e-4c5d-8e6f-1234567890ab'
const DAMAGE_ID = 'order-damage-1'

// #2964：支付页属顾客域（默认 token 是员工），本文件显式声明顾客身份。
const useCustomerToken = () => {
  window.localStorage.setItem('token', customerToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const jsonResp = (payload) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => payload,
  text: async () => JSON.stringify(payload),
  clone() { return this },
})

// 后端语义桩：`/pay/calculate` 对 repair_service 与 damage 均返回 0 元应付，
// 其余请求走 setup.js 的共享桩。
const withCalculateStub = (type) => {
  const original = globalThis.fetch
  globalThis.fetch = async (input, init) => {
    if (!String(input).includes('/pay/calculate')) return original(input, init)
    return jsonResp({
      code: 20000,
      data: {
        type,
        title: '支付确认',
        amount: 0,
        details: {},
        wallet: { promo_points: 0, max_gift_amount: 0 },
      },
    })
  }
  return () => { globalThis.fetch = original }
}

// 点击主按钮 → 用 `useLocation()` 观察真实落点（pathname + search）。
const renderPayAndLand = async ({ entry, id, buttonName }) => {
  const landing = { path: '', search: '' }
  function LandingProbe() {
    const loc = useLocation()
    landing.path = loc.pathname
    landing.search = loc.search
    return <div data-testid="landing-probe">{`${loc.pathname}${loc.search}`}</div>
  }
  render(
    <MemoryRouter initialEntries={[entry]}>
      <DialogHost />
      <Routes>
        <Route path="/payment" element={<Payment />} />
        <Route path="*" element={<LandingProbe />} />
      </Routes>
    </MemoryRouter>
  )
  const button = await screen.findByRole('button', { name: buttonName })
  fireEvent.click(button)
  await waitFor(() => { expect(landing.path).not.toBe('') }, { timeout: 5000 })
  const landedOrderId = new URLSearchParams(landing.search).get('order_id')
  return { ...landing, id, landedOrderId }
}

afterEach(() => {
  cleanup()
  __resetDialogQueueForTest()
})

describe('R1 repair_service 支付成功落点', () => {
  it('R1 点击确认支付后落回维修单详情，其它类型仍落 /success，修前形态负例可判假', async () => {
    useCustomerToken()
    // jsdom 无 window.alert；DialogHost 不可用时 dialog 会回退原生弹窗（与本断言无关）。
    const originalAlert = window.alert
    window.alert = () => {}

    let repair = { path: '', search: '', landedOrderId: null }
    let other = { path: '', search: '', landedOrderId: null }
    let legacy = { path: '', search: '' }
    try {
      const restoreRepair = withCalculateStub('repair_service')
      try {
        repair = await renderPayAndLand({
          entry: `/payment?type=repair_service&id=${REPAIR_ID}`,
          id: REPAIR_ID,
          buttonName: /确认支付 ¥0/,
        })
      } finally {
        restoreRepair()
        cleanup()
      }

      const restoreOther = withCalculateStub('damage')
      try {
        other = await renderPayAndLand({
          entry: `/payment?type=damage&id=${DAMAGE_ID}`,
          id: DAMAGE_ID,
          buttonName: /无需支付 ¥0/,
        })
      } finally {
        restoreOther()
        cleanup()
      }

      // 修前形态负例：复刻 #3405 修前 `:399` 的落点（`/success?order_id=…`）。
      function LegacyLanding({ orderId }) {
        const navigate = useNavigate()
        return (
          <button onClick={() => navigate(`/success?order_id=${orderId}`, { replace: true })}>
            修前落点
          </button>
        )
      }
      function LegacyProbe() {
        const loc = useLocation()
        legacy.path = loc.pathname
        legacy.search = loc.search
        return <div data-testid="legacy-probe">{loc.pathname}</div>
      }
      render(
        <MemoryRouter initialEntries={['/legacy']}>
          <Routes>
            <Route path="/legacy" element={<LegacyLanding orderId={REPAIR_ID} />} />
            <Route path="*" element={<LegacyProbe />} />
          </Routes>
        </MemoryRouter>
      )
      fireEvent.click(await screen.findByRole('button', { name: '修前落点' }))
      await waitFor(() => { expect(legacy.path).not.toBe('') }, { timeout: 5000 })
    } finally {
      window.alert = originalAlert
      cleanup()
    }

    const repairOk = repair.path === '/repair-service-detail'
    const notSuccess = repair.path !== '/success'
    const orderIdOk = repair.landedOrderId === REPAIR_ID
    const otherSuccess = other.path === '/success'
    const redProof = legacy.path === '/success'

    expect(repair.path, `维修服务支付成功落点应为 /repair-service-detail，实际 ${repair.path}`).toBe('/repair-service-detail')
    expect(notSuccess, '维修服务支付成功不得落通用 /success').toBe(true)
    expect(repair.landedOrderId, `落点 order_id 应为入口 id ${REPAIR_ID}`).toBe(REPAIR_ID)
    expect(other.path, `damage 支付成功仍应落 /success，实际 ${other.path}`).toBe('/success')
    expect(legacy.path, '修前形态负例必须落 /success（判据可假）').toBe('/success')

    emit(`P3405_LANDING_REPAIR_OK=${repairOk ? 1 : 0}`)
    emit(`P3405_LANDING_NOT_SUCCESS=${notSuccess ? 1 : 0}`)
    emit(`P3405_LANDING_ORDER_ID_OK=${orderIdOk ? 1 : 0}`)
    emit(`P3405_OTHER_TYPE_SUCCESS=${otherSuccess ? 1 : 0}`)
    emit(`P3405_LANDING_RED_PROOF=${redProof ? 1 : 0}`)
  })
})
