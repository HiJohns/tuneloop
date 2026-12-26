// #3746: PC presentation contract for four-section settlement views.
// Labels, colors, formatting, direct backend-field reads, status and channel
// mapping. No amount aggregation, difference, or direction inference lives here.
import { formatCents } from './money.js'

export const SETTLEMENT_TEXT = {
  sections: {
    paid: '实付部分',
    payable: '实际应付部分',
    split: '分账结算',
    status: '结算状态与操作',
  },
  split: {
    points: '乐币明细',
    cash: '现金明细',
  },
  labels: {
    contractRent: '合同租金',
    deposit: '押金',
    depositWaived: '押金：免押金',
    renewal: '续费',
    couponDiscount: '优惠券抵扣',
    totalPaid: '合计实付',
    actualRent: '实际租金',
    overdueFee: '逾期费',
    shippingFee: '物流费',
    shippingFeeTotal: '物流费（含各段）',
    damageFee: '损坏赔偿',
    totalPayable: '实际应付合计',
    paymentComposition: '支付构成',
    pointsUsed: '乐币消耗',
    cashPaid: '现金实付',
    cashPayable: '现金应付',
    prepaidPoints: '预付点',
    splitPointsUsed: '使用乐币',
    splitPointsConsumed: '本单消耗',
    splitPointsRefund: '退还乐币',
    cashCollected: '已收现金',
    cashRefund: '应退现金',
    cashShortfall: '应补缴现金',
    noCashAdjustment: '无需现金退补',
    shortfallOverdue: '其中：逾期费',
    shortfallShipping: '其中：物流费',
    shortfallDamage: '其中：损坏赔偿',
    shortfallDue: '需补缴',
    staffPendingShortfall: '待顾客补缴',
    staffPaidShortfall: '顾客已补缴',
    refundProcessing: '退款处理中',
    refundFailed: '退款失败',
    refunded: '已退款',
    completed: '已完成',
    noRefundNeeded: '无需退款',
    pendingShortfall: '待补缴',
    settling: '结算处理中',
    processing: '处理中',
    refundMethod: '退款方式',
    refundStatus: '退款状态',
    paymentRecords: '支付记录',
    refundRecords: '退款记录',
    incomeRecords: '收支明细',
  },
}

export const SETTLEMENT_COLORS = {
  black: '#000000',
  gray: '#71717a',
  green: '#16a34a',
  red: '#ef4444',
  blue: '#2563eb',
  orange: '#f59e0b',
}

export const REFUND_CHANNEL_LABELS = {
  cash: '现金退款',
  points: '乐币退还',
  other: '其他',
}

export const REFUND_CHANNEL_ORDER = ['cash', 'points', 'other']

const REFUND_METHOD_LABELS = {
  wechat_pay: '现金退款（微信）',
  cash_withdrawal: '现金退款',
  gift_points: '乐币退还',
  prepaid: '预付点',
}

export const PAY_METHOD_TEXT = {
  jsapi: '微信支付',
  native: '扫码支付',
  waived: '优惠码免付',
  mock: '测试支付',
}

function safeNumber(value) {
  const n = Number(value || 0)
  return Number.isFinite(n) ? n : 0
}

export function formatMoney(cents) {
  return `¥${formatCents(safeNumber(cents))}`
}

export function formatPoints(points) {
  const text = String(safeNumber(points)).replace(/^-/, '')
  return `${text} 点`
}

export function formatPointFace(points, cents) {
  return `${formatPoints(points)}（面值 ${formatMoney(cents)}）`
}

export function formatPayMethod(method) {
  if (!method) return '支付'
  return PAY_METHOD_TEXT[method] || method
}

export function hasSettlementAccounts(feeDetail) {
  return !!(feeDetail && feeDetail.points_account && feeDetail.cash_account && feeDetail.payable_account)
}

export function readPaidComposition(feeDetail, settlement) {
  const points = feeDetail && feeDetail.points_account
  const cash = feeDetail && feeDetail.cash_account
  return {
    pointsUsed: safeNumber(points && points.used_points),
    pointsUsedFaceCents: safeNumber(points && points.used_cents),
    cashPaidCollectedCents: safeNumber(cash && cash.cash_paid_collected_cents),
    prepaidUsedCents: safeNumber(settlement && settlement.breakdown && settlement.breakdown.prepaid_points_used_cents),
  }
}

export function readPayableComposition(feeDetail) {
  const points = feeDetail && feeDetail.points_account
  const cash = feeDetail && feeDetail.cash_account
  return {
    pointsConsumed: safeNumber(points && points.consumed_points),
    pointsConsumedFaceCents: safeNumber(points && points.consumed_cents),
    cashPayableCents: safeNumber(cash && cash.cash_shortfall_cents),
  }
}

export function readSplitAccounts(feeDetail) {
  const points = feeDetail && feeDetail.points_account
  const cash = feeDetail && feeDetail.cash_account
  return {
    points: {
      used: safeNumber(points && points.used_points),
      consumed: safeNumber(points && points.consumed_points),
      consumedCents: safeNumber(points && points.consumed_cents),
      refund: safeNumber(points && points.refund_points),
      refundCents: safeNumber(points && points.refund_cents),
    },
    cash: {
      collectedCents: safeNumber(cash && cash.cash_paid_collected_cents),
      direction: cash && cash.net_cash_direction,
      refundableCents: safeNumber(cash && cash.cash_refundable_cents),
      shortfallCents: safeNumber(cash && cash.cash_shortfall_cents),
    },
  }
}

export function readPayableDamageCents(feeDetail) {
  const blockDamage = feeDetail && feeDetail.payable_block && feeDetail.payable_block.damage_fee
    ? feeDetail.payable_block.damage_fee.amount
    : undefined
  if (blockDamage !== undefined && blockDamage !== null) return safeNumber(blockDamage)
  return safeNumber(feeDetail && feeDetail.payable_account && feeDetail.payable_account.damage_fee_cents)
}

export function readPayableTotalCents(feeDetail) {
  const blockSubtotal = feeDetail && feeDetail.payable_block ? feeDetail.payable_block.subtotal : undefined
  if (blockSubtotal !== undefined && blockSubtotal !== null) return safeNumber(blockSubtotal)
  return safeNumber(feeDetail && feeDetail.payable_account && feeDetail.payable_account.payable_total_cents)
}

export function cashShortfallDetailRows(feeDetail) {
  const payable = (feeDetail && feeDetail.payable_account) || {}
  const rows = []
  if (safeNumber(payable.overdue_fee_cents) > 0) {
    rows.push({
      key: 'overdue',
      label: SETTLEMENT_TEXT.labels.shortfallOverdue,
      cents: safeNumber(payable.overdue_fee_cents),
      color: SETTLEMENT_COLORS.red,
    })
  }
  if (safeNumber(payable.shipping_fee_cents) > 0) {
    rows.push({
      key: 'shipping',
      label: SETTLEMENT_TEXT.labels.shortfallShipping,
      cents: safeNumber(payable.shipping_fee_cents),
      color: SETTLEMENT_COLORS.red,
    })
  }
  if (safeNumber(payable.damage_fee_cents) > 0) {
    rows.push({
      key: 'damage',
      label: SETTLEMENT_TEXT.labels.shortfallDamage,
      cents: safeNumber(payable.damage_fee_cents),
      color: SETTLEMENT_COLORS.red,
    })
  }
  return rows
}

export function netCashDirectionLabel(direction) {
  if (direction === 'refund') {
    return { key: 'refund', label: SETTLEMENT_TEXT.labels.cashRefund, color: SETTLEMENT_COLORS.green }
  }
  if (direction === 'shortfall') {
    return { key: 'shortfall', label: SETTLEMENT_TEXT.labels.cashShortfall, color: SETTLEMENT_COLORS.red }
  }
  if (direction === 'none') {
    return { key: 'none', label: SETTLEMENT_TEXT.labels.noCashAdjustment, color: SETTLEMENT_COLORS.gray }
  }
  return null
}

export function settlementStatusBadge(order) {
  const settlement = order && order.settlement
  if (!settlement) return null
  const refundStatus = settlement.refund_status
  const feeDetail = order && order.fee_detail
  if (safeNumber(settlement.payable_shortfall) > 0) {
    return { text: SETTLEMENT_TEXT.labels.pendingShortfall, color: SETTLEMENT_COLORS.orange }
  }
  if ((order && order.status === 'deposit_refunding') || refundStatus === 'refunding') {
    return { text: SETTLEMENT_TEXT.labels.settling, color: SETTLEMENT_COLORS.orange }
  }
  if (refundStatus === 'failed') {
    return { text: SETTLEMENT_TEXT.labels.refundFailed, color: SETTLEMENT_COLORS.red }
  }
  if (refundStatus === 'completed') {
    if (hasSettlementAccounts(feeDetail)) {
      const cash = feeDetail.cash_account || {}
      if (cash.net_cash_direction === 'refund' || safeNumber(cash.cash_refundable_cents) > 0) {
        return { text: SETTLEMENT_TEXT.labels.refunded, color: SETTLEMENT_COLORS.green }
      }
      return { text: SETTLEMENT_TEXT.labels.completed, color: SETTLEMENT_COLORS.green }
    }
    const legacyRefund = safeNumber(settlement.cash_refundable) > 0 ||
      safeNumber(settlement.prepaid_refunded) > 0 ||
      safeNumber(settlement.gift_points_refunded) > 0
    if (legacyRefund) {
      return { text: SETTLEMENT_TEXT.labels.refunded, color: SETTLEMENT_COLORS.green }
    }
    return { text: SETTLEMENT_TEXT.labels.completed, color: SETTLEMENT_COLORS.green }
  }
  if (refundStatus === 'pending') {
    return { text: SETTLEMENT_TEXT.labels.processing, color: SETTLEMENT_COLORS.orange }
  }
  return null
}

export function refundStatusText(settlement, feeDetail) {
  const refundStatus = settlement && settlement.refund_status
  if (!refundStatus) return ''
  if (refundStatus === 'refunding') return SETTLEMENT_TEXT.labels.refundProcessing
  if (refundStatus === 'failed') return SETTLEMENT_TEXT.labels.refundFailed
  if (refundStatus === 'completed') {
    if (hasSettlementAccounts(feeDetail)) {
      const cash = feeDetail.cash_account || {}
      if (cash.net_cash_direction === 'refund' || safeNumber(cash.cash_refundable_cents) > 0) {
        return SETTLEMENT_TEXT.labels.refunded
      }
      const points = feeDetail.points_account || {}
      if (safeNumber(points.refund_points) > 0) return SETTLEMENT_TEXT.labels.completed
      return SETTLEMENT_TEXT.labels.noRefundNeeded
    }
    const legacyRefund = safeNumber(settlement.cash_refundable) > 0 ||
      safeNumber(settlement.prepaid_refunded) > 0 ||
      safeNumber(settlement.gift_points_refunded) > 0
    return legacyRefund ? SETTLEMENT_TEXT.labels.refunded : SETTLEMENT_TEXT.labels.noRefundNeeded
  }
  if (refundStatus === 'pending') {
    return safeNumber(settlement.payable_shortfall) > 0
      ? SETTLEMENT_TEXT.labels.pendingShortfall
      : SETTLEMENT_TEXT.labels.processing
  }
  return refundStatus
}

export function refundStatusColor(settlement, feeDetail) {
  const text = refundStatusText(settlement, feeDetail)
  if (text === SETTLEMENT_TEXT.labels.refunded || text === SETTLEMENT_TEXT.labels.completed) {
    return SETTLEMENT_COLORS.green
  }
  if (text === SETTLEMENT_TEXT.labels.refundFailed) return SETTLEMENT_COLORS.red
  if (text === SETTLEMENT_TEXT.labels.noRefundNeeded) return SETTLEMENT_COLORS.gray
  if (!text) return SETTLEMENT_COLORS.gray
  return SETTLEMENT_COLORS.orange
}

export function staffShortfallNotice(order) {
  const status = order && order.status
  if (status === 'cancelled' || status === 'transferred') return { state: 'none', amountCents: 0 }
  const settlement = order && order.settlement
  if (!settlement) return { state: 'none', amountCents: 0 }
  if (safeNumber(settlement.payable_shortfall) > 0) {
    return { state: 'pending', amountCents: safeNumber(settlement.payable_shortfall) }
  }
  const cashShortfall = safeNumber(order && order.fee_detail && order.fee_detail.cash_account
    ? order.fee_detail.cash_account.cash_shortfall_cents
    : 0)
  if (cashShortfall > 0) return { state: 'paid', amountCents: cashShortfall }
  return { state: 'none', amountCents: 0 }
}

export function refundChannelOf(method) {
  if (method === 'wechat_pay' || method === 'cash_withdrawal') return 'cash'
  if (method === 'gift_points') return 'points'
  return 'other'
}

export function formatRefundMethodLabel(method) {
  if (!method) return '退款'
  return REFUND_METHOD_LABELS[method] || '退款'
}

export function groupRefundRecords(records) {
  const list = Array.isArray(records) ? records : []
  const groups = []
  REFUND_CHANNEL_ORDER.forEach((channel) => {
    const rows = list.filter((record) => refundChannelOf(record && record.method) === channel)
    if (rows.length > 0) {
      groups.push({ channel, label: REFUND_CHANNEL_LABELS[channel], records: rows })
    }
  })
  return groups
}
