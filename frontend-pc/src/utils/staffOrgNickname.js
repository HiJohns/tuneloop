// #3301: 人员管理编辑页「组织昵称（本商户）」回显与 payload 变化判定（纯函数）。
// 语义：组织昵称是用户 × 租户属性（只影响本商户），留空显示个人姓名；
// 管理员只改其它字段时不得提交 org_nickname（避免误清空既有昵称）。
export const ORG_NICKNAME_MAX = 64

export function initialOrgNickname(user = {}) {
  return typeof user?.org_nickname === 'string' ? user.org_nickname : ''
}

export function buildOrgNicknameUpdate(values = {}, user = {}) {
  const original = initialOrgNickname(user)
  if (!values || !Object.prototype.hasOwnProperty.call(values, 'org_nickname') || values.org_nickname == null) {
    return { changed: false, value: original }
  }
  const value = String(values.org_nickname).trim()
  if (value === original.trim()) {
    return { changed: false, value: original }
  }
  return { changed: true, value }
}
