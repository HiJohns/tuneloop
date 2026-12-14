// #3276 R2：直属成员管理邀请弹窗接线（静态结构断言，evidence_type: static）。
//
// 为什么是结构断言而不是渲染：frontend-pc 无组件测试运行器（无 vitest/jsdom/
// @testing-library），本单沿用 #2801/#2841 既有口径与 Decision Lock D7
// （UI static exemption，Owner 豁免）。本守卫锁住：
//   1. 弹窗内挂且只挂 1 个邀请身份下拉（`<InviteKindSelect`），禁止自写 options；
//   2. 打开弹窗时把身份复位成缺省（`DEFAULT_INVITE_KIND`），不残留上次选择；
//   3. 商户分支提交经 `buildMerchantInvitePayload`（唯一出口），页面内 0 处硬编码 kind；
//   4. 平台邀请分支不带 kind（`invitePlatformStaff` 无该字段）。
//
// 输出 token（供 scripts/verify-3276.sh r2 断言）：
//   DIRECT_KIND_SELECT=1 DIRECT_DEFAULT_KIND=1 DIRECT_PAYLOAD_UTIL=1
//   DIRECT_HARDCODED_KIND=0 DIRECT_PLATFORM_NO_KIND=1 DIRECT_NAIVE_OLD_FORM_RED=1
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'

const here = dirname(fileURLToPath(import.meta.url))
const SRC = readFileSync(join(here, '../src/pages/DirectMemberManagement.jsx'), 'utf8')

const KIND_SELECT = '<InviteKindSelect'
const DEFAULT_BIND = 'setFieldsValue({ kind: DEFAULT_INVITE_KIND })'
const PAYLOAD_UTIL = 'buildMerchantInvitePayload('
const HARDCODED = "kind: 'merchant_staff'"
const PLATFORM_ANCHOR = "if (inviteKind === 'platform_staff') {"

const count = (haystack, needle) => haystack.split(needle).length - 1

// platformBranchOf 截取平台邀请分支（`inviteKind === 'platform_staff'` → 其后的 `} else {`）。
function platformBranchOf(src) {
  const at = src.indexOf(PLATFORM_ANCHOR)
  if (at === -1) return ''
  const end = src.indexOf('\n      } else {', at)
  return src.slice(at, end === -1 ? undefined : end)
}

// scan 把源码映射成四个可判定指标；旧形态片段同样能扫，用于自证伪。
function scan(src) {
  return {
    kindSelect: count(src, KIND_SELECT),
    defaultBind: src.includes(DEFAULT_BIND) ? 1 : 0,
    payloadUtil: count(src, PAYLOAD_UTIL),
    hardcoded: count(src, HARDCODED),
    // 平台分支出现即要求「有 invitePlatformStaff 且无 kind:」
    platformNoKind: (() => {
      const branch = platformBranchOf(src)
      if (!branch || !branch.includes('invitePlatformStaff(')) return 0
      return branch.includes('kind:') ? 0 : 1
    })(),
  }
}

// 修前形态（`kind: 'merchant_staff'` 硬编码、无身份下拉）——守卫必须判红。
const NAIVE_OLD_FORM = `
      if (inviteKind === 'platform_staff') {
        resp = await invitesApi.invitePlatformStaff({ identifier: values.identifier.trim(), kind: 'merchant_staff' })
      } else {
        resp = await invitesApi.inviteToMerchant(merchant.id, {
          identifier: values.identifier.trim(),
          kind: 'merchant_staff',
        })
      }
`

test('邀请弹窗只挂一个 InviteKindSelect', () => {
  const m = scan(SRC)
  assert.equal(m.kindSelect, 1, `InviteKindSelect 必须恰 1 处（实际 ${m.kindSelect}）`)
  console.log('DIRECT_KIND_SELECT=1')
})

test('打开弹窗时身份复位为缺省', () => {
  const m = scan(SRC)
  assert.equal(m.defaultBind, 1, 'openInvite 必须 setFieldsValue({ kind: DEFAULT_INVITE_KIND })')
  console.log('DIRECT_DEFAULT_KIND=1')
})

test('商户分支提交经 buildMerchantInvitePayload 且无硬编码 kind', () => {
  const m = scan(SRC)
  assert.equal(m.payloadUtil, 1, `buildMerchantInvitePayload 必须恰 1 处（实际 ${m.payloadUtil}）`)
  assert.equal(m.hardcoded, 0, `页面内不得再硬编码 kind（实际 ${m.hardcoded}）`)
  console.log('DIRECT_PAYLOAD_UTIL=1')
  console.log(`DIRECT_HARDCODED_KIND=${m.hardcoded}`)
})

test('平台邀请分支不带 kind', () => {
  const m = scan(SRC)
  assert.equal(m.platformNoKind, 1, 'invitePlatformStaff 载荷不得含 kind')
  console.log('DIRECT_PLATFORM_NO_KIND=1')
})

test('旧形态（硬编码 kind + 无下拉）被同一守卫判红', () => {
  const m = scan(NAIVE_OLD_FORM)
  const violations = m.kindSelect !== 1 || m.defaultBind !== 1 || m.hardcoded !== 0 || m.platformNoKind !== 1
  assert.ok(violations, '旧形态必须至少有 1 条不变量不满足')
  assert.ok(m.hardcoded > 0, '旧形态必然含硬编码 kind')
  assert.equal(m.kindSelect, 0)
  console.log('DIRECT_NAIVE_OLD_FORM_RED=1')
})
