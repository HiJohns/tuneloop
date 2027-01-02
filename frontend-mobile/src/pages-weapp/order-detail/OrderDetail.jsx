import { useState, useEffect, useCallback } from 'react'
import { formatCents } from '../../utils/money'
import { formatRefundMethodLabel, REFUND_CHANNEL_LABELS, refundChannelOf } from '../../utils/refundDisplay'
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
} from '../../utils/settlementPresentation.mjs'
import Taro, { useDidShow } from '@tarojs/taro'
import { View, Text, ScrollView, Image, Button } from '@tarojs/components'
import { apiFetch, getToken, resolveErrorMessage, resolveUploadError, downloadOrderAgreement } from '../../services/api'
import {dialog, env, uploadFile, getSafeAreaBottomInset } from '../../platform'
import { formatDeliveryAddress, formatBeijingDate, formatBeijingDateTimeShort, formatPayMethod } from '../../utils/format'
import LeaseInfo from '../../components/LeaseInfo'
import VerifyWarningBar from '../../components/VerifyWarningBar'
import { t } from '../../i18n'



const fixImg = (url) => url && !url.startsWith('http') && !url.startsWith('data:') ? `${env.apiBaseUrl.replace(/\/api$/, '')}${url}` : url

// #1857: 业务日历日 = 北京时间（docs/spec/api/api.md 约定，与后端 time.Local=Asia/Shanghai
// 对齐）。模块级辅助（LeaseInfo today() 同款）——react-compiler 纯度规则禁止
// 在组件体内直接调 Date.now()。
function bjTodayStr() {
  return new Date(Date.now() + 8 * 3600000).toISOString().slice(0, 10)
}

const STATUS = {
  reserved: { color: '#f59e0b', label: '未支付' },
  paid: { color: '#3b82f6', label: '待发货' },
  pending_shipment: { color: '#3b82f6', label: '待发货' },
  in_transit: { color: '#06b6d4', label: '运输中' },
  shipped: { color: '#22c55e', label: '已发货' },
  in_lease: { color: '#6366f1', label: '租赁中' },
  returning: { color: '#eab308', label: '归还中' },
  returned: { color: '#a1a1aa', label: '已归还' },
  completed: { color: '#a1a1aa', label: '已完成' },
  cancelled: { color: '#ef4444', label: '已取消' },
  expired: { color: '#ef4444', label: '超期' },
  transferred: { color: '#a855f7', label: '已过户' },
  damage_appealing: { color: '#f59e0b', label: '定损申诉' },
  pending_damage_response: { color: '#ef4444', label: '待回应定损' },
  deposit_refunding: { color: '#f59e0b', label: '结算处理中' },
}

const EVENT_LABELS = {
  created: t('下单'), paid: t('已付款'), pending_shipment: t('待发货'),
  shipped: t('已发货'), in_transit: t('运输中'), delivered: t('已收货'),
  in_lease: t('租赁中'), returning: t('归还中'), returned: t('已归还'),
  completed: t('已完成'), cancelled: t('已取消'), expired: t('已超期'),
  renewed: t('已续期'), settlement_confirmed: t('结算确认'),
  pickup_confirmed: t('已提货'), damage_assessed: t('定损完成'), return_inspected: t('验货完成'),
  // 状态机事件（order_status_history StatusTo 并入动态时以状态码为 event，
  // 缺映射会原样输出 deposit_refunding 等英文码）
  reserved: t('未支付'),
  deposit_refunding: t('结算处理中'),
  damage_appealing: t('定损申诉'),
  pending_damage_response: t('待回应定损'),
  transferred: t('已过户'),
}

const baseUrl = env.apiBaseUrl

// #3428：担保协议状态文案（与后端 message 语义一致，仅作状态徽标短词）。
const AGREEMENT_STATUS_TEXT = {
  not_uploaded: '待上传',
  pending_review: '待审核',
  approved: '已通过',
  rejected: '已驳回',
  not_required: '无需签署',
}

export default function OrderDetail() {
  const safeBottom = getSafeAreaBottomInset()
  const router = Taro.useRouter()
  const [id, setId] = useState(router.params?.id || null)
  const [order, setOrder] = useState(null)
  const [identityScenario, setIdentityScenario] = useState(null)
  const [identitySubstate, setIdentitySubstate] = useState('')
  const [secondDocStatus, setSecondDocStatus] = useState('')
  const [instrument, setInstrument] = useState(null)
  const [loading, setLoading] = useState(true)
  const [loadError, setLoadError] = useState('')
  const [actionLoading, setActionLoading] = useState(false)
  const [allLogs, setAllLogs] = useState([])
  const [logPage, setLogPage] = useState(1)
  const [logHasMore, setLogHasMore] = useState(false)
  const [showContract, setShowContract] = useState(false)
  const [paidExpanded, setPaidExpanded] = useState(SETTLEMENT_SECTION_DEFAULT_EXPANDED)
  const [payableExpanded, setPayableExpanded] = useState(SETTLEMENT_SECTION_DEFAULT_EXPANDED)
  const [splitExpanded, setSplitExpanded] = useState(SETTLEMENT_SECTION_DEFAULT_EXPANDED)
  const [receivePhotos, setReceivePhotos] = useState([])
  // #3428: 担保协议状态（required=false = 无适用模板 → 不渲染卡片）
  const [agreement, setAgreement] = useState(null)
  // #3427: 协议实例 PDF 下载（loading/错误来自后端 message）
  const [agreementDownloading, setAgreementDownloading] = useState(false)
  const [agreementDownloadError, setAgreementDownloadError] = useState('')

  // #3428：担保协议状态（顾客读本人订单 / 员工读本租户订单；后端按归属收口）。
  useEffect(() => {
    if (!id) return undefined
    let cancelled = false
    apiFetch(`${baseUrl}/orders/${id}/agreement`)
      .then((r) => r.json())
      .then((res) => {
        if (!cancelled && res.code === 20000) setAgreement(res.data)
      })
      .catch(() => {})
    return () => { cancelled = true }
  }, [id])

  // #3427：下载订单担保协议实例 PDF（weapp：Taro.downloadFile + openDocument）。
  const handleDownloadAgreement = async () => {
    if (!id || agreementDownloading) return
    setAgreementDownloading(true)
    setAgreementDownloadError('')
    try {
      await downloadOrderAgreement(id)
    } catch (e) {
      setAgreementDownloadError(e?.message || resolveErrorMessage(e, '协议下载失败，请稍后重试'))
    } finally {
      setAgreementDownloading(false)
    }
  }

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

  useEffect(() => {
    const resolve = async () => {
      if (!router.params?.id && router.params?.out_trade_no) {
        try {
          const resp = await apiFetch(`${baseUrl}/orders/by-trade-no/${router.params.out_trade_no}`)
          const result = await resp.json()
          if (result.code === 20000 && result.data?.orders?.length > 0) {
            setId(result.data.orders[0].id)
            return
          }
        } catch {}
      }
      setId(router.params?.id || null)
    }
    resolve()
  }, [router.params?.id, router.params?.out_trade_no])

  const loadOrder = useCallback(async () => {
    if (!id) return
    setLoadError('')
    try {
      const resp = await apiFetch(`${baseUrl}/orders/${id}`)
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
        // Timeline first page must come from the enriched /logs endpoint
        // (operator resolution + dedup #1701). GET /orders/:id embeds raw
        // order_logs rows without operator — was hiding operators (#1835).
        setLogPage(1)
        try {
          const logsResp = await apiFetch(`${baseUrl}/orders/${id}/logs?page=1&pageSize=15`)
          const logsRes = await logsResp.json()
          if (logsRes.code === 20000) {
            setAllLogs(logsRes.data?.logs || [])
            setLogHasMore((logsRes.data?.total || 0) > 15)
          }
        } catch (e) { console.warn('[OrderDetail] failed to load logs', e) }
        if (result.data.instrument_id) {
          const iResp = await apiFetch(`${baseUrl}/public/instruments/${result.data.instrument_id}`)
          const iResult = await iResp.json()
          if (iResult.code === 20000) setInstrument(iResult.data)
        }
      } else if (result.code === 40400) {
        setOrder(null)
      } else {
        setOrder(null)
        setLoadError(resolveErrorMessage(result, '订单加载失败，请稍后重试'))
      }
    } catch (err) {
      setOrder(null)
      setLoadError(resolveErrorMessage(err, '订单加载失败，请稍后重试'))
    }
    setLoading(false)
  }, [id, baseUrl])

  useEffect(() => {
    loadOrder()
  }, [loadOrder])

  // Page-stack return (发货/收货/退款等操作后 navigateBack) does NOT remount —
  // reload the order so status/buttons reflect the latest state (#1665 教训).
  useDidShow(() => {
    if (id) loadOrder()
  })

  useEffect(() => {
    if (!order) return
    const hasSettlement = !!order.settlement && order.settlement.actual_rent_amount !== undefined
    setShowContract(!hasSettlement)
  }, [order?.id])

  const handlePay = () => {
    Taro.redirectTo({ url: `/pages-weapp/payment/index?type=rent&id=${id}` })
  }

  const fetchMoreLogs = async () => {
    try {
      const nextPage = logPage + 1
      const resp = await apiFetch(`${baseUrl}/orders/${id}/logs?page=${nextPage}&pageSize=15`)
      const res = await resp.json()
      if (res.code === 20000 && res.data?.logs) {
        setAllLogs(prev => [...prev, ...res.data.logs])
        setLogHasMore(nextPage * 15 < (res.data.total || 0))
        setLogPage(nextPage)
      }
    } catch (e) { console.warn('[OrderDetail] failed to fetch more logs', e) }
  }

  const handleCancel = async () => {
    if (!(await dialog.confirm('确认取消该订单？取消后不可恢复。', { title: '取消订单' }))) return
    setActionLoading(true)
    try {
      const resp = await apiFetch(`${baseUrl}/orders/${id}/cancel-by-user`, { method: 'POST' })
      const result = await resp.json()
      if (result.code === 20000) {
        if (result.data?.refund_amount > 0) {
          // paid/pending_shipment: full original payment refunded — go to refund page
          Taro.redirectTo({ url: `/pages-weapp/payment/index?type=refund&id=${id}` })
        } else {
          setOrder(prev => ({ ...prev, status: 'cancelled' }))
        }
      } else {
        dialog.alert(resolveErrorMessage(result, '请稍后重试'), { title: t('取消失败') })
      }
    } catch (err) {
      dialog.alert(resolveErrorMessage(err, '网络异常，请重试'), { title: t('取消失败') })
    }
    setActionLoading(false)
  }

  const uploadPhotos = async (files) => {
    const urls = []
    for (const file of files) {
      const upResp = await uploadFile(`${baseUrl}/upload`, file)
      const upResult = upResp.json ? await upResp.json() : JSON.parse(upResp.data || '{}')
      const authErr = resolveUploadError(upResp, upResult)
      if (authErr) throw new Error(authErr)
      if (upResult.code === 20000 && upResult.data?.url) urls.push(upResult.data.url)
    }
    return urls
  }

  const handleConfirmReceipt = async () => {
    if (!id) {
      dialog.toast('订单不存在')
      return
    }
    setActionLoading(true)
    try {
      const photos = await uploadPhotos(receivePhotos)
      const resp = await apiFetch(`${baseUrl}/warehouse/orders/${id}/delivery`, {
        method: 'PUT',
        body: JSON.stringify({ delivered_at: new Date().toISOString(), photos }),
      })
      const result = await resp.json()
      if (result.code === 20000) {
        dialog.toast('确认收货成功', { icon: 'success' })
        setTimeout(() => Taro.navigateBack(), 800)
      } else {
        dialog.alert(resolveErrorMessage(result, '请稍后重试'), { title: t('操作失败') })
      }
    } catch (err) {
      dialog.alert(resolveErrorMessage(err, '网络异常，请重试'), { title: t('操作失败') })
    }
    setActionLoading(false)
  }

  const handleReturn = () => {
    // L-07 jump-page mode: return logistics filled on the dedicated
    // ReturnConfirm page (consistent with H5 /return/:orderId).
    Taro.navigateTo({ url: `/pages-weapp/return-confirm/index?order_id=${id}&instrument=${instrument?.id || ''}` })
  }

  const handleStaffRefund = async () => {
    if (!(await dialog.confirm('将按结算差额退回现金与赠点。', { title: '确认执行退款' }))) return
    setActionLoading(true)
    try {
      const resp = await apiFetch(`${baseUrl}/orders/${id}/refund`, {
        method: 'POST',
      })
      const result = await resp.json()
      if (result.code === 20000) {
        dialog.toast('退款已提交，处理中', { icon: 'success' })
        await loadOrder()
      } else {
        dialog.alert(resolveErrorMessage(result, '请稍后重试'), { title: t('退款失败') })
      }
    } catch (err) {
      dialog.alert(resolveErrorMessage(err, '网络异常，请重试'), { title: t('退款失败') })
    }
    setActionLoading(false)
  }

  const handleStaffCancel = async () => {
    if (!(await dialog.confirm('取消后不可恢复，已付款将原路退回。', { title: '确认取消订单' }))) return
    setActionLoading(true)
    try {
      const resp = await apiFetch(`${baseUrl}/warehouse/orders/${id}/staff-cancel`, {
        method: 'POST',
        body: JSON.stringify({ reason: t('担保人不符合要求') }),
      })
      const result = await resp.json()
      if (result.code === 20000) {
        dialog.toast('订单已取消', { icon: 'success' })
        setTimeout(() => Taro.navigateBack(), 800)
      } else {
        dialog.alert(resolveErrorMessage(result, '请稍后重试'), { title: t('取消失败') })
      }
    } catch (err) {
      dialog.alert(resolveErrorMessage(err, '网络异常，请重试'), { title: t('取消失败') })
    }
    setActionLoading(false)
  }

  // 定损接受/拒绝（#1707）：复用通知详情页的 appealsApi.agree + 申诉流程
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
          : `定损金额 ¥${formatCents(amt)}，无额外补缴或退还`,
      { title: t('确认接受定损') },
    )
    if (!ok) return
    setActionLoading(true)
    try {
      const resp = await apiFetch(`${baseUrl}/appeals/${damage.report_id}/agree`, { method: 'POST' })
      const result = await resp.json()
      if (result.code === 20000) {
        dialog.toast('已接受定损', { icon: 'success' })
        setTimeout(() => Taro.navigateBack(), 800)
      } else {
        dialog.alert(resolveErrorMessage(result, '请稍后重试'), { title: t('操作失败') })
      }
    } catch (err) {
      dialog.alert(resolveErrorMessage(err, '网络异常，请重试'), { title: t('操作失败') })
    }
    setActionLoading(false)
  }

  const handleDamageReject = async (damage) => {
    const reason = (await dialog.showDialog({
      type: 'editable',
      title: t('拒绝定损'),
      message: t('请输入申诉原因'),
      placeholder: t('请输入申诉原因'),
    })) || ''
    if (!reason) return
    setActionLoading(true)
    try {
      const resp = await apiFetch(`${baseUrl}/appeals`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          damage_report_id: damage.report_id,
          appeal_reason: reason,
        }),
      })
      const result = await resp.json()
      if (result.code === 20000) {
        dialog.toast('已提交申诉', { icon: 'success' })
        setTimeout(() => Taro.navigateBack(), 800)
      } else {
        dialog.alert(resolveErrorMessage(result, '请稍后重试'), { title: t('申诉失败') })
      }
    } catch (err) {
      dialog.alert(resolveErrorMessage(err, '网络异常，请重试'), { title: t('申诉失败') })
    }
    setActionLoading(false)
  }

  if (loading) {
    return (
      <View style={{ height: '100vh', display: 'flex', alignItems: 'center', justifyContent: 'center', backgroundColor: '#fafafa' }}>
        <Text style={{ color: '#a1a1aa' }}>加载中...</Text>
      </View>
    )
  }
  if (loadError) {
    return (
      <View style={{ height: '100vh', display: 'flex', flexDirection: 'column', alignItems: 'center', justifyContent: 'center', padding: '0 24px', backgroundColor: '#fafafa' }}>
        <Text style={{ color: '#71717a', textAlign: 'center', marginBottom: 16 }}>{loadError}</Text>
        <Button
          onClick={loadOrder}
          style={{ width: '100%', margin: 0, height: 48, display: 'flex', alignItems: 'center', justifyContent: 'center' }}
        >
          重试
        </Button>
      </View>
    )
  }
  if (!order) {
    return (
      <View style={{ height: '100vh', display: 'flex', alignItems: 'center', justifyContent: 'center', backgroundColor: '#fafafa' }}>
        <Text style={{ color: '#a1a1aa' }}>订单不存在</Text>
      </View>
    )
  }

  const status = order.status || ''
  const statusDef = STATUS[status] || { color: '#a1a1aa', label: status }
  const startDate = formatBeijingDate(order.start_date)
  const endDate = formatBeijingDate(order.returned_at || order.end_date)
  const returnedAt = order.returned_at ? formatBeijingDate(order.returned_at) : null
  const deposit = order.deposit || 0
  const shippingFee = order.shipping_fee || 0
  // Shipping fee is filled by staff at dispatch (#1541); it is only shown
  // from the shipped state onwards (shipped → completed) and hidden at
  // order time (reserved/paid/pending_shipment) — #1570.
  const showShippingFee = shippingFee > 0 && [
    'shipped', 'in_transit', 'in_lease', 'returning', 'returned',
    'completed', 'damage_appealing', 'pending_damage_response',
    'deposit_refunding', 'expired', 'transferred',
  ].includes(status)
  const pb = order.pricing_breakdown
  const dailyRate = (pb && (pb.final_daily_rent || pb.base_daily_rent)) || order.base_daily_rate || 0
  // Actual rent days come from the server for ALL statuses (#1739):
  // GetOrder derives them from settlement → pricing breakdown → delivered→returned.
  const actualRentDays = order.actual_rent_days ?? 0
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

  // #1857: 业务日历日=北京（docs/spec/api/api.md 约定，与后端 time.Local=Asia/Shanghai 对齐）。
  // end_date 为租期末日（含当天），仅当北京今天严格晚于 end_date 才判超期；
  // 天数=北京日历差（与续费/逾期扣费口径一致：今天不计入超期）。不用 calculateDays——
  // 其 UTC 零点起点 × 本地 23:59 终点混用时区会把凌晨收货的超期放大（84ab8ebd: 0→2 天）。
  const todayBJ = bjTodayStr()
  const endDayStr = order.end_date ? order.end_date.slice(0, 10) : ''
  const isOverdue = (status === 'expired' || status === 'in_lease') && endDayStr && endDayStr < todayBJ
  const overdueDaysCalc = isOverdue ? Math.round((Date.parse(todayBJ) - Date.parse(endDayStr)) / 86400000) : 0
  const overdueFee = isOverdue ? (dailyRate > 0 ? dailyRate * overdueDaysCalc : 0).toFixed(2) : 0

  const showPayButton = !isStaff && status === 'reserved'
  const showCancelButton = !isStaff && (status === 'reserved' || status === 'paid' || status === 'pending_shipment')
  const showReceiveButton = !isStaff && (status === 'in_transit' || status === 'shipped')
  const showRenewButton = !isStaff && (status === 'in_lease' || status === 'expired')
  const showReturnButton = !isStaff && (status === 'in_lease' || status === 'expired')
  const terminal = ['returning', 'returned', 'completed', 'cancelled', 'transferred']
  const isTerminal = terminal.includes(status)

  const showStaffShip = isStaff && (status === 'paid' || status === 'pending_shipment')
  const showStaffTransit = isStaff && status === 'in_transit'
  // 代收货 (#1693): shipped（最终发货完成）时员工按快递签收情况代用户
  // 确认收货（填写实际到货时间，租期按此起算）。in_transit 为网点间流转，
  // 不代收货。#1846: weapp 副本此前缺失该按钮，员工在小程序无法代收货。
  const showStaffDeliver = isStaff && status === 'shipped'
  const showStaffReceive = isStaff && status === 'returning' && !order.settlement?.payable_shortfall
  const showStaffRefund = isStaff && status === 'deposit_refunding'
  // Staff cancel only on cancellable states, grouped with ship actions —
  // NOT in the guarantor panel (#1623).
  const showStaffCancel = isStaff && order.deposit_waived && (status === 'paid' || status === 'pending_shipment')

  const deliveryAddress = (() => {
    if (!order.delivery_address) return null
    try {
      if (typeof order.delivery_address !== 'string') return order.delivery_address
      // JSONB string value (e.g. "林维训 12345678 福建省...") parses to a
      // plain string — render it as-is; object shape renders field-by-field.
      try {
        const parsed = JSON.parse(order.delivery_address)
        if (typeof parsed === 'string') return parsed
        if (parsed && typeof parsed === 'object') return parsed
      } catch {}
      const parts = order.delivery_address.trim().split(/\s+/)
      if (parts.length >= 3) {
        return {
          recipient_name: parts[0],
          phone: parts[1],
          province: parts[2],
          city: parts[3] || '',
          district: '',
          detail: parts.slice(4).join(' '),
        }
      }
    } catch {}
    return null
  })()

  const orderLogs = allLogs

  return (
    <View style={{ minHeight: '100vh', backgroundColor: '#FDFBF7', paddingBottom: 120 + safeBottom }}>
      <ScrollView style={{ width: '100%' }}>
        {/* Order ID + Status */}
        <View style={{ backgroundColor: '#fff', margin: 16, borderRadius: 16, padding: 16, boxShadow: '0 1px 2px rgba(0,0,0,0.05)' }}>
          <View style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: 8 }}>
            <Text style={{ fontSize: 14, fontWeight: '700', color: '#000' }}>订单编号</Text>
            <Text style={{ fontSize: 12, fontWeight: '700', color: statusDef.color, backgroundColor: statusDef.color + '18', padding: '4px 12px', borderRadius: 100 }}>
              {statusDef.label}
            </Text>
          </View>
          <Text style={{ fontSize: 11, fontWeight: '500', color: '#52525b', fontFamily: 'monospace' }}>{id}</Text>
        </View>

        {/* Overdue warning */}
        {isOverdue && (
          <View style={{ backgroundColor: '#fef2f2', margin: 16, borderRadius: 16, padding: 16, border: '1px solid #fecaca' }}>
            <View style={{ display: 'flex', gap: 8 }}>
              <Text style={{ fontSize: 16 }}>⚠️</Text>
              <View>
                <Text style={{ fontSize: 14, fontWeight: '700', color: '#b91c1c' }}>租约已超期</Text>
                <Text style={{ fontSize: 12, color: '#dc2626', marginTop: 4 }}>
                  超期 {overdueDaysCalc} 天 · 累计逾期费 ¥{formatCents((overdueFee || 0))}
                </Text>
                <Text style={{ fontSize: 11, color: '#dc2626', marginTop: 2 }}>（¥{formatCents((dailyRate || 0))}/天）</Text>
              </View>
            </View>
          </View>
        )}

        {/* #1792 T4: 核身警告条（仅未发货订单展示，已发货不展示） */}
        {(status === 'paid' || status === 'pending_shipment') && order.user_id_verify_status && (
          <View style={{ margin: 16 }}>
            <VerifyWarningBar
              status={order.user_id_verify_status}
              scenario={identityScenario ?? order.identity_scenario}
              substate={identitySubstate || order.identity_scenario_substate || ''}
              second_doc_status={secondDocStatus || order.id_photo_other_status || ''}
              surface="order"
            />
          </View>
        )}

        {/* Instrument card */}
        <View style={{ backgroundColor: '#fff', margin: 16, borderRadius: 16, padding: 16, boxShadow: '0 1px 2px rgba(0,0,0,0.05)' }} onClick={() => instrument?.id && Taro.navigateTo({ url: `/pages-weapp/detail/index?id=${instrument.id}` })}>
          <View style={{ display: 'flex', gap: 12 }}>
            {instrument?.cover_image && (
              <Image src={fixImg(instrument.cover_image)} style={{ width: 80, height: 80, borderRadius: 8, backgroundColor: '#f4f4f5' }} mode="aspectFill" />
            )}
            <View style={{ flex: 1, display: 'flex', flexDirection: 'column', justifyContent: 'center' }}>
              <Text style={{ fontSize: 16, fontWeight: '700', color: '#000' }}>{instrument?.category_name || '乐器'}</Text>
              <Text style={{ fontSize: 12, color: '#71717a', marginTop: 4 }}>SN: {instrument?.sn || '-'}</Text>
              {instrument?.level_name && <Text style={{ fontSize: 12, color: '#71717a' }}>{instrument.level_name}</Text>}
            </View>
          </View>
        </View>

        {/* Delivery Info (#1766: 移除物流子块，仅保留下单人+地址) */}
        <View style={{ backgroundColor: '#fff', margin: 16, borderRadius: 16, padding: 16, boxShadow: '0 1px 2px rgba(0,0,0,0.05)' }}>
          <Text style={{ fontSize: 16, fontWeight: '900', color: '#000', marginBottom: 12 }}>配送信息</Text>
          <View>
            <View style={{ display: 'flex', gap: 8, marginBottom: 6 }}>
              <Text style={{ fontSize: 13, color: '#a1a1aa', width: 60 }}>👤 下单人</Text>
              <View>
                <Text style={{ fontSize: 13, fontWeight: '500', color: '#000' }}>{order.user_name || '-'}</Text>
                {order.user_phone && <Text style={{ fontSize: 12, color: '#a1a1aa' }}>{order.user_phone}</Text>}
              </View>
            </View>
            {/* #1937: 受控商户 —— 「合作商户」占位 + 中转网点地址（对齐 H5 共享实现） */}
            {order.transit_info && (
              <View style={{ display: 'flex', gap: 8, marginBottom: 6 }}>
                <Text style={{ fontSize: 13, color: '#a1a1aa', width: 60 }}>🏪 中转网点</Text>
                <View style={{ flex: 1 }}>
                  <Text style={{ fontSize: 13, fontWeight: '500', color: '#000' }}>{order.merchant_name || '合作商户'}</Text>
                  {order.transit_info.contact && <Text style={{ fontSize: 12, color: '#a1a1aa', display: 'block' }}>{order.transit_info.contact}</Text>}
                  {order.transit_info.phone && <Text style={{ fontSize: 12, color: '#a1a1aa', display: 'block' }}>{order.transit_info.phone}</Text>}
                  {order.transit_info.address && <Text style={{ fontSize: 12, color: '#a1a1aa', display: 'block' }}>{order.transit_info.address}</Text>}
                </View>
              </View>
            )}
            {deliveryAddress && (
              <View style={{ display: 'flex', gap: 8 }}>
                <Text style={{ fontSize: 13, color: '#a1a1aa', width: 60 }}>📍 地址</Text>
                <Text style={{ fontSize: 13, color: '#000', flex: 1 }}>
                  {typeof deliveryAddress === 'string' ? deliveryAddress : (
                    <>
                      {deliveryAddress.recipient_name} {deliveryAddress.phone}
                      {'\n'}
                      {deliveryAddress.province}{deliveryAddress.city}{deliveryAddress.district} {deliveryAddress.detail}
                    </>
                  )}
                </Text>
              </View>
            )}
          </View>
        </View>

        {/* Order Info (合并归还信息：归还日期/实际租期由 LeaseInfo 显示) */}
        <LeaseInfo
          status={status}
          startDate={order.start_date}
          endDate={order.returned_at || order.end_date}
          deliveredAt={order.delivered_at}
          dailyRate={pb?.final_daily_rent || pb?.base_daily_rent || order.base_daily_rate || instrument?.base_daily_rate || 0}
          rentDays={actualRentDays || pb?.rent_days || 0}
          createdAt={order.created_at}
          orderId={order.id}
          paidAt={order.paid_at}
          returnedAt={order.returned_at}
        />

        {/* Fee Info (合并结算明细/收支明细) */}
        <View style={{ backgroundColor: '#fff', margin: 16, borderRadius: 16, padding: 16, boxShadow: '0 1px 2px rgba(0,0,0,0.05)' }}>
          <Text style={{ fontSize: 16, fontWeight: '900', color: '#000', marginBottom: 16 }}>费用明细</Text>

          {/* #3747: 四段式金额区（实付 / 实际应付 / 分账结算 / 状态在下方） */}
          {order.fee_detail && (
            <>
              <View data-testid="settlement-section-paid">
                <View
                  data-testid="settlement-toggle-paid"
                  onClick={() => setPaidExpanded((v) => !v)}
                  style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginTop: 12, marginBottom: 4 }}
                >
                  <Text data-testid="settlement-title-paid" style={{ fontSize: 14, fontWeight: '900', color: SETTLEMENT_COLORS.black }}>{SETTLEMENT_TEXT.sections.paid}</Text>
                  <Text data-testid="settlement-toggle-icon-paid" style={{ fontSize: 14, fontWeight: '900', color: SETTLEMENT_COLORS.black }}>{sectionToggleSymbol(paidExpanded)}</Text>
                </View>
                {paidExpanded && (
                <View data-testid="settlement-content-paid">
                <Row
                  label={`${SETTLEMENT_TEXT.labels.contractRent}${order.fee_detail.paid_block?.contract_rent?.date ? `（${formatBeijingDate(order.fee_detail.paid_block.contract_rent.date)}）` : ''}`}
                  value={formatMoney(order.fee_detail.paid_block?.contract_rent?.amount)}
                  color={SETTLEMENT_COLORS.black}
                />
                {(order.fee_detail.paid_block?.contract_rent?.tiers || []).map((tier, i) => (
                  <Row
                    key={`ct-${i}`}
                    indent
                    label={`第${tier.tier}阶梯 ¥${formatCents(Number(tier.rate))}/天 × ${tier.days}天`}
                    value={formatMoney(tier.subtotal)}
                    color={SETTLEMENT_COLORS.gray}
                  />
                ))}
                {Number(order.fee_detail.paid_block?.contract_rent?.discount_amount) > 0 && (
                  <Row indent label={SETTLEMENT_TEXT.labels.couponDiscount} value={`−¥${formatCents(Number(order.fee_detail.paid_block.contract_rent.discount_amount))}`} color={SETTLEMENT_COLORS.green} />
                )}
                <Row
                  label={Number(order.fee_detail.paid_block?.deposit?.amount) === 0 ? SETTLEMENT_TEXT.labels.depositWaived : SETTLEMENT_TEXT.labels.deposit}
                  value={formatMoney(order.fee_detail.paid_block?.deposit?.amount)}
                  color={Number(order.fee_detail.paid_block?.deposit?.amount) === 0 ? SETTLEMENT_COLORS.gray : SETTLEMENT_COLORS.black}
                />
                {(order.fee_detail.paid_block?.renewals || []).map((r, i) => (
                  <View key={`ren-${i}`}>
                    <Row label={`${SETTLEMENT_TEXT.labels.renewal} ${formatMoney(r.amount)}`} color={SETTLEMENT_COLORS.black} />
                    {(r.tiers || []).map((tier, j) => (
                      <Row
                        key={`rt-${j}`}
                        indent
                        label={`第${tier.tier}阶梯 ¥${formatCents(Number(tier.rate))}/天 × ${tier.days}天`}
                        value={formatMoney(tier.subtotal)}
                        color={SETTLEMENT_COLORS.gray}
                      />
                    ))}
                    {Number(r.discount_amount) > 0 && (
                      <Row indent label={SETTLEMENT_TEXT.labels.couponDiscount} value={`−¥${formatCents(Number(r.discount_amount))}`} color={SETTLEMENT_COLORS.green} />
                    )}
                  </View>
                ))}
                <Row
                  label={SETTLEMENT_TEXT.labels.totalPaid}
                  value={formatMoney(order.fee_detail.paid_block?.subtotal || 0)}
                  valueTestId="amount-total-paid"
                  color={SETTLEMENT_COLORS.black}
                />
                {hasAccounts && (
                  <View data-testid="settlement-paid-composition">
                    <Text style={{ fontSize: 11, fontWeight: '700', color: '#a1a1aa', marginTop: 6, marginBottom: 2 }}>{SETTLEMENT_TEXT.labels.paymentComposition}</Text>
                    <Row
                      indent
                      label={SETTLEMENT_TEXT.labels.pointsUsed}
                      valueTestId="amount-points-used"
                      color={paidComposition.pointsUsed === 0 ? SETTLEMENT_COLORS.gray : SETTLEMENT_COLORS.black}
                      value={(
                        <>
                          {formatPoints(paidComposition.pointsUsed)}
                          <Text data-testid="amount-points-used-face" style={{ color: SETTLEMENT_COLORS.gray }}>（面值 ¥{formatCents(paidComposition.pointsUsedFaceCents)}）</Text>
                        </>
                      )}
                    />
                    <Row
                      indent
                      label={SETTLEMENT_TEXT.labels.cashPaid}
                      value={formatMoney(paidComposition.cashPaidCollectedCents)}
                      valueTestId="amount-cash-paid"
                      color={paidComposition.cashPaidCollectedCents === 0 ? SETTLEMENT_COLORS.gray : SETTLEMENT_COLORS.black}
                    />
                    {paidComposition.prepaidUsedCents > 0 && (
                      <Row
                        indent
                        label={SETTLEMENT_TEXT.labels.prepaidPoints}
                        value={formatMoney(paidComposition.prepaidUsedCents)}
                        valueTestId="amount-prepaid-used"
                        color={SETTLEMENT_COLORS.black}
                      />
                    )}
                  </View>
                )}
                </View>
                )}
              </View>

              <View data-testid="settlement-section-payable">
                <View
                  data-testid="settlement-toggle-payable"
                  onClick={() => setPayableExpanded((v) => !v)}
                  style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginTop: 8, marginBottom: 4 }}
                >
                  <Text data-testid="settlement-title-payable" style={{ fontSize: 14, fontWeight: '900', color: SETTLEMENT_COLORS.black }}>{SETTLEMENT_TEXT.sections.payable}</Text>
                  <Text data-testid="settlement-toggle-icon-payable" style={{ fontSize: 14, fontWeight: '900', color: SETTLEMENT_COLORS.black }}>{sectionToggleSymbol(payableExpanded)}</Text>
                </View>
                {payableExpanded && (
                <View data-testid="settlement-content-payable">
                <Row label={SETTLEMENT_TEXT.labels.actualRent} value={formatMoney(order.fee_detail.payable_block?.actual_rent?.amount)} color={SETTLEMENT_COLORS.black} />
                {(order.fee_detail.payable_block?.actual_rent?.tiers || []).map((tier, i) => (
                  <Row
                    key={`pr-${i}`}
                    indent
                    label={`第${tier.tier}阶梯 ¥${formatCents(Number(tier.rate))}/天 × ${tier.days}天`}
                    value={formatMoney(tier.subtotal)}
                    color={SETTLEMENT_COLORS.gray}
                  />
                ))}
                {Number(order.fee_detail.payable_block?.discount_amount) > 0 && (
                  <Row indent label={SETTLEMENT_TEXT.labels.couponDiscount} value={`−¥${formatCents(Number(order.fee_detail.payable_block.discount_amount))}`} color={SETTLEMENT_COLORS.green} />
                )}
                {Number(order.fee_detail.payable_block?.overdue_fee?.amount) > 0 && (
                  <Row
                    label={`${SETTLEMENT_TEXT.labels.overdueFee}${Number(order.fee_detail.payable_block.overdue_fee.days) > 0 ? `（${order.fee_detail.payable_block.overdue_fee.days}天）` : ''}`}
                    value={formatMoney(order.fee_detail.payable_block.overdue_fee.amount)}
                    valueTestId="amount-overdue-fee"
                    color={SETTLEMENT_COLORS.red}
                  />
                )}
                {Number(order.logistics_fee_total) > 0 ? (
                  <Row
                    label={SETTLEMENT_TEXT.labels.shippingFeeTotal}
                    value={formatMoney(order.logistics_fee_total)}
                    valueTestId="amount-shipping-fee"
                    color={SETTLEMENT_COLORS.black}
                  />
                ) : Number(order.fee_detail.payable_block?.shipping_fee?.amount) > 0 ? (
                  <Row
                    label={SETTLEMENT_TEXT.labels.shippingFee}
                    value={formatMoney(order.fee_detail.payable_block.shipping_fee.amount)}
                    valueTestId="amount-shipping-fee"
                    color={SETTLEMENT_COLORS.black}
                  />
                ) : null}
                {hasAccounts && payableDamageCents > 0 && (
                  <Row
                    label={SETTLEMENT_TEXT.labels.damageFee}
                    value={formatMoney(payableDamageCents)}
                    valueTestId="amount-damage"
                    color={SETTLEMENT_COLORS.red}
                  />
                )}
                <Row
                  label={SETTLEMENT_TEXT.labels.totalPayable}
                  value={formatMoney(payableTotalCents)}
                  valueTestId="amount-total-payable"
                  color={SETTLEMENT_COLORS.black}
                />
                {hasAccounts && (
                  <View data-testid="settlement-payable-composition">
                    <Text style={{ fontSize: 11, fontWeight: '700', color: '#a1a1aa', marginTop: 6, marginBottom: 2 }}>{SETTLEMENT_TEXT.labels.paymentComposition}</Text>
                    <Row
                      indent
                      label={SETTLEMENT_TEXT.labels.pointsUsed}
                      valueTestId="amount-points-consumed"
                      color={payableComposition.pointsConsumed === 0 ? SETTLEMENT_COLORS.gray : SETTLEMENT_COLORS.black}
                      value={(
                        <>
                          {formatPoints(payableComposition.pointsConsumed)}
                          <Text data-testid="amount-points-consumed-face" style={{ color: SETTLEMENT_COLORS.gray }}>（面值 ¥{formatCents(payableComposition.pointsConsumedFaceCents)}）</Text>
                        </>
                      )}
                    />
                    <Row
                      indent
                      label={SETTLEMENT_TEXT.labels.cashPayable}
                      value={formatMoney(payableComposition.cashPayableCents)}
                      valueTestId="amount-cash-payable"
                      color={payableComposition.cashPayableCents === 0 ? SETTLEMENT_COLORS.gray : SETTLEMENT_COLORS.black}
                    />
                  </View>
                )}
                </View>
                )}
              </View>

              {hasAccounts && (
                <View data-testid="settlement-section-split">
                  <View
                    data-testid="settlement-toggle-split"
                    onClick={() => setSplitExpanded((v) => !v)}
                    style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginTop: 8, marginBottom: 4 }}
                  >
                    <Text data-testid="settlement-title-split" style={{ fontSize: 14, fontWeight: '900', color: SETTLEMENT_COLORS.black }}>{SETTLEMENT_TEXT.sections.split}</Text>
                    <Text data-testid="settlement-toggle-icon-split" style={{ fontSize: 14, fontWeight: '900', color: SETTLEMENT_COLORS.black }}>{sectionToggleSymbol(splitExpanded)}</Text>
                  </View>
                  {splitExpanded && (
                  <View data-testid="settlement-content-split">
                  <Text style={{ fontSize: 11, fontWeight: '700', color: '#a1a1aa', marginTop: 4, marginBottom: 2 }}>{SETTLEMENT_TEXT.split.points}</Text>
                  <Row
                    label={SETTLEMENT_TEXT.labels.splitPointsUsed}
                    value={formatPoints(splitAccounts.points.used)}
                    valueTestId="amount-points-used-split"
                    color={splitAccounts.points.used === 0 ? SETTLEMENT_COLORS.gray : SETTLEMENT_COLORS.black}
                  />
                  <Row
                    label={SETTLEMENT_TEXT.labels.splitPointsConsumed}
                    valueTestId="amount-points-consumed-split"
                    color={splitAccounts.points.consumed === 0 ? SETTLEMENT_COLORS.gray : SETTLEMENT_COLORS.black}
                    value={(
                      <>
                        {formatPoints(splitAccounts.points.consumed)}
                        <Text data-testid="amount-points-consumed-split-face" style={{ color: SETTLEMENT_COLORS.gray }}>（面值 ¥{formatCents(splitAccounts.points.consumedCents)}）</Text>
                      </>
                    )}
                  />
                  <Row
                    label={SETTLEMENT_TEXT.labels.splitPointsRefund}
                    valueTestId="amount-points-refunded"
                    color={splitAccounts.points.refund > 0 ? SETTLEMENT_COLORS.green : SETTLEMENT_COLORS.gray}
                    value={(
                      <>
                        {formatPoints(splitAccounts.points.refund)}
                        <Text data-testid="amount-points-refunded-face" style={{ color: SETTLEMENT_COLORS.gray }}>（面值 ¥{formatCents(splitAccounts.points.refundCents)}）</Text>
                      </>
                    )}
                  />
                  <Text style={{ fontSize: 11, fontWeight: '700', color: '#a1a1aa', marginTop: 6, marginBottom: 2 }}>{SETTLEMENT_TEXT.split.cash}</Text>
                  <Row
                    label={SETTLEMENT_TEXT.labels.cashCollected}
                    value={formatMoney(splitAccounts.cash.collectedCents)}
                    valueTestId="amount-cash-collected"
                    color={splitAccounts.cash.collectedCents === 0 ? SETTLEMENT_COLORS.gray : SETTLEMENT_COLORS.black}
                  />
                  {cashDirection && cashDirection.key === 'refund' && (
                    <Row
                      label={cashDirection.label}
                      value={formatMoney(splitAccounts.cash.refundableCents)}
                      valueTestId="amount-cash-refund"
                      color={SETTLEMENT_COLORS.green}
                    />
                  )}
                  {cashDirection && cashDirection.key === 'shortfall' && (
                    <>
                      <Row
                        label={cashDirection.label}
                        value={formatMoney(splitAccounts.cash.shortfallCents)}
                        valueTestId="amount-cash-shortfall"
                        color={SETTLEMENT_COLORS.red}
                      />
                      {shortfallDetailRows.map((row) => (
                        <Row
                          key={row.key}
                          indent
                          label={row.label}
                          value={formatMoney(row.cents)}
                          valueTestId={`cash-detail-${row.key}`}
                          color={SETTLEMENT_COLORS.red}
                        />
                      ))}
                    </>
                  )}
                  {cashDirection && cashDirection.key === 'none' && (
                    <Text data-testid="cash-direction-none" style={{ color: SETTLEMENT_COLORS.gray, fontSize: 12 }}>{cashDirection.label}</Text>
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
              <Text style={{ fontSize: 11, fontWeight: '700', color: '#a1a1aa', marginTop: 12, marginBottom: 4 }}>实付金额</Text>
              {order.payment_records.map(pr => {
                // #1856: waived（优惠码全免）记录不作为支付行——减免金额以
                // 「优惠券抵扣」呈现，零减免的异常记录直接隐藏。
                const isWaived = pr.method === 'waived'
                const couponDiscount = Number(pr.coupon_discount || 0)
                if (isWaived && couponDiscount <= 0) return null
                if (isWaived) {
                  return <Row key={pr.id} label="优惠券抵扣" value={`-¥${formatCents(couponDiscount)}`} color="#16a34a" />
                }
                return <Row key={pr.id} label={formatPayMethod(pr.method)} value={`¥${formatCents(Number(pr.amount))}`} />
              })}
              <Row label="实付合计" value={`¥${formatCents(order.payment_records.filter(p => p.method !== 'waived').reduce((s, p) => s + Number(p.amount || 0), 0))}`} />
            </>
          )}

          {/* ② 实际租期（金额明细已由 fee_detail 应付段展示，#1803 T3 去双口径） */}
          {order.settlement?.actual_rent_days !== undefined && (
            <>
              <Text style={{ fontSize: 11, fontWeight: '700', color: '#a1a1aa', marginTop: 8, marginBottom: 4 }}>实际租期</Text>
              <Row label="实际租期" value={`${order.settlement.actual_rent_days} 天`} />
            </>
          )}

          {/* #3747 第四段：结算状态与操作 */}
          {order.settlement && (
            <View data-testid="settlement-section-status" style={{ borderTop: '1px dashed #e4e4e7', marginTop: 8, paddingTop: 8 }}>
              <View style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: 4 }}>
                <Text data-testid="settlement-title-status" style={{ fontSize: 14, fontWeight: '900', color: '#000000' }}>{SETTLEMENT_TEXT.sections.status}</Text>
                {statusBadge && (
                  <Text data-testid="settlement-status-badge" style={{ fontSize: 11, fontWeight: '700', color: statusBadge.color }}>
                    {statusBadge.text}
                  </Text>
                )}
              </View>
              {order.settlement.refund_method && (
                <Row label={SETTLEMENT_TEXT.labels.refundMethod} value={formatRefundMethodLabel(order.settlement.refund_method)} valueTestId="refund-method" />
              )}
              {order.settlement.refund_status && (
                <Row
                  label={SETTLEMENT_TEXT.labels.refundStatus}
                  valueTestId="refund-status-text"
                  value={refundStatusText(order.settlement, order.fee_detail)}
                  color={refundStatusColor(order.settlement, order.fee_detail)}
                />
              )}
              {Number(order.settlement.payable_shortfall) > 0 && (
                <>
                <Row label={SETTLEMENT_TEXT.labels.shortfallDue} value={formatMoney(order.settlement.payable_shortfall)} valueTestId="amount-payable-shortfall" color={SETTLEMENT_COLORS.red} />
                {!isStaff ? (
                  /* #1920: 小胶囊改全宽主按钮，文案带金额，真机可读可点；#3609: 顾客侧 CTA 不进员工界面 */
                  <View
                    data-testid="shortfall-pay-cta"
                    style={{ backgroundColor: '#dc2626', borderRadius: 16, padding: '12px 0', display: 'flex', alignItems: 'center', justifyContent: 'center', marginTop: 8, width: '100%' }}
                    onClick={() => Taro.redirectTo({ url: `/pages-weapp/payment/index?type=payment_shortfall&id=${id}` })}
                  >
                    <Text style={{ color: '#fff', fontSize: 15, fontWeight: '700' }}>{SETTLEMENT_TEXT.labels.goPayShortfall} {formatMoney(order.settlement.payable_shortfall)}</Text>
                  </View>
                ) : (
                  <Text data-testid="shortfall-staff-hint" style={{ color: SETTLEMENT_COLORS.orange, fontSize: 12, fontWeight: '600', marginTop: 4 }}>{SETTLEMENT_TEXT.labels.staffPendingShortfall}</Text>
                )}
                </>
              )}
              {isStaff && staffNotice.state === 'paid' && (
                <Text data-testid="shortfall-staff-paid-hint" style={{ color: SETTLEMENT_COLORS.green, fontSize: 12, fontWeight: '600', marginTop: 4 }}>
                  {SETTLEMENT_TEXT.labels.staffPaidShortfall} {formatMoney(staffNotice.amount)}
                </Text>
              )}
            </View>
          )}

          {/* ⑤ 收支（按渠道分列，无跨账户混合合计） */}
          {['completed', 'returned'].includes(order?.status) && (order?.payment_records?.length > 0 || order?.refund_records?.length > 0) && (
            <View style={{ borderTop: '1px dashed #e4e4e7', marginTop: 8, paddingTop: 8 }}>
              <Text style={{ fontSize: 11, fontWeight: '700', color: '#a1a1aa', marginBottom: 4 }}>收支记录</Text>
              {(order.payment_records || []).map(pr => {
                // #1856: waived（优惠码全免）记录不作为支付行——减免金额以
                // 「优惠券抵扣」呈现，零减免的异常记录直接隐藏。
                const isWaived = pr.method === 'waived'
                const couponDiscount = Number(pr.coupon_discount || 0)
                if (isWaived && couponDiscount <= 0) return null
                if (isWaived) {
                  return <Row key={pr.id} label="优惠券抵扣" value={`-¥${formatCents(couponDiscount)}`} color={SETTLEMENT_COLORS.green} />
                }
                return <Row key={pr.id} label={`支付 · ${formatPayMethod(pr.method)}`.trim()} value={`¥${formatCents(Number(pr.amount))}`} />
              })}
              {(order.payment_records || []).length > 0 && (
                <Row label="支付合计" value={`¥${formatCents(order.payment_records.filter(p => p.method !== 'waived').reduce((s, p) => s + Number(p.amount || 0), 0))}`} />
              )}
              {(order.refund_records || []).some(rf => Number(rf.amount) > 0) && (
                <>
                  <Text style={{ fontSize: 11, fontWeight: '700', color: '#a1a1aa', marginTop: 4, marginBottom: 2 }}>退款记录</Text>
                  {['cash', 'points', 'other'].map((channel) => {
                    const rows = (order.refund_records || []).filter(rf => Number(rf.amount) > 0 && refundChannelOf(rf.method) === channel)
                    if (rows.length === 0) return null
                    return (
                      <View key={channel} data-testid={`refund-channel-${channel}`}>
                        <Text style={{ fontSize: 11, fontWeight: '700', color: '#a1a1aa', marginTop: 2, marginBottom: 2 }}>{REFUND_CHANNEL_LABELS[channel]}</Text>
                        {rows.map(rf => (
                          <Row key={rf.id} label={formatRefundMethodLabel(rf.method)} value={`-¥${formatCents(Number(rf.amount))}`} color={SETTLEMENT_COLORS.green} />
                        ))}
                      </View>
                    )
                  })}
                </>
              )}
            </View>
          )}

          {/* 定损费用预览（#1707）：待回应定损态由后端 damage 对象返回 */}
          {order.damage && (
            <View style={{ borderTop: '1px dashed #e4e4e7', marginTop: 8, paddingTop: 8 }}>
              <Text style={{ fontSize: 11, fontWeight: '700', color: '#a1a1aa', marginBottom: 4 }}>定损费用预览</Text>
              {order.damage.actual_rent_days > 0 && (
                <Row label="实际租期" value={`${order.damage.actual_rent_days} 天`} />
              )}
              {Number(order.damage.actual_rent_amount) > 0 && (
                <Row label="实际租金" value={`¥${formatCents(Number(order.damage.actual_rent_amount))}`} />
              )}
              <Row
                label={`赔偿金额${order.damage.status === 'pending' ? '（等待回应中）' : order.damage.status === 'appealed' ? '（申诉中）' : ''}`}
                value={`¥${formatCents(Number(order.damage.damage_amount))}`} color="#ef4444"
              />
              {Number(order.damage.refund) > 0 && (
                <Row label="退款" value={`¥${formatCents(Number(order.damage.refund))}`} color="#16a34a" />
              )}
              {Number(order.damage.shortfall) > 0 && (
                <Row label="应补缴" value={`¥${formatCents(Number(order.damage.shortfall))}`} color="#ef4444" />
              )}
            </View>
          )}

          {/* 合同快照 (collapsed) */}
          {pb && typeof pb === 'object' && (
            <View style={{ marginTop: 12, borderTop: '1px dashed #e4e4e7', paddingTop: 10 }}>
              <View
                onClick={() => setShowContract(!showContract)}
                style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between' }}
              >
                <Text style={{ fontSize: 13, fontWeight: '700', color: '#71717a' }}>合同快照</Text>
                <Text style={{ fontSize: 11, color: '#a1a1aa' }}>{showContract ? '收起 ▲' : '展开 ▼'}</Text>
              </View>
              {showContract && (
                <View style={{ marginTop: 8 }}>
                  {(() => {
                    const tiers = pb.tier_segments
                    const hasTiers = Array.isArray(tiers) && tiers.length > 0
                    const policies = pb.applied_policies
                    const policiesAfterTier = Array.isArray(policies)
                      ? policies.filter(p => p.type !== 'tier_discount')
                      : []

                    return (
                      <View>
                        {hasTiers ? (
                          <View style={{ marginBottom: 4 }}>
                            <Text style={{ fontSize: 13, fontWeight: '600', color: '#52525b', marginBottom: 6 }}>阶梯定价</Text>
                            {tiers.map((seg, i) => {
                              const discountLabel = seg.discount < 1
                                ? `${Math.round((1 - seg.discount) * 100)}折`
                                : ''
                              return (
                                <View key={i} style={{ paddingVertical: 3, paddingLeft: 8 }}>
                                  <Text style={{ fontSize: 12, color: '#71717a' }}>
                                    第{seg.tier}阶{seg.days}天: ¥{formatCents(Number(seg.rate))}/天 × {seg.days}天
                                    {seg.discount < 1 ? ` (${discountLabel})` : ''}
                                    {' = '}
                                    <Text style={{ fontWeight: '700', color: '#000' }}>
                                      ¥{formatCents(Number(seg.subtotal))}
                                    </Text>
                                  </Text>
                                </View>
                              )
                            })}
                            <View style={{ borderTop: '1px dashed #e4e4e7', marginTop: 4, paddingTop: 4, paddingLeft: 8 }}>
                              <Text style={{ fontSize: 13, fontWeight: '700', color: '#000' }}>
                                租金小计 ¥{formatCents(Number(pb.total_amount || 0))}
                              </Text>
                            </View>
                            {policiesAfterTier.length > 0 && (
                              <View style={{ paddingLeft: 8, paddingTop: 2 }}>
                                {policiesAfterTier.map((p, i) => (
                                  <Text key={i} style={{ fontSize: 11, color: '#a1a1aa', marginTop: 1 }}>
                                    {p.plan_name}: {Math.round((1 - p.rate) * 100)}折
                                  </Text>
                                ))}
                              </View>
                            )}
                          </View>
                        ) : (
                          <View>
                            <Row label="日租金" value={`¥${formatCents(Number(pb.final_daily_rent || pb.base_daily_rent || 0))}`} />
                            {pb.base_daily_rent && pb.final_daily_rent < pb.base_daily_rent && (
                              <Row label="原价" value={`¥${formatCents((pb.base_daily_rent || 0))}/天`} color="#a1a1aa" />
                            )}
                            {pb.rent_days > 0 && <Row label="合同租期（天）" value={pb.rent_days} />}
                            <Row label="租金" value={`¥${formatCents(Number(pb.total_amount || 0))}`} />
                          </View>
                        )}
                      </View>
                    )
                  })()}
                  {deposit > 0 && !order.deposit_waived && (
                    <View>
                      <Row label="押金" value={`¥${formatCents(Number(deposit))}`} />
                      {pb?.deposit_method && (
                        <Text style={{ fontSize: 11, color: '#a1a1aa', textAlign: 'right', marginTop: -2 }}>
                          {pb.deposit_method === 'total_price'
                            ? `乐器总价值 ¥${formatCents((pb.total_price || 0 || 0))}`
                            : (pb.deposit_multiplier > 0
                                ? `日租金 × ${pb.deposit_multiplier}倍`
                                : '')}
                        </Text>
                      )}
                    </View>
                  )}
                  {order.deposit_waived && (
                    <Row label="押金" value="免押金" color="#16a34a" />
                  )}
                  {showShippingFee && <Row label="物流费" value={`¥${formatCents(shippingFee)}`} />}
                </View>
              )}
            </View>
          )}
        </View>

        {/* Guarantor info (deposit-free orders, #1557) */}
        {order.deposit_waived && (
          <View style={{ backgroundColor: '#fff', margin: 16, borderRadius: 16, padding: 16, boxShadow: '0 1px 2px rgba(0,0,0,0.05)' }}>
            <Text style={{ fontSize: 16, fontWeight: '900', color: '#000', marginBottom: 12 }}>担保人信息</Text>
            {(order.guarantors || []).length > 0 ? order.guarantors.map((g, i) => (
              <View key={g.id || i} style={{ backgroundColor: '#fafafa', borderRadius: 8, padding: 10, marginBottom: 8 }}>
                <Text style={{ fontSize: 13, fontWeight: '600', color: '#000' }}>{g.name} · {g.phone}</Text>
                {g.company || g.title ? (
                  <Text style={{ fontSize: 12, color: '#71717a', marginTop: 2 }}>{[g.company, g.title].filter(Boolean).join(' / ')}</Text>
                ) : null}
                {g.address ? <Text style={{ fontSize: 12, color: '#71717a', marginTop: 2 }}>{g.address}</Text> : null}
              </View>
            )) : (
              <Text style={{ fontSize: 12, color: '#a1a1aa' }}>暂无担保人信息</Text>
            )}
            {/* #1867: uploaded recommendation letter for staff review */}
            {order.recommendation_letter ? (
              <View style={{ backgroundColor: '#fafafa', borderRadius: 8, padding: 10 }}
                onClick={() => Taro.previewImage({ urls: [fixImg(order.recommendation_letter)] })}>
                <Text style={{ fontSize: 13, fontWeight: '600', color: '#000' }}>✍️ 推荐信</Text>
                <Text style={{ fontSize: 12, color: '#2563eb', marginTop: 2 }}>点击查看</Text>
              </View>
            ) : null}
          </View>
        )}

        {/* Staff: deposit-free warning + guarantors (#1557) */}
        {showStaffShip && order.deposit_waived && (
          <View style={{ backgroundColor: '#fef3c7', margin: 16, borderRadius: 16, padding: 16, border: '1px solid #fde68a' }}>
            <View style={{ display: 'flex', gap: 8, marginBottom: 8 }}>
              <Text style={{ fontSize: 16 }}>⚠️</Text>
              <Text style={{ fontSize: 14, fontWeight: '700', color: '#92400e' }}>本订单为免押金订单</Text>
            </View>
            <Text style={{ fontSize: 12, color: '#b45309', marginBottom: 10, lineHeight: '18px' }}>
              请核实以下担保人信息，若担保人不符合要求应取消订单：
            </Text>
            {(order.guarantors || []).map((g, i) => (
              <View key={g.id || i} style={{ backgroundColor: '#fff', borderRadius: 8, padding: 10, marginBottom: 8 }}>
                <Text style={{ fontSize: 13, fontWeight: '600', color: '#000' }}>{g.name} - {g.phone}</Text>
                <Text style={{ fontSize: 12, color: '#71717a', marginTop: 2 }}>{[g.company, g.title].filter(Boolean).join(' / ') || '-'}</Text>
                {g.address && <Text style={{ fontSize: 12, color: '#71717a', marginTop: 2 }}>{g.address}</Text>}
              </View>
            ))}
          </View>
        )}

        {/* Customer: receive photos (shipped) */}
        {!isStaff && status === 'shipped' && (
          <View style={{ backgroundColor: '#fff', margin: 16, borderRadius: 16, padding: 16, boxShadow: '0 1px 2px rgba(0,0,0,0.05)' }}>
            <Text style={{ fontSize: 16, fontWeight: '900', color: '#000', marginBottom: 4 }}>收货拍照留档</Text>
            <Text style={{ fontSize: 12, color: '#a1a1aa', marginBottom: 8 }}>请拍摄乐器到达时的状态</Text>
            <PhotoPicker photos={receivePhotos} setPhotos={setReceivePhotos} />
          </View>
        )}

        {/* Timeline Logs */}
        {orderLogs.length > 0 && (<>
          <View style={{ backgroundColor: '#fff', margin: 16, borderRadius: 16, padding: 16, boxShadow: '0 1px 2px rgba(0,0,0,0.05)' }}>
            <Text style={{ fontSize: 16, fontWeight: '900', color: '#000', marginBottom: 12 }}>订单动态</Text>
            {orderLogs.map((log, idx) => {
              const isCurrent = log.event === order.status
              const isFuture = (() => {
                const orderIdx = Object.keys(EVENT_LABELS).indexOf(order.status)
                const eventIdx = Object.keys(EVENT_LABELS).indexOf(log.event)
                return eventIdx >= 0 && orderIdx >= 0 && eventIdx > orderIdx
              })()
              const dotStyle = isCurrent
                ? { backgroundColor: '#000', width: 10, height: 10, borderRadius: 10 }
                : isFuture
                  ? { border: '2px solid #d4d4d8', borderRadius: 10, width: 10, height: 10 }
                  : { backgroundColor: '#d4d4d8', width: 10, height: 10, borderRadius: 10 }
              return (
                <View key={idx} style={{ display: 'flex', gap: 8, paddingBottom: idx < orderLogs.length - 1 ? 12 : 0 }}>
                  <View style={{ display: 'flex', flexDirection: 'column', alignItems: 'center' }}>
                    <View style={dotStyle} />
                    {idx < orderLogs.length - 1 && <View style={{ width: 1, flex: 1, backgroundColor: '#e4e4e7' }} />}
                  </View>
                  <View style={{ flex: 1 }}>
                    <Text style={{
                      fontSize: 13, fontWeight: '700',
                      color: isCurrent ? '#000' : isFuture ? '#d4d4d8' : '#71717a',
                    }}>
                      {EVENT_LABELS[log.event] || log.event}
                    </Text>
                    <Text style={{ fontSize: 11, color: '#a1a1aa', marginTop: 2, display: 'block' }}>
                      {formatBeijingDateTimeShort(log.time || log.created_at)}
                      {log.operator ? ` · ${log.operator === 'system' ? '系统' : log.operator}` : ''}
                    </Text>
                  </View>
                </View>
              )
            })}
          </View>
          {logHasMore && (
            <View onClick={fetchMoreLogs} style={{ marginTop: 12, paddingTop: 10, paddingBottom: 10, borderRadius: 12, backgroundColor: '#f4f4f5', display: 'flex', alignItems: 'center', justifyContent: 'center' }}>
              <Text style={{ fontSize: 13, fontWeight: '700', color: '#71717a' }}>加载更多</Text>
            </View>
          )}
        </>)}
      </ScrollView>

      {/* 定损信息面板（#1707）：待回应定损/定损申诉态展示 + 接受/拒绝入口 */}
      {order.damage && (
        <View style={{ backgroundColor: '#fff', margin: 16, borderRadius: 16, padding: 16, boxShadow: '0 1px 2px rgba(0,0,0,0.05)' }}>
          <Text style={{ fontSize: 16, fontWeight: '900', color: '#000', marginBottom: 12 }}>定损信息</Text>
          <Row label="定损金额" value={`¥${formatCents(Number(order.damage.damage_amount))}`} color="#ef4444" />
          {order.damage.description ? (
            <Row label="定损说明" value={order.damage.description} />
          ) : (
            <Row label="定损说明" value="暂无" color="#a1a1aa" />
          )}
          {(order.damage.photos || []).length > 0 && (
            <View style={{ flexDirection: 'row', flexWrap: 'wrap', marginTop: 8, marginBottom: 4 }}>
              {(order.damage.photos || []).map((p, i) => (
                <Image
                  key={i}
                  src={fixImg(p)}
                  mode="aspectFill"
                  style={{ width: 72, height: 72, borderRadius: 8, marginRight: 8, marginBottom: 8, backgroundColor: '#f4f4f5' }}
                  onClick={() => Taro.previewImage({ urls: (order.damage.photos || []).map(fixImg), current: fixImg(p) })}
                />
              ))}
            </View>
          )}
          {order.damage.status === 'pending' && !isStaff && (
            <View style={{ flexDirection: 'row', marginTop: 8 }}>
              <View
                onClick={() => handleDamageAccept(order.damage)}
                style={{ flex: 1, padding: '9px 0', backgroundColor: '#0ea5e9', borderRadius: 10, textAlign: 'center', marginRight: 6 }}
              >
                <Text style={{ color: '#fff', fontWeight: '700', fontSize: 14 }}>接受</Text>
              </View>
              <View
                onClick={() => handleDamageReject(order.damage)}
                style={{ flex: 1, padding: '9px 0', backgroundColor: '#f4f4f5', borderWidth: 1, borderStyle: 'solid', borderColor: '#d4d4d8', borderRadius: 10, textAlign: 'center', marginLeft: 6 }}
              >
                <Text style={{ color: '#52525b', fontWeight: '700', fontSize: 14 }}>拒绝</Text>
              </View>
            </View>
          )}
          {order.damage.status !== 'pending' && (
            <View style={{ marginTop: 4 }}>
              <Text style={{ fontSize: 13, color: '#71717a' }}>
                {order.damage.status === 'agreed' ? '已接受定损' : order.damage.status === 'appealed' ? '已提交申诉' : `定损状态：${order.damage.status}`}
              </Text>
              {order.damage.status === 'agreed' && order.damage.shortfall > 0 && (
                <View
                  onClick={() => Taro.navigateTo({ url: `/pages-weapp/payment/index?type=damage&id=${id}` })}
                  style={{ marginTop: 8, padding: '9px 0', backgroundColor: '#0ea5e9', borderRadius: 10, textAlign: 'center' }}
                >
                  <Text style={{ color: '#fff', fontWeight: '700', fontSize: 14 }}>去支付 ¥{formatCents(order.damage.shortfall)}</Text>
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
              onClick={() => Taro.navigateTo({ url: `/pages-weapp/agreement-sign/index?order_id=${id}` })}
              className="mt-3 py-3 bg-black text-white rounded-2xl font-black text-sm text-center"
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
      <View style={{ position: 'fixed', bottom: 0, left: 0, right: 0, backgroundColor: '#fff', borderTop: '1px solid #f4f4f5', padding: 16, paddingBottom: 16 + safeBottom }}>
        {isStaff ? (
          <>
            {showStaffShip && (
              <View onClick={() => Taro.navigateTo({ url: `/pages-weapp/shipping-interface/index?order_id=${id}` })}
                style={btnStyle('#000')}>📦 发货</View>
            )}
            {showStaffCancel && (
              <View onClick={actionLoading ? undefined : handleStaffCancel}
                style={{ ...btnStyle('#ef4444'), opacity: actionLoading ? 0.5 : 1 }}>
                {/* #1920: ❌ 红叉 emoji 与红底同色不可见 → 白色 ✕ */}
                {actionLoading ? '处理中...' : '✕ 取消订单'}
              </View>
            )}
            {showStaffTransit && (
              <View onClick={() => Taro.navigateTo({ url: `/pages-weapp/shipping-interface/index?order_id=${id}` })}
                style={btnStyle('#06b6d4')}>🚚 接收并转发</View>
            )}
            {showStaffDeliver && (
              <View data-testid="staff-order-deliver-btn" onClick={() => Taro.navigateTo({ url: `/pages-weapp/staff-deliver-confirm/index?order_id=${id}&instrument=${order.instrument_id}` })}
                style={btnStyle('#15803d')}>📦 代收货</View>
            )}
            {showStaffReceive && (
              <View onClick={() => Taro.navigateTo({ url: `/pages-weapp/receiving-interface/index?order_id=${id}` })}
                style={btnStyle('#be123c')}>↩️ 接收</View>
            )}
            {showStaffRefund && (
              <View data-testid="staff-refund-btn" onClick={actionLoading || order.settlement?.refund_status === 'refunding' ? undefined : handleStaffRefund}
                style={{ ...btnStyle('#d97706'), opacity: actionLoading || order.settlement?.refund_status === 'refunding' ? 0.5 : 1 }}>
                {actionLoading || order.settlement?.refund_status === 'refunding' ? '退款处理中...' : order.settlement?.refund_status === 'failed' ? '💸 重试退款' : '💸 退款'}
              </View>
            )}
            {!showStaffShip && !showStaffTransit && !showStaffReceive && !showStaffRefund && (
              <View style={{ ...btnStyle('#a1a1aa'), backgroundColor: '#f4f4f5', color: '#71717a', cursor: 'default' }}>
                {status === 'reserved' ? '⏳ 未支付'
                : status === 'shipped' ? '✅ 乐器已发货，等待用户签收'
                : status === 'in_lease' ? '✅ 租赁中'
                : status === 'expired' ? '⚠️ 租约已超期'
                : ['returned', 'completed'].includes(status) ? '✅ 该订单已完成'
                : status === 'cancelled' ? '❌ 该订单已取消'
                : status === 'transferred' ? '✅ 已过户'
                : status === 'returning' ? '↩️ 乐器归还中，等待验收'
                : statusDef.label}
              </View>
            )}
          </>
        ) : (
          <>
            {showPayButton && (
              <View onClick={actionLoading ? undefined : handlePay}
                style={{ ...btnStyle('#000'), opacity: actionLoading ? 0.5 : 1 }}>
                {actionLoading ? '处理中...' : '💳 支付'}
              </View>
            )}
            {showCancelButton && (
              <View onClick={actionLoading ? undefined : handleCancel}
                style={{ ...btnStyle('#ef4444'), opacity: actionLoading ? 0.5 : 1 }}>
                {/* #1920: ❌ 红叉 emoji 与红底同色不可见 → 白色 ✕ */}
                {actionLoading ? '处理中...' : '✕ 取消订单'}
              </View>
            )}
            {showReceiveButton && (
              <View onClick={actionLoading ? undefined : handleConfirmReceipt}
                style={{ ...btnStyle('#16a34a'), opacity: actionLoading ? 0.5 : 1 }}>
                {actionLoading ? '处理中...' : '✅ 确认收货'}
              </View>
            )}
            {showRenewButton && (
              <View onClick={() => Taro.navigateTo({ url: `/pages-weapp/renewal/index?id=${id}` })}
                style={{ ...btnStyle('#2563eb') }}>
                {'📅 续期'}
              </View>
            )}
            {showReturnButton && (
              <View onClick={handleReturn}
                style={btnStyle('#f97316')}>
                ↩️ 归还
              </View>
            )}
            {isTerminal && (
              <View style={{ ...btnStyle('#a1a1aa'), backgroundColor: '#f4f4f5', color: '#71717a', cursor: 'default' }}>
                {['completed', 'returned'].includes(status) ? '✅ 该订单已完成'
                : status === 'cancelled' ? '❌ 该订单已取消'
                : status === 'returning' ? '↩️ 乐器归还中，等待验收'
                : status === 'transferred' ? '✅ 已过户'
                : statusDef.label}
              </View>
            )}
          </>
        )}
      </View>
    </View>
  )
}

function Row({ label, value, color, mono, indent, testId, valueTestId, valueStyle }) {
  return (
    <View data-testid={testId} style={{ display: 'flex', justifyContent: 'space-between', paddingVertical: 6, paddingLeft: indent ? 12 : 0 }}>
      <Text style={{ fontSize: 13, color: indent ? '#a1a1aa' : '#71717a' }}>{label}</Text>
      <Text data-testid={valueTestId} style={{
        fontSize: 13, fontWeight: '700',
        color: color || (indent ? '#a1a1aa' : '#000'),
        fontFamily: mono ? 'monospace' : undefined,
        ...(valueStyle || {}),
      }}>
        {value}
      </Text>
    </View>
  )
}

function PhotoPicker({ photos, setPhotos, max = 10 }) {
  return (
    <View style={{ display: 'flex', flexWrap: 'wrap', gap: 8 }}>
      {photos.map((file, i) => (
        <View key={i} style={{ width: 80, height: 80, borderRadius: 8, backgroundColor: '#f4f4f5', position: 'relative', overflow: 'hidden' }}>
          <Image src={file} style={{ width: 80, height: 80, borderRadius: 8 }} mode="aspectFill" />
          <View onClick={() => setPhotos(prev => prev.filter((_, j) => j !== i))}
            style={{ position: 'absolute', top: 2, right: 2, width: 20, height: 20, borderRadius: 10, backgroundColor: 'rgba(0,0,0,0.5)', display: 'flex', alignItems: 'center', justifyContent: 'center' }}>
            <Text style={{ color: '#fff', fontSize: 12 }}>✕</Text>
          </View>
        </View>
      ))}
      {photos.length < max && (
        <View onClick={() => {
          Taro.chooseImage({ count: max - photos.length, sizeType: ['compressed'], sourceType: ['camera', 'album'] })
            .then(res => setPhotos(prev => [...prev, ...(res.tempFilePaths || [])]))
        }}
          style={{ width: 80, height: 80, borderRadius: 8, border: '1px dashed #d4d4d8', display: 'flex', alignItems: 'center', justifyContent: 'center', backgroundColor: '#fafafa' }}>
          <Text style={{ color: '#a1a1aa', fontSize: 24 }}>+</Text>
        </View>
      )}
    </View>
  )
}

function btnStyle(bgColor) {
  return {
    width: '100%',
    padding: '14px 0',
    backgroundColor: bgColor,
    color: '#fff',
    borderRadius: 16,
    fontWeight: '700',
    fontSize: 15,
    textAlign: 'center',
    cursor: 'pointer',
    marginBottom: 12,
  }
}
