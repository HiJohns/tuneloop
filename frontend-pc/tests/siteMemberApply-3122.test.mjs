// #3122 R5：`buildSiteApplyPayload` 的结构化契约（node --test 运行时断言）。
//
// #3122 把网点管理员「添加成员」申请从 `{identifier, role}` 升级为完整员工信息
// `{name, username, email?, phone, position?, bio?, role, note?}`：
//   - 姓名 / 登录名 / 手机号必填（后端 40002 负例见 Go 用例）；
//   - 可选字段空串**省略**（不提交空串，避免后端把 `''` 当有效值）；
//   - **不再产出 `identifier`**（用户名有独立字段，账号唯一性由后端三字段预检负责）；
//   - 所有值 `trim` 一次；`role` 缺省 `site_member`。
//
// 输出 token 供 `scripts/verify-3122.sh r5` 机器判定（R5 的合同行）：
//   APPLY_BUILDER_FIELDS=8 APPLY_BUILDER_OPTIONAL_OMITTED=1 APPLY_BUILDER_IDENTIFIER=0
//   APPLY_BUILDER_TRIM=1 APPLY_BUILDER_DEFAULT_ROLE_OK=1
import test from 'node:test'
import assert from 'node:assert/strict'

import { buildSiteApplyPayload, DEFAULT_APPLY_ROLE } from '../src/utils/siteMemberEntry.js'

const bit = (v) => (v ? 1 : 0)

const FULL_INPUT = {
  name: ' 张三 ',
  username: ' zhangsan3122 ',
  email: ' z@example.com ',
  phone: ' 13800003122 ',
  position: '店员',
  bio: '<p>x</p>',
  role: 'site_admin',
  note: ' 补人 ',
}

test('全字段入参 → 8 个结构化键且值已 trim', () => {
  const payload = buildSiteApplyPayload(FULL_INPUT)

  assert.equal(Object.keys(payload).length, 8, '全字段申请必须产出 8 个键')
  assert.equal(payload.name, '张三')
  assert.equal(payload.username, 'zhangsan3122')
  assert.equal(payload.email, 'z@example.com')
  assert.equal(payload.phone, '13800003122')
  assert.equal(payload.position, '店员')
  assert.equal(payload.bio, '<p>x</p>')
  assert.equal(payload.role, 'site_admin')
  assert.equal(payload.note, '补人')

  // 申请表不含密码（D2）：任何密码键都不得出现。
  for (const key of ['password', 'auto_generate', 'force_password_change']) {
    assert.equal(Object.prototype.hasOwnProperty.call(payload, key), false, `不得提交 ${key}`)
  }

  console.log(`APPLY_BUILDER_FIELDS=${Object.keys(payload).length}`)
  // trim：name/username/email/phone/note 五个入参带空格，全部被去空格才算 1。
  const trimmed = ['name', 'username', 'email', 'phone', 'note'].every(
    (k) => payload[k] === String(FULL_INPUT[k]).trim(),
  )
  console.log(`APPLY_BUILDER_TRIM=${bit(trimmed)}`)
})

test('空可选入参 → 省略为 4 键（name/username/phone/role）', () => {
  const payload = buildSiteApplyPayload({
    name: '张三',
    username: 'zhangsan',
    phone: '13800003122',
    position: '',
    bio: '',
    role: '',
    note: '  ',
  })

  assert.deepEqual(payload, {
    name: '张三',
    username: 'zhangsan',
    phone: '13800003122',
    role: 'site_member',
  })
  console.log(`APPLY_BUILDER_OPTIONAL_OMITTED=${bit(Object.keys(payload).length === 4)}`)
  console.log(`APPLY_BUILDER_DEFAULT_ROLE_OK=${bit(payload.role === DEFAULT_APPLY_ROLE)}`)
})

test('不再产出 identifier（#3122：用户名有独立字段）', () => {
  const full = buildSiteApplyPayload(FULL_INPUT)
  const minimal = buildSiteApplyPayload({ name: '张三', username: 'zhangsan', phone: '13800003122' })

  for (const payload of [full, minimal]) {
    assert.equal(Object.prototype.hasOwnProperty.call(payload, 'identifier'), false)
  }
  // 旧客户端兼容：即便入参里塞了 identifier，也不得回吐（避免两套身份口径并存）。
  const legacy = buildSiteApplyPayload({ ...FULL_INPUT, identifier: '13800003122' })
  assert.equal(Object.prototype.hasOwnProperty.call(legacy, 'identifier'), false)

  const present = [full, minimal, legacy].some((p) =>
    Object.prototype.hasOwnProperty.call(p, 'identifier'),
  )
  console.log(`APPLY_BUILDER_IDENTIFIER=${bit(present)}`)
})
