// #3492 R2：/staff 人员管理入口收口 + 申请/邀请管理默认待审批的静态接线断言。
//
// frontend-pc 无组件测试运行器；真实 DOM 渲染/交互证据由 scripts/verify-3492-ui.mjs
//（esbuild + headless Chromium）承担。本文件只锁源码结构/单一文案源，并包含
// 旧源码负例对照（首个 fix(issue-3492) 提交的父提交中的 StaffManagement 必须可被识别为
// 「申请加入」+「网点成员管理」两个入口，证明新断言能区分旧实现）。
//
// 输出 token（供 scripts/verify-3492.sh r2 断言）：
//   STATIC_STAFF_OLD_APPLY_ENTRY=0 STATIC_STAFF_SINGLE_ADD_BUTTON=1
//   STATIC_STAFF_MANAGE_BUTTON=1 STATIC_STAFF_EMBED_HIDE_ADD=1
//   STATIC_STAFF_ADD_MODAL_COUNT=1 STATIC_STAFF_MERCHANT_INVITE_ENTRY=1
//   STATIC_STAFF_SITE_ADMIN_INVITE_ENTRY=0 STATIC_INVITE_DEFAULT_PENDING=1
//   STATIC_INVITE_TITLE=1 STATIC_MODAL_GUIDE_IMPORT=1
//   STATIC_MODAL_SINGLE_TITLE=1 STATIC_MODAL_OLD_APPLY_TITLE=0
//   REDGREEN_OLD_TWO_ENTRIES=1
import test from 'node:test'
import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'

import { resolveSiteMemberEntries } from '../src/utils/siteMemberEntry.js'

const here = dirname(fileURLToPath(import.meta.url))
const ROOT = join(here, '../..')
const read = (rel) => readFileSync(join(here, rel), 'utf8')
const STAFF = read('../src/pages/StaffManagement.jsx')
const INVITE = read('../src/pages/InviteManagement.jsx')
const MODAL = read('../src/components/SiteMemberApplyModal.jsx')

const count = (haystack, needle) => haystack.split(needle).length - 1

test('StaffManagement 只有唯一添加入口，无旧申请加入入口与内层添加按钮', () => {
  const oldApply = count(STAFF, '申请加入')
  assert.equal(oldApply, 0, `StaffManagement 不应再出现旧「申请加入」入口（实际 ${oldApply}）`)

  const addLabel = count(STAFF, '{ADD_MEMBER_LABEL}')
  assert.equal(addLabel, 1, `StaffManagement 应恰有 1 个「添加成员」按钮（实际 ${addLabel}）`)

  const manageLabel = count(STAFF, '{SITE_MEMBER_MANAGE_LABEL}')
  assert.equal(manageLabel, 1, `StaffManagement 应恰有 1 个「网点成员管理」按钮（实际 ${manageLabel}）`)

  const hideAdd = STAFF.includes('showAddButton={false}') ? 1 : 0
  assert.equal(hideAdd, 1, '内嵌 SiteMemberManagement 必须传 showAddButton={false}')

  const addModalCount = count(STAFF, '<SiteMemberApplyModal')
  assert.equal(addModalCount, 1, `页面级唯一添加弹窗（实际 ${addModalCount}）`)

  const merchantInvite = STAFF.includes('siteEntries.canManageInvites') && count(STAFF, '{INVITE_MANAGE_LABEL}') === 1 ? 1 : 0
  assert.equal(merchantInvite, 1, '商户管理员/系统管理员入口必须由 canManageInvites 门控且文案为申请/邀请管理')

  const siteAdminInvite = resolveSiteMemberEntries('site_admin').canManageInvites ? 1 : 0
  assert.equal(siteAdminInvite, 0, 'site_admin 不得出现「申请/邀请管理」入口')

  console.log(`STATIC_STAFF_OLD_APPLY_ENTRY=${oldApply}`)
  console.log(`STATIC_STAFF_SINGLE_ADD_BUTTON=${addLabel}`)
  console.log(`STATIC_STAFF_MANAGE_BUTTON=${manageLabel}`)
  console.log(`STATIC_STAFF_EMBED_HIDE_ADD=${hideAdd}`)
  console.log(`STATIC_STAFF_ADD_MODAL_COUNT=${addModalCount}`)
  console.log(`STATIC_STAFF_MERCHANT_INVITE_ENTRY=${merchantInvite}`)
  console.log(`STATIC_STAFF_SITE_ADMIN_INVITE_ENTRY=${siteAdminInvite}`)
})

test('InviteManagement 标题为申请/邀请管理，默认筛选待审批', () => {
  const defaultPending = INVITE.includes("useState('pending_approval')") ? 1 : 0
  assert.equal(defaultPending, 1, "InviteManagement 初始 status 必须是 'pending_approval'")

  const title = INVITE.includes('title={INVITE_MANAGE_LABEL}') && INVITE.includes('INVITE_MANAGE_LABEL') ? 1 : 0
  assert.equal(title, 1, 'InviteManagement 标题必须使用 INVITE_MANAGE_LABEL（申请/邀请管理）')

  console.log(`STATIC_INVITE_DEFAULT_PENDING=${defaultPending}`)
  console.log(`STATIC_INVITE_TITLE=${title}`)
})

test('SiteMemberApplyModal 使用唯一指南常量与单一标题', () => {
  const guideImport = MODAL.includes("import { ADD_MEMBER_LABEL, APPROVAL_GUIDE } from '../utils/siteMemberEntry'") ? 1 : 0
  assert.equal(guideImport, 1, '弹窗必须从 utils/siteMemberEntry 引入唯一指南常量')

  const singleTitle = count(MODAL, 'title={ADD_MEMBER_LABEL}') === 1 ? 1 : 0
  assert.equal(singleTitle, 1, '弹窗标题必须是唯一的「添加成员」')

  const oldTitle = /title\s*=\s*["'{][^\n]*申请加入/.test(MODAL) ? 1 : 0
  assert.equal(oldTitle, 0, '弹窗标题不得仍是旧「申请加入」')

  console.log(`STATIC_MODAL_GUIDE_IMPORT=${guideImport}`)
  console.log(`STATIC_MODAL_SINGLE_TITLE=${singleTitle}`)
  console.log(`STATIC_MODAL_OLD_APPLY_TITLE=${oldTitle}`)
})

const resolveOldSourceRef = () => {
  if (process.env.OLD_SOURCE_REF) return process.env.OLD_SOURCE_REF
  try {
    const out = execFileSync('git', ['log', '--format=%H', '--grep=^fix(issue-3492)'], {
      cwd: ROOT,
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'pipe'],
    })
    const commits = out.trim().split(/\r?\n/).filter(Boolean)
    // git log 默认新→旧；最早一条即首个 fix commit。
    if (commits.length > 0) return `${commits[commits.length - 1]}^`
  } catch {
    // ignore and fall back below
  }
  const ref = process.env.FIX_REF || 'HEAD'
  return `${ref}^`
}

test('旧源码负例对照：首个 fix commit 父提交的 StaffManagement 同时存在申请加入与网点成员管理', () => {
  const ref = resolveOldSourceRef()
  let oldSrc = ''
  try {
    oldSrc = execFileSync('git', ['show', `${ref}:frontend-pc/src/pages/StaffManagement.jsx`], {
      cwd: ROOT,
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'pipe'],
    })
  } catch (err) {
    assert.fail(`无法读取旧源码 ${ref}:frontend-pc/src/pages/StaffManagement.jsx: ${err.message}`)
  }
  const oldTwoEntries = oldSrc.includes('网点成员管理')
    && oldSrc.includes('申请加入')
    && oldSrc.includes('siteEntries.canApplyJoin')
  assert.equal(oldTwoEntries, true, '旧源码应同时存在「网点成员管理」「申请加入」两个入口（负例对照）')
  console.log(`REDGREEN_OLD_TWO_ENTRIES=${oldTwoEntries ? 1 : 0}`)
})
