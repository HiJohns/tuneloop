import { useState, useEffect } from 'react'
import { formatCents } from '../utils/money'
import Taro from '@tarojs/taro'
import { View, Text } from '@tarojs/components'
import { useSearchParams, useNavigate } from 'react-router-dom'
import { api } from '../services/api'
import { env, navigation } from '../platform'
import H5PageHeader from '../components/H5PageHeader'
import TerminalState from '../components/TerminalState'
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
  hasSettlementAccounts,
} from '../utils/settlementPresentation.mjs'

export default function ReturnSettlement() {
  const [searchParams] = useSearchParams()
  const navigate = useNavigate()
  // #3392：canonical query 形态（?order_id=）同步派生——首帧即可判定缺参
  // （state 初值 '' 会把有参首帧误判为缺参并闪烁终止态）；`null` / `undefined`
  // 字面量归一化为缺参（与 ReceiveConfirm 同口径）。
  const orderIdRaw = searchParams.get('order_id') || ''
  const orderId = (orderIdRaw === 'null' || orderIdRaw === 'undefined') ? '' : orderIdRaw
  const [loading, setLoading] = useState(true)
  const [settlement, setSettlement] = useState(null)
  const [orderDeposit, setOrderDeposit] = useState(null)
  const [orderStatus, setOrderStatus] = useState('')
  const [merchantName, setMerchantName] = useState('')

  const fetchSettlement = async (orderID) => {
    try {
      const [settleResp, orderResp] = await Promise.all([
        api.get(`/user/settlements/${orderID}/calculate`),
        api.get(`/orders/${orderID}`),
      ])
      if (settleResp?.code === 20000) {
        setSettlement(settleResp.data)
      }
      // 押金在订单上（Settlement 无 deposit 字段）——收据明细完整性
      if (orderResp?.code === 20000) {
        setOrderDeposit(orderResp.data?.deposit ?? null)
        setOrderStatus(orderResp.data?.status || '')
        // #1764: 商户名动态（GetOrder 带 merchant_name，fallback 云租吧）
        setMerchantName(orderResp.data?.merchant_name || '云租吧')
      }
    } catch {}
    setLoading(false)
  }

  useEffect(() => {
    // 跨端统一 query 约定（#1674）：跳转一律 ?order_id=
    // #3392：缺参不发任何请求，由渲染早退给出终止态。
    if (orderId) fetchSettlement(orderId)
    else setLoading(false)
  }, [orderId])

  const num = (v) => (v != null ? formatCents(Number(v)) : '0.00')
  const s = settlement || {}

  // #3392：缺参直达不渲染空收据——金额全 0 会被误读为「结算为 0」。
  if (!orderId) {
    return <TerminalState message="订单不存在" />
  }

  if (loading) {
    return (
      <View className="min-h-screen flex items-center justify-center" style={{ backgroundColor: '#FDFBF7' }}>
        <Text className="text-zinc-400">加载中...</Text>
      </View>
    )
  }

  // #3414：结算取数失败（伪 id / 已删除 / 网络异常）不渲染收据——
  // 空对象会被渲染成「暂无差额 + ¥0.00」，与「结算为 0」无法区分。
  if (!settlement) {
    return <TerminalState message="订单不存在" />
  }

  // #3748 D2：验收前（returning）为预估；验收/定损/结算/完成阶段为最终金额。
  const isEstimate = orderStatus === 'returning'
  const titleText = isEstimate ? '费用更新（预估）' : '费用更新'
  const hasAccounts = hasSettlementAccounts(s)
  const split = hasAccounts ? readSplitAccounts(s) : null
  const payable = s.payable_account || {}
  const payableTotalCents = payable.payable_total_cents != null
    ? Number(payable.payable_total_cents)
    : Number(s.payable_block?.subtotal || 0)
  const damageCents = hasAccounts ? readPayableDamageCents(s) : 0
  const direction = hasAccounts
    ? (netCashDirectionLabel(split.cash.direction || s.net_cash_direction || 'none') || netCashDirectionLabel('none'))
    : null
  const shortfallRows = hasAccounts && direction?.key === 'shortfall' ? cashShortfallDetailRows(s) : []

  const rowText = (text, color, extraStyle) => (
    <Text style={{ color, ...(extraStyle || {}) }}>{text}</Text>
  )

  return (
    <View className="min-h-screen" style={{ backgroundColor: '#FDFBF7' }}>
      <H5PageHeader title="费用更新" onBack={() => navigation.safeBack(orderId ? '/order/' + orderId : '/my-leases')} />
      <View className="px-6 pt-10 flex flex-col items-center">
        {/* Thanks notice */}
        <View className="text-6xl mb-4">🎉</View>
        <Text className="text-xl font-black text-black text-center block mb-2">归还申请已提交</Text>
        <Text className="text-sm text-zinc-500 text-center leading-relaxed block">
          感谢您选择{merchantName}，您的订单已在归还途中。
          网点收到乐器并完成验收后，将为您核对结算，请留意平台通知。
          期待与您再次相遇，祝您生活愉快~
        </Text>
      </View>

      {/* Rent estimate notice */}
      <View className="mx-4 mt-6 bg-white rounded-2xl p-4 shadow-sm">
        <View><Text className="text-sm font-black text-black">{titleText}</Text></View>
        <View className="text-sm mt-3" style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
          {hasAccounts ? (
            <>
              <View className="flex justify-between">
                {rowText(SETTLEMENT_TEXT.labels.actualRent, SETTLEMENT_COLORS.black)}
                <Text className="font-bold" style={{ color: SETTLEMENT_COLORS.black }}>{formatMoney(payable.rent_after_coupon_cents)}</Text>
              </View>
              {Number(payable.coupon_discount_cents || 0) > 0 && (
                <View className="flex justify-between">
                  {rowText(SETTLEMENT_TEXT.labels.couponDiscount, SETTLEMENT_COLORS.green)}
                  <Text className="font-bold" style={{ color: SETTLEMENT_COLORS.green }}>{`-${formatMoney(payable.coupon_discount_cents)}`}</Text>
                </View>
              )}
              {Number(payable.overdue_fee_cents || 0) > 0 && (
                <View className="flex justify-between">
                  {rowText(SETTLEMENT_TEXT.labels.overdueFee, SETTLEMENT_COLORS.red)}
                  <Text className="font-bold" style={{ color: SETTLEMENT_COLORS.red }}>{formatMoney(payable.overdue_fee_cents)}</Text>
                </View>
              )}
              {Number(payable.shipping_fee_cents || 0) > 0 && (
                <View className="flex justify-between">
                  {rowText(SETTLEMENT_TEXT.labels.shippingFee, SETTLEMENT_COLORS.black)}
                  <Text className="font-bold" style={{ color: SETTLEMENT_COLORS.black }}>{formatMoney(payable.shipping_fee_cents)}</Text>
                </View>
              )}
              {damageCents > 0 && (
                <View className="flex justify-between">
                  {rowText(SETTLEMENT_TEXT.labels.damageFee, SETTLEMENT_COLORS.red)}
                  <Text className="font-bold" style={{ color: SETTLEMENT_COLORS.red }}>{formatMoney(damageCents)}</Text>
                </View>
              )}
              <View className="flex justify-between border-t pt-2">
                {rowText(SETTLEMENT_TEXT.labels.totalPayable, SETTLEMENT_COLORS.black, { fontWeight: 700 })}
                <Text className="font-black" style={{ color: SETTLEMENT_COLORS.black }}>{formatMoney(payableTotalCents)}</Text>
              </View>

              <Text className="text-xs font-bold mt-2" style={{ color: SETTLEMENT_COLORS.gray }}>{SETTLEMENT_TEXT.split.points}</Text>
              <View className="flex justify-between">
                {rowText(SETTLEMENT_TEXT.labels.splitPointsUsed, SETTLEMENT_COLORS.gray)}
                <Text style={{ color: split.points.used > 0 ? SETTLEMENT_COLORS.black : SETTLEMENT_COLORS.gray }}>{formatPoints(split.points.used)}</Text>
              </View>
              <View className="flex justify-between">
                {rowText(SETTLEMENT_TEXT.labels.splitPointsConsumed, SETTLEMENT_COLORS.gray)}
                <Text style={{ color: split.points.consumed > 0 ? SETTLEMENT_COLORS.black : SETTLEMENT_COLORS.gray }}>{formatPointFace(split.points.consumed, split.points.consumedCents)}</Text>
              </View>
              <View className="flex justify-between">
                {rowText(SETTLEMENT_TEXT.labels.splitPointsRefund, SETTLEMENT_COLORS.gray)}
                <Text style={{ color: split.points.refund > 0 ? SETTLEMENT_COLORS.green : SETTLEMENT_COLORS.gray }}>{formatPointFace(split.points.refund, split.points.refundCents)}</Text>
              </View>

              <Text className="text-xs font-bold mt-2" style={{ color: SETTLEMENT_COLORS.gray }}>{SETTLEMENT_TEXT.split.cash}</Text>
              <View className="flex justify-between">
                {rowText(SETTLEMENT_TEXT.labels.cashCollected, SETTLEMENT_COLORS.gray)}
                <Text style={{ color: split.cash.collectedCents > 0 ? SETTLEMENT_COLORS.black : SETTLEMENT_COLORS.gray }}>{formatMoney(split.cash.collectedCents)}</Text>
              </View>
              {direction?.key === 'shortfall' && (
                <>
                  <View className="flex justify-between">
                    {rowText(direction.label, SETTLEMENT_COLORS.red, { fontWeight: 700 })}
                    <Text className="font-black" style={{ color: SETTLEMENT_COLORS.red }}>{formatMoney(split.cash.shortfallCents)}</Text>
                  </View>
                  {shortfallRows.map((row) => (
                    <View key={row.key} className="flex justify-between">
                      {rowText(row.label, SETTLEMENT_COLORS.red)}
                      <Text style={{ color: SETTLEMENT_COLORS.red }}>{formatMoney(row.cents)}</Text>
                    </View>
                  ))}
                </>
              )}
              {direction?.key === 'refund' && (
                <View className="flex justify-between">
                  {rowText(direction.label, SETTLEMENT_COLORS.green, { fontWeight: 700 })}
                  <Text className="font-black" style={{ color: SETTLEMENT_COLORS.green }}>{formatMoney(split.cash.refundableCents)}</Text>
                </View>
              )}
              {direction?.key === 'none' && (
                <Text style={{ color: SETTLEMENT_COLORS.gray }}>{direction.label}</Text>
              )}
            </>
          ) : (
            <>
              <View className="flex justify-between">
                <Text className="text-zinc-400">暂无差额</Text>
                <Text className="font-black text-black flex-shrink-0 whitespace-nowrap">¥0.00</Text>
              </View>
              {s?.actual_rent_days > 0 && (
                <View className="flex justify-between border-t pt-2">
                  <Text className="text-zinc-400">实际租期</Text>
                  <Text className="font-black text-black flex-shrink-0 whitespace-nowrap">{s?.actual_rent_days || 0} 天</Text>
                </View>
              )}
              <View className="flex justify-between">
                <Text className="text-zinc-900 font-bold">{SETTLEMENT_TEXT.labels.actualRent}</Text>
                <Text className="font-bold" style={{ color: SETTLEMENT_COLORS.blue }}>{formatMoney(s?.actual_rent_amount)}</Text>
              </View>
              {orderDeposit != null && (
                <View className="flex justify-between">
                  <Text className="text-zinc-400">{SETTLEMENT_TEXT.labels.deposit}</Text>
                  <Text className="font-black text-black flex-shrink-0 whitespace-nowrap">¥{num(orderDeposit)}</Text>
                </View>
              )}
            </>
          )}
        </View>
        <View className="mt-3 bg-amber-50 rounded-xl p-3">
          <Text className="text-xs text-amber-600 leading-relaxed block">
            {isEstimate
              ? '乐器尚未完成验收定损，最终结算以验收结果为准。'
              : '结算金额已根据验收定损结果确定。'}
          </Text>
        </View>
      </View>

      {/* Back button — pure navigation (#1764/#1765): 未定损态禁止任何
          后台操作（结算/退款），按钮返回订单详情。 */}
      <View className="px-4 mt-8 pb-10">
        <View
          className="w-full bg-blue-500 text-white py-4 rounded-2xl text-lg font-black flex items-center justify-center"
          onClick={() => {
            // 返回订单详情页（#1702）：归还物流页已在提交时 redirectTo 替换
            // 掉，页面栈为 [order-detail, return-settlement]——navigateBack
            // 直接回订单详情；深链/异常入口（倒数第 2 页非 return-confirm）
            // 时 fallback redirectTo 订单详情。
            if (env.isMiniProgram) {
              const pages = Taro.getCurrentPages()
              const prev = pages.length >= 2 ? pages[pages.length - 2] : null
              if (prev && String(prev.route || '').includes('return-confirm')) {
                Taro.navigateBack()
              } else {
                Taro.redirectTo({ url: `/pages-weapp/order-detail/index?id=${orderId}` })
              }
            } else {
              navigate(`/order/${orderId}`, { replace: true })
            }
          }}
        >
          <Text className="text-white">返回</Text>
        </View>
      </View>
    </View>
  )
}
