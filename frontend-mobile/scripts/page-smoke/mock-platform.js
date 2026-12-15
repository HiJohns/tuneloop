import { vi } from 'vitest'
import { fixtures } from './fixtures'

const json = (data, status = 200) => {
  const payload = { code: status === 200 ? 20000 : 40000, data, message: status === 200 ? 'success' : 'mock error' }
  return {
    ok: status < 400,
    status,
    headers: { get: () => 'application/json' },
    json: async () => payload,
    text: async () => JSON.stringify(payload),
    clone() { return this },
  }
}

export function installFetchMock() {
  const fetchMock = vi.fn(async (input) => {
    const url = String(input)
    if (url.includes('/public/instruments/inst-zero') && url.includes('/pricing-v2')) return json(fixtures.zeroPricingV2)
    if (url.includes('/public/instruments/inst-zero')) return json(fixtures.zeroInstrument)
    if (url.includes('/public/instruments/') && url.includes('/pricing-v2')) return json(fixtures.pricingV2)
    if (url.includes('/public/instruments/')) return json(fixtures.instrument)
    if (url.includes('/user/addresses')) return json({ list: fixtures.addresses })
    if (url.includes('/user/guarantors')) return json({ list: fixtures.guarantors })
    if (url.includes('/user/deposit-waiver/eligibility')) return json({ eligible: true, reasons: [], id_photo_other_verified: true })
    if (url.includes('/users/me')) return json(fixtures.user)
    if (url.includes('/user/orders/counts')) return json(fixtures.counts)
    if (url.includes('/site-members/me')) return json(fixtures.siteMember)
    if (url.includes('/user/invitations/pending')) return json({ list: [] })
    if (url.includes('/user/pending-orders')) return json({ list: [] })
    if (url.includes('/repair-services')) return json({ list: [], total: 0 })
    if (url.includes('/pay/calculate')) return json(fixtures.payment)
    if (url.includes('/pay/prepay')) return json({ prepay: {}, amount: fixtures.payment.amount })
    if (url.includes('/pay/query')) return json({ status: 'paid' })
    // #3414：结算计算成功分支（形态同 `backend/handlers/user_settlement.go` 的
    // CalculateSettlement 响应）。缺此分支时 `/user/settlements/` 落到文件末尾的
    // 兜底 `{list: []}`，被 `processApiResponse` 折叠成数组 → `settleResp?.code`
    // 为 undefined → `ReturnSettlement` 的 `settlement` 保持 null，收据只能由
    // `{}` 伪造（「暂无差额 + ¥0.00」），无法区分「结算为 0」与「取数失败」。
    // `fee_items: []` 是保持 #3392 R4（带参仍渲染「暂无差额」）绿态的必要条件。
    if (url.includes('/user/settlements/')) return json({
      actual_rent_days: 3,
      actual_rent_amount: 30000,
      fee_items: [],
    })
    if (url.includes('/orders/') && url.includes('/logs')) return json({ logs: [], total: 0 })
    if (url.includes('/orders/')) return json(fixtures.order)
    return json({ list: [] })
  })
  vi.stubGlobal('fetch', fetchMock)
  return fetchMock
}

export function makeToken() {
  const payload = {
    sub: 'user-1',
    user_id: 'user-1',
    id: 'user-1',
    role: 'STAFF',
    oid: 'org-1',
    tid: 'tenant-1',
    exp: Math.floor(Date.now() / 1000) + 86400,
  }
  return `smoke.${btoa(JSON.stringify(payload))}.signature`
}

// #2962：购物车/加购属顾客域（员工身份不可用）。需要顾客上下文的用例必须显式
// 使用顾客 token（role=USER、无 oid/tid），默认 token（员工）保持不变。
export function customerToken() {
  const payload = {
    sub: 'user-1',
    user_id: 'user-1',
    id: 'user-1',
    role: 'USER',
    exp: Math.floor(Date.now() / 1000) + 86400,
  }
  return `smoke.${btoa(JSON.stringify(payload))}.signature`
}
