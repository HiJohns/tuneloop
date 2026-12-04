// #3056: explicit extension so `node --test` (ESM syntax detection) can import
// this module from `homeSort3056.test.mjs`; Vite/Taro resolve it unchanged.
import { getMinTierDailyRateYuan, roundYuanHalfUpTwo } from './pricing.js'

export const SORT_MODE = Object.freeze({
  DEFAULT: 'default',
  ASC: 'asc',
  DESC: 'desc',
})

export const SORT_LABEL = Object.freeze({
  [SORT_MODE.DEFAULT]: '价格⇅',
  [SORT_MODE.ASC]: '价格↑',
  [SORT_MODE.DESC]: '价格↓',
})

export const MENU_SIDE_PADDING = 16
export const SORT_PILL_WIDTH = 52
export const SORT_PAGE_SIZE = 100
export const MAX_SORT_PAGES = 100

// #2993 D6: the home card only consumes these 11 fields
// (Home.jsx / pages-weapp/Home.jsx InstrumentCard). `pricing`,
// `daily_rate_cents` and `stock_status` MUST survive trimming, otherwise the
// sort price would drift away from the card price (#2355 red line).
export const HOME_CARD_FIELDS = Object.freeze([
  'id',
  'sn',
  'name',
  'category_name',
  'level_name',
  'cover_image',
  'thumbnail',
  'images',
  'daily_rate_cents',
  'pricing',
  'stock_status',
])

const HOME_CARD_IMAGE_LIMIT = 1

function normalizeCardImages(images) {
  if (!images) return []
  let list = images
  if (typeof list === 'string') {
    try { list = JSON.parse(list) } catch { return [] }
  }
  if (!Array.isArray(list)) return []
  return list.slice(0, HOME_CARD_IMAGE_LIMIT)
}

// #2993 C1: keep only the card whitelist; `images` collapses to at most one
// entry (the card only uses images[0] as a fallback cover).
export function trimHomeInstrument(instrument) {
  const source = instrument || {}
  const trimmed = {}
  for (const field of HOME_CARD_FIELDS) {
    trimmed[field] = field === 'images' ? normalizeCardImages(source.images) : source[field]
  }
  return trimmed
}

export function trimHomeInstruments(list) {
  return (list || []).map(trimHomeInstrument)
}

// #2993 D2: the first page must stay serial (it carries `total`); every
// remaining page can be fetched concurrently. Returns the page numbers to
// request in parallel plus whether the list exceeds the page cap.
export function planPriceFetchPages({ total, pageSize, firstPageCount, maxPages = MAX_SORT_PAGES }) {
  const totalCount = Number(total) || 0
  const size = Number(pageSize) || 0
  const firstCount = Number(firstPageCount) || 0
  const cap = Number(maxPages) || 0
  if (!shouldFetchNextPage({ page: 1, pageSize: size, total: totalCount, received: firstCount })) {
    return { pages: [], truncated: false }
  }
  const neededPages = Math.ceil(totalCount / size)
  const lastPage = Math.min(neededPages, cap)
  const pages = []
  for (let page = 2; page <= lastPage; page += 1) pages.push(page)
  return { pages, truncated: neededPages > cap }
}

export function nextSortMode(mode) {
  if (mode === SORT_MODE.DEFAULT) return SORT_MODE.ASC
  if (mode === SORT_MODE.ASC) return SORT_MODE.DESC
  return SORT_MODE.DEFAULT
}

export function computeMenuAvailWidth(windowWidth) {
  const width = Number(windowWidth)
  if (!Number.isFinite(width) || width <= 0) return 0
  return Math.max(0, width - MENU_SIDE_PADDING * 2 - SORT_PILL_WIDTH)
}

export function getHomeDisplayPrice(instrument) {
  const minTierRate = getMinTierDailyRateYuan(instrument)
  const showFrom = minTierRate !== null && minTierRate > 0
  const cents = Number(instrument && instrument.daily_rate_cents)
  const fallbackRate = Number.isFinite(cents) && cents > 0 ? cents / 100 : 0
  const raw = showFrom ? minTierRate : fallbackRate
  // #3056（D1）：十进制 half-up（= PG ROUND(numeric,2)），不再用 toFixed。
  const value = raw > 0 ? roundYuanHalfUpTwo(raw) : null
  return { value, showFrom: showFrom && value !== null }
}

export function shouldFetchNextPage({ page, pageSize, total, received }) {
  const currentPage = Number(page)
  const size = Number(pageSize)
  const totalCount = Number(total)
  const receivedCount = Number(received)
  if (!Number.isFinite(currentPage) || currentPage <= 0) return false
  if (!Number.isFinite(size) || size <= 0) return false
  if (!Number.isFinite(totalCount) || totalCount <= 0) return false
  if (!Number.isFinite(receivedCount) || receivedCount < 0) return false
  return receivedCount < totalCount && currentPage < MAX_SORT_PAGES
}

export function normalizeHomeInstrumentPages(pages) {
  const seen = new Set()
  const normalized = []
  for (const page of pages || []) {
    for (const instrument of page || []) {
      if (!instrument || instrument.stock_status === 'archived' || instrument.stock_status === 'lost') continue
      const id = instrument.id
      if (id !== undefined && id !== null) {
        if (seen.has(id)) continue
        seen.add(id)
      }
      normalized.push(instrument)
    }
  }
  return normalized
}

// #3056（D2）：稳定序 = `(sn, id)` 两列元组（#3047 规范），sn 为 NULL/空按 ''。
// 旧实现用 `「sn|id」` 拼接比较：'|'(0x7C) > '0'(0x30)，会把 SN-10 排到 SN-1 之前，
// 与服务端 `COALESCE(sn,'') ASC, id ASC` 反序。
function stableTuple(instrument) {
  const sn = instrument && instrument.sn ? String(instrument.sn) : ''
  const id = instrument && instrument.id !== undefined && instrument.id !== null ? String(instrument.id) : ''
  return [sn, id]
}

function compareStable(a, b) {
  const [snA, idA] = stableTuple(a)
  const [snB, idB] = stableTuple(b)
  if (snA < snB) return -1
  if (snA > snB) return 1
  if (idA < idB) return -1
  if (idA > idB) return 1
  return 0
}

export function sortHomeInstruments(list, mode) {
  if (mode !== SORT_MODE.ASC && mode !== SORT_MODE.DESC) return [...(list || [])]

  const available = []
  const unavailable = []
  for (const instrument of list || []) {
    if (instrument && instrument.stock_status === 'available') available.push(instrument)
    else unavailable.push(instrument)
  }

  const priced = []
  const unpriced = []
  for (const instrument of available) {
    const { value } = getHomeDisplayPrice(instrument)
    if (value === null) unpriced.push(instrument)
    else priced.push({ instrument, value })
  }

  const direction = mode === SORT_MODE.ASC ? 1 : -1
  priced.sort((a, b) => {
    if (a.value !== b.value) return (a.value - b.value) * direction
    return compareStable(a.instrument, b.instrument)
  })
  unpriced.sort(compareStable)
  unavailable.sort(compareStable)

  return [...priced.map(entry => entry.instrument), ...unpriced, ...unavailable]
}
