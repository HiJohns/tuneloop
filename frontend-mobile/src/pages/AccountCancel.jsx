import { useEffect, useRef, useState } from 'react'
import Taro from '@tarojs/taro'
import { useNavigate } from 'react-router-dom'
import { View, Text, Input, ScrollView, Button } from '@tarojs/components'
import { api } from '../services/api'
import { env, dialog, navigation, storage, session, getInputValue } from '../platform'
import H5PageHeader from '../components/H5PageHeader'
import { primaryButtonStyle } from '../utils/buttonStyles.mjs'
import { formatCents } from '../utils/money'

// #3169 S2 / #3614：我的 → 设置 → 注销账号（独立确认页，H5 + weapp 同源）。
//
// 契约（S1 #3168 + #3614 Owner Decision）：
//   * POST /api/user/account/cancel（application userOptionalAuth）：请求默认 `{}`；
//     `confirm_text` / `password` 均可选（旧客户端兼容；非空错误仍 40002/40923）；
//     200/20000 成功；409/40921 进行中订单；409/40922 未结清账单；
//     409/40923 密码不正确；429/42900 凭据频控；423/42300 IAM 锁定；
//     409/40924 IAM 拒绝终止（不可重试）；403/40303 员工账户；
//     502|500/50000 服务端失败（可重试）。
//   * 页面不展示确认输入框；只读展示 `GET /api/users/me` 的手机号（脱敏）或账号标识
//     与确认文案（只展示、不提交、不参与后端定位，注销目标始终取 JWT iam_sub）。
//   * H5 保留可选登录密码框；weapp 不显示密码框（docs/cases/h5-weapp-differences.md A34）。
//
// 设计裁定见 Accepted Plan：D1 无独立结果页（toast + 回首页）；D9 42900/42300 用倒计时
// 禁用而非按密码错误处理。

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
  deposit_refunding: '结算处理中',
  damage_appealing: '定损申诉',
  pending_damage_response: '待回应定损',
}

const BILL_TYPE_LABELS = {
  payment_shortfall: '欠款',
  overdue_order: '逾期未还',
  settlement_refund: '退款待处理',
}

const BILL_STATUS_LABELS = {
  pending: '待处理',
  expired: '已逾期',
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

// 手机号脱敏只读展示：#3614 约定 11 位手机号展示为 138****8926（首 3 尾 4）。
function maskPhone(raw) {
  const phone = String(raw || '').trim()
  if (!phone) return ''
  if (/^\d{11}$/.test(phone)) return `${phone.slice(0, 3)}****${phone.slice(-4)}`
  if (phone.length >= 4) return `${phone.slice(0, 2)}****${phone.slice(-2)}`
  return ''
}

function pickAccountIdentifier(data) {
  for (const key of ['email', 'username', 'name', 'id']) {
    const value = data && data[key]
    if (typeof value === 'string' && value.trim()) return value.trim()
  }
  return ''
}

export default function AccountCancel() {
  const navigate = useNavigate()

  const [password, setPassword] = useState('')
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
  // 只读账号展示：GET /api/users/me 的 phone（脱敏）或账号标识；失败/无手机号不阻断注销。
  const [accountInfo, setAccountInfo] = useState({ loading: true, maskedPhone: '', identifier: '' })
  const homeRedirectTimer = useRef(null)
  // #3693：二次确认并发守卫（弹窗挂起期间连点只弹一次）。
  const confirmingRef = useRef(false)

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

  // 只读展示当前账号：手机号只展示、不提交、不参与后端定位（注销目标始终取 JWT iam_sub）。
  useEffect(() => {
    let alive = true
    api.get('/users/me')
      .then((res) => {
        if (!alive) return
        const payload = res && !Array.isArray(res) && res.code === 20000
          && res.data && typeof res.data === 'object' && !Array.isArray(res.data)
          ? res.data
          : {}
        setAccountInfo({
          loading: false,
          maskedPhone: maskPhone(payload.phone),
          identifier: pickAccountIdentifier(payload),
        })
      })
      .catch(() => {
        if (!alive) return
        setAccountInfo({ loading: false, maskedPhone: '', identifier: '' })
      })
    return () => { alive = false }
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
      // 防御性：页面已不再发送 confirm_text；服务端非空不匹配错误落顶部区。
      setFormError(message || '注销失败，请稍后再试')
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
      const msg = message || '注销确认失败，请重新输入密码'
      if (env.isMiniProgram) {
        // weapp 无密码框：防御性映射到顶部错误区。
        setFormError(msg)
      } else {
        setPasswordError(msg)
      }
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
    if (submitting || terminal || cooldown > 0 || confirmingRef.current) return

    // #3693：点击提交先经平台 dialog.confirm 二次确认；仅严格 true 视为确认，
    // 取消/关闭不发请求且保留表单；弹窗异常显式报错、零请求。
    confirmingRef.current = true
    let confirmed = false
    try {
      confirmed = (await dialog.confirm(
        '注销后账户立即进入删除状态且不可恢复，确定要注销账号吗？',
        { title: '确认注销账号', confirmText: '确认注销', cancelText: '取消' },
      )) === true
    } catch (err) {
      setFormError('确认对话框打开失败，请重试')
      return
    } finally {
      confirmingRef.current = false
    }
    if (!confirmed) return

    resetFeedback()

    // #3614：无确认输入；body 只包含可选 password（仅 H5 非空时携带），
    // 绝不包含 phone / account / confirm_text。
    const body = {}
    if (!env.isMiniProgram && password !== '') body.password = password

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

  const displayIdentifier = accountInfo.identifier || '当前登录账号'
  const accountDisplay = accountInfo.loading
    ? '正在获取当前账号...'
    : (accountInfo.maskedPhone || displayIdentifier)
  let confirmHint = '正在获取当前账号...'
  if (!accountInfo.loading) {
    if (accountInfo.maskedPhone) {
      confirmHint = `将注销手机号 ${accountInfo.maskedPhone} 绑定的账号，注销后不可恢复`
    } else if (accountInfo.identifier) {
      confirmHint = `未获取到手机号，将注销当前登录账号 ${accountInfo.identifier}，注销后不可恢复`
    } else {
      confirmHint = '未获取到手机号，将注销当前登录账号，注销后不可恢复'
    }
  }

  return (
    <View style={{ minHeight: '100vh', backgroundColor: '#FDFBF7' }}>
      <H5PageHeader title="注销账号" onBack={() => navigation.safeBack('/membership')} />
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
          <Text className="text-base font-bold text-zinc-800">当前账号</Text>
          <View className="mt-3">
            <Text
              className="text-sm text-zinc-800"
              data-testid="account-cancel-readonly-account"
            >
              {accountDisplay}
            </Text>
          </View>
          <View className="mt-2">
            <Text
              className="text-sm text-zinc-500"
              data-testid="account-cancel-confirm-hint"
            >
              {confirmHint}
            </Text>
          </View>

          {!env.isMiniProgram ? (
            <>
              <View className="mt-4">
                <Text
                  className="text-base font-bold text-zinc-800"
                  data-testid="account-cancel-password-label"
                >
                  登录密码
                </Text>
              </View>
              <View className="mt-3">
                <Input
                  className="w-full border border-zinc-200 rounded-xl text-sm text-zinc-800"
                  style={{ width: '100%', height: 48, paddingLeft: 12, paddingRight: 12, boxSizing: 'border-box' }}
                  type="password"
                  value={password}
                  placeholder="登录密码（微信登录账户可留空）"
                  onInput={(e) => setPassword(getInputValue(e))}
                  data-testid="account-cancel-password-input"
                />
              </View>
              {passwordError ? (
                <View className="mt-2" data-testid="account-cancel-password-error-block">
                  <Text className="text-sm" style={{ color: '#ef4444' }} data-testid="account-cancel-password-error">
                    {passwordError}
                  </Text>
                </View>
              ) : null}
            </>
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
