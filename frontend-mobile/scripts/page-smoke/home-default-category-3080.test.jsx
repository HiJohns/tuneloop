import { appendFileSync } from 'node:fs'
import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest'
import { act, cleanup, fireEvent, screen } from '@testing-library/react'
import { MemoryRouter, useLocation } from 'react-router-dom'
import Taro from '@tarojs/taro'

import H5Home from '../../src/pages/Home'
import WeappHome from '../../src/pages-weapp/Home'
import { captureRender } from './harness'

// =============================================================================
// #3080 — 首页分类行去掉「全部」，默认落第一个一级分类。
//
// 断言来源（计划 §6 semantic rubric）：
//   * 渲染后的 DOM（`screen` / `document.querySelectorAll`）—— 分类行首项、空态、
//     骨架条数、失败提示；
//   * fetch mock 捕获的真实 URL —— 默认落点、门控（分类未放行前的请求数）、
//     失败回退不带 `category_id`、深链直接过滤；
//   * `location.search`（H5）—— 默认不写 URL、点击写入、失效 id 不改写。
//
// 夹具（计划 §6 R2 fixture）：一级 `吉他(sort1)` / `钢琴(sort2)`，
// 二级 `电吉他(父=吉他)` / `三角钢琴(父=钢琴)`。
// =============================================================================

const DEFAULT_CATEGORY = 'cat-guitar'
const SECOND_CATEGORY = 'cat-piano'
const SECOND_LEVEL_CATEGORY = 'cat-grand'

const CATEGORIES = [
  { id: 'cat-guitar', name: '吉他', parent_id: null, sort: 1 },
  { id: 'cat-electric', name: '电吉他', parent_id: 'cat-guitar', sort: 1 },
  { id: 'cat-piano', name: '钢琴', parent_id: null, sort: 2 },
  { id: 'cat-grand', name: '三角钢琴', parent_id: 'cat-piano', sort: 1 },
]

const INSTRUMENTS = [
  { id: 'i-guitar-1', sn: 'SN-G1', name: '民谣吉他', category_id: 'cat-guitar', stock_status: 'available', daily_rate_cents: 1000, images: [] },
  { id: 'i-guitar-2', sn: 'SN-G2', name: '古典吉他', category_id: 'cat-guitar', stock_status: 'available', daily_rate_cents: 1200, images: [] },
  { id: 'i-piano-1', sn: 'SN-P1', name: '立式钢琴', category_id: 'cat-piano', stock_status: 'available', daily_rate_cents: 5000, images: [] },
]

const INSTRUMENT_NAMES = new Set(INSTRUMENTS.map(item => item.name))
const MENU_NAMES = new Set(['吉他', '电吉他', '钢琴', '三角钢琴', '全部', '← 返回'])

let instrumentRequests = []
let releaseCategories = null

function response(data) {
  return {
    ok: true,
    status: 200,
    headers: { get: () => 'application/json' },
    json: async () => ({ code: 20000, data, message: 'success' }),
    text: async () => JSON.stringify({ code: 20000, data }),
    clone() { return this },
  }
}

function failure() {
  return {
    ok: false,
    status: 500,
    headers: { get: () => 'application/json' },
    json: async () => ({ code: 50000, message: 'failed' }),
    text: async () => JSON.stringify({ code: 50000, message: 'failed' }),
    clone() { return this },
  }
}

function instrumentsFor(categoryId) {
  if (!categoryId) return INSTRUMENTS
  return INSTRUMENTS.filter(item => item.category_id === categoryId)
}

// categories: 'ok' | 'hold' | 'fail' | 'empty'
// instruments: 'by-category' | 'none'
function installHomeFetch(options = {}) {
  const categoriesMode = options.categories || 'ok'
  const instrumentsMode = options.instruments || 'by-category'
  instrumentRequests = []
  let release = () => {}
  const held = new Promise(resolve => { release = () => resolve() })
  releaseCategories = release

  globalThis.fetch = vi.fn(async (input) => {
    const url = String(input)
    if (url.includes('/public/categories')) {
      if (categoriesMode === 'hold') {
        await held
        return response({ list: CATEGORIES })
      }
      if (categoriesMode === 'fail') return failure()
      if (categoriesMode === 'empty') return response({ list: [] })
      return response({ list: CATEGORIES })
    }
    if (url.includes('/public/banners')) return response({ list: [] })
    if (url.includes('/public/instruments?')) {
      instrumentRequests.push(url)
      const parsed = new URL(url, 'http://localhost')
      const category = parsed.searchParams.get('category_id')
      const pageSize = Number(parsed.searchParams.get('pageSize')) || 0
      const list = instrumentsMode === 'none' ? [] : instrumentsFor(category)
      return response({ list, total: list.length, page: 1, pageSize })
    }
    return response({ list: [] })
  })
}

function LocProbe() {
  const location = useLocation()
  return <span data-testid="loc">{location.search}</span>
}

async function renderHomePage(Page, entry = '/') {
  const errors = await captureRender(
    <MemoryRouter initialEntries={[entry]}>
      <Page />
      <LocProbe />
    </MemoryRouter>,
    100
  )
  return errors
}

function menuNames() {
  return Array.from(document.querySelectorAll('span'))
    .map(node => node.textContent)
    .filter(text => MENU_NAMES.has(text))
}

function skeletonBars() {
  return document.querySelectorAll('[data-testid="home-category-skeleton-bar"]').length
}

function visibleInstrumentNames() {
  return Array.from(document.querySelectorAll('span'))
    .map(node => node.textContent)
    .filter(text => INSTRUMENT_NAMES.has(text))
}

function sleep(ms) {
  return new Promise(resolve => setTimeout(resolve, ms))
}

async function releaseCategoriesAndSettle() {
  await act(async () => {
    releaseCategories()
    await sleep(150)
  })
}

// 第二取数入口（滚动触底 → `loadMore`）：审计 Bug 1 要求「分类未就绪不发乐器请求」
// 同时覆盖首屏 effect 与续页请求，因此 landing 场景在放行分类**之前**先触底一次。
// H5 读 `e.detail ?? e.target`，weapp 读 `e.detail` —— 两个字段都给全。
async function triggerLoadMoreOnList() {
  // weapp 滚动收尾会跑 Taro.createSelectorQuery()（stub 未实现）→ 给只回显
  // scrollTop 的替身，避免用例结束后抛 uncaught exception。
  if (typeof Taro.createSelectorQuery !== 'function') {
    Taro.createSelectorQuery = () => ({
      select: () => ({ scrollOffset: () => ({ exec: () => {} }) }),
    })
  }
  const el = document.querySelector('#home-scroll') || document.querySelector('.overflow-y-auto')
  expect(el).toBeTruthy()
  const event = new CustomEvent('scroll', { bubbles: true })
  Object.defineProperty(event, 'detail', { value: { scrollTop: 700, scrollHeight: 1000 } })
  await act(async () => {
    el.dispatchEvent(event)
    await sleep(120)
  })
}

// Tokens are the contract's `NAME=VALUE` lines; each is emitted exactly once.
const collected = {}
function emitTokens(tokens) {
  Object.assign(collected, tokens)
  const lines = Object.entries(tokens).map(([key, value]) => `${key}=${value}`)
  for (const line of lines) console.log(line)
  const target = typeof process !== 'undefined' ? process.env && process.env.VERIFY_TOKEN_FILE : ''
  if (target) {
    try { appendFileSync(target, `${lines.join('\n')}\n`) } catch { /* evidence mirror is best-effort */ }
  }
}

// ---- scenarios (shared by H5 and weapp where the contract asks for parity) ----

async function runLandingScenario(Page) {
  installHomeFetch({ categories: 'hold' })
  const errors = await renderHomePage(Page)
  // 门控必须同时覆盖「首屏请求」与「滚动续页请求」：先触底一次，再统计
  // 分类未放行前的乐器请求数（两个入口共用同一个 token）。
  await triggerLoadMoreOnList()
  const requestsBeforeCategories = instrumentRequests.length
  const bars = skeletonBars()
  const namesWhileLoading = menuNames()
  await releaseCategoriesAndSettle()
  const names = menuNames()
  const first = names[0] || ''
  const result = {
    noAllTab: names.includes('全部') || namesWhileLoading.includes('全部') ? 0 : 1,
    firstIsDefault: first === '吉他' ? 1 : 0,
    defaultRequestHasCategory: (
      instrumentRequests.length === 1
      && instrumentRequests[0].includes(`category_id=${DEFAULT_CATEGORY}`)
    ) ? 1 : 0,
    requestsBeforeCategories,
    skeletonBars: bars,
    onlyOneListRequest: instrumentRequests.length === 1 ? 1 : 0,
    errors,
  }
  cleanup()
  return result
}

async function runFailScenario(Page) {
  installHomeFetch({ categories: 'fail' })
  const errors = await renderHomePage(Page)
  const requests = instrumentRequests.slice()
  const result = {
    fallbackNoCategory: requests.length >= 1 && !requests[0].includes('category_id=') ? 1 : 0,
    hint: screen.queryByText('分类加载失败') ? 1 : 0,
    listNonEmpty: visibleInstrumentNames().length > 0 ? 1 : 0,
    errors,
  }
  cleanup()
  return result
}

async function runEmptyCategoriesScenario(Page) {
  installHomeFetch({ categories: 'empty' })
  const errors = await renderHomePage(Page)
  const result = {
    requests: instrumentRequests.length,
    text: screen.queryByText('暂无分类') ? 1 : 0,
    errors,
  }
  cleanup()
  return result
}

async function runSubmenuScenario(Page) {
  installHomeFetch()
  const errors = await renderHomePage(Page)
  await act(async () => {
    fireEvent.click(screen.getByText('吉他'))
    await sleep(150)
  })
  const names = menuNames()
  const kept = names.includes('← 返回') && names.includes('全部') && names.includes('电吉他') ? 1 : 0
  await act(async () => {
    fireEvent.click(screen.getByText('全部'))
    await sleep(150)
  })
  const lastRequest = instrumentRequests[instrumentRequests.length - 1] || ''
  const result = {
    kept,
    parentFilter: lastRequest.includes(`category_id=${DEFAULT_CATEGORY}`) ? 1 : 0,
    errors,
  }
  cleanup()
  return result
}

describe('#3080 H5 default category landing', () => {
  beforeEach(() => {
    vi.restoreAllMocks()
  })

  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
  })

  it('R2 gates the list on the category request, drops 「全部」 and lands on the first top category', async () => {
    const result = await runLandingScenario(H5Home)
    emitTokens({
      H5_NO_ALL_TAB: result.noAllTab,
      H5_FIRST_ITEM_DEFAULT: result.firstIsDefault,
      H5_DEFAULT_REQUEST_HAS_CATEGORY: result.defaultRequestHasCategory,
      H5_ONLY_ONE_LIST_REQUEST: result.onlyOneListRequest,
      H5_INSTRUMENTS_BEFORE_CATEGORIES: result.requestsBeforeCategories,
      H5_SKELETON_BARS: result.skeletonBars,
    })
    expect(result.errors, result.errors.join('\n\n')).toEqual([])
    expect(result.noAllTab).toBe(1)
    expect(result.firstIsDefault).toBe(1)
    expect(result.defaultRequestHasCategory).toBe(1)
    expect(result.onlyOneListRequest).toBe(1)
    expect(result.requestsBeforeCategories).toBe(0)
    expect(result.skeletonBars).toBe(4)
  })

  it('R2 falls back to the whole library with a hint when the category request fails', async () => {
    const result = await runFailScenario(H5Home)
    emitTokens({
      H5_FAIL_FALLBACK_NO_CATEGORY: result.fallbackNoCategory,
      H5_FAIL_HINT: result.hint,
      H5_FAIL_LIST_NONEMPTY: result.listNonEmpty,
    })
    expect(result.errors, result.errors.join('\n\n')).toEqual([])
    expect(result.fallbackNoCategory).toBe(1)
    expect(result.hint).toBe(1)
    expect(result.listNonEmpty).toBe(1)
  })

  it('R2 shows the empty state and skips the list request when the category collection is empty', async () => {
    const result = await runEmptyCategoriesScenario(H5Home)
    emitTokens({
      H5_EMPTY_CATEGORY_NO_REQUEST: result.requests === 0 ? 1 : 0,
      H5_EMPTY_CATEGORY_TEXT: result.text,
    })
    expect(result.errors, result.errors.join('\n\n')).toEqual([])
    expect(result.requests).toBe(0)
    expect(result.text).toBe(1)
  })

  it('R2 names the empty list of a category instead of the generic empty text', async () => {
    installHomeFetch({ instruments: 'none' })
    const errors = await renderHomePage(H5Home)
    const token = screen.queryByText('该分类暂无可用乐器') ? 1 : 0
    emitTokens({ H5_EMPTY_CATEGORY_INSTRUMENTS_TEXT: token })
    expect(errors, errors.join('\n\n')).toEqual([])
    expect(token).toBe(1)
    cleanup()
  })

  it('R2 keeps the sub-menu 「全部」 and filters by the parent category', async () => {
    const result = await runSubmenuScenario(H5Home)
    emitTokens({
      H5_SUBMENU_ALL_KEPT: result.kept,
    })
    expect(result.errors, result.errors.join('\n\n')).toEqual([])
    expect(result.kept).toBe(1)
    expect(result.parentFilter).toBe(1)
  })

  it('R2 keeps the URL empty by default, writes it on click and resolves deep links', async () => {
    // 1) 无参进入：默认分类不得写入 URL。
    installHomeFetch()
    let errors = await renderHomePage(H5Home, '/')
    const defaultEmpty = screen.getByTestId('loc').textContent === '' ? 1 : 0
    cleanup()

    // 2) 主动点第二个一级分类：URL 写入该分类，列表按该分类过滤。
    installHomeFetch()
    errors = errors.concat(await renderHomePage(H5Home, '/'))
    await act(async () => {
      fireEvent.click(screen.getByText('钢琴'))
      await sleep(150)
    })
    const search = screen.getByTestId('loc').textContent
    const lastRequest = instrumentRequests[instrumentRequests.length - 1] || ''
    const clickWritten = search.includes(`category_id=${SECOND_CATEGORY}`) ? 1 : 0
    const clickFiltered = lastRequest.includes(`category_id=${SECOND_CATEGORY}`) ? 1 : 0
    cleanup()

    // 3) 二级分类深链：直接按该分类过滤，不先拉默认分类。
    installHomeFetch()
    errors = errors.concat(await renderHomePage(H5Home, `/?category_id=${SECOND_LEVEL_CATEGORY}`))
    const deepRequests = instrumentRequests.slice()
    const deepLink = (
      deepRequests.length === 1
      && deepRequests[0].includes(`category_id=${SECOND_LEVEL_CATEGORY}`)
    ) ? 1 : 0
    cleanup()

    // 4) 已删除/非法分类 id：回落默认分类，URL 不改写。
    installHomeFetch()
    errors = errors.concat(await renderHomePage(H5Home, '/?category_id=cat-gone'))
    const invalidRequests = instrumentRequests.slice()
    const invalidFallback = (
      invalidRequests.length === 1
      && invalidRequests[0].includes(`category_id=${DEFAULT_CATEGORY}`)
    ) ? 1 : 0
    cleanup()

    emitTokens({
      H5_URL_DEFAULT_EMPTY: defaultEmpty,
      H5_URL_CLICK_WRITTEN: clickWritten && clickFiltered ? 1 : 0,
      H5_URL_DEEP_LINK: deepLink,
      H5_INVALID_URL_FALLS_BACK: invalidFallback,
    })
    expect(errors, errors.join('\n\n')).toEqual([])
    expect(defaultEmpty).toBe(1)
    expect(clickWritten).toBe(1)
    expect(clickFiltered).toBe(1)
    expect(deepLink).toBe(1)
    expect(invalidFallback).toBe(1)
  })
})

describe('#3080 weapp default category landing', () => {
  beforeEach(() => {
    vi.restoreAllMocks()
  })

  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
  })

  it('R2 mirrors the H5 landing contract on weapp', async () => {
    const result = await runLandingScenario(WeappHome)
    emitTokens({
      WEAPP_NO_ALL_TAB: result.noAllTab,
      WEAPP_FIRST_ITEM_DEFAULT: result.firstIsDefault,
      WEAPP_DEFAULT_REQUEST_HAS_CATEGORY: result.defaultRequestHasCategory,
      WEAPP_INSTRUMENTS_BEFORE_CATEGORIES: result.requestsBeforeCategories,
      WEAPP_SKELETON_BARS: result.skeletonBars,
    })
    expect(result.errors, result.errors.join('\n\n')).toEqual([])
    expect(result.noAllTab).toBe(1)
    expect(result.firstIsDefault).toBe(1)
    expect(result.defaultRequestHasCategory).toBe(1)
    expect(result.requestsBeforeCategories).toBe(0)
    expect(result.skeletonBars).toBe(4)
    // 断言-only（合同无 WEAPP_ONLY_ONE_LIST_REQUEST 行，不新增 token）
    expect(result.onlyOneListRequest).toBe(1)
  })

  it('R2 mirrors the H5 failure fallback and empty state on weapp', async () => {
    const failed = await runFailScenario(WeappHome)
    const empty = await runEmptyCategoriesScenario(WeappHome)
    emitTokens({
      WEAPP_FAIL_FALLBACK_NO_CATEGORY: failed.fallbackNoCategory,
      WEAPP_FAIL_HINT: failed.hint,
      WEAPP_EMPTY_CATEGORY_TEXT: empty.text,
      WEAPP_EMPTY_CATEGORY_NO_REQUEST: empty.requests === 0 ? 1 : 0,
    })
    expect(failed.errors, failed.errors.join('\n\n')).toEqual([])
    expect(empty.errors, empty.errors.join('\n\n')).toEqual([])
    expect(failed.fallbackNoCategory).toBe(1)
    expect(failed.hint).toBe(1)
    // 断言-only：合同无 WEAPP_FAIL_LIST_NONEMPTY（不新增 token）
    expect(failed.listNonEmpty).toBe(1)
    expect(empty.text).toBe(1)
    expect(empty.requests).toBe(0)
  })

  it('R2 names the empty list of a category on weapp', async () => {
    // 断言-only：合同无 WEAPP_EMPTY_CATEGORY_INSTRUMENTS_TEXT（不新增 token）
    installHomeFetch({ instruments: 'none' })
    const errors = await renderHomePage(WeappHome)
    expect(errors, errors.join('\n\n')).toEqual([])
    expect(screen.queryByText('该分类暂无可用乐器')).toBeTruthy()
    cleanup()
  })

  it('R2 keeps the weapp sub-menu 「全部」', async () => {
    const result = await runSubmenuScenario(WeappHome)
    emitTokens({ WEAPP_SUBMENU_ALL_KEPT: result.kept })
    expect(result.errors, result.errors.join('\n\n')).toEqual([])
    expect(result.kept).toBe(1)
    expect(result.parentFilter).toBe(1)
  })
})

// PARITY_DIFFS is derived from the two landing runs, never hand-filled: the same
// scenario is re-executed on both implementations and the semantic fields are
// compared one by one.
describe('#3080 cross-platform parity', () => {
  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
  })

  it('R2 reports zero behavioural differences between H5 and weapp', async () => {
    const h5 = await runLandingScenario(H5Home)
    const weapp = await runLandingScenario(WeappHome)
    const pairs = [
      ['noAllTab', h5.noAllTab, weapp.noAllTab],
      ['firstIsDefault', h5.firstIsDefault, weapp.firstIsDefault],
      ['defaultRequestHasCategory', h5.defaultRequestHasCategory, weapp.defaultRequestHasCategory],
      ['requestsBeforeCategories', h5.requestsBeforeCategories, weapp.requestsBeforeCategories],
      ['skeletonBars', h5.skeletonBars, weapp.skeletonBars],
      ['onlyOneListRequest', h5.onlyOneListRequest, weapp.onlyOneListRequest],
    ]
    const diffs = pairs.filter(([, left, right]) => left !== right)
    if (diffs.length > 0) {
      console.log(`PARITY_DIFF_DETAIL=${diffs.map(([name]) => name).join(',')}`)
    }
    emitTokens({ PARITY_DIFFS: diffs.length })
    expect(h5.errors, h5.errors.join('\n\n')).toEqual([])
    expect(weapp.errors, weapp.errors.join('\n\n')).toEqual([])
    expect(diffs).toEqual([])
  })
})
