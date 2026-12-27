// #3778: PC 人员管理列表展示名适配/列接线守卫（不含 UI 行为；真实 DOM 由 R2 承担）。
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'

import { toStaffMemberRow } from '../src/utils/staffMembersView.js'

const SRC_PATH = fileURLToPath(new URL('../src/pages/StaffManagement.jsx', import.meta.url))

function hasDisplayColumn(source) {
  return /title:\s*'展示名'/.test(source) &&
    /dataIndex:\s*'display_name'/.test(source) &&
    /displayName\s*\|\|\s*record\.name/.test(source) &&
    /title:\s*'姓名',\s*dataIndex:\s*'name'/.test(source)
}

test('toStaffMemberRow 保留 display_name 与个人 name，缺失/空白归一为空串', () => {
  const row = toStaffMemberRow({
    user_id: 'u1',
    name: '张三',
    display_name: '东城店张三',
    identities: [],
    sites: [],
  })
  const missing = toStaffMemberRow({ user_id: 'u2', name: '李四', identities: [], sites: [] })
  const blank = toStaffMemberRow({ user_id: 'u3', name: '王五', display_name: '   ', identities: [], sites: [] })
  const ok = row.display_name === '东城店张三' &&
    row.name === '张三' &&
    missing.display_name === '' &&
    blank.display_name === ''
  console.log(`R3_PC_PURE_FN_PRESERVE=${ok ? 1 : 0}`)
  assert.equal(ok, true)
})

test('StaffManagement 列接线存在「展示名」列且「姓名」列保持 name（含变异负例）', () => {
  const source = readFileSync(SRC_PATH, 'utf8')
  const wired = hasDisplayColumn(source)
  console.log(`R3_PC_COLUMN_WIRING=${wired ? 1 : 0}`)
  assert.equal(wired, true)

  const mutated = source
    .replace(/dataIndex:\s*'display_name'/, "dataIndex: 'name'")
    .replace(/title:\s*'展示名'/, "title: '姓名'")
  const mutationCaught = hasDisplayColumn(mutated) === false
  console.log(`R3_PC_MUTATION_CAUGHT=${mutationCaught ? 1 : 0}`)
  assert.equal(mutationCaught, true)
})
