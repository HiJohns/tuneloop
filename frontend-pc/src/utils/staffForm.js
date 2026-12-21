// #2429：员工编辑字段模式单一出口。
// #2483：优先级翻转为 technician → site → direct —— 「有 site_members 行 / site_id」
// 这一事实必须优先于「有 merchant_members 行」，否则双归属员工编辑页被锁成
// 只读「直属商户」，无法调动网点（列表却显示所属网点，口径矛盾）。
// #2626 D1/D2/D4：判据只用多值集合 users.roles（镜像 IAM functional_roles[]），
// 不再以 users.role 单值作为判据来源（单值字段装不下多角色）。
//
// 存量行的 `roles` 仍是空数组时，回退链在**后端读路径**完成
// （`GetStaffUser` 的 resolveStaffRoleSet：#2703 起为 users.roles → site_members.roles →
// users.role → site_role → merchant_role，只读、禁止据此回写）。前端只消费 `roles[]`，
// 不再自行回退单值 —— 否则「判据读单值」会以兜底名义回流（R6 单值判据残留扫描）。
const ROLE_PRIORITY = ['merchant_admin', 'site_admin', 'repair_technician', 'merchant_staff', 'site_member']
const PLATFORM_ROLES = ['namespace_admin', 'sys_admin']

export function roleSet(user = {}) {
  const roles = Array.isArray(user?.roles) ? user.roles : []
  return roles
    .filter((role) => typeof role === 'string' && role.trim() !== '')
    .map((role) => role.trim().toLowerCase())
}

// 派生主角色（与后端 services/role_derive.go 的 DeriveRoles 同序）。
export function primaryRole(user = {}) {
  const roles = roleSet(user)
  const platform = PLATFORM_ROLES.find((role) => roles.includes(role))
  if (platform) return platform
  const business = ROLE_PRIORITY.find((role) => roles.includes(role))
  return business || roles[0] || ''
}

export function resolveStaffFormMode(user = {}) {
  if (!user) return 'direct'
  if (user.is_technician || roleSet(user).includes('repair_technician')) return 'technician'
  if (user.is_site_staff === true || user.site_id) return 'site'
  return 'direct'
}

export function staffFormRules(mode) {
  return {
    showPosition: mode !== 'technician',
    showSite: mode === 'site',
    requireSite: mode === 'site',
    // #3678：维修师傅与直属员工同为商户级归属 —— 只读「直属商户（维修师傅）」，不显示归属网点。
    showMerchantReadonly: mode === 'direct' || mode === 'technician',
  }
}

// #3678：维修师兼任角色（商户级）。merchant_staff 与 merchant_admin 互斥；
// 网点级角色（site_admin/site_member）不参与商户级兼任。
export const TECHNICIAN_SECONDARY_ROLES = ['merchant_staff', 'merchant_admin']

export function resolveTechnicianSecondaryRole(user = {}) {
  const roles = roleSet(user)
  if (roles.includes('merchant_admin')) return 'merchant_admin'
  if (roles.includes('merchant_staff')) return 'merchant_staff'
  return ''
}

export function buildTechnicianRoles(secondaryRole) {
  const normalized = typeof secondaryRole === 'string' ? secondaryRole.trim().toLowerCase() : ''
  if (TECHNICIAN_SECONDARY_ROLES.includes(normalized)) {
    return ['repair_technician', normalized]
  }
  return ['repair_technician']
}

export function validateTechnicianRoles(roles) {
  const list = []
  ;(Array.isArray(roles) ? roles : []).forEach((raw) => {
    if (typeof raw !== 'string') return
    const code = raw.trim().toLowerCase()
    if (code && !list.includes(code)) list.push(code)
  })
  if (list.length === 0 || !list.includes('repair_technician')) {
    return '维修师角色集合必须包含 repair_technician'
  }
  const allowed = ['repair_technician', ...TECHNICIAN_SECONDARY_ROLES]
  if (list.some((code) => !allowed.includes(code))) {
    return '只允许维修师兼任商户直属员工或商户管理员'
  }
  if (list.includes('merchant_staff') && list.includes('merchant_admin')) {
    return '商户直属员工与商户管理员不能同时兼任'
  }
  return ''
}

export function merchantAffiliationLabel(user = {}, mode) {
  if (mode === 'technician') return '直属商户（维修师傅）'
  return user?.merchant_role ? `直属商户（${user.merchant_role}）` : '直属商户'
}

// #3678：编辑页提交 payload 唯一构造点。
// 维修师：剥离 role/site_id/secondary_role，提交完整 roles 集合（始终含 repair_technician）；
// 非维修师：剥离 roles/secondary_role，保留既有单值 role 与 site_id 未变化时删除语义。
export function buildStaffUpdatePayload(values = {}, editingUser = {}, formMode = '') {
  const payload = { ...values }
  if (formMode === 'technician') {
    delete payload.role
    delete payload.secondary_role
    delete payload.site_id
    delete payload.roles
    payload.roles = buildTechnicianRoles(values.secondary_role)
    return payload
  }
  delete payload.roles
  delete payload.secondary_role
  if (!editingUser?.site_id || values.site_id === editingUser?.site_id) {
    delete payload.site_id
  }
  return payload
}

// #2483：双归属（merchant_members + site_members 并存）。仅用于编辑页的显式提示，
// 不参与字段模式判定（判定只看是否有网点归属）。
export function isDualIdentity(user = {}) {
  if (!user) return false
  return user.is_direct_staff === true && (user.is_site_staff === true || Boolean(user.site_id))
}

// #2462 D6 + #2483：编辑页角色初值的域判定与回退链。
// - #2626 D1：集合优先（`roles[]` 的派生主角色）；存量 `roles=[]` 的兜底已上移到
//   后端读路径 `GetStaffUser.resolveStaffRoleSet`（#2703：users.roles →
//   site_members.roles → users.role → site_role → merchant_role），
//   前端不再读单值，避免单值判据回流；
// - 直属员工（无网点归属）的历史值可能被写成网点角色（存量脏数据），
//   直接预填会让「保存」把它再次持久化成网点角色 → 仅修正显示/初始值：
//   无 site_id 且 role ∈ {site_member, site_admin} → merchant_staff；
// - 只影响表单初值，不回写后端、不改列表返回。
const SITE_DOMAIN_ROLES = ['site_member', 'site_admin']

export function resolveInitialRole(user = {}) {
  // #2626：初值取多值集合的派生主角色；无站点归属时的网点级角色修正保持原语义。
  const role = primaryRole(user)
  const hasSite = Boolean(user?.site_id)
  if (!hasSite && SITE_DOMAIN_ROLES.includes(role)) return 'merchant_staff'
  return role
}

// #2703：角色标签唯一 owner（LabelPolicy D7）。历史 per-page `roleMap`
// （StaffManagement / DirectMemberManagement / InviteManagement）是既有 pin，
// 迁移随 #2580，本单不静默清理；新代码必须消费本表的 ROLE_LABELS/describeRoleSet。
export const ROLE_LABELS = {
  merchant_admin: '商户管理员',
  site_admin: '管理员',
  repair_technician: '维修师傅',
  merchant_staff: '商户直属员工',
  site_member: '成员',
  namespace_admin: '平台管理员',
  sys_admin: '系统管理员',
  // 历史域角色（存量数据里仍可能出现，展示层兼容）
  staff: '成员',
  admin: '管理员',
  worker: '员工',
}

// describeRoleSet 把用户的多值角色集合渲染成用户可见中文名（` · ` 连接，ui.md 约定）。
// 空集合 → `—`；未知码原样保留（不隐藏数据），去重保序。
export function describeRoleSet(user = {}) {
  const labels = []
  roleSet(user).forEach((code) => {
    const label = ROLE_LABELS[code] || code
    if (!labels.includes(label)) labels.push(label)
  })
  return labels.length > 0 ? labels.join(' · ') : '—'
}
