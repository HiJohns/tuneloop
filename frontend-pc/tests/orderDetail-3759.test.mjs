// #3759: PC order detail refund method display mapping + source guard.
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'

import { formatRefundMethodLabel } from '../src/utils/settlementPresentation.js'

const here = dirname(fileURLToPath(import.meta.url))
const orderDetailSource = readFileSync(join(here, '../src/pages/OrderDetail.jsx'), 'utf8')

test('#3759 refund method labels', () => {
  assert.equal(formatRefundMethodLabel('wechat_pay'), '现金退款（微信）')
  assert.equal(formatRefundMethodLabel('cash_withdrawal'), '现金退款')
  assert.equal(formatRefundMethodLabel('gift_points'), '乐币退还')
  assert.equal(formatRefundMethodLabel('prepaid'), '预付点')
  assert.equal(formatRefundMethodLabel(''), '退款')
  assert.equal(formatRefundMethodLabel('unknown_channel'), '退款')
})

test('#3759 PC order detail renders mapped refund method label', () => {
  assert.match(orderDetailSource, /formatRefundMethodLabel\(settlement\.refund_method\)/)
  assert.doesNotMatch(orderDetailSource, />\{settlement\.refund_method\}</)
})
