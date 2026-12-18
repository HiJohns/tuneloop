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
// 契约（S1 #3168 + #3615）：POST /api/user/account/cancel（userOptionalAuth）
//   请求 { confirm_text: '注销账号' }（#3615：注销不再要求输入登录密码；
//   页面不展示密码框、不提交 password，旧客户端可选 password 由服务端兼容）
//   200/20000 成功；400/40002 confirm_text 缺失或不匹配；409/40921 进行中订单；
//   409/40922 未结清账单；409/40924 IAM 拒绝终止（不可重试）；403/40303 员工账户；
//   502|500/50000 服务端失败（可重试）。
//
// 设计裁定见 Accepted Plan：D1 无独立结果页（toast + 回首页）；
// D2 页面只保留逐字确认输入，密码输入框/频控/锁定倒计时已移除（#3615）。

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

function clearSession() {
  SESSION_STORAGE_KEYS.forEach((key) => storage.removeItem(key))
  SESSION_SESSION_KEYS.forEach((key) => session.removeItem(key))
}

export default function AccountCancel() {
  const navigate = useNavigate()

  const [confirmText, setConfirmText] = useState('')
  const [confirmError, setConfirmError] = useState('')
  const [formError, setFormError] = useState('')
  const [orders, setOrders] = useState([])
  const [bills, setBills] = useState([])
  const [submitting, setSubmitting] = useState(false)
  // 终态（40924 / 40303）：不可重试，按钮保持禁用。
  const [terminal, setTerminal] = useState(false)
  const homeRedirectTimer = useRef(null)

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
    setFormError('')
    setOrders([])
    setBills([])
  }

  const applyError = (err) => {
    const code = Number(err && err.code)
    const data = (err && err.data) || {}
    const message = (err && err.message) || ''

    if (code === 40002) {
      setConfirmError(message || '请输入「注销账号」以确认')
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
    if (submitting || terminal) return

    resetFeedback()

    const trimmed = confirmText.trim()
    if (trimmed !== CONFIRM_TEXT) {
      setConfirmError('请输入「注销账号」以确认')
      return
    }

    const body = { confirm_text: trimmed }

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

  const submitDisabled = submitting || terminal
  const formMessage = formError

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
