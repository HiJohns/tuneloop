// #2502: 移动端员工身份徽标的单一 owner。
//
// 口径（docs/spec/ui/ui.md §2.5a / docs/spec/api/api.md §2.4.1）：
//   员工上下文 → `商户名 · 网点名 · 职位`
//   任一组织段缺失 → 回退单项；两者都缺 → 只显示职位。
//
// 禁止在页面里各自拼 `filter(Boolean).join(...)`（#2455/#2502 漂移成因）。

export const ROLE_BADGE_LABELS = [
  ['site_admin', '管理员'],
  ['site_member', '员工'],
  ['repair_technician', '维修师傅'],
]

// #2849 R4：身份选择页副标题（网点域 / 商户域各自一条身份）。
// JWT `role` 才是权威职位（商户级技师 relation 的 fn_roles 可为空），
// 因此副标题取 role ∪ functional_roles，禁止只读 functional_roles。
export const IDENTITY_ROLE_LABELS = [
  ['site_admin', '网点管理员'],
  ['site_member', '员工'],
  ['repair_technician', '维修师傅'],
  ['merchant_admin', '商户管理员'],
  ['merchant_staff', '商户员工'],
]

// JWT 关系角色码 → 业务身份码（#2849 R4/R5）。
const JWT_ROLE_CODES = {
  ADMIN: 'site_admin',
  OWNER: 'merchant_admin',
  STAFF: 'site_member',
  WORKER: 'site_member',
  repair_technician: 'repair_technician',
}

export function normalizeIdentityRoleCode(role) {
  if (!role) return ''
  const raw = String(role).trim()
  if (!raw) return ''
  return JWT_ROLE_CODES[raw] || raw
}

// 身份角色全集：网点角色 ∪ functional_roles ∪ JWT role（去重，顺序稳定）。
export function collectIdentityRoleCodes({ jwtRole = '', siteRoles = [], fnRoles = [] } = {}) {
  const out = []
  const push = (code) => {
    if (code && !out.includes(code)) out.push(code)
  }
  ;[].concat(siteRoles || [], fnRoles || []).forEach((code) => push(normalizeIdentityRoleCode(code)))
  push(normalizeIdentityRoleCode(jwtRole))
  return out
}

export function formatOrgIdentity(merchantName, siteName) {
  return [merchantName, siteName].filter(Boolean).join(' · ')
}

export function roleBadgeTextFromRoles(roles = [], isStaff = false) {
  if (!isStaff) return '顾客'
  // #2838：site_admin 隐含 site_member，不并列展示「管理员 · 员工」；
  // 其余角色（如 repair_technician）仍按 ROLE_BADGE_LABELS 顺序并列。
  const effectiveRoles = roles.includes('site_admin')
    ? roles.filter((code) => code !== 'site_member')
    : roles
  const labels = ROLE_BADGE_LABELS.filter(([code]) => effectiveRoles.includes(code)).map(([, label]) => label)
  return labels.length > 0 ? labels.join(' · ') : '员工'
}

// #2849 R5：徽标职位的单一 owner —— `role` ∪ 网点角色 ∪ `fn_roles`。
export function roleBadgeTextFromIdentity({ jwtRole = '', siteRoles = [], fnRoles = [], isStaff = true } = {}) {
  return roleBadgeTextFromRoles(collectIdentityRoleCodes({ jwtRole, siteRoles, fnRoles }), isStaff)
}

// #2849 R4：身份选择页副标题（顾客由调用方渲染「顾客身份」）。
export function identityRoleText({ role = '', functionalRoles = [] } = {}) {
  const codes = collectIdentityRoleCodes({ jwtRole: role, fnRoles: functionalRoles })
  const labels = IDENTITY_ROLE_LABELS.filter(([code]) => codes.includes(code)).map(([, label]) => label)
  return labels.length > 0 ? labels.join(' · ') : '员工身份'
}

export function identityBadgeText({ tenantName, siteName, roles, jwtRole = '', siteRoles, fnRoles, isStaff = false } = {}) {
  const roleText = roles
    ? roleBadgeTextFromRoles(roles, isStaff)
    : roleBadgeTextFromIdentity({ jwtRole, siteRoles, fnRoles, isStaff })
  return [formatOrgIdentity(tenantName, siteName), roleText].filter(Boolean).join(' · ')
}

// 徽标可见性（#2502 D6）：角色非空且非顾客/访客 —— 与 weapp `isStaff`、后端
// GetBusinessRole 一致。H5 的 `isStaffRole` 以 `oid`/`tid` 非空判定员工，遇到
// 遗留「USER + 组织声明」token 会把组织名当员工身份展示（#2502 R13），因此徽标
// 单独使用本谓词，不改动金刚区/BottomNav 的既有判定（D7）。
export function isStaffBadgeVisible(role) {
  return !!role && role !== 'USER' && role !== 'GUEST'
}
