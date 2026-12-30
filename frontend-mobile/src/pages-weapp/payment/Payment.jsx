import { useState, useEffect, useRef } from 'react'
import { formatCents } from '../../utils/money'
import { computeDisplayedCashCents } from '../../utils/paymentAmount.mjs'
import { isGiftPointsAllowedType, shouldShowGiftEntry } from '../../utils/giftPoints.mjs'
import { NOTICE_WARNING } from '../../utils/noticeStyles.mjs'
import Taro, { useDidShow, useLoad } from '@tarojs/taro'
import { View, Text, ScrollView, Input } from '@tarojs/components'
import { apiFetch, resolveLogin, resolveErrorMessage, guarantorsApi } from '../../services/api'
import {dialog, env, session, storage, wxLogin, getSafeAreaBottomInset, toWeappRoute } from '../../platform'
import { getAppConfig } from '../../platform/init'
import { creditGate, buildAssessmentRoute, buildPaymentRoute, safeReturnPath, resolveAssessmentEnabled } from '../../utils/creditFlow.mjs'
import { t } from '../../i18n'
import { isStaffRole } from '../../utils/role'
import { postMembershipLanding } from '../../utils/identityGate'
import MembershipBenefitsCard from '../../components/MembershipBenefitsCard'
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
} from '../../utils/settlementPresentation.mjs'



const baseUrl = env.apiBaseUrl

function clampPoints(raw, max) {
  const v = parseInt(raw, 10)
  if (Number.isNaN(v)) return 0
  return Math.min(Math.max(0, v), Math.floor(max))
}

export default function Payment() {
  const safeBottom = getSafeAreaBottomInset()
  const params = Taro.getCurrentInstance().router?.params || {}
  // #1785: weapp router params may be empty on first render. Keep type/id in
  // state so a delayed parameter delivery (re-read in useDidShow) triggers a
  // re-render and re-fetch instead of a false "parameters missing" error.
  const [paramState, setParamState] = useState({
    type: params.type || '',
    // #2110: 订单参数双源兼容——维修服务跳转使用 order_id（其余调用方用 id）
    id: params.id || params.order_id || '',
    amount: params.amount || '',
    session_id: params.session_id || '',
    return_path: params.return_path || '',
  })
  const pType = paramState.type
  const pId = paramState.id
  const giftAllowed = isGiftPointsAllowedType(pType)
  const pAmount = parseFloat(paramState.amount || '0')
  const pSessionId = paramState.session_id
  // #3833 D5: 仅租金支付接受安全 return_path（批量汇总页回跳）。
  const paymentReturnPath = pType === 'rent' ? safeReturnPath(paramState.return_path || '') : ''
  // #3765: sync the weapp native navigation title with the H5 dynamic payment title.
  const paymentNavTitle = pType === 'appeal' ? t('申诉结果确认') : pType === 'payment_shortfall' ? t('补缴确认') : ['refund', 'deposit-refund'].includes(pType) ? t('退款确认') : t('支付确认')
  useEffect(() => {
    if (typeof Taro.setNavigationBarTitle === 'function') {
      Taro.setNavigationBarTitle({ title: paymentNavTitle })
    }
  }, [paymentNavTitle])
  // #2308: 支付成功但 WxBind 过期 → 需要用户重新授权微信完成注册。
  const [rebindNeeded, setRebindNeeded] = useState(false)
  const [rebindBusy, setRebindBusy] = useState(false)

  // #1785: dual-source param fallback — router params may be empty on the
  // first render; re-read on onLoad (page init options) and onShow so a
  // delayed delivery triggers a re-render + re-fetch instead of a false
  // "支付参数缺失" error or a permanent loading spinner.
  useLoad((options) => {
    if (options && options.type) {
      setParamState({
        type: options.type,
        id: options.id || options.order_id || '',
        amount: options.amount || '',
        session_id: options.session_id || '',
        return_path: options.return_path || '',
      })
    }
  })
  useDidShow(() => {
    const cur = Taro.getCurrentInstance().router?.params || {}
    if (cur.type) {
      const curId = cur.id || cur.order_id || ''
      setParamState((prev) =>
        prev.type === cur.type && prev.id === curId
          ? prev
          : { type: cur.type, id: curId, amount: cur.amount || '', session_id: cur.session_id || '', return_path: cur.return_path || '' }
      )
    }
  })

  const [data, setData] = useState(null)
  const [loading, setLoading] = useState(true)
  const [paramsReady, setParamsReady] = useState(false)
  // #1785: readable calculate errors (backend 40002 message / timeout) instead
  // of a silent generic "支付数据不存在".
  const [errorMsg, setErrorMsg] = useState('')
  const [giftUsed, setGiftUsed] = useState(0)
  const [prepayData, setPrepayData] = useState(null)
  const [isPaying, setIsPaying] = useState(false)
  // #2327 S4/D5: 支付分信用态（reduced/zero 未 approved 时禁用支付）
  const [credit, setCredit] = useState(null)
  const [creditBlocked, setCreditBlocked] = useState(false)
  // #2357（Owner 2026-11-15 改判）：档位在确认页选定并随下单提交，支付页只展示金额。
  // 优惠码预览（#1719 通用化）：所有支付页可用，最终金额服务端重算。
  const [couponCode, setCouponCode] = useState('')
  const [appliedCoupon, setAppliedCoupon] = useState(null)
  const [couponAmount, setCouponAmount] = useState(pAmount)
  // #1682: sync ref — weapp controlled Input setState is async; clicking
  // 应用 right after typing reads the stale state. The ref always holds the
  // latest input value at click time.
  const couponInputRef = useRef('')


  // #2964：支付页属顾客域（weapp 独立实现）。员工身份只渲染阻断视图；
  // 数据 effect 首行短路，员工态不发 /pay/calculate 与 credit-status。
  const isStaff = isStaffRole()

  useEffect(() => {
    if (isStaff) return
    if (!pType) {
      // #1785: weapp may not have router params on first render; show error
      // after a short delay instead of staying stuck on loading forever.
      const timer = setTimeout(() => setParamsReady(true), 800)
      return () => clearTimeout(timer)
    }
    const fetchData = async () => {
      if (pType === 'membership') {
        setData({ type: 'membership', title: '会员入会费', amount: pAmount, details: { items: [{ label: 'VIP 会员注册', amount: pAmount }] }, wallet: null })
        setLoading(false)
        return
      }
      if (pType === 'appeal') {
        // Appeal resolution receipt: load the settled refund from the
        // appeal outcome (#1576).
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
        if (result.code === 20000) {
          setData(result.data)
        } else if (result.code === 40320) {
          // 支付分档位未通过信用评测（S3b 闸门）
          setCreditBlocked(true)
        } else {
          // #1785: surface the backend's explicit error (e.g. 40002 补缴单不存在).
          setErrorMsg(result.message || '支付数据不存在')
        }
      } catch (err) {
        setErrorMsg(err.message || '请求失败，请重试')
      }
      setLoading(false)
    }
    fetchData()
    if (pType === 'rent' && pId) {
      apiFetch(`${baseUrl}/orders/${pId}/credit-status`)
        .then((r) => r.json())
        .then((r) => { if (r.code === 20000) setCredit(r.data) })
        .catch(() => {})
    }
  }, [pType, pId])

  // #3172 D2: 信用评测能力位（缺 key / 旧后端 → 按启用处理）。
  const assessmentEnabled = resolveAssessmentEnabled(getAppConfig())

  if (isStaff) {
    return <View
      data-testid="payment-staff-blocked"
      style={{ minHeight: '100vh', backgroundColor: '#FDFBF7', display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center', padding: 24, gap: 12 }}
    >
      <Text style={{ fontSize: 64, opacity: 0.2, lineHeight: '72px' }}>💳</Text>
      <Text style={{ fontSize: 16, fontWeight: 900, color: '#3f3f46', textAlign: 'center' }}>员工账户不支持支付</Text>
      <Text style={{ fontSize: 13, color: '#a1a1aa', textAlign: 'center' }}>请切换到顾客身份后使用</Text>
      <Text
        data-testid="payment-staff-go-home"
        onClick={() => Taro.switchTab({ url: '/pages-weapp/home/index' })}
        style={{ marginTop: 8, color: '#2563eb', fontWeight: 700, fontSize: 14, borderBottom: '1px solid #2563eb', paddingBottom: 2 }}
      >去首页</Text>
    </View>
  }
  if (loading) {
    // #1785: if params are missing after delay, show explicit error
    if (!pType && paramsReady) {
      return <View style={{ height: '100vh', display: 'flex', alignItems: 'center', justifyContent: 'center', backgroundColor: '#FDFBF7' }}>
        <Text style={{ color: '#ef4444' }}>{t("支付参数缺失，请从订单详情重新进入")}</Text>
      </View>
    }
    return <View style={{ height: '100vh', display: 'flex', alignItems: 'center', justifyContent: 'center', backgroundColor: '#FDFBF7' }}>
      <Text style={{ color: '#a1a1aa' }}>{t("加载中...")}</Text>
    </View>
  }
  if (!data) {
    if (pType === 'rent' && creditBlocked && assessmentEnabled) {
      return <View style={{ minHeight: '100vh', backgroundColor: '#FDFBF7' }}>
        <View style={{ padding: 16 }}>
          <Text style={{ fontSize: 16, fontWeight: 700, display: 'block' }}>{t('需要微信信用评测')}</Text>
          <Text style={{ fontSize: 12, color: '#71717a', marginTop: 8, display: 'block' }}>
            {t('当前押金档位需要先完成微信信用评测，通过后即可继续支付。')}
          </Text>
          <Button
            style={{ margin: '16px 0 0', padding: 0, backgroundColor: '#B98E5F', color: '#fff', borderRadius: 12, height: 48, fontSize: 16, lineHeight: '48px', display: 'flex', alignItems: 'center', justifyContent: 'center' }}
            onClick={() => Taro.navigateTo({ url: `/pages-weapp/credit-assessment/index?order_id=${pId}&return_path=${encodeURIComponent((toWeappRoute(buildPaymentRoute({ orderId: pId, returnPath: paymentReturnPath })) || {}).url || `/pages-weapp/payment/index?type=rent&id=${pId}`)}` })}
          >
            <Text style={{ color: '#fff', fontWeight: 700 }}>{t('去微信完成评测')}</Text>
          </Button>
        </View>
      </View>
    }
    return <View style={{ height: '100vh', display: 'flex', alignItems: 'center', justifyContent: 'center', backgroundColor: '#FDFBF7' }}>
      <Text style={{ color: errorMsg ? '#ef4444' : '#a1a1aa' }}>{errorMsg || '支付数据不存在'}</Text>
    </View>
  }

  const wallet = data.wallet || {}
  const maxGift = Math.min(wallet.promo_points || 0, wallet.max_gift_amount || 0)

  const isRefund = ['refund', 'deposit-refund'].includes(pType)

  // #2357: 应付金额直接取服务端计算结果（档位已在下单时确定）。
  const amountCents = Number(data?.amount || 0)

  // Coupon applies a preview discount (final price is server-authoritative at
  // prepay); 服务端按 coupons 表决定 waive/percent（#2291）。
  const displayAmount = appliedCoupon ? couponAmount : amountCents

  const gate = pType === 'rent'
    ? creditGate(credit, { assessmentEnabled })
    : { canPay: true, showEntry: false, reason: '', action: 'none' }
  const payBlocked = pType === 'rent' && (!gate.canPay || (creditBlocked && assessmentEnabled))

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

  const applyCoupon = () => {
    const tryApply = async () => {
      const rawInput = couponInputRef.current
      const rawState = couponCode
      const code = (rawInput || rawState || '').trim().toUpperCase()
      // #1682 debug: first-click coupon may not apply — log the exact input
      // state at click time (ref vs state race) and the resulting branch.
      console.warn('[payment/coupon] applyCoupon click', {
        rawInput,
        rawState,
        code,
        pAmount,
        appliedBefore: !!appliedCoupon,
        ts: Date.now(),
      })
      if (!code) { dialog.toast(t("请输入优惠码")); return }
      try {
        const resp = await apiFetch(`${baseUrl}/coupons/validate`, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ code, amount_cents: data?.amount || pAmount || 0 }),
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
          dialog.toast(resolveErrorMessage(result, '优惠码无效'))
        }
      } catch {
        setAppliedCoupon(null)
        setCouponAmount(0)
        dialog.toast(t("优惠码校验失败，请重试"))
      }
    }
    // Fast typing + immediate tap: the last input event may still be in
    // flight when the tap is handled (ref/state both empty). Retry once
    // after 150ms — the input event lands well within that window.
    if (!couponInputRef.current && !couponCode) {
      console.warn('[payment/coupon] input state empty at click, retrying in 150ms', { ts: Date.now() })
      setTimeout(tryApply, 150)
      return
    }
    tryApply()
  }

  // Two-phase registration (#1663): after the membership fee is paid the
  // account is created by the payment callback. Poll the session until it is
  // completed, then log in as the NEW member via wx-login-select and land on
  // the profile page. (#1807: 多账户场景——openid 可能同时绑定员工+顾客，
  // resolveLogin('profile') 会跳账户选择页并返回 false，导致 token 未更新
  // 仍停留原账户；改为直接用 session 返回的新账户 user_id 登录。)
  // #1845: 加固——任何异常/超时都必须到达出口（switchTab），禁止页面
  // 永久停留「处理中」按钮。
  const safeExitTab = (url) => {
    Taro.switchTab({
      url,
      fail: () => Taro.switchTab({
        url: url === '/pages-weapp/profile/index' ? '/pages-weapp/home/index' : '/pages-weapp/profile/index',
        fail: () => {},
      }),
    })
  }

  const finishMembershipFlow = async () => {
    let exited = false
    const exit = (url) => { if (exited) return; exited = true; safeExitTab(url) }
    try {
      let completed = false
      let needsRebind = false
      let newUserId = ''
      for (let i = 0; i < 20; i++) {
        try {
          const resp = await apiFetch(`${baseUrl}/auth/registration-sessions/${pSessionId}/status`, { auth: false })
          const r = await resp.json()
          if (r.code === 20000 && r.data?.status === 'completed') { completed = true; newUserId = r.data?.user_id || ''; break }
          if (r.code === 20000 && r.data?.status === 'needs_rebind') { needsRebind = true; break }
        } catch (e) { console.warn('[payment] session status poll failed', e) }
        await new Promise(res => setTimeout(res, 1000))
      }
      if (needsRebind) { setRebindNeeded(true); return }
      session.removeItem('pending_registration_session')
      if (completed) {
        dialog.toast(t("注册成功，正在登录..."), { duration: 1500 })
        // #1807: 直接用新账户 user_id 登录（需要 exchange_token——调 wx-accounts 获取）。
        let loggedIn = false
        if (newUserId) {
          try {
            const code = await wxLogin()
            if (code) {
              const accResp = await apiFetch(`${baseUrl}/auth/wx-accounts?code=${encodeURIComponent(code)}`, { auth: false })
              const acc = await accResp.json()
              const exchangeToken = acc.data?.exchange_token || ''
              if (exchangeToken) {
                const loginResp = await apiFetch(`${baseUrl}/auth/wx-login-select`, {
                  method: 'POST',
                  headers: { 'Content-Type': 'application/json' },
                  body: JSON.stringify({ exchange_token: exchangeToken, user_id: newUserId }),
                })
                const loginResult = await loginResp.json()
                if (loginResult.code === 20000 && loginResult.data?.access_token) {
                  storage.setItem('token', loginResult.data.access_token)
                  if (loginResult.data.expires_in) {
                    storage.setItem('token_expiry', (new Date().getTime() + loginResult.data.expires_in * 1000).toString())
                  }
                  if (loginResult.data.refresh_token) storage.setItem('refresh_token', loginResult.data.refresh_token)
                  loggedIn = true
                }
              }
            }
          } catch (e) { console.warn('[payment] auto-login new member failed', e) }
        }
        if (!loggedIn) {
          // 降级：走通用路由（可能跳账户选择页）。
          loggedIn = await resolveLogin('profile')
        }
        const ok = loggedIn
        // #1690: 来源 B（立即租赁/购物车支付）注册完成后回跳原页面
        const redirect = session.getItem('post_auth_redirect')
        if (redirect) {
          session.removeItem('post_auth_redirect')
          // H5 短路径 → weapp 完整路径（/checkout?id=x → /pages-weapp/checkout/index?id=x）
          const [path, query] = redirect.split('?')
          const weappUrl = `/pages-weapp${path}/index${query ? '?' + query : ''}`
          // #1845: redirectTo 加 fail 兜底，目标页异常不得滞留支付页。
          Taro.redirectTo({ url: weappUrl, fail: () => exit('/pages-weapp/profile/index') })
          return
        }
        // #3005 D4: 注册（支付会员费）完成后不再强制进核身页——提示可稍后认证，回首页。
        if (ok) {
          dialog.toast('会员费已支付，可稍后完成实名认证')
          exit(postMembershipLanding(true))
          return
        } else {
          exit('/pages-weapp/home/index')
        }
      } else {
        dialog.alert(t('会员费已支付，账户正在创建，请稍后返回首页刷新。'), { title: t('注册处理中') })
        setTimeout(() => exit('/pages-weapp/home/index'), 2000)
      }
    } catch (e) {
      console.warn('[payment] finishMembershipFlow failed', e)
      dialog.toast(t("注册处理中，请稍后在首页查看"))
      exit('/pages-weapp/home/index')
    }
  }

  // #2308: WxBind 过期后的显式重新授权。前端用 wx.login 换取新
  // exchange_token，再调用 rebind 端点完成注册（不重复扣款/建号）。
  const doRebind = async () => {
    if (rebindBusy) return
    setRebindBusy(true)
    try {
      const code = await wxLogin()
      if (!code) throw new Error(t('无法获取微信授权'))
      // #2308 v3: 只提交 wx_code；后端用 wx-accounts 解析 openid 后与 session.OpenID 比对。
      const resp = await apiFetch(`${baseUrl}/auth/registration-sessions/${pSessionId}/rebind`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ wx_code: code }),
        auth: false,
      })
      const r = await resp.json()
      if (r.code !== 20000) throw new Error(resolveErrorMessage(r, t('重新授权失败')))
      setRebindNeeded(false)
      dialog.toast(t('授权成功，正在完成注册...'), { duration: 1500 })
      finishMembershipFlow()
    } catch (e) {
      dialog.alert(e.message || t('重新授权失败，请稍后重试'), { title: t('重新授权') })
    } finally {
      setRebindBusy(false)
    }
  }

  // #1845: 支付成功 → 1.5s 后进入注册完成流程；并起 35s 保险丝——
  // 即使轮询/登录链中某次请求永不返回，也必须离开支付页（防「处理中」卡死）。
  const startMembershipFlow = () => {
    setTimeout(finishMembershipFlow, 1500)
    setTimeout(() => {
      Taro.switchTab({ url: '/pages-weapp/home/index', fail: () => {} })
    }, 35000)
  }

  const doPrepay = async (amountOverride) => {
    // openid 由后端解析（#1678）：membership 两阶段流程创建 session 时已
    // 解析并存储微信身份，prepay 无需前端传递 open_id。
    // 优惠码（#1719 通用化，所有支付类型）：有优惠码时提交原金额 + coupon_code，
    // 最终金额由后端服务端重算（waive → 0，percent → 按 coupons.value）；优惠码
    // 场景不叠加赠点抵扣（gift_used=0）。
    const payAmount = appliedCoupon
      ? (data?.amount || 0)
      : (pType === 'membership'
        ? (data?.amount || 0)
        : (amountOverride !== undefined ? amountOverride : cashAmount))
    const body = {
      order_id: pId,
      order_type: pType,
      // #1758: calculate/URL amounts are cents; prepay expects yuan
      // (server FromYuan). Divide by 100 — sending cents as yuan overcharged
      // 100× (7d5cadd7: ¥0.04 charged as ¥3.01).
      amount: payAmount / 100,
      open_id: '',
      // gift_used likewise cents → yuan (server FromYuan).
      gift_used: appliedCoupon || !giftAllowed ? 0 : giftUsed,
    }
    if (pType === 'membership' && pSessionId) {
      body.session_id = pSessionId
    }
    if (appliedCoupon) {
      body.coupon_code = appliedCoupon.code
    }
    // #1682 debug: what exactly reaches the server on prepay
    console.warn('[payment/prepay] body', {
      ...body,
      appliedCoupon,
      couponCode,
      couponAmount,
      displayAmount: appliedCoupon ? couponAmount : data?.amount,
      ts: Date.now(),
    })
    const resp = await apiFetch(`${baseUrl}/pay/prepay`, {
      method: 'POST',
      body: JSON.stringify(body),
      // #18xx: 声明小程序来源——后端对 weapp 缺 openid 的 prepay 直接报错，
      // 绝不静默降级 Native 扫码（PC 才有二维码可扫）。
      headers: { 'x-client-platform': 'weapp' },
      auth: false, // #1681: anonymous — no account exists during registration
    })
    return resp.json()
  }

  // #1753: 支付成功后跳转。已登录 membership → 个人中心；其他 → 成功页；
  // 跳转失败 fallback 首页（不静默停留支付页）。
  // #2115: repair_service 不走通用成功页——该页按租赁订单查询（维修服务单必显示
  // 「订单未标记已支付」），redirectTo 维修单详情（redirectTo 同时收敛导航栈）。
  const afterPaySuccess = (orderIdForSuccess) => {
    setTimeout(() => {
      if (pType === 'membership') {
        Taro.switchTab({
          url: '/pages-weapp/profile/index',
          fail: () => Taro.switchTab({ url: '/pages-weapp/home/index' }),
        })
        return
      }
      if (pType === 'repair_service') {
        Taro.redirectTo({
          url: `/pages-weapp/repair-service-detail/index?order_id=${orderIdForSuccess}`,
          fail: () => Taro.switchTab({ url: '/pages-weapp/home/index' }),
        })
        return
      }
      if (pType === 'rent' && paymentReturnPath) {
        // #3833 D5: 租金支付带合法 return_path → 回到批量支付汇总页继续支付其余订单。
        const target = paymentReturnPath.startsWith('/pages')
          ? { url: paymentReturnPath }
          : toWeappRoute(paymentReturnPath)
        if (target && target.url) {
          Taro.redirectTo({
            url: target.url,
            fail: () => Taro.switchTab({ url: '/pages-weapp/home/index' }),
          })
          return
        }
      }
      Taro.redirectTo({
        url: `/pages-weapp/success/index?order_id=${orderIdForSuccess}`,
        fail: () => Taro.switchTab({ url: '/pages-weapp/home/index' }),
      })
    }, 2000)
  }

  // doRealPay: 拉起微信支付。prepay 成功后 handlePay 会立即自动调用（一次点击
  // 直达支付，避免两段式「发起支付→微信支付」两次点击）；按钮点击时作为兜底。
  // isPaying 生命周期（防抖，QA #1819）：拉起支付框起保持 true——成功路径由
  // 跳转收尾（不复位），仅 fail（取消/失败）复位允许重试，杜绝支付框弹出期间
  // 二次点击重复扣款。
  const doRealPay = async (payData = prepayData) => {
    if (!payData?.data) return
    setIsPaying(true)
    Taro.requestPayment({
      appId: payData.data.app_id || 'wxcb44a1be70e356ed',
      timeStamp: payData.data.time_stamp,
      nonceStr: payData.data.nonce_str,
      package: payData.data.package,
      signType: payData.data.sign_type,
      paySign: payData.data.pay_sign,
      success: () => {
        if (pType === 'membership' && pSessionId) {
          dialog.toast(t("支付成功，注册处理中"), { duration: 1500 })
          startMembershipFlow()
        } else {
          dialog.toast(pType === 'membership' ? '会员已激活，赠点已到账' : t('支付成功'), { icon: 'success' })
          afterPaySuccess(pId)
        }
      },
      fail: (err) => {
        setIsPaying(false)
        dialog.alert(err.errMsg || '请重试', { title: t('支付失败') })
      },
    })
  }

  const handlePay = async (payAmount) => {
    if (isPaying) return // 防抖：支付流程进行中忽略重复点击（QA #1819）
    if (payAmount <= 0) {
      if (appliedCoupon || giftUsed > 0 || (pType === 'membership' && pSessionId)) {
        // 服务端 waive / 纯乐币抵扣（#3521）/ 会员 session 免单：run prepay so
        // the server books the paid record and applies side effects
        // (#1719 通用化：任意支付类型的 waive 优惠码都走此路径).
        setIsPaying(true)
        try {
          const result = await doPrepay(payAmount)
          if (result.code === 20000) {
            if (pType === 'membership' && pSessionId) {
              dialog.toast(t("会员已激活，赠点已到账"), { icon: 'success' })
              startMembershipFlow()
            } else {
              dialog.toast(t("支付成功"), { icon: 'success' })
              afterPaySuccess(pId)
            }
          } else {
            setIsPaying(false)
            setAppliedCoupon(null)
            setCouponAmount(0)
            dialog.alert(resolveErrorMessage(result, '请稍后重试'), { title: t('支付失败') })
          }
        } catch (err) {
          setIsPaying(false)
          dialog.alert(resolveErrorMessage(err, '网络异常，请重试'), { title: t('支付失败') })
        }
        return
      }
      dialog.toast(pType === 'membership' ? '会员已激活，赠点已到账' : t('支付成功'), { icon: 'success' })
      afterPaySuccess(pId)
      return
    }

    setIsPaying(true)
    try {
      const result = await doPrepay(payAmount)
      if (result.code === 20000) {
        const d = result.data
        if (d.data?.prepay_id) {
          setPrepayData(d)
          // 一次点击直达：prepay 成功后立即拉起微信支付（不等待用户再点
          // 「微信支付」按钮）。按钮保留作兜底（自动拉起失败时重试）。
          // isPaying 保持 true——由 doRealPay 的 fail 复位或成功跳转收尾。
          doRealPay(d)
        } else if (d.data?.code_url) {
          // #18xx: 后端误降级 Native（应已被后端 weapp 守卫拦截）——weapp
          // 无法扫码，绝不能当作成功。
          setIsPaying(false)
          dialog.alert(t('无法发起微信支付，请退出后重新进入再试'), { title: t('支付失败') })
        } else {
          // 有金额的真实支付必须返回 prepay_id；无 prepay_id = 支付未创建，
          // 禁止走 waive 假成功路径（2026-09-06 预生产 incident 教训）。
          setIsPaying(false)
          dialog.alert(t('无法获取支付参数，请稍后重试'), { title: t('支付失败') })
        }
      } else {
        setIsPaying(false)
        setAppliedCoupon(null)
        setCouponAmount(0)
        dialog.alert(resolveErrorMessage(result, '请稍后重试'), { title: t('支付失败') })
      }
    } catch (err) {
      setIsPaying(false)
      dialog.alert(resolveErrorMessage(err, '网络异常，请重试'), { title: t('支付失败') })
    }
  }

  const handleRefund = async () => {
    dialog.toast(t("退款申请已提交"), { icon: 'success' })
    setTimeout(() => Taro.navigateBack(), 2000)
  }

  return (
    <View style={{ minHeight: '100vh', backgroundColor: '#FDFBF7', paddingBottom: 100 }}>
      <ScrollView style={{ width: '100%' }}>
        <View style={{ backgroundColor: '#fff', margin: 16, borderRadius: 16, padding: 16, boxShadow: '0 1px 2px rgba(0,0,0,0.05)' }}>
          <Text style={{ fontSize: 14, fontWeight: '700', color: '#000', marginBottom: 12 }}>{data.title}</Text>

          {/* Fee details */}
          {data.details && (
            <>
              {renderDetailsBlock(data.details, data.type, data)}
              {data.type === 'rent' && data.details.pricing_breakdown && (
                <View style={{ borderTop: '1px solid #f4f4f5', marginTop: 8, paddingTop: 8 }}>
                  <Row label={t("合计")} value={`¥${formatCents(Number(data.amount))}`} bold />
                </View>
              )}
              {/* #1773: 物流费提醒——0 押金快递到付，已付押金从押金扣除 */}
              {data.type === 'rent' && (
                <Text style={NOTICE_WARNING}>
                  {Number(data.details?.deposit || 0) === 0
                    ? '尊敬的顾客您好，乐器往返物流费需您承担，乐器寄出时我们将选择快递到付且保价，请注意查收并检验乐器状态，谢谢您，祝您使用愉快！'
                    : '尊敬的顾客您好，乐器往返物流费需您承担，乐器寄出时的物流费届时将从您的押金中扣除，请注意查收并检验乐器状态，谢谢您，祝您使用愉快！'}
                </Text>
              )}
            </>
          )}

          {/* Refund details */}
          {isRefund && (
            <View style={{ marginTop: 8 }}>
              {renderRefundBlock(data.details, pType)}
            </View>
          )}
        </View>

        {/* Points usage (only for non-refund, non-appeal) */}
        {!isRefund && shouldShowGiftEntry({ type: pType, appliedCoupon, amountCents: data.amount, maxGiftCents: maxGift }) && (
          <View style={{ backgroundColor: '#fff', margin: 16, borderRadius: 16, padding: 16, boxShadow: '0 1px 2px rgba(0,0,0,0.05)' }}>
            <Text style={{ fontSize: 14, fontWeight: '700', color: '#000', marginBottom: 12 }}>{t("使用乐币")}</Text>

            <View style={{ marginBottom: 4 }}>
              <Row label={t("本次可用")} value={`${Math.floor(Math.min(maxGift, data.amount) / 100)} 乐币`} />
              <View style={{ display: 'flex', alignItems: 'center', marginTop: 4 }}>
                <Text style={{ fontSize: 13, color: '#71717a', width: 72 }}>{t("使用")}</Text>
                <View style={{ flex: 1, display: 'flex', alignItems: 'center', gap: 4 }}>
                  <Input type="number" value={String(giftUsed || '')}
                    onInput={e => setGiftUsed(clampPoints(e.detail.value, Math.floor(Math.min(maxGift, data.amount) / 100)))}
                    data-testid="payment-gift-input"
                    style={{ flex: 1, height: 38, border: '1px solid #e4e4e7', borderRadius: 8, padding: '8px 12px', fontSize: 13, lineHeight: '20px', boxSizing: 'border-box', textAlign: 'right' }}
                  />
                </View>
                <Text style={{ fontSize: 13, color: '#71717a', marginLeft: 4 }}>{t("乐币")}</Text>
              </View>
            </View>
            <Text style={{ fontSize: 11, color: '#a1a1aa', textAlign: 'right', marginBottom: 8 }}>
              {t("乐币使用不得超过租金的")} {Math.round((wallet.max_gift_ratio || 0.3) * 100)}{t("%，不足1元的部分不能使用乐币。")}
            </Text>

            <View style={{ borderTop: '1px solid #e4e4e7', paddingTop: 8 }}>
              <Row label={t("现金差额")} value={`¥${formatCents(Number(cashAmount))}`} bold />
            </View>
          </View>
        )}

        {/* Refund summary */}
        {isRefund && refundCashCents > 0 && (
          <View style={{ backgroundColor: '#fff', margin: 16, borderRadius: 16, padding: 16, boxShadow: '0 1px 2px rgba(0,0,0,0.05)' }}>
            <Text style={{ fontSize: 14, fontWeight: '700', color: '#000', marginBottom: 8 }}>{t("退款说明")}</Text>
            <Text style={{ fontSize: 13, color: '#71717a' }}>
              {t("金额将在提交后原路退回至您的微信支付账户，预计 1-7 个工作日到账。")}
            </Text>
          </View>
        )}

        {/* Membership benefits note (#3402): shared component with H5 */}
        {pType === 'membership' && <MembershipBenefitsCard />}

        {/* 优惠码（#1719 通用化）：所有付款类支付页显示；退款/申诉结果页除外 */}
        {!isRefund && pType !== 'appeal' && !prepayData?.data && (
          <View style={{ backgroundColor: '#fff', margin: 16, borderRadius: 16, padding: 16, boxShadow: '0 1px 2px rgba(0,0,0,0.05)' }}>
            <Text style={{ fontSize: 14, fontWeight: '700', color: '#000', marginBottom: 8 }}>{t("优惠码")}</Text>
            <View style={{ display: 'flex', flexDirection: 'row', alignItems: 'center', gap: 8 }}>
              <Input
                defaultValue={couponCode}
                onInput={e => { couponInputRef.current = e.detail.value; setCouponCode(e.detail.value) }}
                placeholder={t("输入优惠码（选填）")}
                placeholderStyle="color:#a1a1aa;font-size:12px"
                data-testid="payment-coupon-input"
                style={{ flex: 1, height: 38, border: '1px solid #e4e4e7', borderRadius: 10, padding: '8px 12px', fontSize: 13, lineHeight: '20px', boxSizing: 'border-box' }}
              />
              <View
                onClick={applyCoupon}
                style={{ backgroundColor: appliedCoupon ? '#f4f4f5' : '#915F38', borderRadius: 10, padding: '8px 16px' }}
              >
                <Text style={{ color: appliedCoupon ? '#71717a' : '#fff', fontSize: 13, fontWeight: '600' }}>
                  {appliedCoupon ? '已应用' : '应用'}
                </Text>
              </View>
            </View>
            {appliedCoupon && (
              <Text style={{ fontSize: 12, color: '#16a34a', marginTop: 8, display: 'block' }}>{appliedCoupon.hint}</Text>
            )}
            {appliedCoupon && (
              <Row label={t("优惠后金额")} value={`¥${formatCents(Number(couponAmount))}`} bold />
            )}
          </View>
        )}

        {pType === 'rent' && assessmentEnabled && (gate.showEntry || creditBlocked) && (
          <View style={{ margin: '12px 16px', padding: 16, backgroundColor: '#fff', borderRadius: 16 }}>
            <Text style={{ fontSize: 14, fontWeight: 700, display: 'block' }}>{t('微信信用评测')}</Text>
            <Text style={{ fontSize: 12, color: '#71717a', marginTop: 4, display: 'block' }}>
              {gate.reason || t('当前押金档位需要先完成微信信用评测。')}
            </Text>
            <Button
              style={{ margin: '12px 0 0', padding: 0, backgroundColor: '#B98E5F', color: '#fff', borderRadius: 12, height: 48, fontSize: 16, lineHeight: '48px', display: 'flex', alignItems: 'center', justifyContent: 'center' }}
              onClick={() => Taro.navigateTo({ url: '/pages-weapp/credit-assessment/index?order_id=' + pId + '&return_path=' + encodeURIComponent((toWeappRoute(buildPaymentRoute({ orderId: pId, returnPath: paymentReturnPath })) || {}).url || `/pages-weapp/payment/index?type=rent&id=${pId}`) })}
            >
              <Text style={{ color: '#fff', fontWeight: 700 }}>{t('去微信完成评测')}</Text>
            </Button>
          </View>
        )}

        {/* Bottom padding for button */}
        <View style={{ height: 80 + safeBottom }} />
      </ScrollView>

      {/* Pay/Confirm button */}
      {showBottomAction && (
      <View style={{ position: 'fixed', bottom: 0, left: 0, right: 0, backgroundColor: '#fff', borderTop: '1px solid #f4f4f5', padding: 16, paddingBottom: 16 + safeBottom }}>
        {rebindNeeded ? (
          <Button style={btnStyle('#B98E5F')} onClick={doRebind} disabled={rebindBusy}>
            {rebindBusy ? t('处理中...') : t('重新授权微信并完成注册')}
          </Button>
        ) : isRefund ? (
          <View style={{ display: 'flex', flexDirection: 'row', gap: 12 }}>
            <View style={{ flex: 1 }}>
              <Button style={btnStyle('#B98E5F')} onClick={handleRefund}>{t("确认退款 ¥")}{formatCents(Number(refundCashCents))}</Button>
            </View>
          </View>
        ) : pType === 'appeal' ? (
          <Button style={btnStyle('#16a34a')} onClick={() => Taro.redirectTo({ url: `/pages-weapp/order-detail/index?id=${pId}` })}>
            {t("确认，查看订单详情")}
          </Button>
        ) : prepayData?.data ? (
          <View style={{ display: 'flex', flexDirection: 'row', gap: 12 }}>
            <View style={{ flex: 1 }}>
              <Button style={btnStyle(payBlocked ? '#d4d4d8' : '#B98E5F')} onClick={() => { if (!payBlocked) doRealPay() }} disabled={isPaying || payBlocked}>
                {payBlocked ? t('请先完成微信信用评测') : isPaying ? '处理中...' : `微信支付 ${formatMoney(primaryPayCents)}`}
              </Button>
            </View>
          </View>
        ) : (
          <View style={{ display: 'flex', flexDirection: 'row', gap: 12 }}>
            <View style={{ flex: 1 }}>
              <Button style={btnStyle(payBlocked ? '#d4d4d8' : primaryPayCents > 0 ? '#B98E5F' : '#16a34a')} onClick={() => { if (!payBlocked) handlePay(primaryPayCents) }} disabled={isPaying || payBlocked}>
                {payBlocked ? t('请先完成微信信用评测') : isPaying ? '处理中...' : (pType === 'damage' || pType === 'payment_shortfall') ? `发起支付 ${formatMoney(primaryPayCents)}` : `发起支付 ¥${formatCents(Number(cashAmount))}`}
              </Button>
            </View>
          </View>
        )}
      </View>
      )}
    </View>
  )
}

function Button({ children, onClick, style, disabled }) {
  return (
    <View
      onClick={disabled ? undefined : onClick}
      style={{
        width: '100%', padding: '14px 0', borderRadius: 16, fontWeight: '700', fontSize: 15,
        textAlign: 'center', color: '#fff', cursor: 'pointer',
        opacity: disabled ? 0.6 : 1,
        ...style,
      }}
    >
      {children}
    </View>
  )
}

function Row({ label, value, color, bold, valueSize }) {
  return (
    <View style={{ display: 'flex', justifyContent: 'space-between', paddingVertical: 4 }}>
      <Text style={{ fontSize: 13, color: '#71717a' }}>{label}</Text>
      <Text style={{ fontSize: valueSize || 13, fontWeight: bold ? '700' : '500', color: color || '#000' }}>{value}</Text>
    </View>
  )
}

function renderDetailsBlock(details, type, data) {
  // #2096：服务流维修单预付明细（calculate 返回 items + total）
  if (type === 'repair_service') {
    const svcItems = details?.items || []
    // #2115: 必须用 Taro 组件——裸 <div> 在 weapp 不渲染，明细块曾整块静默消失
    return (
      <View>
        {svcItems.map((it, i) => (
          <Row key={i} label={it.label} value={`¥${formatCents(Number(it.amount || 0))}`} />
        ))}
        <Row label={t("合计")} value={`¥${formatCents(Number(details?.total || 0))}`} bold />
      </View>
    )
  }
  if (type === 'membership') {
    // Standard receipt format (#1575): item rows + total.
    const items = details?.items || []
    return (
      <View>
        {items.map((item, i) => (
          <Row key={i} label={item.label} value={`¥${formatCents(Number(item.amount || 0))}`} />
        ))}
        <View style={{ borderTop: '1px solid #f4f4f5', marginTop: 8, paddingTop: 8 }}>
          <Row label={t("合计")} value={`¥${formatCents(items.reduce((s, it) => s + Number(it.amount || 0), 0))}`} bold />
        </View>
      </View>
    )
  }
  if (type === 'rent' && details.pricing_breakdown) {
    let pb
    try { pb = typeof details.pricing_breakdown === 'string' ? JSON.parse(details.pricing_breakdown) : details.pricing_breakdown } catch { pb = null }
    if (pb && pb.tier_segments) {
      return (
        <View>
          <Text style={{ fontSize: 13, fontWeight: '600', color: '#52525b', marginBottom: 4 }}>{t("阶梯定价")}</Text>
          {pb.tier_segments.map((seg, i) => (
            <View key={i} style={{ paddingLeft: 16, paddingRight: 36 }}>
              <Row label={`第${seg.tier}阶 ${seg.days}天`} value={`¥${formatCents(Number(seg.days * seg.rate))}`} valueSize={11} />
              {seg.discount < 1.0 && (
                <Row label={t("  折扣")} value={`-¥${formatCents(Number(seg.days * seg.rate - seg.subtotal))}`} color="#16a34a" valueSize={11} />
              )}
            </View>
          ))}
          <Row label={t("租金小计")} value={`¥${formatCents(Number(pb.total_amount || 0))}`} bold />
          {details.deposit > 0 && <Row label={t("押金")} value={`¥${formatCents(Number(details.deposit))}`} />}
          {details.shipping_fee > 0 && <Row label={t("物流费")} value={`¥${formatCents(Number(details.shipping_fee))}`} />}
        </View>
      )
    }
  }
  if (type === 'repair' || type === 'requote') {
    const oldQ = details.old_quote
    return (
      <View>
        {type === 'requote' && oldQ && (
          <View style={{ opacity: 0.5, marginBottom: 4 }}>
            <Row label={t("原报价（材料费）")} value={`¥${formatCents(Number(oldQ.material_fee || 0))}`} />
            <Row label={t("原报价（服务费）")} value={`¥${formatCents(Number(oldQ.service_fee || 0))}`} />
            <Row label={t("原报价（物流费）")} value={`¥${formatCents(Number(oldQ.logistics_fee || 0))}`} />
            <Row label={t("原报价合计")} value={`¥${formatCents(Number(oldQ.total || 0))}`} bold />
          </View>
        )}
        <Row label={t("材料费")} value={`¥${formatCents(Number(details.material_fee || 0))}`} />
        <Row label={t("服务费")} value={`¥${formatCents(Number(details.service_fee || 0))}`} />
        <Row label={t("物流费")} value={`¥${formatCents(Number(details.logistics_fee || 0))}`} />
        {type === 'requote' && oldQ && (
          <Row label={t("需补付")} value={`+¥${formatCents(Math.max(0, Number(details.total || 0)))}`} bold color="#dc2626" />
        )}
      </View>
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
      <View>
        <Row label={SETTLEMENT_TEXT.labels.actualRent} value={formatMoney(details.rent_subtotal)} color={SETTLEMENT_COLORS.black} />
        <Row label={SETTLEMENT_TEXT.labels.shippingFee} value={formatMoney(details.shipping_fee)} color={SETTLEMENT_COLORS.black} />
        <Row label={SETTLEMENT_TEXT.labels.damageFee} value={formatMoney(details.damage_amount)} color={SETTLEMENT_COLORS.red} />
        <Text style={{ fontSize: 12, color: '#a1a1aa', fontWeight: '700', marginTop: 8, marginBottom: 4, display: 'block' }}>{SETTLEMENT_TEXT.split.points}</Text>
        <Row label={SETTLEMENT_TEXT.labels.splitPointsUsed} value={formatPoints(pointsUsed)} color={pointsUsed > 0 ? SETTLEMENT_COLORS.black : SETTLEMENT_COLORS.gray} />
        <Row label={SETTLEMENT_TEXT.labels.splitPointsConsumed} value={formatPointFace(pointsConsumed, pointsConsumedCents)} color={pointsConsumed > 0 ? SETTLEMENT_COLORS.black : SETTLEMENT_COLORS.gray} />
        <Row label={SETTLEMENT_TEXT.labels.splitPointsRefund} value={formatPointFace(pointsRefund, pointsRefundCents)} color={pointsRefund > 0 ? SETTLEMENT_COLORS.green : SETTLEMENT_COLORS.gray} />
        <Text style={{ fontSize: 12, color: '#a1a1aa', fontWeight: '700', marginTop: 8, marginBottom: 4, display: 'block' }}>{SETTLEMENT_TEXT.split.cash}</Text>
        <Row label={SETTLEMENT_TEXT.labels.cashCollected} value={formatMoney(paidCents)} color={paidCents > 0 ? SETTLEMENT_COLORS.black : SETTLEMENT_COLORS.gray} />
        {direction.key === 'shortfall' && (
          <Row label={direction.label} value={formatMoney(details.pay_amount)} color={direction.color} bold />
        )}
        {direction.key === 'refund' && (
          <Row label={direction.label} value={formatMoney(details.refund_amount)} color={direction.color} bold />
        )}
        {direction.key === 'none' && (
          <Text style={{ color: direction.color, fontSize: 13, display: 'block', padding: '4px 0' }}>{direction.label}</Text>
        )}
      </View>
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
      <View>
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
        <Text style={{ fontSize: 12, color: '#a1a1aa', fontWeight: '700', marginTop: 8, marginBottom: 4, display: 'block' }}>{SETTLEMENT_TEXT.split.points}</Text>
        <Row label={SETTLEMENT_TEXT.labels.splitPointsUsed} value={formatPoints(split.points.used)} color={split.points.used > 0 ? SETTLEMENT_COLORS.black : SETTLEMENT_COLORS.gray} />
        <Row label={SETTLEMENT_TEXT.labels.splitPointsConsumed} value={formatPointFace(split.points.consumed, split.points.consumedCents)} color={split.points.consumed > 0 ? SETTLEMENT_COLORS.black : SETTLEMENT_COLORS.gray} />
        <Row label={SETTLEMENT_TEXT.labels.splitPointsRefund} value={formatPointFace(split.points.refund, split.points.refundCents)} color={split.points.refund > 0 ? SETTLEMENT_COLORS.green : SETTLEMENT_COLORS.gray} />
        <Text style={{ fontSize: 12, color: '#a1a1aa', fontWeight: '700', marginTop: 8, marginBottom: 4, display: 'block' }}>{SETTLEMENT_TEXT.split.cash}</Text>
        <Row label={SETTLEMENT_TEXT.labels.cashCollected} value={formatMoney(split.cash.collectedCents)} color={split.cash.collectedCents > 0 ? SETTLEMENT_COLORS.black : SETTLEMENT_COLORS.gray} />
        {direction.key === 'shortfall' && (
          <>
            <Row label={direction.label} value={formatMoney(split.cash.shortfallCents)} color={direction.color} bold />
            {shortfallRows.map((row) => (
              <Row key={row.key} label={`  ${row.label}`} value={formatMoney(row.cents)} color={SETTLEMENT_COLORS.red} valueSize={12} />
            ))}
          </>
        )}
        {direction.key === 'refund' && (
          <Row label={direction.label} value={formatMoney(split.cash.refundableCents)} color={direction.color} bold />
        )}
        {direction.key === 'none' && (
          <Text style={{ color: direction.color, fontSize: 13, display: 'block', padding: '4px 0' }}>{direction.label}</Text>
        )}
      </View>
    )
  }
  if (type === 'renewal') {
    // 续期支付明细：续期天数 + 续期费 + 合计（服务端 calculate 返回，分契约）。
    const days = Number(details.days || 0)
    return (
      <View>
        <Row label={t("续期天数")} value={`${days} 天`} />
        <Row label={t("续期费")} value={`¥${formatCents(Number(details.renewal_cost || 0))}`} />
        <View style={{ borderTop: '1px solid #f4f4f5', paddingTop: 8, marginTop: 4 }}>
          <Row label={t("合计")} value={`¥${formatCents(Number(details.total || 0))}`} bold />
        </View>
      </View>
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
      <View>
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
        <Text style={{ fontSize: 12, color: '#a1a1aa', fontWeight: '700', marginTop: 8, marginBottom: 4, display: 'block' }}>{SETTLEMENT_TEXT.split.points}</Text>
        {pointsConsumed > 0 && (
          <Row label={SETTLEMENT_TEXT.labels.pointsUsed} value={formatPointFace(pointsConsumed, pointsConsumed * 100)} color={SETTLEMENT_COLORS.black} />
        )}
        {pointsRefund > 0 && (
          <Row label={SETTLEMENT_TEXT.labels.splitPointsRefund} value={formatPointFace(pointsRefund, pointsRefund * 100)} color={SETTLEMENT_COLORS.green} />
        )}
        <Text style={{ fontSize: 12, color: '#a1a1aa', fontWeight: '700', marginTop: 8, marginBottom: 4, display: 'block' }}>{SETTLEMENT_TEXT.split.cash}</Text>
        <Row label={SETTLEMENT_TEXT.labels.cashCollected} value={formatMoney(cashPaidCents)} color={cashPaidCents > 0 ? SETTLEMENT_COLORS.black : SETTLEMENT_COLORS.gray} />
        <View style={{ borderTop: '1px solid #f4f4f5', paddingTop: 8, marginTop: 4 }}>
          <Row label={SETTLEMENT_TEXT.labels.shortfallDue} value={formatMoney(shortfallCents)} bold color={SETTLEMENT_COLORS.red} />
        </View>
      </View>
    )
  }
  return null
}

function renderRefundBlock(details, pType) {
  const d = details || {}
  if (pType === 'deposit-refund') {
    const depositCents = Number(d.deposit ?? 0)
    return (
      <View>
        <Text style={{ fontSize: 12, color: '#a1a1aa', fontWeight: '700', marginTop: 8, marginBottom: 4, display: 'block' }}>{SETTLEMENT_TEXT.split.cash}</Text>
        <Row label={SETTLEMENT_TEXT.labels.deposit} value={formatMoney(depositCents)} color={depositCents > 0 ? SETTLEMENT_COLORS.black : SETTLEMENT_COLORS.gray} />
        {depositCents > 0 && (
          <Row label={SETTLEMENT_TEXT.labels.cashRefund} value={formatMoney(depositCents)} color={SETTLEMENT_COLORS.green} bold />
        )}
        {d.refunded && (
          <Text style={{ color: SETTLEMENT_COLORS.green, fontSize: 13, display: 'block', padding: '4px 0' }}>{SETTLEMENT_TEXT.labels.refunded}</Text>
        )}
      </View>
    )
  }
  const cashRefund = Number(d.cash_refundable || 0)
  const pointsRefund = Number(d.points_refunded || 0)
  const pointsRefundCents = d.points_refunded_cents != null ? Number(d.points_refunded_cents) : pointsRefund * 100
  const cashPaid = Number(d.cash_paid || 0)
  const prepaidUsed = Number(d.prepaid_used || 0)
  const giftUsed = Number(d.gift_used || 0)
  return (
    <View>
      {d.cancel_refund && (
        <>
          <Text style={{ fontSize: 12, color: '#a1a1aa', fontWeight: '700', marginTop: 8, marginBottom: 4, display: 'block' }}>{t("原支付明细")}</Text>
          {cashPaid > 0 && <Row label={SETTLEMENT_TEXT.labels.cashPaid} value={formatMoney(cashPaid)} color={SETTLEMENT_COLORS.black} />}
          {prepaidUsed > 0 && <Row label={SETTLEMENT_TEXT.labels.prepaidPoints} value={formatMoney(prepaidUsed)} color={SETTLEMENT_COLORS.black} />}
          {giftUsed > 0 && <Row label={t("赠点")} value={formatMoney(giftUsed)} color={SETTLEMENT_COLORS.black} />}
        </>
      )}
      {cashRefund > 0 && (
        <>
          <Text style={{ fontSize: 12, color: '#a1a1aa', fontWeight: '700', marginTop: 8, marginBottom: 4, display: 'block' }}>{SETTLEMENT_TEXT.split.cash}</Text>
          <Row label={SETTLEMENT_TEXT.labels.cashRefund} value={formatMoney(cashRefund)} color={SETTLEMENT_COLORS.green} bold />
        </>
      )}
      {pointsRefund > 0 && (
        <>
          <Text style={{ fontSize: 12, color: '#a1a1aa', fontWeight: '700', marginTop: 8, marginBottom: 4, display: 'block' }}>{SETTLEMENT_TEXT.split.points}</Text>
          <Row label={SETTLEMENT_TEXT.labels.splitPointsRefund} value={formatPointFace(pointsRefund, pointsRefundCents)} color={SETTLEMENT_COLORS.green} bold />
        </>
      )}
    </View>
  )
}

function btnStyle(bgColor) {
  return { width: '100%', padding: '14px 0', borderRadius: 16, fontWeight: '700', fontSize: 15, textAlign: 'center', color: '#fff', backgroundColor: bgColor, cursor: 'pointer' }
}
