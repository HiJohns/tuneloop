import { appendFileSync } from 'node:fs'
import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest'
import { act, cleanup, fireEvent, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import Taro from '@tarojs/taro'

import H5Home from '../../src/pages/Home'
import WeappHome from '../../src/pages-weapp/Home'
import * as homeSortModule from '../../src/utils/homeSort'
import {
  SORT_MODE,
  SORT_LABEL,
  SORT_PAGE_SIZE,
  SORT_QUERY,
  HOME_LIST_FIELDS,
  HOME_CARD_FIELDS,
  nextSortMode,
  computeMenuAvailWidth,
  getHomeDisplayPrice,
  normalizeHomeInstrumentPages,
  shouldFetchNextPage,
  trimHomeInstrument,
} from '../../src/utils/homeSort'
import { captureRender } from './harness'
import { t } from '../../src/i18n'

// =============================================================================
// #3048 — 排序 owner 迁到服务端后的首页价格模式契约。
//
// 旧语义（#2993）：价格模式 `pageSize=100` 全量分页 + 客户端 `sortHomeInstruments`，
// 并发取数 "3 请求 / 2 轮"。新语义：价格模式带 `sort=price_asc|price_desc` 的
// **50/页无限滚动**，顺序由服务端决定，前端不再持有第二套排序实现。
//
// fetch mock 就是「服务端」：它按 `sort` 参数返回对应序列，因此断言「DOM 顺序 ==
// 服务端给该 mode 的序列」即可证明顺序来源，而不是客户端重排。
// =============================================================================

const CATEGORIES = [
  { id: 'cat-guitar', name: '吉他', parent_id: null, sort: 1 },
  { id: 'cat-piano', name: '钢琴', parent_id: null, sort: 2 },
]

const INSTRUMENTS = [
  {
    id: 'high',
    sn: 'SN-B',
    name: '高价琴',
    category_name: '吉他',
    stock_status: 'available',
    daily_rate_cents: 3000,
    pricing: JSON.stringify({ tiers: [{ days_max: 7, daily_rate: 30 }] }),
    images: [],
  },
  {
    id: 'rented',
    sn: 'SN-D',
    name: '租赁琴',
    category_name: '吉他',
    stock_status: 'rented',
    daily_rate_cents: 900,
    pricing: JSON.stringify({ tiers: [{ days_max: 7, daily_rate: 9 }] }),
    images: [],
  },
  {
    id: 'low',
    sn: 'SN-A',
    name: '低价琴',
    category_name: '吉他',
    stock_status: 'available',
    daily_rate_cents: 1000,
    pricing: JSON.stringify({ tiers: [{ days_max: 7, daily_rate: 6 }] }),
    images: [],
  },
  {
    id: 'unpriced',
    sn: 'SN-C',
    name: '无价琴',
    category_name: '吉他',
    stock_status: 'available',
    daily_rate_cents: 0,
    pricing: '',
    images: [],
  },
  {
    id: 'tie',
    sn: 'SN-E',
    name: '同价琴',
    category_name: '吉他',
    stock_status: 'available',
    daily_rate_cents: 600,
    pricing: JSON.stringify({ tiers: [{ days_max: 7, daily_rate: 6 }] }),
    images: [],
  },
]

const DEFAULT_ORDER = ['高价琴', '租赁琴', '低价琴', '无价琴', '同价琴']
const ASC_ORDER = ['低价琴', '同价琴', '高价琴', '无价琴', '租赁琴']
const DESC_ORDER = ['高价琴', '低价琴', '同价琴', '无价琴', '租赁琴']
// 第 2 页独有行：若旧分页响应被合并，它会出现在 DOM 末尾（顺序/分类都错）。
const STALE_PAGE_ITEM = {
  id: 'stale-page-2',
  sn: 'SN-Z',
  name: '旧页琴',
  category_name: '吉他',
  stock_status: 'available',
  daily_rate_cents: 1200,
  pricing: '',
  images: [],
}
const ALL_NAMES = new Set([...DEFAULT_ORDER, ...ASC_ORDER, ...DESC_ORDER, STALE_PAGE_ITEM.name])

// 服务端排序契约（#3047）：`sort=` 决定序列，缺省保持原序。
const SERVER_ORDERS = {
  '': DEFAULT_ORDER,
  price_asc: ASC_ORDER,
  price_desc: DESC_ORDER,
}

let instrumentRequests = []
let serverOrders = SERVER_ORDERS
let failingSort = ''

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

function byName(name) {
  return INSTRUMENTS.find(item => item.name === name)
}

function installHomeFetch(options = {}) {
  instrumentRequests = []
  serverOrders = options.orders || SERVER_ORDERS
  failingSort = options.failingSort || ''
  globalThis.fetch = vi.fn(async (input) => {
    const url = String(input)
    if (url.includes('/public/categories')) return response({ list: CATEGORIES })
    if (url.includes('/public/banners')) return response({ list: [] })
    if (url.includes('/public/instruments?')) {
      instrumentRequests.push(url)
      const parsed = new URL(url, 'http://localhost')
      const sort = parsed.searchParams.get('sort') || ''
      const category = parsed.searchParams.get('category_id')
      const pageSize = Number(parsed.searchParams.get('pageSize')) || 0
      if (failingSort && sort === failingSort) {
        return { ...response({}), json: async () => ({ code: 50000, message: 'failed' }) }
      }
      const names = serverOrders[sort] || serverOrders[''] || DEFAULT_ORDER
      const list = names.map(byName).filter(Boolean)
      // #3080 F1: 默认落点是 cat-guitar（第一个一级分类），只有 cat-piano 收窄。
      const visible = category === 'cat-piano' ? list.filter(item => item.id === 'high') : list
      return response({ list: visible, total: visible.length, page: 1, pageSize })
    }
    return response({ list: [] })
  })
}

function setViewportWidth(width) {
  Object.defineProperty(window, 'innerWidth', { writable: true, configurable: true, value: width })
  Object.defineProperty(window, 'innerHeight', { writable: true, configurable: true, value: 667 })
}

// R2b（审计 Bug 1）：第 2 页响应被有意挂起，等切换排序/分类之后才 resolve ——
// 这正是「旧 append 混入新列表」的竞态窗口。返回 release() 让用例控制时序。
function installHeldAppendFetch() {
  instrumentRequests = []
  serverOrders = SERVER_ORDERS
  failingSort = ''
  let release
  const held = new Promise(resolve => { release = () => resolve() })
  const TOTAL = 120
  globalThis.fetch = vi.fn(async (input) => {
    const url = String(input)
    if (url.includes('/public/categories')) return response({ list: CATEGORIES })
    if (url.includes('/public/banners')) return response({ list: [] })
    if (!url.includes('/public/instruments?')) return response({ list: [] })
    instrumentRequests.push(url)
    const parsed = new URL(url, 'http://localhost')
    const sort = parsed.searchParams.get('sort') || ''
    const category = parsed.searchParams.get('category_id')
    const page = Number(parsed.searchParams.get('page')) || 1
    let list = (serverOrders[sort] || serverOrders[''] || DEFAULT_ORDER).map(byName).filter(Boolean)
    // #3080 F2: 默认分类 cat-guitar 返回完整序列；只有 cat-piano 收窄。
    if (category === 'cat-piano') list = list.filter(item => item.id === 'high')
    if (page > 1) {
      if (category !== 'cat-piano' && !sort) {
        // 默认模式的第 2 页：挂起，直到用例显式放行。
        await held
        list = [STALE_PAGE_ITEM]
      } else {
        list = []
      }
    }
    return response({ list, total: TOTAL, page, pageSize: 50 })
  })
  return release
}

function pageOf(url) {
  return Number(new URL(url, 'http://localhost').searchParams.get('page')) || 0
}

// 触底滚动：H5 读 e.detail ?? e.target，weapp 读 e.detail，两条路径都给全。
async function triggerLoadMore(selector) {
  // weapp 的滚动收尾会跑 Taro.createSelectorQuery()（stub 未实现）；这里给一个
  // 只回显 scrollTop 的替身，避免用例结束后抛 uncaught exception。
  if (typeof Taro.createSelectorQuery !== 'function') {
    Taro.createSelectorQuery = () => ({
      select: () => ({ scrollOffset: () => ({ exec: () => {} }) }),
    })
  }
  const el = document.querySelector(selector)
  expect(el).toBeTruthy()
  const event = new CustomEvent('scroll', { bubbles: true })
  Object.defineProperty(event, 'detail', { value: { scrollTop: 700, scrollHeight: 1000 } })
  await act(async () => {
    el.dispatchEvent(event)
    await sleep(80)
  })
}

function sleep(ms) {
  return new Promise(resolve => setTimeout(resolve, ms))
}

async function renderHome(Page) {
  window.history.replaceState({}, '', '/')
  const errors = await captureRender(
    <MemoryRouter initialEntries={['/']}>
      <Routes>
        <Route path="/" element={<Page />} />
      </Routes>
    </MemoryRouter>,
    100
  )
  expect(errors, errors.join('\n\n')).toEqual([])
}

// DOM 出现顺序（不去重、不排序）：顺序断言只能用它，集合相等不能证明顺序。
function visibleOrder() {
  return Array.from(document.querySelectorAll('span'))
    .map(node => node.textContent)
    .filter(text => ALL_NAMES.has(text))
}

function sortPill(label = SORT_LABEL[SORT_MODE.DEFAULT]) {
  const text = screen.getByText(label)
  const pill = text.closest('div')
  expect(pill).toBeTruthy()
  return pill
}

async function clickSort(label) {
  const pill = sortPill(label)
  await act(async () => {
    fireEvent.click(pill)
    await sleep(80)
  })
}

async function clickCategory(name) {
  await act(async () => {
    fireEvent.click(screen.getByText(name))
    await sleep(80)
  })
}

function requestsSince(mark) {
  return instrumentRequests.slice(mark)
}

function sortParamOf(url) {
  return new URL(url, 'http://localhost').searchParams.get('sort') || ''
}

function fieldsParamOf(url) {
  return new URL(url, 'http://localhost').searchParams.get('fields') || ''
}

function emitTokens(tokens) {
  // Console output is the primary channel (verify-3048.sh greps it), but
  // vitest can interleave/drop per-test stdout — mirror the tokens into
  // $VERIFY_TOKEN_FILE when the runner provides one.
  const lines = Object.entries(tokens).map(([key, value]) => `${key}=${value}`)
  for (const line of lines) console.log(line)
  const target = typeof process !== 'undefined' ? process.env && process.env.VERIFY_TOKEN_FILE : ''
  if (target) {
    try { appendFileSync(target, `${lines.join('\n')}\n`) } catch { /* evidence mirror is best-effort */ }
  }
}

describe('homeSort', () => {
  it('cycles default → asc → desc → default', () => {
    expect(nextSortMode(SORT_MODE.DEFAULT)).toBe(SORT_MODE.ASC)
    expect(nextSortMode(SORT_MODE.ASC)).toBe(SORT_MODE.DESC)
    expect(nextSortMode(SORT_MODE.DESC)).toBe(SORT_MODE.DEFAULT)
  })

  it('computes the category viewport for 375/320 widths', () => {
    expect(computeMenuAvailWidth(375)).toBe(291)
    expect(computeMenuAvailWidth(320)).toBe(236)
    expect(computeMenuAvailWidth(0)).toBe(0)
  })

  it('uses the tier minimum first and falls back to daily_rate_cents', () => {
    expect(getHomeDisplayPrice(INSTRUMENTS[2])).toEqual({ value: 6, showFrom: true })
    expect(getHomeDisplayPrice({ daily_rate_cents: 750 })).toEqual({ value: 7.5, showFrom: false })
    expect(getHomeDisplayPrice(INSTRUMENTS[3])).toEqual({ value: null, showFrom: false })
  })

  it('fetches the next page only while total remains and below the cap', () => {
    // F8（#3048）：分页粒度 50（服务端排序后不再有 100/页的全量页）。
    expect(SORT_PAGE_SIZE).toBe(50)
    expect(shouldFetchNextPage({ page: 1, pageSize: 50, total: 120, received: 50 })).toBe(true)
    expect(shouldFetchNextPage({ page: 2, pageSize: 50, total: 120, received: 100 })).toBe(true)
    expect(shouldFetchNextPage({ page: 3, pageSize: 50, total: 120, received: 120 })).toBe(false)
    expect(shouldFetchNextPage({ page: 100, pageSize: 50, total: 20000, received: 4950 })).toBe(false)
    expect(shouldFetchNextPage({ page: 1, pageSize: 50, total: 0, received: 0 })).toBe(false)
  })

  it('deduplicates and filters archived/lost without mutating pages', () => {
    const pages = [
      [INSTRUMENTS[0], INSTRUMENTS[2]],
      [INSTRUMENTS[2], { id: 'archived', stock_status: 'archived' }, { id: 'lost', stock_status: 'lost' }, INSTRUMENTS[4]],
    ]
    const before = pages.map(page => [...page])
    expect(normalizeHomeInstrumentPages(pages).map(item => item.id)).toEqual(['high', 'low', 'tie'])
    expect(pages).toEqual(before)
  })

  it('maps each price mode onto the server sort query (no client-side ordering)', () => {
    // F2（#3048）：排序 owner = 服务端。前端只保留 mode → query 的翻译表。
    expect(SORT_QUERY[SORT_MODE.ASC]).toBe('price_asc')
    expect(SORT_QUERY[SORT_MODE.DESC]).toBe('price_desc')
    expect(SORT_QUERY[SORT_MODE.DEFAULT]).toBeUndefined()
    // 客户端排序与全量页计划已退役（D1）：不得再次出现导出。
    const exported = Object.keys(homeSortModule)
    expect(exported).not.toContain('sortHomeInstruments')
    expect(exported).not.toContain('planPriceFetchPages')
  })
})

describe('H5 home price sort (server-side ordering)', () => {
  beforeEach(() => {
    setViewportWidth(375)
    installHomeFetch()
  })

  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
    setViewportWidth(375)
  })

  it('R1 switches to the server order in ONE paginated request (sort + 50/page)', async () => {
    await renderHome(H5Home)
    expect(visibleOrder()).toEqual(DEFAULT_ORDER)
    expect(instrumentRequests.length).toBe(1)
    expect(instrumentRequests[0]).toContain('pageSize=50')
    // #3080 F5: 无参进入必须落到第一个一级分类，且不因解析默认分类多一个请求。
    expect(instrumentRequests[0]).toContain('category_id=cat-guitar')
    expect(sortParamOf(instrumentRequests[0])).toBe('')

    const mark = instrumentRequests.length
    await clickSort(SORT_LABEL[SORT_MODE.DEFAULT])
    const priceRequests = requestsSince(mark)
    const pageSizes = priceRequests.map(url => Number(new URL(url, 'http://localhost').searchParams.get('pageSize')) || 0)

    const firstFieldsOk = instrumentRequests.length > 0
      && fieldsParamOf(instrumentRequests[0]) === HOME_LIST_FIELDS
    const priceFieldsOk = priceRequests.length === 1
      && fieldsParamOf(priceRequests[0]) === HOME_LIST_FIELDS
    const tokens = {
      R1_PRICE_REQUESTS: priceRequests.length,
      R1_SORT_PARAM: priceRequests.some(url => sortParamOf(url) === 'price_asc') ? 1 : 0,
      // 合同（R3）要求该 token 就是分页粒度本身（50），不是布尔标记。
      R1_PAGE_SIZE: pageSizes.length === 1 ? pageSizes[0] : 0,
      FIELDS_SUMMARY_FIRST: (firstFieldsOk && priceFieldsOk) ? 1 : 0,
    }
    tokens.R1_OK = (
      tokens.R1_PRICE_REQUESTS === 1
      && tokens.R1_SORT_PARAM === 1
      && tokens.R1_PAGE_SIZE === SORT_PAGE_SIZE
    ) ? 1 : 0
    emitTokens(tokens)

    // 顺序来自服务端：DOM 必须逐位等于 price_asc 序列。
    expect(visibleOrder()).toEqual(ASC_ORDER)
    expect(screen.getByText(SORT_LABEL[SORT_MODE.ASC])).toBeTruthy()

    // desc 是另一个 mode → 必须重新请求（不得复用 asc 的响应）。
    const descMark = instrumentRequests.length
    await clickSort(SORT_LABEL[SORT_MODE.ASC])
    const descRequests = requestsSince(descMark)
    expect(descRequests.length).toBe(1)
    expect(sortParamOf(descRequests[0])).toBe('price_desc')
    expect(visibleOrder()).toEqual(DESC_ORDER)

    // 回到默认模式：内容恢复原序（命中实例缓存或重新取数都允许，但顺序必须正确）。
    await clickSort(SORT_LABEL[SORT_MODE.DESC])
    expect(visibleOrder()).toEqual(DEFAULT_ORDER)
    expect(screen.getByText(SORT_LABEL[SORT_MODE.DEFAULT])).toBeTruthy()
  })

  it('R1 keeps the mode when switching category and resets on remount', async () => {
    await renderHome(H5Home)
    await clickSort(SORT_LABEL[SORT_MODE.DEFAULT])
    expect(visibleOrder()).toEqual(ASC_ORDER)

    const mark = instrumentRequests.length
    await clickCategory('钢琴')
    const categoryRequests = requestsSince(mark)
    expect(categoryRequests.length).toBeGreaterThan(0)
    expect(categoryRequests[categoryRequests.length - 1]).toContain('category_id=cat-piano')
    expect(sortParamOf(categoryRequests[categoryRequests.length - 1])).toBe('price_asc')
    expect(screen.getByText(SORT_LABEL[SORT_MODE.ASC])).toBeTruthy()

    cleanup()
    installHomeFetch()
    await renderHome(H5Home)
    expect(screen.getByText(SORT_LABEL[SORT_MODE.DEFAULT])).toBeTruthy()
    expect(visibleOrder()).toEqual(DEFAULT_ORDER)
  })

  it('R2 rolls back the label and keeps the list when the price request fails', async () => {
    const alertSpy = vi.spyOn(window, 'alert').mockImplementation(() => {})
    await renderHome(H5Home)
    failingSort = 'price_asc'

    await clickSort(SORT_LABEL[SORT_MODE.DEFAULT])

    // 审计 Bug 4：toast 必须逐字断言（dialog.toast 经 t() 处理，按真实输出比对），
    // 只数「alert 被调过」会让改错文案也判绿。
    const toastText = alertSpy.mock.calls.length > 0 ? alertSpy.mock.calls[0][0] : ''
    const expectedToast = t('排序失败，请重试')
    const tokens = {
      R2_LABEL: screen.queryByText(SORT_LABEL[SORT_MODE.DEFAULT]) ? 1 : 0,
      R2_LIST: visibleOrder().join(',') === DEFAULT_ORDER.join(',') ? 1 : 0,
      R2_TOAST: alertSpy.mock.calls.length > 0 ? 1 : 0,
      R2_TOAST_EXACT: toastText === expectedToast ? 1 : 0,
      R2_TOAST_TEXT: toastText,
    }
    tokens.R2_ROLLBACK = (
      tokens.R2_LABEL === 1 && tokens.R2_LIST === 1 && tokens.R2_TOAST === 1 && tokens.R2_TOAST_EXACT === 1
    ) ? 1 : 0
    emitTokens(tokens)

    expect(toastText).toBe(expectedToast)
    expect(tokens).toEqual({
      R2_LABEL: 1,
      R2_LIST: 1,
      R2_TOAST: 1,
      R2_TOAST_EXACT: 1,
      R2_TOAST_TEXT: expectedToast,
      R2_ROLLBACK: 1,
    })
  })
})

describe('weapp home price sort (server-side ordering)', () => {
  beforeEach(() => {
    setViewportWidth(375)
    installHomeFetch()
  })

  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
    setViewportWidth(375)
  })

  it('uses the same one-request server-sorted contract as H5', async () => {
    await renderHome(WeappHome)
    expect(visibleOrder()).toEqual(DEFAULT_ORDER)
    expect(instrumentRequests.length).toBe(1)
    expect(instrumentRequests[0]).toContain('pageSize=50')
    // #3080 F5: 两端同一条默认落点契约。
    expect(instrumentRequests[0]).toContain('category_id=cat-guitar')

    const mark = instrumentRequests.length
    await clickSort(SORT_LABEL[SORT_MODE.DEFAULT])
    const priceRequests = requestsSince(mark)
    const sortOk = priceRequests.length === 1
      && sortParamOf(priceRequests[0]) === 'price_asc'
      && priceRequests[0].includes('pageSize=50')
    const orderOk = visibleOrder().join(',') === ASC_ORDER.join(',')

    const firstFieldsOk = instrumentRequests.length > 0
      && fieldsParamOf(instrumentRequests[0]) === HOME_LIST_FIELDS
    const priceFieldsOk = priceRequests.length === 1
      && fieldsParamOf(priceRequests[0]) === HOME_LIST_FIELDS
    const tokens = {
      WEAPP_PRICE_REQUESTS: priceRequests.length,
      WEAPP_SORT_PARAM: sortParamOf(priceRequests[0] || '') === 'price_asc' ? 1 : 0,
      WEAPP_ORDER_FROM_SERVER: orderOk ? 1 : 0,
      WEAPP_FIELDS_SUMMARY: (firstFieldsOk && priceFieldsOk) ? 1 : 0,
    }
    // 两端同一条契约（D5：三态/口径/分页/回退语义一致）。
    tokens.WEAPP_PARITY = (sortOk && orderOk) ? 1 : 0
    emitTokens(tokens)

    expect(tokens.WEAPP_PARITY).toBe(1)
    expect(visibleOrder()).toEqual(ASC_ORDER)
    expect(screen.getByText(SORT_LABEL[SORT_MODE.ASC])).toBeTruthy()

    await clickCategory('钢琴')
    expect(screen.getByText(SORT_LABEL[SORT_MODE.ASC])).toBeTruthy()
    expect(instrumentRequests[instrumentRequests.length - 1]).toContain('category_id=cat-piano')
  })
})

describe('home price sort layout', () => {
  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
    setViewportWidth(375)
  })

  it('keeps the 52px pill clear of the category viewport at 375 and 320', async () => {
    installHomeFetch()
    setViewportWidth(375)
    await renderHome(H5Home)
    const wideScroller = Array.from(document.querySelectorAll('div')).find(node => node.style.width === '291px')
    const widePill = Array.from(document.querySelectorAll('div')).find(node => node.style.width === '52px' && node.style.position === 'absolute')
    expect(wideScroller).toBeTruthy()
    expect(widePill).toBeTruthy()
    expect(16 + 291).toBeLessThanOrEqual(375 - 8 - 52)

    cleanup()
    installHomeFetch()
    setViewportWidth(320)
    await renderHome(H5Home)
    const narrowScroller = Array.from(document.querySelectorAll('div')).find(node => node.style.width === '236px')
    const narrowPill = Array.from(document.querySelectorAll('div')).find(node => node.style.width === '52px' && node.style.position === 'absolute')
    expect(narrowScroller).toBeTruthy()
    expect(narrowPill).toBeTruthy()
    expect(16 + 236).toBeLessThanOrEqual(320 - 8 - 52)
  })

  it('keeps the 52px pill clear of the category viewport in weapp at 375 and 320', async () => {
    const renderWeappAt = async (width) => {
      vi.spyOn(Taro, 'getSystemInfoSync').mockReturnValue({
        windowWidth: width,
        windowHeight: 667,
        statusBarHeight: 20,
        platform: 'devtools',
      })
      vi.spyOn(Taro, 'getMenuButtonBoundingClientRect').mockReturnValue({
        top: 10,
        height: 32,
        right: width - 10,
        left: width - 75,
        width: 65,
      })
      installHomeFetch()
      await renderHome(WeappHome)
    }
    const findWidth = (width) => Array.from(document.querySelectorAll('div')).find(node => node.style.width === width)
    const findPill = () => Array.from(document.querySelectorAll('div')).find(node => node.style.width === '52px' && node.style.position === 'absolute')

    await renderWeappAt(375)
    expect(findWidth('291px')).toBeTruthy()
    expect(findPill()).toBeTruthy()
    expect(16 + 291).toBeLessThanOrEqual(375 - 8 - 52)

    cleanup()
    await renderWeappAt(320)
    expect(findWidth('236px')).toBeTruthy()
    expect(findPill()).toBeTruthy()
    expect(16 + 236).toBeLessThanOrEqual(320 - 8 - 52)
  })
})

// =============================================================================
// #3048 — 实例缓存（键含 mode）、失效、顺序来源。
// =============================================================================

describe('#3048 cache key + invalidation + order provenance', () => {
  beforeEach(() => {
    setViewportWidth(375)
    installHomeFetch()
  })

  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
    setViewportWidth(375)
  })

  it('R4 serves a repeated switch to an already loaded mode from the instance cache', async () => {
    const runScoped = async (Page) => {
      installHomeFetch()
      await renderHome(Page)
      await clickSort(SORT_LABEL[SORT_MODE.DEFAULT])   // → asc（1 请求）
      const ascOrder = visibleOrder()

      const otherMark = instrumentRequests.length
      await clickSort(SORT_LABEL[SORT_MODE.ASC])       // → desc（不同 mode：必须请求）
      const otherModeHits = requestsSince(otherMark).length === 0 ? 1 : 0
      const descOrder = visibleOrder()

      const sameMark = instrumentRequests.length
      await clickSort(SORT_LABEL[SORT_MODE.DESC])      // → default（已缓存）
      const backMark = instrumentRequests.length
      await clickSort(SORT_LABEL[SORT_MODE.DEFAULT])   // → asc（已缓存，0 请求）
      const sameModeRequests = requestsSince(backMark).length
      const cacheHitOrder = visibleOrder()

      cleanup()
      return {
        otherModeHits,
        sameModeRequests,
        ascOrderOk: ascOrder.join(',') === ASC_ORDER.join(','),
        descOrderOk: descOrder.join(',') === DESC_ORDER.join(','),
        cacheHitOrderOk: cacheHitOrder.join(',') === ASC_ORDER.join(','),
      }
    }

    const h5 = await runScoped(H5Home)
    const weapp = await runScoped(WeappHome)

    const tokens = {
      R4_H5_SAME_MODE_REQUESTS: h5.sameModeRequests,
      R4_WEAPP_SAME_MODE_REQUESTS: weapp.sameModeRequests,
      R4_H5_OTHER_MODE_HITS: h5.otherModeHits,
      R4_WEAPP_OTHER_MODE_HITS: weapp.otherModeHits,
      // 合同名：同 mode 再切 0 请求；不同 mode 不得命中彼此缓存（hits=0）。
      R4_CACHE_SAME_MODE: (h5.sameModeRequests === 0 && weapp.sameModeRequests === 0) ? 1 : 0,
      R4_CACHE_OTHER_MODE: (h5.otherModeHits === 1 || weapp.otherModeHits === 1) ? 1 : 0,
    }
    tokens.R4_ORDER_STABLE = (
      h5.ascOrderOk && h5.descOrderOk && h5.cacheHitOrderOk
      && weapp.ascOrderOk && weapp.descOrderOk && weapp.cacheHitOrderOk
    ) ? 1 : 0
    emitTokens(tokens)

    expect(tokens.R4_CACHE_SAME_MODE).toBe(1)
    expect(tokens.R4_CACHE_OTHER_MODE).toBe(0)
    expect(tokens.R4_ORDER_STABLE).toBe(1)
  })

  it('R6 never serves return-to-page (weapp) or remount (H5) from the instance cache', async () => {
    const runWeapp = async () => {
      installHomeFetch()
      await renderHome(WeappHome)
      await clickSort(SORT_LABEL[SORT_MODE.DEFAULT])
      const before = instrumentRequests.length
      await act(async () => {
        Taro.__fireDidShow()
        await sleep(150)
      })
      const refetched = instrumentRequests.slice(before)
      cleanup()
      return {
        requests: refetched.length,
        sameMode: refetched.length > 0 && refetched.every(url => sortParamOf(url) === 'price_asc'),
      }
    }

    const runH5 = async () => {
      installHomeFetch()
      await renderHome(H5Home)
      await clickSort(SORT_LABEL[SORT_MODE.DEFAULT])
      cleanup()
      installHomeFetch()
      await renderHome(H5Home)
      const before = instrumentRequests.length
      await clickSort(SORT_LABEL[SORT_MODE.DEFAULT])
      const requests = requestsSince(before)
      cleanup()
      return {
        requests: requests.length,
        sortOk: requests.length === 1 && sortParamOf(requests[0]) === 'price_asc',
      }
    }

    const weapp = await runWeapp()
    const h5 = await runH5()

    const tokens = {
      R6_WEAPP_DIDSHOW_REQUESTS: weapp.requests,
      R6_H5_REMOUNT_REQUESTS: h5.requests,
      // 语义直读：1 = 返回/重挂载确实重新取数（缓存未复用）；0 = 复用了旧缓存（失败）。
      R6_INVALIDATE: (weapp.requests > 0 && weapp.sameMode && h5.sortOk) ? 1 : 0,
    }
    emitTokens(tokens)

    expect(tokens.R6_INVALIDATE).toBe(1)
  })

  it('R7 shows the order the server returned, not a client-side re-sort', async () => {
    // 负例设计：让「服务端」对 price_asc 返回一个**与客户端排序结果相反**的序列。
    // 若前端仍保留第二套排序（#2355 红线），DOM 会变回 ASC_ORDER → 断言失败。
    const invertedAsc = [...ASC_ORDER].reverse()
    const runScoped = async (Page) => {
      installHomeFetch({ orders: { '': DEFAULT_ORDER, price_asc: invertedAsc, price_desc: DESC_ORDER } })
      await renderHome(Page)
      const before = visibleOrder()
      await clickSort(SORT_LABEL[SORT_MODE.DEFAULT])
      const after = visibleOrder()
      cleanup()
      return {
        beforeOk: before.join(',') === DEFAULT_ORDER.join(','),
        followsServer: after.join(',') === invertedAsc.join(','),
        notClientSorted: after.join(',') !== ASC_ORDER.join(','),
      }
    }

    const h5 = await runScoped(H5Home)
    const weapp = await runScoped(WeappHome)

    const tokens = {
      R7_H5_FOLLOWS_SERVER: h5.followsServer ? 1 : 0,
      R7_WEAPP_FOLLOWS_SERVER: weapp.followsServer ? 1 : 0,
      R7_CLIENT_SORT_NEG: (h5.notClientSorted && weapp.notClientSorted) ? 1 : 0,
      R7_ORDER_FROM_SERVER: (
        h5.beforeOk && weapp.beforeOk
        && h5.followsServer && weapp.followsServer
        && h5.notClientSorted && weapp.notClientSorted
      ) ? 1 : 0,
    }
    emitTokens(tokens)

    expect(tokens.R7_ORDER_FROM_SERVER).toBe(1)
    expect(tokens.R7_CLIENT_SORT_NEG).toBe(1)
  })
})

// =============================================================================
// #3048 R2b（审计 Bug 1 回归）— 旧分页响应必须被丢弃。
//
// 修前缺陷：`if (!append && seq !== requestSeqRef.current) return` 让 append
// 跳过序号校验 → 「第 2 页在途 + 切排序/切分类」时旧页被 merge 进新首屏，
// 同时写进新 mode 的实例缓存。两个用例各自让第 2 页在切换之后才 resolve，
// 断言 DOM 仍逐位等于新列表（旧页独有的「旧页琴」不得出现）。
// =============================================================================

describe('#3048 R2b stale page append is dropped', () => {
  beforeEach(() => {
    setViewportWidth(375)
  })

  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
    setViewportWidth(375)
  })

  it('R2b drops an in-flight page append when the sort mode changes mid-flight', async () => {
    const runScoped = async (Page, scrollSelector) => {
      const release = installHeldAppendFetch()
      await renderHome(Page)
      expect(visibleOrder()).toEqual(DEFAULT_ORDER)

      await triggerLoadMore(scrollSelector)
      const page2Requests = instrumentRequests.filter(url => pageOf(url) === 2)
      expect(page2Requests.length).toBe(1)
      const loadMoreFieldsOk = fieldsParamOf(page2Requests[0]) === HOME_LIST_FIELDS

      // 第 2 页仍挂起时切到 价格↑
      await clickSort(SORT_LABEL[SORT_MODE.DEFAULT])
      const afterSwitch = visibleOrder()
      expect(afterSwitch).toEqual(ASC_ORDER)

      // 旧第 2 页此刻才返回 —— 必须整体丢弃（不 merge、不写缓存）
      await act(async () => { release(); await sleep(120) })
      const afterRelease = visibleOrder()
      cleanup()
      return {
        afterSwitch: afterSwitch.join(','),
        afterRelease: afterRelease.join(','),
        loadMoreFieldsOk,
      }
    }

    const h5 = await runScoped(H5Home, '.overflow-y-auto')
    const weapp = await runScoped(WeappHome, '#home-scroll')
    const expected = ASC_ORDER.join(',')

    const tokens = {
      R2B_H5_STALE_APPEND: h5.afterRelease === expected ? 1 : 0,
      R2B_WEAPP_STALE_APPEND: weapp.afterRelease === expected ? 1 : 0,
      FIELDS_SUMMARY_LOADMORE: (h5.loadMoreFieldsOk && weapp.loadMoreFieldsOk) ? 1 : 0,
    }
    emitTokens(tokens)

    expect(h5.afterSwitch).toBe(expected)
    expect(weapp.afterSwitch).toBe(expected)
    expect(tokens.R2B_H5_STALE_APPEND).toBe(1)
    expect(tokens.R2B_WEAPP_STALE_APPEND).toBe(1)
    expect(tokens.FIELDS_SUMMARY_LOADMORE).toBe(1)
  })

  it('R2b drops an in-flight page append when the category changes mid-flight', async () => {
    const runScoped = async (Page, scrollSelector) => {
      const release = installHeldAppendFetch()
      await renderHome(Page)
      expect(visibleOrder()).toEqual(DEFAULT_ORDER)

      await triggerLoadMore(scrollSelector)
      expect(instrumentRequests.filter(url => pageOf(url) === 2).length).toBe(1)

      // 第 2 页仍挂起时切到「钢琴」：新列表只有 1 条（高价琴）
      await clickCategory('钢琴')
      const afterSwitch = visibleOrder()
      expect(afterSwitch).toEqual(['高价琴'])

      await act(async () => { release(); await sleep(120) })
      const afterRelease = visibleOrder()
      cleanup()
      return { afterSwitch: afterSwitch.join(','), afterRelease: afterRelease.join(',') }
    }

    const h5 = await runScoped(H5Home, '.overflow-y-auto')
    const weapp = await runScoped(WeappHome, '#home-scroll')
    const expected = '高价琴'

    const tokens = {
      R2B_H5_STALE_CATEGORY: h5.afterRelease === expected ? 1 : 0,
      R2B_WEAPP_STALE_CATEGORY: weapp.afterRelease === expected ? 1 : 0,
    }
    emitTokens(tokens)

    expect(h5.afterSwitch).toBe(expected)
    expect(weapp.afterSwitch).toBe(expected)
    expect(tokens.R2B_H5_STALE_CATEGORY).toBe(1)
    expect(tokens.R2B_WEAPP_STALE_CATEGORY).toBe(1)
  })
})

// =============================================================================
// #3048 R2c（Round 2 审计回归）— 失败 / 被丢弃的首屏请求不得污染列表身份与提交状态。
//
// 缺陷 1（审计 Bug 1，High）：`listKeyRef` 在**请求前**就被写成新列表身份，首屏失败
// 后不回滚 → 之后 `loadMore` 的 append 被身份守卫整体丢弃 → 无限滚动静默失效。
// 缺陷 2（审计 Bug 2，Medium）：排序首屏响应被序号守卫丢弃后，调用方仍提交
// `sortMode`（胶囊标签）与回顶/计时点 → 标签与列表口径不一致。
//
// 两个用例都断言真实 DOM 顺序与胶囊文案；不新增合同 token（红绿由 VITEST_EXIT 承载）。
// =============================================================================

// 默认列表首屏成功（total=120 → 可续页）、价格↑ 首屏失败、第 2 页返回一条独有行。
function installFailSortAppendFetch() {
  instrumentRequests = []
  serverOrders = SERVER_ORDERS
  failingSort = 'price_asc'
  const TOTAL = 120
  globalThis.fetch = vi.fn(async (input) => {
    const url = String(input)
    if (url.includes('/public/categories')) return response({ list: CATEGORIES })
    if (url.includes('/public/banners')) return response({ list: [] })
    if (!url.includes('/public/instruments?')) return response({ list: [] })
    instrumentRequests.push(url)
    const parsed = new URL(url, 'http://localhost')
    const sort = parsed.searchParams.get('sort') || ''
    const category = parsed.searchParams.get('category_id')
    const page = Number(parsed.searchParams.get('page')) || 1
    const pageSize = Number(parsed.searchParams.get('pageSize')) || 0
    if (failingSort && sort === failingSort) {
      return { ...response({}), json: async () => ({ code: 50000, message: 'failed' }) }
    }
    let list = (serverOrders[sort] || serverOrders[''] || DEFAULT_ORDER).map(byName).filter(Boolean)
    // #3080 F3/F4: 默认分类 cat-guitar 返回完整序列；只有 cat-piano 收窄。
    if (category === 'cat-piano') list = list.filter(item => item.id === 'high')
    if (page > 1) list = [STALE_PAGE_ITEM]
    return response({ list, total: TOTAL, page, pageSize })
  })
}

// 价格↑ 首屏挂起（由用例控制放行），其余请求立即返回。
function installHeldSortFetch() {
  instrumentRequests = []
  serverOrders = SERVER_ORDERS
  failingSort = ''
  let release
  const held = new Promise(resolve => { release = () => resolve() })
  globalThis.fetch = vi.fn(async (input) => {
    const url = String(input)
    if (url.includes('/public/categories')) return response({ list: CATEGORIES })
    if (url.includes('/public/banners')) return response({ list: [] })
    if (!url.includes('/public/instruments?')) return response({ list: [] })
    instrumentRequests.push(url)
    const parsed = new URL(url, 'http://localhost')
    const sort = parsed.searchParams.get('sort') || ''
    const category = parsed.searchParams.get('category_id')
    const pageSize = Number(parsed.searchParams.get('pageSize')) || 0
    if (sort === 'price_asc') await held
    let list = (serverOrders[sort] || serverOrders[''] || DEFAULT_ORDER).map(byName).filter(Boolean)
    // #3080 F3/F4: 默认分类 cat-guitar 返回完整序列；只有 cat-piano 收窄。
    if (category === 'cat-piano') list = list.filter(item => item.id === 'high')
    return response({ list, total: list.length + 60, page: 1, pageSize })
  })
  return release
}

describe('#3048 R2c failed or dropped sort first page must not poison the list', () => {
  beforeEach(() => {
    setViewportWidth(375)
  })

  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
    setViewportWidth(375)
  })

  it('R2c keeps paginating the visible list after the sort first page fails', async () => {
    const runScoped = async (Page, scrollSelector) => {
      installFailSortAppendFetch()
      await renderHome(Page)
      expect(visibleOrder()).toEqual(DEFAULT_ORDER)

      // 切到 价格↑：首屏 500 → 标签回滚，列表保持原状
      await clickSort(SORT_LABEL[SORT_MODE.DEFAULT])
      expect(visibleOrder()).toEqual(DEFAULT_ORDER)
      expect(screen.queryByText(SORT_LABEL[SORT_MODE.ASC])).toBeNull()

      // 失败之后继续触底：屏幕上这份列表必须仍能续页（缺陷版会静默丢弃整页）
      await triggerLoadMore(scrollSelector)
      const afterLoadMore = visibleOrder().join(',')
      cleanup()
      return afterLoadMore
    }

    const h5 = await runScoped(H5Home, '.overflow-y-auto')
    const weapp = await runScoped(WeappHome, '#home-scroll')
    const expected = [...DEFAULT_ORDER, STALE_PAGE_ITEM.name].join(',')

    expect(h5).toBe(expected)
    expect(weapp).toBe(expected)
  })

  it('R2c does not commit the sort label when the sort response is dropped', async () => {
    const runScoped = async (Page) => {
      const release = installHeldSortFetch()
      await renderHome(Page)
      expect(visibleOrder()).toEqual(DEFAULT_ORDER)

      // 价格↑ 首屏在途（挂起），随即切分类 → 可见列表变成「新分类 + 默认排序」
      await clickSort(SORT_LABEL[SORT_MODE.DEFAULT])
      await clickCategory('钢琴')
      expect(visibleOrder()).toEqual(['高价琴'])
      expect(screen.queryByText(SORT_LABEL[SORT_MODE.ASC])).toBeNull()

      // 迟到的排序响应此刻返回：已被序号守卫丢弃，胶囊标签不得提交
      await act(async () => { release(); await sleep(120) })
      const labelAfterRelease = screen.queryByText(SORT_LABEL[SORT_MODE.ASC]) ? 'asc' : 'default'
      const listAfterRelease = visibleOrder().join(',')
      cleanup()
      return { labelAfterRelease, listAfterRelease }
    }

    const h5 = await runScoped(H5Home)
    const weapp = await runScoped(WeappHome)

    expect(h5.labelAfterRelease).toBe('default')
    expect(weapp.labelAfterRelease).toBe('default')
    expect(h5.listAfterRelease).toBe('高价琴')
    expect(weapp.listAfterRelease).toBe('高价琴')
  })
})
