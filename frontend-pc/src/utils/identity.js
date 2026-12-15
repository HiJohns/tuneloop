// #3157：PC 顶栏身份文案的单一 owner（纯函数，无 DOM）。
//
// 口径（docs/spec/ui/ui.md §三「右上角用户信息」/ §2.5a 身份徽标）：
//   员工上下文 → `姓名 · 商户名 · 网点名 · 身份标签`
//   任一组织段缺失 → 自动省略；无组织上下文 → `姓名 · 身份标签`
//   分隔符固定 ` · `，禁止前导/尾随分隔符。
//
// 组织名只能来自调用方传入的 `GET /api/users/me` 字段（tenant_name / site_name）；
// 禁止在页面里根据 `tid` / `oid` 本地拼接或猜测，也不在本模块复制角色映射。

import { businessRoleLabel } from './businessRole.js'

export const IDENTITY_SEPARATOR = ' · '

function clean(value) {
  return String(value || '').trim()
}

/**
 * 构建顶栏身份文案。
 * @param {object} [identity]
 * @param {unknown} [identity.name] 展示名（JWT / localStorage）
 * @param {unknown} [identity.email] 姓名缺失时的回退展示名
 * @param {unknown} [identity.tenantName] `/users/me` 的 `tenant_name`
 * @param {unknown} [identity.siteName] `/users/me` 的 `site_name`
 * @param {unknown} [identity.businessRole] `/users/me` 的 `business_role`
 * @returns {string}
 */
export function buildTopbarIdentity({ name, email, tenantName, siteName, businessRole } = {}) {
  const displayName = clean(name) || clean(email)
  const orgTenant = clean(tenantName)
  const orgSite = clean(siteName)
  const roleLabel = businessRoleLabel(businessRole)
  return [displayName, orgTenant, orgSite, roleLabel].filter(Boolean).join(IDENTITY_SEPARATOR)
}
