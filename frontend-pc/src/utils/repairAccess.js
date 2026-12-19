// #3656：PC 维修工单列表 `/repair/requests` 的单一权限/能力判据（纯函数，无 React/DOM）。
// - 菜单/路由权限常量见 config/menuPermissions.js::REPAIR_LIST_PERMISSION
// - Owner 2026-12-19 口径：所有店员/OWNER/维修师双 Tab「维修工单」「服务单」；
//   仅维修师默认「服务单」，其余默认「维修工单」；无能力显示权限提示（不静默空表）。
import { checkPermission, isSystemLevelRole } from '../config/menuPermissions.js'
import { REPAIR_TECHNICIAN_ROLE, REPAIR_STAFF_ROLE_CODES } from './businessRole.js'

const norm = (value) => (typeof value === 'string' ? value.trim().toLowerCase() : '')

export function getUserRoleCodes(userInfo) {
  if (!userInfo || typeof userInfo !== 'object') return []
  const codes = []
  const add = (raw) => {
    const code = norm(raw)
    if (code && !codes.includes(code)) codes.push(code)
  }
  if (Array.isArray(userInfo.roles)) {
    for (const item of userInfo.roles) add(item)
  }
  if (Array.isArray(userInfo.fn_roles)) {
    for (const item of userInfo.fn_roles) add(item)
  }
  add(userInfo.role)
  return codes
}

export function hasRepairTechnicianRole(userInfo) {
  return getUserRoleCodes(userInfo).includes(REPAIR_TECHNICIAN_ROLE)
}

export function hasRepairStaffRole(userInfo) {
  const codes = getUserRoleCodes(userInfo)
  if (codes.some((code) => REPAIR_STAFF_ROLE_CODES.includes(code))) return true
  const role = norm(userInfo && userInfo.role)
  const businessRole = norm(userInfo && userInfo.businessRole)
  return ['owner', 'admin', 'worker'].includes(role) ||
    ['merchant_admin', 'site_admin'].includes(businessRole)
}

export function canReadMerchantRepairServices(sysPerm, cusPerm, mapping, userInfo) {
  if (isSystemLevelRole(userInfo)) return true
  const permMapping = mapping && typeof mapping === 'object' ? mapping : {}
  return checkPermission({ cusPermCodes: ['repair:read'] }, sysPerm, cusPerm, permMapping, userInfo)
}

export function isWarrantyRepairViewer(userInfo) {
  if (!userInfo || typeof userInfo !== 'object') return false
  return norm(userInfo.role) === 'owner'
}

export function resolveRepairListAccess({ userInfo, sysPerm, cusPerm, mapping } = {}) {
  const info = userInfo && typeof userInfo === 'object' ? userInfo : {}
  const permMapping = mapping && typeof mapping === 'object' ? mapping : {}
  const canReadPerm = isSystemLevelRole(info) || checkPermission(
    { cusPermCodes: ['repair:read', 'instrument:price_config'] },
    sysPerm,
    cusPerm,
    permMapping,
    info,
  )
  const isStaff = hasRepairStaffRole(info) || canReadPerm
  const isTechnician = hasRepairTechnicianRole(info)
  const canAccess = isStaff || isTechnician || isSystemLevelRole(info)

  if (!canAccess) {
    return { tabs: [], defaultTab: '', serviceRangeMode: null }
  }

  const tabs = ['warranty', 'service']
  const pureTechnician = isTechnician && !isStaff
  const defaultTab = pureTechnician ? 'service' : 'warranty'
  const serviceRangeMode = pureTechnician ? 'all' : 'recent'
  return { tabs, defaultTab, serviceRangeMode }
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
