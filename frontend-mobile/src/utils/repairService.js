// #3662：维修服务加价补差金额的唯一判定源（列表「我的维修服务」与详情页共用）。
// 拆分加价记录：max(0, 新总价 − (原修理费 + 原物料费))；历史/旧 payload 记录：max(0, 新修理费总价 − 原修理费)。
export function adjustPendingDiff(rr) {
  if (!rr) return null
  if (rr.adjust_labor_cents != null && rr.adjust_material_cents != null) {
    return Math.max(0,
      (Number(rr.adjust_labor_cents || 0) + Number(rr.adjust_material_cents || 0)) -
      (Number(rr.quote_repair_cents || 0) + Number(rr.quote_material_cents || 0)))
  }
  if (rr.adjusted_quote_cents != null) {
    return Math.max(0, Number(rr.adjusted_quote_cents) - Number(rr.quote_repair_cents || 0))
  }
  return null
}

// #3681：当前有效加价基准（原报价合计，全量口径）与是否已接受过加价
export function adjustBaseCents(rr) {
  const laborCents = Number(rr?.quote_repair_cents || 0)
  const materialCents = Number(rr?.quote_material_cents || 0)
  return { laborCents, materialCents, totalCents: laborCents + materialCents }
}
export function adjustAlreadyAccepted(rr) {
  return rr?.quote_status === 'accepted' && rr?.adjusted_quote_cents != null
}

// #3718：维修服务报价展示派生口径（与 PC repairAccess.repairQuoteTotals 同语义/同键名）。
export function repairQuoteTotals(rr) {
  const toCents = (v) => {
    const n = Number(v)
    return Number.isFinite(n) ? Math.trunc(n) : 0
  }
  const repairCents = toCents(rr?.quote_repair_cents)
  const materialCents = toCents(rr?.quote_material_cents)
  const logisticsCents = toCents(rr?.quote_logistics_cents)
  const quoteSubtotalCents = repairCents + materialCents
  const quoteTotalCents = quoteSubtotalCents + logisticsCents
  const hasAdjust = rr?.adjusted_quote_cents != null
  const splitAdjust = rr?.adjust_labor_cents != null && rr?.adjust_material_cents != null
  let adjustedSubtotalCents = null
  if (hasAdjust) {
    adjustedSubtotalCents = splitAdjust
      ? toCents(rr.adjusted_quote_cents)
      : toCents(rr.adjusted_quote_cents) + materialCents
  }
  const adjustedTotalCents = adjustedSubtotalCents == null ? null : adjustedSubtotalCents + logisticsCents
  return {
    repairCents,
    materialCents,
    logisticsCents,
    quoteSubtotalCents,
    quoteTotalCents,
    hasAdjust,
    splitAdjust,
    adjustedSubtotalCents,
    adjustedTotalCents,
  }
}
