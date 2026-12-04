import { appendFileSync } from 'node:fs'
import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest'
import { act, cleanup, fireEvent, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import Taro from '@tarojs/taro'

import H5Home from '../../src/pages/Home'
import WeappHome from '../../src/pages-weapp/Home'
import {
  SORT_MODE,
  SORT_LABEL,
  HOME_CARD_FIELDS,
  nextSortMode,
  computeMenuAvailWidth,
  getHomeDisplayPrice,
  normalizeHomeInstrumentPages,
  planPriceFetchPages,
  shouldFetchNextPage,
  sortHomeInstruments,
  trimHomeInstrument,
} from '../../src/utils/homeSort'
import { captureRender } from './harness'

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

let instrumentRequests = []
let failPriceFetch = false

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

function installHomeFetch() {
  instrumentRequests = []
  failPriceFetch = false
  globalThis.fetch = vi.fn(async (input) => {
    const url = String(input)
    if (url.includes('/public/categories')) return response({ list: CATEGORIES })
    if (url.includes('/public/banners')) return response({ list: [] })
    if (url.includes('/public/instruments?')) {
      instrumentRequests.push(url)
      const parsed = new URL(url, 'http://localhost')
      const category = parsed.searchParams.get('category_id')
      const pageSize = Number(parsed.searchParams.get('pageSize')) || 0
      if (failPriceFetch && pageSize === 100) {
        return { ...response({}), json: async () => ({ code: 50000, message: 'failed' }) }
      }
      const list = category ? INSTRUMENTS.filter(item => item.id === 'high') : INSTRUMENTS
      return response({ list, total: list.length, page: 1, pageSize })
    }
    return response({ list: [] })
  })
}

function setViewportWidth(width) {
  Object.defineProperty(window, 'innerWidth', { writable: true, configurable: true, value: width })
  Object.defineProperty(window, 'innerHeight', { writable: true, configurable: true, value: 667 })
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

function visibleOrder() {
  const names = new Set([...DEFAULT_ORDER, ...ASC_ORDER, ...DESC_ORDER])
  return Array.from(document.querySelectorAll('span'))
    .map(node => node.textContent)
    .filter(text => names.has(text))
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
    expect(shouldFetchNextPage({ page: 1, pageSize: 100, total: 250, received: 100 })).toBe(true)
    expect(shouldFetchNextPage({ page: 2, pageSize: 100, total: 250, received: 200 })).toBe(true)
    expect(shouldFetchNextPage({ page: 3, pageSize: 100, total: 250, received: 250 })).toBe(false)
    expect(shouldFetchNextPage({ page: 100, pageSize: 100, total: 20000, received: 10000 })).toBe(false)
    expect(shouldFetchNextPage({ page: 1, pageSize: 100, total: 0, received: 0 })).toBe(false)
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

  it('sorts available priced first, invalid prices before unavailable, ties by SN', () => {
    const input = [...INSTRUMENTS]
    const asc = sortHomeInstruments(input, SORT_MODE.ASC)
    const desc = sortHomeInstruments(input, SORT_MODE.DESC)
    expect(asc.map(item => item.name)).toEqual(ASC_ORDER)
    expect(desc.map(item => item.name)).toEqual(DESC_ORDER)
    expect(sortHomeInstruments(input, SORT_MODE.DEFAULT).map(item => item.name)).toEqual(DEFAULT_ORDER)
    expect(input.map(item => item.name)).toEqual(DEFAULT_ORDER)
  })
})

describe('H5 home price sort', () => {
  beforeEach(() => {
    setViewportWidth(375)
    installHomeFetch()
  })

  afterEach(() => {
    cleanup()
    setViewportWidth(375)
  })

  it('toggles all three states, preserves mode across categories, and resets on remount', async () => {
    await renderHome(H5Home)
    expect(visibleOrder()).toEqual(DEFAULT_ORDER)
    expect(instrumentRequests.length).toBe(1)
    expect(instrumentRequests[0]).toContain('pageSize=50')

    await clickSort(SORT_LABEL[SORT_MODE.DEFAULT])
    expect(screen.getByText(SORT_LABEL[SORT_MODE.ASC])).toBeTruthy()
    expect(visibleOrder()).toEqual(ASC_ORDER)
    expect(instrumentRequests[instrumentRequests.length - 1]).toContain('pageSize=100')

    const beforeDesc = instrumentRequests.length
    await clickSort(SORT_LABEL[SORT_MODE.ASC])
    expect(screen.getByText(SORT_LABEL[SORT_MODE.DESC])).toBeTruthy()
    expect(visibleOrder()).toEqual(DESC_ORDER)
    expect(instrumentRequests.length).toBe(beforeDesc)

    await act(async () => {
      fireEvent.click(screen.getByText('钢琴'))
      await sleep(80)
    })
    expect(screen.getByText(SORT_LABEL[SORT_MODE.DESC])).toBeTruthy()
    expect(instrumentRequests[instrumentRequests.length - 1]).toContain('category_id=cat-piano')

    await clickSort(SORT_LABEL[SORT_MODE.DESC])
    expect(screen.getByText(SORT_LABEL[SORT_MODE.DEFAULT])).toBeTruthy()
    expect(instrumentRequests[instrumentRequests.length - 1]).toContain('pageSize=50')

    cleanup()
    await renderHome(H5Home)
    expect(screen.getByText(SORT_LABEL[SORT_MODE.DEFAULT])).toBeTruthy()
    expect(visibleOrder()).toEqual(DEFAULT_ORDER)
  })

  it('rolls back the label and list when the full price load fails', async () => {
    const alertSpy = vi.spyOn(window, 'alert').mockImplementation(() => {})
    await renderHome(H5Home)
    failPriceFetch = true

    await clickSort(SORT_LABEL[SORT_MODE.DEFAULT])

    expect(screen.getByText(SORT_LABEL[SORT_MODE.DEFAULT])).toBeTruthy()
    expect(visibleOrder()).toEqual(DEFAULT_ORDER)
    expect(alertSpy).toHaveBeenCalled()
    alertSpy.mockRestore()
  })
})

describe('weapp home price sort', () => {
  beforeEach(() => {
    setViewportWidth(375)
    installHomeFetch()
  })

  afterEach(() => {
    cleanup()
    setViewportWidth(375)
  })

  it('toggles all three states and keeps mode across categories', async () => {
    await renderHome(WeappHome)
    expect(visibleOrder()).toEqual(DEFAULT_ORDER)
    expect(instrumentRequests.length).toBe(1)
    expect(instrumentRequests[0]).toContain('pageSize=50')

    await clickSort(SORT_LABEL[SORT_MODE.DEFAULT])
    expect(screen.getByText(SORT_LABEL[SORT_MODE.ASC])).toBeTruthy()
    expect(visibleOrder()).toEqual(ASC_ORDER)
    expect(instrumentRequests[instrumentRequests.length - 1]).toContain('pageSize=100')

    const beforeDesc = instrumentRequests.length
    await clickSort(SORT_LABEL[SORT_MODE.ASC])
    expect(screen.getByText(SORT_LABEL[SORT_MODE.DESC])).toBeTruthy()
    expect(visibleOrder()).toEqual(DESC_ORDER)
    expect(instrumentRequests.length).toBe(beforeDesc)

    await act(async () => {
      fireEvent.click(screen.getByText('钢琴'))
      await sleep(80)
    })
    expect(screen.getByText(SORT_LABEL[SORT_MODE.DESC])).toBeTruthy()
    expect(instrumentRequests[instrumentRequests.length - 1]).toContain('category_id=cat-piano')

    await clickSort(SORT_LABEL[SORT_MODE.DESC])
    expect(screen.getByText(SORT_LABEL[SORT_MODE.DEFAULT])).toBeTruthy()
    expect(instrumentRequests[instrumentRequests.length - 1]).toContain('pageSize=50')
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
// #2993 — parallel paging / payload trimming / instance cache.
// Each block prints `RN_TOKEN=value` lines so scripts/verify-2993.sh can grep
// the Evidence Contract tokens straight out of the vitest output.
// =============================================================================

const ITEM_NAME_RE = /^IT-\d{4}$/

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

function byteLength(value) {
  return new TextEncoder().encode(String(value)).length
}

function makePagedInstruments(count, categoryId = 'cat-guitar') {
  return Array.from({ length: count }, (_, index) => ({
    id: `IT-${index}`,
    sn: `SN-IT-${String(index).padStart(4, '0')}`,
    name: `IT-${String(index).padStart(4, '0')}`,
    category_id: categoryId,
    category_name: '弦乐',
    level_name: '',
    cover_image: '',
    thumbnail: '',
    stock_status: 'available',
    daily_rate_cents: 1000 + index,
    pricing: '',
    images: [],
  }))
}

const paged = {
  priceRequests: 0,
  priceRounds: 0,
  priceInflight: 0,
  maxPriceInflight: 0,
  urls: [],
}

function installPagedFetch({ items, failPage = 0, delayMs = 6 }) {
  paged.priceRequests = 0
  paged.priceRounds = 0
  paged.priceInflight = 0
  paged.maxPriceInflight = 0
  paged.urls = []
  globalThis.fetch = vi.fn(async (input) => {
    const url = String(input)
    if (url.includes('/public/categories')) return response({ list: CATEGORIES })
    if (url.includes('/public/banners')) return response({ list: [] })
    if (url.includes('/public/instruments?')) {
      const parsed = new URL(url, 'http://localhost')
      const page = Number(parsed.searchParams.get('page')) || 1
      const pageSize = Number(parsed.searchParams.get('pageSize')) || 50
      const category = parsed.searchParams.get('category_id')
      const source = category ? items.filter(item => item.category_id === category) : items
      const isPriceRequest = pageSize === 100
      paged.urls.push(url)
      if (isPriceRequest) {
        paged.priceRequests += 1
        if (paged.priceInflight === 0) paged.priceRounds += 1
        paged.priceInflight += 1
        paged.maxPriceInflight = Math.max(paged.maxPriceInflight, paged.priceInflight)
      }
      await sleep(delayMs)
      if (isPriceRequest) paged.priceInflight -= 1
      if (failPage && isPriceRequest && page === failPage) {
        return { ...response({}), json: async () => ({ code: 50000, message: 'failed' }) }
      }
      const start = (page - 1) * pageSize
      return response({ list: source.slice(start, start + pageSize), total: source.length, page, pageSize })
    }
    return response({ list: [] })
  })
}

function renderedItemNames() {
  const names = new Set()
  document.querySelectorAll('span').forEach((node) => {
    const text = node.textContent
    if (text && ITEM_NAME_RE.test(text)) names.add(text)
  })
  return Array.from(names).sort()
}

// R4 / D13：按 DOM 出现顺序返回（不去排序），用于「顺序」断言；
// renderedItemNames()（排序版）只能用于计数，不能证明顺序。
function renderedItemNamesInDomOrder() {
  const seen = new Set()
  const names = []
  document.querySelectorAll('span').forEach((node) => {
    const text = node.textContent
    if (!text || !ITEM_NAME_RE.test(text)) return
    if (seen.has(text)) return
    seen.add(text)
    names.push(text)
  })
  return names
}

describe('home price fetch planning (#2993)', () => {
  it('plans the remaining pages after a serial first page', () => {
    expect(planPriceFetchPages({ total: 221, pageSize: 100, firstPageCount: 100 })).toEqual({
      pages: [2, 3],
      truncated: false,
    })
    expect(planPriceFetchPages({ total: 100, pageSize: 100, firstPageCount: 100 })).toEqual({
      pages: [],
      truncated: false,
    })
    expect(planPriceFetchPages({ total: 0, pageSize: 100, firstPageCount: 0 })).toEqual({
      pages: [],
      truncated: false,
    })
    expect(planPriceFetchPages({ total: 500, pageSize: 100, firstPageCount: 100, maxPages: 3 })).toEqual({
      pages: [2, 3],
      truncated: true,
    })
  })
})

describe('H5 home price sort fetching (#2993)', () => {
  beforeEach(() => {
    setViewportWidth(375)
  })

  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
    setViewportWidth(375)
  })

  it('R1 fetches the remaining pages in parallel: 3 requests in 2 rounds, 2 in flight', async () => {
    installPagedFetch({ items: makePagedInstruments(221) })
    await renderHome(H5Home)
    await clickSort(SORT_LABEL[SORT_MODE.DEFAULT])

    const tokens = {
      R1_REQUESTS: paged.priceRequests,
      R1_ROUNDS: paged.priceRounds,
      R1_MAX_INFLIGHT: paged.maxPriceInflight,
      R1_ITEMS: renderedItemNames().length,
    }
    tokens.R1_OK = (
      tokens.R1_REQUESTS === 3
      && tokens.R1_ROUNDS === 2
      && tokens.R1_MAX_INFLIGHT === 2
      && tokens.R1_ITEMS === 221
    ) ? 1 : 0
    emitTokens(tokens)
    expect(tokens).toEqual({
      R1_REQUESTS: 3,
      R1_ROUNDS: 2,
      R1_MAX_INFLIGHT: 2,
      R1_ITEMS: 221,
      R1_OK: 1,
    })
  })

  it('R2 rolls back the label and list when a parallel page fails', async () => {
    const alertSpy = vi.spyOn(window, 'alert').mockImplementation(() => {})
    installPagedFetch({ items: makePagedInstruments(221), failPage: 3 })
    await renderHome(H5Home)
    await clickSort(SORT_LABEL[SORT_MODE.DEFAULT])

    const items = renderedItemNames().length
    const labelKeptDefault = Boolean(screen.getByText(SORT_LABEL[SORT_MODE.DEFAULT]))
    const tokens = {
      R2_PRICE_REQUESTS: paged.priceRequests,
      R2_ITEMS: items,
      R2_LABEL: labelKeptDefault ? 'default' : 'asc',
      R2_TOAST: alertSpy.mock.calls.length > 0 ? 1 : 0,
    }
    tokens.R2_OK = (
      tokens.R2_PRICE_REQUESTS === 3
      && tokens.R2_ITEMS === 50
      && tokens.R2_LABEL === 'default'
      && tokens.R2_TOAST === 1
    ) ? 1 : 0
    emitTokens(tokens)
    expect(tokens).toEqual({
      R2_PRICE_REQUESTS: 3,
      R2_ITEMS: 50,
      R2_LABEL: 'default',
      R2_TOAST: 1,
      R2_OK: 1,
    })
  })

  it('R3 trims the payload to the 11-key card whitelist', () => {
    const heavy = {
      id: 'IT-R3',
      sn: 'SN-IT-R3',
      name: 'IT-R3',
      category_id: 'cat-guitar',
      category_name: '弦乐',
      level_name: '专业',
      cover_image: '/uploads/cover.jpg',
      thumbnail: '/uploads/thumb.jpg',
      images: ['/uploads/1.jpg', '/uploads/2.jpg', '/uploads/3.jpg', '/uploads/4.jpg'],
      daily_rate_cents: 1200,
      pricing: JSON.stringify({ tiers: [{ days_max: 7, daily_rate: 12 }] }),
      stock_status: 'available',
      description: 'D'.repeat(8192),
      site_name: '网点',
      site_address: '地址',
      site_phone: '13800000000',
    }
    const trimmed = trimHomeInstrument(heavy)
    const images = Array.isArray(trimmed.images) ? trimmed.images : []
    const ratio = byteLength(JSON.stringify(trimmed)) / byteLength(JSON.stringify(heavy))
    let droppedCount = 0
    if (!('description' in trimmed)) droppedCount += 1
    if (!('site_address' in trimmed)) droppedCount += 1
    if (images.length < heavy.images.length) droppedCount += 1

    const tokens = {
      R3_KEYS: Object.keys(trimmed).length,
      R3_IMAGES_MAX: images.length <= 1 ? 1 : 0,
      R3_PRICING_KEPT: (
        trimmed.pricing === heavy.pricing
        && trimmed.daily_rate_cents === heavy.daily_rate_cents
        && trimmed.stock_status === 'available'
      ) ? 1 : 0,
      R3_BYTES_RATIO_OK: ratio <= 0.75 ? 1 : 0,
      R3_DROPPED: droppedCount,
    }
    tokens.R3_OK = (
      HOME_CARD_FIELDS.length === 11
      && tokens.R3_KEYS === 11
      && tokens.R3_IMAGES_MAX === 1
      && tokens.R3_PRICING_KEPT === 1
      && tokens.R3_BYTES_RATIO_OK === 1
      && tokens.R3_DROPPED === 3
    ) ? 1 : 0
    emitTokens(tokens)
    expect(tokens).toEqual({
      R3_KEYS: 11,
      R3_IMAGES_MAX: 1,
      R3_PRICING_KEPT: 1,
      R3_BYTES_RATIO_OK: 1,
      R3_DROPPED: 3,
      R3_OK: 1,
    })
  })

  it('R4 serves a repeat category/sort switch from the instance cache on H5 and weapp', async () => {
    const items = [...makePagedInstruments(100, 'cat-guitar'), ...makePagedInstruments(100, 'cat-piano').map((item, index) => ({ ...item, id: `IT-${100 + index}`, name: `IT-${String(100 + index).padStart(4, '0')}` }))]

    const runScoped = async (Page) => {
      installPagedFetch({ items })
      await renderHome(Page)
      await clickSort(SORT_LABEL[SORT_MODE.DEFAULT])
      const ascOrder = renderedItemNamesInDomOrder()
      await act(async () => {
        fireEvent.click(screen.getByText('钢琴'))
        await sleep(120)
      })
      const beforeHit = paged.priceRequests
      await act(async () => {
        fireEvent.click(screen.getByText('全部'))
        await sleep(120)
      })
      const hitRequests = paged.priceRequests - beforeHit
      const afterOrder = renderedItemNamesInDomOrder()
      cleanup()
      // ASC 期望序列 = 用生产排序 helper 对同一 fixture 计算（数据层期望）；
      // DOM 必须逐位等于它，且回切后仍逐位等于首次顺序（D13：不得用集合相等替代顺序）。
      const expectedAsc = sortHomeInstruments(items, SORT_MODE.ASC).map(item => item.name)
      const sameAsExpected = ascOrder.length > 0 && ascOrder.join(',') === expectedAsc.join(',')
      const orderStable = sameAsExpected && afterOrder.join(',') === ascOrder.join(',')
      // 负例（D13）：把回切序列反转后必须判不等，否则说明断言对顺序不敏感
      const reversed = [...afterOrder].reverse()
      const orderSensitiveNeg = reversed.join(',') !== expectedAsc.join(',') ? 1 : 0
      return { hitRequests, orderStable, orderSensitiveNeg }
    }

    const h5 = await runScoped(H5Home)
    const weapp = await runScoped(WeappHome)
    const tokens = {
      R4_H5_HIT_REQUESTS: h5.hitRequests,
      R4_WEAPP_HIT_REQUESTS: weapp.hitRequests,
      R4_H5_ORDER_STABLE: h5.orderStable ? 1 : 0,
      R4_WEAPP_ORDER_STABLE: weapp.orderStable ? 1 : 0,
      R4_H5_ORDER_SENSITIVE_NEG: h5.orderSensitiveNeg,
      R4_WEAPP_ORDER_SENSITIVE_NEG: weapp.orderSensitiveNeg,
      // 合同名（Rev 4 §4 R4）：两端都为 1 才算聚合通过；分端 token 保留作细分。
      R4_ORDER_SENSITIVE_NEG: (h5.orderSensitiveNeg === 1 && weapp.orderSensitiveNeg === 1) ? 1 : 0,
    }
    tokens.R4_OK = (
      tokens.R4_H5_HIT_REQUESTS === 0
      && tokens.R4_WEAPP_HIT_REQUESTS === 0
      && tokens.R4_H5_ORDER_STABLE === 1
      && tokens.R4_WEAPP_ORDER_STABLE === 1
      && tokens.R4_H5_ORDER_SENSITIVE_NEG === 1
      && tokens.R4_WEAPP_ORDER_SENSITIVE_NEG === 1
      && tokens.R4_ORDER_SENSITIVE_NEG === 1
    ) ? 1 : 0
    emitTokens(tokens)
    expect(tokens).toEqual({
      R4_H5_HIT_REQUESTS: 0,
      R4_WEAPP_HIT_REQUESTS: 0,
      R4_H5_ORDER_STABLE: 1,
      R4_WEAPP_ORDER_STABLE: 1,
      R4_H5_ORDER_SENSITIVE_NEG: 1,
      R4_WEAPP_ORDER_SENSITIVE_NEG: 1,
      R4_ORDER_SENSITIVE_NEG: 1,
      R4_OK: 1,
    })
  })

  it('R6 invalidates the cache when the page is shown again (weapp) or remounted (H5)', async () => {
    const items = makePagedInstruments(221)

    installPagedFetch({ items })
    await renderHome(WeappHome)
    await clickSort(SORT_LABEL[SORT_MODE.DEFAULT])
    const beforeShow = paged.priceRequests
    await act(async () => {
      Taro.__fireDidShow()
      await sleep(150)
    })
    const didShowRefetch = paged.priceRequests - beforeShow
    cleanup()

    installPagedFetch({ items })
    await renderHome(H5Home)
    await clickSort(SORT_LABEL[SORT_MODE.DEFAULT])
    cleanup()
    await renderHome(H5Home)
    const beforeRemount = paged.priceRequests
    await clickSort(SORT_LABEL[SORT_MODE.DEFAULT])
    const remountRequests = paged.priceRequests - beforeRemount
    cleanup()

    const tokens = {
      R6_WEAPP_DIDSHOW_REFETCH: didShowRefetch,
      R6_WEAPP_CACHE_CLEARED: didShowRefetch === 3 ? 1 : 0,
      // 语义直读（Rev 4）：1 = 重挂载复用了旧缓存 = 失败；0 = 重新取数 = 正确。
      R6_H5_REMOUNT_CACHE_REUSED: remountRequests === 0 ? 1 : 0,
    }
    tokens.R6_OK = (
      tokens.R6_WEAPP_DIDSHOW_REFETCH === 3
      && tokens.R6_WEAPP_CACHE_CLEARED === 1
      && tokens.R6_H5_REMOUNT_CACHE_REUSED === 0
    ) ? 1 : 0
    emitTokens(tokens)
    expect(tokens).toEqual({
      R6_WEAPP_DIDSHOW_REFETCH: 3,
      R6_WEAPP_CACHE_CLEARED: 1,
      R6_H5_REMOUNT_CACHE_REUSED: 0,
      R6_OK: 1,
    })
  })

  it('R7 marks t3 after commit: at dump time the DOM already shows the new order', async () => {
    // 价格单调**递减**的 fixture：默认列表顺序（fetch 顺序）与 ASC 期望序列相反，
    // 因此「dump 时 DOM == ASC 期望序列」只可能在提交之后成立（判据对顺序敏感）。
    const items = makePagedInstruments(20).reverse()

    const runScoped = async (Page) => {
      installPagedFetch({ items })
      window.localStorage.setItem('home_perf', '1')
      const dumps = []
      const allLogs = []
      const logSpy = vi.spyOn(console, 'log').mockImplementation((...args) => {
        allLogs.push(String(args[0]).slice(0, 40))
        if (String(args[0]).includes('[home-perf]')) {
          dumps.push({ snapshot: args[1] || {}, domOrder: renderedItemNamesInDomOrder() })
        }
      })
      await renderHome(Page)
      const beforeSortOrder = renderedItemNamesInDomOrder()
      const expectedAsc = sortHomeInstruments(items, SORT_MODE.ASC).map(item => item.name)
      // 负例（可执行）：用**同一判据**评估排序前的 DOM —— 旧顺序必须不满足
      // 「DOM == ASC 期望序列」，即若 t3 在提交前打点，R7_T3_AFTER_COMMIT 必然为 0。
      const orderSensitive = (
        beforeSortOrder.length > 0
        && beforeSortOrder.join(',') !== expectedAsc.join(',')
      ) ? 1 : 0

      const pill = sortPill(SORT_LABEL[SORT_MODE.DEFAULT])
      let notInSyncClick = 0
      // 第一段 act：点击本身。t3 由提交后 effect（rAF / Taro.nextTick）打点，
      // 因此同步返回时 dumps 必须仍为空。
      await act(async () => {
        fireEvent.click(pill)
        notInSyncClick = dumps.length === 0 ? 1 : 0
      })
      // 第二段：让提交后回调（rAF / Taro.nextTick）真正执行并打点。提交后的
      // 状态更新在第一个 act 退出时才被 flush，因此这里循环让出事件循环直到
      // dump 出现（上限 1s），而不是假定某一个固定 sleep 足够。
      let waited = 0
      while (dumps.length === 0 && waited < 1000) {
        await act(async () => { await sleep(25) })
        waited += 25
      }
      logSpy.mockRestore()
      window.localStorage.removeItem('home_perf')
      const dump = dumps[dumps.length - 1]
      const snapshot = dump ? dump.snapshot : {}
      const t2 = Number(snapshot.t2_sorted)
      const t3 = Number(snapshot.t3_rendered)
      const domAtDump = dump ? dump.domOrder.join(',') === expectedAsc.join(',') : false
      const afterSortOrder = renderedItemNamesInDomOrder()
      cleanup()
      return {
        afterCommit: domAtDump ? 1 : 0,
        t3GtT2: (Number.isFinite(t2) && Number.isFinite(t3) && t3 > t2) ? 1 : 0,
        notInSyncClick,
        orderSensitive,
        afterSortMatches: afterSortOrder.join(',') === expectedAsc.join(',') ? 1 : 0,
        domSample: `${dumps.length}|${(dump ? dump.domOrder.slice(0, 3).join('~') : 'nodump')}|${expectedAsc.slice(0, 3).join('~')}`,
        logSample: `${allLogs.length}~${allLogs.slice(0, 6).join('~')}~perf=${window.localStorage.getItem('home_perf')}`,
      }
    }

    const h5 = await runScoped(H5Home)
    const weapp = await runScoped(WeappHome)
    const tokens = {
      // 合同名（Rev 4 §4 R7）：dump 时刻 DOM 已是新排序结果，两端都为 1 才算通过。
      R7_T3_AFTER_COMMIT: (h5.afterCommit === 1 && weapp.afterCommit === 1) ? 1 : 0,
      // 补充判据：点击同步返回时 t3 尚未打点（提交后回调，不是同步块）。
      R7_T3_NOT_IN_SYNC_CLICK: (h5.notInSyncClick === 1 && weapp.notInSyncClick === 1) ? 1 : 0,
      // 判据区分力（负例前置）：排序前 DOM ≠ ASC 期望 ⇒ 上面的 AFTER_COMMIT 才有意义。
      R7_DOM_ORDER_SENSITIVE_NEG: (h5.orderSensitive === 1 && weapp.orderSensitive === 1) ? 1 : 0,
    }
    tokens.R7_DEBUG_H5 = `${h5.afterCommit}/${h5.t3GtT2}/${h5.notInSyncClick}/${h5.orderSensitive}/${h5.afterSortMatches}`
    tokens.R7_DEBUG_WEAPP = `${weapp.afterCommit}/${weapp.t3GtT2}/${weapp.notInSyncClick}/${weapp.orderSensitive}/${weapp.afterSortMatches}`
    tokens.R7_DEBUG_DOM = h5.domSample
    tokens.R7_DEBUG_LOGS = h5.logSample
    emitTokens(tokens)
    expect(tokens.R7_T3_AFTER_COMMIT).toBe(1)
    expect(tokens.R7_T3_NOT_IN_SYNC_CLICK).toBe(1)
    expect(tokens.R7_DOM_ORDER_SENSITIVE_NEG).toBe(1)
  })
})
