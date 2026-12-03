// #2841 R1：业务成功码判定纯函数用例（node --test）。
//
// 缺陷背景：`POST /api/merchants` 成功返回 `20100`，而 PC 商户创建页用
// `resp.code !== 20000` 判失败 → 成功也弹「操作失败」。本用例钉住 20000/20100
// 双码成功、其余失败、损坏输入不抛错。
//
// 输出 token（供 scripts/verify-2841.sh r1 断言）：
//   UNIT_CASES=6 UNIT_NULL_SAFE=1
import test from 'node:test'
import assert from 'node:assert/strict'

import { SUCCESS_CODES, isBusinessSuccess } from '../src/utils/responseCodes.js'

test('SUCCESS_CODES covers query/update (20000) and create (20100)', () => {
  assert.deepEqual([...SUCCESS_CODES], [20000, 20100])
})

test('{code:20000} is success (query/update)', () => {
  assert.equal(isBusinessSuccess({ code: 20000 }), true)
})

test('{code:20100} is success (create, #2841 root cause)', () => {
  assert.equal(isBusinessSuccess({ code: 20100 }), true)
})

test('business errors are not success', () => {
  assert.equal(isBusinessSuccess({ code: 40900, message: '商户名已存在' }), false)
  assert.equal(isBusinessSuccess({ code: 40002, message: '商户名已存在' }), false)
})

test('response without code is not success (fail-closed)', () => {
  assert.equal(isBusinessSuccess({}), false)
  assert.equal(isBusinessSuccess({ data: {} }), false)
})

test('null/undefined/non-object are not success and never throw', () => {
  assert.equal(isBusinessSuccess(null), false)
  assert.equal(isBusinessSuccess(undefined), false)
  assert.equal(isBusinessSuccess('20100'), false)
  assert.equal(isBusinessSuccess(20100), false)
  console.log('UNIT_NULL_SAFE=1')
})

console.log('UNIT_CASES=6')
