// #2993: instance-scoped cache for the home list.
// #3048 D3 (flips #2993 D5): sorting is now owned by the server, so ascending
// and descending first screens hold DIFFERENT rows. The key therefore carries
// the sort mode — `tenant|category_id|sort` for price modes, and the historical
// `tenant|category_id` form for the default mode (empty sort).
export const HOME_LIST_CACHE_TTL_MS = 60000
export const HOME_LIST_CACHE_MAX_ENTRIES = 3

export function homeListCacheKey({ tenant, categoryId, sort } = {}) {
  const tenantPart = tenant === undefined || tenant === null ? '' : String(tenant)
  const categoryPart = categoryId === undefined || categoryId === null ? '' : String(categoryId)
  const base = `${tenantPart}|${categoryPart}`
  const sortPart = sort === undefined || sort === null ? '' : String(sort)
  return sortPart ? `${base}|${sortPart}` : base
}

// Pure factory with injectable clock so the TTL/LRU behaviour is testable.
export function createHomeListCache({
  ttlMs = HOME_LIST_CACHE_TTL_MS,
  maxEntries = HOME_LIST_CACHE_MAX_ENTRIES,
  now = () => Date.now(),
} = {}) {
  const entries = new Map()
  const ttl = Number(ttlMs) > 0 ? Number(ttlMs) : HOME_LIST_CACHE_TTL_MS
  const limit = Number(maxEntries) > 0 ? Math.floor(Number(maxEntries)) : HOME_LIST_CACHE_MAX_ENTRIES

  return {
    get(key) {
      const entry = entries.get(key)
      if (!entry) return null
      if (now() - entry.storedAt >= ttl) {
        entries.delete(key)
        return null
      }
      // Refresh LRU order (Map keeps insertion order; oldest first).
      entries.delete(key)
      entries.set(key, entry)
      return entry.value
    },
    set(key, value) {
      if (entries.has(key)) entries.delete(key)
      entries.set(key, { value, storedAt: now() })
      while (entries.size > limit) {
        const oldest = entries.keys().next()
        if (oldest.done) break
        entries.delete(oldest.value)
      }
      return value
    },
    clear() {
      entries.clear()
    },
    size() {
      return entries.size
    },
  }
}
