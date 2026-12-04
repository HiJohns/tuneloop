// #2998：PC 端「员工身份」唯一判据。镜像后端 middleware.IsStaffContext
// （backend/middleware/iam.go:682-688）与 mobile src/utils/role.js::isStaffRole：
// staff = oid/tid 非空 OR role 非空且非 USER/GUEST。
// 不读 user_business_role（#2686 的业务角色是另一条口径）。
export function parseJwtPayload(token) {
  if (typeof token !== 'string' || token.split('.').length < 2) return null
  try { return JSON.parse(atob(token.split('.')[1])) } catch { return null }
}

export function isStaffRole(token) {
  const claims = parseJwtPayload(token)
  if (!claims) return false
  const hasOrg = !!(claims.oid && claims.oid !== '')
  const hasTenant = !!(claims.tid && claims.tid !== '')
  const hasStaffRole = !!claims.role && claims.role !== 'USER' && claims.role !== 'GUEST'
  return hasOrg || hasTenant || hasStaffRole
}
