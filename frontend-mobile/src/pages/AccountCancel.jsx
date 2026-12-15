import { useEffect, useRef, useState } from 'react'
import Taro from '@tarojs/taro'
import { useNavigate } from 'react-router-dom'
import { View, Text, Input, ScrollView, Button } from '@tarojs/components'
import { api } from '../services/api'
import { env, dialog, navigation, storage, session, getInputValue } from '../platform'
import { primaryButtonStyle } from '../utils/buttonStyles.mjs'
import { formatCents } from '../utils/money'

// #3169 S2：我的 → 设置 → 注销账号（独立二次确认页，H5 + weapp 同源）。
//
// 契约（S1 #3168，已合入）：POST /api/user/account/cancel（userOptionalAuth）
//   请求 { confirm_text: '注销账号', password?: string }
//   200/20000 成功；400/40002 confirm_text 或 password 缺失；409/40921 进行中订单；
//   409/40922 未结清账单；409/40923 密码不正确；429/42900 凭据频控；
//   423/42300 IAM 锁定；409/40924 IAM 拒绝终止（不可重试）；403/40303 员工账户；
//   502|500/50000 服务端失败（可重试）。
//
// 设计裁定见 Accepted Plan：D1 无独立结果页（toast + 回首页）；D2 密码框恒定可选
// （密码必填条件 = 无微信绑定，服务端 ResolveUserOpenid 判定，前端不可预知）；
// D9 42900/42300 用倒计时禁用而非按密码错误处理。

const CONFIRM_TEXT = '注销账号'

const NOTICE_ITEMS = [
  '注销后账户立即进入删除状态，且不可恢复',
  '历史订单与发票记录保留，并归属原账户',
  '账户余额、乐币与会员等级不随注销继承',
  '微信绑定将解绑，可用同一手机号重新注册',
]

// 40921 的 status 是原始枚举值，必须映射为中文再渲染（计划 R4）。
const ORDER_STATUS_LABELS = {
  reserved: '未支付',
  paid: '待发货',
  pending_shipment: '待发货',
  in_transit: '运输中',
  shipped: '已发货',
  in_lease: '租赁中',
  returning: '归还中',
  returned: '已归还',
  deposit_refunding: '押金退款中',
  damage_appealing: '定损申诉',
  pending_damage_response: '待回应定损',
}

const BILL_TYPE_LABELS = {
  payment_shortfall: '欠款',
  settlement_refund: '退款待处理',
}

const BILL_STATUS_LABELS = {
  pending: '待处理',
}

// 主动注销复用既有退出登录的会话键集合（Profile.jsx），另加权限缓存；
// 不复用 degradeToGuest()（它会写 guest_degradation / logged_out_due_expiry，
// 把主动注销误报成会话失效）。
const SESSION_STORAGE_KEYS = [
  'token',
  'token_expiry',
  'refresh_token',
  'login_contexts',
  'login_context',
  'user_sys_perm',
  'user_cus_perm',
  'user_cus_perm_ext',
]

const SESSION_SESSION_KEYS = ['token', 'wx_accounts_prefetched']

const DEFAULT_COOLDOWN_SECONDS = 60

function orderStatusLabel(status) {
  if (!status) return ''
  return ORDER_STATUS_LABELS[status] || status
}

function billTypeLabel(type) {
  if (!type) return ''
  return BILL_TYPE_LABELS[type] || type
}

function billStatusLabel(status) {
  if (!status) return ''
  return BILL_STATUS_LABELS[status] || status
}

function cooldownSeconds(data) {
  const seconds = Number(data && data.retry_after_seconds)
  return Number.isFinite(seconds) && seconds >= 1 ? seconds : DEFAULT_COOLDOWN_SECONDS
}

function clearSession() {
  SESSION_STORAGE_KEYS.forEach((key) => storage.removeItem(key))
  SESSION_SESSION_KEYS.forEach((key) => session.removeItem(key))
}

export default function AccountCancel() {
  const navigate = useNavigate()

  const [confirmText, setConfirmText] = useState('')
  const [password, setPassword] = useState('')
  const [confirmError, setConfirmError] = useState('')
  const [passwordError, setPasswordError] = useState('')
  const [formError, setFormError] = useState('')
  const [orders, setOrders] = useState([])
  const [bills, setBills] = useState([])
  const [submitting, setSubmitting] = useState(false)
  // 终态（40924 / 40303）：不可重试，按钮保持禁用。
  const [terminal, setTerminal] = useState(false)
  const [cooldown, setCooldown] = useState(0)
  // 42900 / 42300 的等待文案必须在倒计时内实时刷新，归零后清除（#3169 fixreview）。
  const [cooldownKind, setCooldownKind] = useState('')
  const homeRedirectTimer = useRef(null)

  // 42900 / 42300 倒计时：只在「无冷却 ↔ 有冷却」切换时重建定时器，归零即清。
  const counting = cooldown > 0
  useEffect(() => {
    if (!counting) return undefined
    const timer = setInterval(() => {
      setCooldown((prev) => (prev <= 1 ? 0 : prev - 1))
    }, 1000)
    return () => clearInterval(timer)
  }, [counting])

  useEffect(() => () => {
    if (homeRedirectTimer.current) clearTimeout(homeRedirectTimer.current)
  }, [])

  // 跨端导航：两端页面名不同，禁止裸短路径（#1665 weapp 前缀错位静默失败）。
  const goOrders = () => {
    if (env.isMiniProgram) {
      Taro.navigateTo({ url: '/pages-weapp/my-leases/index' })
      return
    }
    navigate('/my-leases')
  }

  // H5 已注册的路由是 `/order/:id`（App-H5.jsx；MyLeases/Payment 等 5 处同形），
  // 没有 `/order` 查询态路由——计划 §D2.6 的 `/order?id=` 会落到未匹配路由。
  // 未匹配会让「去处理账单」静默跳空白页，故 H5 走既有路径形式。
  const goBillDetail = (orderId) => {
    if (!orderId) {
      goOrders()
      return
    }
    if (env.isMiniProgram) {
      Taro.navigateTo({ url: `/pages-weapp/order-detail/index?id=${encodeURIComponent(orderId)}` })
      return
    }
    navigate(`/order/${encodeURIComponent(orderId)}`)
  }

  const resetFeedback = () => {
    setConfirmError('')
    setPasswordError('')
    setFormError('')
    setCooldownKind('')
    setOrders([])
    setBills([])
  }

  const applyError = (err) => {
    const code = Number(err && err.code)
    const data = (err && err.data) || {}
    const message = (err && err.message) || ''

    if (code === 40002) {
      // 服务端口径：confirm_text 不匹配落在确认框下；缺密码落在密码框下。
      if (message.includes('密码')) {
        setPasswordError(message || '请输入登录密码以确认注销')
      } else {
        setConfirmError(message || '请输入「注销账号」以确认')
      }
      return
    }
    if (code === 40921) {
      setOrders(Array.isArray(data.orders) ? data.orders : [])
      setFormError('存在进行中的订单，暂时无法注销')
      return
    }
    if (code === 40922) {
      setBills(Array.isArray(data.items) ? data.items : [])
      setFormError('存在未结清的账单，暂时无法注销')
      return
    }
    if (code === 40923) {
      setPasswordError(message || '注销确认失败，请重新输入密码')
      return
    }
    if (code === 42900) {
      setCooldown(cooldownSeconds(data))
      setCooldownKind('throttle')
      return
    }
    if (code === 42300) {
      setCooldown(cooldownSeconds(data))
      setCooldownKind('locked')
      return
    }
    if (code === 40924) {
      setTerminal(true)
      setFormError('注销需要人工协助，请联系客服处理')
      return
    }
    if (code === 40303) {
      setTerminal(true)
      setFormError(message || '员工账户不支持自助注销，请联系管理员处理')
      return
    }
    setFormError(message || '注销失败，请稍后再试')
  }

  const handleSubmit = async () => {
    if (submitting || terminal || cooldown > 0) return

    resetFeedback()

    const trimmed = confirmText.trim()
    if (trimmed !== CONFIRM_TEXT) {
      setConfirmError('请输入「注销账号」以确认')
      return
    }

    const body = { confirm_text: trimmed }
    // 微信直登账户无密码；password 只在用户填写时提交（服务端 40002 兜底）。
    if (password) body.password = password

    setSubmitting(true)
    try {
      const res = await api.post('/user/account/cancel', body)
      if (Array.isArray(res)) {
        // request() 对 401 + 40104 返回 []（不抛错）。
        setFormError('登录状态已失效，请重新登录')
        return
      }
      if (res && res.code === 20000) {
        clearSession()
        dialog.toast('账号已注销')
        // H5 的 resetToHome 是整页跳转，会立即卸载当前页并吞掉 DialogHost toast；
        // 与 FaceVerify 既有做法一致，先让 toast 可见再回首页。
        homeRedirectTimer.current = setTimeout(() => {
          navigation.resetToHome()
        }, 800)
        return
      }
      setFormError('注销失败，请稍后再试')
    } catch (err) {
      applyError(err)
    } finally {
      setSubmitting(false)
    }
  }

  const submitDisabled = submitting || terminal || cooldown > 0
  const cooldownMessage = cooldown > 0
    ? (cooldownKind === 'locked'
        ? `账号已锁定，请在 ${cooldown} 秒后重试`
        : `操作过于频繁，请稍后再试（剩余 ${cooldown} 秒）`)
    : ''
  const formMessage = cooldownMessage || formError

  return (
    <View style={{ minHeight: '100vh', backgroundColor: '#FDFBF7' }}>
      <ScrollView style={{ width: '100%' }}>
        <View className="mx-4 mt-3 bg-white rounded-2xl shadow-sm p-4" data-testid="account-cancel-notice">
          <Text className="text-base font-bold text-zinc-800">注销前请确认</Text>
          {NOTICE_ITEMS.map((item) => (
            <View key={item} className="flex items-start gap-2 mt-3">
              <Text className="text-sm text-zinc-400">·</Text>
              <Text className="text-sm text-zinc-600">{item}</Text>
            </View>
          ))}
        </View>

        <View className="mx-4 mt-3 bg-white rounded-2xl shadow-sm p-4">
          <Text className="text-base font-bold text-zinc-800">请输入「注销账号」以确认</Text>
          <View className="mt-3 border border-zinc-200 rounded-xl p-3">
            <Input
              className="text-sm text-zinc-800"
              value={confirmText}
              placeholder="请输入「注销账号」以确认"
              onInput={(e) => setConfirmText(getInputValue(e))}
              data-testid="account-cancel-confirm-input"
            />
          </View>
          {confirmError ? (
            <Text className="text-sm mt-2" style={{ color: '#ef4444' }} data-testid="account-cancel-confirm-error">
              {confirmError}
            </Text>
          ) : null}

          <Text className="text-base font-bold text-zinc-800 mt-4">登录密码</Text>
          <View className="mt-3 border border-zinc-200 rounded-xl p-3">
            <Input
              className="text-sm text-zinc-800"
              // weapp 用 `password` 布尔属性遮罩；H5（taro-shim → 原生 input）用 type="password"，
              // 否则密码明文可见（A15 平台层分支，两端用户可见结果等价）。
              {...(env.isMiniProgram ? { password: true } : { type: 'password' })}
              value={password}
              placeholder="登录密码（微信登录账户可留空）"
              onInput={(e) => setPassword(getInputValue(e))}
              data-testid="account-cancel-password-input"
            />
          </View>
          {passwordError ? (
            <Text className="text-sm mt-2" style={{ color: '#ef4444' }} data-testid="account-cancel-password-error">
              {passwordError}
            </Text>
          ) : null}
        </View>

        {formMessage ? (
          <View className="mx-4 mt-3 bg-white rounded-2xl shadow-sm p-4" data-testid="account-cancel-error">
            <Text className="text-sm" style={{ color: '#ef4444' }}>{formMessage}</Text>
          </View>
        ) : null}

        {orders.length > 0 ? (
          <View className="mx-4 mt-3 bg-white rounded-2xl shadow-sm p-4" data-testid="account-cancel-blocking-order">
            {orders.map((order, index) => (
              <View key={order.id || order.order_no || index} className="flex justify-between items-center py-2">
                <Text className="text-sm text-zinc-700">{order.order_no}</Text>
                <Text className="text-sm text-zinc-500">{orderStatusLabel(order.status)}</Text>
              </View>
            ))}
            <Button
              style={{ ...primaryButtonStyle(), marginTop: 12 }}
              onClick={goOrders}
              data-testid="account-cancel-go-orders"
            >
              去处理订单
            </Button>
          </View>
        ) : null}

        {bills.length > 0 ? (
          <View className="mx-4 mt-3 bg-white rounded-2xl shadow-sm p-4" data-testid="account-cancel-blocking-bill">
            {bills.map((bill, index) => (
              <View key={`${bill.order_id || 'bill'}-${index}`} className="flex justify-between items-center py-2">
                <Text className="text-sm text-zinc-700">
                  {`${billTypeLabel(bill.type)} ¥${formatCents(bill.amount)} ${billStatusLabel(bill.status)}`}
                </Text>
              </View>
            ))}
            <Button
              style={{ ...primaryButtonStyle(), marginTop: 12 }}
              onClick={() => goBillDetail(bills[0] && bills[0].order_id)}
              data-testid="account-cancel-go-bills"
            >
              去处理账单
            </Button>
          </View>
        ) : null}

        <View className="mx-4 mt-4 mb-8">
          <Button
            style={primaryButtonStyle()}
            disabled={submitDisabled}
            onClick={handleSubmit}
            data-testid="account-cancel-submit"
          >
            {submitting ? '处理中...' : '注销账号'}
          </Button>
        </View>
      </ScrollView>
    </View>
  )
}
