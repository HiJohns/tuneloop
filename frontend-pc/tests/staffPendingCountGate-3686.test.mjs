// #3686：人员管理 pending-count 角色门控的静态接线与角色真值表测试。
//
// frontend-pc 无组件测试运行器；真实 DOM 渲染/调用次数证据由 scripts/verify-3686-pc.mjs
//（esbuild + headless Chromium）承担。本文件锁定：
//   1. `canManageInvitesOnStaffPage` 角色真值表（仅 merchant_admin 为真）；
//   2. `StaffManagement.jsx` 两处 pendingCount 调用均位于同一 effect 的
//      `canManageInvites` 守卫之后，且依赖数组含 `location` / `canManageInvites`；
//   3. 非商户管理员分支重置两个 pending state；
//   4. 旧无门控形态 snippet 负例可被同一守卫判定函数判红。
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'

import { canManageInvitesOnStaffPage } from '../src/utils/staffMembersView.js'

const here = dirname(fileURLToPath(import.meta.url))
const STAFF_PATH = join(here, '../src/pages/StaffManagement.jsx')
const STAFF = readFileSync(STAFF_PATH, 'utf8')

const CALL_INVITES = 'invitesApi.pendingCount()'
const CALL_TRANSFER = 'transferApi.pendingCount()'

function count(haystack, needle) {
  return haystack.split(needle).length - 1
}

function matchClosingBrace(source, openIndex) {
  let depth = 0
  for (let i = openIndex; i < source.length; i += 1) {
    const ch = source[i]
    if (ch === '{') depth += 1
    else if (ch === '}') {
      depth -= 1
      if (depth === 0) return i
    }
  }
  return -1
}

// 定位包含指定 pendingCount 调用的 effect 块（含依赖数组）。
function extractEffectBlock(source, callNeedle) {
  const callIndex = source.indexOf(callNeedle)
  if (callIndex < 0) return null
  const head = source.lastIndexOf('useEffect(', callIndex)
  if (head < 0) return null
  const bodyOpen = source.indexOf('{', head)
  if (bodyOpen < 0) return null
  const bodyClose = matchClosingBrace(source, bodyOpen)
  if (bodyClose < 0) return null
  const depsOpen = source.indexOf('[', bodyClose)
  if (depsOpen < 0) return null
  const depsClose = source.indexOf(']', depsOpen)
  if (depsClose < 0) return null
  const between = source.slice(bodyClose + 1, depsOpen)
  if (!/^\s*,\s*$/.test(between)) return null
  return {
    start: head,
    end: depsClose + 1,
    body: source.slice(bodyOpen + 1, bodyClose),
    depsRaw: source.slice(depsOpen + 1, depsClose),
    text: source.slice(head, depsClose + 1),
  }
}

// 判定 effect 块是否满足 #3686 门控契约（返回布尔；负例使用同一函数）。
function isGuardedPendingEffect(block) {
  if (!block) return false
  const guard = block.body.indexOf('if (!canManageInvites)')
  if (guard < 0) return false
  const invitesAt = block.body.indexOf(CALL_INVITES)
  const transferAt = block.body.indexOf(CALL_TRANSFER)
  if (invitesAt < 0 || transferAt < 0) return false
  if (invitesAt < guard || transferAt < guard) return false
  const guardBlock = block.body.slice(guard, Math.min(invitesAt, transferAt))
  if (!guardBlock.includes('setInvitePending(0)')) return false
  if (!guardBlock.includes('setTransferPending(0)')) return false
  if (!guardBlock.includes('return')) return false
  const deps = block.depsRaw.split(',').map((s) => s.trim()).filter(Boolean)
  return deps.includes('location') && deps.includes('canManageInvites')
}

test('角色真值表：仅 merchant_admin 允许商户审批计数请求', () => {
  const gates = {
    GATE_SITE_ADMIN: canManageInvitesOnStaffPage('site_admin') ? 1 : 0,
    GATE_SITE_MEMBER: canManageInvitesOnStaffPage('site_member') ? 1 : 0,
    GATE_MERCHANT_ADMIN: canManageInvitesOnStaffPage('merchant_admin') ? 1 : 0,
    GATE_SYSTEM_ADMIN: canManageInvitesOnStaffPage('system_admin') ? 1 : 0,
    GATE_PLATFORM_STAFF: canManageInvitesOnStaffPage('platform_staff') ? 1 : 0,
    GATE_EMPTY: canManageInvitesOnStaffPage('') ? 1 : 0,
  }
  assert.equal(gates.GATE_SITE_ADMIN, 0, 'site_admin 不得请求商户审批计数')
  assert.equal(gates.GATE_SITE_MEMBER, 0, 'site_member 不得请求商户审批计数')
  assert.equal(gates.GATE_SYSTEM_ADMIN, 0, 'system_admin 为平台只读，不得请求')
  assert.equal(gates.GATE_PLATFORM_STAFF, 0, 'platform_staff 为平台只读，不得请求')
  assert.equal(gates.GATE_EMPTY, 0, '空/未知角色不得请求')
  assert.equal(gates.GATE_MERCHANT_ADMIN, 1, 'merchant_admin 必须请求商户审批计数')

  for (const key of [
    'GATE_SITE_ADMIN',
    'GATE_SITE_MEMBER',
    'GATE_MERCHANT_ADMIN',
    'GATE_SYSTEM_ADMIN',
    'GATE_PLATFORM_STAFF',
  ]) {
    console.log(`${key}=${gates[key]}`)
  }
})

test('StaffManagement 两处 pendingCount 调用同一 effect 且位于 canManageInvites 守卫之后', () => {
  assert.equal(count(STAFF, CALL_INVITES), 1, 'invitesApi.pendingCount() 应恰有 1 处调用')
  assert.equal(count(STAFF, CALL_TRANSFER), 1, 'transferApi.pendingCount() 应恰有 1 处调用')

  const pendingTotal = count(STAFF, CALL_INVITES) + count(STAFF, CALL_TRANSFER)
  const invitesBlock = extractEffectBlock(STAFF, CALL_INVITES)
  const transferBlock = extractEffectBlock(STAFF, CALL_TRANSFER)
  assert.ok(invitesBlock, '应能定位包含 invitesApi.pendingCount() 的 useEffect 块')
  assert.ok(transferBlock, '应能定位包含 transferApi.pendingCount() 的 useEffect 块')
  assert.equal(invitesBlock.start, transferBlock.start, '两个 pendingCount 必须在同一 effect 内')
  assert.equal(invitesBlock.end, transferBlock.end, '两个 pendingCount 必须在同一 effect 内')

  const guarded = isGuardedPendingEffect(invitesBlock) ? 1 : 0
  const guardedTotal = guarded + (isGuardedPendingEffect(transferBlock) ? 1 : 0)
  assert.equal(guarded, 1, 'effect 必须首有 if (!canManageInvites) 守卫并含重置与 return')
  assert.equal(guardedTotal, 2, '两处 pendingCount 都必须位于守卫之后')

  const depsOk = (invitesBlock.depsRaw.includes('location')
    && invitesBlock.depsRaw.includes('canManageInvites')) ? 1 : 0
  assert.equal(depsOk, 1, 'effect 依赖数组必须含 location 与 canManageInvites')
  assert.ok(
    /if \(!canManageInvites\)\s*\{[\s\S]*setInvitePending\(0\)[\s\S]*setTransferPending\(0\)[\s\S]*return/.test(invitesBlock.body),
    '非商户管理员分支必须重置两个 pending state 后 return',
  )

  // 确认门控声明唯一且位于顶层派生（不是第二份重复声明）。
  const declCount = STAFF.split('\n').filter((line) => /^\s*const canManageInvites = /.test(line)).length
  assert.equal(declCount, 1, 'canManageInvites 只允许一处派生声明')
  assert.ok(
    STAFF.includes('const canManageInvites = siteEntries.canManageInvites && canManageInvitesOnStaffPage(effectiveBusinessRole)'),
    'canManageInvites 必须复用 siteEntries + canManageInvitesOnStaffPage(effectiveBusinessRole)',
  )

  console.log(`STATIC_PENDING_TOTAL=${pendingTotal}`)
  console.log(`STATIC_GUARDED_TOTAL=${guardedTotal}`)
  console.log(`STATIC_EFFECT_DEPS_OK=${depsOk}`)
})

test('负例：旧无门控 effect snippet 必须被同一守卫判定函数判红', () => {
  const oldSource = `
  useEffect(() => {
    fetchStaffList()
    fetchSiteTree()
    invitesApi.pendingCount().then(res => {
      if (res.code === 20000) setInvitePending(res.data?.count || 0)
    }).catch(() => {})
    transferApi.pendingCount().then(res => {
      if (res.code === 20000) setTransferPending(res.data?.count || 0)
    }).catch(() => {})
  }, [location])
  `
  const oldBlock = extractEffectBlock(oldSource, CALL_INVITES)
  assert.ok(oldBlock, '负例 snippet 应能被解析为 effect 块')
  const oldGuarded = isGuardedPendingEffect(oldBlock)
  assert.equal(oldGuarded, false, '旧无门控形态不得通过守卫判定')
  const red = oldGuarded === false ? 1 : 0
  console.log(`STATIC_NEGATIVE_OLD_GATE_RED=${red}`)
})
