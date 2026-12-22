import Taro from '@tarojs/taro'
// #2214: 集中拦截——dialog 文案统一经 t()（覆盖全部 dialog.* 调用点）
import { t } from '../i18n'
import { showDialog as appShowDialog, isDialogHostMounted } from '../components/AppDialog'
// #2431: 小程序 App 实例没有视图层 → App 层 DialogHost 虽「挂载」但不可见，
// showDialog 的 Promise 永不 resolve。默认降级原生（含自定义按钮文案）。
import { shouldUseAppDialog, toNativeModalOptions, fromNativeModalResult } from '../utils/dialogFallback'
// #2434: 扫码直达页无页面栈 → navigateBack 静默失败，统一走 safeBack 兜底。
import { decideBackAction } from '../utils/backNav.mjs'
// #3230: 身份/会话键按构建期环境命名空间隔离（同 appid 跨环境共用 Storage）。
import { createEnvScopedStorage, purgeLegacySessionKeys, resolveEnvNamespace } from './envStorage'
import { computeBottomSafeInset } from '../utils/safeArea'

// #2267: weapp 复用原生页面显示钩子
export const useDidShow = Taro.useDidShow

// #3230: 小程序 Storage 以 appid 为维度（开发版/体验版/正式版共用同一份），预生产与生产
// 是同一个 appid，只有构建期 TARO_APP_API_BASE_URL 不同 → 身份/会话键必须按环境做命名空间隔离，
// 否则两个环境的 token/refresh_token/login_context(s) 互相覆盖，回到原环境后身份可能漂移。
const ENV_NAMESPACE = resolveEnvNamespace(process.env.TARO_APP_API_BASE_URL)

// 一次性清理升级前的未加前缀身份键（无法判定遗留 token 属于哪个环境，不迁移）。
try {
  purgeLegacySessionKeys(Taro, ENV_NAMESPACE)
} catch {
  // 清理失败不阻断启动（marker 未写入时下次启动重试）
}

export const storage = createEnvScopedStorage(Taro, ENV_NAMESPACE)

export const session = {
  getItem: (key) => storage.getItem(key),
  setItem: (key, value) => storage.setItem(key, value),
  removeItem: (key) => storage.removeItem(key),
}

export const cookie = {
  get: () => null,
  set: () => {},
  remove: () => {},
}

export const request = (url, options = {}) => {
  return new Promise((resolve, reject) => {
    Taro.request({
      url,
      method: (options.method || 'GET').toUpperCase(),
      data: options.body,
      // #1785: 15s timeout — never spin forever on a hung request.
      timeout: 15000,
      header: {
        'Content-Type': 'application/json',
        ...options.headers,
      },
      success: (res) => {
        resolve({
          ok: res.statusCode >= 200 && res.statusCode < 300,
          status: res.statusCode,
          statusText: '',
          headers: res.header,
          json: () => Promise.resolve(res.data),
          text: () => Promise.resolve(typeof res.data === 'string' ? res.data : JSON.stringify(res.data)),
          clone: () => ({
            json: () => Promise.resolve(res.data),
            text: () => Promise.resolve(typeof res.data === 'string' ? res.data : JSON.stringify(res.data)),
          }),
        })
      },
      fail: (err) => {
        const isTimeout = typeof err === 'object' && err && String(err.errMsg || '').includes('timeout')
        reject(new Error(isTimeout ? '请求超时，请重试' : (err?.errMsg || 'network error')))
      },
    })
  })
}

// #2183: 取可用 token（weapp session 委托 storage；storage 未过期 → 回退）。
// 不 import services/api（api 依赖 platform，会循环依赖）。
function authToken() {
  const token = storage.getItem('token')
  const expiry = storage.getItem('token_expiry')
  if (token && expiry && new Date().getTime() <= parseInt(expiry)) return token
  return session.getItem('token') || null
}

export const uploadFile = (url, filePath, options = {}) => {
  // #2183: 统一注入 Authorization（有 token 时；auth:false 可显式跳过）
  const header = { ...(options.headers || {}) }
  if (options.auth !== false) {
    const token = authToken()
    if (token) header.Authorization = `Bearer ${token}`
  }
  const task = Taro.uploadFile({
    url,
    filePath,
    name: options.name || 'file',
    formData: options.formData || {},
    header,
  })
  // 暴露底层 task（调用方可在停滞看门狗中 task.abort()）。
  if (typeof options.onStart === 'function' && task) {
    options.onStart(task)
  }
  // 进度回调（慢网显示百分比，避免用户以为卡死）。
  // total<=0 的事件（微信首帧/未知总长）会覆盖有效百分比 → 直接丢弃。
  if (typeof options.onProgress === 'function' && task && typeof task.onProgressUpdate === 'function') {
    task.onProgressUpdate((r) => {
      if (!r || !(r.totalBytesExpectedToSend > 0)) return
      options.onProgress({
        loaded: r.totalBytesSent,
        total: r.totalBytesExpectedToSend,
      })
    })
  }
  return task.then((res) => ({
    ok: res.statusCode >= 200 && res.statusCode < 300,
    status: res.statusCode,
    data: res.data,
  }))
}

// #3427: 鉴权文件下载（weapp：Taro.downloadFile 带 Authorization header → openDocument）。
// 调用方（services/api）注入 token；失败必须抛错携带后端 message，禁止静默吞掉。
export const downloadFile = async ({ url, headers = {}, fileName = 'agreement.pdf' } = {}) => {
  let res
  try {
    res = await Taro.downloadFile({ url, header: headers })
  } catch (err) {
    // #3427：保留平台可诊断信息（如 downloadFile:fail url not in domain list），
    // 禁止固定文案吞掉 errMsg；无诊断信息时回落中文提示。
    const detail = err?.errMsg || err?.message
    throw new Error(detail ? `下载失败：${detail}` : '下载失败，请重试')
  }
  const status = res?.statusCode
  if (typeof status === 'number' && (status < 200 || status >= 300)) {
    let backendMessage = ''
    try {
      const raw = Taro.getFileSystemManager?.()?.readFileSync?.(res.tempFilePath, 'utf8')
      if (raw) backendMessage = JSON.parse(raw)?.message || ''
    } catch { /* response body is not JSON */ }
    throw new Error(backendMessage || '下载失败，请重试')
  }
  const filePath = res?.tempFilePath || res?.filePath
  if (!filePath) throw new Error('下载失败，请重试')
  await Taro.openDocument({ filePath, fileType: 'pdf' })
  return { ok: true, filePath, fileName }
}

export const previewImage = (args) => Taro.previewImage(args)

// 未挂载时的唯一原生回退入口（#2415 D2：全仓仅此 1 处 showModal）。
function showNativeModal(opts) {
  return new Promise((resolve) => {
    Taro.showModal({
      ...opts,
      success: (res) => resolve(res || {}),
      fail: () => resolve({}),
    })
  })
}

// #2431：weapp 是否允许走自绘 AppDialog（默认 false → 一律原生）。
function preferAppDialog() {
  return shouldUseAppDialog({ isMiniProgram: true, hostMounted: isDialogHostMounted() })
}

// #2431：showDialog 语义 → 原生 Taro.showModal / showToast（保留自定义按钮文案）。
function nativeShowDialog(options = {}) {
  const params = toNativeModalOptions(options)
  if (!params) {
    Taro.showToast({
      title: options.message || '',
      icon: options.icon || 'none',
      duration: options.duration || 2000,
    })
    return Promise.resolve(undefined)
  }
  return showNativeModal(params).then((res) => fromNativeModalResult(res, options))
}

export const dialog = {
  // #2415 自绘 / #2431 小程序默认原生：宿主不可见时绝不入队等待。
  alert: (msg, opts = {}) => {
    const title = t(opts.title || '提示')
    const content = t(msg)
    if (preferAppDialog()) {
      return appShowDialog({ type: 'alert', title, message: content, onTimeout: () => nativeShowDialog({ type: 'alert', title, message: content }) })
    }
    return nativeShowDialog({ type: 'alert', title, message: content })
  },
  confirm: (msg, opts = {}) => {
    const title = t(opts.title || '提示')
    const content = t(msg)
    if (preferAppDialog()) {
      return appShowDialog({
        type: 'confirm', title, message: content,
        onTimeout: () => nativeShowDialog({ type: 'confirm', title, message: content }),
      })
    }
    return nativeShowDialog({
      type: 'confirm',
      title,
      message: content,
      confirmText: opts.confirmText ? t(opts.confirmText) : undefined,
      cancelText: opts.cancelText ? t(opts.cancelText) : undefined,
    })
  },
  toast: (msg, opts = {}) => {
    const title = t(msg)
    const duration = opts.duration || 2000
    if (preferAppDialog()) {
      return appShowDialog({ type: 'toast', message: title, duration, onTimeout: () => nativeShowDialog({ type: 'toast', message: title, duration }) })
    }
    Taro.showToast({ title, icon: opts.icon || 'none', duration })
  },
  // 供 S2 迁移 editable 场景使用：#2415 D4 / #2431 原生降级
  showDialog: (options = {}) => {
    if (preferAppDialog()) return appShowDialog({ ...options, onTimeout: () => nativeShowDialog(options) })
    return nativeShowDialog({
      ...options,
      title: options.title ? t(options.title) : options.title,
      message: options.message ? t(options.message) : options.message,
      confirmText: options.confirmText ? t(options.confirmText) : undefined,
      cancelText: options.cancelText ? t(options.cancelText) : undefined,
    })
  },
}

export const navigation = {
  redirect: (url) => {
    Taro.redirectTo({ url })
  },
  // #2326: 首页是 tabBar 页，必须 switchTab；redirectTo('/') 会报 page not found
  resetToHome: () => {
    Taro.switchTab({ url: '/pages-weapp/home/index' })
  },
  navigateTo: (url) => {
    Taro.navigateTo({ url })
  },
  switchTab: (url) => {
    Taro.switchTab({ url })
  },
  // #2434：返回兜底——扫码/分享直达页无页面栈时回首页，避免 navigateBack 静默失败。
  safeBack: (fallbackRoute) => {
    const pages = Taro.getCurrentPages() || []
    const currentRoute = pages.length > 0 ? (pages[pages.length - 1].route || '') : ''
    const previousRoute = pages.length > 1 ? (pages[pages.length - 2].route || '') : ''
    const action = decideBackAction({ stackDepth: pages.length, previousRoute, currentRoute, fallbackRoute })
    if (action.type === 'navigateBack') {
      Taro.navigateBack()
      return
    }
    Taro.switchTab({ url: action.url })
  },
  getCurrentPath: () => {
    const pages = Taro.getCurrentPages()
    if (pages.length > 0) {
      const current = pages[pages.length - 1]
      return `/${current.route}`
    }
    return '/'
  },
  getOrigin: () => '',
  getQueryParams: () => {
    const pages = Taro.getCurrentPages()
    if (pages.length > 0) {
      return pages[pages.length - 1].options || {}
    }
    return {}
  },
}

export const eventBus = {
  on: (event, handler) => Taro.eventCenter.on(event, handler),
  off: (event, handler) => Taro.eventCenter.off(event, handler),
  emit: (event) => Taro.eventCenter.trigger(event),
}

export const phone = {
  call: (number) => { Taro.makePhoneCall({ phoneNumber: number }) },
}

export const openLink = (url) => { Taro.setClipboardData({ data: url }) }

export const scanQRCode = () => new Promise((resolve, reject) => {
  Taro.scanCode({
    onlyFromCamera: true,
    scanType: ['qrCode', 'barCode'],
    success: (res) => resolve(res.result),
    fail: (err) => reject(err),
  })
})

export const getLocation = () => new Promise((resolve, reject) => {
  Taro.getLocation({
    type: 'gcj02',
    success: (res) => resolve({ latitude: res.latitude, longitude: res.longitude }),
    fail: (err) => reject(err),
  })
})

export const onPageScroll = (handler) => {
  Taro.onPageScroll(handler)
  return () => Taro.offPageScroll(handler)
}

export const env = {
  apiBaseUrl: process.env.TARO_APP_API_BASE_URL || 'https://wx.cadenzayueqi.com/api',
  version: process.env.TARO_APP_VERSION || '',
  iamExternalUrl: '',
  isDev: process.env.NODE_ENV === 'development',
  isWechatBrowser: false,
  isMiniProgram: true,
  isWechat: true,
}

let cachedSystemInfo = null
const getSystemInfoCached = () => {
  if (!cachedSystemInfo) {
    try {
      cachedSystemInfo = Taro.getSystemInfoSync()
    } catch {
      cachedSystemInfo = {}
    }
  }
  return cachedSystemInfo
}

export const getWindowSize = () => {
  const info = getSystemInfoCached()
  return { width: info.windowWidth || 375, height: info.windowHeight || 667 }
}

export const getStatusBarHeight = () => {
  const info = getSystemInfoCached()
  return info.statusBarHeight || 0
}

let cachedWindowInfo = null
const readWindowInfo = () => {
  if (typeof Taro.getWindowInfo === 'function') {
    try {
      const info = Taro.getWindowInfo()
      if (info && typeof info === 'object') return info
    } catch {
      // Fall through to getSystemInfoSync() on older/broken base libraries.
    }
  }
  try {
    return Taro.getSystemInfoSync()
  } catch {
    return {}
  }
}
const getWindowInfoCached = () => {
  if (!cachedWindowInfo) {
    cachedWindowInfo = readWindowInfo()
  }
  return cachedWindowInfo
}

// #3700: 底部系统安全区（Android 经典三键导航栏 / iOS home indicator），
// 运行期从 window/safeArea 信息计算，禁止硬编码机型像素。
export const getSafeAreaBottomInset = () => computeBottomSafeInset(getWindowInfoCached())

export const getViewportHeight = () => {
  const info = getWindowInfoCached()
  return Math.max(0, (Number(info.windowHeight) || 667) - getSafeAreaBottomInset())
}

// Weapp: wrap Taro.createCameraContext() for FaceVerify camera flow.
export const getCameraContext = () => Taro.createCameraContext()

export const wxLogin = () => new Promise((resolve, reject) => {
  const timer = setTimeout(() => reject(new Error('wxLogin timeout')), 5000)
  Taro.login({
    success: (res) => { clearTimeout(timer); resolve(res.code) },
    fail: (err) => { clearTimeout(timer); reject(err) },
  })
})

export const getPhoneNumber = (e) => {
  const { encryptedData, iv } = e.detail || {}
  return { encryptedData, iv, errMsg: e.detail?.errMsg }
}

// Weapp: Taro Input component fires e.detail.value.
export const getInputValue = (e) => e.detail?.value ?? ''

// #2327 S4: 小程序通过 openBusinessView 拉起支付分（package 由后端下发）。
// 失败如实返回 launched=false，由页面展示错误，不得伪造成功。
export const openCreditAssessment = (params = {}) => new Promise((resolve) => {
  if (!params.package) { resolve({ launched: false, mode: 'missing-package' }); return }
  Taro.openBusinessView({
    businessType: 'wxpayScoreUse',
    extraData: { package: params.package },
    success: () => resolve({ launched: true, mode: 'weapp' }),
    fail: (err) => resolve({ launched: false, mode: 'weapp', error: err?.errMsg || 'openBusinessView failed' }),
  })
})

export { toWeappRoute } from './navigation'
