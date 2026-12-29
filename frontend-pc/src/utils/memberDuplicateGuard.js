// #3809：成员「新建用户」表单的重复账号提交门禁（纯函数唯一判定）。
//
// `GET /api/users/check` 命中已注册账号后，组件只做了标红提示；本模块把
// 「是否已注册重复」与「提交应走哪个分支」收敛为纯函数，供商户「添加管理员」
// 与网点「添加成员」两个弹窗共用，避免提示与提交门禁再次分叉。

const hasOwnTrue = (obj, key) => Object.prototype.hasOwnProperty.call(obj, key) && obj[key] === true

/**
 * 严格判定 duplicates 是否命中已注册账号。
 * 仅接受布尔 true（`duplicates.username === true` 等）；非对象、null、
 * 字符串 'true'、数字 1 等脏值一律视为未命中。
 */
export function hasRegisteredDuplicate(duplicates = {}) {
  if (!duplicates || typeof duplicates !== 'object' || Array.isArray(duplicates)) return false
  return hasOwnTrue(duplicates, 'username')
    || hasOwnTrue(duplicates, 'email')
    || hasOwnTrue(duplicates, 'phone')
}

const trimmed = (value) => String(value ?? '').trim()

/**
 * 派生新建/绑定表单的提交动作（唯一优先级）：
 *   1. formMode === 'existing' → existingUser ? 'existing' : 'invalid'
 *   2. 重复命中（hasDuplicate 或 duplicates 判定为真）→ 'blocked-duplicate'
 *   3. 新建字段校验通过 → 'new'
 *   4. 其他 → 'invalid'
 */
export function resolveMemberFormSubmit({
  formMode,
  hasDuplicate,
  duplicates,
  existingUser,
  username,
  name,
  email,
  phone,
  autoGenerate,
  passwordDraft,
} = {}) {
  if (formMode === 'existing') {
    return existingUser ? 'existing' : 'invalid'
  }
  if (hasDuplicate === true || hasRegisteredDuplicate(duplicates)) {
    return 'blocked-duplicate'
  }
  const hasPasswordInput = !!autoGenerate || trimmed(passwordDraft) !== ''
  const fieldsValid = trimmed(username) !== ''
    && trimmed(name) !== ''
    && trimmed(phone) !== ''
    && (trimmed(email) !== '' || hasPasswordInput)
  return fieldsValid ? 'new' : 'invalid'
}
