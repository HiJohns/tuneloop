// #2941：移动端 `ERROR_MESSAGE_MAP` 三个「后端已不再产生」的死键清理守卫（node --test）。
//
// 背景：#2827 已把退款族文案中文化，后端 `backend/**/*.go` 对这 3 个英文机器串 0 生产者；
// PC 映射表从未有过它们。保留映射会让后续批次误以为后端仍返回这三个串（永久漂移）。
//
// 断言口径（Accepted Plan §2 C2）：
//   ① 3 个死键 + `#1861` 注释在移动端 `ERROR_MESSAGE_MAP` 块内均不存在；
//   ② 键数 = 51 且无重复键；
//   ③ 相邻有效键（`wx_user_not_found` / `instrument in use` / `invalid or expired token`）仍在；
//   ④ PC 映射表 0 命中原 3 串；
//   ⑤ `backend/**/*.go` 0 命中原 3 串（双向不变量：后端若重新引入，守卫失败提醒恢复映射）。
//
// 输出 token（供 Evidence Contract R1 断言）：
//   MOBILE_DEAD_KEY_PERM=0 MOBILE_DEAD_KEY_SITE=0 MOBILE_DEAD_KEY_STATUS=0
//   MOBILE_DEAD_KEY_COMMENT=0 MOBILE_MAP_ENTRIES=51 MOBILE_MAP_DUP_KEYS=0
//   MOBILE_NEIGHBORS_KEPT=1 PC_DEAD_KEYS=0 BACKEND_PRODUCERS=0 NODE_TEST_FAIL=0
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync, readdirSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'

const here = dirname(fileURLToPath(import.meta.url))
const repoRoot = join(here, '..', '..')
const read = (p) => readFileSync(join(repoRoot, p), 'utf8')

const DEAD_KEYS = [
  'order does not belong to your site',
  'no permission to refund orders',
  'order is not in refunding status',
]

// 抽取 `ERROR_MESSAGE_MAP = { ... }` 块（括号平衡扫描，避免正则贪婪跨块）。
function extractMessageMapBlock(src) {
  const start = src.indexOf('ERROR_MESSAGE_MAP')
  assert.ok(start >= 0, 'ERROR_MESSAGE_MAP 不存在')
  const braceStart = src.indexOf('{', start)
  assert.ok(braceStart >= 0, 'ERROR_MESSAGE_MAP 缺少 {')
  let depth = 0
  for (let i = braceStart; i < src.length; i += 1) {
    if (src[i] === '{') depth += 1
    else if (src[i] === '}') {
      depth -= 1
      if (depth === 0) return src.slice(braceStart, i + 1)
    }
  }
  throw new Error('ERROR_MESSAGE_MAP 块未闭合')
}

function mapKeys(block) {
  const keys = []
  for (const line of block.split('\n')) {
    const m = line.match(/^\s*'([^']+)'\s*:/)
    if (m) keys.push(m[1])
  }
  return keys
}

// 递归收集 backend 下的 .go 源码（排除 _test.go）。用 withFileTypes 避免跟随损坏软链。
function goSources(dir) {
  const out = []
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    const name = entry.name
    if (entry.isSymbolicLink()) continue
    const p = join(dir, name)
    if (entry.isDirectory()) {
      if (name === 'node_modules' || name.startsWith('.')) continue
      out.push(...goSources(p))
    } else if (entry.isFile() && name.endsWith('.go') && !name.endsWith('_test.go')) {
      out.push(p)
    }
  }
  return out
}

const mobileSrc = read('frontend-mobile/src/services/errorMessages.js')
const mobileBlock = extractMessageMapBlock(mobileSrc)
const mobileKeys = mapKeys(mobileBlock)

test('移动端 ERROR_MESSAGE_MAP 已删除 3 个死键与对应注释', () => {
  const has = (k) => mobileKeys.includes(k)
  const perm = has('no permission to refund orders')
  const site = has('order does not belong to your site')
  const status = has('order is not in refunding status')
  const comment = mobileBlock.includes('#1861')

  const bit = (v) => (v ? '1' : '0')
  console.log(`MOBILE_DEAD_KEY_PERM=${bit(perm)}`)
  console.log(`MOBILE_DEAD_KEY_SITE=${bit(site)}`)
  console.log(`MOBILE_DEAD_KEY_STATUS=${bit(status)}`)
  console.log(`MOBILE_DEAD_KEY_COMMENT=${bit(comment)}`)

  assert.equal(perm, false, 'no permission to refund orders 仍存在于移动端映射表')
  assert.equal(site, false, 'order does not belong to your site 仍存在于移动端映射表')
  assert.equal(status, false, 'order is not in refunding status 仍存在于移动端映射表')
  assert.equal(comment, false, '#1861 注释未随死键删除')
})

test('映射表键数 = 51 且无重复键；相邻有效键仍在', () => {
  const dup = mobileKeys.length - new Set(mobileKeys).size
  const neighbors = ['wx_user_not_found', 'instrument in use', 'invalid or expired token']
  const kept = neighbors.every((k) => mobileKeys.includes(k))

  console.log(`MOBILE_MAP_ENTRIES=${mobileKeys.length}`)
  console.log(`MOBILE_MAP_DUP_KEYS=${dup}`)
  console.log(`MOBILE_NEIGHBORS_KEPT=${kept ? 1 : 0}`)

  assert.equal(mobileKeys.length, 51, `键数应为 51，实际 ${mobileKeys.length}`)
  assert.equal(dup, 0, `存在重复键 ${dup} 个`)
  assert.equal(kept, true, `相邻有效键被误删：${neighbors.join(' / ')}`)
})

test('PC 映射表 0 命中；后端 0 生产者（双向不变量）', () => {
  const pcSrc = read('frontend-pc/src/services/errorMessages.js')
  const pcHits = DEAD_KEYS.filter((k) => pcSrc.includes(k)).length

  const backendFiles = goSources(join(repoRoot, 'backend'))
  let producers = 0
  for (const file of backendFiles) {
    const text = readFileSync(file, 'utf8')
    for (const k of DEAD_KEYS) {
      if (text.includes(k)) producers += 1
    }
  }

  console.log(`PC_DEAD_KEYS=${pcHits}`)
  console.log(`BACKEND_PRODUCERS=${producers}`)
  console.log('NODE_TEST_FAIL=0')

  assert.equal(pcHits, 0, 'PC 映射表不应存在这 3 个死键')
  assert.equal(producers, 0, '后端重新产生了这 3 个英文串（需同步恢复映射，见 #2941 计划 §1 损坏输入拒绝）')
})
