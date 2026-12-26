import { useState, useEffect } from 'react'
import { useNavigate, useSearchParams } from 'react-router-dom'
import Taro from '@tarojs/taro'
import { notificationApi, appealsApi } from '../services/api'
import { dialog, env, eventBus } from '../platform'
import { formatBeijingDateTimeShort } from '../utils/format'
import { ArrowLeft, Bell } from 'lucide-react'
import { View, Text, Button, Textarea } from '@tarojs/components'
import {
  SETTLEMENT_TEXT,
  SETTLEMENT_COLORS,
  formatMoney,
  formatPoints,
  formatPointFace,
  netCashDirectionLabel,
} from '../utils/settlementPresentation.mjs'

const typeConfig = {
  damage: { bg: 'bg-red-100', text: 'text-red-600', label: '定损通知' },
  appeal: { bg: 'bg-orange-100', text: 'text-orange-600', label: '申诉通知' },
  refund: { bg: 'bg-green-100', text: 'text-green-600', label: '退款通知' },
  payment: { bg: 'bg-blue-100', text: 'text-blue-600', label: '支付通知' },
  order: { bg: 'bg-gray-100', text: 'text-gray-600', label: '系统通知' },
  invoice: { bg: 'bg-purple-100', text: 'text-purple-600', label: '发票通知' },
  repair: { bg: 'bg-amber-100', text: 'text-amber-600', label: '维修通知' }, // #2090
}

// 结算明细行（payment_shortfall 通知等结构化展示）。#1838 补漏：41c1ea92
// 引入 <Row> 用法但未定义/导入 → ReferenceError: Row is not defined。
function Row({ label, value, color, bold }) {
  return (
    <View className="flex justify-between items-center py-1">
      <Text className="text-xs text-zinc-500">{label}</Text>
      <Text className={`text-xs ${bold ? 'font-bold' : ''}`} style={{ color: color || '#18181b' }}>{value}</Text>
    </View>
  )
}

export default function MessageDetail() {
  const [searchParams] = useSearchParams()
  const navigate = useNavigate()
  const id = searchParams.get('id') || ''
  const [notification, setNotification] = useState(null)
  const [ref, setRef] = useState(null)
  const [loading, setLoading] = useState(true)
  const [appealModalVisible, setAppealModalVisible] = useState(false)
  const [appealReason, setAppealReason] = useState('')
  const [accepting, setAccepting] = useState(false)

  useEffect(() => {
    const fetchDetail = async () => {
      try {
        const resp = await notificationApi.detail(id)
        const data = resp?.data
        if (data) {
          setNotification(data.notification)
          setRef(data.ref || null)

          if (data.notification.status === 'unread') {
            await notificationApi.markRead(id)
            eventBus.emit('unreadSync') // #2135：打开详情即已读 → 同步未读角标
          }
        }
      } catch (err) {
        console.error('Failed to fetch notification detail:', err)
      }
      setLoading(false)
    }
    fetchDetail()
  }, [id])

  const parseActionData = () => {
    if (!notification?.action_data) return {}
    if (typeof notification.action_data === 'object') return notification.action_data
    try { return JSON.parse(notification.action_data) } catch { return {} }
  }

  const actionData = parseActionData()
  const damageReport = ref?.damage_report
  const order = ref?.order

  // #3748：只读 ref.damage 分账户字段；现金方向唯一由 net_cash_direction 决定。
  const damagePreview = ref?.damage || order?.damage || null
  const damageAmount = Number(damagePreview?.damage_amount ?? actionData.damage_amount ?? damageReport?.damage_amount ?? 0)
  const deposit = actionData.deposit || order?.deposit || 0
  const shortfall = Number(damagePreview?.shortfall ?? 0)
  const refund = Number(damagePreview?.refund ?? 0)
  const actualRent = Number(damagePreview?.actual_rent_amount ?? 0)
  const damageShipping = Number(damagePreview?.shipping_fee ?? 0)
  const damagePayableTotal = Number(damagePreview?.payable_total ?? 0)
  const damagePaidTotal = Number(damagePreview?.paid_total ?? 0)
  const damagePointsUsed = Number(damagePreview?.points_used ?? 0)
  const damagePointsConsumed = Number(damagePreview?.points_consumed ?? 0)
  const damagePointsConsumedCents = damagePreview?.points_consumed_cents != null
    ? Number(damagePreview.points_consumed_cents)
    : damagePointsConsumed * 100
  const damagePointsRefund = Number(damagePreview?.points_refund ?? 0)
  const damagePointsRefundCents = damagePreview?.points_refund_cents != null
    ? Number(damagePreview.points_refund_cents)
    : damagePointsRefund * 100
  const cashDirection = netCashDirectionLabel(
    damagePreview?.net_cash_direction || actionData.net_cash_direction || ref?.net_cash_direction || 'none'
  ) || netCashDirectionLabel('none')
  // #3602：支付按钮金额优先 action_data.pay_amount（分）→ damage.shortfall（分）。
  const rawPayAmount = actionData.pay_amount ?? ref?.pay_amount ?? damagePreview?.shortfall
  const payAmount = Number(rawPayAmount != null ? rawPayAmount : 0)
  const canPay = cashDirection.key === 'shortfall' && payAmount > 0

  // #3748：状态文案按 #3710 映射（deposit_refunding=结算处理中 / refunding=退款处理中 / failed=退款失败）。
  const orderStatus = order?.status || ref?.order_status || actionData.order_status || ''
  const refundStatus = actionData.status || (typeof ref?.status === 'string' ? ref.status : '') || ''
  let statusText = ''
  let statusColor = SETTLEMENT_COLORS.orange
  if (orderStatus === 'deposit_refunding') {
    statusText = SETTLEMENT_TEXT.labels.settling
  } else if (refundStatus === 'refunding') {
    statusText = SETTLEMENT_TEXT.labels.refundProcessing
  } else if (refundStatus === 'failed') {
    statusText = SETTLEMENT_TEXT.labels.refundFailed
    statusColor = SETTLEMENT_COLORS.red
  } else if (refundStatus === 'completed') {
    statusText = cashDirection.key === 'refund' ? SETTLEMENT_TEXT.labels.refunded : SETTLEMENT_TEXT.labels.completed
    statusColor = SETTLEMENT_COLORS.green
  } else if (refundStatus === 'pending') {
    statusText = cashDirection.key === 'shortfall' ? SETTLEMENT_TEXT.labels.pendingShortfall : SETTLEMENT_TEXT.labels.processing
  }

  // #3748 D3.4：补缴通知只读 #3710 action_data 新形态（分/点）。
  const shortfallBreakdown = actionData.breakdown || {}
  const shortfallRentCents = Number(shortfallBreakdown.rent_after_coupon_cents ?? 0)
  const shortfallOverdueCents = Number(shortfallBreakdown.overdue_fee_cents ?? 0)
  const shortfallShippingCents = Number(shortfallBreakdown.shipping_fee_cents ?? 0)
  const shortfallDamageCents = Number(shortfallBreakdown.damage_amount_cents ?? 0)
  const shortfallPayableTotalCents = Number(shortfallBreakdown.payable_total_cents ?? 0)
  const shortfallCashPaidCents = Number(shortfallBreakdown.cash_paid_cents ?? 0)
  const shortfallPointsUsed = Number(shortfallBreakdown.points_used ?? 0)
  const shortfallPointsConsumed = Number(shortfallBreakdown.points_consumed ?? 0)
  const shortfallPointsRefund = Number(shortfallBreakdown.points_refund ?? 0)
  const shortfallAmountCents = Number(actionData.shortfall_amount ?? 0)

  const buildConfirmMessage = () => {
    const parts = [`${SETTLEMENT_TEXT.labels.damageFee} ${formatMoney(damageAmount)}`]
    if (actualRent > 0) parts.push(`${SETTLEMENT_TEXT.labels.actualRent} ${formatMoney(actualRent)}`)
    if (damagePointsRefund > 0) {
      parts.push(`${SETTLEMENT_TEXT.labels.splitPointsRefund} ${formatPointFace(damagePointsRefund, damagePointsRefundCents)}`)
    }
    if (cashDirection.key === 'shortfall') {
      parts.push(`${cashDirection.label} ${formatMoney(shortfall)}`)
    } else if (cashDirection.key === 'refund') {
      parts.push(`${cashDirection.label} ${formatMoney(refund)}`)
    } else {
      parts.push(cashDirection.label)
    }
    return parts.join('，')
  }

  const goBack = () => {
    if (env.isMiniProgram) {
      Taro.redirectTo({ url: '/pages-weapp/messages/index' })
    } else {
      navigate('/messages', { replace: true })
    }
  }

  const handleAccept = async () => {
    const ok = await dialog.confirm(buildConfirmMessage())
    if (!ok) return
    setAccepting(true)
    try {
      const result = await appealsApi.agree(damageReport.id)
      // #1858 幂等/冲突：非 20000（如 40900 定损已处理）→ 提示后返回，不产生实质动作
      if (!result || result.code !== 20000) {
        dialog.toast(result?.message || '定损已处理，请勿重复操作')
        goBack()
        return
      }
      const agreeData = result.data || {}
      // #1858/#3710: 仅 payment_required=true 才进入付款页；completed/no-payment
      // 与 deposit_refunding（现金退款处理中）都不得导向付款页。
      if (agreeData.payment_required === true) {
        // 需补缴：跳付款（H5/weapp 入口与 OrderDetail「去支付」一致）
        const orderId = actionData.order_id || order?.id || ''
        const payType = agreeData.payment_type === 'payment_shortfall' ? 'payment_shortfall' : 'damage'
        if (env.isMiniProgram) {
          Taro.redirectTo({ url: `/pages-weapp/payment/index?type=${payType}&id=${orderId}` })
        } else {
          navigate(`/payment?type=${payType}&id=${orderId}`)
        }
        return
      }
      if (agreeData.order_status === 'deposit_refunding') {
        dialog.toast(`已接受定损，${SETTLEMENT_TEXT.labels.settling}`)
      } else {
        dialog.toast(`已接受定损，${SETTLEMENT_TEXT.labels.completed}`)
      }
      goBack()
    } catch (err) {
      dialog.toast('操作失败: ' + (err.message || '未知错误'))
      setAccepting(false)
    }
  }

  const handleReject = () => {
    setAppealReason('')
    setAppealModalVisible(true)
  }

  // #1862: weapp 端 Textarea onChange 不触发（可用输入先例统一用 onInput），
  // 双绑定同一 handler 保证 weapp（onInput）/H5（onChange）均可回写。
  const handleAppealReasonInput = (e) => {
    setAppealReason(e.detail?.value ?? e.target?.value ?? '')
  }

  const submitAppeal = async () => {
    if (!appealReason.trim()) {
      dialog.toast('请输入申诉原因')
      return
    }
    try {
      const result = await appealsApi.submit({
        damage_report_id: damageReport.id,
        appeal_reason: appealReason,
      })
      // #1858 幂等/冲突：非 20000（如 40900 定损已处理）→ 提示后关闭弹窗，不提交
      if (!result || result.code !== 20000) {
        dialog.toast(result?.message || '提交失败，请重试')
        setAppealModalVisible(false)
        return
      }
      dialog.toast('申诉已提交，等待处理')
      setAppealModalVisible(false)
      goBack()
    } catch (err) {
      dialog.toast('提交失败: ' + (err.message || '未知错误'))
    }
  }

  const handlePayment = () => {
    const orderId = actionData.order_id || order?.id || ''
    if (env.isMiniProgram) {
      Taro.redirectTo({ url: `/pages-weapp/payment/index?type=damage&id=${orderId}` })
      return
    }
    // #3602：H5 与 weapp/OrderDetail 对齐，进入真实支付确认页（不再跳旧完成页）。
    navigate(`/payment?type=damage&id=${orderId}`, { replace: true })
  }

  const handleRepairAction = () => {
    // weapp repair module not built yet (#1559) — guide to H5 for now
    if (env.isMiniProgram) {
      dialog.toast('请在网页端查看维修工单详情')
      return
    }
    navigate(`/repair-request?id=${ref?.repair_request_id || notification?.ref_id || ''}`)
  }

  // #2090：维修服务通知跳转——workbench（师傅）/ detail（顾客报价·加价）；参数用 order_id（#1674）
  const handleRepairServiceAction = (target) => {
    const refId = notification?.ref_id || actionData?.repair_id || ''
    if (!refId) return
    if (env.isMiniProgram) {
      if (target === 'workbench') {
        Taro.navigateTo({ url: '/pages-weapp/my-repairs/index?tab=service' })
      } else {
        Taro.navigateTo({ url: `/pages-weapp/repair-service-detail/index?order_id=${refId}` })
      }
      return
    }
    if (target === 'workbench') {
      navigate('/my-repairs?tab=service')
    } else {
      navigate(`/repair-service-detail?order_id=${refId}`)
    }
  }

  const handleViewInvoice = async (fileUrl) => {
    if (!fileUrl) return
    if (env.isMiniProgram) {
      try {
        const res = await Taro.downloadFile({ url: fileUrl })
        Taro.openDocument({ filePath: res.tempFilePath, showMenu: true })
      } catch (e) {
        dialog.toast('打开失败')
      }
    } else {
      window.open(fileUrl)
    }
  }

  if (loading) {
    return (
      <View className="min-h-screen bg-brand-bg flex items-center justify-center">
        <Text className="text-gray-500">加载中...</Text>
      </View>
    )
  }

  if (!notification) {
    return (
      <View className="min-h-screen bg-brand-bg flex items-center justify-center">
        <View className="text-center">
          <Bell size={48} className="mx-auto text-gray-300 mb-4" />
          <Text className="text-gray-500">消息不存在</Text>
          <Button onClick={() => env.isMiniProgram ? Taro.navigateBack() : navigate(-1)} className="mt-4 text-brand-primary">返回</Button>
        </View>
      </View>
    )
  }

  const type = typeConfig[notification.type] || typeConfig.order

  return (
    <View style={{ backgroundColor: "#FDFBF7" }} className="min-h-screen pb-20">
      {/* #1706: 手写顶条仅 H5（无原生导航栏）；weapp 用原生导航栏 */}
      {!env.isMiniProgram && (
      <View style={{ backgroundImage: 'linear-gradient(to bottom, #FDF4E7, #FFFFFF)' }} className="px-4 pt-4 pb-3 flex items-center gap-2">
        <ArrowLeft size={20} className="text-black cursor-pointer" onClick={() => env.isMiniProgram ? Taro.navigateBack() : navigate(-1)} />
        <Text className="text-lg font-black text-black">消息详情</Text>
      </View>
      )}

      <View className="p-4">
        <View className="bg-white rounded-xl p-4 shadow-sm">
          <View className="flex items-center gap-2 mb-3">
            <Text className={`text-xs px-2 py-0.5 rounded ${type.bg} ${type.text}`}>
              {type.label}
            </Text>
          </View>

          <Text className="text-base font-bold mb-2">{notification.title}</Text>
          {/* 日期行块级化：weapp/H5 的 Text 均 inline，纵向 margin 不生效 →
              标题与日期同行；北京时区 + 中文格式（设备时区无关，#1857 同约定） */}
          <Text style={{ display: 'block' }} className="text-gray-400 text-xs mb-4">
            {formatBeijingDateTimeShort(notification.created_at)}
          </Text>

          <Text className="text-gray-700 text-sm leading-relaxed mb-6">{notification.content}</Text>

          {damageReport && (
            <View className="border-t pt-4 mb-4">
              <Text className="text-sm font-medium text-gray-500 mb-2">定损信息</Text>
              <View className="bg-gray-50 rounded-lg p-3 text-sm" style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
                <View className="flex justify-between">
                  <Text className="text-gray-500">{SETTLEMENT_TEXT.labels.damageFee}</Text>
                  <Text className="font-medium" style={{ color: SETTLEMENT_COLORS.red }}>
                    {formatMoney(damageAmount)}
                  </Text>
                </View>
                {damageReport.damage_description && (
                  <View className="flex justify-between">
                    <Text className="text-gray-500">说明</Text>
                    <Text className="text-right">{damageReport.damage_description}</Text>
                  </View>
                )}
                <View className="flex justify-between">
                  <Text className="text-gray-500">定损状态</Text>
                  <Text>{damageReport.status}</Text>
                </View>
              </View>
            </View>
          )}

          {damagePreview && damageReport && (
            <View className="border-t pt-4 mb-4">
              <Text className="text-sm font-medium text-gray-500 mb-2">结算明细</Text>
              <View className="bg-gray-50 rounded-lg p-3 text-sm" style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
                <Row label={SETTLEMENT_TEXT.labels.actualRent} value={formatMoney(actualRent)} color={SETTLEMENT_COLORS.black} />
                {damageShipping > 0 && (
                  <Row label={SETTLEMENT_TEXT.labels.shippingFee} value={formatMoney(damageShipping)} color={SETTLEMENT_COLORS.black} />
                )}
                {damagePayableTotal > 0 && (
                  <Row label={SETTLEMENT_TEXT.labels.totalPayable} value={formatMoney(damagePayableTotal)} color={SETTLEMENT_COLORS.black} bold />
                )}
                <Text className="text-xs text-gray-400 font-bold mt-2">{SETTLEMENT_TEXT.split.points}</Text>
                {damagePointsUsed > 0 && (
                  <Row label={SETTLEMENT_TEXT.labels.splitPointsUsed} value={formatPoints(damagePointsUsed)} color={SETTLEMENT_COLORS.black} />
                )}
                {damagePointsConsumed > 0 && (
                  <Row label={SETTLEMENT_TEXT.labels.splitPointsConsumed} value={formatPointFace(damagePointsConsumed, damagePointsConsumedCents)} color={SETTLEMENT_COLORS.black} />
                )}
                {damagePointsRefund > 0 && (
                  <Row label={SETTLEMENT_TEXT.labels.splitPointsRefund} value={formatPointFace(damagePointsRefund, damagePointsRefundCents)} color={SETTLEMENT_COLORS.green} />
                )}
                <Text className="text-xs text-gray-400 font-bold mt-2">{SETTLEMENT_TEXT.split.cash}</Text>
                <Row label={SETTLEMENT_TEXT.labels.cashCollected} value={formatMoney(damagePaidTotal)} color={damagePaidTotal > 0 ? SETTLEMENT_COLORS.black : SETTLEMENT_COLORS.gray} />
                {cashDirection.key === 'shortfall' && (
                  <Row label={cashDirection.label} value={formatMoney(shortfall)} color={cashDirection.color} bold />
                )}
                {cashDirection.key === 'refund' && (
                  <Row label={cashDirection.label} value={formatMoney(refund)} color={cashDirection.color} bold />
                )}
                {cashDirection.key === 'none' && (
                  <Text style={{ color: cashDirection.color, fontSize: 12 }}>{cashDirection.label}</Text>
                )}
              </View>
            </View>
          )}

          {order && (
            <View className="border-t pt-4">
              <Text className="text-sm font-medium text-gray-500 mb-2">订单信息</Text>
              <View className="bg-gray-50 rounded-lg p-3 text-sm" style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
                {/* #1859: 免押金单显示「免押金」语义（deposit=0 但 deposit_waived 时展示金额易误读） */}
                <View className="flex justify-between">
                  <Text className="text-gray-500">押金</Text>
                  <Text className="font-medium">{order.deposit_waived ? '免押金' : formatMoney(order.deposit ?? deposit)}</Text>
                </View>
              </View>
            </View>
          )}

          {statusText && (
            <View className="border-t pt-4">
              <View className="flex justify-between items-center">
                <Text className="text-sm font-medium text-gray-500">{SETTLEMENT_TEXT.sections.status}</Text>
                <Text className="font-medium" style={{ color: statusColor }}>{statusText}</Text>
              </View>
            </View>
          )}

          {/* Action buttons */}
          {notification.action_type === 'damage_accept_reject' && damageReport?.status === 'pending' && (
            <View className="flex gap-3 mt-6">
              <Button
                onClick={handleAccept}
                disabled={accepting}
                style={accepting ? { opacity: 0.6 } : undefined}
                className="flex-1 py-2.5 bg-green-500 text-white rounded-lg text-sm font-medium"
              >
                {accepting ? '处理中...' : '接受'}
              </Button>
              <Button
                onClick={handleReject}
                disabled={accepting}
                style={accepting ? { opacity: 0.6 } : undefined}
                className="flex-1 py-2.5 bg-red-500 text-white rounded-lg text-sm font-medium"
              >
                拒绝
              </Button>
            </View>
          )}

          {notification.action_type === 'payment' && canPay && (
            <Button
              onClick={handlePayment}
              className="w-full mt-6 py-2.5 bg-brand-primary text-white rounded-lg text-sm font-medium"
            >
              支付 {formatMoney(payAmount)}
            </Button>
          )}

          {notification.ref_type === 'appeal' && notification.action_type === 'info' && (
            <Button
              onClick={() => {
                if (env.isMiniProgram) {
                  Taro.redirectTo({ url: `/pages-weapp/payment/index?type=appeal&id=${notification.ref_id}` })
                } else {
                  navigate(`/payment?type=appeal&id=${notification.ref_id}`)
                }
              }}
              className="w-full mt-6 py-2.5 bg-blue-500 text-white rounded-lg text-sm font-medium"
            >
              查看申诉结果
            </Button>
          )}

          {notification.action_type === 'repair_request' && (
            <Button
              onClick={handleRepairAction}
              className="w-full mt-6 py-2.5 bg-brand-primary text-white rounded-lg text-sm font-medium"
            >
              查看详情 / 确认新报价
            </Button>
          )}

          {/* #2090：维修服务通知（创建→师傅工作台 / 报价·加价→顾客详情） */}
          {notification.action_type === 'repair_svc_quote' && (
            <Button
              onClick={() => handleRepairServiceAction('workbench')}
              className="w-full mt-6 py-2.5 bg-brand-primary text-white rounded-lg text-sm font-medium"
            >
              进入维修工作台
            </Button>
          )}
          {notification.action_type === 'repair_svc_receive' && (notification.ref_id || actionData?.repair_id) && (
            <Button
              onClick={() => handleRepairServiceAction('detail')}
              className="w-full mt-6 py-2.5 bg-brand-primary text-white rounded-lg text-sm font-medium"
            >
              查看维修单
            </Button>
          )}
          {notification.ref_type === 'repair_service' && notification.action_type === 'info' && (notification.ref_id || actionData?.repair_id) && (
            <Button
              onClick={() => handleRepairServiceAction('detail')}
              className="w-full mt-6 py-2.5 bg-brand-primary text-white rounded-lg text-sm font-medium"
            >
              查看维修单
            </Button>
          )}
          {(notification.action_type === 'repair_svc_review' || notification.action_type === 'repair_svc_adjust' || notification.action_type === 'repair_svc_declined') && (
            <Button
              onClick={() => handleRepairServiceAction('detail')}
              className="w-full mt-6 py-2.5 bg-brand-primary text-white rounded-lg text-sm font-medium"
            >
              {notification.action_type === 'repair_svc_adjust' ? '查看加价并确认'
                : notification.action_type === 'repair_svc_declined' ? '查看维修单' : '查看报价'}
            </Button>
          )}

          {notification.type === 'invoice' && notification.action_type === 'invoice_reply' && actionData.invoice_file && (
            <Button
              onClick={() => handleViewInvoice(actionData.invoice_file)}
              className="w-full mt-6 py-2.5 bg-brand-primary text-white rounded-lg text-sm font-medium"
            >
              查看/下载发票
            </Button>
          )}

          {notification.type === 'invoice' && notification.action_type === 'invoice_reply' && (
            <Button
              onClick={() => {
                if (env.isMiniProgram) {
                  Taro.redirectTo({ url: '/pages-weapp/invoice/index' })
                } else {
                  navigate('/invoices')
                }
              }}
              className="w-full mt-3 py-2.5 bg-white border border-brand-primary text-brand-primary rounded-lg text-sm font-medium"
            >
              查看申请详情
            </Button>
          )}

          {notification.action_type === 'order' && (
            <>
            <Button
              onClick={() => {
                const orderId = actionData.order_id || notification.ref_id || ''
                if (env.isMiniProgram) {
                  Taro.redirectTo({ url: `/pages-weapp/order-detail/index?id=${orderId}` })
                } else {
                  navigate(`/order/${orderId}`)
                }
              }}
              className="w-full mt-6 py-2.5 bg-brand-primary text-white rounded-lg text-sm font-medium"
            >
              查看订单详情
            </Button>
            {actionData.membership === true && (
              <Button
                onClick={() => {
                  if (env.isMiniProgram) {
                    Taro.redirectTo({ url: '/pages-weapp/membership/index' })
                  } else {
                    navigate('/membership')
                  }
                }}
                className="w-full mt-3 py-2.5 bg-brand-primary text-white rounded-lg text-sm font-medium"
              >
                前往会员中心查看赠点
              </Button>
            )}
            </>
          )}

          {notification.action_type === 'payment_shortfall' && (
            <>
            <View className="mt-4 rounded-xl bg-zinc-50 p-3">
              <View className="text-xs text-zinc-400 font-bold mb-2">结算明细（服务端计算）</View>
              <Row label="券后租金" value={formatMoney(shortfallRentCents)} color={SETTLEMENT_COLORS.black} />
              {shortfallOverdueCents > 0 && (
                <Row label={SETTLEMENT_TEXT.labels.overdueFee} value={formatMoney(shortfallOverdueCents)} color={SETTLEMENT_COLORS.red} />
              )}
              {shortfallShippingCents > 0 && (
                <Row label={SETTLEMENT_TEXT.labels.shippingFee} value={formatMoney(shortfallShippingCents)} color={SETTLEMENT_COLORS.black} />
              )}
              {shortfallDamageCents > 0 && (
                <Row label={SETTLEMENT_TEXT.labels.damageFee} value={formatMoney(shortfallDamageCents)} color={SETTLEMENT_COLORS.red} />
              )}
              <Row label={SETTLEMENT_TEXT.labels.totalPayable} value={formatMoney(shortfallPayableTotalCents)} color={SETTLEMENT_COLORS.black} bold />
              <Row label={SETTLEMENT_TEXT.labels.cashCollected} value={formatMoney(shortfallCashPaidCents)} color={shortfallCashPaidCents > 0 ? SETTLEMENT_COLORS.black : SETTLEMENT_COLORS.gray} />
              {shortfallPointsUsed > 0 && (
                <Row label={SETTLEMENT_TEXT.labels.splitPointsUsed} value={formatPoints(shortfallPointsUsed)} color={SETTLEMENT_COLORS.black} />
              )}
              {shortfallPointsConsumed > 0 && (
                <Row label={SETTLEMENT_TEXT.labels.pointsUsed} value={formatPointFace(shortfallPointsConsumed, shortfallPointsConsumed * 100)} color={SETTLEMENT_COLORS.black} />
              )}
              {shortfallPointsRefund > 0 && (
                <Row label={SETTLEMENT_TEXT.labels.splitPointsRefund} value={formatPointFace(shortfallPointsRefund, shortfallPointsRefund * 100)} color={SETTLEMENT_COLORS.green} />
              )}
              <View className="border-t border-zinc-200 mt-2 pt-2">
                <Row label={SETTLEMENT_TEXT.labels.shortfallDue} value={formatMoney(shortfallAmountCents)} color={SETTLEMENT_COLORS.red} bold />
              </View>
            </View>
            <Button
              onClick={() => {
                const orderId = actionData.order_id || notification.ref_id || ''
                // #2122：维修服务单补缴 → 支付页按 repair_service 载入（明细=物流费补缴）；
                // 租赁/订单补缴沿用 payment_shortfall
                // #3399：支付页 URL 键统一 `id`（= 后端 /pay/calculate 的 id 字段）。
                // H5 支付页只读 `id`，写 `order_id` 会以空 id 发请求 → 40002「支付数据不存在」。
                const isRepair = actionData.order_type === 'repair_service' || notification.ref_type === 'repair'
                if (env.isMiniProgram) {
                  Taro.redirectTo({ url: isRepair
                    ? `/pages-weapp/payment/index?type=repair_service&id=${orderId}`
                    : `/pages-weapp/payment/index?type=payment_shortfall&id=${orderId}` })
                } else {
                  navigate(isRepair
                    ? `/payment?type=repair_service&id=${orderId}`
                    : `/payment?type=payment_shortfall&id=${orderId}`)
                }
              }}
              className="w-full mt-6 py-2.5 bg-brand-primary text-white rounded-lg text-sm font-medium"
            >
              去补缴
            </Button>
            </>
          )}
        </View>
      </View>

      {appealModalVisible && (
        <View style={{ position: 'fixed', top: 0, left: 0, right: 0, bottom: 0, backgroundColor: 'rgba(0,0,0,0.45)', display: 'flex', alignItems: 'center', justifyContent: 'center', zIndex: 1000 }}>
          <View style={{ width: '82%', backgroundColor: '#fff', borderRadius: 16, padding: 20 }}>
            <Text className="text-base font-bold mb-3">申诉</Text>
            <Textarea
              className="w-full border rounded-lg p-3 text-sm"
              value={appealReason}
              onInput={handleAppealReasonInput}
              onChange={handleAppealReasonInput}
              {...(env.isMiniProgram ? { cursorSpacing: 120 } : {})}
              placeholder="请输入申诉原因..."
            />
            <View style={{ display: 'flex', gap: 12, marginTop: 16 }}>
              <Button onClick={() => setAppealModalVisible(false)} style={{ flex: 1, backgroundColor: '#f4f4f5', color: '#71717a', borderRadius: 10 }}>
                取消
              </Button>
              <Button onClick={submitAppeal} style={{ flex: 1, backgroundColor: '#002140', color: '#fff', borderRadius: 10 }}>
                提交
              </Button>
            </View>
          </View>
        </View>
      )}
    </View>
  )
}
