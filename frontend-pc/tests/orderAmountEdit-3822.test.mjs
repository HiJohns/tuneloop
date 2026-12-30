// #3822 R2: PC 订单详情「修改金额」金额输入纯函数、页面接线守卫与变异负例（node --test）。
// frontend-pc 无 jsdom/vitest（#3822 Decision Lock D5 static exemption）；UI 行为由 R1
// headless Chromium 真实 DOM 承担，本文件覆盖纯函数边界与源码接线/变异负例。
import test from 'node:test'
import assert from 'node:assert/strict'
import { appendFileSync, readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'

import {
  AMOUNT_INPUT_INVALID_MESSAGE,
  AMOUNT_INPUT_MAX_YUAN,
  EMPTY_AMOUNT_FIELD_ERRORS,
  amountInputTextError,
  buildAmountEditForm,
  prefillAmountEditValues,
  validateAmountInput,
} from '../src/utils/orderAmountEdit.js'

const here = dirname(fileURLToPath(import.meta.url))
const src = (rel) => readFileSync(join(here, '..', rel), 'utf8')
const PAGE = 'src/pages/OrderDetail.jsx'
const TOKEN_FILE = process.env.VERIFY_TOKEN_FILE || ''

function emit(name, value) {
  const line = `${name}=${value}`
  console.log(line)
  if (TOKEN_FILE) appendFileSync(TOKEN_FILE, `${line}\n`)
}

const bit = (v) => (v ? '1' : '0')

test('prefillAmountEditValues converts cents to two-decimal yuan values', () => {
  assert.deepEqual(
    prefillAmountEditValues({ rent: 10000, deposit: 2000, shipping: 500 }),
    { rent: 100, deposit: 20, shipping: 5 },
  )
  assert.equal(AMOUNT_INPUT_MAX_YUAN, 1000000000)
  emit('PC_UNIT_PREFILL', 1)
})

test('amountInputTextError / validateAmountInput enforce numeric, non-negative, two decimals and max', () => {
  assert.equal(AMOUNT_INPUT_INVALID_MESSAGE, '请输入不小于 0 的金额（最多两位小数）')
  for (const ok of ['', '   ', '12', '12.3', '12.34', '12.']) {
    assert.equal(amountInputTextError(ok), '', `raw text should pass: ${JSON.stringify(ok)}`)
  }
  for (const bad of ['abc', '12元', '-5', '+5', '1e3', '1.2.3']) {
    assert.equal(amountInputTextError(bad), AMOUNT_INPUT_INVALID_MESSAGE, `raw text should fail: ${bad}`)
  }

  for (const empty of [null, undefined, '']) {
    assert.deepEqual(validateAmountInput(empty), { cents: null, error: '' })
  }
  assert.deepEqual(validateAmountInput('  '), { cents: null, error: '' })
  assert.deepEqual(validateAmountInput(0), { cents: 0, error: '' })
  assert.deepEqual(validateAmountInput('0.01'), { cents: 1, error: '' })
  assert.deepEqual(validateAmountInput(80), { cents: 8000, error: '' })
  assert.deepEqual(validateAmountInput('999.99'), { cents: 99999, error: '' })
  for (const badValue of [-1, 'abc', '1.234', 1000000001]) {
    const result = validateAmountInput(badValue)
    assert.equal(result.error, AMOUNT_INPUT_INVALID_MESSAGE, `value should fail: ${badValue}`)
    assert.equal(Number.isNaN(result.cents), true)
  }
  emit('PC_UNIT_VALIDATE', 1)
})

test('buildAmountEditForm only sends changed non-empty fields and reports invalid input', () => {
  const before = { rent: 10000, deposit: 2000, shipping: 500 }
  const unchanged = buildAmountEditForm({ rent: 100, deposit: 20, shipping: 5 }, before)
  assert.equal(unchanged.changedCount, 0)
  assert.deepEqual(unchanged.fields, {})
  assert.equal(unchanged.hasInvalid, false)
  assert.deepEqual(unchanged.fieldErrors, EMPTY_AMOUNT_FIELD_ERRORS)

  const rentChanged = buildAmountEditForm({ rent: 80, deposit: 20, shipping: 5 }, before)
  assert.deepEqual(rentChanged.fields, { monthly_rent_cents: 8000 })
  assert.equal(rentChanged.changedCount, 1)
  assert.equal(rentChanged.hasInvalid, false)

  const clearedRent = buildAmountEditForm({ rent: null, deposit: 30, shipping: 5 }, before)
  assert.deepEqual(clearedRent.fields, { deposit_cents: 3000 })
  assert.equal(clearedRent.changedCount, 1)

  const invalid = buildAmountEditForm({ rent: -1, deposit: 20, shipping: 5 }, before)
  assert.equal(invalid.hasInvalid, true)
  assert.equal(invalid.fieldErrors.rent, AMOUNT_INPUT_INVALID_MESSAGE)
  assert.deepEqual(invalid.fields, {})
  emit('PC_UNIT_BODY', 1)
})

const evaluate = (page) => {
  const count = (re) => (page.match(re) || []).length
  const values = new Set([...page.matchAll(/value=\{editForm\.(rent|deposit|shipping)\}/g)].map((m) => m[1])).size
  return {
    inputNumberImport: /import \{[^}]*InputNumber[^}]*\} from 'antd'/.test(page),
    numericInputs: count(/<InputNumber\b/g) >= 3,
    minZero: count(/min=\{0\}/g) >= 3,
    precisionTwo: count(/precision=\{2\}/g) >= 3,
    step001: count(/step=\{0\.01\}/g) >= 3,
    values,
    prefill:
      /const openEditModal = \(\) => \{[\s\S]*?prefillAmountEditValues\(\{/.test(page),
    submitUsesBuild:
      /const resolved = buildAmountEditForm\(editForm, \{/.test(page) &&
      /Object\.assign\(body, resolved\.fields\)/.test(page) &&
      /resolved\.changedCount === 0/.test(page) &&
      /Object\.values\(editFieldErrors\)\.some\(Boolean\) \|\| resolved\.hasInvalid/.test(page),
    immediateError:
      /onInput=\{\(raw\) => setEditFieldErrors\(\(e\) => \(\{ \.\.\.e, rent: amountInputTextError\(raw\) \}\)\)\}/.test(page) &&
      /data-testid="amount-edit-rent-error"/.test(page) &&
      /data-testid="amount-edit-deposit-error"/.test(page) &&
      /data-testid="amount-edit-shipping-error"/.test(page) &&
      /\{AMOUNT_INPUT_INVALID_MESSAGE\}/.test(page),
    previewTestIds:
      /data-testid="amount-edit-rent-preview"/.test(page) &&
      /data-testid="amount-edit-deposit-preview"/.test(page) &&
      /data-testid="amount-edit-shipping-preview"/.test(page) &&
      /data-testid="amount-edit-total-preview"/.test(page),
    oldParserRemoved: !/parseYuanToCents/.test(page),
  }
}

test('OrderDetail wiring uses InputNumber, prefill, validation, previews and changed-only submit', () => {
  const got = evaluate(src(PAGE))
  assert.equal(got.inputNumberImport, true)
  assert.equal(got.numericInputs, true)
  assert.equal(got.minZero, true)
  assert.equal(got.precisionTwo, true)
  assert.equal(got.step001, true)
  assert.equal(got.values, 3)
  assert.equal(got.prefill, true)
  assert.equal(got.submitUsesBuild, true)
  assert.equal(got.immediateError, true)
  assert.equal(got.previewTestIds, true)
  assert.equal(got.oldParserRemoved, true)
  emit('PC_UNIT_WIRING', 1)
})

test('injected mutation negatives are detected red', () => {
  const page = src(PAGE)
  const noInputNumber = page.replace(/<InputNumber\b/g, '<Input')
    .replace(/<\/InputNumber>/g, '</Input>')
  const noPrefill = page.replace(/prefillAmountEditValues\(/g, 'buildEmptyAmountValues(')
  const noChangedFilter = page.replace(
    'Object.assign(body, resolved.fields)',
    'Object.assign(body, { monthly_rent_cents: Number(editForm.rent) * 100, deposit_cents: Number(editForm.deposit) * 100, shipping_fee_cents: Number(editForm.shipping) * 100 })',
  )
  const noImmediateError = page
    .replace(/data-testid="amount-edit-rent-error"/, 'data-testid="removed-rent-error"')
    .replace(/onInput=\{\(raw\) => setEditFieldErrors\(\(e\) => \(\{ \.\.\.e, rent: amountInputTextError\(raw\) \}\)\)\}/, '')

  const redInputNumber = !evaluate(noInputNumber).numericInputs
  const redPrefill = !evaluate(noPrefill).prefill
  const redChangedFilter = !evaluate(noChangedFilter).submitUsesBuild
  const redImmediateError = !evaluate(noImmediateError).immediateError
  const allRed = redInputNumber && redPrefill && redChangedFilter && redImmediateError
  assert.equal(redInputNumber, true, 'InputNumber -> Input must be detected')
  assert.equal(redPrefill, true, 'removing prefill must be detected')
  assert.equal(redChangedFilter, true, 'sending unchanged fields must be detected')
  assert.equal(redImmediateError, true, 'removing immediate error node must be detected')
  emit('PC_UNIT_NEGATIVE_RED', bit(allRed))
})
