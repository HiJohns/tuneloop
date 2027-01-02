// #3833: 批量支付汇总页纯逻辑（H5/weapp 共用，页面只消费，不复制判定）。

import { CREDIT_STATE } from './creditFlow.mjs'

// parseOrderIds 解析 query order_ids：去空、去重、保持原始顺序。
export function parseOrderIds(raw) {
  let source = raw
  if (Array.isArray(source)) source = source.join(',')
  if (typeof source !== 'string') return []
  const out = []
  const seen = new Set()
  for (const part of source.split(',')) {
    let value = part.trim()
    if (!value) continue
    try {
      value = decodeURIComponent(value)
    } catch {
      // 畸形编码保留原值，由后端校验拒绝
    }
    value = value.trim()
    if (!value || seen.has(value)) continue
    seen.add(value)
    out.push(value)
  }
  return out
}

const STATUS_LABELS = {
  reserved: '待支付',
  paid: '已支付',
  cancelled: '已取消',
}

// resolveBatchOrderRow 将单笔 GET /api/orders/:id 结果映射为汇总页行状态。
// D4: 逐行独立判定——reserved 且需要评测且未 approved → 去评测；其余 reserved → 去支付；
// 已支付/已取消/其它态无支付动作；单行失败不阻塞其它行。
export function resolveBatchOrderRow({ id, detail, error, assessmentEnabled } = {}) {
  const safeId = String(id || '').trim()
  if (error || !detail) {
    return {
      id: safeId,
      orderNo: '',
      instrumentName: '',
      status: '',
      statusKind: 'error',
      statusLabel: '加载失败',
      action: 'none',
      actionLabel: '',
      payableCents: 0,
      requiresAssessment: false,
      creditState: '',
      paymentDeadline: null,
    }
  }
  const status = String(detail.status || '').trim()
  const rawPayable = Number(detail.payable_amount)
  const payableCents = Number.isFinite(rawPayable) ? Math.max(0, Math.round(rawPayable)) : 0
  const requiresAssessment = detail.requires_assessment === true
  const creditState = String(detail.credit_state || '')
  const base = {
    id: safeId || String(detail.id || '').trim(),
    orderNo: String(detail.order_no || ''),
    instrumentName: String(detail.instrument_name || ''),
    status,
    statusKind: 'other',
    statusLabel: STATUS_LABELS[status] || status || '未知状态',
    action: 'none',
    actionLabel: '',
    payableCents,
    requiresAssessment,
    creditState,
    paymentDeadline: detail.payment_deadline || null,
  }
  if (status === 'reserved') {
    const needsAssessment = assessmentEnabled !== false
      && requiresAssessment
      && creditState !== CREDIT_STATE.APPROVED
    if (needsAssessment) {
      return { ...base, statusKind: 'reserved', statusLabel: '待支付', action: 'assess', actionLabel: '去评测' }
    }
    return { ...base, statusKind: 'reserved', statusLabel: '待支付', action: 'pay', actionLabel: '去支付' }
  }
  if (status === 'paid') {
    return { ...base, statusKind: 'paid', statusLabel: '已支付' }
  }
  if (status === 'cancelled') {
    return { ...base, statusKind: 'cancelled', statusLabel: '已取消' }
  }
  return base
}

// summarizeBatchOrders 汇总订单合计（全部已加载订单）与待支付合计（pay/assess 行）。
export function summarizeBatchOrders(rows) {
  const list = Array.isArray(rows) ? rows : []
  let totalCents = 0
  let pendingCents = 0
  let payCount = 0
  let assessCount = 0
  let paidCount = 0
  let pendingCount = 0
  let errorCount = 0
  for (const row of list) {
    const cents = Math.max(0, Number(row?.payableCents || 0))
    if (row?.statusKind !== 'error') totalCents += cents
    if (row?.action === 'pay') {
      payCount += 1
      pendingCount += 1
      pendingCents += cents
    } else if (row?.action === 'assess') {
      assessCount += 1
      pendingCount += 1
      pendingCents += cents
    } else if (row?.statusKind === 'paid') {
      paidCount += 1
    } else if (row?.statusKind === 'error') {
      errorCount += 1
    }
  }
  const allSettled = list.length > 0 && pendingCount === 0 && errorCount === 0 && paidCount > 0
  return {
    totalCount: list.length,
    rowCount: list.length,
    totalCents,
    pendingCents,
    payCount,
    assessCount,
    paidCount,
    pendingCount,
    errorCount,
    allSettled,
  }
}

// resolveBatchPayAction 一键合并支付判定（#3880 D5 单一纯逻辑，H5+weapp 共用）。
// 返回 kind: blocked_error | blocked_assess | too_many | combine | single | none
// 仅 kind === 'combine' 时页面渲染「一键支付全部」按钮，amountCents 取各可支付行
// payableCents 之和（无评测/错误行时等于 summarizeBatchOrders(rows).pendingCents）。
export function resolveBatchPayAction(rows) {
  const list = Array.isArray(rows) ? rows : []
  const empty = { kind: 'none', orderIds: [], count: 0, amountCents: 0, message: '' }
  if (list.length === 0) return empty
  const summary = summarizeBatchOrders(list)
  if (summary.errorCount > 0) {
    return { ...empty, kind: 'blocked_error', message: '部分订单加载失败，请刷新后重试' }
  }
  if (summary.assessCount > 0) {
    return { ...empty, kind: 'blocked_assess', message: `请先完成 ${summary.assessCount} 单信用评测` }
  }
  if (summary.payCount > 10) {
    return { ...empty, kind: 'too_many', message: '单次合并支付最多支持 10 笔订单，请逐单支付' }
  }
  const payRows = list.filter((row) => row?.action === 'pay')
  if (payRows.length === 0) return empty
  const orderIds = payRows.map((row) => String(row.id || '').trim()).filter(Boolean)
  const amountCents = payRows.reduce((sum, row) => sum + Math.max(0, Number(row?.payableCents || 0)), 0)
  if (payRows.length === 1) {
    return { kind: 'single', orderIds, count: 1, amountCents, message: '' }
  }
  return { kind: 'combine', orderIds, count: orderIds.length, amountCents, message: '' }
}
