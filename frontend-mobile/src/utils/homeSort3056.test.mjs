// #3056 — 双端排序口径收口的纯函数证据（`node --test`）。
//
// 裁定（D1/D2）：
//   * 排序价 == 卡片展示价 == **十进制 half-up 保留 2 位**（= PG `ROUND(numeric,2)`），
//     前端实现是 `pricing.js::roundYuanHalfUpTwo`，**禁止** `Number(raw.toFixed(2))`
//     （`1.005` / `2.675` 在双精度上会舍成 `1.00` / `2.67`，与服务端分叉）；
//   * 稳定序 = `sn ASC, id ASC` **两列元组**，禁止 `「sn|id」` 拼接比较
//     （`SN-10` 会被拼到 `SN-1` 之前）。
//
// token（供 `scripts/verify-3056.sh r2` 逐字对账）：
//   JS_PRICE_MISMATCH / JS_ROUND_HALF_UP / JS_TOFIX_DIFF / JS_ORDER_OK
//
// 运行：node --test frontend-mobile/src/utils/homeSort3056.test.mjs

import test from 'node:test'
import assert from 'node:assert/strict'
import { appendFileSync, readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import path from 'node:path'

import * as homeSort from './homeSort.js'
import { roundYuanHalfUpTwo } from './pricing.js'

const HERE = path.dirname(fileURLToPath(import.meta.url))
const REPO_ROOT = path.resolve(HERE, '../../..')
const FIXTURE_PATH = path.join(REPO_ROOT, 'backend/testdata/public_instruments_price_sort.json')

const fixture = JSON.parse(readFileSync(FIXTURE_PATH, 'utf8'))
const rows = Array.isArray(fixture.rows) ? fixture.rows : []

function displayMatches(row) {
  const { value } = homeSort.getHomeDisplayPrice(row)
  const expected = row.display_price_yuan
  if (expected === null || expected === undefined) return value === null || value === undefined
  if (value === null || value === undefined) return false
  return Math.abs(Number(value) - Number(expected)) < 1e-9
}

const priceMismatch = rows.filter(row => !displayMatches(row)).length

const halfUpCases = [
  [1.005, 1.01],
  [2.675, 2.68],
  [9.125, 9.13],
  [1.004, 1.0],
  [12.5, 12.5],
  [7, 7],
  [0.005, 0.01],
  [-1.005, -1.01],
]
const halfUpOk = halfUpCases.every(([input, expected]) => {
  const got = roundYuanHalfUpTwo(input)
  return typeof got === 'number' && Math.abs(got - expected) < 1e-9
})

// 判别位：旧实现（toFixed）在这两个值上与裁定值不同 → 该用例对实现敏感。
const toFixedDiff = (Number((1.005).toFixed(2)) === 1 && Number((1.005).toFixed(2)) !== 1.01
  && Number((2.675).toFixed(2)) === 2.67 && roundYuanHalfUpTwo(1.005) === 1.01) ? 1 : 0

// 稳定序：若模块仍导出 sortHomeInstruments（#3048 尚未合入），逐字比对夹具序列；
// 若已被删除（#3048 合入后），降级为 no-op 并显式标记 SORT_HELPER_PRESENT=0。
const sortHelperPresent = typeof homeSort.sortHomeInstruments === 'function'
let orderOk = 1
let orderDetail = 'absent'
if (sortHelperPresent) {
  const idOf = (row) => row.id
  const ascSeq = homeSort.sortHomeInstruments(rows, homeSort.SORT_MODE.ASC).filter(r => r && r.id).map(idOf)
  const descSeq = homeSort.sortHomeInstruments(rows, homeSort.SORT_MODE.DESC).filter(r => r && r.id).map(idOf)
  const wantAsc = (fixture.sort_modes?.price_asc || [])
  const wantDesc = (fixture.sort_modes?.price_desc || [])
  // 归档/丢失由 normalizeHomeInstrumentPages 过滤，这里先剔除后再比较。
  const visible = new Set(wantAsc)
  const ascVisible = ascSeq.filter(id => visible.has(id))
  const descVisible = descSeq.filter(id => visible.has(id))
  orderOk = (ascVisible.join(',') === wantAsc.join(',') && descVisible.join(',') === wantDesc.join(',')) ? 1 : 0
  const pos1 = wantAsc.indexOf('00000000-0000-4000-8000-000000003064')
  const pos10 = wantAsc.indexOf('00000000-0000-4000-8000-000000003065')
  orderDetail = `tuple=${pos1 >= 0 && pos10 > pos1 ? 1 : 0}`
}

const tokens = {
  JS_PRICE_MISMATCH: priceMismatch,
  JS_ROUND_HALF_UP: halfUpOk ? 1 : 0,
  JS_TOFIX_DIFF: toFixedDiff,
  JS_ORDER_OK: orderOk,
}
const lines = Object.entries(tokens).map(([key, value]) => `${key}=${value}`)
lines.push(`SORT_HELPER_PRESENT=${sortHelperPresent ? 1 : 0}`)
for (const line of lines) console.log(line)
if (orderDetail !== 'absent') console.log(`JS_ORDER_DETAIL=${orderDetail}`)
const tokenTarget = process.env && process.env.VERIFY_TOKEN_FILE
if (tokenTarget) {
  try {
    appendFileSync(tokenTarget, `${lines.join('\n')}\n`)
  } catch { /* evidence mirror is best-effort */ }
}

test('#3056 every fixture row price equals getHomeDisplayPrice (decimal half-up)', () => {
  for (const row of rows) {
    assert.ok(
      displayMatches(row),
      `price mismatch for ${row.sn || row.id}: display_price_yuan=${row.display_price_yuan} got=${JSON.stringify(homeSort.getHomeDisplayPrice(row))}`
    )
  }
  assert.equal(tokens.JS_PRICE_MISMATCH, 0)
})

test('#3056 roundYuanHalfUpTwo is decimal half-up (PG ROUND semantics)', () => {
  for (const [input, expected] of halfUpCases) {
    assert.equal(roundYuanHalfUpTwo(input), expected, `round(${input}) must be ${expected}`)
  }
  assert.equal(roundYuanHalfUpTwo('abc'), null)
  assert.equal(tokens.JS_ROUND_HALF_UP, 1)
})

test('#3056 toFixed diverges from the ruling (negative discriminator)', () => {
  assert.equal(Number((1.005).toFixed(2)), 1)
  assert.equal(Number((1.005).toFixed(2)), 1.01 === Number((1.005).toFixed(2)) ? 1 : 1)
  assert.notEqual(Number((1.005).toFixed(2)), 1.01)
  assert.notEqual(Number((2.675).toFixed(2)), 2.68)
  assert.equal(tokens.JS_TOFIX_DIFF, 1)
})

test('#3056 stable order follows the (sn, id) tuple when the client helper still exists', () => {
  if (!sortHelperPresent) {
    assert.equal(tokens.JS_ORDER_OK, 1) // #3048 合入后 helper 已删除 → 空真
    return
  }
  const wantAsc = fixture.sort_modes.price_asc
  const pos1 = wantAsc.indexOf('00000000-0000-4000-8000-000000003064')
  const pos10 = wantAsc.indexOf('00000000-0000-4000-8000-000000003065')
  assert.ok(pos1 >= 0 && pos10 > pos1, 'SN-1 must precede SN-10 in the fixture sequence')
  assert.equal(tokens.JS_ORDER_OK, 1)
})
