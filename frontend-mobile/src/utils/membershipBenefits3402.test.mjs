// #3402: membershipBenefits 纯函数单测（node --test）。
// 覆盖最小归一化契约：合法值保留、缺字段/非法/越界一律 null（缺值不发明数值）。
import test from 'node:test'
import assert from 'node:assert/strict'

import {
  normalizeMembershipBenefits,
  formatGiftPoints,
  formatPayRatioPercent,
} from './membershipBenefits.mjs'

test('#3402 normalize 合法响应保留服务端数值', () => {
  const out = normalizeMembershipBenefits({
    code: 20000,
    data: { promo_points: 9900, max_pay_ratio: 0.5, membership_gift_points: 150 },
  })
  assert.deepEqual(out, { giftPoints: 150, payRatio: 0.5 })
  console.log(`MB_NORMALIZED_GIFT=${out.giftPoints}`)
  console.log(`MB_NORMALIZED_RATIO=${out.payRatio}`)
})

test('#3402 normalize 失败/缺字段/非法值返回 null（不发明默认值）', () => {
  const cases = [
    null,
    { code: 40000, data: { max_pay_ratio: 0.5, membership_gift_points: 150 } },
    { code: 20000, data: {} },
    { code: 20000, data: { max_pay_ratio: 0, membership_gift_points: 0 } },
    { code: 20000, data: { max_pay_ratio: 1.5, membership_gift_points: -1 } },
    { code: 20000, data: { max_pay_ratio: '0.5', membership_gift_points: '150' } },
  ]
  for (const payload of cases) {
    assert.deepEqual(normalizeMembershipBenefits(payload), { giftPoints: null, payRatio: null })
  }
  console.log('MB_NULL_CASES=6')
})

test('#3402 格式化函数：赠点与百分比', () => {
  assert.equal(formatGiftPoints(150), '150')
  assert.equal(formatGiftPoints(99.5), '99.5')
  assert.equal(formatGiftPoints(null), '')
  assert.equal(formatPayRatioPercent(0.5), 50)
  assert.equal(formatPayRatioPercent(1), 100)
  assert.equal(formatPayRatioPercent(0), '')
  assert.equal(formatPayRatioPercent(2), '')
  console.log('MB_FORMAT_OK=1')
})
