import { appendFileSync } from 'node:fs'
import { describe, it, expect, vi, afterEach } from 'vitest'

import {
  HOME_LIST_CACHE_MAX_ENTRIES,
  HOME_LIST_CACHE_TTL_MS,
  createHomeListCache,
  homeListCacheKey,
} from '../../src/utils/homeListCache'
import {
  HOME_PERF_MARKS,
  createHomePerfMeter,
  isHomePerfEnabled,
  isRenderMarkValid,
} from '../../src/utils/homePerf'

// #2993 — pure-function evidence for R5 (cache TTL/LRU/key) and R7 (perf meter).
// Tokens are printed so scripts/verify-2993.sh can grep the Evidence Contract.

function emitTokens(tokens) {
  // Console output is the primary channel (verify-2993.sh greps it), but
  // vitest can interleave/drop per-test stdout — mirror the tokens into
  // $VERIFY_TOKEN_FILE when the runner provides one.
  const lines = Object.entries(tokens).map(([key, value]) => `${key}=${value}`)
  for (const line of lines) console.log(line)
  const target = typeof process !== 'undefined' ? process.env && process.env.VERIFY_TOKEN_FILE : ''
  if (target) {
    try { appendFileSync(target, `${lines.join('\n')}\n`) } catch { /* evidence mirror is best-effort */ }
  }
}

describe('#2993 home list cache', () => {
  afterEach(() => {
    vi.restoreAllMocks()
  })

  it('R5 honours the 60s TTL, LRU 3 and the tenant|category key', () => {
    let clock = 1000000
    const cache = createHomeListCache({
      ttlMs: HOME_LIST_CACHE_TTL_MS,
      maxEntries: HOME_LIST_CACHE_MAX_ENTRIES,
      now: () => clock,
    })
    cache.set('tenant-a|cat-1', ['row'])
    clock += 59000
    const ttlHit = cache.get('tenant-a|cat-1')
    clock += 2000
    const expired = cache.get('tenant-a|cat-1')

    const lru = createHomeListCache({ now: () => 0 })
    lru.set('k1', 1)
    lru.set('k2', 2)
    lru.set('k3', 3)
    lru.set('k4', 4)
    const lruEvicted = lru.get('k1') === null && lru.size() === 3
    lru.clear()
    const clearEmpties = lru.size() === 0 && lru.get('k2') === null

    const keyTenant = (
      homeListCacheKey({ tenant: 't1', categoryId: 'c1' }) === 't1|c1'
      && homeListCacheKey({ tenant: 't1', categoryId: 'c1' }) !== homeListCacheKey({ tenant: 't2', categoryId: 'c1' })
    )
    const keyEmpty = (
      homeListCacheKey({}) === '|'
      && homeListCacheKey({ tenant: null, categoryId: undefined }) === '|'
    )

    const tokens = {
      R5_TTL_HIT: ttlHit && ttlHit[0] === 'row' ? 1 : 0,
      R5_TTL_EXPIRED_MISS: expired === null ? 1 : 0,
      R5_LRU_EVICTED: lruEvicted ? 1 : 0,
      R5_KEY_TENANT: keyTenant ? 1 : 0,
      R5_KEY_EMPTY: keyEmpty ? 1 : 0,
      R5_CLEAR_EMPTIES: clearEmpties ? 1 : 0,
    }
    tokens.R5_OK = Object.values(tokens).every(value => value === 1) ? 1 : 0
    emitTokens(tokens)
    expect(tokens).toEqual({
      R5_TTL_HIT: 1,
      R5_TTL_EXPIRED_MISS: 1,
      R5_LRU_EVICTED: 1,
      R5_KEY_TENANT: 1,
      R5_KEY_EMPTY: 1,
      R5_CLEAR_EMPTIES: 1,
      R5_OK: 1,
    })
  })

  it('R7 stays silent when disabled and prints the four marks when enabled', () => {
    const logSpy = vi.spyOn(console, 'log').mockImplementation(() => {})
    const disabled = createHomePerfMeter(isHomePerfEnabled({ getItem: () => null }))
    disabled.mark(HOME_PERF_MARKS[0])
    disabled.dump()
    const disabledLogs = logSpy.mock.calls.filter(args => String(args[0]).includes('[home-perf]')).length

    const enabled = createHomePerfMeter(isHomePerfEnabled({ getItem: () => '1' }))
    HOME_PERF_MARKS.forEach(name => enabled.mark(name))
    const snapshot = enabled.dump()
    const enabledLogs = logSpy.mock.calls.filter(args => String(args[0]).includes('[home-perf]')).length
    logSpy.mockRestore()

    const enabledMarks = snapshot ? Object.keys(snapshot).length : 0
    const markKeys = snapshot ? HOME_PERF_MARKS.filter(key => key in snapshot).length : 0
    const throwsSafe = isHomePerfEnabled({ getItem: () => { throw new Error('boom') } }) === false

    // Rev 4：isRenderMarkValid({ t2Ms, t3Ms, committedBeforeT3 }) 三字段语义。
    //   - committedBeforeT3 === true 且 t3 > t2 → 有效；
    //   - 同 tick（t3 === t2）/ 缺字段 / 未提交（committedBeforeT3 !== true）→ 无效。
    const gtOk = isRenderMarkValid({ t2Ms: 10, t3Ms: 11, committedBeforeT3: true }) ? 1 : 0
    const sameTickNeg = isRenderMarkValid({ t2Ms: 100, t3Ms: 100, committedBeforeT3: true }) ? 0 : 1
    const missingNeg = isRenderMarkValid({ t2Ms: 10, t3Ms: undefined, committedBeforeT3: true }) ? 0 : 1
    const notCommittedNeg = isRenderMarkValid({ t2Ms: 10, t3Ms: 11, committedBeforeT3: false }) ? 0 : 1
    // 可注入时钟：mark 返回注入值，保证 t3 > t2 可判定（不依赖墙钟毫秒）
    let injected = 0
    const meter = createHomePerfMeter(true, () => (injected += 1))
    const injectedOk = meter.mark('t2_sorted') < meter.mark('t3_rendered') ? 1 : 0

    const tokens = {
      R7_DISABLED_LOGS: disabledLogs,
      R7_ENABLED_MARKS: enabledMarks,
      R7_MARK_KEYS: markKeys,
      R7_T3_GT_T2: gtOk,
      R7_T3_SAME_TICK_NEG: sameTickNeg,
      R7_T3_MISSING_NEG: missingNeg,
      R7_T3_NOT_COMMITTED_NEG: notCommittedNeg,
      R7_CLOCK_INJECTABLE: injectedOk,
    }
    tokens.R7_OK = (
      tokens.R7_DISABLED_LOGS === 0
      && tokens.R7_ENABLED_MARKS === 4
      && tokens.R7_MARK_KEYS === 4
      && enabledLogs === 1
      && throwsSafe
      && tokens.R7_T3_GT_T2 === 1
      && tokens.R7_T3_SAME_TICK_NEG === 1
      && tokens.R7_T3_MISSING_NEG === 1
      && tokens.R7_T3_NOT_COMMITTED_NEG === 1
      && tokens.R7_CLOCK_INJECTABLE === 1
    ) ? 1 : 0
    emitTokens(tokens)
    expect(tokens).toEqual({
      R7_DISABLED_LOGS: 0,
      R7_ENABLED_MARKS: 4,
      R7_MARK_KEYS: 4,
      R7_T3_GT_T2: 1,
      R7_T3_SAME_TICK_NEG: 1,
      R7_T3_MISSING_NEG: 1,
      R7_T3_NOT_COMMITTED_NEG: 1,
      R7_CLOCK_INJECTABLE: 1,
      R7_OK: 1,
    })
  })
})
