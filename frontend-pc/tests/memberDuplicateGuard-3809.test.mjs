// #3809 R1：成员新建用户表单重复账号提交门禁（纯函数单测，Node 22 `node --test`）。
//
// 断言：
//   * duplicates 任一字段为布尔 true → resolveMemberFormSubmit 返回 blocked-duplicate；
//   * existing + existingUser → existing；existing 缺 user → invalid；
//   * 无重复且新建字段完整 → new；缺字段 → invalid；
//   * 脏值（字符串 'true' / null / undefined / 数组）不误判为已注册；
//   * 旧实现（忽略 hasDuplicate，只看字段非空）合成函数对同样输入返回可提交被断言判红。
//
// 输出 token（唯一源：docs/evidence/3809/plan.md Evidence Contract）：
//   GUARD_DUPLICATE_BLOCKS_NEW=1 GUARD_EXISTING_ALLOWED=1 GUARD_NO_DUPLICATE_VALID=1
//   GUARD_MISSING_FIELDS_BLOCKED=1 GUARD_NAIVE_OLD_FORM_RED=1
import test from 'node:test'
import assert from 'node:assert/strict'

import {
  hasRegisteredDuplicate,
  resolveMemberFormSubmit,
} from '../src/utils/memberDuplicateGuard.js'

const bit = (v) => (v ? '1' : '0')

const fullNewFields = {
  username: 'linwx1978',
  name: '林',
  email: 'linwx1978@163.com',
  phone: '13800000000',
  autoGenerate: true,
  passwordDraft: '',
}

// 修前形态：只看字段非空与密码输入，完全忽略 hasDuplicate（红绿对照）。
const naiveOldFormAction = ({ formMode, existingUser, username, name, email, phone, autoGenerate, passwordDraft } = {}) => {
  if (formMode === 'existing') return existingUser ? 'existing' : 'invalid'
  const hasPasswordInput = autoGenerate || !!passwordDraft
  const valid = !!String(username || '').trim() && !!String(name || '').trim()
    && !!String(phone || '').trim() && (!!String(email || '').trim() || hasPasswordInput)
  return valid ? 'new' : 'invalid'
}

test('hasRegisteredDuplicate 只认布尔 true', () => {
  assert.equal(hasRegisteredDuplicate({ email: true }), true)
  assert.equal(hasRegisteredDuplicate({ username: true }), true)
  assert.equal(hasRegisteredDuplicate({ phone: true }), true)
  assert.equal(hasRegisteredDuplicate({}), false)
  assert.equal(hasRegisteredDuplicate({ username: 'true' }), false)
  assert.equal(hasRegisteredDuplicate({ username: 1 }), false)
  assert.equal(hasRegisteredDuplicate(null), false)
  assert.equal(hasRegisteredDuplicate(undefined), false)
  assert.equal(hasRegisteredDuplicate([]), false)
})

test('重复命中必须阻断新建提交', () => {
  for (const duplicates of [{ email: true }, { username: true }, { phone: true }]) {
    const action = resolveMemberFormSubmit({
      formMode: 'new',
      hasDuplicate: hasRegisteredDuplicate(duplicates),
      duplicates,
      ...fullNewFields,
    })
    assert.equal(action, 'blocked-duplicate', `duplicates=${JSON.stringify(duplicates)} 必须阻断`)
  }
  const action = resolveMemberFormSubmit({ formMode: 'new', hasDuplicate: true, ...fullNewFields })
  assert.equal(action, 'blocked-duplicate')
  console.log(`GUARD_DUPLICATE_BLOCKS_NEW=${bit(action === 'blocked-duplicate')}`)
})

test('existing 分支保留（有 existingUser 放行，缺失 invalid）', () => {
  const allowed = resolveMemberFormSubmit({
    formMode: 'existing',
    existingUser: { id: 'u-ext', same_tenant: false },
    hasDuplicate: true,
  })
  const missing = resolveMemberFormSubmit({ formMode: 'existing', existingUser: null, hasDuplicate: false })
  assert.equal(allowed, 'existing')
  assert.equal(missing, 'invalid')
  console.log(`GUARD_EXISTING_ALLOWED=${bit(allowed === 'existing')}`)
})

test('无重复且新建字段完整 → new', () => {
  const action = resolveMemberFormSubmit({
    formMode: 'new',
    hasDuplicate: false,
    duplicates: {},
    ...fullNewFields,
  })
  assert.equal(action, 'new')
  console.log(`GUARD_NO_DUPLICATE_VALID=${bit(action === 'new')}`)
})

test('缺字段 / 缺密码通道 / 脏值不被误判', () => {
  const missingName = resolveMemberFormSubmit({
    formMode: 'new',
    hasDuplicate: false,
    duplicates: { username: 'true' },
    username: 'linwx1978',
    name: '',
    email: 'linwx1978@163.com',
    phone: '13800000000',
    autoGenerate: true,
    passwordDraft: '',
  })
  const noPasswordChannel = resolveMemberFormSubmit({
    formMode: 'new',
    hasDuplicate: false,
    duplicates: {},
    username: 'linwx1978',
    name: '林',
    email: '',
    phone: '13800000000',
    autoGenerate: false,
    passwordDraft: '',
  })
  const dirtyBlocked = resolveMemberFormSubmit({
    formMode: 'new',
    hasDuplicate: hasRegisteredDuplicate({ username: 'true' }),
    duplicates: { username: 'true' },
    ...fullNewFields,
  })
  assert.equal(missingName, 'invalid')
  assert.equal(noPasswordChannel, 'invalid')
  assert.equal(dirtyBlocked, 'new')
  const blocked = missingName === 'invalid' && noPasswordChannel === 'invalid' && dirtyBlocked === 'new'
  console.log(`GUARD_MISSING_FIELDS_BLOCKED=${bit(blocked)}`)
})

test('旧实现（忽略 hasDuplicate）对同一输入返回 new 被红绿断言判红', () => {
  const input = {
    formMode: 'new',
    hasDuplicate: true,
    duplicates: { email: true },
    ...fullNewFields,
  }
  const guarded = resolveMemberFormSubmit(input)
  const naive = naiveOldFormAction(input)
  assert.equal(guarded, 'blocked-duplicate')
  assert.equal(naive, 'new')
  const caught = guarded !== naive && naive === 'new' && guarded === 'blocked-duplicate'
  console.log(`GUARD_NAIVE_OLD_FORM_RED=${bit(caught)}`)
})
