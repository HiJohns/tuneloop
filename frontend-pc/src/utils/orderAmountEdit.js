// #3822: PC 订单详情「修改金额」金额输入校验与提交体构造（单一来源）。
// Pure functions (no React/antd) so node --test can import them directly.
import { toYuan } from './money.js'

export const AMOUNT_INPUT_INVALID_MESSAGE = '请输入不小于 0 的金额（最多两位小数）'
export const AMOUNT_INPUT_MAX_YUAN = 1000000000
export const EMPTY_AMOUNT_FIELD_ERRORS = { rent: '', deposit: '', shipping: '' }

const AMOUNT_KEYS = ['rent', 'deposit', 'shipping']
const AMOUNT_FIELD_NAMES = {
  rent: 'monthly_rent_cents',
  deposit: 'deposit_cents',
  shipping: 'shipping_fee_cents',
}

/** 即时校验 InputNumber.onInput 的原始文本。空/空白视为可接受（清空=不修改）。 */
export function amountInputTextError(raw) {
  const text = String(raw === undefined || raw === null ? '' : raw).trim()
  if (!text) return ''
  if (!/^\d+(\.\d*)?$/.test(text)) return AMOUNT_INPUT_INVALID_MESSAGE
  const value = Number(text)
  if (!Number.isFinite(value) || value < 0 || value > AMOUNT_INPUT_MAX_YUAN) {
    return AMOUNT_INPUT_INVALID_MESSAGE
  }
  return ''
}

/** 受控值与提交解析：空 → 不修改（cents:null），非法 → error + cents:NaN。 */
export function validateAmountInput(value) {
  if (value === null || value === undefined || value === '') {
    return { cents: null, error: '' }
  }
  if (typeof value === 'string') {
    const text = value.trim()
    if (!text) return { cents: null, error: '' }
    if (!/^\d+(\.\d{1,2})?$/.test(text)) {
      return { cents: NaN, error: AMOUNT_INPUT_INVALID_MESSAGE }
    }
    const parsed = Number(text)
    if (!Number.isFinite(parsed) || parsed < 0 || parsed > AMOUNT_INPUT_MAX_YUAN) {
      return { cents: NaN, error: AMOUNT_INPUT_INVALID_MESSAGE }
    }
    const cents = Math.round(parsed * 100)
    if (!Number.isSafeInteger(cents)) {
      return { cents: NaN, error: AMOUNT_INPUT_INVALID_MESSAGE }
    }
    return { cents, error: '' }
  }
  if (typeof value === 'number') {
    if (!Number.isFinite(value) || value < 0 || value > AMOUNT_INPUT_MAX_YUAN) {
      return { cents: NaN, error: AMOUNT_INPUT_INVALID_MESSAGE }
    }
    if (Math.abs(value * 100 - Math.round(value * 100)) > 1e-6) {
      return { cents: NaN, error: AMOUNT_INPUT_INVALID_MESSAGE }
    }
    const cents = Math.round(value * 100)
    if (!Number.isSafeInteger(cents)) {
      return { cents: NaN, error: AMOUNT_INPUT_INVALID_MESSAGE }
    }
    return { cents, error: '' }
  }
  return { cents: NaN, error: AMOUNT_INPUT_INVALID_MESSAGE }
}

/** 分 → 元预填值（保留两位小数，经 money.js 的 toYuan）。 */
export function prefillAmountEditValues(beforeCents) {
  const source = beforeCents || {}
  const result = {}
  AMOUNT_KEYS.forEach((key) => {
    result[key] = Number(toYuan(source[key] ?? 0).toFixed(2))
  })
  return result
}

/** 按「仅携带实际变化字段」构造提交体并汇总字段错误。 */
export function buildAmountEditForm(form, beforeCents) {
  const source = form || {}
  const before = beforeCents || {}
  const fieldErrors = { ...EMPTY_AMOUNT_FIELD_ERRORS }
  const fields = {}
  let hasInvalid = false
  AMOUNT_KEYS.forEach((key) => {
    const { cents, error } = validateAmountInput(source[key])
    if (error) {
      fieldErrors[key] = error
      hasInvalid = true
      return
    }
    if (cents === null) return
    const beforeValue = Number(before[key] ?? 0)
    if (cents === beforeValue) return
    fields[AMOUNT_FIELD_NAMES[key]] = cents
  })
  return {
    fields,
    fieldErrors,
    hasInvalid,
    changedCount: Object.keys(fields).length,
  }
}
