// #3276 R1：邀请身份白名单 / 载荷组装纯函数（14 例）。
//
// 语义来源：Owner 裁定 comment #4（2026-12-10）——PC 邀请必须显式选择
// 「邀请后担任什么角色」，kind 与所选一致；后端只认 merchant_staff /
// repair_technician，未知 kind 会被 `default` 分支静默降级为 merchant_member。
//
// 输出 token（供 scripts/verify-3276.sh r1 断言）：
//   KIND_DEFAULT_STAFF=1 KIND_UNKNOWN_FALLBACK=1 KIND_TECH_KEPT=1
//   KIND_OPTIONS_COUNT=2 IDENTIFIER_TRIMMED=1 HINT_ANCHORS=2
import test from 'node:test'
import assert from 'node:assert/strict'
import {
  MERCHANT_INVITE_KINDS,
  DEFAULT_INVITE_KIND,
  INVITE_KIND_OPTIONS,
  TECH_INVITE_HINT,
  normalizeInviteKind,
  buildMerchantInvitePayload,
} from '../src/utils/inviteKind.js'

test('R1-01 白名单恰两个 kind，且顺序与后端 switch 一致', () => {
  assert.deepEqual(MERCHANT_INVITE_KINDS, ['merchant_staff', 'repair_technician'])
})

test('R1-02 缺省邀请身份为直属员工', () => {
  assert.equal(DEFAULT_INVITE_KIND, 'merchant_staff')
  console.log('KIND_DEFAULT_STAFF=1')
})

test('R1-03 合法 kind 原样保留（merchant_staff）', () => {
  assert.equal(normalizeInviteKind('merchant_staff'), 'merchant_staff')
})

test('R1-04 合法 kind 原样保留（repair_technician）', () => {
  assert.equal(normalizeInviteKind('repair_technician'), 'repair_technician')
  console.log('KIND_TECH_KEPT=1')
})

test('R1-05 未知 kind（merchant_member）回落缺省，禁止透传', () => {
  assert.equal(normalizeInviteKind('merchant_member'), DEFAULT_INVITE_KIND)
  console.log('KIND_UNKNOWN_FALLBACK=1')
})

test('R1-06 非商户级 kind（platform_staff）回落缺省', () => {
  assert.equal(normalizeInviteKind('platform_staff'), DEFAULT_INVITE_KIND)
})

test('R1-07 空输入（空串/null/undefined）回落缺省', () => {
  assert.equal(normalizeInviteKind(''), DEFAULT_INVITE_KIND)
  assert.equal(normalizeInviteKind(null), DEFAULT_INVITE_KIND)
  assert.equal(normalizeInviteKind(undefined), DEFAULT_INVITE_KIND)
})

test('R1-08 非字符串输入（数字/对象/数组）回落缺省且不抛错', () => {
  assert.equal(normalizeInviteKind(123), DEFAULT_INVITE_KIND)
  assert.equal(normalizeInviteKind({}), DEFAULT_INVITE_KIND)
  assert.equal(normalizeInviteKind(['repair_technician']), DEFAULT_INVITE_KIND)
})

test('R1-09 下拉选项恰 2 项', () => {
  assert.equal(INVITE_KIND_OPTIONS.length, 2)
  console.log('KIND_OPTIONS_COUNT=2')
})

test('R1-10 下拉选项的 value 集合与白名单逐字一致，label 非空且唯一', () => {
  assert.deepEqual(INVITE_KIND_OPTIONS.map((o) => o.value), MERCHANT_INVITE_KINDS)
  const labels = INVITE_KIND_OPTIONS.map((o) => o.label)
  assert.ok(labels.every((l) => typeof l === 'string' && l.length > 0))
  assert.equal(new Set(labels).size, labels.length)
})

test('R1-11 载荷组装 trim 标识并保留所选 kind', () => {
  const payload = buildMerchantInvitePayload({ identifier: '  13800000000  ', kind: 'repair_technician' })
  assert.deepEqual(payload, { identifier: '13800000000', kind: 'repair_technician' })
  console.log('IDENTIFIER_TRIMMED=1')
})

test('R1-12 载荷组装缺省 kind 回落直属员工', () => {
  assert.deepEqual(buildMerchantInvitePayload({ identifier: 'a@b.cc' }), {
    identifier: 'a@b.cc',
    kind: DEFAULT_INVITE_KIND,
  })
})

test('R1-13 载荷组装损坏输入不抛错（null/数字标识、未知 kind）', () => {
  assert.deepEqual(buildMerchantInvitePayload(), { identifier: '', kind: DEFAULT_INVITE_KIND })
  assert.deepEqual(buildMerchantInvitePayload({ identifier: 123, kind: 'merchant_member' }), {
    identifier: '123',
    kind: DEFAULT_INVITE_KIND,
  })
  assert.deepEqual(buildMerchantInvitePayload({ identifier: null }), {
    identifier: '',
    kind: DEFAULT_INVITE_KIND,
  })
})

test('R1-14 撞库指引含两个锚点（直属成员管理 + 维修师傅）', () => {
  assert.equal(typeof TECH_INVITE_HINT, 'string')
  const anchors = ['直属成员管理', '维修师傅'].filter((a) => TECH_INVITE_HINT.includes(a))
  assert.equal(anchors.length, 2)
  console.log('HINT_ANCHORS=2')
})
