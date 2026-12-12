// #3276 R5：商户详情「添加管理员」跨租户分支邀请身份接线
// （静态结构断言，evidence_type: static，D7）。
//
// 同一对话框内两种语义必须各自正确（Decision Lock D4）：
//   * 跨租户（`same_tenant === false`）→ 发加入邀请，身份可选（直属员工/维修师傅）；
//   * 同租户 → 直接绑定，角色仍是 `selectedRole`（#2546，本单不改）。
//
// 输出 token（供 scripts/verify-3276.sh r5 断言）：
//   MEMBER_KIND_SELECT=1 MEMBER_PAYLOAD_UTIL=1 MEMBER_HARDCODED_KIND=0
//   MEMBER_SAME_TENANT_UNCHANGED=1 MEMBER_NAIVE_OLD_FORM_RED=1
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'

const here = dirname(fileURLToPath(import.meta.url))
const SRC = readFileSync(join(here, '../src/components/MerchantMemberManagement.jsx'), 'utf8')

const KIND_SELECT = '<InviteKindSelect'
const PAYLOAD_UTIL = 'buildMerchantInvitePayload('
const HARDCODED = "kind: 'merchant_staff'"
const SAME_TENANT_BIND = 'user_ids: [{ user_id: existingUser.id, role: selectedRole }]'
const count = (haystack, needle) => haystack.split(needle).length - 1

function scan(src) {
  return {
    kindSelect: count(src, KIND_SELECT),
    payloadUtil: count(src, PAYLOAD_UTIL),
    hardcoded: count(src, HARDCODED),
    sameTenantBind: src.includes(SAME_TENANT_BIND) ? 1 : 0,
  }
}

// 修前形态：跨租户分支硬编码 kind，无身份下拉。
const NAIVE_OLD_FORM = `
        if (existingUser.same_tenant === false) {
          const identifier = username.trim() || phone.trim() || email.trim()
          const invite = await invitesApi.inviteToMerchant(merchantId, { identifier, kind: 'merchant_staff' })
          const response = await api.post(\`/admin/merchants/\${merchantId}/members\`, {
            user_ids: [{ user_id: existingUser.id, role: selectedRole }],
          });
        }
`

test('跨租户分支挂且只挂一个邀请身份下拉', () => {
  const m = scan(SRC)
  assert.equal(m.kindSelect, 1, `InviteKindSelect 必须恰 1 处（实际 ${m.kindSelect}）`)
  console.log('MEMBER_KIND_SELECT=1')
})

test('跨租户分支提交经 buildMerchantInvitePayload 且无硬编码 kind', () => {
  const m = scan(SRC)
  assert.equal(m.payloadUtil, 1, `buildMerchantInvitePayload 必须恰 1 处（实际 ${m.payloadUtil}）`)
  assert.equal(m.hardcoded, 0, `组件内不得再硬编码 kind（实际 ${m.hardcoded}）`)
  console.log('MEMBER_PAYLOAD_UTIL=1')
  console.log(`MEMBER_HARDCODED_KIND=${m.hardcoded}`)
})

test('同租户绑定分支保持 selectedRole（#2546 不回归）', () => {
  const m = scan(SRC)
  assert.equal(m.sameTenantBind, 1, '同租户绑定必须仍是 user_ids + role: selectedRole')
  console.log('MEMBER_SAME_TENANT_UNCHANGED=1')
})

test('旧形态（跨租户硬编码 kind）被同一守卫判红', () => {
  const m = scan(NAIVE_OLD_FORM)
  assert.equal(m.kindSelect, 0)
  assert.equal(m.hardcoded, 1)
  assert.equal(m.payloadUtil, 0)
  // 同租户绑定在旧形态里仍存在 —— 证明该 token 不依赖邀请改动
  assert.equal(m.sameTenantBind, 1)
  console.log('MEMBER_NAIVE_OLD_FORM_RED=1')
})
