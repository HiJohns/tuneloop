// #2993: instance-scoped cache for the home price-sort full list.
// Keys are `tenant|category_id` (D5: sort mode is NOT part of the key —
// sorting is a deterministic pure function, duplicating per mode only
// multiplies memory and invalidation surface).
export const HOME_LIST_CACHE_TTL_MS = 60000
export const HOME_LIST_CACHE_MAX_ENTRIES = 3

export function homeListCacheKey({ tenant, categoryId } = {}) {
  const tenantPart = tenant === undefined || tenant === null ? '' : String(tenant)
  const categoryPart = categoryId === undefined || categoryId === null ? '' : String(categoryId)
  return `${tenantPart}|${categoryPart}`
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
