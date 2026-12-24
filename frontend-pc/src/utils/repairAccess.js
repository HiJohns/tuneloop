// #3656 Rev3：PC 维修管理 `/repair/requests` 的单一能力/查询纯函数（无 React/DOM）。
// 权限/默认 Tab/范围由后端 GET /api/site-members/me 的 repair_access 唯一决定；
// 前端只做规范化与 fail-closed 校验，不再本地推导角色上下文。

export const PAGE_SIZE_OPTIONS = Object.freeze([25, 50])
export const DEFAULT_PAGE_SIZE = 25

const VALID_TABS = Object.freeze(['service', 'warranty'])
const VALID_WORK_SCOPES = Object.freeze(['all', 'mine', 'unassigned'])
const VALID_SERVICE_SCOPES = Object.freeze(['all', 'mine'])

const SCOPES = Object.freeze({
  all: '全部',
  mine: '我的',
  unassigned: '未分配',
})

function emptyAccess() {
  return {
    context: 'none',
    roles: [],
    tabs: [],
    defaultTab: '',
    workScopes: [],
    defaultWorkScope: '',
    serviceScopes: [],
    defaultServiceScope: '',
    canClaim: false,
  }
}

function isStringArray(value) {
  return Array.isArray(value) && value.every((item) => typeof item === 'string')
}

function validSubset(list, allowed) {
  if (!isStringArray(list)) return null
  const out = []
  for (const raw of list) {
    const v = raw.trim()
    if (!allowed.includes(v)) return null
    if (out.includes(v)) return null
    out.push(v)
  }
  return out
}

export function normalizeRepairAccess(payload) {
  if (!payload || typeof payload !== 'object' || Array.isArray(payload)) return emptyAccess()
  const tabs = validSubset(payload.tabs, VALID_TABS)
  const workScopes = validSubset(payload.work_scopes, VALID_WORK_SCOPES)
  const serviceScopes = validSubset(payload.service_scopes, VALID_SERVICE_SCOPES)
  if (!tabs || !workScopes || !serviceScopes) return emptyAccess()
  if (tabs.length === 0) {
    if (workScopes.length !== 0 || serviceScopes.length !== 0) return emptyAccess()
    if (payload.can_claim === true) return emptyAccess()
    return emptyAccess()
  }
  const defaultTab = typeof payload.default_tab === 'string' ? payload.default_tab.trim() : ''
  if (!defaultTab || !tabs.includes(defaultTab)) return emptyAccess()
  const defaultWorkScope = typeof payload.default_work_scope === 'string' ? payload.default_work_scope.trim() : ''
  const defaultServiceScope = typeof payload.default_service_scope === 'string' ? payload.default_service_scope.trim() : ''
  if (tabs.includes('warranty')) {
    if (workScopes.length === 0 || !defaultWorkScope || !workScopes.includes(defaultWorkScope)) return emptyAccess()
  } else if (workScopes.length !== 0) {
    return emptyAccess()
  }
  if (tabs.includes('service')) {
    if (serviceScopes.length === 0 || !defaultServiceScope || !serviceScopes.includes(defaultServiceScope)) return emptyAccess()
  } else if (serviceScopes.length !== 0) {
    return emptyAccess()
  }
  const roles = isStringArray(payload.roles)
    ? payload.roles.map((r) => r.trim().toLowerCase()).filter(Boolean)
    : []
  return {
    context: typeof payload.context === 'string' && payload.context ? payload.context : 'none',
    roles,
    tabs,
    defaultTab,
    workScopes,
    defaultWorkScope,
    serviceScopes,
    defaultServiceScope,
    canClaim: payload.can_claim === true,
  }
}

export function resolveRepairListAccess({ repairAccess } = {}) {
  return normalizeRepairAccess(repairAccess)
}

function readParam(searchParams, key) {
  if (!searchParams) return ''
  if (typeof searchParams.get === 'function') {
    const value = searchParams.get(key)
    return typeof value === 'string' ? value : ''
  }
  const value = searchParams[key]
  return typeof value === 'string' ? value : ''
}

export function resolveRepairActiveTab(tabs, defaultTab, searchParams) {
  const list = Array.isArray(tabs) ? tabs : []
  if (list.length === 0) return ''
  const tab = readParam(searchParams, 'tab')
  if (tab && list.includes(tab)) return tab
  const orderId = readParam(searchParams, 'order_id')
  if (orderId && list.includes('service')) return 'service'
  if (defaultTab && list.includes(defaultTab)) return defaultTab
  return list[0]
}

function normalizeRangeBound(value) {
  if (!value) return ''
  if (typeof value.toISOString === 'function') return value.toISOString()
  if (typeof value === 'string') return value
  if (typeof value === 'number') {
    const d = new Date(value)
    return Number.isFinite(d.getTime()) ? d.toISOString() : ''
  }
  return ''
}

export function resolveRepairListQuery({
  tab = '',
  scope = '',
  page = 1,
  pageSize = DEFAULT_PAGE_SIZE,
  status = '',
  range = null,
} = {}) {
  const safePage = Number.isFinite(Number(page)) && Number(page) >= 1 ? Math.trunc(Number(page)) : 1
  const safeSize = Number(pageSize) === 50 ? 50 : DEFAULT_PAGE_SIZE
  const out = { page: safePage, page_size: safeSize }
  if (scope) out.scope = scope
  if (status) out.status = status
  if (Array.isArray(range) && range.length > 0) {
    const start = normalizeRangeBound(range[0])
    const end = normalizeRangeBound(range[1])
    if (start) out.start = start
    if (end) out.end = end
  }
  void tab
  return out
}

export function resolveScopeLabel(scope) {
  return SCOPES[scope] || ''
}

export function sumRepairServiceQuoteCents(row) {
  if (!row || typeof row !== 'object') return 0
  if (row.quote_total_cents != null && row.quote_total_cents !== '') {
    const total = Number(row.quote_total_cents)
    return Number.isFinite(total) ? Math.trunc(total) : 0
  }
  const toCents = (value) => {
    const n = Number(value)
    return Number.isFinite(n) ? n : 0
  }
  const sum = toCents(row.quote_repair_cents) +
    toCents(row.quote_material_cents) +
    toCents(row.quote_logistics_cents)
  return Math.trunc(sum)
}

// #3718：维修服务报价展示派生口径（初始/加价后，不含/含物流费）。
export function repairQuoteTotals(rr) {
  const toCents = (v) => {
    const n = Number(v)
    return Number.isFinite(n) ? Math.trunc(n) : 0
  }
  const repairCents = toCents(rr?.quote_repair_cents)
  const materialCents = toCents(rr?.quote_material_cents)
  const logisticsCents = toCents(rr?.quote_logistics_cents)
  const quoteSubtotalCents = repairCents + materialCents
  const quoteTotalCents = quoteSubtotalCents + logisticsCents
  const hasAdjust = rr?.adjusted_quote_cents != null
  const splitAdjust = rr?.adjust_labor_cents != null && rr?.adjust_material_cents != null
  let adjustedSubtotalCents = null
  if (hasAdjust) {
    adjustedSubtotalCents = splitAdjust
      ? toCents(rr.adjusted_quote_cents)
      : toCents(rr.adjusted_quote_cents) + materialCents
  }
  const adjustedTotalCents = adjustedSubtotalCents == null ? null : adjustedSubtotalCents + logisticsCents
  return {
    repairCents,
    materialCents,
    logisticsCents,
    quoteSubtotalCents,
    quoteTotalCents,
    hasAdjust,
    splitAdjust,
    adjustedSubtotalCents,
    adjustedTotalCents,
  }
}
