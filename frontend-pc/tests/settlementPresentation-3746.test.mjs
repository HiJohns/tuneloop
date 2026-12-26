// #3746 R1: PC settlement presentation contract tests (node --test).
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'

import {
  SETTLEMENT_TEXT,
  SETTLEMENT_COLORS,
  REFUND_CHANNEL_LABELS,
  REFUND_CHANNEL_ORDER,
  PAY_METHOD_TEXT,
  formatMoney,
  formatPoints,
  formatPointFace,
  formatPayMethod,
  hasSettlementAccounts,
  readPaidComposition,
  readPayableComposition,
  readSplitAccounts,
  readPayableDamageCents,
  readPayableTotalCents,
  cashShortfallDetailRows,
  netCashDirectionLabel,
  settlementStatusBadge,
  refundStatusText,
  refundStatusColor,
  staffShortfallNotice,
  refundChannelOf,
  formatRefundMethodLabel,
  groupRefundRecords,
} from '../src/utils/settlementPresentation.js'

const here = dirname(fileURLToPath(import.meta.url))
const src = (rel) => readFileSync(join(here, '..', rel), 'utf8')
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

test('#3746 R1 labels/colors/format', () => {
  assert.deepEqual(SETTLEMENT_TEXT.sections, {
    paid: '实付部分', payable: '实际应付部分', split: '分账结算', status: '结算状态与操作',
  })
  assert.deepEqual(SETTLEMENT_TEXT.split, { points: '乐币明细', cash: '现金明细' })
  const requiredLabels = [
    '合同租金', '押金', '押金：免押金', '续费', '优惠券抵扣', '合计实付',
    '实际租金', '逾期费', '物流费', '物流费（含各段）', '损坏赔偿', '实际应付合计', '支付构成',
    '乐币消耗', '现金实付', '现金应付', '预付点', '使用乐币', '本单消耗', '退还乐币',
    '已收现金', '应退现金', '应补缴现金', '无需现金退补', '其中：逾期费', '其中：物流费', '其中：损坏赔偿',
    '需补缴', '待顾客补缴', '顾客已补缴', '退款处理中', '退款失败', '已退款', '已完成',
    '无需退款', '待补缴', '结算处理中', '处理中', '退款状态', '退款方式',
    '支付记录', '退款记录', '收支明细',
  ]
  const allText = JSON.stringify(SETTLEMENT_TEXT)
  for (const label of requiredLabels) assert.ok(allText.includes(label), `missing label ${label}`)
  const forbidden = [
    '乐币账户', '现金账户', '应退款', '退款合计', '净支出', '净额',
    '（折后）应付', '仅', '押金退款中', '退款 · 微信', '退款（wechat_pay）',
  ]
  for (const word of forbidden) assert.ok(!allText.includes(word), `forbidden wording ${word}`)
  out('R1_LABELS_OK=1')

  assert.deepEqual(SETTLEMENT_COLORS, {
    black: '#000000', gray: '#71717a', green: '#16a34a', red: '#ef4444', blue: '#2563eb', orange: '#f59e0b',
  })
  out('R1_COLORS_OK=1')

  assert.equal(formatMoney(1000), '¥10.00')
  assert.equal(formatMoney(0), '¥0.00')
  assert.equal(formatPoints(10), '10 点')
  assert.equal(formatPointFace(1, 100), '1 点（面值 ¥1.00）')
  assert.equal(formatPointFace(9, 900), '9 点（面值 ¥9.00）')
  assert.equal(formatPoints(-1), '1 点')
  assert.ok(!formatPoints(-1).includes('-'))
  assert.equal(formatPayMethod('jsapi'), '微信支付')
  assert.equal(formatPayMethod('unknown_method'), 'unknown_method')
  out('R1_FORMAT_OK=1')
})

test('#3746 R1 direct backend reads and direction labels', () => {
  const detail = screenshotFeeDetail()
  assert.equal(hasSettlementAccounts(detail), true)
  assert.equal(hasSettlementAccounts({ paid_block: {}, payable_block: {} }), false)
  assert.equal(hasSettlementAccounts({ points_account: {}, cash_account: {} }), false)

  const paidComp = readPaidComposition(detail, { breakdown: { prepaid_points_used_cents: 0 } })
  assert.deepEqual(paidComp, {
    pointsUsed: 10, pointsUsedFaceCents: 1000, cashPaidCollectedCents: 0, prepaidUsedCents: 0,
  })
  const paidPrepaid = readPaidComposition(detail, { breakdown: { prepaid_points_used_cents: 150 } })
  assert.equal(paidPrepaid.prepaidUsedCents, 150)
  const payableComp = readPayableComposition(detail)
  assert.deepEqual(payableComp, {
    pointsConsumed: 1, pointsConsumedFaceCents: 100, cashPayableCents: 200,
  })
  const split = readSplitAccounts(detail)
  assert.deepEqual(split.points, {
    used: 10, consumed: 1, consumedCents: 100, refund: 9, refundCents: 900,
  })
  assert.deepEqual(split.cash, {
    collectedCents: 0, direction: 'shortfall', refundableCents: 0, shortfallCents: 200,
  })
  // Direction comes from the explicit field only, never from the sign.
  const signFlipped = {
    ...detail,
    cash_account: { ...detail.cash_account, net_cash_cents: 99999, net_cash_direction: 'none' },
  }
  assert.equal(readSplitAccounts(signFlipped).cash.direction, 'none')

  assert.equal(readPayableDamageCents(detail), 100)
  assert.equal(readPayableDamageCents({ payable_block: {}, payable_account: { damage_fee_cents: 55 } }), 55)
  assert.equal(readPayableDamageCents({ payable_block: { damage_fee: { amount: 0 } }, payable_account: { damage_fee_cents: 55 } }), 0)

  // Deliberately inconsistent sum: presentation keeps the backend subtotal untouched.
  const inconsistent = { ...detail, payable_block: { ...detail.payable_block, subtotal: 999 } }
  assert.equal(readPayableTotalCents(inconsistent), 999)
  assert.equal(readPayableTotalCents({ payable_block: {}, payable_account: { payable_total_cents: 555 } }), 555)
  assert.equal(readPayableTotalCents({ payable_block: { subtotal: 0 }, payable_account: { payable_total_cents: 555 } }), 0)

  const rows = cashShortfallDetailRows(detail)
  assert.deepEqual(rows, [
    { key: 'shipping', label: '其中：物流费', cents: 100, color: SETTLEMENT_COLORS.red },
    { key: 'damage', label: '其中：损坏赔偿', cents: 100, color: SETTLEMENT_COLORS.red },
  ])
  const rowsAll = cashShortfallDetailRows({
    payable_account: { overdue_fee_cents: 30, shipping_fee_cents: 100, damage_fee_cents: 100 },
  })
  assert.deepEqual(rowsAll.map((r) => r.key), ['overdue', 'shipping', 'damage'])
  out('R1_READERS_RAW=1')

  assert.deepEqual(netCashDirectionLabel('refund'), {
    key: 'refund', label: '应退现金', color: SETTLEMENT_COLORS.green,
  })
  assert.deepEqual(netCashDirectionLabel('shortfall'), {
    key: 'shortfall', label: '应补缴现金', color: SETTLEMENT_COLORS.red,
  })
  assert.deepEqual(netCashDirectionLabel('none'), {
    key: 'none', label: '无需现金退补', color: SETTLEMENT_COLORS.gray,
  })
  assert.equal(netCashDirectionLabel('unknown'), null)
  assert.equal(netCashDirectionLabel(undefined), null)
  out('R1_DIRECTION_OK=1')
})

test('#3746 R1 status badge, refund status and staff notice', () => {
  const detail = screenshotFeeDetail()
  const withDir = (direction) => ({
    ...detail,
    cash_account: { ...detail.cash_account, net_cash_direction: direction },
  })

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
  const legacyRefund = { paid_block: {}, payable_block: {} }
  assert.deepEqual(
    settlementStatusBadge({ status: 'completed', settlement: { refund_status: 'completed', cash_refundable: 500 }, fee_detail: legacyRefund }),
    { text: '已退款', color: SETTLEMENT_COLORS.green },
  )
  assert.deepEqual(
    settlementStatusBadge({ status: 'completed', settlement: { refund_status: 'completed' }, fee_detail: legacyRefund }),
    { text: '已完成', color: SETTLEMENT_COLORS.green },
  )
  assert.deepEqual(
    settlementStatusBadge({ status: 'completed', settlement: { refund_status: 'pending', payable_shortfall: 0 }, fee_detail: detail }),
    { text: '处理中', color: SETTLEMENT_COLORS.orange },
  )
  assert.equal(settlementStatusBadge({ status: 'completed' }), null)

  assert.equal(refundStatusText({ refund_status: 'refunding' }, detail), '退款处理中')
  assert.equal(refundStatusColor({ refund_status: 'refunding' }, detail), SETTLEMENT_COLORS.orange)
  assert.equal(refundStatusText({ refund_status: 'failed' }, detail), '退款失败')
  assert.equal(refundStatusColor({ refund_status: 'failed' }, detail), SETTLEMENT_COLORS.red)
  assert.equal(refundStatusText({ refund_status: 'completed' }, withDir('refund')), '已退款')
  assert.equal(refundStatusColor({ refund_status: 'completed' }, withDir('refund')), SETTLEMENT_COLORS.green)
  const cashRefundableOnly = {
    ...detail,
    cash_account: { ...detail.cash_account, net_cash_direction: 'none', cash_refundable_cents: 500 },
  }
  assert.equal(refundStatusText({ refund_status: 'completed' }, cashRefundableOnly), '已退款')
  assert.equal(refundStatusText({ refund_status: 'completed' }, withDir('none')), '已完成')
  assert.equal(refundStatusColor({ refund_status: 'completed' }, withDir('none')), SETTLEMENT_COLORS.green)
  const noRefund = {
    ...detail,
    points_account: { ...detail.points_account, refund_points: 0, refund_cents: 0 },
  }
  assert.equal(refundStatusText({ refund_status: 'completed' }, noRefund), '无需退款')
  assert.equal(refundStatusColor({ refund_status: 'completed' }, noRefund), SETTLEMENT_COLORS.gray)
  assert.equal(refundStatusText({ refund_status: 'completed', cash_refundable: 500 }, legacyRefund), '已退款')
  assert.equal(refundStatusText({ refund_status: 'completed' }, legacyRefund), '无需退款')
  assert.equal(refundStatusText({ refund_status: 'pending', payable_shortfall: 200 }, detail), '待补缴')
  assert.equal(refundStatusText({ refund_status: 'pending', payable_shortfall: 0 }, detail), '处理中')
  assert.equal(refundStatusColor({ refund_status: 'pending' }, detail), SETTLEMENT_COLORS.orange)
  out('R1_STATUS_MAP_OK=1')

  assert.deepEqual(
    staffShortfallNotice({ status: 'deposit_refunding', settlement: { payable_shortfall: 2500 }, fee_detail: detail }),
    { state: 'pending', amountCents: 2500 },
  )
  assert.deepEqual(
    staffShortfallNotice({ status: 'completed', settlement: { payable_shortfall: 0 }, fee_detail: detail }),
    { state: 'paid', amountCents: 200 },
  )
  assert.deepEqual(
    staffShortfallNotice({ status: 'cancelled', settlement: { payable_shortfall: 2500 }, fee_detail: detail }),
    { state: 'none', amountCents: 0 },
  )
  assert.deepEqual(
    staffShortfallNotice({ status: 'transferred', settlement: { payable_shortfall: 0 }, fee_detail: detail }),
    { state: 'none', amountCents: 0 },
  )
  assert.deepEqual(
    staffShortfallNotice({ status: 'completed', settlement: { payable_shortfall: 0 }, fee_detail: { cash_account: { cash_shortfall_cents: 0 } } }),
    { state: 'none', amountCents: 0 },
  )
  assert.deepEqual(staffShortfallNotice({ status: 'completed' }), { state: 'none', amountCents: 0 })
  out('R1_STAFF_NOTICE_OK=1')
})

test('#3746 R1 refund channel map and grouping', () => {
  assert.deepEqual(REFUND_CHANNEL_LABELS, { cash: '现金退款', points: '乐币退还', other: '其他' })
  assert.deepEqual(REFUND_CHANNEL_ORDER, ['cash', 'points', 'other'])
  assert.equal(refundChannelOf('wechat_pay'), 'cash')
  assert.equal(refundChannelOf('cash_withdrawal'), 'cash')
  assert.equal(refundChannelOf('gift_points'), 'points')
  assert.equal(refundChannelOf('prepaid'), 'other')
  assert.equal(refundChannelOf('unknown'), 'other')
  assert.equal(refundChannelOf(''), 'other')
  assert.equal(formatRefundMethodLabel('wechat_pay'), '现金退款（微信）')
  assert.equal(formatRefundMethodLabel('cash_withdrawal'), '现金退款')
  assert.equal(formatRefundMethodLabel('gift_points'), '乐币退还')
  assert.equal(formatRefundMethodLabel('prepaid'), '预付点')
  assert.equal(formatRefundMethodLabel('unknown'), '退款')
  assert.equal(formatRefundMethodLabel(''), '退款')

  const records = [
    { id: 'r1', method: 'wechat_pay', amount: 500 },
    { id: 'r2', method: 'cash_withdrawal', amount: 100 },
    { id: 'r3', method: 'gift_points', amount: 200 },
    { id: 'r4', method: 'prepaid', amount: 100 },
    { id: 'r5', method: 'unknown', amount: 10 },
  ]
  const groups = groupRefundRecords(records)
  assert.deepEqual(groups.map((g) => g.channel), ['cash', 'points', 'other'])
  assert.deepEqual(groups.map((g) => g.label), ['现金退款', '乐币退还', '其他'])
  assert.deepEqual(groups[0].records.map((r) => r.id), ['r1', 'r2'])
  assert.deepEqual(groups[1].records.map((r) => r.id), ['r3'])
  assert.deepEqual(groups[2].records.map((r) => r.id), ['r4', 'r5'])
  assert.equal(records.length, 5)
  assert.deepEqual(groupRefundRecords([{ id: 'x', method: 'gift_points', amount: 1 }]).map((g) => g.channel), ['points'])
  assert.deepEqual(groupRefundRecords([]), [])
  assert.equal(PAY_METHOD_TEXT.jsapi, '微信支付')
  out('R1_REFUND_CHANNEL_MAP_OK=1')
})

test('#3746 R1 module source guard', () => {
  const code = src('src/utils/settlementPresentation.js')
  const stripped = code
    .replace(/\/\*[\s\S]*?\*\//g, '')
    .replace(/\/\/.*$/gm, '')
    .replace(/'(?:[^'\\]|\\.)*'/g, "''")
    .replace(/"(?:[^"\\]|\\.)*"/g, '""')
  const rawForbidden = [
    'reduce(', 'Math.abs', '/ 100', '* 100', 'total_refund',
    'net_block', 'fee_items', 'discounted_due',
    '乐币账户', '现金账户', '应退款', '退款合计', '净支出', '净额',
    '（折后）应付', '仅', '押金退款中', '退款 · 微信', '退款（wechat_pay）',
  ]
  for (const token of rawForbidden) {
    assert.ok(!code.includes(token), `module must not contain ${token}`)
  }
  const arith = /[A-Za-z0-9_)\]]\s*[+*/-]\s*[A-Za-z0-9_(]/
  assert.ok(!arith.test(stripped), 'module must not perform amount arithmetic')
  assert.ok(/export function readPayableTotalCents/.test(code))
  assert.ok(/export function groupRefundRecords/.test(code))
  out('R1_SOURCE_GUARD_OK=1')
})

test('#3746 R4 legacy orderDetail-3515 flip marker', () => {
  const t = src('tests/orderDetail-3515.test.mjs')
  const marker = /readPaidComposition/.test(t) &&
    /readSplitAccounts/.test(t) &&
    /readPayableComposition/.test(src('src/utils/settlementPresentation.js')) &&
    /api\.put\('\/orders\/' \+ order\.id \+ '\/amounts', body\)/.test(t) &&
    !/\['paid_block', 'payable_block', 'net_block'\]/.test(t) &&
    /points_account\|cash_account\|payable_account/.test(t) &&
    /\\breduce\\s\*\\\(/.test(t)
  out(`R4_LEGACY_3515_FLIPPED=${marker ? 1 : 0}`)
  assert.equal(marker, true, 'orderDetail-3515 must carry the #3746 flip markers')
  out('R1_FLIP_MARKER_OK=1')
})
