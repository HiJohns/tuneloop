import test from 'node:test'
import assert from 'node:assert/strict'

import { profileBadgeTotal } from './profileBadge.mjs'

// #3087 R4：`profileBadgeTotal` 是「我的」tab 角标的唯一求和实现（Owner D3）。
//
// 公式（Decision Lock D5）：
//   unread + pendingInviteCount
//   + (isStaff && isTech ? pendingQuoteCount : 0)
//   + (!isStaff ? orderCounts.reserved + orderCounts.in_lease : 0)
//
// 每个用例输出 `BADGE_<KEY>=<value>` 机器行，由 scripts/verify-3087.sh r4 解析。

const out = (key, value) => process.stdout.write(`${key}=${value}\n`)

const CASES = [
  {
    key: 'CUSTOMER',
    want: 8,
    why: '顾客：未读 2 + 邀请 1 + 待支付 3 + 服务中 2（待报价 5 / returning 4 / completed 9 不计）',
    input: {
      isStaff: false,
      unreadCount: 2,
      pendingInviteCount: 1,
      pendingQuoteCount: 5,
      orderCounts: { reserved: 3, in_lease: 2, returning: 4, completed: 9 },
    },
  },
  {
    key: 'STAFF',
    want: 5,
    why: '员工兼师傅：未读 2 + 邀请 1 + 待报价 2（订单计数不计）',
    input: {
      isStaff: true,
      isTech: true,
      unreadCount: 2,
      pendingInviteCount: 1,
      pendingQuoteCount: 2,
      orderCounts: { reserved: 3, in_lease: 2 },
    },
  },
  {
    key: 'PURE_TECH',
    want: 3,
    why: '纯师傅（无 orderCounts）：未读 1 + 邀请 0 + 待报价 2',
    input: { isStaff: true, isTech: true, unreadCount: 1, pendingInviteCount: 0, pendingQuoteCount: 2 },
  },
  {
    key: 'ZERO',
    want: 0,
    why: '全零 → 0（不渲染角标）',
    input: {
      isStaff: false,
      unreadCount: 0,
      pendingInviteCount: 0,
      pendingQuoteCount: 0,
      orderCounts: { reserved: 0, in_lease: 0 },
    },
  },
  {
    key: 'INVALID',
    want: 0,
    why: '非法入参（undefined / NaN / 负数 / 字符串）一律归零，不得产出 NaN',
    input: { unreadCount: undefined, pendingInviteCount: NaN, pendingQuoteCount: -3, orderCounts: { reserved: 'x' } },
  },
  {
    key: 'ENTRY_COUNT',
    want: 1,
    why: '合并后 1 个条目（底层 2 行邀请）→ 角标 1，按条目数不按行数',
    input: { isStaff: false, unreadCount: 0, pendingInviteCount: 1, orderCounts: {} },
  },
]

let failed = 0
let invalidSafe = 1

for (const tc of CASES) {
  const got = profileBadgeTotal(tc.input)
  const ok = got === tc.want && Number.isInteger(got) && got >= 0
  if (!ok) failed += 1
  if (tc.key === 'INVALID' && (!Number.isFinite(got) || got < 0)) invalidSafe = 0
  assert.ok(Number.isInteger(got) && got >= 0, `${tc.key}: 返回值必须是非负整数，got=${got}`)
  assert.equal(got, tc.want, `${tc.key}: ${tc.why}`)
  if (tc.key === 'INVALID') {
    // 契约 token 是「非法入参是否安全」（1 = 未产出 NaN / 负数），取值另行输出。
    out('BADGE_INVALID_SAFE', invalidSafe)
    out('BADGE_INVALID_VALUE', got)
  } else {
    out(`BADGE_${tc.key}`, got)
  }
}

// 负例自证：员工分支若也加订单计数 → 组②得 10（必须与期望 5 不同）。
const staffWithOrders = profileBadgeTotal({
  isStaff: true,
  isTech: true,
  unreadCount: 2,
  pendingInviteCount: 1,
  pendingQuoteCount: 2,
  orderCounts: { reserved: 3, in_lease: 2 },
})
const staffExtraOrders = staffWithOrders + 3 + 2
assert.notEqual(staffExtraOrders, 5, '员工分支加订单计数必须与期望值不同（红证）')
out('BADGE_RED_EXTRA_ORDERS', staffExtraOrders)

// 负例自证：漏加未读 → 组①得 6（与期望 8 不同）。
const customerMissingUnread = profileBadgeTotal({
  isStaff: false,
  unreadCount: 0,
  pendingInviteCount: 1,
  pendingQuoteCount: 5,
  orderCounts: { reserved: 3, in_lease: 2, returning: 4, completed: 9 },
})
assert.notEqual(customerMissingUnread, 8, '漏加未读必须与期望值不同（红证）')
out('BADGE_RED_MISSING_UNREAD', customerMissingUnread)

out('BADGE_CASES', CASES.length)
out('BADGE_FAIL', failed)
