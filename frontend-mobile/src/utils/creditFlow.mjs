// #2327 S4: 支付分信用评测的纯逻辑（两端共用，禁止把业务规则写进页面）。
//
// 约定：
//   - 押金档位（#2352 Owner 口径）：
//       full>0  → full（无需评测/0 担保）+ reduced（需信用 + 2 担保人）；**不提供 zero**
//       full==0 → 仅 zero（需信用评测，0 担保人）
//   - payscore 路径下单必须显式传 deposit_credit_path='payscore'

export const DEPOSIT_TIER = {
  FULL: 'full',
  REDUCED: 'reduced',
  ZERO: 'zero',
}

export const CREDIT_STATE = {
  NONE: '',
  PENDING: 'pending',
  APPROVED: 'approved',
  REJECTED: 'rejected',
  EXPIRED: 'expired',
}

const SETTLED = [CREDIT_STATE.APPROVED, CREDIT_STATE.REJECTED, CREDIT_STATE.EXPIRED]

export function isCreditSettled(state) {
  return SETTLED.includes(state || '')
}

// #3072：评测页「支付截止」提示的可见性（唯一判定，页面只消费，禁止第二份状态门槛）。
//
// 背景：credit-status 的 payment_deadline 在建单时写入，支付成功后并不清空，
// 因此只看 payment_deadline 会把「已通过/已驳回/已过期」的订单继续提示成
// 「请…前完成信用评测与支付，超时订单将自动取消」——对已通过的顾客是误导。
export const DEADLINE_HINT_STATES = [CREDIT_STATE.NONE, CREDIT_STATE.PENDING]

export function shouldShowPaymentDeadlineHint({
  creditState,
  requiresAssessment,
  paymentDeadline,
  orderStatus,
} = {}) {
  // 无截止时间就没有倒计时可提示。
  if (!paymentDeadline) return false
  // requires_assessment=false（历史非 payscore 零押金单）是终态可支付，不得再提示评测。
  if (requiresAssessment === false) return false
  // 未知状态串（脏数据）自然落 false：宁可不提示，不得误报倒计时（fail-closed）。
  const state = creditState || CREDIT_STATE.NONE
  if (!DEADLINE_HINT_STATES.includes(state)) return false
  // 只在「支付窗口仍然有效」的订单上提示：老后端/老缓存缺 order_status 时按有效处理。
  if (orderStatus && orderStatus !== 'reserved') return false
  return true
}

// buildTierOptions 返回结算页可展示的档位（金额单位：元，与页面 pricing 同口径）。
// requiresAssessment=false 仅用于全额档；zero（乐器本身零押金）也需要信用评测（#2352）。
export function buildTierOptions(depositYuan, depositReducedYuan) {
  const full = Number(depositYuan) || 0
  const reduced = depositReducedYuan == null ? null : Number(depositReducedYuan)
  if (full <= 0) {
    return [{
      tier: DEPOSIT_TIER.ZERO,
      amount: 0,
      requiresGuarantors: false,
      requiresAssessment: true,
      reason: 'instrument_zero_deposit',
    }]
  }
  const options = [{
    tier: DEPOSIT_TIER.FULL,
    amount: full,
    requiresGuarantors: false,
    // #2352 F2（Owner 裁定 2026-11-15）：所有 payscore 新单（含全额）都要评测通过后才能支付。
    requiresAssessment: true,
  }]
  // #2357: deposit_reduced = 0 视为「未配置」（不是零差额免押）
  if (reduced != null && reduced > 0 && reduced < full) {
    options.push({
      tier: DEPOSIT_TIER.REDUCED,
      amount: reduced,
      requiresGuarantors: true,
      requiresAssessment: true,
    })
  }
  // #2352 D1: full>0 不得出现 zero 档（不能只凭信用免掉全部押金）。
  return options
}

// buildOrderDepositPayload 生成下单押金字段（payscore 路径）。
// reduced 必须至少 2 位担保人；zero/full 不要求担保人。
export function buildOrderDepositPayload({ tier, guarantorIds = [] }) {
  const t = tier || DEPOSIT_TIER.FULL
  if (!Object.values(DEPOSIT_TIER).includes(t)) {
    return { ok: false, error: 'invalid_deposit_tier' }
  }
  if (t === DEPOSIT_TIER.REDUCED) {
    const ids = (guarantorIds || []).filter(Boolean)
    if (ids.length < 2) {
      return { ok: false, error: 'guarantors_required' }
    }
    return {
      ok: true,
      body: {
        deposit_tier: t,
        deposit_credit_path: 'payscore',
        guarantor_ids: ids,
      },
    }
  }
  return {
    ok: true,
    body: {
      deposit_tier: t,
      deposit_credit_path: t === DEPOSIT_TIER.ZERO ? 'payscore' : 'internal',
    },
  }
}

// #3172 D2: 信用评测能力位（唯一判定）。只有显式 false 视为停用；
// 缺 key / 旧后端 / 缓存未刷新一律按启用处理（fail-closed，不因缺字段隐藏入口）。
export function resolveAssessmentEnabled(appConfig) {
  return appConfig?.credit_assessment?.enabled !== false
}

// creditGate 把 credit-status 响应映射为支付页展示/禁用状态（D5）。
// #3172 D3: assessmentEnabled=false 时短路于四态分支之前（停用即放行 + 隐藏入口）。
export function creditGate(payload, { assessmentEnabled } = {}) {
  const state = payload?.credit_state || CREDIT_STATE.NONE
  if (assessmentEnabled === false) {
    return { canPay: true, showEntry: false, state, reason: '', action: 'none' }
  }
  const requires = !!payload?.requires_assessment
  if (!requires) {
    return { canPay: true, showEntry: false, state, reason: '', action: 'none' }
  }
  switch (state) {
    case CREDIT_STATE.APPROVED:
      return { canPay: true, showEntry: false, state, reason: '', action: 'none' }
    case CREDIT_STATE.PENDING:
      return {
        canPay: false, showEntry: true, state,
        reason: '信用评测进行中，完成后即可支付',
        action: 'assessment',
      }
    case CREDIT_STATE.REJECTED:
      return {
        canPay: false, showEntry: true, state,
        // #2352 F2（Owner 裁定）：全额档同样要求评测通过，不再提供「改用全额」出口。
        reason: '信用评测未通过，本订单无法继续支付，请联系客服协助处理',
        action: 'blocked',
      }
    case CREDIT_STATE.EXPIRED:
      return {
        canPay: false, showEntry: true, state,
        reason: '信用评测已过期，请重新评测',
        action: 'assessment',
      }
    default:
      return {
        canPay: false, showEntry: true, state,
        reason: '该押金档位需要先完成微信信用评测',
        action: 'assessment',
      }
  }
}

// resolveCreditLaunch 决定评测页如何拉起微信（D0/D6/D9）。
//   mock             → 模拟态，不拉起微信（仅 dev/test）
//   missing-package  → 无 package，禁止拉起（不得伪造成功）
//   weapp            → 小程序 wx.openBusinessView
//   h5               → 微信内 H5 jweixin.openBusinessView（需 APIv2 密钥灰度）
//   unsupported      → 微信外浏览器，展示「请在微信小程序完成评估」
export function resolveCreditLaunch({ mock, creditPackage, isMiniProgram, isWechatBrowser }) {
  if (mock) return { mode: 'mock', canLaunch: false }
  if (!creditPackage) return { mode: 'missing-package', canLaunch: false }
  if (isMiniProgram) return { mode: 'weapp', canLaunch: true }
  if (isWechatBrowser) return { mode: 'h5', canLaunch: true }
  return { mode: 'unsupported', canLaunch: false }
}

// buildAssessmentRoute 生成评测页地址（一律 query order_id，#1674）。
export function buildAssessmentRoute({ orderId, tier, riskAmountCents, returnPath }) {
  const params = new URLSearchParams()
  params.set('order_id', orderId || '')
  if (tier) params.set('tier', tier)
  if (riskAmountCents != null) params.set('risk_amount_cents', String(riskAmountCents))
  if (returnPath) params.set('return_path', returnPath)
  return `/credit-assessment?${params.toString()}`
}

// #3833 D5: return_path 安全校验。只接受站内单斜杠相对路径，
// 拒绝 //host、外部 URL、协议注入与控制字符；非法一律返回空串（调用方走缺省落点）。
export function safeReturnPath(raw) {
  if (!raw || typeof raw !== 'string') return ''
  const decoded = decodeReturnPath(raw)
  if (!decoded || typeof decoded !== 'string') return ''
  if (!decoded.startsWith('/') || decoded.startsWith('//')) return ''
  if (/[\r\n\t]/.test(decoded)) return ''
  if (/^\/[A-Za-z][A-Za-z0-9+.-]*:/.test(decoded)) return ''
  return decoded
}

// #3833 D5: 租金支付页路由（可携带 return_path 回跳批量汇总页）。
export function buildPaymentRoute({ orderId, returnPath } = {}) {
  const params = new URLSearchParams()
  params.set('type', 'rent')
  params.set('id', orderId || '')
  const safeReturn = safeReturnPath(returnPath)
  if (safeReturn) params.set('return_path', safeReturn)
  return `/payment?${params.toString()}`
}

// #3833 D2: 批量汇总页地址（order_ids 逗号分隔，保持原始顺序）。
export function buildBatchPaymentPath(orderIds) {
  const ids = (Array.isArray(orderIds) ? orderIds : [])
    .map(id => String(id || '').trim())
    .filter(Boolean)
  return `/batch-payment?order_ids=${ids.map(encodeURIComponent).join(',')}`
}

// #3172 D1: 下单成功后的唯一路由判定（4 个调用点共用，禁止页面内联判断）。
// 只有严格 requiresAssessment === false 才跳到支付页；true/缺失/null/非布尔一律
// 落评测页（fail-closed，旧后端与灰度不得被误放行）。
export function resolvePostOrderRoute({ orderId, requiresAssessment, returnPath } = {}) {
  if (requiresAssessment === false) {
    return { kind: 'payment', path: buildPaymentRoute({ orderId, returnPath }) }
  }
  return { kind: 'assessment', path: buildAssessmentRoute({ orderId: orderId || '', returnPath }) }
}

// #3833 D2: 批量下单后的唯一路由判定。
// 有效订单 >1 → 批量支付汇总页（绝不只跳首单）；==1 → 复用既有单订单判定；
// 0 个有效 id → 回退既有判定（缺失 id 走 fail-closed 评测页）。
export function resolveOrdersPostOrderRoute({ orders } = {}) {
  const list = Array.isArray(orders) ? orders : []
  const valid = list.filter(o => o && String(o.order_id || '').trim())
  if (valid.length > 1) {
    const orderIds = valid.map(o => String(o.order_id).trim())
    return { kind: 'batch', path: buildBatchPaymentPath(orderIds), orderIds }
  }
  const first = valid[0] || (list[0] && typeof list[0] === 'object' ? list[0] : {})
  return resolvePostOrderRoute({
    orderId: first.order_id,
    requiresAssessment: first.requires_assessment,
  })
}

// pollDelay 轮询退避：1.5s 起，最长 8s（避免打爆 status 接口）。
/**
 * #2411：评测页 return_path 解码。
 * weapp 侧支付页用 encodeURIComponent 传 H5 路径，而 Taro router.params 不保证解码；
 * 未解码时 toWeappRoute 匹配失败 → 误报「该功能请在微信小程序中完成」。
 * 纯函数：无 %xx → 原样返回；解码失败（畸形编码）→ 原样返回，绝不抛错。
 */
export function decodeReturnPath(raw) {
  if (!raw || typeof raw !== 'string') return ''
  if (!/%[0-9A-Fa-f]{2}/.test(raw)) return raw
  try {
    return decodeURIComponent(raw)
  } catch {
    return raw
  }
}

export function pollDelay(attempt) {
  const base = 1500 * Math.pow(2, Math.max(0, attempt || 0))
  return Math.min(base, 8000)
}
