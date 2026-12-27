// #3571: mobile-side single owner for the inventory manager business-role
// boundary (#3568). Authoritative role value comes from GET /api/users/me's
// `data.business_role`; local JWT claims / cus_perm bitmaps are never used to
// derive it.
export const INVENTORY_MANAGER_ROLES = Object.freeze(['merchant_admin', 'site_admin'])

export function normalizeBusinessRole(raw) {
  if (typeof raw !== 'string') return ''
  return raw.trim().toLowerCase()
}

export function isInventoryManagerRole(raw) {
  const role = normalizeBusinessRole(raw)
  if (!role) return false
  return INVENTORY_MANAGER_ROLES.includes(role)
}
