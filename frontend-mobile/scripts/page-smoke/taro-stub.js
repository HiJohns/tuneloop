import { useEffect } from 'react'

const params = () => {
  try {
    return Object.fromEntries(new URLSearchParams(window.location.search).entries())
  } catch {
    return {}
  }
}

const noop = () => {}
const asyncNoop = async () => ({})

// #2993: keep a live registry so a test can simulate "user returned to the
// page" (Taro.__fireDidShow()) — the first mount still runs the callback once,
// identical to the previous behaviour.
const didShowCallbacks = new Set()

export const useDidShow = (callback) => {
  useEffect(() => {
    if (!callback) return undefined
    didShowCallbacks.add(callback)
    callback()
    return () => { didShowCallbacks.delete(callback) }
  }, [])
}
export const useLoad = (callback) => {
  useEffect(() => { callback?.(params()) }, [])
}
export const useRouter = () => ({ params: params() })

// #3722: minimal Taro.eventCenter so weapp platform eventBus works in jsdom
// (on/off/trigger with in-memory handler sets).
const eventHandlers = new Map()
const eventCenter = {
  on(event, handler) {
    if (!eventHandlers.has(event)) eventHandlers.set(event, new Set())
    eventHandlers.get(event).add(handler)
  },
  off(event, handler) {
    eventHandlers.get(event)?.delete(handler)
  },
  trigger(event, ...args) {
    for (const handler of Array.from(eventHandlers.get(event) || [])) {
      handler(...args)
    }
  },
}

const Taro = {
  eventCenter,
  getCurrentInstance: () => ({ router: { params: params() } }),
  useRouter,
  useDidShow,
  useLoad,
  navigateTo: noop,
  redirectTo: noop,
  navigateBack: noop,
  switchTab: noop,
  reLaunch: noop,
  showToast: noop,
  showModal: noop,
  showLoading: noop,
  hideLoading: noop,
  chooseImage: noop,
  chooseMedia: noop,
  previewImage: noop,
  getSystemInfoSync: () => ({ windowWidth: 375, windowHeight: 667, statusBarHeight: 20, platform: 'devtools' }),
  getMenuButtonBoundingClientRect: () => ({ top: 10, height: 32, right: 365, left: 300, width: 65 }),
  // #2434：默认空栈（扫码直达）；测试用 vi.spyOn 注入 1/2 页栈。
  getCurrentPages: () => [],
  // #2993: explicit "page shown again" hook for smoke tests.
  __fireDidShow: () => {
    for (const callback of Array.from(didShowCallbacks)) {
      try { callback() } catch { /* a page handler must not break the harness */ }
    }
  },
  getStorageSync: (key) => {
    try { return window.localStorage.getItem(key) || '' } catch { return '' }
  },
  setStorageSync: (key, value) => {
    try { window.localStorage.setItem(key, typeof value === 'string' ? value : JSON.stringify(value)) } catch {}
  },
  removeStorageSync: (key) => {
    try { window.localStorage.removeItem(key) } catch {}
  },
  login: asyncNoop,
  checkSession: asyncNoop,
  request: asyncNoop,
  uploadFile: asyncNoop,
  downloadFile: asyncNoop,
  getLocation: asyncNoop,
  makePhoneCall: noop,
  nextTick: (fn) => setTimeout(fn, 0),
}

export default Taro
