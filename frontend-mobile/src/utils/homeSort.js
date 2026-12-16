// #3048 / #3056: explicit extension so `node --test` (ESM syntax detection) can
// import this module from the #3048 / #3056 test entrypoints; Vite/Taro resolve it
// unchanged.
// `roundYuanHalfUpTwo` (#3056 D1) is the single pricing authority: card price ==
// sort price == decimal half-up 2dp (= PG `ROUND(numeric, 2)`).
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
// #3048 D4: every mode pages at 50 items (the server owns the ordering).
export const SORT_PAGE_SIZE = 50
export const MAX_SORT_PAGES = 100

// #3048 D1: sorting moved to the server (`GET /api/public/instruments?sort=`).
// This map is the ONLY place that translates a sort mode into the query value.
export const SORT_QUERY = Object.freeze({
  [SORT_MODE.ASC]: 'price_asc',
  [SORT_MODE.DESC]: 'price_desc',
})

// #2995: home list requests ask the server for the card-only projection
// (10 keys, images truncated to <=1) on both first screen and loadMore.
export const HOME_LIST_FIELDS = 'summary'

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

