// #2838：身份徽标角色段 —— site_admin 隐含 site_member，不并列展示「管理员 · 员工」。
//
// 纯函数契约（所有权在 src/utils/identity.js）：H5 与 weapp 共用同一实现，
// 本测试锁死「角色集合 → 徽标角色段」的映射，防止后续回退成并列。
import test from 'node:test'
import assert from 'node:assert/strict'

const { roleBadgeTextFromRoles, identityBadgeText } = await import('../src/utils/identity.js')

const cases = [
  { name: '管理员隐含员工', roles: ['site_admin', 'site_member'], want: '管理员' },
  { name: '仅管理员', roles: ['site_admin'], want: '管理员' },
  { name: '仅成员', roles: ['site_member'], want: '员工' },
  { name: '管理员 + 维修师傅', roles: ['site_admin', 'site_member', 'repair_technician'], want: '管理员 · 维修师傅' },
  { name: '成员 + 维修师傅', roles: ['site_member', 'repair_technician'], want: '员工 · 维修师傅' },
  { name: '无匹配角色回退员工', roles: [], want: '员工' },
  { name: '非员工为顾客', roles: ['site_admin'], isStaff: false, want: '顾客' },
]

for (const c of cases) {
  test(`roleBadgeTextFromRoles: ${c.name}`, () => {
    assert.equal(roleBadgeTextFromRoles(c.roles, c.isStaff ?? true), c.want)
  })
}

test('identityBadgeText: 商户名 · 网点名 · 角色（管理员不重复员工）', () => {
  assert.equal(
    identityBadgeText({
      tenantName: 'cadenza',
      siteName: '海淀店',
      roles: ['site_admin', 'site_member'],
      isStaff: true,
    }),
    'cadenza · 海淀店 · 管理员',
  )
})

test('identityBadgeText: 缺商户名时回退为 网点名 · 角色', () => {
  assert.equal(
    identityBadgeText({ tenantName: '', siteName: '海淀店', roles: ['site_admin'], isStaff: true }),
    '海淀店 · 管理员',
  )
})
