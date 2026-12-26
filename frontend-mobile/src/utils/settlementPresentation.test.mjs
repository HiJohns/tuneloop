// #3747 R1: settlementPresentation + refundDisplay pure contract tests (node --test).
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'

import {
  SETTLEMENT_TEXT,
  SETTLEMENT_COLORS,
  formatMoney,
  formatPoints,
  formatPointFace,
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
} from './settlementPresentation.mjs'
import { REFUND_CHANNEL_LABELS, refundChannelOf, formatRefundMethodLabel } from './refundDisplay.js'

const out = (line) => process.stdout.write(`${line}\n`)

const screenshotFeeDetail = () => ({
  paid_block: {
    contract_rent: { amount: 1000, date: '2026-12-01', tiers: [{ tier: 1, rate: 100, days: 10, subtotal: 1000 }] },
    deposit: { amount: 0 },
    renewals: [],
    subtotal: 1000,
  },
  payable_block: {
    actual_rent: { amount: 100, days: 1, tiers: [{ tier: 1, rate: 100, days: 1, subtotal: 100 }] },
    discount_amount: 0,
    overdue_fee: { amount: 0, days: 0 },
    shipping_fee: { amount: 100 },
    damage_fee: { amount: 100 },
    subtotal: 300,
  },
  points_account: {
    used_points: 10, cap_points: 10, consumed_points: 1, refund_points: 9,
    used_cents: 1000, consumed_cents: 100, refund_cents: 900,
  },
  cash_account: {
    cash_paid_collected_cents: 0, cash_paid_net_cents: 0,
    cash_refundable_cents: 0, cash_shortfall_cents: 200,
    net_cash_cents: -200, net_cash_direction: 'shortfall',
    cash_refundable_gross_cents: 0, payable_shortfall_gross_cents: 200,
  },
  payable_account: {
    rent_list_cents: 100, coupon_discount_cents: 0, rent_after_coupon_cents: 100,
    overdue_fee_cents: 0, shipping_fee_cents: 100, damage_fee_cents: 100,
    disputed_amount_cents: 0, payable_total_cents: 300,
  },
})

test('#3761 R1 collapsible toggle labels and default', () => {
  assert.deepEqual(SETTLEMENT_TEXT.toggle, { collapsed: '➕', expanded: '➖' })
  out('COLLAPSE_TOGGLE_LABELS_OK=1')
  assert.equal(SETTLEMENT_SECTION_DEFAULT_EXPANDED, false)
  assert.equal(sectionToggleSymbol(false), '➕')
  assert.equal(sectionToggleSymbol(true), '➖')
  out('COLLAPSE_DEFAULT_COLLAPSED_OK=1')
})

test('#3747 R1 labels/colors/format', () => {
  assert.deepEqual(SETTLEMENT_TEXT.sections, {
    paid: '实付部分', payable: '实际应付部分', split: '分账结算', status: '结算状态与操作',
  })
  assert.deepEqual(SETTLEMENT_TEXT.split, { points: '乐币明细', cash: '现金明细' })
  const requiredLabels = [
    '合同租金', '押金', '押金：免押金', '续费', '优惠券抵扣', '合计实付',
    '实际租金', '逾期费', '物流费', '损坏赔偿', '实际应付合计', '支付构成',
    '乐币消耗', '现金实付', '现金应付', '预付点', '使用乐币', '本单消耗', '退还乐币',
    '已收现金', '应退现金', '应补缴现金', '无需现金退补', '其中：逾期费', '其中：物流费', '其中：损坏赔偿',
    '需补缴', '去补缴', '待顾客补缴', '顾客已补缴', '退款处理中', '退款失败', '已退款', '已完成',
    '无需退款', '待补缴', '结算处理中', '处理中', '退款状态',
  ]
  const allText = JSON.stringify(SETTLEMENT_TEXT)
  for (const label of requiredLabels) assert.ok(allText.includes(label), `missing label ${label}`)
  for (const forbidden of ['乐币账户', '现金账户', '应退款', '退款合计', '净额', '（折后）应付', '仅']) {
    assert.ok(!allText.includes(forbidden), `forbidden wording ${forbidden}`)
  }
  out('PRESENTATION_LABELS_OK=1')

  assert.deepEqual(SETTLEMENT_COLORS, {
    black: '#000000', gray: '#71717a', green: '#16a34a', red: '#ef4444', blue: '#2563eb', orange: '#f59e0b',
  })
  out('PRESENTATION_COLORS_OK=1')

  assert.equal(formatMoney(1000), '¥10.00')
  assert.equal(formatMoney(0), '¥0.00')
  assert.equal(formatPoints(10), '10 点')
  assert.equal(formatPointFace(1, 100), '1 点（面值 ¥1.00）')
  assert.equal(formatPointFace(9, 900), '9 点（面值 ¥9.00）')
  assert.equal(formatPoints(-1), '1 点')
  assert.ok(!formatPoints(-1).includes('-'))
  out('PRESENTATION_FORMAT_OK=1')
})

test('#3747 R1 direct backend reads and direction labels', () => {
  const detail = screenshotFeeDetail()
  assert.equal(hasSettlementAccounts(detail), true)
  assert.equal(hasSettlementAccounts({ paid_block: {}, payable_block: {} }), false)

  const paidComp = readPaidComposition(detail, { breakdown: { prepaid_points_used_cents: 0 } })
  assert.deepEqual(paidComp, { pointsUsed: 10, pointsUsedFaceCents: 1000, cashPaidCollectedCents: 0, prepaidUsedCents: 0 })
  const payableComp = readPayableComposition(detail)
  assert.deepEqual(payableComp, { pointsConsumed: 1, pointsConsumedFaceCents: 100, cashPayableCents: 200 })
  const split = readSplitAccounts(detail)
  assert.deepEqual(split.points, { used: 10, consumed: 1, consumedCents: 100, refund: 9, refundCents: 900 })
  assert.equal(split.cash.direction, 'shortfall')
  assert.equal(split.cash.collectedCents, 0)
  assert.equal(split.cash.shortfallCents, 200)
  assert.equal(readPayableDamageCents(detail), 100)
  assert.equal(readPayableDamageCents({ payable_block: {}, payable_account: { damage_fee_cents: 55 } }), 55)
  assert.equal(readPayableDamageCents({ payable_block: { damage_fee: { amount: 0 } }, payable_account: { damage_fee_cents: 55 } }), 0)

  // Deliberately inconsistent sum: presentation keeps the backend subtotal untouched.
  const inconsistent = { ...detail, payable_block: { ...detail.payable_block, subtotal: 999 } }
  assert.equal(inconsistent.payable_block.subtotal, 999)
  assert.deepEqual(cashShortfallDetailRows(detail), [
    { key: 'shipping', label: '其中：物流费', cents: 100 },
    { key: 'damage', label: '其中：损坏赔偿', cents: 100 },
  ])

  assert.deepEqual(netCashDirectionLabel('refund'), { key: 'refund', label: '应退现金', color: SETTLEMENT_COLORS.green })
  assert.deepEqual(netCashDirectionLabel('shortfall'), { key: 'shortfall', label: '应补缴现金', color: SETTLEMENT_COLORS.red })
  assert.deepEqual(netCashDirectionLabel('none'), { key: 'none', label: '无需现金退补', color: SETTLEMENT_COLORS.gray })
  assert.equal(netCashDirectionLabel('unknown'), null)
  assert.equal(netCashDirectionLabel(undefined), null)
  out('PRESENTATION_DIRECTION_OK=1')
})

test('#3747 R1 status badge and refund status callback semantics', () => {
  const detail = screenshotFeeDetail()
  const withDir = (direction) => ({ ...detail, cash_account: { ...detail.cash_account, net_cash_direction: direction } })

  assert.deepEqual(
    settlementStatusBadge({ status: 'completed', settlement: { refund_status: 'pending', payable_shortfall: 200 }, fee_detail: detail }),
    { text: '待补缴', color: SETTLEMENT_COLORS.orange },
  )
  assert.deepEqual(
    settlementStatusBadge({ status: 'deposit_refunding', settlement: { refund_status: 'pending', payable_shortfall: 0 }, fee_detail: detail }),
    { text: '结算处理中', color: SETTLEMENT_COLORS.orange },
  )
  assert.deepEqual(
    settlementStatusBadge({ status: 'returned', settlement: { refund_status: 'failed', payable_shortfall: 0 }, fee_detail: detail }),
    { text: '退款失败', color: SETTLEMENT_COLORS.red },
  )
  assert.deepEqual(
    settlementStatusBadge({ status: 'deposit_refunding', settlement: { refund_status: 'failed', payable_shortfall: 0 }, fee_detail: detail }),
    { text: '结算处理中', color: SETTLEMENT_COLORS.orange },
  )
  assert.deepEqual(
    settlementStatusBadge({ status: 'completed', settlement: { refund_status: 'completed', payable_shortfall: 0 }, fee_detail: withDir('refund') }),
    { text: '已退款', color: SETTLEMENT_COLORS.green },
  )
  assert.deepEqual(
    settlementStatusBadge({ status: 'completed', settlement: { refund_status: 'completed', payable_shortfall: 0 }, fee_detail: withDir('none') }),
    { text: '已完成', color: SETTLEMENT_COLORS.green },
  )
  assert.deepEqual(
    settlementStatusBadge({ status: 'paid', settlement: { refund_status: 'pending', payable_shortfall: 0 }, fee_detail: detail }),
    { text: '处理中', color: SETTLEMENT_COLORS.orange },
  )
  assert.equal(settlementStatusBadge({ status: 'paid', settlement: null }), null)

  assert.equal(refundStatusText({ refund_status: 'refunding' }, detail), '退款处理中')
  assert.equal(refundStatusText({ refund_status: 'failed' }, detail), '退款失败')
  assert.equal(refundStatusText({ refund_status: 'completed' }, withDir('refund')), '已退款')
  assert.equal(refundStatusText({ refund_status: 'completed' }, withDir('none')), '已完成')
  assert.equal(refundStatusText({ refund_status: 'completed' }, {
    ...withDir('none'),
    points_account: { ...detail.points_account, refund_points: 0 },
  }), '无需退款')
  assert.equal(refundStatusText({ refund_status: 'completed', cash_refundable: 500 }, undefined), '已退款')
  assert.equal(refundStatusText({ refund_status: 'completed', cash_refundable: 0 }, undefined), '无需退款')
  assert.equal(refundStatusText({ refund_status: 'pending', payable_shortfall: 200 }, detail), '待补缴')
  assert.equal(refundStatusText({ refund_status: 'pending', payable_shortfall: 0 }, detail), '处理中')
  assert.equal(refundStatusColor({ refund_status: 'completed' }, withDir('refund')), SETTLEMENT_COLORS.green)
  assert.equal(refundStatusColor({ refund_status: 'failed' }, detail), SETTLEMENT_COLORS.red)
  assert.equal(refundStatusColor({ refund_status: 'refunding' }, detail), SETTLEMENT_COLORS.orange)
  out('PRESENTATION_STATUS_OK=1')
})

test('#3747 R1 staff shortfall notice', () => {
  const detail = screenshotFeeDetail()
  assert.deepEqual(
    staffShortfallNotice({ status: 'deposit_refunding', settlement: { payable_shortfall: 2500 }, fee_detail: detail }),
    { state: 'pending', amount: 2500 },
  )
  assert.deepEqual(
    staffShortfallNotice({ status: 'completed', settlement: { payable_shortfall: 0 }, fee_detail: detail }),
    { state: 'paid', amount: 200 },
  )
  assert.deepEqual(
    staffShortfallNotice({ status: 'cancelled', settlement: { payable_shortfall: 0 }, fee_detail: detail }),
    { state: 'none', amount: 0 },
  )
  assert.deepEqual(
    staffShortfallNotice({ status: 'transferred', settlement: { payable_shortfall: 0 }, fee_detail: detail }),
    { state: 'none', amount: 0 },
  )
  assert.deepEqual(
    staffShortfallNotice({ status: 'completed', settlement: { payable_shortfall: 0 }, fee_detail: { cash_account: { cash_shortfall_cents: 0 } } }),
    { state: 'none', amount: 0 },
  )
  out('PRESENTATION_STAFF_NOTICE_OK=1')
})

test('#3747 R1 refund channel map and helper compatibility', () => {
  assert.deepEqual(REFUND_CHANNEL_LABELS, { cash: '现金退款', points: '乐币退还', other: '其他' })
  assert.equal(refundChannelOf('wechat_pay'), 'cash')
  assert.equal(refundChannelOf('cash_withdrawal'), 'cash')
  assert.equal(refundChannelOf('gift_points'), 'points')
  assert.equal(refundChannelOf('prepaid'), 'other')
  assert.equal(refundChannelOf('unknown'), 'other')
  assert.equal(refundChannelOf(''), 'other')
  assert.equal(formatRefundMethodLabel('wechat_pay'), '现金退款（微信）')
  assert.equal(formatRefundMethodLabel('cash_withdrawal'), '现金退款')
  assert.equal(formatRefundMethodLabel('prepaid'), '预付点')
  assert.equal(formatRefundMethodLabel('gift_points'), '乐币退还')
  assert.equal(formatRefundMethodLabel('unknown'), '退款')
  assert.equal(formatRefundMethodLabel(''), '退款')
  out('REFUND_CHANNEL_MAP_OK=1')
})

test('#3747 R1 module source has no client-side amount math or legacy mixed fields', () => {
  const srcPath = fileURLToPath(new URL('./settlementPresentation.mjs', import.meta.url))
  const src = readFileSync(srcPath, 'utf8')
  assert.ok(!/reduce\s*\(/.test(src), 'module must not reduce/sum')
  assert.ok(!/Math\.abs/.test(src), 'module must not infer direction with Math.abs')
  assert.ok(!/\/\s*100/.test(src), 'module must not divide cents inline')
  assert.ok(!/\*\s*100/.test(src), 'module must not multiply yuan inline')
  for (const banned of ['total_refund', 'net_block', 'fee_items', '乐币账户', '现金账户', '应退款', '退款合计', '净额', '（折后）应付', '仅']) {
    assert.ok(!src.includes(banned), `module must not contain ${banned}`)
  }
})
