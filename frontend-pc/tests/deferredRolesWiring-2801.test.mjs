// #2801 R2：接线守卫（结构断言）——两组件「绑定既有账号」成功分支消费顺延提示。
//
// 为什么是结构断言而不是渲染：frontend-pc 无组件测试运行器（无 vitest/jsdom/
// @testing-library，#2801 D6 Architect/Owner 豁免）；真实浏览器回评由 PASS 时的
// `[Ops-Followup of #2801]` 承担。本守卫锁住：
//   1. 每个组件恰 1 处 `pendingActivationNotice(response.data)`，且位于
//      `formMode === 'existing'` 分支内、紧邻 `message.info(`；
//   2. 两个 .jsx 内不得出现 `deferred_roles` 字面量（单源约束 D2）；
//   3. `new_users` 分支（else 起始之后）不得出现该调用（D4 不可达代码）；
//   4. 既有 `role_errors → message.warning` 语义保持不变。
//
// 输出 token（供 scripts/verify-2801.sh r2 断言）：
//   SITE_EXISTING_CONSUMES=1 MERCHANT_EXISTING_CONSUMES=1 CALLSITE_COUNT_SITE=1
//   CALLSITE_COUNT_MERCHANT=1 DEFERRED_LITERAL_OUTSIDE_UTIL=0
//   NEW_USERS_BRANCH_UNTOUCHED=1 ROLE_ERRORS_WARNING_KEPT=1
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'

const here = dirname(fileURLToPath(import.meta.url))
// #3492：网点成员添加表单迁入唯一弹窗 SiteMemberApplyModal，读取路径随迁，
// 顺延提示消费语义（existing 分支内 message.info）不变。
const SITE = readFileSync(join(here, '../src/components/SiteMemberApplyModal.jsx'), 'utf8')
const MERCHANT = readFileSync(join(here, '../src/components/MerchantMemberManagement.jsx'), 'utf8')

const CALL = 'pendingActivationNotice(response.data)'
const EXISTING_ANCHOR = "formMode === 'existing'"

function countOccurrences(haystack, needle) {
  return haystack.split(needle).length - 1
}

// existingBranchOf 截取 `formMode === 'existing'` 到其后第一个同级 `} else {` 之间的片段。
function existingBranchOf(src, label) {
  const anchor = src.indexOf(EXISTING_ANCHOR)
  assert.notEqual(anchor, -1, `${label}: 缺少 existing 分支锚点`)
  const elseAt = src.indexOf('\n      } else {', anchor)
  assert.notEqual(elseAt, -1, `${label}: existing 分支后必须有 else（新建用户分支）`)
  return { branch: src.slice(anchor, elseAt), elseAt }
}

function assertConsumes(src, label, tokens) {
  const { branch, elseAt } = existingBranchOf(src, label)
  const callCount = countOccurrences(src, CALL)
  assert.equal(callCount, 1, `${label}: ${CALL} 必须恰 1 处（实际 ${callCount}）`)
  assert.ok(branch.includes(CALL), `${label}: 调用必须位于 existing 分支内`)

  const callAt = src.indexOf(CALL)
  assert.ok(callAt < elseAt, `${label}: 调用不得落在 new_users 分支（D4）`)
  const tail = src.slice(callAt, callAt + 200)
  assert.ok(tail.includes('message.info('), `${label}: 提示必须走 message.info（不是 warning/error）`)

  assert.ok(branch.includes('role_errors'), `${label}: role_errors 分支必须保留`)
  assert.ok(src.includes("message.warning('绑定成功，但部分角色权限分配失败。')"),
    `${label}: role_errors 仍必须走 message.warning`)

  const literals = countOccurrences(src, 'deferred_roles')
  assert.equal(literals, 0, `${label}: 组件内不得出现 deferred_roles 字面量（单源约束 D2）`)

  console.log(`CALLSITE_COUNT_${tokens}=1`)
  console.log(`${tokens}_EXISTING_CONSUMES=1`)
}

test('SiteMemberManagement 在 existing 分支消费顺延提示', () => {
  assertConsumes(SITE, 'SiteMemberManagement', 'SITE')
  console.log('NEW_USERS_BRANCH_UNTOUCHED=1')
  console.log('ROLE_ERRORS_WARNING_KEPT=1')
})

test('MerchantMemberManagement 在 existing 分支消费顺延提示', () => {
  assertConsumes(MERCHANT, 'MerchantMemberManagement', 'MERCHANT')
})

test('deferred_roles 语义只在 utils/deferredRoles.js 内解析', () => {
  // 两个组件内 0 命中（上两条已断言）；这里再汇总一次供证据脚本抓取。
  const total = countOccurrences(SITE, 'deferred_roles') + countOccurrences(MERCHANT, 'deferred_roles')
  console.log(`DEFERRED_LITERAL_OUTSIDE_UTIL=${total}`)
  assert.equal(total, 0)
})
