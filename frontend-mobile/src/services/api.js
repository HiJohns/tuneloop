import Taro from '@tarojs/taro'
import { storage, session, cookie, request as platformRequest, downloadFile as platformDownloadFile, dialog, navigation, env, wxLogin as wxLoginCode, eventBus } from '../platform'
import { isContextDrift } from '../utils/sessionContext'
// #2497：错误出口必须经统一解析层，5xx 内部诊断（code>=50000 的中文 err 串）不得透传。
import { resolveErrorMessage } from './errorMessages'
import { computeExpiryMs } from './sessionToken.mjs'
import { isPublicPath, shouldDegrade } from './authRouting.mjs'

export { resolveErrorMessage, ERROR_CODE_MAP, ERROR_MESSAGE_MAP } from './errorMessages'
export const publicRoutes = ['/', '/instrument', '/content', '/cart', '/success', '/callback', '/mall']

// #3838: 注册页（profile-complete）单实例页面栈导航——重复点击/重复入口不再堆叠
// 多个相同路由实例。纯决策函数便于单测；执行器读取 Taro 页面栈。
function normalizePageRoute(entry) {
  let raw = ''
  if (typeof entry === 'string') raw = entry
  else if (entry && typeof entry === 'object') raw = entry.route || entry.path || ''
  return String(raw || '').split('?')[0].split('#')[0].replace(/^\/+|\/+$/g, '')
}

export function decideSinglePageNav(stackRoutes, targetUrl, options = {}) {
  const target = normalizePageRoute(targetUrl)
  if (!target) return { type: options.replace ? 'redirect' : 'navigate' }
  const routes = (Array.isArray(stackRoutes) ? stackRoutes : []).map(normalizePageRoute)
  if (routes.length > 0 && routes[routes.length - 1] === target) return { type: 'noop' }
  const idx = routes.lastIndexOf(target)
  if (idx >= 0) {
    const delta = routes.length - 1 - idx
    return delta > 0 ? { type: 'back', delta } : { type: 'noop' }
  }
  return { type: options.replace ? 'redirect' : 'navigate' }
}

export function openSinglePage(url, options = {}) {
  let pages = []
  try {
    if (typeof Taro.getCurrentPages === 'function') {
      const current = Taro.getCurrentPages()
      if (Array.isArray(current)) pages = current
    }
  } catch {
    pages = []
  }
  const stack = pages.map((p) => normalizePageRoute(p))
  const action = decideSinglePageNav(stack, url, options)
  if (action.type === 'noop') return action
  if (action.type === 'back') {
    Taro.navigateBack({ delta: action.delta })
    return action
  }
  if (action.type === 'redirect') {
    Taro.redirectTo({ url })
    return action
  }
  Taro.navigateTo({ url })
  return action
}

function isPublicRoute() {
  // #2326: 小程序 getCurrentPath() 返回 /pages-weapp/xxx/index，H5 可能带 query；
  // 统一交给平台感知的纯函数判定（此前小程序下恒为 false → 公开页 401 直接登出）。
  return isPublicPath(navigation.getCurrentPath(), { isMiniProgram: env.isMiniProgram })
}

if (env.isDev && typeof window !== 'undefined' && typeof window.wx === 'undefined') {
  console.log('[Dev Mode] Injecting mock wx object for browser debugging')
  window.wx = {
    miniProgram: {
      redirectTo: (options) => {
        console.log('[Mock wx.miniProgram] redirectTo:', options)
        navigation.redirect(options.url || '/login')
      },
      navigateTo: (options) => {
        console.log('[Mock wx.miniProgram] navigateTo:', options)
      },
      switchTab: (options) => {
        console.log('[Mock wx.miniProgram] switchTab:', options)
      }
    },
    scanQRCode: (options) => {
      console.log('[Mock wx] scanQRCode:', options)
      setTimeout(() => {
        if (options.success) {
          options.success({ resultStr: 'mock_qr_code_12345' })
        }
      }, 1000)
    },
    openLocation: (options) => {
      console.log('[Mock wx] openLocation:', options)
      window.open(`https://map.baidu.com/search/${options.latitude},${options.longitude}`, '_blank')
    },
    getLocation: (options) => {
      console.log('[Mock wx] getLocation:', options)
      if (options.success) {
        options.success({
          latitude: 39.9042,
          longitude: 116.4074
        })
      }
    },
    login: (options) => {
      console.log('[Mock wx] login:', options)
      if (options.success) {
        options.success({ code: 'mock_login_code_12345' })
      }
    }
  }
}

function isWeChatMiniProgram() {
  return typeof window !== 'undefined' &&
         window.__wxjs_environment === 'miniprogram'
}

export async function wxLogin() {
  return new Promise((resolve, reject) => {
    if (typeof wx === 'undefined' || !wx.login) {
      reject(new Error('Not in WeChat mini-program'))
      return
    }
    wx.login({
      success: async (res) => {
        try {
          const response = await platformRequest(`${env.apiBaseUrl}/wx/login`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ code: res.code }),
          })
          const data = await response.json()
          if (data.code === 20000 && data.data?.access_token) {
            storage.setItem('token', data.data.access_token)
            if (data.data.expires_in) {
              storage.setItem('token_expiry', (new Date().getTime() + data.data.expires_in * 1000).toString())
            }
            if (data.data.user) {
              storage.setJSON('user_info', data.data.user)
            }
            cachePermissions(parseJWT(data.data.access_token))
            resolve(data.data)
          } else {
            reject(new Error(data.message || 'Login failed'))
          }
        } catch (err) {
          reject(err)
        }
      },
      fail: (err) => reject(err),
    })
  })
}

export async function redirectToLogin(reason) {
  if (reason) {
    session.setItem('login_reason', reason)
  }

  if (reason && reason !== 'session_expired' && reason !== 'token_missing') {
    // dialog.confirm is async in weapp (native modal fallback) — must await, otherwise
    // the confirm is bypassed and the login flow runs behind the modal.
    const ok = await dialog.confirm('此功能需要登录，是否前往登录？')
    if (!ok) return
  }

  storage.removeItem('token')
  storage.removeItem('token_expiry')
  storage.removeItem('user_sys_perm')
  storage.removeItem('user_cus_perm')
  storage.removeItem('user_cus_perm_ext')
  session.removeItem('token')
  cookie.remove('token')

  if (isWeChatMiniProgram()) {
    // Multi-account login routing (#1639): reason='checkout' → source='checkout'
    // (cart submit / instant rent), anything else → source='profile' (我的).
    await resolveLogin(reason === 'checkout' ? 'checkout' : 'profile')
  } else {
    const wxConfig = window.APP_CONFIG?.wx || {}
    const iamUrl = wxConfig.iamExternalUrl || env.iamExternalUrl
    const clientId = wxConfig.iamClientId
    if (!clientId) {
      dialog.alert('无法获取配置，请刷新页面重试')
      return
    }
    const redirectUri = encodeURIComponent(navigation.getOrigin() + '/callback')
    const authUrl = `${iamUrl}/oauth/authorize?client_id=${clientId}&redirect_uri=${redirectUri}&response_type=code`
    navigation.redirect(authUrl)
  }
}

// storeLoginToken persists a wx-login-select token and emits loginSuccess.
function storeLoginToken(data) {
  if (!data?.access_token) return false
  storage.setItem('token', data.access_token)
  if (data.expires_in) {
    storage.setItem('token_expiry', (new Date().getTime() + data.expires_in * 1000).toString())
  }
  // #2111: set-or-clear（防陈旧跨上下文 refresh token）
  if (data.refresh_token) storage.setItem('refresh_token', data.refresh_token)
  else storage.removeItem('refresh_token')
  // #3487 D3: 预取 exchange_token 已被本次直登消费，不再留给随后打开的 account-select
  session.removeItem('wx_accounts_prefetched')
  cachePermissions(parseJWT(data.access_token))
  eventBus.emit('loginSuccess')
  return true
}

// #3487 D3: 直登成功后补齐登录点上下文元数据，与 account-select 登录口径一致。
function saveLoginContexts(loginContext, contexts) {
  try {
    storage.setItem('login_context', JSON.stringify(loginContext))
  } catch {}
  try {
    storage.setItem('login_contexts', JSON.stringify(
      (contexts || []).map(ct => ({ type: ct.type, label: ct.label }))
    ))
  } catch {}
}

// resolveLogin implements the WeChat multi-account login routing (#1639).
// source='profile' (个人中心「我的」): 0 → register, 1 → direct login,
// N → account-select page. source='checkout' (购物车提交/立即租赁):
// customer account exists → direct login; otherwise → register prompt modal.
// Only meaningful inside the WeChat mini-program (weapp).
// #2118：登录阶段耗时诊断（滚动保留最近 8 条，写入 session 供真机排障，不弹 UI）
function recordLoginDiag(phase, ms, ok) {
  try {
    let arr = []
    try { arr = JSON.parse(session.getItem('login_diag') || '[]') } catch { arr = [] }
    if (!Array.isArray(arr)) arr = []
    arr.push({ phase, ms, ok, ts: Date.now() })
    if (arr.length > 8) arr = arr.slice(arr.length - 8)
    session.setItem('login_diag', JSON.stringify(arr))
  } catch { /* 诊断失败忽略 */ }
}

export async function resolveLogin(source = 'profile') {
  if (!env.isMiniProgram) return false
  try {
    // #2118：阶段耗时诊断（仅保留最近若干条，无 UI 打扰；真机排障用）
    const tLogin = Date.now()
    const code = await wxLoginCode()
    recordLoginDiag('wx.login', Date.now() - tLogin, !!code)
    if (!code) return false
    const tAcc = Date.now()
    const resp = await platformRequest(`${env.apiBaseUrl}/auth/wx-accounts?code=${encodeURIComponent(code)}`)
    const result = await resp.json()
    recordLoginDiag('wx-accounts', Date.now() - tAcc, result.code === 20000)
    if (result.code !== 20000 || !result.data) return false
    const { accounts = [], exchange_token } = result.data
    // #2118：预取结果供 account-select 直接渲染——消除「退出后紧接的第二次 wx.login」
    //（微信端对紧接的 wx.login 可能节流，导致选择页 ~1 分钟才就绪）
    try {
      session.setItem('wx_accounts_prefetched', JSON.stringify({ accounts, exchange_token, ts: Date.now() }))
    } catch { /* 预取失败不影响主流程（account-select 会回退自取） */ }
    // #2027 S1 (B1): flatten to loginable contexts (org + customer). Falls back
    // to account-level fields when IAM did not supply contexts (older builds).
    const contexts = []
    accounts.forEach(a => {
      if (Array.isArray(a.contexts) && a.contexts.length > 0) {
        a.contexts.forEach(ct => contexts.push({ ...ct, user_id: a.user_id }))
      } else {
        contexts.push({
          type: a.is_customer ? 'customer' : 'org',
          org_id: a.org_id || '',
          label: a.is_customer ? '顾客' : (a.nickname || a.name || '员工'),
          user_id: a.user_id,
        })
      }
    })
    const customerCtx = contexts.find(c => c.type === 'customer')

    if (source === 'checkout') {
      if (customerCtx) {
        // Direct login as the customer context and return to the target page
        const loginResp = await platformRequest(`${env.apiBaseUrl}/auth/wx-login-select`, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ exchange_token, context: 'customer', user_id: customerCtx.user_id }),
        })
        const loginResult = await loginResp.json()
        if (loginResult.code === 20000 && storeLoginToken(loginResult.data)) {
          saveLoginContexts({ type: 'customer', context: 'customer' }, contexts)
          return true
        }
        dialog.alert(loginResult.message || '登录失败，请重试')
        return false
      }
      // No customer account → register prompt
      const wantRegister = await dialog.confirm('您尚未注册会员，要注册吗？')
      if (wantRegister) {
        // #1690: keep the origin (post_auth_redirect, written by the entry
        // before redirectToLogin) so registration completion returns to it.
        if (!session.getItem('post_auth_redirect')) {
          session.setItem('post_auth_redirect', '/checkout')
        }
        openSinglePage(`/pages-weapp/profile-complete/index?mode=member`)
      }
      return false
    }

    // source='profile'
    if (contexts.length === 0) {
      // Keep the exchange_token for the registration flow (#1644): the
      // WeChat code is single-use and consumed by wx-accounts above, so
      // wx-bind during register must use the exchange_token instead.
      session.setItem('wx_login_token', exchange_token || '')
      // Two-phase registration (#1663): if a pending registration session
      // exists, resume it (form prefill + jump to membership payment)
      // instead of creating a brand-new account.
      const pendingSid = session.getItem('pending_registration_session')
      if (pendingSid) {
        try {
          const statusResp = await platformRequest(`${env.apiBaseUrl}/auth/registration-sessions/me?session_id=${encodeURIComponent(pendingSid)}`)
          const statusResult = await statusResp.json()
          if (statusResult.code === 20000 && statusResult.data?.status === 'pending') {
            openSinglePage(`/pages-weapp/profile-complete/index?session_id=${pendingSid}`)
            return false
          }
          // Session gone or already completed → clear the stale marker.
          session.removeItem('pending_registration_session')
        } catch {
          session.removeItem('pending_registration_session')
        }
      }
      openSinglePage('/pages-weapp/profile-complete/index')
      return false
    }
    if (contexts.length === 1) {
      const only = contexts[0]
      const loginResp = await platformRequest(`${env.apiBaseUrl}/auth/wx-login-select`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          exchange_token,
          context: only.type === 'customer' ? 'customer' : only.org_id,
          user_id: only.user_id,
        }),
      })
      const loginResult = await loginResp.json()
      if (loginResult.code === 20000 && storeLoginToken(loginResult.data)) {
        saveLoginContexts(
          {
            type: only.type === 'customer' ? 'customer' : 'org',
            context: only.type === 'customer' ? 'customer' : (only.org_id || ''),
          },
          contexts
        )
        return true
      }
      dialog.alert(loginResult.message || '登录失败，请重试')
      return false
    }
    navigation.navigateTo('/pages-weapp/account-select/index')
    return false
  } catch (err) {
    console.error('[resolveLogin] failed:', err)
    dialog.alert('登录失败，请重试')
    return false
  }
}

let lastDegradeAt = 0

export function degradeToGuest() {
  // #2326: 并发 401 只降级一次（窗口内重复调用直接返回，避免重复跳转）
  const now = Date.now()
  if (!shouldDegrade(now, lastDegradeAt)) return
  lastDegradeAt = now

  session.setItem('guest_degradation', '1')
  storage.removeItem('token')
  storage.removeItem('token_expiry')
  // #3230: 会话降级后不得再用陈旧 refresh token 静默续签（否则会静默换回另一个身份），
  // 与 #2111 set-or-clear 口径一致。
  storage.removeItem('refresh_token')
  storage.removeItem('user_sys_perm')
  storage.removeItem('user_cus_perm')
  storage.removeItem('user_cus_perm_ext')
  storage.removeItem('login_contexts') // #2081: 会话失效后不残留上一账号的身份列表
  storage.removeItem('login_context') // #2111: 清除所选上下文记录（防跨会话误判漂移）
  session.removeItem('wx_accounts_prefetched') // #2118: 清除登录预取
  session.removeItem('token')
  cookie.remove('token')
  session.setItem('logged_out_due_expiry', '1')
  // #2326: 平台化回首页（weapp 走 switchTab，'/': 非注册页面会导致 redirectTo:fail）
  navigation.resetToHome()
}

export function parseJWT(token) {
  if (!token || !token.includes('.')) return {}
  try {
    return JSON.parse(atob(token.split('.')[1]))
  } catch {
    return {}
  }
}

function cachePermissions(claims) {
  const sysPerm = parseInt(claims.sys_perm) || 0
  const cusPerm = parseInt(claims.cus_perm) || 0
  storage.setItem('user_sys_perm', sysPerm.toString())
  storage.setItem('user_cus_perm', cusPerm.toString())
  storage.setItem('user_cus_perm_ext', claims.cus_perm_ext || '')
}

export function getToken() {
  const token = storage.getItem('token')
  const expiry = storage.getItem('token_expiry')

  if (token && expiry) {
    const now = new Date().getTime()
    if (now <= parseInt(expiry)) {
      return token
    }
  }

  const sessionToken = session.getItem('token')
  if (sessionToken) return sessionToken

  return null
}

// #2184: 上传通道认证失效归一化（统一 401/认证码 → 文案，消除各调用点内联重复）。
// resp: platform.uploadFile 返回值（H5 Response 含 .status；weapp { ok, status, data }）
// data: 已解析的响应体（可选）
// 返回统一错误消息；非认证错误返回 null（调用方回退 resolveErrorMessage）。
const UPLOAD_AUTH_CODES = [40100, 40104, 40105, 40106, 40107]
export function resolveUploadError(resp, data) {
  const status = resp?.status
  const code = data?.code
  if (status === 401 || UPLOAD_AUTH_CODES.includes(code)) {
    return '登录态已失效，请重新登录'
  }
  return null
}

// #3160: 上传失败文案的单一出口。
// 优先认证失效（保持 resolveUploadError 既有语义，12 个上传调用点行为不变），
// 其余交给 resolveErrorMessage：服务端 CJK message 原样透传、已知 ASCII message 走码表、
// 响应体缺失/非 JSON 回落调用点 fallback。
// 禁止按码白名单硬映射固定文案——同一 40002/40902 承载多种语义（如「仅支持 JPEG/PNG/WebP」
// 与「请先上传身份证正反面」），按码猜会把服务端原文覆盖成通用串。
export function resolveUploadFailureMessage(resp, data, fallback) {
  const authErr = resolveUploadError(resp, data)
  if (authErr) return authErr
  if (!data || typeof data !== 'object') return fallback
  return resolveErrorMessage(data, fallback)
}

export function getCartKey() {
  const token = getToken()
  if (!token) return 'cart'
  try {
    const payload = JSON.parse(atob(token.split('.')[1]))
    const userId = payload.sub || payload.user_id || payload.id
    if (userId) return `cart_${userId}`
  } catch {}
  return 'cart'
}

export function getTokenFromCookie() {
  return cookie.get('token')
}

// #1735: semantic 401 codes from the backend auth chain. The account is
// gone (40105), deactivated (40106) or the token predates a credential
// change (40107). These must NOT be rescued via silent refresh — the
// session is irrecoverable and the user must re-login.
const AUTH_INVALID_CODES = [40105, 40106, 40107]

function isAuthInvalidCode(code) {
  return AUTH_INVALID_CODES.includes(code)
}

async function refreshAccessToken() {
  const refreshToken = storage.getItem('refresh_token')
  if (!refreshToken) throw new Error('No refresh token')

  const response = await platformRequest(`${env.apiBaseUrl}/auth/refresh`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ refresh_token: refreshToken }),
  })

  if (!response.ok) throw new Error('Token refresh failed')

  const data = await response.json()
  if (data.code === 20000 && data.data?.access_token) {
    storage.setItem('token', data.data.access_token)
    // #2325: 续期必须同步刷新过期时间；否则下一次 getToken() 仍判过期 → 反复 401 → 最终登出
    storage.setItem('token_expiry', String(computeExpiryMs(data.data.expires_in, data.data.access_token)))
    if (data.data.refresh_token) storage.setItem('refresh_token', data.data.refresh_token)
    // #2111: 刷新后上下文一致性校验——漂移即清会话并引导重登（杜绝静默换身份）
    const lc = storage.getJSON('login_context')
    if (lc && isContextDrift(lc, parseJWT(data.data.access_token))) {
      storage.removeItem('token')
      storage.removeItem('token_expiry')
      storage.removeItem('refresh_token')
      storage.removeItem('login_context')
      storage.removeItem('login_contexts')
      session.removeItem('wx_accounts_prefetched') // #2118
      throw new Error('身份已变化，请重新登录')
    }
    return data.data.access_token
  }
  throw new Error('Invalid refresh response')
}

function processApiResponse(endpoint, data) {
  if (Array.isArray(data)) {
    return data
  }

  if (data && typeof data === 'object') {
    if (Array.isArray(data.data)) return data.data
    if (Array.isArray(data.items)) return data.items
    if (Array.isArray(data.result)) return data.result
    if (Array.isArray(data.list)) return data.list

    if (data.data && typeof data.data === 'object') {
      if (Array.isArray(data.data.instruments)) return data.data.instruments
      if (Array.isArray(data.data.list)) return data.data.list
    }

    if (data.success && Array.isArray(data.data)) return data.data

    if (data.code === 0 && Array.isArray(data.data)) return data.data
    if (data.code === 20000 && Array.isArray(data.data)) return data.data
  }

  return data
}

export async function request(endpoint, options = {}) {
  console.log('[API Debug] Making request to:', endpoint)

  const token = getToken()
  console.log('[API Debug] Token found:', !!token)

  const headers = {
    'Content-Type': 'application/json',
    ...options.headers,
  }
  if (token) {
    headers['Authorization'] = `Bearer ${token}`
  }

  const response = await platformRequest(`${env.apiBaseUrl}${endpoint}`, {
    ...options,
    headers,
  })

  if (response.status === 401) {
    if (isPublicRoute()) {
      return []
    }
    try {
      const body = await response.clone().json()
      if (body.code === 40104) return []
      if (isAuthInvalidCode(body.code)) {
        // #1735: skip refresh — a revoked session must not mint new tokens.
        degradeToGuest()
        return []
      }
    } catch {}
    try {
      const newToken = await refreshAccessToken()
      headers['Authorization'] = `Bearer ${newToken}`
      const retryResp = await platformRequest(`${env.apiBaseUrl}${endpoint}`, { ...options, headers })
      if (retryResp.ok) {
        const retryData = await retryResp.json()
        return processApiResponse(endpoint, retryData)
      }
    } catch {}
    degradeToGuest()
    return []
  }

  if (!response.ok) {
    const error = await response.json().catch(() => ({ message: 'Request failed' }))
    // #3004（纠正 #2202）：核身受限（40310）**不再**全局跳转；把结构化错误交回调用点，
    // 由下单/支付入口用可关闭对话框处理（#3005）。返回 `[]` 会静默吞错（红线），必须抛出。
    if (error.code === 40310) {
      const blocked = new Error(
        resolveErrorMessage({ code: error.code, message: error.message }, '请先完成实名认证'),
      )
      blocked.code = 40310
      if (error.data !== undefined) blocked.data = error.data
      throw blocked
    }
    // #2497：走集中解析（code>=50000 忽略内部中文串，改 code 家族文案）。
    const resolvedMessage = resolveErrorMessage(
      { code: error.code, message: error.message },
      '请求失败，请重试',
    )
    const requestError = new Error(resolvedMessage)
    if (error.code !== undefined) requestError.code = error.code
    // #2979: 结构化错误体（如重复地址的 `data.address_id`）必须透出，否则调用方
    // 只能按文案匹配。只追加字段，不改 L1/L2/L3 文案解析层序。
    if (error.data !== undefined) requestError.data = error.data
    throw requestError
  }

  const data = await response.json()

  if (data.code === 40101 || data.code === 401) {
    try {
      const newToken = await refreshAccessToken()
      headers['Authorization'] = `Bearer ${newToken}`
      const retryResp = await platformRequest(`${env.apiBaseUrl}${endpoint}`, { ...options, headers })
      if (retryResp.ok) {
        const retryData = await retryResp.json()
        return processApiResponse(endpoint, retryData)
      }
    } catch {}
    degradeToGuest()
    return []
  }

  return processApiResponse(endpoint, data)
}

export async function apiFetch(url, options = {}) {
  const token = getToken()

  const headers = {
    'Content-Type': 'application/json',
    ...options.headers,
  }

  // auth:false — anonymous calls (#1681): two-phase registration prepay runs
  // without an account; a stale token from a previous login would 401.
  if (token && options.auth !== false) {
    headers['Authorization'] = `Bearer ${token}`
  }

  const response = await platformRequest(url, {
    ...options,
    headers,
  })

  if (response.status === 401 && !url.includes('/public/')) {
    if (isPublicRoute()) {
      throw new Error('Unauthorized')
    }
    const body = await response.clone().json().catch(() => null)
    if (body) {
      if (body.code === 40104) return response
      if (isAuthInvalidCode(body.code)) {
        // #1735: session irrecoverable — clear credentials, no refresh.
        degradeToGuest()
        throw new Error('Unauthorized')
      }
    }
    try {
      const newToken = await refreshAccessToken()
      headers['Authorization'] = `Bearer ${newToken}`
      const retryResp = await platformRequest(url, { ...options, headers })
      if (retryResp.ok || retryResp.status !== 401) return retryResp
    } catch {}
    degradeToGuest()
    throw new Error('Unauthorized')
  }

  return response
}

export const api = {
  get: (endpoint) => request(endpoint),
  post: (endpoint, data) => request(endpoint, { method: 'POST', body: JSON.stringify(data) }),
  put: (endpoint, data) => request(endpoint, { method: 'PUT', body: JSON.stringify(data) }),
  delete: (endpoint) => request(endpoint, { method: 'DELETE' }),
}

export const instrumentsApi = {
  list: () => api.get('/instruments'),
  get: (id) => api.get(`/instruments/${id}`),
  getPricing: (id) => api.get(`/instruments/${id}/pricing`),
  create: (data) => api.post('/instruments', data),
}

// #3427: 订单担保协议实例 PDF 下载（鉴权端点，禁止拼 /uploads 公开路径）。
// token 只在此处注入；weapp/H5 的传输差异由 platform.downloadFile 抽象。
export async function downloadOrderAgreement(orderId) {
  const token = getToken()
  const headers = {}
  if (token) headers.Authorization = `Bearer ${token}`
  const url = `${env.apiBaseUrl}/orders/${orderId}/agreement/instance`
  return platformDownloadFile({ url, headers, fileName: '担保协议.pdf' })
}

export const ordersApi = {
  preview: (data) => api.post('/orders/preview', data),
  create: (data) => api.post('/user/orders', data),
  batchCreate: (data) => api.post('/user/orders/batch', data),
  transferOwnership: (id) => api.post(`/orders/${id}/transfer-ownership`),
  terminate: (id) => api.put(`/orders/${id}/terminate`),
  getOverdue: () => api.get('/overdue-leases'),
}

export const sitesApi = {
  list: () => api.get('/common/sites'),
  nearby: (params) => api.get(`/common/sites/nearby?lat=${params.lat}&lng=${params.lng}`),
  get: (id) => api.get(`/common/sites/${id}`),
  create: (data) => api.post('/merchant/sites', data),
  update: (id, data) => api.put(`/merchant/sites/${id}`, data),
  delete: (id) => api.delete(`/merchant/sites/${id}`),
}

export const inventoryApi = {
  list: () => api.get('/merchant/inventory'),
  transfer: (data) => api.post('/merchant/inventory/transfer', data),
  listTransfers: () => api.get('/merchant/inventory/transfers'),
}

export const ownershipApi = {
  get: (id) => api.get(`/user/ownership/${id}`),
  download: (id) => api.get(`/user/ownership/${id}/download`),
}

export const warehouseApi = {
  listOrders: (params = {}) => {
    const query = new URLSearchParams()
    if (params.status) query.set('status', params.status)
    if (params.site_id) query.set('site_id', params.site_id)
    if (params.page) query.set('page', params.page)
    if (params.pageSize) query.set('pageSize', params.pageSize)
    const qs = query.toString()
    return api.get(`/warehouse/orders${qs ? '?' + qs : ''}`)
  },
}

export const appealsApi = {
  submit: (data) => api.post('/appeals', data),
  agree: (damageReportId) => api.post(`/appeals/${damageReportId}/agree`),
  list: () => api.get('/user/appeals'),
  get: (id) => api.get(`/appeals/${id}`),
}

// #3824: optional scope/group query params. Without params the URL is unchanged
// (backward compatible default = current login context on the server).
const buildNotificationQuery = (params = {}) => {
  const parts = []
  if (params && params.scope) parts.push(`scope=${encodeURIComponent(params.scope)}`)
  if (params && params.group) parts.push(`group=${encodeURIComponent(params.group)}`)
  return parts.length ? `?${parts.join('&')}` : ''
}

export const notificationApi = {
  list: (params) => api.get(`/notifications${buildNotificationQuery(params)}`),
  detail: (id) => api.get(`/notifications/${id}`),
  unreadCount: (params) => api.get(`/notifications/unread-count${buildNotificationQuery(params)}`),
  markRead: (id) => api.post(`/notifications/${id}/read`),
  markAllRead: (params) => api.post(`/notifications/mark-all-read${buildNotificationQuery(params)}`),
}

export const contractsApi = {
  list: () => api.get('/user/contracts'),
  get: (id) => api.get(`/user/contracts/${id}`),
}

export const addressesApi = {
  list: () => api.get('/user/addresses'),
  create: (data) => api.post('/user/addresses', data),
  update: (id, data) => api.put(`/user/addresses/${id}`, data),
  setDefault: (id) => api.put(`/user/addresses/${id}/default`),
  delete: (id) => api.delete(`/user/addresses/${id}`),
}

export const guarantorsApi = {
  list: () => api.get('/user/guarantors'),
  create: (data) => api.post('/user/guarantors', data),
  delete: (id) => api.delete(`/user/guarantors/${id}`),
  // #1782: ID card OCR for guarantor deposit-free application
  idcardOCR: (storageKey, side) => api.post('/user/idcard-ocr', { storage_key: storageKey, side }),
}

export const pointsApi = {
  balance: () => api.get('/user/points/balance'),
  transactions: (params) => api.get('/user/points/transactions', params),
}

export function resendEmailConfirmation() {
  return api.post('/users/me/resend-email-confirmation')
}

export const permissionConfigApi = {
  getMapping: () => api.get('/config/permissions'),
}

let permissionMappingLoaded = false

export async function initPermissionMapping() {
  if (permissionMappingLoaded) return
  const token = getToken()
  if (!token) return
  try {
    const resp = await permissionConfigApi.getMapping()
    if (resp && resp.code === 20000) {
      storage.setJSON('permission_mapping', resp.data.cus_perm_mapping || {})
      permissionMappingLoaded = true
    }
  } catch (e) {
    console.warn('[Permissions] Failed to load permission mapping')
  }
}

export default api
