// #2733 R3 接线守卫：`fallback_unsupported` → 面板能力缺失提示。
//
// 背景：后端在「IAM 未部署 /users/orphans」时会回退到 scoped pending 并置
// `fallback_unsupported=true`；PC 面板必须把这个标记显示为 info Alert
//（「当前 IAM 版本不支持全量孤儿扫描」），而不是整体 502 或静默当成全量扫描。
//
// 本仓库 frontend-pc 没有 jsdom / @testing-library / vitest，因此本守卫做的是
// **源码接线结构断言**（evidence_type: static，Owner 豁免见 #2733 D6）：
//   1) `setOrphanFallback(resp.data?.fallback_unsupported === true)` 严格映射保留；
//   2) Modal 内 `!orphanLoading && orphanFallback && (...)` 门控的 `Alert` 存在；
//   3) Alert 文案包含「不支持全量孤儿扫描」。
// 并用两段「朴素劣化片段」证明守卫可证伪（删掉门控 / 把严格比较改宽松）。
//
// 输出 token（供 scripts/verify-2733.sh r3 断言）：
//   FLAG_MAPPING_STRICT=1 / ALERT_GATE_PRESENT=1 / ALERT_TEXT_CAPABILITY=1 / NAIVE_INJECT_RED=1
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'

const here = dirname(fileURLToPath(import.meta.url))
const source = readFileSync(join(here, '../src/pages/System/UserManagement.jsx'), 'utf8')

const FLAG_STRICT_RE = /setOrphanFallback\(\s*resp\.data\?\.fallback_unsupported\s*===\s*true\s*\)/
const FLAG_LOOSE_RE = /setOrphanFallback\(\s*resp\.data\?\.fallback_unsupported\s*\)/
const ALERT_GATE_RE = /!orphanLoading\s*&&\s*orphanFallback\s*&&\s*\(\s*<Alert/
const ALERT_TEXT_RE = /不支持全量孤儿扫描/

// wiring(src) → { flagStrict, alertGate, alertText }
export function wiring(src) {
  return {
    flagStrict: FLAG_STRICT_RE.test(src),
    flagLoose: FLAG_LOOSE_RE.test(src),
    alertGate: ALERT_GATE_RE.test(src),
    alertText: ALERT_TEXT_RE.test(src),
  }
}

const state = wiring(source)

test('fallback_unsupported 严格映射为 true（不得用 truthy 宽松判断）', () => {
  assert.equal(state.flagStrict, true, '缺少 setOrphanFallback(resp.data?.fallback_unsupported === true)')
  assert.equal(state.flagLoose, false, '不得退化为 truthy 宽松映射')
  console.log('FLAG_MAPPING_STRICT=1')
})

test('Modal 内存在 orphanFallback 门控的 info Alert', () => {
  assert.equal(state.alertGate, true, '缺少 !orphanLoading && orphanFallback && <Alert ...> 门控')
  console.log('ALERT_GATE_PRESENT=1')
})

test('Alert 文案声明能力缺失（不支持全量孤儿扫描）', () => {
  assert.equal(state.alertText, true, '缺少「不支持全量孤儿扫描」文案')
  console.log('ALERT_TEXT_CAPABILITY=1')
})

test('朴素劣化片段必须判红（守卫可证伪）', () => {
  // ① 删掉门控条件：Alert 不再受 fallback_unsupported 约束 → 守卫必须判红。
  const naiveGate = source.replace('!orphanLoading && orphanFallback &&', '!orphanLoading && false &&')
  assert.notEqual(naiveGate, source, '注入锚点失效（源码结构已变，请更新守卫）')
  assert.equal(wiring(naiveGate).alertGate, false, '删掉门控后守卫仍为真 → 断言恒真，不可接受')

  // ② 严格比较改宽松：truthy 映射会把 undefined/字符串当成「能力缺失」→ 守卫必须判红。
  const naiveLoose = source.replace('fallback_unsupported === true', 'fallback_unsupported')
  assert.notEqual(naiveLoose, source, '严格映射锚点失效（源码结构已变，请更新守卫）')
  assert.equal(wiring(naiveLoose).flagStrict, false, '宽松映射后守卫仍为真 → 断言恒真，不可接受')

  console.log('NAIVE_INJECT_RED=1')
})
