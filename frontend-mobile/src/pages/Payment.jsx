import { useState, useEffect } from 'react'
import { formatCents } from '../utils/money'
import { computeDisplayedCashCents } from '../utils/paymentAmount.mjs'
import { isGiftPointsAllowedType, shouldShowGiftEntry } from '../utils/giftPoints.mjs'
// #3400: 会员费 URL amount 是「分」契约，必须经单一换算模块解析（非法 → 0 → 终止态）。
import { membershipAmountCentsFromParam } from '../utils/membershipFee.mjs'
import { t } from '../i18n'
import { useSearchParams, useNavigate } from 'react-router-dom'
import { apiFetch , resolveErrorMessage } from '../services/api'
import { env, dialog } from '../platform'
import H5PageHeader from '../components/H5PageHeader'
import { getAppConfig } from '../platform/init'
import { creditGate, buildAssessmentRoute, buildPaymentRoute, safeReturnPath, resolveAssessmentEnabled } from '../utils/creditFlow.mjs'
import { guarantorsApi } from '../services/api'
import { isStaffRole } from '../utils/role'
import { postMembershipLanding } from '../utils/identityGate'
import MembershipBenefitsCard from '../components/MembershipBenefitsCard'
import {
  SETTLEMENT_TEXT,
  SETTLEMENT_COLORS,
  formatMoney,
  formatPoints,
  formatPointFace,
  netCashDirectionLabel,
  readSplitAccounts,
  readPayableDamageCents,
  cashShortfallDetailRows,
} from '../utils/settlementPresentation.mjs'
import QRCode from 'qrcode'

const baseUrl = env.apiBaseUrl

// #3835: explicit input style shared by gift-point and coupon inputs so H5
// never depends on generated Tailwind sizing classes.
const PAY_INPUT_STYLE = {
  height: 38,
  padding: '8px 12px',
  fontSize: 14,
  lineHeight: '20px',
  boxSizing: 'border-box',
  border: '1px solid #e4e4e7',
  borderRadius: 8,
  flex: 1,
  minWidth: 0,
}

function clampPoints(raw, max) {
  const v = parseInt(raw, 10)
  if (Number.isNaN(v)) return 0
  return Math.min(Math.max(0, v), Math.floor(max))
}

export default function Payment() {
  const [searchParams] = useSearchParams()
  const navigate = useNavigate()
  const pType = searchParams.get('type') || ''
  const pId = searchParams.get('id') || ''
  const giftAllowed = isGiftPointsAllowedType(pType)
  // #3833 D5: 仅租金支付接受安全 return_path（批量汇总页回跳）。
  const paymentReturnPath = pType === 'rent'
    ? safeReturnPath(searchParams.get('return_path') || '')
    : ''

  const [data, setData] = useState(null)
  const [loading, setLoading] = useState(true)
  const [giftUsed, setGiftUsed] = useState(0)
  // #2291: 优惠码由服务端 /coupons/validate 校验并计算，前端不硬编码码值/幅度
  const [couponCode, setCouponCode] = useState('')
  const [appliedCoupon, setAppliedCoupon] = useState(null)
  const [couponAmount, setCouponAmount] = useState(0)
  // #2185: H5（非微信手机浏览器）Native 扫码支付——prepay 返回 code_url 后展示二维码并轮询查单
  const [qrPay, setQrPay] = useState(null)
  // #2327 S4/D5: 支付分信用态（reduced/zero 未 approved 时禁用支付）
  const [credit, setCredit] = useState(null)
  const [creditBlocked, setCreditBlocked] = useState(false)
  // #2357（Owner 2026-11-15 改判）：档位在「确认订单页」选定并随下单提交，
  // 支付页只按订单已定档位展示金额，不再二次选择（原位置在页面最底部，不易发现）。

  // #2964：支付页属顾客域。员工身份（isStaffRole，JWT oid/tid/role）只渲染阻断视图；
  // 两个数据 effect 首行短路，员工态不发 /pay/calculate 与 /orders/:id/credit-status。
  const isStaff = isStaffRole()

  // #3394：缺参直达（手输地址 / 外链 / 截断分享）不得永久停留在「加载中...」。
  // `type` 必填；除 `membership`（`Register.jsx` 只带 `amount`）外 `id` 必填——
  // 后端 `/pay/calculate` 对订单类 type 做 uuid 前置校验（空 id 只会得到 40002）。
  const missingParams = !pType || (pType !== 'membership' && !pId)

  useEffect(() => {
    if (isStaff) return
    if (missingParams) return
    const fetchData = async () => {
      // #3400-BEGIN membership
      // 会员费没有订单可算价：后端 `/pay/calculate` 不支持 `membership`（type switch
      // 落 default → 40002），因此金额只在客户端从跳转方传入的 `amount`（分）装载，
      // 与 weapp 同构（`pages-weapp/payment/Payment.jsx`）。缺失/非法 → data 保持 null
      // → 渲染既有终止态「支付数据不存在」；**不发明价格**。
      if (pType === 'membership') {
        const cents = membershipAmountCentsFromParam(searchParams.get('amount'))
        if (cents > 0) {
          setData({
            type: 'membership',
            title: t('会员入会费'),
            amount: cents,
            details: { items: [{ label: t('VIP 会员注册'), amount: cents }] },
            wallet: null,
          })
        }
        setLoading(false)
        return
      }
      // #3400-END membership
      if (pType === 'appeal') {
        // Appeal resolution receipt: load settled refund (#1576).
        try {
          const resp = await apiFetch(`${baseUrl}/user/settlements/${pId}/calculate`)
          const result = await resp.json()
          if (result.code === 20000) {
            setData({ type: 'appeal', title: '申诉结果确认', amount: result.data?.cash_refundable || 0, details: result.data, wallet: null })
          }
        } catch {}
        setLoading(false)
        return
      }
      try {
        const resp = await apiFetch(`${baseUrl}/pay/calculate`, {
          method: 'POST',
          body: JSON.stringify({ type: pType, id: pId }),
        })
        const result = await resp.json()
        if (result.code === 20000) setData(result.data)
        // 40320 = 支付分档位未通过信用评测（S3b 闸门）；渲染评测入口而非“数据不存在”
        else if (result.code === 40320) setCreditBlocked(true)
      } catch {}
      setLoading(false)
    }
    fetchData()
  }, [pType, pId])

  // #2327 S4: 租金支付页拉取信用状态（无该接口时静默降级，不影响其他支付类型）。
  useEffect(() => {
    if (isStaff) return
    if (pType !== 'rent' || !pId) return
    let cancelled = false
    ;(async () => {
      try {
        const resp = await apiFetch(`${baseUrl}/orders/${pId}/credit-status`)
        const result = await resp.json()
        if (!cancelled && result.code === 20000) setCredit(result.data)
      } catch {}
    })()
    return () => { cancelled = true }
  }, [pType, pId])

  // #3172 D2: 信用评测能力位（缺 key / 旧后端 → 按启用处理）。
  const assessmentEnabled = resolveAssessmentEnabled(getAppConfig())

  if (isStaff) {
    return (
      <div
        data-testid="payment-staff-blocked"
        style={{ minHeight: '100vh', backgroundColor: '#FDFBF7', display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center', padding: 24, gap: 12 }}
      >
        <div style={{ fontSize: 64, opacity: 0.2, lineHeight: '72px' }}>💳</div>
        <div style={{ fontSize: 16, fontWeight: 900, color: '#3f3f46', textAlign: 'center' }}>员工账户不支持支付</div>
        <div style={{ fontSize: 13, color: '#a1a1aa', textAlign: 'center' }}>请切换到顾客身份后使用</div>
        <div
          data-testid="payment-staff-go-home"
          onClick={() => navigate('/')}
          style={{ marginTop: 8, color: '#2563eb', fontWeight: 700, fontSize: 14, borderBottom: '1px solid #2563eb', paddingBottom: 2 }}
        >去首页</div>
      </div>
    )
  }
  if (missingParams) {
    // #3394：缺参终止态（文案复用 weapp 支付页既有串，两端同语义）。
    return <div data-testid="payment-missing-params" className="h-screen flex items-center justify-center">
      <span className="text-zinc-400">{t("支付参数缺失，请从订单详情重新进入")}</span>
    </div>
  }
  if (loading) {
    return <div className="h-screen flex items-center justify-center">
      <span className="text-zinc-400">{t("加载中...")}</span>
    </div>
  }
  if (!data) {
    if (pType === 'rent' && creditBlocked && assessmentEnabled) {
      return (
        <div className="min-h-screen" style={{ backgroundColor: '#FDFBF7' }}>
          <H5PageHeader
            title={pType === 'appeal' ? t('申诉结果确认') : pType === 'payment_shortfall' ? t('补缴确认') : ['refund', 'deposit-refund'].includes(pType) ? t('退款确认') : t('支付确认')}
            onBack={() => navigate(-1)}
          />
          <div className="bg-white mx-4 mt-4 rounded-2xl p-4 shadow-sm">
            <div className="text-sm font-bold text-black mb-2">{t("需要微信信用评测")}</div>
            <div className="text-xs text-zinc-500 leading-relaxed">
              {t("当前押金档位需要先完成微信信用评测，通过后即可继续支付。")}
            </div>
            <button
              style={{ width: '100%', margin: '16px 0 0', padding: 0, height: 48, lineHeight: '48px', backgroundColor: '#B98E5F', color: '#fff', fontWeight: 700, fontSize: 16, borderRadius: 12, border: 'none' }}
              onClick={() => navigate(buildAssessmentRoute({ orderId: pId, returnPath: buildPaymentRoute({ orderId: pId, returnPath: paymentReturnPath }) }))}
            >
              {t("去微信完成评测")}
            </button>
          </div>
        </div>
      )
    }
    return <div className="h-screen flex items-center justify-center">
      <span className="text-zinc-400">{t("支付数据不存在")}</span>
    </div>
  }

  const wallet = data.wallet || {}
  const maxGift = Math.min(wallet.promo_points || 0, wallet.max_gift_amount || 0)

  const isRefund = ['refund', 'deposit-refund'].includes(pType)

  const gate = pType === 'rent'
    ? creditGate(credit, { assessmentEnabled })
    : { canPay: true, showEntry: false, reason: '', action: 'none' }
  const payBlocked = pType === 'rent' && (!gate.canPay || (creditBlocked && assessmentEnabled))

  // #2357: 应付金额直接取服务端计算结果（档位已在下单时确定）。
  const amountCents = Number(data.amount)
  const displayAmount = appliedCoupon ? couponAmount : amountCents
  const cashAmount = computeDisplayedCashCents({
    amountCents,
    couponFinalCents: couponAmount,
    giftUsedCents: giftUsed * 100,
    hasCoupon: !!appliedCoupon,
    isRefund,
  })

  // #3748: 结算页只读服务端分账户字段；现金方向唯一由 net_cash_direction 决定。
  const details = data.details || {}
  const damageDirection = netCashDirectionLabel(details.net_cash_direction || 'none') || netCashDirectionLabel('none')
  const damagePayCents = Number(details.pay_amount ?? data.amount ?? 0)
  const showDamagePay = damageDirection.key === 'shortfall' && damagePayCents > 0
  const shortfallAmountCents = Number(details.shortfall_amount ?? data.amount ?? 0)
  const refundCashCents = isRefund
    ? Number((pType === 'deposit-refund' ? details.deposit : details.cash_refundable) ?? data.amount ?? 0)
    : 0
  const primaryPayCents = pType === 'damage' ? damagePayCents : pType === 'payment_shortfall' ? shortfallAmountCents : cashAmount
  const showBottomAction = pType === 'appeal' ? true : isRefund ? refundCashCents > 0 : pType === 'damage' ? showDamagePay : true

  return (
    <div className="min-h-screen" style={{ paddingBottom: 100, backgroundColor: '#FDFBF7' }}>
      <H5PageHeader
        title={pType === 'appeal' ? '申诉结果确认' : pType === 'payment_shortfall' ? '补缴确认' : isRefund ? '退款确认' : '支付确认'}
        onBack={() => navigate(-1)}
      />

      <div className="bg-white mx-4 mt-4 rounded-2xl p-4 shadow-sm">
        <div className="text-sm font-bold text-black mb-3">{data.title}</div>

        {data.details && (
          <>
            {renderDetailsBlock(data.details, data.type, data)}
            {data.type === 'rent' && data.details.pricing_breakdown && (
              <div className="border-t border-zinc-100 mt-2 pt-2">
                <Row label={t("合计")} value={`¥${formatCents(Number(data.amount))}`} bold />
              </div>
            )}
          </>
        )}

        {isRefund && (
          <div className="mt-2">
            {renderRefundBlock(data.details, pType)}
            {refundCashCents > 0 && (
              <div className="text-xs text-zinc-400 mt-2">{t("退款完成后将按实付现金发放返点赠点，可在会员中心查看。")}</div>
            )}
          </div>
        )}
      </div>

      {pType === 'membership' && <MembershipBenefitsCard />}

      {!isRefund && shouldShowGiftEntry({ type: pType, appliedCoupon, amountCents: data.amount, maxGiftCents: maxGift }) && (
        <div className="bg-white mx-4 mt-4 rounded-2xl p-4 shadow-sm">
          <div className="text-sm font-black text-black mb-3">{t("使用乐币")}</div>

          {maxGift > 0 && (
          <div className="mb-1">
            <Row label={t("本次可用")} value={`${Math.floor(Math.min(maxGift, data.amount) / 100)} 乐币`} />
            <div className="flex items-center mt-1">
              <span className="text-xs text-zinc-500">{t("使用")}</span>
              <div className="flex-1 flex items-center gap-2">
                <input type="number" min={0} max={Math.floor(Math.min(maxGift, data.amount) / 100)} step={1}
                  value={giftUsed}
                  onChange={e => setGiftUsed(clampPoints(e.target.value, Math.floor(Math.min(maxGift, data.amount) / 100)))}
                  data-testid="payment-gift-input"
                  style={{ ...PAY_INPUT_STYLE, textAlign: 'right' }}
                  className="border border-zinc-200 rounded-lg"
                />
              </div>
              <span className="text-xs text-zinc-500 ml-1">{t("乐币")}</span>
            </div>
            <div className="text-zinc-400 text-right mb-2">
              {t("乐币使用不得超过租金的")} {Math.round((wallet.max_gift_ratio || 0.3) * 100)}{t("%，不足1元的部分不能使用乐币。")}
            </div>
          </div>
          )}

          <div className="border-t border-zinc-200 pt-2">
            <Row label={t("现金差额")} value={`¥${formatCents(Number(cashAmount))}`} bold />
          </div>
        </div>
      )}

      {!isRefund && pType !== 'appeal' && (
        <div className="bg-white mx-4 mt-4 rounded-2xl p-4 shadow-sm">
          <div className="text-sm font-black text-black mb-3">{t("优惠码")}</div>
          <div style={{ display: 'flex', gap: 8 }}>
            <input
              type="text"
              value={couponCode}
              onChange={e => setCouponCode(e.target.value)}
              placeholder={t("输入优惠码（选填）")}
              data-testid="payment-coupon-input"
              style={PAY_INPUT_STYLE}
              className="border border-zinc-200 rounded-lg"
            />
            <button
              style={{ backgroundColor: appliedCoupon ? '#f4f4f5' : '#915F38', color: appliedCoupon ? '#71717a' : '#fff', borderRadius: 10, padding: '0 16px', border: 'none', fontWeight: 600, fontSize: 13 }}
              onClick={applyCoupon}
            >
              {appliedCoupon ? '已应用' : '应用'}
            </button>
          </div>
          {appliedCoupon && (
            <div className="text-xs text-green-600 mt-2">{appliedCoupon.hint}</div>
          )}
          {appliedCoupon && (
            <Row label={t("优惠后金额")} value={`¥${formatCents(Number(couponAmount))}`} bold />
          )}
        </div>
      )}

      {isRefund && refundCashCents > 0 && (
        <div className="bg-white mx-4 mt-4 rounded-2xl p-4 shadow-sm">
          <div className="text-sm font-bold text-black mb-2">{t("退款说明")}</div>
          <div className="text-xs text-zinc-500">
            {t("金额将在提交后原路退回至您的微信支付账户，预计 1-7 个工作日到账。")}
          </div>
        </div>
      )}

      {pType === 'rent' && assessmentEnabled && (gate.showEntry || creditBlocked) && (
        <div className="bg-white mx-4 mt-4 rounded-2xl p-4 shadow-sm">
          <div className="text-sm font-bold text-black mb-1">{t("微信信用评测")}</div>
          <div className="text-xs text-zinc-500 leading-relaxed">
            {gate.reason || t("当前押金档位需要先完成微信信用评测。")}
          </div>
          <button
            style={{ width: '100%', margin: '12px 0 0', padding: 0, height: 48, lineHeight: '48px', backgroundColor: '#B98E5F', color: '#fff', fontWeight: 700, fontSize: 16, borderRadius: 12, border: 'none' }}
            onClick={() => navigate(buildAssessmentRoute({
              orderId: pId,
              tier: credit?.deposit_tier || '',
              riskAmountCents: credit?.risk_amount_cents || 0,
              returnPath: buildPaymentRoute({ orderId: pId, returnPath: paymentReturnPath }),
            }))}
          >
            {t("去微信完成评测")}
          </button>
        </div>
      )}

      {showBottomAction && (
      <div className="fixed bottom-0 left-0 right-0 bg-white border-t border-zinc-100 p-4 safe-area-pb">
        {isRefund ? (
          <button
            style={{ width: '100%', paddingTop: 14, paddingBottom: 14, backgroundColor: '#B98E5F', color: '#fff', fontWeight: 700, fontSize: 16, borderRadius: 16, border: 'none', outline: 'none' }}
            onClick={handleRefund}
          >
            {t("确认退款 ¥")}{formatCents(Number(refundCashCents))}
          </button>
        ) : pType === 'appeal' ? (
          <button
            style={{ width: '100%', paddingTop: 14, paddingBottom: 14, backgroundColor: '#16a34a', color: '#fff', fontWeight: 700, fontSize: 16, borderRadius: 16, border: 'none', outline: 'none' }}
            onClick={() => navigate(`/order/${pId}`)}
          >
            {t("确认，查看订单详情")}
          </button>
        ) : (
          <button
            style={{ width: '100%', paddingTop: 14, paddingBottom: 14, color: '#fff', fontWeight: 900, fontSize: 16, borderRadius: 16, border: 'none', outline: 'none', backgroundColor: payBlocked ? '#d4d4d8' : primaryPayCents > 0 ? '#B98E5F' : '#16a34a' }}
            disabled={payBlocked}
            onClick={() => { if (payBlocked) return; doPay(primaryPayCents) }}
          >
            {payBlocked
              ? t('请先完成微信信用评测')
              : (pType === 'damage' || pType === 'payment_shortfall')
                ? `微信支付 ${formatMoney(primaryPayCents)}`
                : cashAmount > 0
                  ? `微信支付 ¥${formatCents(Number(cashAmount))}`
                  : '确认支付 ¥0（使用点数）'}
          </button>
        )}
      </div>
      )}
      {qrPay && (
        <PayQrOverlay
          pay={qrPay}
          onClose={() => setQrPay(null)}
          onPaid={() => { setQrPay(null); dialog.alert(t("支付成功")); afterPaySuccess(pId) }}
        />
      )}
    </div>
  )

  async function applyCoupon() {
    const code = (couponCode || '').trim().toUpperCase()
    if (!code) { dialog.alert(t("请输入优惠码")); return }
    try {
      const resp = await apiFetch(`${baseUrl}/coupons/validate`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ code, amount_cents: data?.amount || 0 }),
      })
      const result = await resp.json()
      if (result.code === 20000) {
        const d = result.data || {}
        const final = Number(d.final_amount_cents || 0)
        const hint = d.type === 'waive' ? '已应用，全额免除' : `已应用，优惠后金额 ¥${formatCents(final)}`
        setAppliedCoupon({ code: d.code || code, hint })
        setCouponAmount(final)
        setGiftUsed(0)
      } else {
        setAppliedCoupon(null)
        setCouponAmount(0)
        dialog.alert(resolveErrorMessage(result, '优惠码无效'))
      }
    } catch {
      setAppliedCoupon(null)
      setCouponAmount(0)
      dialog.alert(t("优惠码校验失败，请重试"))
    }
  }

  // #1753: 支付成功后跳转。membership → 首页；repair_service → 维修单详情；其他 → 成功页。
  function afterPaySuccess(orderIdForSuccess) {
    if (pType === 'membership') {
      // #3005 D4: 注册支付保费后不再强制进核身页——提示可稍后认证，回首页继续办事。
      dialog.toast('会员费已支付，可稍后完成实名认证')
      navigate(postMembershipLanding(false), { replace: true })
    } else if (pType === 'repair_service') {
      // #3405：维修服务单支付成功回维修单详情（与 weapp #2115 等价），
      // 不落通用 /success（该页为租赁口径文案 + 仅「返回首页」）。
      navigate(`/repair-service-detail?order_id=${orderIdForSuccess}`, { replace: true })
    } else if (pType === 'rent' && paymentReturnPath) {
      // #3833 D5: 租金支付带合法 return_path → 回到批量支付汇总页继续支付其余订单。
      navigate(paymentReturnPath, { replace: true })
    } else {
      navigate(`/success?order_id=${orderIdForSuccess}`, { replace: true })
    }
  }

  async function doPay(payAmount) {
    if (payAmount <= 0) {
      if (appliedCoupon || giftUsed > 0) {
        // #3521: 服务端 waive 或纯乐币抵扣（0 元现金）都必须调 prepay 走后端记账
        // （服务端同步 paid/扣减自助乐币），不得前端直接假成功。
        try {
          const resp = await apiFetch(`${baseUrl}/pay/prepay`, {
            method: 'POST',
            headers: { 'x-client-platform': 'h5' },
            body: JSON.stringify({
              order_id: pId,
              order_type: pType,
              // #1758: data.amount / payAmount are cents; prepay expects yuan (FromYuan).
              amount: (appliedCoupon ? amountCents : payAmount) / 100,
              gift_used: appliedCoupon || !giftAllowed ? 0 : giftUsed,
              ...(appliedCoupon ? { coupon_code: appliedCoupon.code } : {}),
            }),
          })
          const result = await resp.json()
          if (result.code === 20000) { dialog.alert(t("支付成功")); afterPaySuccess(pId) }
          else {
            if (appliedCoupon) { setAppliedCoupon(null); setCouponAmount(0) }
            dialog.alert(t("支付失败: {msg}", { msg: resolveErrorMessage(result) }))
          }
        } catch (err) { dialog.alert(t("支付失败: {msg}", { msg: err.message })) }
        return
      }
      dialog.alert(t("支付成功"))
      afterPaySuccess(pId)
      return
    }

    try {
      const resp = await apiFetch(`${baseUrl}/pay/prepay`, {
        method: 'POST',
        headers: { 'x-client-platform': 'h5' },
        body: JSON.stringify({
          order_id: pId,
          order_type: pType,
          // #1758: payAmount/giftUsed are cents; prepay expects yuan
          // (server FromYuan) — sending cents as yuan overcharged 100×
          // (7d5cadd7: ¥0.04 charged as ¥3.01).
          amount: (appliedCoupon ? amountCents : payAmount) / 100,
          gift_used: appliedCoupon || !giftAllowed ? 0 : giftUsed,
          ...(appliedCoupon ? { coupon_code: appliedCoupon.code } : {}),
        }),
      })
      const result = await resp.json()
      if (result.code === 20000) {
        // #2185: H5 Native 扫码——prepay 返回 code_url 则展示二维码 + 轮询查单；
        // #3401: 服务端按客户端能力选 provider，浏览器不应拿到 JSAPI 参数；
        // 若仍收到 prepay_id，显式失败（浏览器没有 requestPayment，禁止假成功）。
        const pd = result.data?.data
        if (pd?.code_url) {
          setQrPay({
            code_url: pd.code_url,
            out_trade_no: pd.out_trade_no,
            amount: (appliedCoupon ? data.amount : payAmount),
          })
        } else if (pd?.prepay_id) {
          dialog.alert(t('当前浏览器无法完成微信支付，请重新发起支付'))
        } else {
          dialog.alert(t("支付失败: {msg}", { msg: resolveErrorMessage(result) || '无法获取支付参数，请稍后重试' }))
        }
      } else {
        if (appliedCoupon) { setAppliedCoupon(null); setCouponAmount(0) }
        dialog.alert(t("支付失败: {msg}", { msg: resolveErrorMessage(result) }))
      }
    } catch (err) {
      dialog.alert(t("支付失败: {msg}", { msg: err.message }))
    }
  }

  function handleRefund() {
    dialog.alert(t("退款申请已提交"))
    navigate(-1)
  }

}

// #2185: H5（非微信手机浏览器）Native 扫码支付浮层——code_url 生成二维码 + 轮询 /pay/query 判定成功
function PayQrOverlay({ pay, onClose, onPaid }) {
  const [img, setImg] = useState('')
  useEffect(() => {
    let cancelled = false
    QRCode.toDataURL(pay.code_url, { width: 220, margin: 1 }, (err, url) => {
      if (!cancelled && !err) setImg(url)
    })
    return () => { cancelled = true }
  }, [pay.code_url])

  useEffect(() => {
    let stopped = false
    let timer = null
    const tick = async () => {
      try {
        const resp = await apiFetch(`${baseUrl}/pay/query`, {
          method: 'POST',
          body: JSON.stringify({ out_trade_no: pay.out_trade_no }),
        })
        const r = await resp.json()
        if (!stopped && r.code === 20000 && r.data?.paid) {
          stopped = true
          if (timer) clearInterval(timer)
          onPaid()
        }
      } catch { /* 查单失败静默，交由下一次轮询或取消 */ }
    }
    timer = setInterval(tick, 3000)
    tick()
    return () => { stopped = true; if (timer) clearInterval(timer) }
  }, [pay.out_trade_no])

  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center" style={{ backgroundColor: 'rgba(0,0,0,0.5)' }}>
      <div className="bg-white rounded-2xl p-6 flex flex-col items-center" style={{ width: 300 }}>
        <div className="text-base font-bold text-black mb-1">{t("微信扫码支付")}</div>
        <div className="text-sm text-zinc-500 mb-3">¥{formatCents(Number(pay.amount))}</div>
        {img
          ? <img src={img} alt={t("支付二维码")} style={{ width: 220, height: 220 }} />
          : <div className="text-zinc-400 text-sm flex items-center justify-center" style={{ width: 220, height: 220 }}>{t("生成中...")}</div>}
        <div className="text-xs text-zinc-400 mt-3 text-center">{t("请用微信「扫一扫」；同一手机可长按二维码识别")}</div>
        <button className="mt-4 text-sm text-zinc-500" onClick={onClose} style={{ background: 'none', border: 'none' }}>{t("取消支付")}</button>
      </div>
    </div>
  )
}

function Row({ label, value, color, bold, valueSize }) {
  return (
    <div className="flex justify-between py-1">
      <span className="text-zinc-500">{label}</span>
      <span  style={{ fontWeight: bold ? 700 : 500, color: color || '#000', fontSize: valueSize }}>
        {value}
      </span>
    </div>
  )
}

function renderDetailsBlock(details, type, data) {
  // #3399：维修服务单补缴明细（与服务端 /pay/calculate type=repair_service 对齐，
  // items 由服务端权威给出；与 weapp renderDetailsBlock 的 repair_service 分支等价）。
  if (type === 'repair_service') {
    const svcItems = details?.items || []
    return (
      <div>
        {svcItems.map((it, i) => (
          <Row key={i} label={it.label} value={`¥${formatCents(Number(it.amount || 0))}`} valueSize="13px" />
        ))}
        <Row label={t("合计")} value={`¥${formatCents(Number(details?.total || 0))}`} bold />
      </div>
    )
  }
  if (type === 'rent' && details.pricing_breakdown) {
    let pb
    try { pb = typeof details.pricing_breakdown === 'string' ? JSON.parse(details.pricing_breakdown) : details.pricing_breakdown } catch { pb = null }
    if (pb && pb.tier_segments) {
      return (
        <div>
          <span className="font-semibold text-zinc-600 mb-1">{t("阶梯定价")}</span>
          {pb.tier_segments.map((seg, i) => (
            <div key={i} className="pl-4 pr-5">
              <Row label={`第${seg.tier}阶 ${seg.days}天`}
                value={`¥${formatCents(Number(seg.days * seg.rate))}`} valueSize="11px" />
              {seg.discount < 1.0 && (
                <Row label={t("  折扣")} value={`-¥${formatCents(Number(seg.days * seg.rate - seg.subtotal))}`} color="#16a34a" valueSize="11px" />
              )}
            </div>
          ))}
          <Row label={t("租金小计")} value={`¥${formatCents(Number(pb.total_amount || 0))}`} bold />
          {details.deposit > 0 && <Row label={t("押金")} value={`¥${formatCents(Number(details.deposit))}`} />}
          {details.shipping_fee > 0 && <Row label={t("物流费")} value={`¥${formatCents(Number(details.shipping_fee))}`} />}
        </div>
      )
    }
  }
  if (type === 'repair' || type === 'requote') {
    const oldQ = details.old_quote
    return (
      <div>
        {type === 'requote' && oldQ && (
          <div className="opacity-50 mb-1">
            <Row label={t("原报价（材料费）")} value={`¥${formatCents(Number(oldQ.material_fee || 0))}`} />
            <Row label={t("原报价（服务费）")} value={`¥${formatCents(Number(oldQ.service_fee || 0))}`} />
            <Row label={t("原报价（物流费）")} value={`¥${formatCents(Number(oldQ.logistics_fee || 0))}`} />
            <Row label={t("原报价合计")} value={`¥${formatCents(Number(oldQ.total || 0))}`} bold />
          </div>
        )}
        <Row label={t("材料费")} value={`¥${formatCents(Number(details.material_fee || 0))}`} />
        <Row label={t("服务费")} value={`¥${formatCents(Number(details.service_fee || 0))}`} />
        <Row label={t("物流费")} value={`¥${formatCents(Number(details.logistics_fee || 0))}`} />
        {type === 'requote' && oldQ && (
          <Row label={t("需补付")} value={`+¥${formatCents(Math.max(0, Number(details.total || 0)))}`} bold color="#dc2626" />
        )}
      </div>
    )
  }
  if (type === 'damage') {
    // #3748: 只读服务端分账户字段；现金方向唯一由 net_cash_direction 决定。
    const direction = netCashDirectionLabel(details.net_cash_direction || 'none') || netCashDirectionLabel('none')
    const paidCents = Number(details.paid_total || 0)
    const pointsUsed = Number(details.points_used || 0)
    const pointsConsumed = Number(details.points_consumed || 0)
    const pointsConsumedCents = details.points_consumed_cents != null ? Number(details.points_consumed_cents) : pointsConsumed * 100
    const pointsRefund = Number(details.points_refund || 0)
    const pointsRefundCents = details.points_refund_cents != null ? Number(details.points_refund_cents) : pointsRefund * 100
    return (
      <div>
        <Row label={SETTLEMENT_TEXT.labels.actualRent} value={formatMoney(details.rent_subtotal)} color={SETTLEMENT_COLORS.black} />
        <Row label={SETTLEMENT_TEXT.labels.shippingFee} value={formatMoney(details.shipping_fee)} color={SETTLEMENT_COLORS.black} />
        <Row label={SETTLEMENT_TEXT.labels.damageFee} value={formatMoney(details.damage_amount)} color={SETTLEMENT_COLORS.red} />
        <div className="text-xs text-zinc-400 font-bold mt-2 mb-1">{SETTLEMENT_TEXT.split.points}</div>
        <Row label={SETTLEMENT_TEXT.labels.splitPointsUsed} value={formatPoints(pointsUsed)} color={pointsUsed > 0 ? SETTLEMENT_COLORS.black : SETTLEMENT_COLORS.gray} />
        <Row label={SETTLEMENT_TEXT.labels.splitPointsConsumed} value={formatPointFace(pointsConsumed, pointsConsumedCents)} color={pointsConsumed > 0 ? SETTLEMENT_COLORS.black : SETTLEMENT_COLORS.gray} />
        <Row label={SETTLEMENT_TEXT.labels.splitPointsRefund} value={formatPointFace(pointsRefund, pointsRefundCents)} color={pointsRefund > 0 ? SETTLEMENT_COLORS.green : SETTLEMENT_COLORS.gray} />
        <div className="text-xs text-zinc-400 font-bold mt-2 mb-1">{SETTLEMENT_TEXT.split.cash}</div>
        <Row label={SETTLEMENT_TEXT.labels.cashCollected} value={formatMoney(paidCents)} color={paidCents > 0 ? SETTLEMENT_COLORS.black : SETTLEMENT_COLORS.gray} />
        {direction.key === 'shortfall' && (
          <Row label={direction.label} value={formatMoney(details.pay_amount)} color={direction.color} bold />
        )}
        {direction.key === 'refund' && (
          <Row label={direction.label} value={formatMoney(details.refund_amount)} color={direction.color} bold />
        )}
        {direction.key === 'none' && (
          <div style={{ color: direction.color, fontSize: 13, padding: '4px 0' }}>{direction.label}</div>
        )}
      </div>
    )
  }
  if (type === 'appeal') {
    // #3748: calculate 分账户对象（payable_account / points_account / cash_account）。
    const split = readSplitAccounts(details)
    const payable = details.payable_account || {}
    const payableTotalCents = payable.payable_total_cents != null
      ? Number(payable.payable_total_cents)
      : Number(details.payable_block?.subtotal || 0)
    const damageCents = readPayableDamageCents(details)
    const direction = netCashDirectionLabel(split.cash.direction || details.net_cash_direction || 'none') || netCashDirectionLabel('none')
    const shortfallRows = direction.key === 'shortfall' ? cashShortfallDetailRows(details) : []
    return (
      <div>
        <Row label={SETTLEMENT_TEXT.labels.actualRent} value={formatMoney(payable.rent_after_coupon_cents)} color={SETTLEMENT_COLORS.black} />
        {Number(payable.coupon_discount_cents || 0) > 0 && (
          <Row label={SETTLEMENT_TEXT.labels.couponDiscount} value={`-${formatMoney(payable.coupon_discount_cents)}`} color={SETTLEMENT_COLORS.green} />
        )}
        {Number(payable.overdue_fee_cents || 0) > 0 && (
          <Row label={SETTLEMENT_TEXT.labels.overdueFee} value={formatMoney(payable.overdue_fee_cents)} color={SETTLEMENT_COLORS.red} />
        )}
        {Number(payable.shipping_fee_cents || 0) > 0 && (
          <Row label={SETTLEMENT_TEXT.labels.shippingFee} value={formatMoney(payable.shipping_fee_cents)} color={SETTLEMENT_COLORS.black} />
        )}
        {damageCents > 0 && (
          <Row label={SETTLEMENT_TEXT.labels.damageFee} value={formatMoney(damageCents)} color={SETTLEMENT_COLORS.red} />
        )}
        <Row label={SETTLEMENT_TEXT.labels.totalPayable} value={formatMoney(payableTotalCents)} bold color={SETTLEMENT_COLORS.black} />
        <div className="text-xs text-zinc-400 font-bold mt-2 mb-1">{SETTLEMENT_TEXT.split.points}</div>
        <Row label={SETTLEMENT_TEXT.labels.splitPointsUsed} value={formatPoints(split.points.used)} color={split.points.used > 0 ? SETTLEMENT_COLORS.black : SETTLEMENT_COLORS.gray} />
        <Row label={SETTLEMENT_TEXT.labels.splitPointsConsumed} value={formatPointFace(split.points.consumed, split.points.consumedCents)} color={split.points.consumed > 0 ? SETTLEMENT_COLORS.black : SETTLEMENT_COLORS.gray} />
        <Row label={SETTLEMENT_TEXT.labels.splitPointsRefund} value={formatPointFace(split.points.refund, split.points.refundCents)} color={split.points.refund > 0 ? SETTLEMENT_COLORS.green : SETTLEMENT_COLORS.gray} />
        <div className="text-xs text-zinc-400 font-bold mt-2 mb-1">{SETTLEMENT_TEXT.split.cash}</div>
        <Row label={SETTLEMENT_TEXT.labels.cashCollected} value={formatMoney(split.cash.collectedCents)} color={split.cash.collectedCents > 0 ? SETTLEMENT_COLORS.black : SETTLEMENT_COLORS.gray} />
        {direction.key === 'shortfall' && (
          <>
            <Row label={direction.label} value={formatMoney(split.cash.shortfallCents)} color={direction.color} bold />
            {shortfallRows.map((row) => (
              <Row key={row.key} label={`  ${row.label}`} value={formatMoney(row.cents)} color={SETTLEMENT_COLORS.red} valueSize="12px" />
            ))}
          </>
        )}
        {direction.key === 'refund' && (
          <Row label={direction.label} value={formatMoney(split.cash.refundableCents)} color={direction.color} bold />
        )}
        {direction.key === 'none' && (
          <div style={{ color: direction.color, fontSize: 13, padding: '4px 0' }}>{direction.label}</div>
        )}
      </div>
    )
  }
  if (type === 'membership') {
    // #3400: 会员费明细（对齐 weapp `pages-weapp/payment/Payment.jsx` 的 items + 合计结构）。
    const items = details.items || []
    return (
      <div>
        {items.map((item, i) => (
          <Row key={i} label={item.label} value={`¥${formatCents(Number(item.amount || 0))}`} />
        ))}
        <div className="border-t border-zinc-100 pt-2 mt-1">
          <Row label={t("合计")} value={`¥${formatCents(items.reduce((s, it) => s + Number(it.amount || 0), 0))}`} bold />
        </div>
      </div>
    )
  }
  if (type === 'renewal') {
    // 续期支付明细：续期天数 + 续期费 + 合计（服务端 calculate 返回，分契约）。
    const days = Number(details.days || 0)
    return (
      <div>
        <Row label={t("续期天数")} value={`${days} 天`} />
        <Row label={t("续期费")} value={`¥${formatCents(Number(details.renewal_cost || 0))}`} />
        <div className="border-t border-zinc-100 pt-2 mt-1">
          <Row label={t("合计")} value={`¥${formatCents(Number(details.total || 0))}`} bold />
        </div>
      </div>
    )
  }
  if (type === 'payment_shortfall') {
    // #3748: 补缴构成只读服务端 details；补缴额取 shortfall_amount（缺省回退 data.amount）。
    const shortfallCents = details.shortfall_amount != null ? Number(details.shortfall_amount) : Number(data?.amount ?? 0)
    const rentCents = Number(details.rent || 0)
    const overdueCents = Number(details.overdue_fee || 0)
    const shippingCents = Number(details.shipping_fee || 0)
    const damageCents = Number(details.damage_amount || 0)
    const payableTotalCents = Number(details.payable_total || 0)
    const cashPaidCents = Number(details.cash_paid_collected ?? details.paid_total ?? 0)
    const pointsConsumed = Number(details.points_consumed || 0)
    const pointsRefund = Number(details.points_refund || 0)
    return (
      <div>
        <Row label={t("券后租金")} value={formatMoney(rentCents)} color={SETTLEMENT_COLORS.black} />
        {overdueCents > 0 && (
          <Row label={SETTLEMENT_TEXT.labels.overdueFee} value={formatMoney(overdueCents)} color={SETTLEMENT_COLORS.red} />
        )}
        {shippingCents > 0 && (
          <Row label={SETTLEMENT_TEXT.labels.shippingFee} value={formatMoney(shippingCents)} color={SETTLEMENT_COLORS.black} />
        )}
        {damageCents > 0 && (
          <Row label={SETTLEMENT_TEXT.labels.damageFee} value={formatMoney(damageCents)} color={SETTLEMENT_COLORS.red} />
        )}
        <Row label={SETTLEMENT_TEXT.labels.totalPayable} value={formatMoney(payableTotalCents)} bold color={SETTLEMENT_COLORS.black} />
        <div className="text-xs text-zinc-400 font-bold mt-2 mb-1">{SETTLEMENT_TEXT.split.points}</div>
        {pointsConsumed > 0 && (
          <Row label={SETTLEMENT_TEXT.labels.pointsUsed} value={formatPointFace(pointsConsumed, pointsConsumed * 100)} color={SETTLEMENT_COLORS.black} />
        )}
        {pointsRefund > 0 && (
          <Row label={SETTLEMENT_TEXT.labels.splitPointsRefund} value={formatPointFace(pointsRefund, pointsRefund * 100)} color={SETTLEMENT_COLORS.green} />
        )}
        <div className="text-xs text-zinc-400 font-bold mt-2 mb-1">{SETTLEMENT_TEXT.split.cash}</div>
        <Row label={SETTLEMENT_TEXT.labels.cashCollected} value={formatMoney(cashPaidCents)} color={cashPaidCents > 0 ? SETTLEMENT_COLORS.black : SETTLEMENT_COLORS.gray} />
        <div className="border-t border-zinc-100 pt-2 mt-1">
          <Row label={SETTLEMENT_TEXT.labels.shortfallDue} value={formatMoney(shortfallCents)} bold color={SETTLEMENT_COLORS.red} />
        </div>
      </div>
    )
  }
  return null
}

function renderRefundBlock(details, pType) {
  const d = details || {}
  if (pType === 'deposit-refund') {
    const depositCents = Number(d.deposit ?? 0)
    return (
      <div>
        <div className="text-xs text-zinc-400 font-bold mt-2 mb-1">{SETTLEMENT_TEXT.split.cash}</div>
        <Row label={SETTLEMENT_TEXT.labels.deposit} value={formatMoney(depositCents)} color={depositCents > 0 ? SETTLEMENT_COLORS.black : SETTLEMENT_COLORS.gray} />
        {depositCents > 0 && (
          <Row label={SETTLEMENT_TEXT.labels.cashRefund} value={formatMoney(depositCents)} color={SETTLEMENT_COLORS.green} bold />
        )}
        {d.refunded && (
          <div style={{ color: SETTLEMENT_COLORS.green, fontSize: 13, padding: '4px 0' }}>{SETTLEMENT_TEXT.labels.refunded}</div>
        )}
      </div>
    )
  }
  const cashRefund = Number(d.cash_refundable || 0)
  const pointsRefund = Number(d.points_refunded || 0)
  const pointsRefundCents = d.points_refunded_cents != null ? Number(d.points_refunded_cents) : pointsRefund * 100
  const cashPaid = Number(d.cash_paid || 0)
  const prepaidUsed = Number(d.prepaid_used || 0)
  const giftUsed = Number(d.gift_used || 0)
  return (
    <div>
      {d.cancel_refund && (
        <>
          <div className="text-xs text-zinc-400 font-bold mt-2 mb-1">{t("原支付明细")}</div>
          {cashPaid > 0 && <Row label={SETTLEMENT_TEXT.labels.cashPaid} value={formatMoney(cashPaid)} color={SETTLEMENT_COLORS.black} />}
          {prepaidUsed > 0 && <Row label={SETTLEMENT_TEXT.labels.prepaidPoints} value={formatMoney(prepaidUsed)} color={SETTLEMENT_COLORS.black} />}
          {giftUsed > 0 && <Row label={t("赠点")} value={formatMoney(giftUsed)} color={SETTLEMENT_COLORS.black} />}
        </>
      )}
      {cashRefund > 0 && (
        <>
          <div className="text-xs text-zinc-400 font-bold mt-2 mb-1">{SETTLEMENT_TEXT.split.cash}</div>
          <Row label={SETTLEMENT_TEXT.labels.cashRefund} value={formatMoney(cashRefund)} color={SETTLEMENT_COLORS.green} bold />
        </>
      )}
      {pointsRefund > 0 && (
        <>
          <div className="text-xs text-zinc-400 font-bold mt-2 mb-1">{SETTLEMENT_TEXT.split.points}</div>
          <Row label={SETTLEMENT_TEXT.labels.splitPointsRefund} value={formatPointFace(pointsRefund, pointsRefundCents)} color={SETTLEMENT_COLORS.green} bold />
        </>
      )}
    </div>
  )
}
