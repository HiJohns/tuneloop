// #3747: single presentation contract for mobile settlement views.
// Labels, colors, formatting and direct backend-field reads only.
// No amount aggregation, difference or direction inference lives here.
import { formatCents } from './money.js'

export const SETTLEMENT_TEXT = {
  sections: {
    paid: '实付部分',
    payable: '实际应付部分',
    split: '分账结算',
    status: '结算状态与操作',
  },
  toggle: {
    collapsed: '➕',
    expanded: '➖',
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
    goPayShortfall: '去补缴',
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
  },
}

export const SETTLEMENT_SECTION_DEFAULT_EXPANDED = false

export function sectionToggleSymbol(expanded) {
  return expanded ? SETTLEMENT_TEXT.toggle.expanded : SETTLEMENT_TEXT.toggle.collapsed
}

export const SETTLEMENT_COLORS = {
  black: '#000000',
  gray: '#71717a',
  green: '#16a34a',
  red: '#ef4444',
  blue: '#2563eb',
  orange: '#f59e0b',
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
  const text = String(safeNumber(points)).replace(/^-/, '')
  return `${text} 点（面值 ¥${formatCents(safeNumber(cents))}）`
}

export function hasSettlementAccounts(feeDetail) {
  return !!(feeDetail && feeDetail.points_account && feeDetail.cash_account && feeDetail.payable_account)
}

export function readPaidComposition(feeDetail, settlement) {
  const points = feeDetail?.points_account
  const cash = feeDetail?.cash_account
  return {
    pointsUsed: safeNumber(points?.used_points),
    pointsUsedFaceCents: safeNumber(points?.used_cents),
    cashPaidCollectedCents: safeNumber(cash?.cash_paid_collected_cents),
    prepaidUsedCents: safeNumber(settlement?.breakdown?.prepaid_points_used_cents),
  }
}

export function readPayableComposition(feeDetail) {
  const points = feeDetail?.points_account
  const cash = feeDetail?.cash_account
  return {
    pointsConsumed: safeNumber(points?.consumed_points),
    pointsConsumedFaceCents: safeNumber(points?.consumed_cents),
    cashPayableCents: safeNumber(cash?.cash_shortfall_cents),
  }
}

export function readSplitAccounts(feeDetail) {
  const points = feeDetail?.points_account
  const cash = feeDetail?.cash_account
  return {
    points: {
      used: safeNumber(points?.used_points),
      consumed: safeNumber(points?.consumed_points),
      consumedCents: safeNumber(points?.consumed_cents),
      refund: safeNumber(points?.refund_points),
      refundCents: safeNumber(points?.refund_cents),
    },
    cash: {
      collectedCents: safeNumber(cash?.cash_paid_collected_cents),
      direction: cash?.net_cash_direction,
      refundableCents: safeNumber(cash?.cash_refundable_cents),
      shortfallCents: safeNumber(cash?.cash_shortfall_cents),
    },
  }
}

export function readPayableDamageCents(feeDetail) {
  const blockDamage = feeDetail?.payable_block?.damage_fee?.amount
  if (blockDamage !== undefined && blockDamage !== null) return safeNumber(blockDamage)
  return safeNumber(feeDetail?.payable_account?.damage_fee_cents)
}

export function cashShortfallDetailRows(feeDetail) {
  const payable = feeDetail?.payable_account || {}
  const rows = []
  if (safeNumber(payable.overdue_fee_cents) > 0) {
    rows.push({ key: 'overdue', label: SETTLEMENT_TEXT.labels.shortfallOverdue, cents: safeNumber(payable.overdue_fee_cents) })
  }
  if (safeNumber(payable.shipping_fee_cents) > 0) {
    rows.push({ key: 'shipping', label: SETTLEMENT_TEXT.labels.shortfallShipping, cents: safeNumber(payable.shipping_fee_cents) })
  }
  if (safeNumber(payable.damage_fee_cents) > 0) {
    rows.push({ key: 'damage', label: SETTLEMENT_TEXT.labels.shortfallDamage, cents: safeNumber(payable.damage_fee_cents) })
  }
  return rows
}

export function netCashDirectionLabel(direction) {
  if (direction === 'refund') return { key: 'refund', label: SETTLEMENT_TEXT.labels.cashRefund, color: SETTLEMENT_COLORS.green }
  if (direction === 'shortfall') return { key: 'shortfall', label: SETTLEMENT_TEXT.labels.cashShortfall, color: SETTLEMENT_COLORS.red }
  if (direction === 'none') return { key: 'none', label: SETTLEMENT_TEXT.labels.noCashAdjustment, color: SETTLEMENT_COLORS.gray }
  return null
}

export function settlementStatusBadge(order) {
  const settlement = order?.settlement
  if (!settlement) return null
  const refundStatus = settlement.refund_status
  const cash = order?.fee_detail?.cash_account
  if (safeNumber(settlement.payable_shortfall) > 0) {
    return { text: SETTLEMENT_TEXT.labels.pendingShortfall, color: SETTLEMENT_COLORS.orange }
  }
  if (order?.status === 'deposit_refunding' || refundStatus === 'refunding') {
    return { text: SETTLEMENT_TEXT.labels.settling, color: SETTLEMENT_COLORS.orange }
  }
  if (refundStatus === 'failed') {
    return { text: SETTLEMENT_TEXT.labels.refundFailed, color: SETTLEMENT_COLORS.red }
  }
  if (refundStatus === 'completed') {
    if (cash?.net_cash_direction === 'refund') {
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
  const refundStatus = settlement?.refund_status
  if (!refundStatus) return ''
  if (refundStatus === 'refunding') return SETTLEMENT_TEXT.labels.refundProcessing
  if (refundStatus === 'failed') return SETTLEMENT_TEXT.labels.refundFailed
  if (refundStatus === 'completed') {
    if (hasSettlementAccounts(feeDetail)) {
      const cash = feeDetail?.cash_account
      if (cash?.net_cash_direction === 'refund') return SETTLEMENT_TEXT.labels.refunded
      if (safeNumber(feeDetail?.points_account?.refund_points) > 0) return SETTLEMENT_TEXT.labels.completed
      return SETTLEMENT_TEXT.labels.noRefundNeeded
    }
    return safeNumber(settlement.cash_refundable) > 0
      ? SETTLEMENT_TEXT.labels.refunded
      : SETTLEMENT_TEXT.labels.noRefundNeeded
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
  if (text === SETTLEMENT_TEXT.labels.refunded || text === SETTLEMENT_TEXT.labels.completed) return SETTLEMENT_COLORS.green
  if (text === SETTLEMENT_TEXT.labels.refundFailed) return SETTLEMENT_COLORS.red
  return SETTLEMENT_COLORS.orange
}

export function staffShortfallNotice(order) {
  const settlement = order?.settlement
  if (!settlement) return { state: 'none', amount: 0 }
  if (safeNumber(settlement.payable_shortfall) > 0) {
    return { state: 'pending', amount: safeNumber(settlement.payable_shortfall) }
  }
  const status = order?.status
  if (status === 'cancelled' || status === 'transferred') return { state: 'none', amount: 0 }
  const cashShortfall = safeNumber(order?.fee_detail?.cash_account?.cash_shortfall_cents)
  if (cashShortfall > 0) return { state: 'paid', amount: cashShortfall }
  return { state: 'none', amount: 0 }
}
