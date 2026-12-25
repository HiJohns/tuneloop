// #3662/#3720：维修服务加价补差金额的唯一判定源（列表「我的维修服务」与详情页共用）。
// #3720：有效加价后物流费（未记录时沿用原报价物流预估）。
export function adjustLogisticsCents(rr) {
  if (rr?.adjust_logistics_cents != null) return Number(rr.adjust_logistics_cents)
  return Number(rr?.quote_logistics_cents || 0)
}

// #3720：加价后全量总价（拆分：adjusted_quote_cents + 有效物流费；旧记录：+ 原物料费 + 有效物流费）。
export function adjustDisplayTotalCents(rr) {
  if (!rr) return 0
  const eff = adjustLogisticsCents(rr)
  const split = rr.adjust_labor_cents != null && rr.adjust_material_cents != null
  if (rr.adjusted_quote_cents != null) {
    return Number(rr.adjusted_quote_cents) + (split ? 0 : Number(rr.quote_material_cents || 0)) + eff
  }
  return Number(rr.quote_repair_cents || 0) + Number(rr.quote_material_cents || 0) + eff
}

// #3662/#3720：拆分加价记录：max(0, 全量新总价 − 原报价全量合计)；
// 历史/旧 payload 记录：max(0, (新修理费总价 + 有效物流费) − (原修理费 + 原物流费预估))（未传新物流字段时等价旧公式）。
export function adjustPendingDiff(rr) {
  if (!rr) return null
  const eff = adjustLogisticsCents(rr)
  if (rr.adjust_labor_cents != null && rr.adjust_material_cents != null) {
    return Math.max(0,
      (Number(rr.adjust_labor_cents || 0) + Number(rr.adjust_material_cents || 0) + eff) -
      (Number(rr.quote_repair_cents || 0) + Number(rr.quote_material_cents || 0) + Number(rr.quote_logistics_cents || 0)))
  }
  if (rr.adjusted_quote_cents != null) {
    return Math.max(0,
      (Number(rr.adjusted_quote_cents) + eff) -
      (Number(rr.quote_repair_cents || 0) + Number(rr.quote_logistics_cents || 0)))
  }
  return null
}

// #3681/#3720：当前有效加价基准（原报价全量合计，含物流费预估）与是否已接受过加价
export function adjustBaseCents(rr) {
  const laborCents = Number(rr?.quote_repair_cents || 0)
  const materialCents = Number(rr?.quote_material_cents || 0)
  const logisticsCents = Number(rr?.quote_logistics_cents || 0)
  return { laborCents, materialCents, logisticsCents, totalCents: laborCents + materialCents + logisticsCents }
}
export function adjustAlreadyAccepted(rr) {
  return rr?.quote_status === 'accepted' && rr?.adjusted_quote_cents != null
}

// #3718/#3720：维修服务报价展示派生口径（与 PC repairAccess.repairQuoteTotals 同语义/同键名；
// 加价后合计（含物流费）按有效物流费 adjust_logistics_cents ?? quote_logistics_cents 计算）。
export function repairQuoteTotals(rr) {
  const toCents = (v) => {
    const n = Number(v)
    return Number.isFinite(n) ? Math.trunc(n) : 0
  }
  const repairCents = toCents(rr?.quote_repair_cents)
  const materialCents = toCents(rr?.quote_material_cents)
  const logisticsCents = toCents(rr?.quote_logistics_cents)
  const effectiveLogisticsCents = toCents(adjustLogisticsCents(rr))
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
  const adjustedTotalCents = adjustedSubtotalCents == null ? null : adjustedSubtotalCents + effectiveLogisticsCents
  return {
    repairCents,
    materialCents,
    logisticsCents,
    effectiveLogisticsCents,
    quoteSubtotalCents,
    quoteTotalCents,
    hasAdjust,
    splitAdjust,
    adjustedSubtotalCents,
    adjustedTotalCents,
  }
}
