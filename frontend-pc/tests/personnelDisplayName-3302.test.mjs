// #3302: PC 人员管理列表展示名接线守卫（static，Architect 豁免 D7；运行时值由 R1 后端生产入口证明）。
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'

import { toStaffMemberRow } from '../src/utils/staffMembersView.js'

const SRC_PATH = fileURLToPath(new URL('../src/pages/StaffManagement.jsx', import.meta.url))
const PLATFORM_STAFF_SRC_PATH = fileURLToPath(new URL('../src/pages/admin/platform-staff/index.jsx', import.meta.url))

test('人员管理列表展示名接线：读取只读 display_name 并回退个人 name', () => {
  const source = readFileSync(SRC_PATH, 'utf8')
  const wired =
    /title:\s*'展示名'/.test(source) &&
    /dataIndex:\s*'display_name'/.test(source) &&
    /render:\s*\(displayName,\s*record\)\s*=>\s*displayName\s*\|\|\s*record\.name\s*\|\|\s*'-'/.test(source) &&
    /title:\s*'姓名',\s*dataIndex:\s*'name'/.test(source)

  // #3302 Bug 2：平台员工管理页「姓名」列必须绑定解析后的只读 display_name，
  // 缺失时回退个人 name；不得继续只显示个人姓名。
  const platformStaffSource = readFileSync(PLATFORM_STAFF_SRC_PATH, 'utf8')
  const platformStaffWired =
    /title:\s*'姓名',\s*dataIndex:\s*'display_name',\s*key:\s*'name',\s*render:\s*\(displayName,\s*record\)\s*=>\s*displayName\s*\|\|\s*record\.name\s*\|\|\s*'-'/.test(platformStaffSource)

  const withOrg = toStaffMemberRow({
    user_id: 'u1',
    name: '张三',
    display_name: '东城店张三',
    identities: [],
    sites: [],
  })
  const withoutOrg = toStaffMemberRow({
    user_id: 'u2',
    name: '李四',
    display_name: '',
    identities: [],
    sites: [],
  })
  const fallback = (displayName, recordName) => displayName || recordName || '-'
  const values =
    withOrg.display_name === '东城店张三' &&
    withOrg.name === '张三' &&
    fallback(withOrg.display_name, withOrg.name) === '东城店张三' &&
    fallback(withoutOrg.display_name, withoutOrg.name) === '李四' &&
    fallback('', '', '-') === '-'

  assert.equal(wired && values, true, 'PC 展示名列接线/回退行为不符合计划')
  assert.equal(platformStaffWired, true, '平台员工管理页姓名列未绑定 display_name || name')
})
