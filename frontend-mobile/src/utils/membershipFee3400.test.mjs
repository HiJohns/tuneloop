// #3400 R2: 会员费单位换算纯函数（元→分 / URL amount 分解析）。
//
// 断言口径（Accepted Plan #3400 §1.1 + R2 合同行）：
//   * 服务端 `membership_fee` 是元，支付页 `amount` 是分 —— 换算只在本模块发生；
//   * 非法/缺失/非正数一律 0（绝不发明价格，旧实现 `|| 99` 已删除）；
//   * URL `?amount=` 必须是纯整数分，小数/负数/空串一律 0。
//
// 证据 token 由本文件通过 process.stdout 输出（token 唯一源是计划合同，verify-3400.sh r2
// 只做 grep，不重复计算）。token 的取值直接来自函数返回值，因此缺陷版函数会让 token 变红。
import test from 'node:test'
import assert from 'node:assert/strict'
import { membershipFeeCentsFromYuan, membershipAmountCentsFromParam } from './membershipFee.mjs'

const emit = (token, value) => process.stdout.write(`${token}=${value}\n`)

test('元 → 分：99 → 9900', () => {
  const cents = membershipFeeCentsFromYuan(99)
  emit('M3400_FEE_YUAN_99', cents)
  assert.equal(cents, 9900)
})

test("元 → 分：字符串 '199.50' → 19950（服务端可能返回带小数的字符串）", () => {
  const cents = membershipFeeCentsFromYuan('199.50')
  emit('M3400_FEE_YUAN_STRING', cents)
  assert.equal(cents, 19950)
})

test("非法元值（'abc' / '' / null / 0 / -5）一律 0，不发明价格", () => {
  const cents = membershipFeeCentsFromYuan('abc')
  emit('M3400_FEE_INVALID', cents)
  assert.equal(cents, 0)
  assert.equal(membershipFeeCentsFromYuan(''), 0)
  assert.equal(membershipFeeCentsFromYuan(null), 0)
  assert.equal(membershipFeeCentsFromYuan(undefined), 0)
  assert.equal(membershipFeeCentsFromYuan(0), 0)
  assert.equal(membershipFeeCentsFromYuan(-5), 0)
})

test("URL amount（分）：'9900' → 9900", () => {
  const cents = membershipAmountCentsFromParam('9900')
  emit('M3400_PARAM_CENTS_9900', cents)
  assert.equal(cents, 9900)
})

test("URL amount（分）：小数 '99.5' → 0（拒绝非整数分）", () => {
  const cents = membershipAmountCentsFromParam('99.5')
  emit('M3400_PARAM_FRACTION', cents)
  assert.equal(cents, 0)
})

test("URL amount（分）：负数 '-9900' → 0", () => {
  const cents = membershipAmountCentsFromParam('-9900')
  emit('M3400_PARAM_NEGATIVE', cents)
  assert.equal(cents, 0)
  assert.equal(membershipAmountCentsFromParam(''), 0)
  assert.equal(membershipAmountCentsFromParam('0'), 0)
  assert.equal(membershipAmountCentsFromParam(null), 0)
  assert.equal(membershipAmountCentsFromParam('1e3'), 0)
})
