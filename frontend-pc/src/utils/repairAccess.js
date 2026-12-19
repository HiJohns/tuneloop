// #3656：PC 维修工单列表 `/repair/requests` 的单一权限/能力判据（纯函数，无 React/DOM）。
// - 菜单/路由权限常量见 config/menuPermissions.js::REPAIR_LIST_PERMISSION
// - Tab 有序生成与默认 Tab：warranty（仅 JWT role=OWNER）→ service（admin/mine 双模式）
// - 维修师（functionalRoles=repair_technician）无 repair:read 时走 `GET /api/repair-services?scope=mine`
import { checkPermission, isSystemLevelRole } from '../config/menuPermissions.js'
import { REPAIR_TECHNICIAN_ROLE } from './businessRole.js'

const norm = (value) => (typeof value === 'string' ? value.trim().toLowerCase() : '')

export function getUserRoleCodes(userInfo) {
  if (!userInfo || typeof userInfo !== 'object') return []
  const codes = []
  if (Array.isArray(userInfo.roles)) {
    for (const item of userInfo.roles) {
      const code = norm(item)
      if (code && !codes.includes(code)) codes.push(code)
    }
  }
  const single = norm(userInfo.role)
  if (single && !codes.includes(single)) codes.push(single)
  return codes
}

export function hasRepairTechnicianRole(userInfo) {
  return getUserRoleCodes(userInfo).includes(REPAIR_TECHNICIAN_ROLE)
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
  const canAdmin = canReadMerchantRepairServices(sysPerm, cusPerm, mapping, info)
  const technician = hasRepairTechnicianRole(info)
  const warranty = isWarrantyRepairViewer(info)

  const tabs = []
  if (warranty) tabs.push('warranty')
  let serviceMode = null
  if (canAdmin) serviceMode = 'admin'
  else if (technician) serviceMode = 'mine'
  if (serviceMode) tabs.push('service')

  let defaultTab = ''
  if (tabs.includes('warranty')) defaultTab = 'warranty'
  else if (tabs.includes('service')) defaultTab = 'service'

  return { tabs, serviceMode, defaultTab }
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
