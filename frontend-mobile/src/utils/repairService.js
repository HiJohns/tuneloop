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
