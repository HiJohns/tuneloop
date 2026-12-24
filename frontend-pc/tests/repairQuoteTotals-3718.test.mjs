// #3718：PC 维修服务报价派生口径纯函数（初始/拆分加价/历史加价/空组件 + 负例）。
// 输出合同 token（scripts/verify-3718.sh r3）：
//   PC_HELPER_INITIAL_TOTAL=1 PC_HELPER_SPLIT_ADJUST_TOTAL=1 PC_HELPER_LEGACY_ADJUST_TOTAL=1
//   PC_HELPER_NO_MATERIAL=1 NEGATIVE_NAIVE_LEGACY_REJECTED=1
import test from 'node:test'
import assert from 'node:assert/strict'

import { repairQuoteTotals } from '../src/utils/repairAccess.js'

const bit = (v) => (v ? '1' : '0')

test('repairQuoteTotals 初始报价（16337E）：修理费 + 物料费 + 物流费预估 → 双合计', () => {
  const qt = repairQuoteTotals({
    quote_repair_cents: 50000,
    quote_material_cents: 100000,
    quote_logistics_cents: 5000,
  })
  const ok = qt.repairCents === 50000 &&
    qt.materialCents === 100000 &&
    qt.logisticsCents === 5000 &&
    qt.quoteSubtotalCents === 150000 &&
    qt.quoteTotalCents === 155000 &&
    qt.hasAdjust === false &&
    qt.splitAdjust === false &&
    qt.adjustedSubtotalCents === null &&
    qt.adjustedTotalCents === null
  console.log(`PC_HELPER_INITIAL_TOTAL=${bit(ok)}`)
  assert.equal(ok, true)
})

test('repairQuoteTotals 拆分加价（16337E）：新总价不含物流费 = adjusted_quote_cents，含物流费再加预估', () => {
  const qt = repairQuoteTotals({
    quote_repair_cents: 50000,
    quote_material_cents: 100000,
    quote_logistics_cents: 5000,
    adjust_labor_cents: 60000,
    adjust_material_cents: 110000,
    adjusted_quote_cents: 170000,
  })
  const ok = qt.quoteSubtotalCents === 150000 &&
    qt.quoteTotalCents === 155000 &&
    qt.hasAdjust === true &&
    qt.splitAdjust === true &&
    qt.adjustedSubtotalCents === 170000 &&
    qt.adjustedTotalCents === 175000
  console.log(`PC_HELPER_SPLIT_ADJUST_TOTAL=${bit(ok)}`)
  assert.equal(ok, true)
})

test('repairQuoteTotals 历史加价：新总价（不含物流费）= 旧新修理费总价 + 原物料费', () => {
  const qt = repairQuoteTotals({
    quote_repair_cents: 50000,
    quote_material_cents: 100000,
    quote_logistics_cents: 5000,
    adjusted_quote_cents: 60000,
  })
  const ok = qt.hasAdjust === true &&
    qt.splitAdjust === false &&
    qt.adjustedSubtotalCents === 160000 &&
    qt.adjustedTotalCents === 165000
  console.log(`PC_HELPER_LEGACY_ADJUST_TOTAL=${bit(ok)}`)
  assert.equal(ok, true)
})

test('repairQuoteTotals 物料/物流缺失按 0 处理', () => {
  const qt = repairQuoteTotals({
    quote_repair_cents: 50000,
    quote_material_cents: null,
    quote_logistics_cents: null,
  })
  const ok = qt.materialCents === 0 &&
    qt.logisticsCents === 0 &&
    qt.quoteSubtotalCents === 50000 &&
    qt.quoteTotalCents === 50000
  console.log(`PC_HELPER_NO_MATERIAL=${bit(ok)}`)
  assert.equal(ok, true)
})

test('可证伪负例：历史加价直接以 adjusted_quote_cents 当不含物流费总价（60000）与期望 160000/165000 冲突', () => {
  const qt = repairQuoteTotals({
    quote_repair_cents: 50000,
    quote_material_cents: 100000,
    quote_logistics_cents: 5000,
    adjusted_quote_cents: 60000,
  })
  const naiveSubtotal = 60000
  const rejected = qt.adjustedSubtotalCents === 160000 &&
    qt.adjustedTotalCents === 165000 &&
    naiveSubtotal !== qt.adjustedSubtotalCents &&
    naiveSubtotal !== qt.adjustedTotalCents
  console.log(`NEGATIVE_NAIVE_LEGACY_REJECTED=${bit(rejected)}`)
  assert.equal(rejected, true)
})
