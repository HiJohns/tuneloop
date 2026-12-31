// #2393 / R2：technicianProfileForm.js 的纯函数单测（node --test，无 DOM）。
//
// 断言面 = Verification Matrix R2：经验解析/非法输入 × 专长提交过滤 × 按 user_id 选行 ×
// 查看/编辑权限 × 成员/档案状态矩阵。

import test from 'node:test'
import assert from 'node:assert/strict'

import {
  buildExperiencePayload,
  canEditTechnicianProfileOnStaffPage,
  canViewTechnicianProfileOnStaffPage,
  parseExperience,
  pickTechnicianProfile,
} from './technicianProfileForm.js'

test('parseExperience：JSON 字符串/数组/坏输入', () => {
  assert.deepEqual(
    parseExperience('[{"craft":"钢琴","years":12},{"craft":"小提琴","years":8}]'),
    [{ craft: '钢琴', years: 12 }, { craft: '小提琴', years: 8 }],
  )
  assert.deepEqual(parseExperience([{ craft: '古筝', years: 3 }]), [{ craft: '古筝', years: 3 }])
  assert.deepEqual(parseExperience('{bad json'), [])
  assert.deepEqual(parseExperience('{"craft":"钢琴"}'), [])
  assert.deepEqual(parseExperience(''), [])
  assert.deepEqual(parseExperience(null), [])
  assert.deepEqual(parseExperience(42), [])
})

test('buildExperiencePayload：过滤空 craft、年限归一为数字', () => {
  assert.deepEqual(
    buildExperiencePayload([
      { craft: '', years: 2 },
      { craft: '   ', years: 3 },
      { craft: ' 钢琴 ', years: '12' },
      null,
      { craft: '小提琴', years: undefined },
    ]),
    [{ craft: '钢琴', years: 12 }, { craft: '小提琴', years: 0 }],
  )
  assert.deepEqual(buildExperiencePayload(null), [])
})

test('pickTechnicianProfile：按 user_id 选 1:1 行，缺失/非法输入返回 null', () => {
  const rows = [
    { id: 'p1', user_id: 'u1' },
    { id: 'p2', user_id: 'u2' },
  ]
  assert.equal(pickTechnicianProfile(rows, 'u2').id, 'p2')
  assert.equal(pickTechnicianProfile(rows, 'u9'), null)
  assert.equal(pickTechnicianProfile([], 'u1'), null)
  assert.equal(pickTechnicianProfile(null, 'u1'), null)
  assert.equal(pickTechnicianProfile(rows, ''), null)
})

test('canViewTechnicianProfileOnStaffPage：商户管理员/平台只读可见，网点角色不可见', () => {
  assert.equal(canViewTechnicianProfileOnStaffPage('merchant_admin'), true)
  assert.equal(canViewTechnicianProfileOnStaffPage('system_admin'), true)
  assert.equal(canViewTechnicianProfileOnStaffPage('platform_staff'), true)
  assert.equal(canViewTechnicianProfileOnStaffPage('site_admin'), false)
  assert.equal(canViewTechnicianProfileOnStaffPage('site_member'), false)
  assert.equal(canViewTechnicianProfileOnStaffPage(''), false)
  assert.equal(canViewTechnicianProfileOnStaffPage(undefined), false)
})

test('canEditTechnicianProfileOnStaffPage：角色 × 成员状态 × 档案状态矩阵', () => {
  assert.equal(canEditTechnicianProfileOnStaffPage('merchant_admin', 'active', 'active'), true)
  assert.equal(canEditTechnicianProfileOnStaffPage('merchant_admin', 'active', null), true, '无档案可补录')
  assert.equal(canEditTechnicianProfileOnStaffPage('merchant_admin', 'active', undefined), true)
  assert.equal(canEditTechnicianProfileOnStaffPage('merchant_admin', 'inactive', 'active'), false)
  assert.equal(canEditTechnicianProfileOnStaffPage('merchant_admin', 'pending', 'active'), false)
  assert.equal(canEditTechnicianProfileOnStaffPage('merchant_admin', 'active', 'inactive'), false)
  assert.equal(canEditTechnicianProfileOnStaffPage('site_admin', 'active', 'active'), false)
  assert.equal(canEditTechnicianProfileOnStaffPage('site_member', 'active', 'active'), false)
  assert.equal(canEditTechnicianProfileOnStaffPage('system_admin', 'active', 'active'), false)
  assert.equal(canEditTechnicianProfileOnStaffPage('platform_staff', 'active', 'active'), false)
})
