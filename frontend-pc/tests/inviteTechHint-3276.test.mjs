// #3276 R3：创建维修师撞库指引（静态结构断言，evidence_type: static，D7）。
//
// 修的是 #2402 的死路径：撞库后只有通用冲突文案，管理员不知道该去哪里把
// 既有账号邀请成维修师。守卫锁住：
//   1. 组件 import 了共享文案 `TECH_INVITE_HINT`（单一 owner，禁止复制字符串）；
//   2. 该文案出现在「业务可纠正冲突」分支的 `setConflict(...)` 里（持久提示内展示）；
//   3. 组件内不得出现 `invitesApi`（D6：撞库不内联发邀请，只做指引）。
//
// 输出 token（供 scripts/verify-3276.sh r3 断言）：
//   HINT_IMPORTED=1 HINT_RENDERED_IN_CONFLICT=1 HINT_NO_NEW_API=1
//   HINT_NAIVE_OLD_FORM_RED=1
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'

const here = dirname(fileURLToPath(import.meta.url))
const SRC = readFileSync(join(here, '../src/components/CreateTechnicianModal.jsx'), 'utf8')

const IMPORT_ANCHOR = "import { TECH_INVITE_HINT } from '../utils/inviteKind'"
const BRANCH_ANCHOR = '} else if (isBusinessCorrectableConflict(resp)) {'

function conflictBranchOf(src) {
  const at = src.indexOf(BRANCH_ANCHOR)
  if (at === -1) return ''
  const end = src.indexOf('} else {', at + BRANCH_ANCHOR.length)
  return src.slice(at, end === -1 ? undefined : end)
}

function scan(src) {
  const branch = conflictBranchOf(src)
  return {
    imported: src.includes(IMPORT_ANCHOR) ? 1 : 0,
    // 分支内必须既有 setConflict( 又引用 TECH_INVITE_HINT
    rendered: branch.includes('setConflict(') && branch.includes('TECH_INVITE_HINT') ? 1 : 0,
    invitesApiCalls: (src.match(/invitesApi/g) || []).length,
  }
}

// 修前形态：撞库只给通用文案（无指引）。
const NAIVE_OLD_FORM = `
      } else if (isBusinessCorrectableConflict(resp)) {
        setConflict(conflictText(resp, '创建维修师失败，请调整后重试'))
      } else {
`

test('撞库指引来自共享文案模块', () => {
  const m = scan(SRC)
  assert.equal(m.imported, 1, '必须从 utils/inviteKind 导入 TECH_INVITE_HINT')
  console.log('HINT_IMPORTED=1')
})

test('撞库分支的持久提示内展示指引', () => {
  const m = scan(SRC)
  assert.equal(m.rendered, 1, 'isBusinessCorrectableConflict 分支的 setConflict 必须引用 TECH_INVITE_HINT')
  console.log('HINT_RENDERED_IN_CONFLICT=1')
})

test('组件内不新增任何邀请 API 调用', () => {
  const m = scan(SRC)
  assert.equal(m.invitesApiCalls, 0, `组件内不得出现 invitesApi（实际 ${m.invitesApiCalls}）`)
  console.log('HINT_NO_NEW_API=1')
})

test('旧形态（只有通用冲突文案）被同一守卫判红', () => {
  const m = scan(NAIVE_OLD_FORM)
  assert.equal(m.rendered, 0, '旧形态不得被判定为已接线')
  assert.equal(m.imported, 0)
  console.log('HINT_NAIVE_OLD_FORM_RED=1')
})
