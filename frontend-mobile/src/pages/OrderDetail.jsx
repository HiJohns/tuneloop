import { useState, useEffect } from 'react'
import { formatCents } from '../utils/money'
import { formatRefundMethodLabel, REFUND_CHANNEL_LABELS, refundChannelOf } from '../utils/refundDisplay'
import {
  SETTLEMENT_TEXT,
  SETTLEMENT_COLORS,
  formatMoney,
  formatPoints,
  hasSettlementAccounts,
  readPaidComposition,
  readPayableComposition,
  readSplitAccounts,
  readPayableDamageCents,
  cashShortfallDetailRows,
  netCashDirectionLabel,
  settlementStatusBadge,
  refundStatusText,
  refundStatusColor,
  staffShortfallNotice,
  SETTLEMENT_SECTION_DEFAULT_EXPANDED,
  sectionToggleSymbol,
} from '../utils/settlementPresentation.mjs'
import Taro from '@tarojs/taro'
import { useNavigate, useParams, useSearchParams } from 'react-router-dom'
import { View, Text, Image, Button, ScrollView } from '@tarojs/components'
import { apiFetch, getToken , resolveErrorMessage, downloadOrderAgreement } from '../services/api'
import { formatDeliveryAddress, formatBeijingDate, formatBeijingDateTimeShort, formatPayMethod } from '../utils/format'
import { dialog, env, previewImage } from '../platform'
import { calculateDays, calculateEndDate } from '../utils/daycalc'
import InstrumentInfo from '../components/InstrumentInfo'
import LeaseInfo from '../components/LeaseInfo'
import VerifyWarningBar from '../components/VerifyWarningBar'
import { User, MapPin, Truck, Package, PackageCheck, RotateCcw, CreditCard, XCircle, AlertTriangle, CheckCircle, Clock, Calendar, Banknote, ArrowLeft } from 'lucide-react'
import H5PageHeader from '../components/H5PageHeader'
import { t } from '../i18n'


const fixImg = (url) => url && !url.startsWith('http') && !url.startsWith('data:') ? `${env.apiBaseUrl.replace(/\/api$/, '')}${url}` : url

// #1857: 业务日历日 = 北京时间（docs/spec/api/api.md 约定，与后端 time.Local=Asia/Shanghai
// 对齐）。模块级辅助（LeaseInfo today() 同款）——react-compiler 纯度规则禁止
// 在组件体内直接调 Date.now()。
function bjTodayStr() {
  return new Date(Date.now() + 8 * 3600000).toISOString().slice(0, 10)
}

const STATUS_LABELS = {
  reserved: t('未支付'),
  paid: t('待发货'),
  pending_shipment: t('待发货'),
  in_transit: t('运输中'),
  shipped: t('已发货'),
  in_lease: t('租赁中'),
  returning: t('归还中'),
  returned: t('已归还'),
  completed: t('已完成'),
  cancelled: t('已取消'),
  expired: t('超期'),
  transferred: t('已过户'),
  damage_appealing: t('定损申诉'),
  pending_damage_response: t('待回应定损'),
  deposit_refunding: t('结算处理中'),
}

const LIFECYCLE_ORDER = [
  'created', 'paid', 'pending_shipment', 'shipped', 'in_transit',
  'delivered', 'in_lease', 'returning', 'returned', 'completed',
  'settlement_confirmed', 'cancelled', 'expired', 'pickup_confirmed',
  'damage_assessed', 'return_inspected',
]

const EVENT_LABELS = {
  created: t('下单'),
  paid: t('已付款'),
  pending_shipment: t('待发货'),
  shipped: t('已发货'),
  in_transit: t('运输中'),
  delivered: t('已收货'),
  in_lease: t('租赁中'),
  returning: t('归还中'),
  returned: t('已归还'),
  completed: t('已完成'),
  cancelled: t('已取消'),
  expired: t('已超期'),
  settlement_confirmed: t('结算确认'),
  renewed: t('已续期'),
  pickup_confirmed: t('已提货'),
  damage_assessed: t('定损完成'),
  return_inspected: t('验货完成'),
  // 状态机事件（order_status_history StatusTo 并入动态时以状态码为 event，
  // #1856 教训：缺映射会原样输出 deposit_refunding 等英文码）
  reserved: t('未支付'),
  deposit_refunding: t('结算处理中'),
  damage_appealing: t('定损申诉'),
  pending_damage_response: t('待回应定损'),
  transferred: t('已过户'),
}

const STATUS_COLORS = {
  reserved: 'bg-blue-100 text-blue-700',
  paid: 'bg-orange-100 text-orange-700',
  pending_shipment: 'bg-orange-100 text-orange-700',
  in_transit: 'bg-cyan-100 text-cyan-700',
  shipped: 'bg-green-100 text-green-700',
  in_lease: 'bg-indigo-100 text-indigo-700',
  returning: 'bg-yellow-100 text-yellow-700',
  returned: 'bg-gray-100 text-gray-600',
  completed: 'bg-gray-100 text-gray-600',
  cancelled: 'bg-red-100 text-red-700',
  expired: 'bg-red-100 text-red-700',
  transferred: 'bg-purple-100 text-purple-700',
}

// #3428：担保协议状态文案（与后端 message 语义一致，仅作状态徽标短词）。
const AGREEMENT_STATUS_TEXT = {
  not_uploaded: '待上传',
  pending_review: '待审核',
  approved: '已通过',
  rejected: '已驳回',
  not_required: '无需签署',
}

function FeeRow({ label, value, valueColor, valueTestId, indent, bold, topBorder }) {
  return (
    <View className={`flex justify-between text-sm${topBorder ? ' border-t border-zinc-100 pt-1' : ''}`}>
      <Text className={indent ? 'text-zinc-400' : 'text-zinc-500 font-medium'}>{label}</Text>
      <Text
        data-testid={valueTestId}
        className={`flex-shrink-0 ml-auto whitespace-nowrap${bold ? ' font-black' : ''}`}
        style={{ color: valueColor || (indent ? SETTLEMENT_COLORS.gray : SETTLEMENT_COLORS.black) }}
      >
        {value}
      </Text>
    </View>
  )
}

export default function OrderDetail() {
  // #1674: weapp jumps use query (?id=); H5 legacy links may use /order/:id
  // path param — dual-source read keeps both working.
  const { id: pathId } = useParams()
  const [searchParams] = useSearchParams()
  const id = searchParams.get('id') || pathId || ''
  // #1915: 微信订单中心（我 → 小店与卡包 → 小程序购物订单）跳转携带
  // out_trade_no（非订单 id），需先反查订单。
  const outTradeNo = searchParams.get('out_trade_no') || ''
  const [orderId, setOrderId] = useState(id)
  const navigate = useNavigate()
  const [order, setOrder] = useState(null)
  const [identityScenario, setIdentityScenario] = useState(null)
  const [identitySubstate, setIdentitySubstate] = useState('')
  const [secondDocStatus, setSecondDocStatus] = useState('')
  const [loading, setLoading] = useState(true)
  const [loadError, setLoadError] = useState('')
  const [actionLoading, setActionLoading] = useState(false)
  const [refunding, setRefunding] = useState(false)
  const [instrument, setInstrument] = useState(null)
  const [orderLogs, setOrderLogs] = useState([])
  const [logPage, setLogPage] = useState(1)
  const [logHasMore, setLogHasMore] = useState(false)
  const [showContract, setShowContract] = useState(false)
  const [paidExpanded, setPaidExpanded] = useState(SETTLEMENT_SECTION_DEFAULT_EXPANDED)
  const [payableExpanded, setPayableExpanded] = useState(SETTLEMENT_SECTION_DEFAULT_EXPANDED)
  const [splitExpanded, setSplitExpanded] = useState(SETTLEMENT_SECTION_DEFAULT_EXPANDED)
  // #3428: 担保协议状态（required=false = 无适用模板 → 不渲染卡片）
  const [agreement, setAgreement] = useState(null)
  // #3427: 协议实例 PDF 下载（loading/错误来自后端 message）
  const [agreementDownloading, setAgreementDownloading] = useState(false)
  const [agreementDownloadError, setAgreementDownloadError] = useState('')
  const baseUrl = env.apiBaseUrl

  const token = getToken()
  const isStaff = (() => {
    try {
      if (!token) return false
      const payload = JSON.parse(atob(token.split('.')[1]))
      const hasOrg = !!(payload?.oid && payload.oid !== '')
      const hasTenant = !!(payload?.tid && payload.tid !== '')
      const hasStaffRole = payload?.role && payload.role !== 'USER'
      return hasOrg || hasTenant || hasStaffRole
    } catch { return false }
  })()

  // #1915: resolve out_trade_no → order id once, then the normal flow runs.
  useEffect(() => {
    if (orderId || !outTradeNo) return
    const resolve = async () => {
      try {
        const resp = await apiFetch(`${baseUrl}/orders/by-trade-no/${encodeURIComponent(outTradeNo)}`)
        const result = await resp.json()
        const resolved = result.code === 20000 ? (result.data?.orders?.[0]?.id || '') : ''
        if (resolved) setOrderId(resolved)
        else setLoading(false)
      } catch (err) {
        console.error('Failed to resolve out_trade_no:', err)
        setLoading(false)
      }
    }
    resolve()
  }, [orderId, outTradeNo, baseUrl])

  const fetchOrder = async () => {
    if (!orderId) { setLoading(false); return }
    setLoading(true)
    setLoadError('')
    try {
      const resp = await apiFetch(`${baseUrl}/orders/${orderId}`)
      const result = await resp.json()
      if (result.code === 20000) {
        setOrder(result.data)
        // #3876: order detail five-scenario warning derives from current user
        // (/users/me) when the viewer is the buyer; staff fall back to legacy status.
        try {
          const meResp = await apiFetch(`${baseUrl}/users/me`)
          const meRes = await meResp.json()
          if (meRes.code === 20000 && meRes.data && meRes.data.identity_scenario !== undefined &&
              (!meRes.data.id || !result.data.user_id || String(meRes.data.id) === String(result.data.user_id))) {
            setIdentityScenario(meRes.data.identity_scenario)
            setIdentitySubstate(meRes.data.identity_scenario_substate || '')
            setSecondDocStatus(meRes.data.id_photo_other_status || '')
          }
        } catch (e) { console.warn('[OrderDetail] failed to load identity scenario', e) }
      } else if (result.code === 40400) {
        setOrder(null)
      } else {
        setOrder(null)
        setLoadError(resolveErrorMessage(result, '订单加载失败，请稍后重试'))
      }
    } catch (err) {
      console.error('Failed to fetch order:', err)
      setOrder(null)
      setLoadError(resolveErrorMessage(err, '订单加载失败，请稍后重试'))
    }
    setLoading(false)
  }

  useEffect(() => {
    fetchOrder()
  }, [orderId, baseUrl])

  useEffect(() => {
    if (!order) return
    const hasSettlement = !!order.settlement && order.settlement.actual_rent_amount !== undefined
    setShowContract(!hasSettlement)
  }, [order?.id])

  const fetchLogs = async (page, append) => {
    try {
      const resp = await apiFetch(`${baseUrl}/orders/${orderId}/logs?page=${page}&pageSize=15`)
      const res = await resp.json()
      if (res.code === 20000 && res.data) {
        setOrderLogs(prev => append ? [...prev, ...(res.data.logs || [])] : (res.data.logs || []))
        setLogHasMore(page * 15 < (res.data.total || 0))
        setLogPage(page)
      }
    } catch {}
  }

  useEffect(() => {
    if (!id) return
    fetchLogs(1, false)
  }, [id])

  useEffect(() => {
    if (!order?.instrument_id) return
    apiFetch(`${baseUrl}/public/instruments/${order.instrument_id}`)
      .then(r => r.json())
      .then(res => {
        if (res.code === 20000) setInstrument(res.data)
      })
      .catch(() => {})
  }, [order?.instrument_id])

  // #3428：担保协议状态（顾客读本人订单 / 员工读本租户订单；后端按归属收口）。
  useEffect(() => {
    if (!orderId) return
    let cancelled = false
    apiFetch(`${baseUrl}/orders/${orderId}/agreement`)
      .then((r) => r.json())
      .then((res) => {
        if (!cancelled && res.code === 20000) setAgreement(res.data)
      })
      .catch(() => {})
    return () => { cancelled = true }
  }, [orderId, baseUrl])

  // #3427：下载订单担保协议实例 PDF（鉴权下载，失败展示后端 message）。
  const handleDownloadAgreement = async () => {
    if (!orderId || agreementDownloading) return
    setAgreementDownloading(true)
    setAgreementDownloadError('')
    try {
      await downloadOrderAgreement(orderId)
    } catch (e) {
      setAgreementDownloadError(e?.message || resolveErrorMessage(e, '协议下载失败，请稍后重试'))
    } finally {
      setAgreementDownloading(false)
    }
  }

  const handlePay = () => {
    navigate(`/payment?type=rent&id=${orderId}`, { replace: true })
  }

  const handleCancel = async () => {
    const ok = await dialog.confirm('确认取消该订单？取消后不可恢复。')
    if (!ok) return
    setActionLoading(true)
    try {
      const resp = await apiFetch(`${baseUrl}/orders/${orderId}/cancel-by-user`, {
        method: 'POST',
      })
      const result = await resp.json()
      if (result.code === 20000) {
        if (result.data?.refund_amount > 0) {
          // paid/pending_shipment: full original payment refunded — go to refund page
          navigate(`/payment?type=refund&id=${orderId}`, { replace: true })
        } else {
          setOrder(prev => ({ ...prev, status: 'cancelled' }))
          // Reload order to sync cancelled state + hide cancel button (#1623)
          try {
            const reload = await apiFetch(`${baseUrl}/orders/${orderId}`)
            const reloadData = await reload.json()
            if (reloadData.code === 20000) setOrder(reloadData.data)
          } catch { /* keep local state */ }
        }
      } else {
        dialog.alert('取消失败: ' + resolveErrorMessage(result))
      }
    } catch (err) {
      dialog.alert('取消失败: ' + err.message)
    }
    setActionLoading(false)
  }

  // Staff-triggered refund for deposit_refunding orders (L-04 path 2/3).
  // Executes the differential settlement on the backend, then refreshes the
  // order as completed instead of jumping to the customer payment page (#3619).
  const handleStaffRefund = async () => {
    if (refunding) return
    const ok = await dialog.confirm('确认执行退款？将按结算差额退回现金与赠点。')
    if (!ok) return
    setRefunding(true)
    try {
      const resp = await apiFetch(`${baseUrl}/orders/${orderId}/refund`, {
        method: 'POST',
      })
      const result = await resp.json()
      if (result.code === 20000) {
        dialog.toast('退款已提交，处理中')
        try {
          const reload = await apiFetch(`${baseUrl}/orders/${orderId}`)
          const reloadData = await reload.json()
          if (reloadData.code === 20000 && reloadData.data) {
            setOrder(reloadData.data)
          }
        } catch { /* keep server-confirmed state; do not fake completed */ }
      } else {
        dialog.alert('退款失败: ' + (resolveErrorMessage(result, '请重试')))
      }
    } catch (err) {
      dialog.alert('退款失败: ' + err.message)
    }
    setRefunding(false)
  }

  // Staff cancels a deposit-waived order when the guarantor fails the
  // requirement (#1557 / L-07 seq6). Aligns with the weapp OrderDetail.
  const handleStaffCancel = async () => {
    const ok = await dialog.confirm('确认取消订单？取消后不可恢复，已付款将原路退回。')
    if (!ok) return
    setActionLoading(true)
    try {
      const resp = await apiFetch(`${baseUrl}/warehouse/orders/${orderId}/staff-cancel`, {
        method: 'POST',
        body: JSON.stringify({ reason: '担保人不符合要求' }),
      })
      const result = await resp.json()
      if (result.code === 20000) {
        dialog.toast('订单已取消')
        // Reload order to reflect cancelled status + refund info
        try {
          const reload = await apiFetch(`${baseUrl}/orders/${orderId}`)
          const reloadData = await reload.json()
          if (reloadData.code === 20000) setOrder(reloadData.data)
        } catch { /* keep current state */ }
      } else {
        dialog.alert('取消失败: ' + (resolveErrorMessage(result, '请重试')))
      }
    } catch (err) {
      dialog.alert('取消失败: ' + err.message)
    }
    setActionLoading(false)
  }

  // 定损接受/拒绝（#1707）：复用通知详情页的 appealsApi.agree + 申诉流程
  const previewImages = (urls, current) => {
    if (env.isMiniProgram) {
      // weapp 走 Taro.previewImage（weapp 页已有）；H5 用 platform 的 previewImage
      previewImage({ urls, current })
    } else {
      previewImage({ urls, current })
    }
  }
  const handleDamageAccept = async (damage) => {
    // #3602：确认框消费后端单一净缺口（shortfall/refund/actual_rent_amount），
    // 禁止前端用 damage_amount − refund 自算。
    const amt = Number(damage.damage_amount || 0)
    const rf = Number(damage.refund || 0)
    const sf = Number(damage.shortfall || 0)
    const rent = Number(damage.actual_rent_amount || 0)
    const ok = await dialog.confirm(
      sf > 0
        ? `定损金额 ¥${formatCents(amt)}，实际租期租金 ¥${formatCents(rent)}，需补缴 ¥${formatCents(sf)}`
        : rf > 0
          ? `定损金额 ¥${formatCents(amt)}，应退 ¥${formatCents(rf)}`
          : `定损金额 ¥${formatCents(amt)}，无额外补缴或退还`
    )
    if (!ok) return
    setActionLoading(true)
    try {
      const resp = await apiFetch(`${baseUrl}/appeals/${damage.report_id}/agree`, { method: 'POST' })
      const result = await resp.json()
      if (result.code === 20000) {
        dialog.toast('已接受定损')
        const reload = await apiFetch(`${baseUrl}/orders/${orderId}`)
        const reloadData = await reload.json()
        if (reloadData.code === 20000) setOrder(reloadData.data)
      } else {
        dialog.alert('操作失败: ' + (resolveErrorMessage(result, '请重试')))
      }
    } catch (err) {
      dialog.alert('操作失败: ' + err.message)
    }
    setActionLoading(false)
  }
  const handleDamageReject = async (damage) => {
    let reason = ''
    if (env.isMiniProgram) {
      reason = (await dialog.showDialog({
        type: 'editable',
        title: t('拒绝定损'),
        message: t('请输入申诉原因'),
        placeholder: t('请输入申诉原因'),
      })) || ''
    } else {
      reason = window.prompt('请输入申诉原因') || ''
    }
    if (!reason) return
    setActionLoading(true)
    try {
      const resp = await apiFetch(`${baseUrl}/appeals`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ damage_report_id: damage.report_id, appeal_reason: reason }),
      })
      const result = await resp.json()
      if (result.code === 20000) {
        dialog.toast('已提交申诉')
        const reload = await apiFetch(`${baseUrl}/orders/${orderId}`)
        const reloadData = await reload.json()
        if (reloadData.code === 20000) setOrder(reloadData.data)
      } else {
        dialog.alert('申诉失败: ' + (resolveErrorMessage(result, '请重试')))
      }
    } catch (err) {
      dialog.alert('申诉失败: ' + err.message)
    }
    setActionLoading(false)
  }

  if (loading) {
    return (
      <View className="min-h-screen pb-20" style={{backgroundColor: '#FDFBF7'}}>
        <H5PageHeader title="订单详情" onBack={() => navigate(-1)} />
        <View className="text-center text-zinc-500 py-12 font-black">加载中...</View>
      </View>
    )
  }

  if (loadError) {
    return (
      <View className="min-h-screen pb-20" style={{backgroundColor: '#FDFBF7'}}>
        {!env.isMiniProgram && (
          <View className="bg-brand-primary text-white px-4 py-4 flex items-center gap-3">
            <Button onClick={() => navigate(-1)}><ArrowLeft size={20} /></Button>
            <Text className="text-lg font-bold">订单详情</Text>
          </View>
        )}
        <View className="text-center py-12 px-6">
          <AlertTriangle size={48} className="mx-auto mb-3 text-red-400" />
          <Text className="block text-zinc-600 mb-4">{loadError}</Text>
          <Button
            onClick={fetchOrder}
            style={{ width: '100%', margin: 0, height: 48, display: 'flex', alignItems: 'center', justifyContent: 'center' }}
          >
            重试
          </Button>
        </View>
      </View>
    )
  }

  if (!order) {
    return (
      <View className="min-h-screen pb-20" style={{backgroundColor: '#FDFBF7'}}>
        <H5PageHeader title="订单详情" onBack={() => navigate(-1)} />
        <View className="text-center text-gray-400 py-12">
          <Package size={48} className="mx-auto mb-3 opacity-50" />
          <Text>订单不存在</Text>
        </View>
      </View>
    )
  }

  const status = order.status || ''
  const statusLabel = STATUS_LABELS[status] || status
  const statusColor = STATUS_COLORS[status] || 'bg-gray-100'
  // Shipping fee is filled by staff at dispatch (#1541); shown only from
  // shipped state onwards, hidden at order time — #1570.
  const pbShippingFee = Number(order.pricing_breakdown?.shipping_fee || 0)
  const showShippingFee = pbShippingFee > 0 && [
    'shipped', 'in_transit', 'in_lease', 'returning', 'returned',
    'completed', 'damage_appealing', 'pending_damage_response',
    'deposit_refunding', 'expired', 'transferred',
  ].includes(status)

  const startDate = formatBeijingDate(order.start_date)
  const endDate = formatBeijingDate(order.end_date)
  const leaseTerm = order.lease_term || 0
  const effStartDate = order.delivered_at || order.start_date
  const rentalDays = (effStartDate && (order.end_date || order.returned_at))
    ? calculateDays(new Date(effStartDate), new Date(order.returned_at || order.end_date))
    : leaseTerm * 30
   const deposit = order.deposit || 0
   const pb = order.pricing_breakdown
   const rentSubtotal = (pb && pb.total_amount) || 0
   const dailyRate = (pb && pb.final_daily_rent) || (pb && pb.base_daily_rent) || 0

   const settlement = order.settlement
   const feeDetail = order.fee_detail
   const hasAccounts = hasSettlementAccounts(feeDetail)
   const paidComposition = hasAccounts ? readPaidComposition(feeDetail, settlement) : null
   const payableComposition = hasAccounts ? readPayableComposition(feeDetail) : null
   const splitAccounts = hasAccounts ? readSplitAccounts(feeDetail) : null
   const payableDamageCents = hasAccounts ? readPayableDamageCents(feeDetail) : 0
   const shortfallDetailRows = hasAccounts ? cashShortfallDetailRows(feeDetail) : []
   const payableSubtotalRaw = feeDetail?.payable_block?.subtotal
   const payableTotalCents = payableSubtotalRaw !== undefined && payableSubtotalRaw !== null
     ? payableSubtotalRaw
     : (feeDetail?.payable_account?.payable_total_cents ?? 0)
   const cashDirection = splitAccounts ? netCashDirectionLabel(splitAccounts.cash.direction) : null
   const statusBadge = settlementStatusBadge(order)
   const staffNotice = staffShortfallNotice(order)

   // Actual rental figures come from the server for ALL statuses (#1739):
   // GetOrder returns actual_rent_days / actual_rent_amount (cents) derived
   // from settlement → pricing breakdown → delivered_at→returned_at × rent.
   // #1803 T3: 金额明细已由 fee_detail 应付段展示；此处仅保留日期/天数补充信息。
   const actualReturnedAt = order.returned_at
   const actualDays = order.actual_rent_days ?? 0

   // #1857: 业务日历日=北京（docs/spec/api/api.md 约定，与后端 time.Local=Asia/Shanghai 对齐）。
   // end_date 为租期末日（含当天），仅当北京今天严格晚于 end_date 才判超期；
   // 天数=北京日历差（与续费/逾期扣费口径一致：今天不计入超期）。不用 calculateDays——
   // 其 UTC 零点起点 × 本地 23:59 终点混用时区会把凌晨收货的超期放大（84ab8ebd: 0→2 天）。
   const todayBJ = bjTodayStr()
   const endDayStr = order.end_date ? order.end_date.slice(0, 10) : ''
   const isOverdue = (status === 'expired' || status === 'in_lease') && endDayStr && endDayStr < todayBJ
   const overdueDaysCalc = isOverdue ? Math.round((Date.parse(todayBJ) - Date.parse(endDayStr)) / 86400000) : 0
   const overdueFee = isOverdue ? (dailyRate > 0 ? dailyRate * overdueDaysCalc : (rentSubtotal / 30) * overdueDaysCalc).toFixed(2) : 0

  const showPayButton = !isStaff && status === 'reserved'
  const showCancelButton = !isStaff && (status === 'reserved' || status === 'paid' || status === 'pending_shipment')
  const showReceiveButton = !isStaff && (status === 'in_transit' || status === 'shipped')
  const showRenewButton = !isStaff && (status === 'in_lease' || status === 'expired')
  const showReturnButton = !isStaff && (status === 'in_lease' || status === 'expired')
  const terminal = ['returning', 'returned', 'completed', 'cancelled', 'transferred']
  const isTerminal = terminal.includes(status)

  const showStaffShip = isStaff && (status === 'paid' || status === 'pending_shipment')
  const showStaffTransit = isStaff && status === 'in_transit'
  // 代收货 (#1693): shipped（最终发货完成）时员工按快递签收情况代用户确认
  // 收货（填写实际到货时间，租期按此起算）。in_transit 为网点间流转，不代收货。
  const showStaffDeliver = isStaff && status === 'shipped'
  const showStaffReceive = isStaff && status === 'returning' && !order.settlement?.payable_shortfall
  const showStaffRefund = isStaff && status === 'deposit_refunding'
  // Staff cancel only on cancellable states (paid/pending_shipment) —
  // grouped with ship action, NOT in the guarantor panel (#1623).
  const showStaffCancel = isStaff && order.deposit_waived && (status === 'paid' || status === 'pending_shipment')

  return (
    <View className="h-screen flex flex-col" style={{backgroundColor: '#FDFBF7'}}>
      <H5PageHeader title="订单详情" onBack={() => navigate(-1)} />

      <ScrollView className="flex-1 overflow-y-auto">
      {/* Order ID + Status */}
      <View className="bg-white mx-4 mt-3 rounded-2xl shadow-sm p-4">
        <View className="flex items-center justify-between min-w-0 mb-2">
          <Text className="text-base font-black text-black">订单编号</Text>
          <Text className={`text-xs px-3 py-1 rounded-full font-black flex-shrink-0 ${statusColor}`}>
            {statusLabel}
          </Text>
        </View>
        <Text className="text-xs font-black text-black tracking-wide truncate">{id}</Text>
      </View>

      {/* Overdue warning */}
      {isOverdue && (
        <View className="mx-4 mt-3 bg-red-50 border border-red-200 rounded-xl p-4">
          <View className="flex items-start gap-3">
            <AlertTriangle size={20} className="text-red-500 mt-0.5" />
            <View>
              <Text className="text-sm font-black text-red-700">租约已超期</Text>
              <Text className="text-xs text-red-600 mt-1">
                超期 {overdueDaysCalc} 天 · 累计逾期费 ¥{formatCents((overdueFee || 0))}
                <Text className="block mt-0.5">（¥{formatCents(Number(dailyRate))}/天）</Text>
              </Text>
            </View>
          </View>
        </View>
      )}

      {/* #1792 T4: 核身警告条（仅未发货订单展示，已发货不展示） */}
      {(status === 'paid' || status === 'pending_shipment') && order.user_id_verify_status && (
        <View className="mx-4 mt-3">
          <VerifyWarningBar status={order.user_id_verify_status} scenario={identityScenario ?? order.identity_scenario} substate={identitySubstate || order.identity_scenario_substate || ''} second_doc_status={secondDocStatus || order.id_photo_other_status || ''} surface="order" navigate={navigate} />
        </View>
      )}

      {/* Instrument Info */}
      <View className="mx-4">{instrument && <InstrumentInfo instrument={instrument} onClick={() => navigate(`/instrument?id=${instrument.id}`)} />}</View>

      {/* Customer Info */}
      <View className="bg-white mx-4 mt-3 rounded-2xl shadow-sm p-4">
        <Text className="text-base font-black text-black mb-3">配送信息</Text>
        <View style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
          <View className="flex items-start gap-3">
            <User size={18} className="text-zinc-400 mt-0.5" />
            <View className="flex items-start flex-1 min-w-0">
              <Text className="text-xs font-bold text-zinc-400 w-16 flex-shrink-0">下单人</Text>
              <View>
                <Text className="text-sm font-black text-black">{order.user_name || '-'}</Text>
                {order.user_phone && <Text className="text-xs text-zinc-500">{order.user_phone}</Text>}
              </View>
            </View>
          </View>
          <View className="flex items-start gap-3">
            <MapPin size={18} className="text-zinc-400 mt-0.5" />
            <View className="flex items-start flex-1 min-w-0">
              <Text className="text-xs font-bold text-zinc-400 w-16 flex-shrink-0">收货地址</Text>
              <Text className="text-sm font-medium text-black">{formatDeliveryAddress(order.delivery_address) || '-'}</Text>
            </View>
          </View>
          {/* #1937: 受控商户 —— 「合作商户」占位 + 中转网点地址（对齐 ReturnConfirm 既有实现） */}
          {order.transit_info && (
            <View className="flex items-start gap-3">
              <MapPin size={18} className="text-zinc-400 mt-0.5" />
              <View className="flex items-start flex-1 min-w-0">
                <Text className="text-xs font-bold text-zinc-400 w-16 flex-shrink-0">中转网点</Text>
                <View>
                  <Text className="text-sm font-medium text-black">{order.merchant_name || '合作商户'}</Text>
                  {order.transit_info.contact && <Text className="text-xs text-zinc-500">{order.transit_info.contact}</Text>}
                  {order.transit_info.phone && <Text className="text-xs text-zinc-500">{order.transit_info.phone}</Text>}
                  {order.transit_info.address && <Text className="text-xs text-zinc-500">{order.transit_info.address}</Text>}
                </View>
              </View>
            </View>
          )}
        </View>
      </View>

      {/* Lease Info */}
      <LeaseInfo
        status={status}
        startDate={order.start_date}
        endDate={order.returned_at || order.end_date}
        deliveredAt={order.delivered_at}
        dailyRate={pb?.final_daily_rent || pb?.base_daily_rent || 0}
        rentDays={rentalDays || pb?.rent_days || 0}
        createdAt={order.created_at}
        orderId={order.id}
        paidAt={order.paid_at}
      />

      {/* Fee Info */}
      <View className="bg-white mx-4 mt-3 rounded-2xl shadow-sm p-4">
        <Text className="text-base font-black text-black mb-4">费用信息</Text>
        <View style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
          {/* #3747: 四段式金额区（实付部分 / 实际应付部分 / 分账结算 / 状态在执行后卡） */}
          {order.fee_detail && (
            <>
              {/* ① 实付部分 */}
              <View data-testid="settlement-section-paid">
                <View
                  data-testid="settlement-toggle-paid"
                  role="button"
                  aria-expanded={paidExpanded}
                  onClick={() => setPaidExpanded((v) => !v)}
                  className="flex items-center justify-between mt-3 cursor-pointer"
                >
                  <Text data-testid="settlement-title-paid" className="text-sm font-black" style={{ color: SETTLEMENT_COLORS.black }}>{SETTLEMENT_TEXT.sections.paid}</Text>
                  <Text data-testid="settlement-toggle-icon-paid" className="text-sm font-black" style={{ color: SETTLEMENT_COLORS.black }}>{sectionToggleSymbol(paidExpanded)}</Text>
                </View>
                {paidExpanded && (
                <View data-testid="settlement-content-paid">
                <FeeRow
                  label={`${SETTLEMENT_TEXT.labels.contractRent}${order.fee_detail.paid_block?.contract_rent?.date ? `（${formatBeijingDate(order.fee_detail.paid_block.contract_rent.date)}）` : ''}`}
                  value={formatMoney(order.fee_detail.paid_block?.contract_rent?.amount)}
                  valueColor={SETTLEMENT_COLORS.black}
                />
                {(order.fee_detail.paid_block?.contract_rent?.tiers || []).map((tier, i) => (
                  <FeeRow
                    key={`ct-${i}`}
                    indent
                    label={`第${tier.tier}阶梯 ¥${formatCents(Number(tier.rate))}/天 × ${tier.days}天`}
                    value={formatMoney(tier.subtotal)}
                    valueColor={SETTLEMENT_COLORS.gray}
                  />
                ))}
                {Number(order.fee_detail.paid_block?.contract_rent?.discount_amount) > 0 && (
                  <FeeRow
                    indent
                    label={SETTLEMENT_TEXT.labels.couponDiscount}
                    value={`−¥${formatCents(Number(order.fee_detail.paid_block.contract_rent.discount_amount))}`}
                    valueColor={SETTLEMENT_COLORS.green}
                  />
                )}
                <FeeRow
                  label={Number(order.fee_detail.paid_block?.deposit?.amount) === 0 ? SETTLEMENT_TEXT.labels.depositWaived : SETTLEMENT_TEXT.labels.deposit}
                  value={formatMoney(order.fee_detail.paid_block?.deposit?.amount)}
                  valueColor={Number(order.fee_detail.paid_block?.deposit?.amount) === 0 ? SETTLEMENT_COLORS.gray : SETTLEMENT_COLORS.black}
                />
                {(order.fee_detail.paid_block?.renewals || []).map((r, i) => (
                  <View key={`ren-${i}`}>
                    <FeeRow label={`${SETTLEMENT_TEXT.labels.renewal} ${formatMoney(r.amount)}`} valueColor={SETTLEMENT_COLORS.black} />
                    {(r.tiers || []).map((tier, j) => (
                      <FeeRow
                        key={`rt-${j}`}
                        indent
                        label={`第${tier.tier}阶梯 ¥${formatCents(Number(tier.rate))}/天 × ${tier.days}天`}
                        value={formatMoney(tier.subtotal)}
                        valueColor={SETTLEMENT_COLORS.gray}
                      />
                    ))}
                    {Number(r.discount_amount) > 0 && (
                      <FeeRow
                        indent
                        label={SETTLEMENT_TEXT.labels.couponDiscount}
                        value={`−¥${formatCents(Number(r.discount_amount))}`}
                        valueColor={SETTLEMENT_COLORS.green}
                      />
                    )}
                  </View>
                ))}
                <FeeRow
                  bold
                  topBorder
                  label={SETTLEMENT_TEXT.labels.totalPaid}
                  value={formatMoney(order.fee_detail.paid_block?.subtotal || 0)}
                  valueTestId="amount-total-paid"
                  valueColor={SETTLEMENT_COLORS.black}
                />
                {hasAccounts && (
                  <View data-testid="settlement-paid-composition">
                    <Text className="text-xs font-bold text-zinc-400 mt-2">{SETTLEMENT_TEXT.labels.paymentComposition}</Text>
                    <FeeRow
                      indent
                      label={SETTLEMENT_TEXT.labels.pointsUsed}
                      valueTestId="amount-points-used"
                      valueColor={paidComposition.pointsUsed === 0 ? SETTLEMENT_COLORS.gray : SETTLEMENT_COLORS.black}
                      value={(
                        <>
                          {formatPoints(paidComposition.pointsUsed)}
                          <Text data-testid="amount-points-used-face" style={{ color: SETTLEMENT_COLORS.gray }}>（面值 ¥{formatCents(paidComposition.pointsUsedFaceCents)}）</Text>
                        </>
                      )}
                    />
                    <FeeRow
                      indent
                      label={SETTLEMENT_TEXT.labels.cashPaid}
                      valueTestId="amount-cash-paid"
                      value={formatMoney(paidComposition.cashPaidCollectedCents)}
                      valueColor={paidComposition.cashPaidCollectedCents === 0 ? SETTLEMENT_COLORS.gray : SETTLEMENT_COLORS.black}
                    />
                    {paidComposition.prepaidUsedCents > 0 && (
                      <FeeRow
                        indent
                        label={SETTLEMENT_TEXT.labels.prepaidPoints}
                        valueTestId="amount-prepaid-used"
                        value={formatMoney(paidComposition.prepaidUsedCents)}
                        valueColor={SETTLEMENT_COLORS.black}
                      />
                    )}
                  </View>
                )}
                </View>
                )}
              </View>

              {/* ② 实际应付部分 */}
              <View data-testid="settlement-section-payable">
                <View
                  data-testid="settlement-toggle-payable"
                  role="button"
                  aria-expanded={payableExpanded}
                  onClick={() => setPayableExpanded((v) => !v)}
                  className="flex items-center justify-between mt-3 cursor-pointer"
                >
                  <Text data-testid="settlement-title-payable" className="text-sm font-black" style={{ color: SETTLEMENT_COLORS.black }}>{SETTLEMENT_TEXT.sections.payable}</Text>
                  <Text data-testid="settlement-toggle-icon-payable" className="text-sm font-black" style={{ color: SETTLEMENT_COLORS.black }}>{sectionToggleSymbol(payableExpanded)}</Text>
                </View>
                {payableExpanded && (
                <View data-testid="settlement-content-payable">
                <FeeRow
                  label={SETTLEMENT_TEXT.labels.actualRent}
                  value={formatMoney(order.fee_detail.payable_block?.actual_rent?.amount)}
                  valueColor={SETTLEMENT_COLORS.black}
                />
                {(order.fee_detail.payable_block?.actual_rent?.tiers || []).map((tier, i) => (
                  <FeeRow
                    key={`pr-${i}`}
                    indent
                    label={`第${tier.tier}阶梯 ¥${formatCents(Number(tier.rate))}/天 × ${tier.days}天`}
                    value={formatMoney(tier.subtotal)}
                    valueColor={SETTLEMENT_COLORS.gray}
                  />
                ))}
                {Number(order.fee_detail.payable_block?.discount_amount) > 0 && (
                  <FeeRow
                    indent
                    label={SETTLEMENT_TEXT.labels.couponDiscount}
                    value={`−¥${formatCents(Number(order.fee_detail.payable_block.discount_amount))}`}
                    valueColor={SETTLEMENT_COLORS.green}
                  />
                )}
                {Number(order.fee_detail.payable_block?.overdue_fee?.amount) > 0 && (
                  <FeeRow
                    label={`${SETTLEMENT_TEXT.labels.overdueFee}${Number(order.fee_detail.payable_block.overdue_fee.days) > 0 ? `（${order.fee_detail.payable_block.overdue_fee.days}天）` : ''}`}
                    value={formatMoney(order.fee_detail.payable_block.overdue_fee.amount)}
                    valueTestId="amount-overdue-fee"
                    valueColor={SETTLEMENT_COLORS.red}
                  />
                )}
                {/* #1934: 受控商户中转单 → 物流费为多段加和单一项（logistics_fee_total），覆盖段级 shipping_fee 展示 */}
                {Number(order.logistics_fee_total) > 0 ? (
                  <FeeRow
                    label={SETTLEMENT_TEXT.labels.shippingFeeTotal}
                    value={formatMoney(order.logistics_fee_total)}
                    valueTestId="amount-shipping-fee"
                    valueColor={SETTLEMENT_COLORS.black}
                  />
                ) : Number(order.fee_detail.payable_block?.shipping_fee?.amount) > 0 ? (
                  <FeeRow
                    label={SETTLEMENT_TEXT.labels.shippingFee}
                    value={formatMoney(order.fee_detail.payable_block.shipping_fee.amount)}
                    valueTestId="amount-shipping-fee"
                    valueColor={SETTLEMENT_COLORS.black}
                  />
                ) : null}
                {hasAccounts && payableDamageCents > 0 && (
                  <FeeRow
                    label={SETTLEMENT_TEXT.labels.damageFee}
                    value={formatMoney(payableDamageCents)}
                    valueTestId="amount-damage"
                    valueColor={SETTLEMENT_COLORS.red}
                  />
                )}
                <FeeRow
                  bold
                  topBorder
                  label={SETTLEMENT_TEXT.labels.totalPayable}
                  value={formatMoney(payableTotalCents)}
                  valueTestId="amount-total-payable"
                  valueColor={SETTLEMENT_COLORS.black}
                />
                {hasAccounts && (
                  <View data-testid="settlement-payable-composition">
                    <Text className="text-xs font-bold text-zinc-400 mt-2">{SETTLEMENT_TEXT.labels.paymentComposition}</Text>
                    <FeeRow
                      indent
                      label={SETTLEMENT_TEXT.labels.pointsUsed}
                      valueTestId="amount-points-consumed"
                      valueColor={payableComposition.pointsConsumed === 0 ? SETTLEMENT_COLORS.gray : SETTLEMENT_COLORS.black}
                      value={(
                        <>
                          {formatPoints(payableComposition.pointsConsumed)}
                          <Text data-testid="amount-points-consumed-face" style={{ color: SETTLEMENT_COLORS.gray }}>（面值 ¥{formatCents(payableComposition.pointsConsumedFaceCents)}）</Text>
                        </>
                      )}
                    />
                    <FeeRow
                      indent
                      label={SETTLEMENT_TEXT.labels.cashPayable}
                      valueTestId="amount-cash-payable"
                      value={formatMoney(payableComposition.cashPayableCents)}
                      valueColor={payableComposition.cashPayableCents === 0 ? SETTLEMENT_COLORS.gray : SETTLEMENT_COLORS.black}
                    />
                  </View>
                )}
                </View>
                )}
              </View>

              {/* ③ 分账结算（乐币明细 + 现金明细，方向唯一） */}
              {hasAccounts && (
                <View data-testid="settlement-section-split">
                  <View
                    data-testid="settlement-toggle-split"
                    role="button"
                    aria-expanded={splitExpanded}
                    onClick={() => setSplitExpanded((v) => !v)}
                    className="flex items-center justify-between mt-3 cursor-pointer"
                  >
                    <Text data-testid="settlement-title-split" className="text-sm font-black" style={{ color: SETTLEMENT_COLORS.black }}>{SETTLEMENT_TEXT.sections.split}</Text>
                    <Text data-testid="settlement-toggle-icon-split" className="text-sm font-black" style={{ color: SETTLEMENT_COLORS.black }}>{sectionToggleSymbol(splitExpanded)}</Text>
                  </View>
                  {splitExpanded && (
                  <View data-testid="settlement-content-split">
                  <Text className="text-xs font-bold text-zinc-400 mt-2">{SETTLEMENT_TEXT.split.points}</Text>
                  <FeeRow
                    label={SETTLEMENT_TEXT.labels.splitPointsUsed}
                    value={formatPoints(splitAccounts.points.used)}
                    valueTestId="amount-points-used-split"
                    valueColor={splitAccounts.points.used === 0 ? SETTLEMENT_COLORS.gray : SETTLEMENT_COLORS.black}
                  />
                  <FeeRow
                    label={SETTLEMENT_TEXT.labels.splitPointsConsumed}
                    valueTestId="amount-points-consumed-split"
                    valueColor={splitAccounts.points.consumed === 0 ? SETTLEMENT_COLORS.gray : SETTLEMENT_COLORS.black}
                    value={(
                      <>
                        {formatPoints(splitAccounts.points.consumed)}
                        <Text data-testid="amount-points-consumed-split-face" style={{ color: SETTLEMENT_COLORS.gray }}>（面值 ¥{formatCents(splitAccounts.points.consumedCents)}）</Text>
                      </>
                    )}
                  />
                  <FeeRow
                    label={SETTLEMENT_TEXT.labels.splitPointsRefund}
                    valueTestId="amount-points-refunded"
                    valueColor={splitAccounts.points.refund > 0 ? SETTLEMENT_COLORS.green : SETTLEMENT_COLORS.gray}
                    value={(
                      <>
                        {formatPoints(splitAccounts.points.refund)}
                        <Text data-testid="amount-points-refunded-face" style={{ color: SETTLEMENT_COLORS.gray }}>（面值 ¥{formatCents(splitAccounts.points.refundCents)}）</Text>
                      </>
                    )}
                  />
                  <Text className="text-xs font-bold text-zinc-400 mt-2">{SETTLEMENT_TEXT.split.cash}</Text>
                  <FeeRow
                    label={SETTLEMENT_TEXT.labels.cashCollected}
                    value={formatMoney(splitAccounts.cash.collectedCents)}
                    valueTestId="amount-cash-collected"
                    valueColor={splitAccounts.cash.collectedCents === 0 ? SETTLEMENT_COLORS.gray : SETTLEMENT_COLORS.black}
                  />
                  {cashDirection && cashDirection.key === 'refund' && (
                    <FeeRow
                      label={cashDirection.label}
                      value={formatMoney(splitAccounts.cash.refundableCents)}
                      valueTestId="amount-cash-refund"
                      valueColor={SETTLEMENT_COLORS.green}
                    />
                  )}
                  {cashDirection && cashDirection.key === 'shortfall' && (
                    <>
                      <FeeRow
                        label={cashDirection.label}
                        value={formatMoney(splitAccounts.cash.shortfallCents)}
                        valueTestId="amount-cash-shortfall"
                        valueColor={SETTLEMENT_COLORS.red}
                      />
                      {shortfallDetailRows.map((row) => (
                        <FeeRow
                          key={row.key}
                          indent
                          label={row.label}
                          value={formatMoney(row.cents)}
                          valueTestId={`cash-detail-${row.key}`}
                          valueColor={SETTLEMENT_COLORS.red}
                        />
                      ))}
                    </>
                  )}
                  {cashDirection && cashDirection.key === 'none' && (
                    <Text data-testid="cash-direction-none" style={{ color: SETTLEMENT_COLORS.gray, fontSize: 13 }}>{cashDirection.label}</Text>
                  )}
                  </View>
                  )}
                </View>
              )}
            </>
          )}

          {/* ① 实付金额（fallback：无 fee_detail 的旧订单/异常） */}
          {!order.fee_detail && order.payment_records?.length > 0 && (
            <>
              <Text className="text-xs font-bold text-zinc-400 mt-3">实付金额</Text>
              {order.payment_records.map(pr => {
                // #1856: waived（优惠码全免）记录不作为支付行——减免金额以
                // 「优惠券抵扣」呈现，零减免的异常记录直接隐藏。
                const isWaived = pr.method === 'waived'
                const couponDiscount = Number(pr.coupon_discount || 0)
                if (isWaived && couponDiscount <= 0) return null
                return (
                  <View key={pr.id} className="flex justify-between text-sm">
                    <Text className="text-zinc-500 font-medium">{isWaived ? '优惠券抵扣' : formatPayMethod(pr.method)}</Text>
                    <Text className="text-zinc-400 text-xs flex-shrink-0 ml-auto mr-2">{pr.created_at ? String(pr.created_at).slice(5, 16) : ''}</Text>
                    <Text className={`font-black flex-shrink-0 whitespace-nowrap ${isWaived ? 'text-green-600' : 'text-black'}`}>
                      {isWaived ? `-¥${formatCents(couponDiscount)}` : `¥${formatCents(Number(pr.amount))}`}
                    </Text>
                  </View>
                )
              })}
              <View className="flex justify-between text-sm border-t border-zinc-100 pt-1">
                <Text className="text-zinc-500 font-medium">实付合计</Text>
                <Text className="text-black font-black flex-shrink-0 ml-auto whitespace-nowrap">¥{formatCents(order.payment_records.filter(p => p.method !== 'waived').reduce((s, p) => s + Number(p.amount || 0), 0))}</Text>
              </View>
            </>
          )}

          {/* ② 实际租期与结束日期（金额明细已由 fee_detail 应付段展示，#1803 T3 去双口径） */}
          {(actualReturnedAt || actualDays > 0) && (
            <>
              <Text className="text-xs font-bold text-zinc-400 mt-2">实际租期与结束日期</Text>
              {actualReturnedAt && (
                <View className="flex justify-between text-sm">
                  <Text className="text-zinc-500 font-medium">实际结束日期</Text>
                  <Text className="text-black font-black flex-shrink-0 ml-auto whitespace-nowrap">{formatBeijingDate(actualReturnedAt)}</Text>
                </View>
              )}
              {actualDays > 0 && (
                <View className="flex justify-between text-sm">
                  <Text className="text-zinc-500 font-medium">实际租期</Text>
                  <Text className="text-black font-black flex-shrink-0 ml-auto whitespace-nowrap">{actualDays} 天</Text>
                </View>
              )}
            </>
          )}

          {/* 定损费用预览（#1707）：待回应定损态由后端 damage 对象返回 */}
          {order.damage && (
            <View className="mt-2 border-t border-dashed border-zinc-200 pt-2">
              <Text className="text-xs font-bold text-zinc-400 mb-1">定损费用预览</Text>
              {order.damage.actual_rent_days > 0 && (
                <View className="flex justify-between text-sm">
                  <Text className="text-zinc-500 font-medium">实际租期</Text>
                  <Text className="text-zinc-900 font-black flex-shrink-0 ml-auto whitespace-nowrap">{order.damage.actual_rent_days} 天</Text>
                </View>
              )}
              {Number(order.damage.actual_rent_amount) > 0 && (
                <View className="flex justify-between text-sm">
                  <Text className="text-zinc-500 font-medium">实际租金</Text>
                  <Text className="text-zinc-900 font-black flex-shrink-0 ml-auto whitespace-nowrap">¥{formatCents(Number(order.damage.actual_rent_amount))}</Text>
                </View>
              )}
              <View className="flex justify-between text-sm">
                <Text className="text-zinc-500 font-medium">
                  赔偿金额
                  {/* #1852 B2：未回应/申诉中标注——直观提示当前为预扣，回应后生效 */}
                  {order.damage.status === 'pending' && <Text className="text-zinc-400 font-normal">（等待回应中）</Text>}
                  {order.damage.status === 'appealed' && <Text className="text-zinc-400 font-normal">（申诉中）</Text>}
                </Text>
                <Text className="text-red-600 font-black flex-shrink-0 ml-auto whitespace-nowrap">¥{formatCents(Number(order.damage.damage_amount))}</Text>
              </View>
              {Number(order.damage.refund) > 0 && (
                <View className="flex justify-between text-sm">
                  <Text className="text-zinc-500 font-medium">退款</Text>
                  <Text className="text-green-600 font-black flex-shrink-0 ml-auto whitespace-nowrap">¥{formatCents(Number(order.damage.refund))}</Text>
                </View>
              )}
              {Number(order.damage.shortfall) > 0 && (
                <View className="flex justify-between text-sm">
                  <Text className="text-zinc-500 font-medium">应补缴</Text>
                  <Text className="text-red-600 font-black flex-shrink-0 ml-auto whitespace-nowrap">¥{formatCents(Number(order.damage.shortfall))}</Text>
                </View>
              )}
            </View>
          )}

          {/* 合同快照 (collapsed) */}
          {(order.pricing_breakdown && typeof order.pricing_breakdown === 'object') && (
            <View className="mt-3 border-t border-dashed border-zinc-200 pt-2">
              <View
                className="flex justify-between items-center cursor-pointer"
                onClick={() => setShowContract(!showContract)}
              >
                <Text className="text-sm font-bold text-zinc-500">合同快照</Text>
                <Text className="text-xs text-zinc-400">{showContract ? '收起 ▲' : '展开 ▼'}</Text>
              </View>
              {showContract && (
                <View style={{ display: 'flex', flexDirection: 'column', gap: 8 }} className="mt-2">
                  {order.pricing_breakdown.rent_days && (
                    <View className="flex justify-between text-sm">
                      <Text className="text-zinc-500 font-medium">合同租期（天）</Text>
                      <Text className="text-black font-black flex-shrink-0 ml-auto whitespace-nowrap">{order.pricing_breakdown.rent_days}</Text>
                    </View>
                  )}
                  {/* Tier-by-tier breakdown */}
                  {(order.pricing_breakdown.pricing_tiers?.length > 0 || (pb?.rent_days && pb?.base_daily_rent)) && (() => {
                    const tiers = order.pricing_breakdown.pricing_tiers || []
                    const days = order.pricing_breakdown.rent_days
                    const baseRate = order.pricing_breakdown.base_daily_rent || order.pricing_breakdown.final_daily_rent || 0
                    let remaining = days
                    let prevMax = 0
                    const rows = []
                    const tierList = tiers.length > 0 ? tiers : [{ days_max: -1, daily_rate: baseRate }]
                    for (const tier of tierList) {
                      const tierDays = tier.days_max > 0 ? tier.days_max - prevMax : remaining
                      const segDays = Math.min(tierDays, remaining)
                      if (segDays <= 0) break
                      const rate = tier.daily_rate || baseRate
                      const segAmount = segDays * rate
                      const startDay = prevMax + 1
                      const endDay = startDay + segDays - 1
                      const range = segDays === 1 ? `${startDay}天` : `${startDay}-${endDay}天`
                      rows.push({ range, rate, segDays, segAmount })
                      remaining -= segDays
                      prevMax = tier.days_max > 0 ? tier.days_max : prevMax + segDays
                    }
                    return (
                      <View className="text-xs text-zinc-400 pl-2 pb-1 border-b border-dashed">
                        {rows.map((r, i) => (
                          <Text key={i} className="block">
                            {r.range}: ¥{formatCents(Number(r.rate || 0))}/天 × {r.segDays}天 = ¥{formatCents(Number(r.segAmount || 0))}
                          </Text>
                        ))}
                      </View>
                    )
                  })()}
                  {order.pricing_breakdown.total_amount && (
                    <View className="flex justify-between text-sm">
                      <Text className="text-zinc-500 font-medium">合同总额</Text>
                      <Text className="text-black font-black flex-shrink-0 ml-auto whitespace-nowrap">¥{formatCents((order.pricing_breakdown.total_amount || 0))}</Text>
                    </View>
                  )}
                  {deposit > 0 && !order.deposit_waived && (
                    <>
                    <View className="flex justify-between text-sm">
                      <Text className="text-zinc-500 font-medium">押金</Text>
                      <Text className="text-black font-black flex-shrink-0 ml-auto whitespace-nowrap">¥{formatCents((deposit || 0))}</Text>
                    </View>
                    {order.pricing_breakdown.deposit_method && (
                      <Text className="text-zinc-400 text-right -mt-1">
                        {order.pricing_breakdown.deposit_method === 'total_price'
                          ? `原价 ¥${formatCents((order.pricing_breakdown.total_price || 0 || 0))} × ${order.pricing_breakdown.deposit_ratio || 0}`
                          : (order.pricing_breakdown.deposit_multiplier > 0
                              ? `日租金 ¥${formatCents((order.pricing_breakdown.base_daily_rent || 0 || 0))} × ${order.pricing_breakdown.deposit_multiplier}`
                              : '')}
                      </Text>
                    )}
                    </>
                  )}
                  {order.deposit_waived && (
                    <View className="flex justify-between text-sm">
                      <Text className="text-zinc-500 font-medium">押金</Text>
                      <Text className="text-green-600 font-black flex-shrink-0 ml-auto whitespace-nowrap">免押金</Text>
                    </View>
                  )}
                  {/* #1934: 员工端物流费含中转全部段（logistics_fee_total 覆盖 pb 单段） */}
                  {showShippingFee && Number(order.logistics_fee_total) > 0 ? (
                    <View className="flex justify-between text-sm">
                      <Text className="text-zinc-500 font-medium">物流费（各段合计）</Text>
                      <Text className="text-black font-black flex-shrink-0 ml-auto whitespace-nowrap">¥{formatCents(Number(order.logistics_fee_total))}</Text>
                    </View>
                  ) : showShippingFee && pbShippingFee > 0 ? (
                    <View className="flex justify-between text-sm">
                      <Text className="text-zinc-500 font-medium">物流费</Text>
                      <Text className="text-black font-black flex-shrink-0 ml-auto whitespace-nowrap">¥{formatCents(pbShippingFee)}</Text>
                    </View>
                  ) : null}
                </View>
              )}
            </View>
          )}
        </View>
      </View>

      {/* Guarantor info (deposit-free orders, #1557) */}
      {order.deposit_waived && (
        <View className="bg-white mx-4 mt-3 rounded-2xl shadow-sm p-4">
          <Text className="text-base font-black text-black mb-3">担保人信息</Text>
          {(order.guarantors || []).length > 0 ? order.guarantors.map((g, i) => (
            <View key={g.id || i} className="bg-gray-50 rounded-lg p-2.5 mb-2">
              <Text className="block text-sm font-semibold text-black">{g.name} · {g.phone}</Text>
              {(g.company || g.title) && <Text className="block text-xs text-zinc-500 mt-0.5">{[g.company, g.title].filter(Boolean).join(' / ')}</Text>}
              {g.address && <Text className="block text-xs text-zinc-500 mt-0.5">{g.address}</Text>}
            </View>
          )) : (
            <Text className="text-xs text-zinc-400">暂无担保人信息</Text>
          )}
          {/* #1867: uploaded recommendation letter for staff review */}
          {order.recommendation_letter && (
            <View className="bg-gray-50 rounded-lg p-2.5" onClick={() => {
              const abs = order.recommendation_letter.startsWith('http')
                ? order.recommendation_letter
                : `${(env.apiBaseUrl || '').replace(/\/api\/?$/, '')}${order.recommendation_letter}`
              if (env.isMiniProgram) Taro.previewImage({ urls: [abs] })
              else previewImage({ urls: [abs] })
            }}>
              <Text className="block text-sm font-semibold text-black">✍️ 推荐信</Text>
              <Text className="block text-xs text-blue-500 mt-0.5">点击查看</Text>
            </View>
          )}
        </View>
      )}

      {/* #3747 第四段：结算状态与操作 */}
      {settlement && (
      <View data-testid="settlement-section-status" className="bg-white mx-4 mt-3 rounded-2xl shadow-sm p-4">
        <View className="flex items-center justify-between mb-3">
          <Text data-testid="settlement-title-status" className="text-base font-black text-black" style={{ color: SETTLEMENT_COLORS.black }}>{SETTLEMENT_TEXT.sections.status}</Text>
          {statusBadge && (
            <Text data-testid="settlement-status-badge" className="text-xs px-3 py-1 rounded-full font-black flex-shrink-0" style={{ color: statusBadge.color }}>
              {statusBadge.text}
            </Text>
          )}
        </View>
        <View style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
          {settlement.refund_method && (
          <View className="flex justify-between text-sm">
            <Text className="text-zinc-500 font-medium">{SETTLEMENT_TEXT.labels.refundMethod}</Text>
            <Text data-testid="refund-method" className="text-black font-black flex-shrink-0 ml-auto whitespace-nowrap">{formatRefundMethodLabel(settlement.refund_method)}</Text>
          </View>
          )}
           {settlement.refund_status && (
           <View className="flex justify-between text-sm">
             <Text className="text-zinc-500 font-medium">{SETTLEMENT_TEXT.labels.refundStatus}</Text>
             <Text
               data-testid="refund-status-text"
               className="font-black flex-shrink-0 ml-auto whitespace-nowrap"
               style={{ color: refundStatusColor(settlement, order.fee_detail) }}
             >
               {refundStatusText(settlement, order.fee_detail)}
             </Text>
           </View>
           )}
            {Number(settlement.payable_shortfall) > 0 && (
            <>
            <View className="flex justify-between text-sm">
              <Text className="text-zinc-500 font-medium">{SETTLEMENT_TEXT.labels.shortfallDue}</Text>
              <Text data-testid="amount-payable-shortfall" style={{ color: SETTLEMENT_COLORS.red }} className="font-black flex-shrink-0 ml-auto whitespace-nowrap">{formatMoney(settlement.payable_shortfall)}</Text>
            </View>
            {!isStaff ? (
              /* #1920: 小胶囊改全宽主按钮，文案带金额，真机可读可点；#3609: 顾客侧 CTA 不进员工界面 */
              <View
                data-testid="shortfall-pay-cta"
                className="w-full py-3 bg-red-500 text-white rounded-2xl font-black flex items-center justify-center gap-2 mt-2"
                onClick={() => navigate(`/payment?type=payment_shortfall&id=${orderId}`)}
              >
                {SETTLEMENT_TEXT.labels.goPayShortfall} {formatMoney(settlement.payable_shortfall)}
              </View>
            ) : (
              <Text data-testid="shortfall-staff-hint" style={{ color: SETTLEMENT_COLORS.orange }} className="font-medium">
                {SETTLEMENT_TEXT.labels.staffPendingShortfall}
              </Text>
            )}
            </>
            )}
            {isStaff && staffNotice.state === 'paid' && (
              <Text data-testid="shortfall-staff-paid-hint" style={{ color: SETTLEMENT_COLORS.green }} className="font-medium">
                {SETTLEMENT_TEXT.labels.staffPaidShortfall} {formatMoney(staffNotice.amount)}
              </Text>
            )}
        </View>
      </View>
      )}

      {/* 收支明细 — completed/returned orders */}
      {['completed', 'returned'].includes(order?.status) && (order?.payment_records?.length > 0 || order?.refund_records?.length > 0) && (
        <View className="bg-white mx-4 mt-3 rounded-2xl shadow-sm p-4">
          <Text className="text-base font-black text-black mb-3">收支明细</Text>
          <View style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
            {order?.payment_records?.length > 0 && (
              <>
                <Text className="text-xs font-bold text-zinc-400">支付记录</Text>
                {order.payment_records.map(pr => {
                  // #1856: waived（优惠码全免）记录不作为支付行——减免金额以
                  // 「优惠券抵扣」呈现，零减免的异常记录直接隐藏。
                  const isWaived = pr.method === 'waived'
                  const couponDiscount = Number(pr.coupon_discount || 0)
                  if (isWaived && couponDiscount <= 0) return null
                  return (
                    <View key={pr.id} className="flex justify-between text-sm">
                      <Text className="text-zinc-500 font-medium">{isWaived ? '优惠券抵扣' : formatPayMethod(pr.method)}</Text>
                      <Text className="text-zinc-400 text-xs flex-shrink-0 ml-auto mr-2">{pr.created_at ? String(pr.created_at).slice(5, 16) : ''}</Text>
                      <Text className={`font-black flex-shrink-0 whitespace-nowrap ${isWaived ? 'text-green-600' : 'text-black'}`}>
                        {isWaived ? `-¥${formatCents(couponDiscount)}` : `¥${formatCents(Number(pr.amount))}`}
                      </Text>
                    </View>
                  )
                })}
                <View className="flex justify-between text-sm border-t border-zinc-100 pt-1">
                  <Text className="text-zinc-500 font-medium">支付合计</Text>
                  <Text className="text-black font-black flex-shrink-0 ml-auto whitespace-nowrap">¥{formatCents(order.payment_records.filter(p => p.method !== 'waived').reduce((s, p) => s + Number(p.amount || 0), 0))}</Text>
                </View>
              </>
            )}
            {order?.refund_records?.some(rf => Number(rf.amount) > 0) && (
              <>
                <Text className="text-xs font-bold text-zinc-400 mt-2">退款记录</Text>
                {['cash', 'points', 'other'].map((channel) => {
                  const rows = order.refund_records.filter(rf => Number(rf.amount) > 0 && refundChannelOf(rf.method) === channel)
                  if (rows.length === 0) return null
                  return (
                    <View key={channel} data-testid={`refund-channel-${channel}`}>
                      <Text className="text-xs font-bold text-zinc-400 mt-1">{REFUND_CHANNEL_LABELS[channel]}</Text>
                      {rows.map(rf => (
                        <View key={rf.id} className="flex justify-between text-sm">
                          <Text className="text-zinc-500 font-medium">{formatRefundMethodLabel(rf.method)}</Text>
                          <Text className="text-zinc-400 text-xs flex-shrink-0 ml-auto mr-2">{rf.created_at ? String(rf.created_at).slice(5, 16) : ''}</Text>
                          <Text style={{ color: SETTLEMENT_COLORS.green }} className="font-black flex-shrink-0 whitespace-nowrap">-¥{formatCents(Number(rf.amount))}</Text>
                        </View>
                      ))}
                    </View>
                  )
                })}
              </>
            )}
          </View>
        </View>
      )}

      {/* Order Logs Timeline */}
      {orderLogs.length > 0 && (
      <View className="bg-white mx-4 mt-3 rounded-2xl shadow-sm p-4">
        <Text className="text-base font-black text-black mb-4">订单日志</Text>
        <View>
          {orderLogs.map((log, idx) => {
            const statusIdx = LIFECYCLE_ORDER.indexOf(order?.status)
            const eventIdx = LIFECYCLE_ORDER.indexOf(log.event)
            const isFuture = eventIdx >= 0 && statusIdx >= 0 && eventIdx > statusIdx
            const isCurrent = log.event === order?.status
            const dotClass = isCurrent
              ? 'bg-black ring-2 ring-black ring-offset-2'
              : isFuture
                ? 'border-2 border-zinc-300 bg-transparent'
                : 'bg-zinc-300'
          return (
          <View key={idx} className="flex gap-3">
            <View className="flex flex-col items-center">
              <View className={`w-3 h-3 rounded-full mt-1.5 ${dotClass}`} />
              {idx < orderLogs.length - 1 && <View className="w-0.5 flex-1 bg-zinc-200 mt-0.5" />}
            </View>
            <View className="flex-1 pb-4">
              <Text className={`text-sm font-black ${isCurrent ? 'text-black' : isFuture ? 'text-zinc-300' : 'text-zinc-500'}`}>
                {EVENT_LABELS[log.event] || log.event}
              </Text>
              <Text className="text-xs text-zinc-400 mt-0.5">
                {formatBeijingDateTimeShort(log.time || log.created_at)}
                {log.operator && <Text className="ml-2">· {log.operator === 'system' ? '系统' : log.operator}</Text>}
              </Text>
            </View>
          </View>
          )
          })}
        </View>
        {logHasMore && (
          <View onClick={() => fetchLogs(logPage + 1, true)}
            className="mt-3 py-2.5 rounded-xl bg-zinc-100 text-center cursor-pointer">
            <Text className="text-sm font-black text-zinc-500">加载更多</Text>
          </View>
        )}
      </View>
      )}


      </ScrollView>

      {/* 定损信息面板（#1707）：待回应定损/定损申诉态展示 + 接受/拒绝入口 */}
      {order.damage && (
        <View className="bg-white mx-4 mt-4 rounded-2xl p-4" style={{ boxShadow: '0 1px 2px rgba(0,0,0,0.05)' }}>
          <Text className="text-base font-black text-black mb-3">定损信息</Text>
          <View className="flex justify-between text-sm mb-1">
            <Text className="text-zinc-500 font-medium">定损金额</Text>
            <Text className="text-red-600 font-black flex-shrink-0 ml-auto whitespace-nowrap">¥{formatCents(Number(order.damage.damage_amount))}</Text>
          </View>
          <View className="flex justify-between text-sm mb-1">
            <Text className="text-zinc-500 font-medium">定损说明</Text>
            <Text className="text-zinc-900 font-black flex-shrink-0 ml-auto text-right">{order.damage.description || '暂无'}</Text>
          </View>
          {(order.damage.photos || []).length > 0 && (
            <View className="flex flex-row flex-wrap gap-2 mb-3">
              {(order.damage.photos || []).map((p, i) => (
                <img
                  key={i}
                  src={fixImg(p)}
                  alt="定损照片"
                  className="w-18 h-18 rounded-lg object-cover cursor-pointer"
                  style={{ width: 72, height: 72 }}
                  onClick={() => previewImages((order.damage.photos || []).map(fixImg), fixImg(p))}
                />
              ))}
            </View>
          )}
          {order.damage.status === 'pending' && !isStaff && (
            <View className="flex gap-3 mt-2">
              <Button onClick={() => handleDamageAccept(order.damage)}
                className="flex-1 !m-0 !bg-sky-500 !text-white !rounded-xl !font-bold !text-sm" style={{ height: 36 }}>接受</Button>
              <Button onClick={() => handleDamageReject(order.damage)}
                className="flex-1 !m-0 !bg-zinc-100 !text-zinc-600 !rounded-xl !font-bold !text-sm !border !border-zinc-200" style={{ height: 36 }}>拒绝</Button>
            </View>
          )}
          {order.damage.status !== 'pending' && (
            <View className="mt-1">
              <Text className="text-sm text-zinc-500">
                {order.damage.status === 'agreed' ? '已接受定损' : order.damage.status === 'appealed' ? '已提交申诉' : `定损状态：${order.damage.status}`}
              </Text>
              {order.damage.status === 'agreed' && order.damage.shortfall > 0 && (
                <View
                  onClick={() => navigate(`/payment?type=damage&id=${orderId}`)}
                  className="mt-2 w-full py-3 bg-sky-500 text-white rounded-2xl font-black text-sm text-center cursor-pointer"
                >
                  去支付 ¥{formatCents(order.damage.shortfall)}
                </View>
              )}
            </View>
          )}
        </View>
      )}

      {/* #3428 担保协议卡片：顾客可上传签字件；员工只读状态（无上传入口）。 */}
      {agreement && agreement.required && (
        <View data-testid="agreement-card" className="bg-white mx-4 mt-4 rounded-2xl p-4" style={{ boxShadow: '0 1px 2px rgba(0,0,0,0.05)' }}>
          <View className="flex justify-between items-center mb-2">
            <Text className="text-base font-black text-black">担保协议</Text>
            <Text data-testid="agreement-status-badge" className="text-xs font-black text-zinc-600">
              {AGREEMENT_STATUS_TEXT[agreement.status] || agreement.status}
            </Text>
          </View>
          <Text className="text-xs text-zinc-500" style={{ lineHeight: '18px' }}>{agreement.message}</Text>
          {agreement.status === 'rejected' && agreement.agreement?.reject_reason && (
            <Text data-testid="agreement-reject-reason" className="text-xs text-red-600" style={{ display: 'block', marginTop: 6, lineHeight: '18px' }}>
              驳回原因：{agreement.agreement.reject_reason}
            </Text>
          )}
          {!isStaff && (
            <View
              data-testid="agreement-upload-entry"
              onClick={() => navigate(`/agreement-sign?order_id=${orderId}`)}
              className="mt-3 py-3 bg-black text-white rounded-2xl font-black text-sm text-center cursor-pointer"
            >
              上传签字件
            </View>
          )}
          {agreement.template && (
            <View
              data-testid="agreement-download-entry"
              onClick={agreementDownloading ? undefined : handleDownloadAgreement}
              style={{ marginTop: 10, padding: '12px 0', borderRadius: 16, backgroundColor: '#f4f4f5', textAlign: 'center', fontWeight: 900, fontSize: 14, color: '#18181b', opacity: agreementDownloading ? 0.5 : 1 }}
            >
              <Text>{agreementDownloading ? '处理中...' : '下载担保协议'}</Text>
            </View>
          )}
          {agreementDownloadError && (
            <Text data-testid="agreement-download-error" style={{ display: 'block', marginTop: 8, fontSize: 12, color: '#dc2626', lineHeight: '18px' }}>
              {agreementDownloadError}
            </Text>
          )}
        </View>
      )}

      {/* Action Buttons */}
      <View className="bg-white border-t-2 border-zinc-200 p-4 safe-area-pb" style={{boxShadow:'0 -4px 12px rgba(0,0,0,0.08)'}}>
        <View className="mx-auto" style={{ display: 'flex', flexDirection: 'column', gap: 12 , maxWidth: 480}}>
          {isStaff ? (
            <>
              {showStaffShip && (
                <View onClick={() => navigate(`/staff/shipping?order_id=${orderId}`)}
                  className="w-full py-3 bg-black text-white rounded-2xl font-black flex items-center justify-center gap-2 cursor-pointer">
                  <Truck size={20} /><Text>发货</Text>
                </View>
              )}
              {showStaffCancel && (
                <View onClick={actionLoading ? undefined : handleStaffCancel}
                  className="w-full py-3 bg-red-500 text-white rounded-2xl font-black flex items-center justify-center gap-2 cursor-pointer"
                  style={{ opacity: actionLoading ? 0.5 : 1 }}>
                  {/* #1920: ❌ 红叉 emoji 与红底同色不可见 → 与顾客版一致的 XCircle 白描边 */}
                  <XCircle size={20} />{actionLoading ? '处理中...' : '取消订单'}
                </View>
              )}
              {showStaffTransit && (
                <View onClick={() => navigate(`/staff/shipping?order_id=${orderId}`)}
                  className="w-full py-3 bg-cyan-500 text-white rounded-2xl font-black flex items-center justify-center gap-2 cursor-pointer">
                  <Truck size={20} /><Text>接收并转发</Text>
                </View>
              )}
              {showStaffDeliver && (
                <View data-testid="staff-order-deliver-btn" onClick={() => navigate(`/staff/deliver?order_id=${orderId}&instrument=${order.instrument_id}`)}
                  className="w-full py-3 bg-green-700 text-white rounded-2xl font-black flex items-center justify-center gap-2 cursor-pointer">
                  <PackageCheck size={20} /><Text>代收货</Text>
                </View>
              )}
              {showStaffReceive && (
                <View onClick={() => navigate(`/staff/receiving?order_id=${orderId}`)}
                  className="w-full py-3 bg-rose-700 text-white rounded-2xl font-black flex items-center justify-center gap-2 cursor-pointer">
                  <RotateCcw size={20} /><Text>接收</Text>
                </View>
              )}
              {showStaffRefund && (
                <View data-testid="staff-refund-btn" onClick={refunding || settlement?.refund_status === 'refunding' ? undefined : handleStaffRefund}
                  className="w-full py-3 bg-amber-600 text-white rounded-2xl font-black flex items-center justify-center gap-2 cursor-pointer">
                  <Banknote size={20} /><Text>{refunding || settlement?.refund_status === 'refunding' ? '退款处理中...' : settlement?.refund_status === 'failed' ? '重试退款' : '退款'}</Text>
                </View>
              )}
              {(status === 'reserved' || status === 'cancelled' || status === 'shipped' ||
                status === 'in_lease' || status === 'expired' || status === 'returned' ||
                status === 'completed' || status === 'transferred') && (
                <View className="w-full py-3 rounded-2xl font-black text-zinc-500 flex items-center justify-center gap-2">
                  {status === 'reserved' ? (<><Clock size={16} /> 未支付</>)
                  : status === 'shipped' ? (<><CheckCircle size={16} /> 乐器已发货，等待用户签收</>)
                  : status === 'in_lease' ? (<><CheckCircle size={16} /> 租赁中</>)
                  : status === 'expired' ? (<><AlertTriangle size={16} /> 租约已超期</>)
                  : status === 'returned' || status === 'completed' ? (<><CheckCircle size={16} /> 该订单已完成</>)
                  : status === 'cancelled' ? (<><XCircle size={16} /> 该订单已取消</>)
                  : status === 'transferred' ? (<><CheckCircle size={16} /> 已过户</>) : null}
                </View>
              )}
            </>
          ) : (
            <>
              {showPayButton && (
                <Button onClick={handlePay} disabled={actionLoading}
                  className="w-full py-3 bg-black text-white rounded-2xl font-black flex items-center justify-center gap-2">
                  <CreditCard size={20} />{actionLoading ? '处理中...' : '支付'}
                </Button>
              )}
              {showCancelButton && (
                <Button onClick={handleCancel} disabled={actionLoading}
                  className="w-full py-3 bg-red-500 text-white rounded-2xl font-black flex items-center justify-center gap-2">
                  <XCircle size={20} />{actionLoading ? '处理中...' : '取消订单'}
                </Button>
              )}
              {showReceiveButton && (
                <View onClick={() => navigate(`/receive?order_id=${orderId}&instrument=${order.instrument_id}`)}
                  className="w-full py-3 bg-green-600 text-white rounded-2xl font-black flex items-center justify-center gap-2 cursor-pointer">
                  <CheckCircle size={20} />确认收货
                </View>
              )}
              {(showRenewButton || showReturnButton) && (
                <View className="flex gap-3">
                  {showRenewButton && (
                    <View onClick={() => navigate(`/renewal/${orderId}`)}
                      className="flex-1 py-3 bg-blue-600 text-white rounded-2xl font-black flex items-center justify-center gap-2 cursor-pointer">
                      <Calendar size={20} />续期
                    </View>
                  )}
                  {showReturnButton && (
                    <View onClick={() => navigate(`/return?order_id=${orderId}&instrument=${order.instrument_id}`)}
                      className="flex-1 py-3 bg-orange-500 text-white rounded-2xl font-black flex items-center justify-center gap-2 cursor-pointer">
                      <RotateCcw size={20} />归还
                    </View>
                  )}
                </View>
              )}
              {isTerminal && (
                <View className="w-full py-3 rounded-2xl font-black text-zinc-500 flex items-center justify-center gap-2">
                  {status === 'completed' || status === 'returned' ? (<><CheckCircle size={16} /> 该订单已完成</>)
                  : status === 'cancelled' ? (<><XCircle size={16} /> 该订单已取消</>)
                  : status === 'returning' ? (<><RotateCcw size={16} /> 乐器归还中，等待验收</>)
                  : status === 'transferred' ? (<><CheckCircle size={16} /> 已过户</>)
                  : (<>{statusLabel}</>)}
                </View>
              )}
            </>
          )}
        </View>
      </View>
    </View>
  )
}
