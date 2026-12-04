// #3048 — pure-function evidence for the server-side price sort flip.
//
// 排序 owner 已迁到服务端（#3047 的 `GET /api/public/instruments?sort=`），前端只剩
// 「排序价展示」职责。本用例用 #3047 交付的共享夹具（只读，不复制）证明：
//   1. 夹具自洽（`sort_modes` 的 id 集合 == 可租/可展示行集合），
//   2. `getHomeDisplayPrice` 的展示价逐行等于夹具 `display_price_yuan`（卡片价不漂移），
//   3. 实例缓存键随 mode 变化（asc/desc/default 不得互相命中），
//   4. 客户端排序/全量页计划两个 helper 已彻底退役（无导出、无引用）。
//
// token 输出供 `scripts/verify-3048.sh r2` 逐字对账（计划合同是唯一源）：
//   FIXTURE_ROWS / FIXTURE_INTEGRITY / PRICE_MISMATCH / CACHE_KEY_MODE / DEAD_HELPERS
//
// 运行：cd frontend-mobile && node --test src/utils/homeSort3048.test.mjs

import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync, readdirSync, statSync, appendFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import path from 'node:path'

import * as homeSort from './homeSort.js'
import { homeListCacheKey } from './homeListCache.js'

const HERE = path.dirname(fileURLToPath(import.meta.url))
const REPO_ROOT = path.resolve(HERE, '../../..')
const FIXTURE_PATH = path.join(REPO_ROOT, 'backend/testdata/public_instruments_price_sort.json')
const NON_RENTABLE = new Set(['archived', 'lost'])
const DEAD_HELPERS = ['sortHomeInstruments', 'planPriceFetchPages']

function loadFixture() {
  return JSON.parse(readFileSync(FIXTURE_PATH, 'utf8'))
}

function idSet(list) {
  return new Set((list || []).map(entry => entry.id))
}

// `sort_modes` 是 id 字符串数组，`rows` 是对象数组：两者各自成集合再比较。
function stringIdSet(list) {
  return new Set((list || []).map(entry => String(entry)))
}

function sameIdSet(left, right) {
  if (left.size !== right.size) return false
  for (const id of left) {
    if (!right.has(id)) return false
  }
  return true
}

function displayPriceMatches(row) {
  const { value } = homeSort.getHomeDisplayPrice(row)
  const expected = row.display_price_yuan
  if (expected === null || expected === undefined) return value === null || value === undefined
  if (value === null || value === undefined) return false
  return Number(value) === Number(expected)
}

// 逐文件扫描源码，确认退役 helper 不再被调用/导入/导出。
// 只匹配真实使用形态（调用括号、import/export 声明），不匹配「负例断言里的字符串」。
function scanForDeadHelperRefs(dir, hits) {
  const patterns = DEAD_HELPERS.flatMap(helper => [
    { name: helper, re: new RegExp(`\\b${helper}\\s*\\(`) },
    { name: helper, re: new RegExp(`\\bimport\\b[^\\n]*\\b${helper}\\b`) },
    { name: helper, re: new RegExp(`\\bexport\\b[^\\n]*\\b${helper}\\b`) },
  ])
  for (const entry of readdirSync(dir)) {
    if (entry === 'node_modules' || entry === 'dist' || entry === 'dist-weapp') continue
    const full = path.join(dir, entry)
    const stat = statSync(full)
    if (stat.isDirectory()) {
      scanForDeadHelperRefs(full, hits)
      continue
    }
    if (!/\.(js|jsx|mjs|ts|tsx)$/.test(entry)) continue
    if (full === fileURLToPath(import.meta.url)) continue
    const source = readFileSync(full, 'utf8')
    for (const pattern of patterns) {
      if (pattern.re.test(source)) hits.push(`${path.relative(REPO_ROOT, full)}:${pattern.name}`)
    }
  }
  return hits
}

const fixture = loadFixture()
const rows = Array.isArray(fixture.rows) ? fixture.rows : []
const asc = Array.isArray(fixture.sort_modes?.price_asc) ? fixture.sort_modes.price_asc : []
const desc = Array.isArray(fixture.sort_modes?.price_desc) ? fixture.sort_modes.price_desc : []
const rentableRows = rows.filter(row => !NON_RENTABLE.has(row.stock_status))
const rentableIds = idSet(rentableRows)

const integrity = (
  rows.length > 0
  && asc.length > 0
  && desc.length > 0
  && sameIdSet(stringIdSet(asc), rentableIds)
  && sameIdSet(stringIdSet(desc), rentableIds)
  && sameIdSet(idSet(rows), new Set(rows.map(row => row.id)))
) ? 1 : 0

const priceMismatch = rows.filter(row => !displayPriceMatches(row)).length

const defaultKey = homeListCacheKey({ tenant: 't1', categoryId: 'c1' })
const ascKey = homeListCacheKey({ tenant: 't1', categoryId: 'c1', sort: homeSort.SORT_QUERY[homeSort.SORT_MODE.ASC] })
const descKey = homeListCacheKey({ tenant: 't1', categoryId: 'c1', sort: homeSort.SORT_QUERY[homeSort.SORT_MODE.DESC] })
const cacheKeyMode = (
  ascKey !== descKey
  && defaultKey !== ascKey
  && defaultKey !== descKey
  && defaultKey === 't1|c1'
  && homeSort.SORT_QUERY[homeSort.SORT_MODE.ASC] === 'price_asc'
  && homeSort.SORT_QUERY[homeSort.SORT_MODE.DESC] === 'price_desc'
  && homeSort.SORT_PAGE_SIZE === 50
) ? 1 : 0

const exportedDeadHelpers = DEAD_HELPERS.filter(name => typeof homeSort[name] === 'function')
const referencedDeadHelpers = scanForDeadHelperRefs(path.join(REPO_ROOT, 'frontend-mobile/src'), [])
  .concat(scanForDeadHelperRefs(path.join(REPO_ROOT, 'frontend-mobile/scripts'), []))
const deadHelpers = (exportedDeadHelpers.length === 0 && referencedDeadHelpers.length === 0) ? 0 : 1

const tokens = {
  FIXTURE_ROWS: rows.length,
  FIXTURE_INTEGRITY: integrity,
  PRICE_MISMATCH: priceMismatch,
  CACHE_KEY_MODE: cacheKeyMode,
  DEAD_HELPERS: deadHelpers,
}

// tokens 先落 stdout（runner 逐字对账），断言失败由 node --test 以非 0 退出。
const tokenLines = Object.entries(tokens).map(([name, value]) => `${name}=${value}`)
for (const line of tokenLines) console.log(line)
if (exportedDeadHelpers.length > 0) console.log(`DEAD_EXPORTS=${exportedDeadHelpers.join(',')}`)
if (referencedDeadHelpers.length > 0) console.log(`DEAD_REFS=${referencedDeadHelpers.join(',')}`)
// TAP reporter 会给 stdout 加 `# ` 前缀，因此同时镜像到 runner 指定的文件。
const tokenTarget = process.env && process.env.VERIFY_TOKEN_FILE
if (tokenTarget) {
  try {
    appendFileSync(tokenTarget, `${tokenLines.join('\n')}\n`)
  } catch { /* evidence mirror is best-effort */ }
}

test('#3048 fixture is self-consistent (rows vs sort_modes id sets)', () => {
  assert.ok(tokens.FIXTURE_ROWS >= 11, `FIXTURE_ROWS=${tokens.FIXTURE_ROWS} must be >= 11`)
  assert.equal(tokens.FIXTURE_INTEGRITY, 1)
  assert.equal(stringIdSet(asc).size, rentableIds.size)
  assert.equal(stringIdSet(desc).size, rentableIds.size)
  // 两类模式必须真的不同序，否则「顺序来自服务端」无从判定。
  assert.notDeepEqual(asc, desc)
})

test('#3048 card price equals the fixture display_price_yuan row by row', () => {
  for (const row of rows) {
    assert.ok(
      displayPriceMatches(row),
      `price mismatch for ${row.sn || row.id}: display_price_yuan=${row.display_price_yuan} got=${JSON.stringify(homeSort.getHomeDisplayPrice(row))}`
    )
  }
  assert.equal(tokens.PRICE_MISMATCH, 0)
})

test('#3048 cache key carries the sort mode', () => {
  assert.equal(tokens.CACHE_KEY_MODE, 1)
  assert.notEqual(ascKey, descKey)
  assert.equal(defaultKey, 't1|c1')
  assert.equal(ascKey, 't1|c1|price_asc')
  assert.equal(descKey, 't1|c1|price_desc')
})
