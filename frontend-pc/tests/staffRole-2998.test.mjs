// #2998 R1：PC 身份判据真值表（node --test，纯函数）。
//
// 判据唯一 owner = frontend-pc/src/utils/role.js::isStaffRole，镜像后端
// middleware.IsStaffContext（backend/middleware/iam.go）：staff = oid/tid 非空
// OR role 非空且非 USER/GUEST。遗留「role=USER + oid」仍算员工（后端同口径）。
//
// 输出 token 供 scripts/verify-2998.sh r1 机器断言（assert 同时保留真值）。
import test from 'node:test'
import assert from 'node:assert/strict'

import { isStaffRole, parseJwtPayload } from '../src/utils/role.js'

const bit = (v) => (v ? '1' : '0')

// 构造仅用于解析的 JWT（签名段不参与前端判据）。
const jwt = (claims) => `h.${Buffer.from(JSON.stringify(claims)).toString('base64')}.s`

test('R1 员工形态：oid / tid / 非 USER 角色 / 遗留 USER+oid 均判真', () => {
  const cases = [
    ['R1_STAFF_OID', { role: 'USER', oid: 'org-1' }, true],
    ['R1_STAFF_TID', { role: 'USER', tid: 't-1' }, true],
    ['R1_STAFF_ROLE', { role: 'STAFF' }, true],
    ['R1_STAFF_OWNER', { role: 'OWNER' }, true],
  ]
  for (const [tokenName, claims, expected] of cases) {
    const got = isStaffRole(jwt(claims))
    console.log(`${tokenName}=${bit(got === expected ? expected : !expected)}`)
    assert.equal(got, expected, `${tokenName} claims=${JSON.stringify(claims)}`)
  }
})

test('R1 顾客/访客形态：USER / 无角色无组织 / GUEST 均判假', () => {
  const cases = [
    ['R1_CUSTOMER_USER', { role: 'USER' }, false],
    ['R1_NO_ROLE_NO_ORG', { sub: 'u1' }, false],
    ['R1_GUEST', { role: 'GUEST' }, false],
  ]
  for (const [tokenName, claims, expected] of cases) {
    const got = isStaffRole(jwt(claims))
    console.log(`${tokenName}=${bit(got === expected ? expected : !expected)}`)
    assert.equal(got, expected, `${tokenName} claims=${JSON.stringify(claims)}`)
  }
})

test('R1 损坏/缺失 token：不抛异常且判假（fail-open 到后端门控）', () => {
  const malformed = ['not-a-jwt', 'a.b.c', 'h.%%%.s', 'h..s']
  for (const token of malformed) {
    assert.doesNotThrow(() => isStaffRole(token), `malformed token must not throw: ${token}`)
    assert.equal(isStaffRole(token), false, `malformed token must be customer: ${token}`)
    console.log(`MALFORMED_BIT:${token}=${bit(isStaffRole(token))}`)
  }
  assert.equal(parseJwtPayload('not-a-jwt'), null)

  for (const token of [null, undefined, '', 0, {}]) {
    assert.doesNotThrow(() => isStaffRole(token), `null-ish token must not throw: ${String(token)}`)
    assert.equal(isStaffRole(token), false, `null-ish token must be customer: ${String(token)}`)
  }

  console.log('R1_MALFORMED=0')
  console.log('R1_NULL_TOKEN=0')
})
