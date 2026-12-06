// #2849 R5：员工身份徽标文案的单一 owner（`utils/identity.js`）表驱动 6 例。
//
// 口径（docs/spec/ui/ui.md §2.5a + #2849）：
//   - 职位 = `role` ∪ 网点角色 ∪ `functional_roles`；
//   - `site_admin` 隐含 `site_member`（不并列「管理员 · 员工」，#2838）；
//   - 商户级技师（rel role=repair_technician、fn_roles 为空）必须显示「维修师傅」。
//
// 机器可判定 token（scripts/verify-2849.sh r5）：
//
//	BADGE_CASES=6
//	BADGE_MISMATCH=0
import { describe, it, expect } from 'vitest'
import { roleBadgeTextFromIdentity } from '../../src/utils/identity'

const cases = [
  // name, input, expected
  ['P_MERCHANT_TECH', { jwtRole: 'repair_technician', siteRoles: [], fnRoles: [] }, '维修师傅'],
  ['P_SITE_ADMIN', { jwtRole: 'ADMIN', siteRoles: ['site_admin'], fnRoles: ['site_admin'] }, '管理员'],
  ['R_ADMIN_IMPLIES_MEMBER', { jwtRole: 'ADMIN', siteRoles: ['site_admin', 'site_member'], fnRoles: ['site_admin'] }, '管理员'],
  ['R_EMPLOYEE_PLUS_TECH', { jwtRole: 'STAFF', siteRoles: ['site_member'], fnRoles: ['repair_technician'] }, '员工 · 维修师傅'],
  ['N_CUSTOMER', { jwtRole: 'USER', siteRoles: [], fnRoles: [], isStaff: false }, '顾客'],
  ['N_EMPTY', { jwtRole: '', siteRoles: [], fnRoles: [] }, '员工'],
]

describe('员工身份徽标 (#2849 R5)', () => {
  it('TestIdentityBadge2849 table-driven', () => {
    let mismatch = 0
    for (const [name, input, want] of cases) {
      const got = roleBadgeTextFromIdentity(input)
      if (got !== want) {
        mismatch += 1
        // eslint-disable-next-line no-console
        console.error(`${name}: got=${got} want=${want}`)
      }
    }
    process.stdout.write(`BADGE_CASES=${cases.length}\n`)
    process.stdout.write(`BADGE_MISMATCH=${mismatch}\n`)
    expect(mismatch).toBe(0)
  })
})
