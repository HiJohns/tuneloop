// #3276 R4：人员管理「创建员工 → 撞库确认框」邀请身份接线
// （静态结构断言，evidence_type: static，D7）。
//
// Owner 把该撞库确认框也算作「邀请表单」（comment #4 第 1 点的第二处入口）：
// 既有账号 → 发加入邀请，因此邀请身份必须可选，且与直属成员管理同一控件/同一出口。
//
// 输出 token（供 scripts/verify-3276.sh r4 断言）：
//   STAFF_KIND_SELECT=1 STAFF_PAYLOAD_UTIL=1 STAFF_HARDCODED_KIND=0
//   STAFF_NAIVE_OLD_FORM_RED=1
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'

const here = dirname(fileURLToPath(import.meta.url))
const SRC = readFileSync(join(here, '../src/pages/StaffManagement.jsx'), 'utf8')

const KIND_SELECT = '<InviteKindSelect'
const PAYLOAD_UTIL = 'buildMerchantInvitePayload('
const HARDCODED = "kind: 'merchant_staff'"
const count = (haystack, needle) => haystack.split(needle).length - 1

function scan(src) {
  return {
    kindSelect: count(src, KIND_SELECT),
    payloadUtil: count(src, PAYLOAD_UTIL),
    hardcoded: count(src, HARDCODED),
    // #2934 的创建类型收口不得被本单改动：撞库只改「邀请身份」。
    createModeKept: src.includes('createMode.userType') ? 1 : 0,
  }
}

// 修前形态：确认框内无下拉、onOk 硬编码 kind。
const NAIVE_OLD_FORM = `
          content: (
            <div>
              <p>已有账户使用该手机号/邮箱/登录名。</p>
            </div>
          ),
          onOk: async () => {
            const resp = await invitesApi.inviteToMerchant(merchantId, { identifier, kind: 'merchant_staff' })
          },
`

test('撞库确认框挂且只挂一个邀请身份下拉', () => {
  const m = scan(SRC)
  assert.equal(m.kindSelect, 1, `InviteKindSelect 必须恰 1 处（实际 ${m.kindSelect}）`)
  console.log('STAFF_KIND_SELECT=1')
})

test('撞库确认框提交经 buildMerchantInvitePayload 且无硬编码 kind', () => {
  const m = scan(SRC)
  assert.equal(m.payloadUtil, 1, `buildMerchantInvitePayload 必须恰 1 处（实际 ${m.payloadUtil}）`)
  assert.equal(m.hardcoded, 0, `页面内不得再硬编码 kind（实际 ${m.hardcoded}）`)
  console.log('STAFF_PAYLOAD_UTIL=1')
  console.log(`STAFF_HARDCODED_KIND=${m.hardcoded}`)
})

test('创建类型（#2934 收口）保持不变，本单只改邀请身份', () => {
  const m = scan(SRC)
  assert.equal(m.createModeKept, 1, 'createMode 仍是创建类型的唯一来源')
})

test('旧形态（无下拉 + 硬编码 kind）被同一守卫判红', () => {
  const m = scan(NAIVE_OLD_FORM)
  assert.equal(m.kindSelect, 0)
  assert.equal(m.hardcoded, 1)
  assert.equal(m.payloadUtil, 0)
  console.log('STAFF_NAIVE_OLD_FORM_RED=1')
})
