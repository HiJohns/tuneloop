// #3378：批量删除 `failed[].reason` → 用户可见中文（node --test；PC 无测试运行器）。
//
// 三组：
//   1. 语义组  —— 真实调用 formatBatchDeleteReasons（不 mock 被测逻辑），逐条覆盖
//                 §1 fixture 推演表（含 `access denied`、四个既有 reason、未知 ASCII、
//                 CJK 透传、reason 缺失、空数组、`；` 连接）；
//   2. 接线组  —— 读 List.jsx 源码，钉住「弹窗内容只有一个来源」，并注入两条负例
//                （写回旧直出表达式 / 删掉接线）；UI static 证据（Decision Lock D2）；
//   3. 负例组  —— 域内映射缺登记、未知机器码、全局 map 越界（#2504 护栏）。
//
// token 通过 VERIFY_TOKEN_FILE 交给 scripts/verify-3378.sh；token 的唯一源是
// docs/evidence/3378/plan.md 的 `## Evidence Contract`。
import test from 'node:test'
import assert from 'node:assert/strict'
import { appendFileSync, readFileSync } from 'node:fs'
import { dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

import {
  BATCH_DELETE_REASON_FALLBACK,
  BATCH_DELETE_REASON_LABELS,
  formatBatchDeleteReasons,
} from '../src/utils/instrumentDeleteReasons.js'
import {
  ERROR_MESSAGE_MAP,
  resolveErrorCore,
  resolveErrorMessage,
} from '../src/services/errorMessages.js'

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '../..')
const LIST_PAGE = 'frontend-pc/src/pages/admin/instrument/List.jsx'
const TOKEN_FILE = process.env.VERIFY_TOKEN_FILE || ''

const listSource = readFileSync(resolve(ROOT, LIST_PAGE), 'utf8')

function emit(name, value) {
  const line = `${name}=${value}`
  console.log(line)
  if (TOKEN_FILE) appendFileSync(TOKEN_FILE, `${line}\n`)
}

const ACCESS_DENIED_TEXT = '无权操作该乐器：超出当前账号的数据范围'

// 修前实现（缺陷的确定性复现）：fallback 就是 reason 本身。
function legacyFormat(failedItems) {
  return (Array.isArray(failedItems) ? failedItems : [])
    .map((f) => resolveErrorMessage({ message: f.reason }, f.reason))
    .join('；')
}

// ---------------------------------------------------------------------------
// 1. 语义组（R1）
// ---------------------------------------------------------------------------

test('access denied → 与单条删除 403 逐字一致的中文，且不含 ASCII 机器串', () => {
  const text = formatBatchDeleteReasons([{ id: 'a', reason: 'access denied' }])
  assert.equal(text, ACCESS_DENIED_TEXT)
  assert.equal(text.includes('access denied'), false)
  emit('BDR_ACCESS_DENIED_TEXT', text === ACCESS_DENIED_TEXT ? 1 : 0)
  emit('BDR_ACCESS_DENIED_ASCII', text.includes('access denied') ? 1 : 0)
})

test('四个既有 reason 仍由全局 L1 出中文（本模块不复制文案）', () => {
  const cases = [
    ['instrument not found', '未找到乐器'],
    ['instrument in use', '乐器正在使用中，无法删除'],
    ['instrument has linked orders', '乐器存在关联订单（历史交易），无法删除'],
    ['delete instrument failed', '删除乐器失败，请重试'],
  ]
  let ok = 0
  for (const [reason, expected] of cases) {
    const text = formatBatchDeleteReasons([{ id: 'a', reason }])
    assert.equal(text, expected, `reason=${reason}`)
    // 文案必须与全局 L1 同源（两处漂移会让该断言先红）
    assert.equal(ERROR_MESSAGE_MAP[reason], expected, `L1 drift: ${reason}`)
    assert.equal(BATCH_DELETE_REASON_LABELS[reason], undefined, `域内重复登记: ${reason}`)
    ok += 1
  }
  emit('BDR_LEGACY_REASONS_CN', ok)
})

test('未登记机器码一律中文兜底，不外溢 ASCII', () => {
  const text = formatBatchDeleteReasons([{ id: 'a', reason: 'brand_new_code' }])
  assert.equal(text, BATCH_DELETE_REASON_FALLBACK)
  assert.equal(text.includes('brand_new_code'), false)
  emit('BDR_UNKNOWN_ASCII_CN', text === BATCH_DELETE_REASON_FALLBACK ? 1 : 0)
})

test('CJK 文案原样透传（L2 human_message 不被兜底吞掉）', () => {
  const text = formatBatchDeleteReasons([{ id: 'a', reason: '无权删除该乐器' }])
  assert.equal(text, '无权删除该乐器')
  emit('BDR_CJK_PASSTHROUGH', text === '无权删除该乐器' ? 1 : 0)
})

test('reason 缺失 / 空数组：兜底为中文，空数组返回空串', () => {
  const missing = formatBatchDeleteReasons([{ id: 'a' }])
  assert.equal(missing, BATCH_DELETE_REASON_FALLBACK)
  assert.equal(formatBatchDeleteReasons([]), '')
  assert.equal(formatBatchDeleteReasons(null), '')
  const ok = missing === BATCH_DELETE_REASON_FALLBACK && formatBatchDeleteReasons([]) === ''
  emit('BDR_MISSING_REASON', ok ? 1 : 0)
})

test('多条失败以「；」连接，顺序与输入一致', () => {
  const text = formatBatchDeleteReasons([
    { id: 'a', reason: 'access denied' },
    { id: 'b', reason: 'instrument not found' },
  ])
  const parts = text.split('；')
  assert.deepEqual(parts, [ACCESS_DENIED_TEXT, '未找到乐器'])
  // 连接符计数 = 行数 - 1
  assert.equal(parts.length - 1, 1)
  emit('BDR_JOIN_COUNT', parts.length - 1)
})

// ---------------------------------------------------------------------------
// 2. 接线组（R2）
// ---------------------------------------------------------------------------

function countMatches(text, pattern) {
  return (text.match(pattern) || []).length
}

const LEGACY_PATTERN = /resolveErrorMessage\(\{\s*message:\s*f\.reason\s*\},\s*f\.reason\s*\)/g

test('批量删除失败弹窗内容只有一个来源（negative: 写回旧直出表达式 → 判红）', () => {
  const importsFormatter = /import \{[^}]*formatBatchDeleteReasons[^}]*\} from '\.\.\/\.\.\/\.\.\/utils\/instrumentDeleteReasons'/.test(listSource)
  const callSites = countMatches(listSource, /formatBatchDeleteReasons\(/g)
  const legacyHits = countMatches(listSource, LEGACY_PATTERN)
  const modalUsesReasons = /Modal\.warning\(\{\s*title:[\s\S]*?content: reasons,/.test(listSource)
  // 成功分支与失败弹窗标题必须逐字保持（#3378 只改 reason → 文案）
  const successKept = listSource.includes('message.success(`已成功删除 ${deletedCount} 个乐器`)')
  const titleKept = listSource.includes('title: `成功删除 ${deletedCount} 个，${failedItems.length} 个失败`')

  assert.equal(importsFormatter, true, '必须 import formatBatchDeleteReasons')
  assert.equal(callSites, 1, '调用点必须恰好 1 处')
  assert.equal(legacyHits, 0, '旧直出表达式必须消失')
  assert.equal(modalUsesReasons, true, 'Modal.warning 的 content 必须取自格式化结果')
  assert.equal(successKept, true, '成功分支文案必须保持')
  assert.equal(titleKept, true, '失败弹窗标题必须保持')

  emit('WIRING_IMPORT', importsFormatter ? 1 : 0)
  emit('WIRING_CALL_SITES', callSites)
  emit('WIRING_LEGACY_PATTERN', legacyHits)
  emit('WIRING_MODAL_CONTENT', modalUsesReasons && successKept && titleKept ? 1 : 0)

  // 负例：把旧表达式写回源码副本 → 同一判据必须判红。
  const planted = listSource.replace(
    'const reasons = formatBatchDeleteReasons(failedItems)',
    'const reasons = failedItems.map(f => resolveErrorMessage({ message: f.reason }, f.reason)).join(\'；\')',
  )
  assert.notEqual(planted, listSource, '负例注入点必须存在')
  const redLegacy = countMatches(planted, LEGACY_PATTERN)
  const redCallSites = countMatches(planted, /formatBatchDeleteReasons\(/g)
  assert.equal(redLegacy, 1, '负例：旧表达式必须能被检出')
  assert.equal(redCallSites, 0, '负例：删掉接线后调用点必须归零')
  emit('WIRING_NEG_PLANT_RED', redLegacy === 1 && redCallSites === 0 ? 1 : 0)
})

// ---------------------------------------------------------------------------
// 3. 负例组（红线护栏）
// ---------------------------------------------------------------------------

test('域内登记缺项 → 不得复用 reason 原文（negative: 空 labels 注入）', () => {
  const injected = formatBatchDeleteReasons([{ id: 'a', reason: 'access denied' }], {})
  assert.equal(injected, BATCH_DELETE_REASON_FALLBACK)
  assert.notEqual(injected, ACCESS_DENIED_TEXT)
  assert.notEqual(injected, 'access denied')
  emit('BDR_NEG_LABELS_INJECT', injected === BATCH_DELETE_REASON_FALLBACK ? 1 : 0)
})

test('全局 ERROR_MESSAGE_MAP 不得登记 access denied（#2504 40303 护栏）', () => {
  assert.equal(Object.prototype.hasOwnProperty.call(ERROR_MESSAGE_MAP, 'access denied'), false)
  const core = resolveErrorCore({ code: 40303, message: 'access denied' })
  assert.equal(core.layer, 'code_map')
  assert.equal(core.text, '暂无权限访问该页面')
  emit('BDR_NEG_GLOBAL_KEY', Object.prototype.hasOwnProperty.call(ERROR_MESSAGE_MAP, 'access denied') ? 0 : 1)
})

test('修前路径复现：旧 fallback 直出机器串（red-green 对照）', () => {
  const before = legacyFormat([{ id: 'a', reason: 'access denied' }])
  const unknownBefore = legacyFormat([{ id: 'a', reason: 'brand_new_code' }])
  const after = formatBatchDeleteReasons([{ id: 'a', reason: 'access denied' }])
  const unknownAfter = formatBatchDeleteReasons([{ id: 'a', reason: 'brand_new_code' }])
  assert.equal(before, 'access denied')
  assert.equal(unknownBefore, 'brand_new_code')
  assert.notEqual(after, before)
  assert.notEqual(unknownAfter, unknownBefore)
  // 判据同时覆盖「已知 reason 被映射」与「未知 reason 不再外溢」：
  // 任何一侧退回旧行为（fallback = reason）都会让该 token 归 0。
  emit(
    'BDR_NEG_RED_OLD_PATH',
    before === 'access denied' && unknownBefore === 'brand_new_code' && after !== before && unknownAfter !== unknownBefore ? 1 : 0,
  )
})

test('域内登记表键集恰好 1 项（单一文案登记点）', () => {
  assert.deepEqual(Object.keys(BATCH_DELETE_REASON_LABELS), ['access denied'])
  assert.equal(typeof BATCH_DELETE_REASON_FALLBACK, 'string')
  assert.equal(BATCH_DELETE_REASON_FALLBACK.includes('access denied'), false)
})
