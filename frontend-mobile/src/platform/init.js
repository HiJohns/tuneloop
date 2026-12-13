import { storage, session, request, navigation, env, wxLogin } from './index'
// #3230: 冷启动静默登录只接纳 role=GUEST（非 GUEST 丢弃 + 清 refresh_token）
import { adoptSilentGuestSession } from './guestSession'

let initCalled = false
let _initPermissionMapping = null
let _publicRoutes = []

export function setInitDeps(initPermissionMapping, publicRoutes) {
  _initPermissionMapping = initPermissionMapping
  _publicRoutes = publicRoutes
}

export function storeToken(accessToken, expiresIn = 3600, refreshToken) {
  const expiry = new Date().getTime() + (expiresIn * 1000)
  storage.setItem('token', accessToken)
  storage.setItem('token_expiry', expiry.toString())
  // #2111: refresh_token set-or-clear——登录响应缺失时必须清除旧值，
  // 防陈旧/跨上下文 refresh token 继续用于刷新（静默换身份）
  if (refreshToken) storage.setItem('refresh_token', refreshToken)
  else storage.removeItem('refresh_token')
}

export function parseJWT(token) {
  if (!token || !token.includes('.')) return {}
  try {
    return JSON.parse(atob(token.split('.')[1]))
  } catch (e) {
    return {}
  }
}

export function cachePermissions(claims) {
  const sysPerm = parseInt(claims.sys_perm) || 0
  const cusPerm = parseInt(claims.cus_perm) || 0
  storage.setItem('user_sys_perm', sysPerm.toString())
  storage.setItem('user_cus_perm', cusPerm.toString())
  storage.setItem('user_cus_perm_ext', claims.cus_perm_ext || '')
}

export function isNamespaceAdmin() {
  const sysPerm = parseInt(storage.getItem('user_sys_perm') || '0')
  const cusPerm = parseInt(storage.getItem('user_cus_perm') || '0')
  return sysPerm > 0 && cusPerm === 0
}

export function getWXConfig() {
  try {
    const config = storage.getJSON('app_config', {})
    return config.wx || null
  } catch {
    return null
  }
}

async function fetchConfig(retries = 3) {
  for (let i = 0; i < retries; i++) {
    try {
      const res = await request(`${env.apiBaseUrl}/config`)
      const data = await res.json()
      if (data.code === 20000) {
        storage.setJSON('app_config', data.data)
        if (typeof window !== 'undefined') window.APP_CONFIG = data.data
        return data.data
      }
    } catch {}
    if (i < retries - 1) await new Promise(r => setTimeout(r, 1000))
  }
  return null
}

export function getAppConfig() {
  return storage.getJSON('app_config', null)
}

export async function initializeApp() {
  if (initCalled) return
  initCalled = true

  const config = await fetchConfig()

  if (_initPermissionMapping) {
    _initPermissionMapping()
  }

  const token = storage.getItem('token')
  const path = navigation.getCurrentPath()

  // Handle promo QR open param (H5 browser flow): store ref code and route
  // to the profile page (ProtectedRoute redirects to login when unauthenticated).
  // weapp flow consumes ref via wxacode scene / page options instead.
  if (!env.isMiniProgram) {
    const params = navigation.getQueryParams()
    const openTarget = params.open
    const refCode = params.ref
    if (refCode) {
      storage.setItem('ref_code', refCode)
      session.setItem('post_auth_redirect', path)
    }
    if (openTarget === 'profile-complete') {
      session.setItem('show_login_reason', 'token_missing')
      navigation.redirect('/profile')
      return config
    }
  }

  if (!token && _publicRoutes && !_publicRoutes.includes(path)) {
    session.setItem('post_auth_redirect', path)
  }

  if (token) {
    cachePermissions(parseJWT(token))
  } else if (config && env.isMiniProgram) {
    // Defer silent guest login to avoid blocking page mount lifecycle
    setTimeout(() => ensureGuestToken(), 100)
  }

  return config
}

async function ensureGuestToken() {
  // #3230: 静默通道只允许产生匿名游客身份。旧实现无条件落盘 data.token，
  // 而 POST /api/auth/wx-login 对已绑定账号会返回真实账号令牌（双身份账号可能是员工），
  // 导致用户「什么都没做」身份就从顾客变成员工。
  await adoptSilentGuestSession({
    request,
    storage,
    wxLogin,
    apiBaseUrl: env.apiBaseUrl,
    parseJWT,
  })
}

export function showLoginReason() {
  const showReason = session.getItem('show_login_reason')
  if (showReason) {
    session.removeItem('show_login_reason')
    const message = {
      session_expired: '登录已过期，请重新登录',
      token_missing: '请先登录',
    }
    return message[showReason] || '请先登录'
  }
  return null
}
