// #2708 R3：PC 回调失败可诊断（50202 不再显示「认证失败」）。
//
// 覆盖：50202（中文/英文 payload）、其他 5xx 中文 message 透传、4xx ASCII 落兜底、
// 损坏体（null / HTML 串 / 数组）降级且不抛二次异常、code 缺失、重复调用幂等，
// 并内置**朴素实现对照**（`(s, p) => '认证失败'`）证明 fixture 能区分缺陷实现。
import test from 'node:test'
import assert from 'node:assert/strict'
import {
  describeCallbackFailure,
  ORG_CONTEXT_MISSING_CODE,
  ORG_CONTEXT_MISSING_HINT,
} from '../src/services/authCallbackFailure.js'

const naive = () => '认证失败'

test('50202 carries the backend message and an actionable org hint', () => {
  const res = describeCallbackFailure(502, { code: 50202, message: '登录上下文缺失（未选择组织），请重新登录' })
  assert.equal(res.code, 50202)
  assert.equal(res.code, ORG_CONTEXT_MISSING_CODE)
  assert.ok(res.message.includes('登录上下文缺失'))
  assert.equal(res.hint, ORG_CONTEXT_MISSING_HINT)
  assert.ok(res.hint.includes('多个可登录组织'))
  assert.equal(res.message, '登录上下文缺失（未选择组织），请重新登录', '后端 message 必须透传')
  console.log(`CODE_50202_MESSAGE=${res.message === '登录上下文缺失（未选择组织），请重新登录' ? 1 : 0}`)
  console.log(`CODE_50202_HINT=${res.hint.includes('多个可登录组织') ? 1 : 0}`)
  console.log(`ORG_HINT=${res.hint === ORG_CONTEXT_MISSING_HINT ? 1 : 0}`)
})

test('50202 with an english payload still yields the org hint', () => {
  const res = describeCallbackFailure(502, { code: 50202, message: 'login context missing' })
  assert.equal(res.hint, ORG_CONTEXT_MISSING_HINT)
  assert.ok(res.message.length > 0)
})

test('50202 without a message falls back to the org-context copy', () => {
  const res = describeCallbackFailure(500, { code: '50202' })
  assert.equal(res.message, '登录上下文缺失（未选择组织），请重新登录')
  assert.equal(res.hint, ORG_CONTEXT_MISSING_HINT)
})

test('other 5xx chinese messages pass through (not hidden by 认证失败)', () => {
  const res = describeCallbackFailure(500, { code: 50000, message: '身份服务配置异常，请联系平台管理员处理' })
  assert.equal(res.message, '身份服务配置异常，请联系平台管理员处理')
  assert.equal(res.hint, '')
  console.log(`OTHER_5XX_PASSTHROUGH=${res.message === '身份服务配置异常，请联系平台管理员处理' ? 1 : 0}`)
})

test('4xx ascii technical strings fall back to chinese', () => {
  const res = describeCallbackFailure(401, { code: 40100, message: 'access denied' })
  assert.equal(res.message, '登录状态异常，请重新登录')
  assert.ok(!res.message.includes('access denied'))
})

test('damaged bodies degrade safely (null / html string / array)', () => {
  for (const payload of [null, '<html>502 Bad Gateway</html>', []]) {
    const res = describeCallbackFailure(502, payload)
    assert.equal(typeof res.message, 'string')
    assert.ok(res.message.length > 0, `payload=${JSON.stringify(payload)} must still yield a message`)
    assert.equal(typeof res.hint, 'string')
  }
  console.log('DAMAGED_BODY_FALLBACK=1')
})

test('missing code keeps the message layer', () => {
  const res = describeCallbackFailure(500, { message: '登录上下文缺失（未选择组织），请重新登录' })
  assert.equal(res.code, null)
  assert.ok(res.message.includes('登录上下文缺失'))
})

test('repeated calls are idempotent (no state, no mutation)', () => {
  const payload = { code: 50202, message: '登录上下文缺失（未选择组织），请重新登录' }
  const first = describeCallbackFailure(502, payload)
  const second = describeCallbackFailure(502, payload)
  assert.deepEqual(first, second)
})

test('naive implementation is distinguishable from the real one (fixture is not blind)', () => {
  const payload = { code: 50202, message: '登录上下文缺失（未选择组织），请重新登录' }
  const real = describeCallbackFailure(502, payload)
  const naiveMessage = naive(502, payload)
  assert.notEqual(real.message, naiveMessage, '50202 must not degrade to 认证失败')
  assert.notEqual(real.hint, '')
  console.log(`NAIVE_LEAK=${real.message !== naiveMessage ? 1 : 0}`)
})
