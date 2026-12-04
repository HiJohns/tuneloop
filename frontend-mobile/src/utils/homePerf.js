// #2993: opt-in home timing marks (D8). Disabled by default; enabled only when
// `storage.home_perf === '1'` (real device vConsole / Remote Debug). No
// persistence and no reporting — a single `[home-perf]` console line.
export const HOME_PERF_STORAGE_KEY = 'home_perf'
export const HOME_PERF_MARKS = Object.freeze([
  't0_sort_click',
  't1_pages_loaded',
  't2_sorted',
  't3_rendered',
])

export function isHomePerfEnabled(storageRef) {
  try {
    if (!storageRef || typeof storageRef.getItem !== 'function') return false
    return storageRef.getItem(HOME_PERF_STORAGE_KEY) === '1'
  } catch {
    return false
  }
}

export function createHomePerfMeter(enabled) {
  const marks = {}
  return {
    mark(name) {
      if (!enabled || !name) return null
      const at = Date.now()
      marks[name] = at
      return at
    },
    dump() {
      if (!enabled) return null
      const snapshot = {}
      for (const key of HOME_PERF_MARKS) {
        if (marks[key] !== undefined) snapshot[key] = marks[key]
      }
      console.log('[home-perf]', snapshot)
      return snapshot
    },
  }
}
