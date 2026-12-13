// #3276 R6：前端白名单 ↔ 后端 `switch kind` 一致性 + 全仓无遗留硬编码 kind
// （静态结构断言，evidence_type: static）。
//
// 后端 `backend/handlers/member_invite_2114.go` 是 kind 分流的唯一实现；前端
// `utils/inviteKind.js` 必须与之逐字一致，任何一处漂移都会让「选了技师却发出
// 员工邀请」（或反之）静默发生。
//
// 输出 token（供 scripts/verify-3276.sh r6 断言）：
//   PC_HARDCODED_MERCHANT_KIND=0 PC_PAYLOAD_UTIL_CALLS=3 KIND_SET_MATCH=1
//   BACKEND_STAFF_CASE=1 BACKEND_TECH_CASE=1 BACKEND_DEFAULT_MEMBER=1
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync, readdirSync, statSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join, relative } from 'node:path'

const here = dirname(fileURLToPath(import.meta.url))
const PC_SRC = join(here, '../src')
const BACKEND = join(here, '../../backend/handlers/member_invite_2114.go')

const walk = (dir) => {
  const out = []
  for (const entry of readdirSync(dir)) {
    const abs = join(dir, entry)
    if (statSync(abs).isDirectory()) out.push(...walk(abs))
    else if (/\.(js|jsx)$/.test(entry)) out.push(abs)
  }
  return out
}

const files = walk(PC_SRC)
const sources = files.map((abs) => ({ rel: relative(PC_SRC, abs), src: readFileSync(abs, 'utf8') }))

const count = (haystack, needle) => haystack.split(needle).length - 1

// 后端 `switch kind` 块内的 case 值 + default 降级目标。
function backendKindContract(src) {
  const at = src.indexOf('switch kind {')
  assert.notEqual(at, -1, '后端必须仍有 switch kind')
  const block = src.slice(at, src.indexOf('\n\t}', at) === -1 ? undefined : src.indexOf('\n\t}', at))
  const cases = [...block.matchAll(/case "([a-z_]+)":/g)].map((m) => m[1])
  return {
    cases,
    staffCase: block.includes('case "merchant_staff":') ? 1 : 0,
    techCase: block.includes('case "repair_technician":') ? 1 : 0,
    defaultToMember: /default:[\s\S]*?kind = "merchant_member"/.test(block) ? 1 : 0,
  }
}

test('全仓 PC 源码无遗留硬编码商户邀请 kind', () => {
  const hits = sources.reduce((acc, f) => acc + count(f.src, "kind: 'merchant_staff'"), 0)
  assert.equal(hits, 0, `仍存在硬编码 kind 的文件：${sources.filter((f) => f.src.includes("kind: 'merchant_staff'")).map((f) => f.rel).join(', ')}`)
  console.log(`PC_HARDCODED_MERCHANT_KIND=${hits}`)
})

test('三处邀请发送点都经 buildMerchantInvitePayload', () => {
  // 排除 owner 模块自身的函数声明（`export function buildMerchantInvitePayload(`）：
  // 这里统计的是**调用点**数量。
  const perFile = sources
    .filter((f) => f.rel !== 'utils/inviteKind.js')
    .map((f) => ({ rel: f.rel, calls: count(f.src, 'buildMerchantInvitePayload(') }))
    .filter((f) => f.calls > 0)
  const total = perFile.reduce((acc, f) => acc + f.calls, 0)
  assert.equal(total, 3, `载荷组装调用点必须恰 3 处（实际 ${total}：${perFile.map((f) => `${f.rel}=${f.calls}`).join(', ')}）`)
  console.log(`PC_PAYLOAD_UTIL_CALLS=${total}`)
})

test('前端白名单与后端 switch case 集合逐字相等', () => {
  const backend = backendKindContract(readFileSync(BACKEND, 'utf8'))
  const frontend = readFileSync(join(PC_SRC, 'utils/inviteKind.js'), 'utf8')
  const listed = frontend.match(/MERCHANT_INVITE_KINDS = \[([^\]]*)\]/)
  assert.ok(listed, '前端必须有 MERCHANT_INVITE_KINDS 字面量数组')
  const feKinds = [...listed[1].matchAll(/'([a-z_]+)'/g)].map((m) => m[1]).sort()
  const beKinds = [...backend.cases].sort()
  assert.deepEqual(feKinds, beKinds, `前端 ${feKinds.join(',')} vs 后端 ${beKinds.join(',')}`)
  assert.equal(backend.staffCase, 1)
  assert.equal(backend.techCase, 1)
  assert.equal(backend.defaultToMember, 1, '后端 default → merchant_member 降级必须仍在（前端据此做白名单收口）')
  console.log('KIND_SET_MATCH=1')
  console.log(`BACKEND_STAFF_CASE=${backend.staffCase}`)
  console.log(`BACKEND_TECH_CASE=${backend.techCase}`)
  console.log(`BACKEND_DEFAULT_MEMBER=${backend.defaultToMember}`)
})
