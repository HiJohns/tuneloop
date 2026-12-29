// #3809 R2：两个成员弹窗的重复账号提交门禁接线守卫（源码结构断言，无 UI 行为声称）。
//
// 真实 DOM 行为由 R3（scripts/verify-3809.sh r3）承担；本文件只钉死：
//   * 两组件均接入共享 helper（hasRegisteredDuplicate / resolveMemberFormSubmit）；
//   * hasDuplicate 由 hasRegisteredDuplicate(duplicates) 派生，无裸 `duplicates.username ||`；
//   * isFormValid 使用 resolveMemberFormSubmit；
//   * handleSubmit 的 blocked-duplicate 早退位于 new_users POST 之前；
//   * 跨租户邀请身份（InviteKindSelect / buildMerchantInvitePayload）与同租户 user_ids 保留；
//   * 3 组变异（删守卫 / 守卫移到 POST 后 / 旧形态裸 ||）均被同一判定捕获。
//
// 输出 token（唯一源：docs/evidence/3809/plan.md Evidence Contract）：
//   WIRING_HELPER_IMPORTED=1 WIRING_VALIDITY_USES_GUARD=1
//   WIRING_SUBMIT_GUARD_BEFORE_NEW_USERS_POST=1 WIRING_INVITE_KIND_RETAINED=1
//   WIRING_SITE_MODAL_GUARD=1 WIRING_MUTATION_NEGATIVE_CAUGHT=1
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'

const here = dirname(fileURLToPath(import.meta.url))
const MERCHANT = readFileSync(join(here, '../src/components/MerchantMemberManagement.jsx'), 'utf8')
const SITE = readFileSync(join(here, '../src/components/SiteMemberApplyModal.jsx'), 'utf8')
const HELPER = readFileSync(join(here, '../src/utils/memberDuplicateGuard.js'), 'utf8')

const bit = (v) => (v ? '1' : '0')

function handleBlockOf(src) {
  const start = src.indexOf('const handleSubmit = async () => {')
  if (start === -1) return ''
  const end = src.indexOf('\n  };', start)
  return end === -1 ? src.slice(start) : src.slice(start, end)
}

function inspect(src) {
  const importOk = src.includes("from '../utils/memberDuplicateGuard'")
    && src.includes('hasRegisteredDuplicate')
    && src.includes('resolveMemberFormSubmit')
  const hasDupOk = src.includes('const hasDuplicate = hasRegisteredDuplicate(duplicates)')
  const bareOr = /duplicates\.username\s*\|\|/.test(src)
  const validityBlock = (() => {
    const start = src.indexOf('const isFormValid = () => {')
    if (start === -1) return ''
    const end = src.indexOf('\n  };', start)
    return end === -1 ? src.slice(start) : src.slice(start, end)
  })()
  const validityOk = validityBlock.includes('resolveMemberFormSubmit(')
  const handleBlock = handleBlockOf(src)
  const guardAt = handleBlock.indexOf("submitAction === 'blocked-duplicate'")
  const postAt = handleBlock.indexOf('new_users:')
  const submitGuardOk = guardAt !== -1 && postAt !== -1 && guardAt < postAt
  return { importOk, hasDupOk, bareOr, validityOk, submitGuardOk }
}

test('共享 helper 导出两个判定函数', () => {
  assert.equal(HELPER.includes('export function hasRegisteredDuplicate'), true)
  assert.equal(HELPER.includes('export function resolveMemberFormSubmit'), true)
  const ok = inspect(MERCHANT).importOk && inspect(SITE).importOk
  console.log(`WIRING_HELPER_IMPORTED=${bit(ok)}`)
})

test('两组件 isFormValid 使用 resolveMemberFormSubmit 且无裸 duplicates ||', () => {
  const m = inspect(MERCHANT)
  const s = inspect(SITE)
  assert.equal(m.validityOk, true, 'MerchantMemberManagement.isFormValid 必须使用 resolveMemberFormSubmit')
  assert.equal(s.validityOk, true, 'SiteMemberApplyModal.isFormValid 必须使用 resolveMemberFormSubmit')
  assert.equal(m.bareOr, false, '不得保留旧裸 || 派生')
  assert.equal(s.bareOr, false, '不得保留旧裸 || 派生')
  assert.equal(m.hasDupOk && s.hasDupOk, true)
  console.log(`WIRING_VALIDITY_USES_GUARD=${bit(m.validityOk && s.validityOk && m.hasDupOk && s.hasDupOk)}`)
})

test('handleSubmit 的 blocked-duplicate 早退位于 new_users POST 之前', () => {
  const m = inspect(MERCHANT)
  const s = inspect(SITE)
  assert.equal(m.submitGuardOk, true, '商户组件守卫必须早于 new_users 提交')
  assert.equal(s.submitGuardOk, true, '网点组件守卫必须早于 new_users 提交')
  console.log(`WIRING_SUBMIT_GUARD_BEFORE_NEW_USERS_POST=${bit(m.submitGuardOk && s.submitGuardOk)}`)
})

test('跨租户邀请身份与同租户 user_ids 分支保留', () => {
  const kind = MERCHANT.includes('<InviteKindSelect')
    && MERCHANT.includes('buildMerchantInvitePayload(')
    && MERCHANT.includes("existingUser.same_tenant === false")
  const sameTenant = MERCHANT.includes('user_ids: [{ user_id: existingUser.id, role: selectedRole }]')
  assert.equal(kind, true, 'InviteKindSelect / buildMerchantInvitePayload 不得丢失')
  assert.equal(sameTenant, true, '同租户 user_ids 绑定分支不得丢失')
  console.log(`WIRING_INVITE_KIND_RETAINED=${bit(kind && sameTenant)}`)
})

test('网点弹窗同样接入守卫', () => {
  const s = inspect(SITE)
  const siteOk = s.importOk && s.hasDupOk && s.validityOk && s.submitGuardOk && !s.bareOr
  assert.equal(siteOk, true, 'SiteMemberApplyModal 必须接入同一 helper 与早退守卫')
  console.log(`WIRING_SITE_MODAL_GUARD=${bit(siteOk)}`)
})

test('变异负例：删守卫 / 移到 POST 后 / 旧形态裸 || 均被捕获', () => {
  const guardRe = /    if \(submitAction === 'blocked-duplicate'\) \{[\s\S]*?\n    \}\n/
  assert.equal(guardRe.test(MERCHANT), true, '基准源码应能匹配守卫块')

  const removed = MERCHANT.replace(guardRe, '')
  const moved = removed.replace(
    'new_users: [newUser],',
    "new_users: [newUser],\n          check: submitAction === 'blocked-duplicate',",
  )
  const oldForm = MERCHANT.replace(
    'const hasDuplicate = hasRegisteredDuplicate(duplicates);',
    'const hasDuplicate = duplicates.username || duplicates.email || duplicates.phone;',
  )

  const caughtRemoved = !inspect(removed).submitGuardOk
  const caughtMoved = !inspect(moved).submitGuardOk && inspect(moved).submitGuardOk === false
  const caughtOld = inspect(oldForm).bareOr === true && inspect(oldForm).hasDupOk === false
  assert.equal(caughtRemoved, true, '删守卫变异必须判红')
  assert.equal(caughtMoved, true, '守卫移到 POST 之后必须判红')
  assert.equal(caughtOld, true, '旧形态裸 || 必须判红')
  console.log(`WIRING_MUTATION_NEGATIVE_CAUGHT=${bit(caughtRemoved && caughtMoved && caughtOld)}`)
})
