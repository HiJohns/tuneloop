// #2514/#2519/#2711：批量设价的唯一实现（开关模型 + 请求 payload + 结果反馈）。
//
// 历史缺陷：两页各自拼 `{ids, price_type, amount, operator}` 打到不存在的
// `/instruments/batch/price`。#2514 收敛为共享构建器，但 UI 仍保留「价格类型 + 操作」
// 两个选择器——Owner 判定无意义（#2519 D2），改为**逐项开关**：
// 日租金 / 逾期日租金 / 押金 / 差额押金；开关关闭的项不提交、不改动。
//
// #2711：第 4 项 `deposit_reduced`（差额押金）**从属于** `deposit`（押金（全额））：
//   - `dependsOn: 'deposit'`：父项未开时子项不可编辑（disabled）且不可提交；
//   - `indent: 24`：渲染缩进一级（值定义在此，组件只消费，见 D4/D8）；
//   - 关闭父项时子项自动复位（`dependentFieldKeys`），避免「子项 enabled 但开关 disabled」的死态；
//   - 允许 0（显式零差额），不得为负，不得超过全额押金。
//
// 后端契约（#2519 Rev.5 + #2711 Rev.2）：`PUT /instruments/batch-pricing`
// `{items:[{id, base_daily_rate?, overdue_daily_fee?, deposit?,
// deposit_reduced_enabled?, deposit_reduced?}]}`，金额单位元；每项至少一个字段，
// 否则该条进 `failed[]`（reason=no_fields）。金额为 0 只在「押金」与「差额押金」上合法。
//
// 两页只允许调用本模块，禁止各自拼 payload 或维护自己的一份字段列表（D2）。

export const BATCH_PRICE_FIELDS = [
  { key: 'base_daily_rate', label: '日租金', unit: '元/天' },
  { key: 'overdue_daily_fee', label: '逾期日租金', unit: '元/天' },
  { key: 'deposit', label: '押金（全额）', unit: '元' },
  { key: 'deposit_reduced', label: '差额押金', unit: '元', dependsOn: 'deposit', indent: 24 },
]

// 差额押金相关文案（#2711 D5）：前缀必须与后端
// `backend/handlers/pricing.go` 的 batchPricingMsgReduced* 逐字一致。
const REDUCED_FIELD_KEY = 'deposit_reduced'
const DEFAULT_FIELD_LABEL = '该项'
const MSG_REDUCED_EXCEEDS_DEPOSIT = '差额押金不能大于全额押金'

function fieldByKey(key) {
  return BATCH_PRICE_FIELDS.find((field) => field.key === key)
}

// isNonNegativeIntegerLike 仅用于说明：金额允许小数，这里只排除 NaN/负值。
function toFiniteNumber(value) {
  if (value === '' || value === null || value === undefined) return null
  const numeric = Number(value)
  return Number.isFinite(numeric) ? numeric : null
}

function isEmptyValue(value) {
  return value === '' || value === null || value === undefined
}

// emptyBatchPricingValues() → 新表单初值（全部关闭）。
export function emptyBatchPricingValues() {
  const values = {}
  BATCH_PRICE_FIELDS.forEach((field) => {
    values[field.key] = { enabled: false, value: undefined }
  })
  return values
}

// isBatchPricingFieldEditable(values, field) → 该字段的开关是否可操作。
//
// 依赖态的唯一出口（#2711 D4）：无 `dependsOn` → 恒可编辑；有 → 父项必须已开启。
export function isBatchPricingFieldEditable(values, field) {
  if (!field || !field.dependsOn) return true
  return !!values?.[field.dependsOn]?.enabled
}

// dependentFieldKeys(fieldKey) → 所有直接依赖该字段的 key（父开关关闭时复位用）。
export function dependentFieldKeys(fieldKey) {
  return BATCH_PRICE_FIELDS.filter((field) => field.dependsOn === fieldKey).map((field) => field.key)
}

// buildBatchPricingPayload(ids, values) → { payload } | { error }
//
// values[key] = { enabled, value }；只把 enabled 为真的项写进 items[]。
export function buildBatchPricingPayload(ids, values = {}) {
  if (!Array.isArray(ids) || ids.length === 0) {
    return { error: '请先选择乐器' }
  }

  const fields = {}
  for (const field of BATCH_PRICE_FIELDS) {
    const entry = values?.[field.key]
    if (!entry || !entry.enabled) continue

    // 依赖未开却启用子项 → 明确引导开启父项（前端比后端更严，后端无此约束）。
    if (!isBatchPricingFieldEditable(values, field)) {
      const parentLabel = fieldByKey(field.dependsOn)?.label || DEFAULT_FIELD_LABEL
      return { error: `${field.label}需先开启${parentLabel}` }
    }

    if (isEmptyValue(entry.value) && field.key === REDUCED_FIELD_KEY) {
      // 与后端请求级文案（差额押金必须填写金额）前缀逐字一致。
      return { error: `${field.label}必须填写金额` }
    }
    const numeric = toFiniteNumber(entry.value)
    if (numeric === null) {
      return { error: `${field.label}必须填写数字` }
    }
    // 押金 / 差额押金 0 是显式零值；日租金/逾期日租金必须 > 0（后端把它们当「未配置」）。
    if (field.key === 'deposit' || field.key === REDUCED_FIELD_KEY) {
      if (numeric < 0) return { error: `${field.label}不能为负数` }
    } else if (numeric <= 0) {
      return { error: `${field.label}必须大于 0` }
    }
    fields[field.key] = numeric
  }

  if (Object.keys(fields).length === 0) {
    return { error: '请至少开启一项' }
  }

  // 上界：两者同时提交时在前端就近拒绝（后端逐项/请求级各自兜底）。
  if (
    fields[REDUCED_FIELD_KEY] !== undefined &&
    fields.deposit !== undefined &&
    fields[REDUCED_FIELD_KEY] > fields.deposit
  ) {
    return { error: MSG_REDUCED_EXCEEDS_DEPOSIT }
  }

  // 显式启用标记：后端据此区分「不改」与「写入」（#2711 D2）。
  if (fields[REDUCED_FIELD_KEY] !== undefined) {
    fields.deposit_reduced_enabled = true
  }

  return {
    payload: {
      items: ids.map((id) => ({ id, ...fields })),
    },
  }
}

// batchPricingFeedback(res, requested) → { level, text }
//
// 优先读后端 `failed[]`（#2519 D3：单条失败必须上报），其次才用 updated 与请求条数比对。
export function batchPricingFeedback(res, requested) {
  const rawUpdated = Number(res?.data?.updated)
  const updated = Number.isFinite(rawUpdated) ? rawUpdated : 0
  const failed = Array.isArray(res?.data?.failed) ? res.data.failed : []
  const rawRequested = Number(requested)
  const requestedCount = Number.isFinite(rawRequested) && rawRequested > 0 ? rawRequested : 0

  if (failed.length > 0) {
    const reasons = {}
    failed.forEach((item) => {
      const reason = item?.reason || 'unknown'
      reasons[reason] = (reasons[reason] || 0) + 1
    })
    const detail = Object.entries(reasons)
      .map(([reason, count]) => `${reason}×${count}`)
      .join('，')
    return {
      level: 'warning',
      text: `已修改 ${updated} 个乐器，失败 ${failed.length} 个（${detail}）`,
    }
  }

  if (requestedCount > 0 && updated >= requestedCount) {
    return { level: 'success', text: `已修改 ${updated} 个乐器价格` }
  }

  return {
    level: 'warning',
    text: `已修改 ${updated}/${requestedCount} 个乐器，其余未更新`,
  }
}

// failedIds(res) → 后端 `failed[]` 中的 id 列表（#3183 D4）。
//
// 失败行必须保持可编辑以便重试，因此页面在提示后把 `editedIds` 重置为这批 id；
// 禁止各页自行解析 `failed[]`（唯一实现 = 本模块 + `batchPricingFeedback`）。
export function failedIds(res) {
  const failed = Array.isArray(res?.data?.failed) ? res.data.failed : []
  return failed
    .map((item) => item?.id)
    .filter((id) => typeof id === 'string' && id !== '')
}

// batchStatusFeedback(res) → { level, text }（批量上架/下架，#2519）
export function batchStatusFeedback(res) {
  const rawUpdated = Number(res?.data?.updated)
  const updated = Number.isFinite(rawUpdated) ? rawUpdated : 0
  const failed = Array.isArray(res?.data?.failed) ? res.data.failed : []
  if (failed.length > 0) {
    const reasons = {}
    failed.forEach((item) => {
      const reason = item?.reason || 'unknown'
      reasons[reason] = (reasons[reason] || 0) + 1
    })
    const detail = Object.entries(reasons)
      .map(([reason, count]) => `${reason}×${count}`)
      .join('，')
    return { level: 'warning', text: `已更新 ${updated} 个乐器状态，失败 ${failed.length} 个（${detail}）` }
  }
  return { level: 'success', text: `已更新 ${updated} 个乐器状态` }
}
