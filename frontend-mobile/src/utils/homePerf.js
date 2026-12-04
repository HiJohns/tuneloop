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

function defaultNow() {
  if (typeof performance !== 'undefined' && performance && typeof performance.now === 'function') {
    return performance.now()
  }
  return Date.now()
}

// R7 (Rev 4): `t3_rendered` 必须**来自提交后路径**，且严格晚于 `t2_sorted`。
//   - `committedBeforeT3 === true`：打点时刻调用方已确认 DOM 已是新顺序（提交已发生）；
//   - `t3Ms > t2Ms`：同一 tick（t3 === t2）或无高分辨时钟时判无效。
// 用高分辨时钟（performance.now，可注入）才能判定 1ms 以内的先后。
export function isRenderMarkValid({ t2Ms, t3Ms, committedBeforeT3 } = {}) {
  const a = Number(t2Ms)
  const b = Number(t3Ms)
  if (!Number.isFinite(a) || !Number.isFinite(b)) return false
  if (committedBeforeT3 !== true) return false
  return b > a
}

export function createHomePerfMeter(enabled, now) {
  const clock = typeof now === 'function' ? now : defaultNow
  const marks = {}
  return {
    mark(name) {
      if (!enabled || !name) return null
      const at = clock()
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
