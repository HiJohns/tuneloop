// #2711 R2：批量设价「差额押金」的依赖态 / 缩进规格 / 提交体语义（node --test）。
//
// PC 无组件测试运行器（`frontend-pc/package.json` 只有 dev/build/lint/preview），
// 因此交互语义收敛到 `utils/batchPricing.js` 用纯函数覆盖（D6：evidence_type=static）。
// 渲染接线（两页共用 `BatchPricingFields`）由 `scripts/verify-2711.sh r3` 的静态断言承担。
//
// 覆盖点（与 Accepted Plan R2 行一一对应）：
//   1. 依赖态：父项（押金(全额)）未开 → 子项不可编辑；开启后可编辑；无依赖项恒可编辑；
//   2. 缩进规格：`deposit_reduced` 的 `indent === 24`、`dependsOn === 'deposit'`，其余项无缩进；
//   3. 父关闭复位：`dependentFieldKeys('deposit')` 必须覆盖子项；
//   4. 提交体：越界 / 负值 / 依赖未开 / 空金额 → 中文错误（与后端前缀逐字一致）；
//      零值可提交并带 `deposit_reduced_enabled=true`；未启用不带这两个键；
//   5. 朴素实现对照：忽略依赖与上界的实现必须与真实实现可区分（证明 fixture 有效）。

import test from 'node:test'
import assert from 'node:assert/strict'

import {
  BATCH_PRICE_FIELDS,
  buildBatchPricingPayload,
  dependentFieldKeys,
  emptyBatchPricingValues,
  isBatchPricingFieldEditable,
} from '../src/utils/batchPricing.js'

const REDUCED = BATCH_PRICE_FIELDS.find((field) => field.key === 'deposit_reduced')
const DEPOSIT = BATCH_PRICE_FIELDS.find((field) => field.key === 'deposit')
const RENT = BATCH_PRICE_FIELDS.find((field) => field.key === 'base_daily_rate')

test('字段规格：差额押金从属于全额押金且缩进 24', () => {
  assert.ok(REDUCED, 'deposit_reduced 必须存在于字段规格中')
  assert.equal(REDUCED.dependsOn, 'deposit')
  assert.equal(REDUCED.indent, 24)
  assert.equal(DEPOSIT.indent, undefined, '既定三行不得出现缩进')
  assert.equal(RENT.dependsOn, undefined, '日租金不得被声明为依赖项')
})

test('字段清单恰为四项，且押金措辞为「押金（全额）」', () => {
  assert.deepEqual(
    BATCH_PRICE_FIELDS.map((field) => field.key),
    ['base_daily_rate', 'overdue_daily_fee', 'deposit', 'deposit_reduced'],
  )
  assert.equal(DEPOSIT.label, '押金（全额）')
  assert.equal(REDUCED.label, '差额押金')
})

test('依赖态：父项未开时子项不可编辑', () => {
  const values = emptyBatchPricingValues()
  assert.equal(isBatchPricingFieldEditable(values, REDUCED), false)
  values.deposit = { enabled: true, value: 2000 }
  assert.equal(isBatchPricingFieldEditable(values, REDUCED), true)
})

test('依赖态：无依赖的字段恒可编辑（不被父项状态牵连）', () => {
  const values = emptyBatchPricingValues()
  assert.equal(isBatchPricingFieldEditable(values, RENT), true)
  assert.equal(isBatchPricingFieldEditable(values, DEPOSIT), true)
})

test('父开关关闭时子项可被复位（dependentFieldKeys 覆盖子项）', () => {
  assert.deepEqual(dependentFieldKeys('deposit'), ['deposit_reduced'])
  assert.deepEqual(dependentFieldKeys('base_daily_rate'), [])
  assert.deepEqual(dependentFieldKeys('deposit_reduced'), [])
})

test('依赖未开却启用差额押金 → 明确提示先开启全额押金', () => {
  const values = emptyBatchPricingValues()
  values.deposit_reduced = { enabled: true, value: 100 }
  const built = buildBatchPricingPayload(['i1'], values)
  assert.equal(built.payload, undefined)
  assert.equal(built.error, '差额押金需先开启押金（全额）')
})

test('差额押金超过全额押金 → 拒绝', () => {
  const values = emptyBatchPricingValues()
  values.deposit = { enabled: true, value: 1000 }
  values.deposit_reduced = { enabled: true, value: 2000 }
  const built = buildBatchPricingPayload(['i1'], values)
  assert.equal(built.payload, undefined)
  assert.equal(built.error, '差额押金不能大于全额押金')
})

test('差额押金为负数 → 拒绝（文案含字段名）', () => {
  const values = emptyBatchPricingValues()
  values.deposit = { enabled: true, value: 1000 }
  values.deposit_reduced = { enabled: true, value: -1 }
  const built = buildBatchPricingPayload(['i1'], values)
  assert.equal(built.payload, undefined)
  assert.equal(built.error, '差额押金不能为负数')
})

test('差额押金启用但金额为空 → 与后端一致提示必须填写金额', () => {
  const values = emptyBatchPricingValues()
  values.deposit = { enabled: true, value: 1000 }
  values.deposit_reduced = { enabled: true, value: undefined }
  const built = buildBatchPricingPayload(['i1'], values)
  assert.equal(built.payload, undefined)
  assert.equal(built.error, '差额押金必须填写金额')
})

test('差额押金 0 是显式零差额：可提交且带 enabled 标记', () => {
  const values = emptyBatchPricingValues()
  values.deposit = { enabled: true, value: 0 }
  values.deposit_reduced = { enabled: true, value: 0 }
  const built = buildBatchPricingPayload(['i1'], values)
  assert.equal(built.error, undefined)
  assert.deepEqual(built.payload.items, [
    { id: 'i1', deposit: 0, deposit_reduced: 0, deposit_reduced_enabled: true },
  ])
})

test('差额押金未启用时请求体不含 deposit_reduced*（= 不改）', () => {
  const values = emptyBatchPricingValues()
  values.deposit = { enabled: true, value: 2000 }
  const built = buildBatchPricingPayload(['i1'], values)
  assert.equal(built.error, undefined)
  const item = built.payload.items[0]
  assert.equal('deposit_reduced' in item, false)
  assert.equal('deposit_reduced_enabled' in item, false)
})

test('开启差额押金但保持全额押金不改时仍可提交（依赖仅要求父项 enabled）', () => {
  // 弹窗语义：父项开关决定子项可编辑/可提交；父项金额与子项金额同时提交时才比较上界。
  const values = emptyBatchPricingValues()
  values.deposit = { enabled: true, value: 3000 }
  values.base_daily_rate = { enabled: true, value: 80 }
  values.deposit_reduced = { enabled: true, value: 3000 }
  const built = buildBatchPricingPayload(['i1'], values)
  assert.equal(built.error, undefined)
  assert.deepEqual(built.payload.items, [
    { id: 'i1', base_daily_rate: 80, deposit: 3000, deposit_reduced: 3000, deposit_reduced_enabled: true },
  ])
})

test('朴素实现（无依赖态、无上界校验）可与真实实现区分', () => {
  // 「修复前」的朴素实现：只看 enabled，不判依赖、不判上界。
  const naivePayload = (ids, values) => {
    const fields = {}
    for (const field of BATCH_PRICE_FIELDS) {
      const entry = values?.[field.key]
      if (!entry || !entry.enabled) continue
      fields[field.key] = Number(entry.value)
    }
    return { items: ids.map((id) => ({ id, ...fields })) }
  }

  const orphan = emptyBatchPricingValues()
  orphan.deposit_reduced = { enabled: true, value: 100 }
  assert.ok(naivePayload(['i1'], orphan).items.length === 1, '朴素实现对孤儿差额押金放行')
  assert.ok(buildBatchPricingPayload(['i1'], orphan).error, '真实实现必须拒绝')

  const overBound = emptyBatchPricingValues()
  overBound.deposit = { enabled: true, value: 1000 }
  overBound.deposit_reduced = { enabled: true, value: 5000 }
  assert.equal(naivePayload(['i1'], overBound).items[0].deposit_reduced, 5000, '朴素实现放行越界')
  assert.equal(buildBatchPricingPayload(['i1'], overBound).error, '差额押金不能大于全额押金')
})
