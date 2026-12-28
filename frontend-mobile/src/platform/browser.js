// #2214: 集中拦截——dialog 文案统一经 t()（覆盖全部 dialog.* 调用点）
import { useEffect, useRef } from 'react'
import { t } from '../i18n'
import { showDialog, isDialogHostMounted } from '../components/AppDialog'

// #2267: H5 版 useDidShow — 首次挂载 + bfcache 返回 + 页面重新可见时执行。
// weapp 侧直接复用 Taro.useDidShow（见 index.weapp.js）。
export const useDidShow = (callback) => {
  const callbackRef = useRef(callback)
  callbackRef.current = callback
  useEffect(() => {
    let active = true
    const run = () => { if (active) callbackRef.current?.() }
    const onPageShow = (event) => { if (event?.persisted) run() }
    const onVisibility = () => { if (document.visibilityState === 'visible') run() }
    run()
    window.addEventListener('pageshow', onPageShow)
    document.addEventListener('visibilitychange', onVisibility)
    return () => {
      active = false
      window.removeEventListener('pageshow', onPageShow)
      document.removeEventListener('visibilitychange', onVisibility)
    }
  }, [])
}

export const storage = {
  getItem: (key) => localStorage.getItem(key),
  setItem: (key, value) => localStorage.setItem(key, value),
  removeItem: (key) => localStorage.removeItem(key),
  getJSON: (key, defaultValue = null) => {
    try {
      const raw = localStorage.getItem(key)
      if (raw === null || raw === '') return defaultValue
      const parsed = JSON.parse(raw)
      return parsed === null ? defaultValue : parsed
    } catch { return defaultValue }
  },
  setJSON: (key, value) => localStorage.setItem(key, JSON.stringify(value)),
}

export const getWindowSize = () => ({ width: window.innerWidth || 375, height: window.innerHeight || 667 })

export const getStatusBarHeight = () => 0

// #3700: H5 的安全区由 CSS env(safe-area-inset-bottom) 承担（A15 平台层对称导出）。
export const getSafeAreaBottomInset = () => 0

export const getViewportHeight = () => (window.innerHeight || 667)

export const session = {
  getItem: (key) => sessionStorage.getItem(key),
  setItem: (key, value) => sessionStorage.setItem(key, value),
  removeItem: (key) => sessionStorage.removeItem(key),
}

export const cookie = {
  get: (name) => {
    const cookies = document.cookie.split(';')
    for (const part of cookies) {
      const [n, ...rest] = part.trim().split('=')
      if (n === name) return rest.join('=')
    }
    return null
  },
  set: (name, value, options = {}) => {
    let cookieValue = `${name}=${value}; path=${options.path || '/'}`
    if (options.expires) cookieValue += `; expires=${options.expires}`
    document.cookie = cookieValue
  },
  remove: (name) => {
    document.cookie = `${name}=; expires=Thu, 01 Jan 1970 00:00:00 UTC; path=/;`
  },
}

// #1785: 15s request timeout — abort hangs so payment screens never spin forever.
const REQUEST_TIMEOUT_MS = 15000

export const request = (url, options = {}) => {
  const controller = new AbortController()
  const timeoutId = setTimeout(() => controller.abort(), REQUEST_TIMEOUT_MS)
  return fetch(url, { ...options, signal: controller.signal })
    .catch((err) => {
      if (err && err.name === 'AbortError') {
        // #1785: surface a readable message instead of a bare DOMException.
        throw new Error('请求超时，请重试')
      }
      throw err
    })
    .finally(() => clearTimeout(timeoutId))
}

// #2183: 取可用 token（storage 未过期 → 回退 session）。
// 不 import services/api（api 依赖 platform，会循环依赖）。
function authToken() {
  const token = storage.getItem('token')
  const expiry = storage.getItem('token_expiry')
  if (token && expiry && new Date().getTime() <= parseInt(expiry)) return token
  return session.getItem('token') || null
}

export const uploadFile = (url, file, options = {}) => {
  const fd = new FormData()
  fd.append(options.name || 'file', file)
  if (options.formData) {
    for (const [k, v] of Object.entries(options.formData)) {
      fd.append(k, v)
    }
  }
  const { formData, name, auth, headers: callerHeaders, ...rest } = options
  // #2183: 统一注入 Authorization（有 token 时；auth:false 可显式跳过）
  const headers = { ...(callerHeaders || {}) }
  if (auth !== false) {
    const token = authToken()
    if (token) headers.Authorization = `Bearer ${token}`
  }
  return fetch(url, { method: 'POST', body: fd, ...rest, headers })
}

// #3427: 鉴权文件下载（H5：fetch + blob + 临时 <a download>）。
// 与 uploadFile 同款：调用方（services/api）负责注入 Authorization，本层不发业务请求语义。
export const downloadFile = async ({ url, headers = {}, fileName = 'agreement.pdf' } = {}) => {
  const resp = await request(url, { headers })
  if (!resp.ok) {
    let backendMessage = ''
    try {
      const data = await resp.json()
      backendMessage = data?.message || data?.data?.message || ''
    } catch { /* non-JSON response body */ }
    throw new Error(backendMessage || '下载失败，请稍后重试')
  }
  const blob = await resp.blob()
  const objectUrl = URL.createObjectURL(blob)
  const anchor = document.createElement('a')
  anchor.href = objectUrl
  anchor.download = fileName || 'agreement.pdf'
  document.body.appendChild(anchor)
  anchor.click()
  anchor.remove()
  if (typeof URL.revokeObjectURL === 'function') {
    setTimeout(() => URL.revokeObjectURL(objectUrl), 4000)
  }
  return { ok: true }
}

// #2214: 收敛 Taro 原生 showToast/showModal 的归宿。opts 保真原 Taro 语义：
//   alert/confirm: { title }（H5 无独立标题栏 → 前置换行模拟）；toast: { icon, duration }（H5 忽略）。
const withTitle = (msg, title) => (title ? `${title}\n\n${msg}` : msg)

// 未挂载时的唯一原生 alert 回退入口（#2415 D2：全仓仅此 1 处）。
function nativeAlert(text) {
  window.alert(text)
}

export const dialog = {
  // #2415：自绘实现（DialogHost 已挂载时）；未挂载回退原生。
  alert: (msg, opts = {}) => {
    if (isDialogHostMounted()) {
      return showDialog({ type: 'alert', title: t(opts.title || '提示'), message: t(msg) })
    }
    nativeAlert(t(withTitle(msg, opts.title)))
    return Promise.resolve()
  },
  confirm: (msg, opts = {}) => {
    if (isDialogHostMounted()) {
      return showDialog({ type: 'confirm', title: t(opts.title || '提示'), message: t(msg) })
    }
    return Promise.resolve(window.confirm(t(withTitle(msg, opts.title))))
  },
  toast: (msg, opts = {}) => {
    const message = t(msg)
    if (isDialogHostMounted()) {
      return showDialog({ type: 'toast', message, duration: opts.duration || 2000 })
    }
    nativeAlert(message)
  },
  // 供 S2 迁移 editable 场景使用：#2415 D4
  showDialog,
}

// H5: native <input> fires React synthetic event with e.target.value.
export const getInputValue = (e) => e.target?.value ?? ''

export const navigation = {
  redirect: (url) => { window.location.href = url },
  // #2326: 会话失效回首页（与 weapp 的 switchTab 目标语义等价，A15 平台层对称）
  resetToHome: () => { window.location.href = '/' },
  // #2434：返回兜底（H5 对等实现）——无历史时回首页，避免"点了没反应"。
  safeBack: (fallbackRoute) => {
    if (typeof window !== 'undefined' && window.history && window.history.length > 1) {
      window.history.back()
      return
    }
    window.location.href = fallbackRoute && fallbackRoute.startsWith('/') && !fallbackRoute.startsWith('/pages-weapp')
      ? fallbackRoute
      : '/'
  },
  getCurrentPath: () => window.location.pathname + window.location.search,
  getOrigin: () => window.location.origin,
  getQueryParams: () => Object.fromEntries(new URLSearchParams(window.location.search)),
}

export const eventBus = {
  on: (event, handler) => window.addEventListener(event, handler),
  off: (event, handler) => window.removeEventListener(event, handler),
  emit: (event) => window.dispatchEvent(new Event(event)),
}

export const phone = {
  call: (number) => { window.location.href = `tel:${number}` },
}

export const openLink = (url) => { window.open(url, '_blank') }

export const scanQRCode = () => new Promise((resolve, reject) => {
  const input = document.createElement('input')
  input.type = 'file'
  input.accept = 'image/*'
  input.capture = 'environment'
  input.onchange = async (e) => {
    const file = e.target.files[0]
    if (!file) return
    try {
      const canvas = document.createElement('canvas')
      const ctx = canvas.getContext('2d')
      const img = new Image()
      img.onload = async () => {
        canvas.width = img.width
        canvas.height = img.height
        ctx.drawImage(img, 0, 0)
        try {
          const blob = await new Promise(r => canvas.toBlob(r, 'image/png'))
          const bitmap = await createImageBitmap(blob)
          const detector = new BarcodeDetector({ formats: ['qr_code'] })
          const codes = await detector.detect(bitmap)
          resolve(codes[0].rawValue)
        } catch { reject(new Error('未识别到二维码')) }
      }
      img.src = URL.createObjectURL(file)
    } catch { reject(new Error('扫码功能不可用')) }
  }
  input.click()
})

export const previewImage = ({ urls = [], current = '' }) => {
  const list = Array.isArray(urls) && urls.length > 0
    ? urls.filter(Boolean)
    : (current ? [current] : [])
  if (list.length === 0) return
  let idx = list.indexOf(current)
  if (idx < 0) idx = 0

  const container = document.createElement('div')
  container.setAttribute('data-testid', 'preview-overlay')
  container.style.cssText = 'position:fixed;inset:0;z-index:9999;background:#000;display:flex;align-items:center;justify-content:center;overflow:hidden'
  const closeBtn = document.createElement('div')
  closeBtn.textContent = '✕'
  closeBtn.style.cssText = 'position:fixed;top:20px;right:20px;z-index:10000;color:#fff;font-size:28px;cursor:pointer;width:40px;height:40px;display:flex;align-items:center;justify-content:center;background:rgba(0,0,0,0.5);border-radius:50%'
  const img = document.createElement('img')
  img.setAttribute('data-testid', 'preview-image')
  // Scale proportionally to the viewport: wide images are bounded by 100vw,
  // tall images by 100vh; auto width/height preserve the aspect ratio.
  img.style.cssText = 'display:block;max-width:100vw;max-height:100vh;width:auto;height:auto;object-fit:contain'
  let counter = null
  const show = (nextIdx) => {
    idx = ((nextIdx % list.length) + list.length) % list.length
    img.src = list[idx]
    if (counter) counter.textContent = `${idx + 1} / ${list.length}`
  }
  show(idx)
  closeBtn.onclick = () => {
    if (container.parentNode) container.parentNode.removeChild(container)
  }
  container.appendChild(img)
  if (list.length > 1) {
    const prevBtn = document.createElement('div')
    prevBtn.setAttribute('data-testid', 'preview-prev')
    prevBtn.textContent = '‹'
    prevBtn.style.cssText = 'position:fixed;left:20px;top:50%;transform:translateY(-50%);z-index:10000;color:#fff;font-size:36px;cursor:pointer;width:44px;height:44px;display:flex;align-items:center;justify-content:center;background:rgba(0,0,0,0.5);border-radius:50%'
    prevBtn.onclick = () => show(idx - 1)
    const nextBtn = document.createElement('div')
    nextBtn.setAttribute('data-testid', 'preview-next')
    nextBtn.textContent = '›'
    nextBtn.style.cssText = 'position:fixed;right:20px;top:50%;transform:translateY(-50%);z-index:10000;color:#fff;font-size:36px;cursor:pointer;width:44px;height:44px;display:flex;align-items:center;justify-content:center;background:rgba(0,0,0,0.5);border-radius:50%'
    nextBtn.onclick = () => show(idx + 1)
    counter = document.createElement('div')
    counter.setAttribute('data-testid', 'preview-counter')
    counter.textContent = `${idx + 1} / ${list.length}`
    counter.style.cssText = 'position:fixed;left:50%;bottom:24px;transform:translateX(-50%);z-index:10000;color:#fff;font-size:14px;padding:4px 10px;background:rgba(0,0,0,0.5);border-radius:12px'
    container.appendChild(prevBtn)
    container.appendChild(nextBtn)
    container.appendChild(counter)
  }
  container.appendChild(closeBtn)
  document.body.appendChild(container)
}

export const getLocation = () => new Promise((resolve, reject) => {
  if (!navigator.geolocation) {
    reject(new Error('Geolocation not supported'))
    return
  }
  navigator.geolocation.getCurrentPosition(
    (pos) => resolve({
      latitude: pos.coords.latitude,
      longitude: pos.coords.longitude,
    }),
    (err) => reject(err),
    { enableHighAccuracy: false, timeout: 10000 }
  )
})

export const onPageScroll = (handler) => {
  window.addEventListener('scroll', handler)
  return () => window.removeEventListener('scroll', handler)
}

const isWechatBrowser = typeof window !== 'undefined' && /micromessenger/i.test(navigator.userAgent)
const isMiniProgram = typeof window !== 'undefined' && window.__wxjs_environment === 'miniprogram'
export const env = {
  apiBaseUrl: import.meta.env.VITE_API_BASE_URL || '/api',
  version: import.meta.env.VITE_APP_VERSION || '',
  iamExternalUrl: import.meta.env.VITE_BEACONIAM_EXTERNAL_URL || '',
  isDev: import.meta.env.DEV,
  isWechatBrowser,
  isMiniProgram,
  isWechat: isWechatBrowser || isMiniProgram,
}
// H5: no Camera component — return a stub that rejects all operations.
export const getCameraContext = () => ({
  takePhoto: (opts) => opts?.fail?.({ errMsg: 'H5 不支持摄像头' }) || opts?.complete?.({}),
  startRecord: (opts) => opts?.fail?.({ errMsg: 'H5 不支持录像' }) || opts?.complete?.({}),
  stopRecord: (opts) => opts?.fail?.({ errMsg: 'H5 不支持录像' }) || opts?.complete?.({}),
})

export const wxLogin = () => Promise.resolve('')
export const getPhoneNumber = () => ({ encryptedData: '', iv: '' })

// #2327 S4 / D6: H5 拉起微信支付分需 APIv2 JS-SDK 签名；未接入前显式返回未拉起，
// 不得伪造成功（页面据此提示改用小程序）。
export const openCreditAssessment = async () => ({ launched: false, mode: 'unsupported' })

export { toWeappRoute } from './navigation'
