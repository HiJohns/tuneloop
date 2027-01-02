import Logger from '../utils/logger'
import { isIdleTimeoutPayload } from '../utils/pcSession'
import { saveCurrentPostAuthRedirect } from '../utils/authRedirect'
import { resolveHttpFailure } from './apiError'

const API_BASE_URL = import.meta.env.VITE_API_BASE_URL || '/api'

function getToken() {
  const localToken = localStorage.getItem('token')
  const expiry = localStorage.getItem('token_expiry')

  if (localToken && expiry) {
    const now = new Date().getTime()
    if (now < parseInt(expiry)) {
      return localToken
    } else {
      localStorage.removeItem('token')
      localStorage.removeItem('token_expiry')
    }
  }

  const sessionToken = sessionStorage.getItem('token')
  if (sessionToken) return sessionToken

  const cookies = document.cookie.split(';')
  for (const cookie of cookies) {
    const trimmed = cookie.trim()
    const eqPos = trimmed.indexOf('=')
    if (eqPos > 0) {
      const name = trimmed.substring(0, eqPos)
      const value = trimmed.substring(eqPos + 1)
      if (name === 'token') {
        return decodeURIComponent(value)
      }
    }
  }

  return null
}

function getRefreshToken() {
  const rt = localStorage.getItem('refresh_token')
  console.log('%c[AUTH DEBUG] getRefreshToken:', 'color: blue;', rt ? `found (${rt.substring(0, 10)}...)` : 'NOT FOUND')
  return rt
}

function storeTokens(accessToken, refreshToken) {
  const token = typeof accessToken === 'string' ? accessToken : accessToken?.access_token
  const refresh = typeof refreshToken === 'string' ? refreshToken : accessToken?.refresh_token
  if (token) {
    localStorage.setItem('token', token)
    try {
      const payload = JSON.parse(atob(token.split('.')[1]))
      const expTime = payload.exp ? new Date(payload.exp * 1000) : null
      if (expTime) {
        localStorage.setItem('token_expiry', String(expTime.getTime()))
        console.error(`%c🔑 Token 过期时间: ${expTime.toLocaleTimeString()}`, 'color: red; font-weight: bold')
      }
    } catch (e) {}
  }
  if (refresh) {
    localStorage.setItem('refresh_token', refresh)
  }
}

function storePermVersion(permVersion) {
  localStorage.setItem('perm_version', String(permVersion || 0))
}

function getPermVersion() {
  return parseInt(localStorage.getItem('perm_version') || '0')
}

function clearTokens() {
  localStorage.removeItem('token')
  localStorage.removeItem('refresh_token')
  localStorage.removeItem('perm_version')
  sessionStorage.removeItem('token')
  document.cookie = 'token=; expires=Thu, 01 Jan 1970 00:00:00 UTC; path=/;'
}

function isWeChatBrowser() {
  const ua = navigator.userAgent.toLowerCase()
  return ua.indexOf('micromessenger') !== -1
}

function redirectToIAM() {
  const iamUrl = window.APP_CONFIG?.pc?.iamExternalUrl || import.meta.env.VITE_BEACONIAM_EXTERNAL_URL || ''
  const clientId = window.APP_CONFIG?.pc?.iamClientId
  if (!clientId) {
    alert('无法获取配置，请刷新页面重试')
    return
  }
  const redirectUri = encodeURIComponent(window.location.origin + '/callback')
  
  if (isWeChatBrowser()) {
    // WeChat-specific flow - force web login for better compatibility
    const webLoginUrl = `${iamUrl}/oauth/authorize?client_id=${clientId}&redirect_uri=${redirectUri}&response_type=code&force_web=1`
    window.location.href = webLoginUrl
  } else {
    // Standard OAuth flow
    const authUrl = `${iamUrl}/oauth/authorize?client_id=${clientId}&redirect_uri=${redirectUri}&response_type=code&noRegister=1`
    window.location.href = authUrl
  }
}

function isTokenExpiringSoon(token) {
  if (!token) return true
  try {
    const payload = JSON.parse(atob(token.split('.')[1]))
    const expTime = payload.exp * 1000
    const now = Date.now()
    const timeLeft = expTime - now
    // Token有效期15分钟，当剩余<5分钟时触发续期
    const REFRESH_THRESHOLD = 5 * 60 * 1000  // 5分钟
    return timeLeft < REFRESH_THRESHOLD
  } catch (e) {
    Logger.error('AUTH', 'Failed to parse token:', e)
    return true
  }
}

// #2456: idle 过期已置位 logout_reason='idle_timeout'，后续通用认证失败分支
// 不得覆盖该提示（否则用户看到的是「身份验证失败」而不是「登录已超时」）。
function isIdleLogoutPending() {
  return localStorage.getItem('logout_reason') === 'idle_timeout'
}

async function handleAuthError(token, retryCount, endpoint, options) {
  console.log('%c[AUTH DEBUG] handleAuthError called', 'color: orange;', {
    endpoint, retryCount, hasToken: !!token,
    timestamp: new Date().toISOString()
  })

  if (retryCount < 1) {
    try {
      await refreshAccessToken()
      Logger.log('AUTH', 'Token refreshed after auth error, retrying request')
      return await request(endpoint, options, retryCount + 1)
    } catch (e) {
      console.error('%c[AUTH DEBUG] refreshAccessToken FAILED:', 'color: red;', e.message)
      Logger.warn('AUTH', 'Token refresh failed in handleAuthError:', e.message)
      // #2456: idle 过期已经跳转并写明原因，这里不得再覆盖 logout_reason。
      if (isIdleLogoutPending()) return
    }
  }

   console.log('%c[AUTH DEBUG] Auth failed → clearing tokens → redirecting to IAM', 'color: red;')
   Logger.warn('AUTH', 'Auth failed, redirecting to IAM login')
   clearTokens()
   localStorage.setItem('logout_reason', 'auth_failed')
   saveCurrentPostAuthRedirect()
   window.location.href = '/logout'

  // 返回特殊标记表示认证失败
}

async function refreshAccessToken() {
  const refreshToken = getRefreshToken()
  if (!refreshToken) {
    throw new Error('No refresh token available')
  }
  
  const response = await fetch(`${API_BASE_URL}/auth/refresh`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ refresh_token: refreshToken })
  })
  
  if (!response.ok) {
    // #2456: PC 后台静置超时 —— 后端拒绝续期时返回 code 40110
    // （message：登录已超时，请重新登录）。必须清空本地会话并回登录页，
    // 不能落到通用 'Token refresh failed'（否则用户停在半登录态）。
    const payload = await response.json().catch(() => null)
    if (isIdleTimeoutPayload(payload)) {
      Logger.warn('AUTH', 'PC session idle timeout, re-login required')
      clearTokens()
      localStorage.setItem('logout_reason', 'idle_timeout')
      saveCurrentPostAuthRedirect()
      window.location.href = '/logout'
      throw new Error('Session idle timeout (40110)')
    }
    throw new Error('Token refresh failed')
  }
  
  const data = await response.json()
  if (data.code === 20000 && data.data) {
    storeTokens(data.data.access_token, data.data.refresh_token)
    return data.data.access_token
  }
  
  throw new Error('Invalid refresh response')
}

// #2456: PC 后台活动上报 —— 仅由显式用户交互触发（utils/pcSession.startActivityTracking
// 已按 60s 节流）；后台轮询不调用本函数，否则 idle 永远不会触发（Accepted Plan D3）。
export async function reportPCActivity() {
  const token = getToken()
  if (!token) return null
  try {
    const response = await fetch(`${API_BASE_URL}/auth/pc-activity`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${token}` },
    })
    if (!response.ok) return null
    return await response.json()
  } catch (e) {
    Logger.warn('AUTH', 'PC activity report failed:', e.message)
    return null
  }
}

// #2181: 供非 request() 通道（如带进度的 XHR 上传）获取"新鲜" token——
// 复用 request() 的滑窗续期判断，避免各自实现。
export async function ensureFreshToken() {
  let token = getToken()
  if (token && isTokenExpiringSoon(token)) {
    try {
      await refreshAccessToken()
      token = getToken()
    } catch (e) {
      Logger.warn('AUTH', 'ensureFreshToken refresh failed:', e.message)
    }
  }
  return token
}

// #2046: 导出/模板下载专用 blob 请求 —— 对齐 auditLogApi.export 行为（getToken+Bearer，
// 纯函数，不新增滑窗续期/401 重放）。返回 Blob；!ok 时读取响应体 JSON message
// 并构造 ApiError（#3427：禁止固定吞掉后端 40003/40400/50000 文案）。
async function fetchBlob(endpoint, { params, method = 'GET', body } = {}) {
  const qs = params
    ? '?' + new URLSearchParams(
        Object.entries(params).filter(([, v]) => v !== undefined && v !== null && v !== '')
      ).toString()
    : ''
  const headers = {}
  const token = getToken()
  if (token) headers['Authorization'] = `Bearer ${token}`
  const resp = await fetch(`${API_BASE_URL}${endpoint}${qs}`, {
    method,
    headers,
    ...(body !== undefined && { body: typeof body === 'string' ? body : JSON.stringify(body) }),
  })
  if (!resp.ok) {
    const payload = await resp.json().catch(() => null)
    const failure = resolveHttpFailure(resp.status, payload)
    if (failure.kind === 'throw') throw failure.value
    const error = new Error((failure.value && failure.value.message) || '导出失败')
    error.name = 'ApiError'
    error.status = resp.status
    if (failure.value && failure.value.code !== undefined) error.code = failure.value.code
    throw error
  }
  return await resp.blob()
}

async function request(endpoint, options = {}, retryCount = 0) {
  const method = options.method || 'GET'
  Logger.api(endpoint, method, { timestamp: new Date().toISOString() })
  
  let token = getToken()

  // Step 2: 实现滑动窗口续期 - 在请求前检查 Token 状态
  if (token && isTokenExpiringSoon(token) && retryCount === 0) {
    try {
      await refreshAccessToken()
      Logger.log('AUTH', 'Token auto-refreshed (sliding window)')
      // 刷新后重新获取 token
      token = getToken()
    } catch (e) {
      Logger.warn('AUTH', 'Token refresh failed:', e.message)
      // #2456: idle 过期已清 token 并跳转，终止本次请求，避免用旧 token 再打一轮。
      if (isIdleLogoutPending()) return []
    }
}
  
  const headers = {
    ...options.headers,
  }
  // Don't set Content-Type for FormData — browser will auto-set multipart/form-data with boundary
  if (!(options.body instanceof FormData)) {
    headers['Content-Type'] = 'application/json'
  }
  if (token) {
    headers['Authorization'] = `Bearer ${token}`
  }

  const response = await fetch(`${API_BASE_URL}${endpoint}`, {
    ...options,
    headers,
  })

  // Check perm_version mismatch and force re-login if changed
  const responsePermVersion = response.headers.get('x-perm-version')
  if (responsePermVersion) {
    const serverVersion = parseInt(responsePermVersion)
    const storedVersion = getPermVersion()
    if (serverVersion > 0 && storedVersion > 0 && serverVersion !== storedVersion) {
      console.warn('[AUTH] perm_version changed:', storedVersion, '->', serverVersion, ', forcing re-login')
      clearTokens()
      localStorage.setItem('logout_reason', 'session_expired')
      saveCurrentPostAuthRedirect()
      window.location.href = '/logout'
      throw new Error('Permission version changed, please re-login')
    }
  }

  // Handle 401 Unauthorized
  // 统一处理：调用通用认证错误处理函数
  if (response.status === 401) {
    // #1735: semantic auth-invalid codes — account deleted (40105) /
    // deactivated (40106) / token revoked by credential change (40107).
    // Skip refresh: a revoked session must not mint new tokens.
    const body = await response.clone().json().catch(() => null)
    // #2454 R6: 40104 = 组织上下文缺失（PC 拿着空组织 token 调受保护接口）。
    // 刷新救不回来（refresh 会回到同一空上下文），直接清 token 并以专属原因登出。
    if (body && body.code === 40104) {
      console.warn('[AUTH] Organization context missing (40104) → clearing tokens → org_context_missing')
      Logger.warn('AUTH', 'Org context missing (40104), clearing session')
      clearTokens()
      localStorage.setItem('logout_reason', 'org_context_missing')
      saveCurrentPostAuthRedirect()
      window.location.href = '/logout'
      return []
    }
    if (body && [40105, 40106, 40107].includes(body.code)) {
      console.warn('[AUTH] Session invalid (code ' + body.code + ') → clearing tokens → re-login required')
      Logger.warn('AUTH', 'Auth invalid code ' + body.code + ', clearing session')
      clearTokens()
      localStorage.setItem('logout_reason', 'auth_failed')
      saveCurrentPostAuthRedirect()
      window.location.href = '/logout'
      return []
    }
    const result = await handleAuthError(token, retryCount, endpoint, options)
    if (result && result.__authFailed) {
      // 认证失败，已经跳转，直接返回
      return []
    }
    // 如果刷新成功并返回数据，直接返回
    if (result && !result.__authFailed) {
      return result
    }
  }

  if (!response.ok) {
    // #2563：非 2xx 映射的唯一 owner 是 services/apiError.js（404/409 返回对象，其余抛 Error
    // 并带 code/status/data）；本处只做适配，不再内联 status→形态的分支。
    const payload = await response.json().catch(() => ({ message: 'Request failed' }))
    const failure = resolveHttpFailure(response.status, payload)
    if (failure.kind === 'result') return failure.value
    throw failure.value
  }

  const data = await response.json()
  
  // Log non-200 responses for debugging
  if (data.code !== 20000) {
    Logger.error('API', `Non-200 response: ${endpoint}`, { status: response.status, body: data })
  } else {
    Logger.api(endpoint, method, { status: response.status, code: data.code })
  }
  
  // Handle 40101 token expired
  if (data.code === 40101) {
    const result = await handleAuthError(token, retryCount, endpoint, options)
    if (result && result.__authFailed) {
      return { code: 40101, message: '认证失败', data: null }
    }
    if (result && !result.__authFailed) {
      return result
    }
  }
  
  // 统一响应格式处理: 优先返回完整响应对象，让调用方自行处理
  // 后端标准格式: { code: 20000, data: ..., message: ... }
  if (data && typeof data === 'object') {
    // 如果是标准响应格式，直接返回完整对象
    if ('code' in data) {
      return data
    }
    // 兼容旧格式: { success: true, data: ... }
    if ('success' in data) {
      return data
    }
  }
  
  // 原始数组响应
  if (Array.isArray(data)) {
    return { code: 20000, data: data }
  }
  
  // 其他情况返回原始数据
  return data
}

export const api = {
  get: (endpoint, options = {}) => {
    if (options.params) {
      const qs = new URLSearchParams(
        Object.entries(options.params).filter(([, v]) => v !== undefined && v !== null && v !== '')
      ).toString()
      return request(`${endpoint}${qs ? '?' + qs : ''}`)
    }
    return request(endpoint)
  },
  post: (endpoint, data) => request(endpoint, { method: 'POST', body: JSON.stringify(data) }),
  put: (endpoint, data) => request(endpoint, { method: 'PUT', body: JSON.stringify(data) }),
  delete: (endpoint, data) => request(endpoint, {
    method: 'DELETE',
    ...(data ? { body: JSON.stringify(data) } : {}),
  }),
  // uploadFile sends multipart/form-data (FormData) — must not be JSON-serialized.
  uploadFile: (endpoint, formData) => request(endpoint, { method: 'POST', body: formData }),
}

export const instrumentsApi = {
  list: (params = {}) => {
    const query = new URLSearchParams(params).toString()
    return api.get(`/instruments${query ? '?' + query : ''}`)
  },
  get: (id) => api.get(`/instruments/${id}`),
  getPricing: (id) => api.get(`/instruments/${id}/pricing`),
  getLevels: () => api.get('/instruments/levels'),
  batchImportPreview: (file) => {
    const formData = new FormData()
    formData.append('file', file)
    return request('/instruments/batch-import/preview', {
      method: 'POST',
      body: formData,
      headers: {}
    })
  },
  batchImportMedia: (file, sessionId) => {
    const formData = new FormData()
    formData.append('file', file)
    formData.append('session_id', sessionId)
    return request('/instruments/batch-import/media', {
      method: 'POST',
      body: formData,
      headers: {}
    })
  },
  batchImport: (sessionId, propertyResolutions = []) => api.post('/instruments/batch-import', { session_id: sessionId, property_resolutions: propertyResolutions }),
  getFilterOptions: () => api.get('/instruments/filter-options'),
  createMedia: (id, data) => api.post(`/instruments/${id}/media`, data),
  setMediaDisplay: (id, data) => api.put(`/instruments/${id}/media/display`, data),
  deleteMediaBatch: (id, batchId) => api.delete(`/instruments/${id}/media/${batchId}`),
  deleteMediaKey: (id, storageKey) => api.delete(`/instruments/${id}/media/key/${storageKey}`),
  getMedia: (id) => api.get(`/instruments/${id}/media`),
  displayImageUpload: (id, file) => {
    const formData = new FormData()
    formData.append('image', file)
    return request(`/instruments/${id}/display-image`, {
      method: 'POST',
      body: formData,
      headers: {}
    })
  },
  getActivityLog: (id) => api.get(`/instruments/${id}/activity-log`),
  sortInstrument: (id, direction) => api.put(`/instruments/${id}/sort`, { direction }),
}

export const ordersApi = {
  list: (params = {}) => {
    const query = new URLSearchParams(params).toString()
    return api.get(`/merchant/orders${query ? '?' + query : ''}`)
  },
  create: (data) => api.post('/user/orders', data),
  transferOwnership: (id) => api.post(`/orders/${id}/transfer-ownership`),
  terminate: (id) => api.put(`/orders/${id}/terminate`),
  getOverdue: () => api.get('/overdue-leases'),
}

export const bannerApi = {
  list: () => api.get('/admin/banners'),
  create: (data) => api.post('/admin/banners', data),
  update: (id, data) => api.put(`/admin/banners/${id}`, data),
  delete: (id) => api.delete(`/admin/banners/${id}`),
}

// #2210: 商城页图片管理（平台级全站配置，mall_image:manage）
export const mallImageApi = {
  list: () => api.get('/admin/mall-images'),
  create: (data) => api.post('/admin/mall-images', data),
  update: (id, data) => api.put(`/admin/mall-images/${id}`, data),
  delete: (id) => api.delete(`/admin/mall-images/${id}`),
}

export const sitesApi = {
  list: () => api.get('/common/sites'),
  nearby: (params) => api.get(`/common/sites/nearby?lat=${params.lat}&lng=${params.lng}`),
  get: (id) => api.get(`/common/sites/${id}`),
  create: (data) => api.post('/merchant/sites', data),
  update: (id, data) => api.put(`/merchant/sites/${id}`, data),
  delete: (id) => api.delete(`/merchant/sites/${id}`),
  getTree: (rootId) => api.get(rootId ? `/sites/tree?root=${rootId}` : '/sites/tree'),
}

export const iamApi = {
  syncOrganizations: () => api.post('/iam/organizations/sync'),
  syncUsers: () => api.post('/iam/users/sync'),
}

// #2459 商户资料（商户管理员自助改名）：名称的权威源是 IAM 组织名，
// merchants.name 只是镜像 —— 保存失败时后端返回固定中文原因，前端不得本地先改名。
export const merchantApi = {
  getSelf: () => api.get('/merchant/self'),
  updateSelf: (data) => api.put('/merchant/self', data),
}

// #2065 人员管理三视图（角色感知：merchant/site/system）
export const personnelApi = {
  list: (params) => api.get('/admin/personnel', { params }),
}

// #2391（#2384 S1）：人员管理单入口数据源——聚合成员视图（只读）。
// `scope=direct|all` 由页面 Tab 决定；`API_BASE_URL` 已含 `/api`，此处只写资源路径。
export const staffMembersApi = {
  list: (params) => api.get('/staff/members', { params }),
}

export const staffApi = {
  // #2073: 管理员为目标用户上传头像（multipart；使用 request 传 FormData，勿用 api.post —— #1967 教训）
  uploadUserAvatar: (id, formData) => request(`/admin/users/${id}/avatar`, { method: 'POST', body: formData }),
  list: (params) => api.get('/staff', { params }),
  // #2429: 编辑页按 id 加载（含归属网点/直属商户标识），不依赖前端 state
  getUser: (id) => api.get(`/admin/staff/${id}`),
  getMe: () => api.get('/users/me'),
  createUser: (data) => api.post('/users', data),
  updateUser: (id, data) => api.put(`/users/${id}`, data),
  updateIAMUser: (id, data) => api.put(`/iam/users/${id}`, data),
  checkUserExists: (phone, email, username) => {
    const params = new URLSearchParams()
    if (phone) params.append('phone', phone)
    if (email) params.append('email', email)
    if (username) params.append('username', username)
    const qs = params.toString()
    return api.get(`/users/check${qs ? '?' + qs : ''}`)
  },
  batchDelete: (ids) => api.delete('/users/batch', { ids }),
  // #2052：对既有用户发送加入邀请（不发码，被邀请人在「系统消息」接受/拒绝）
  sendStaffInvite: (siteId, data) => api.post(`/sites/${siteId}/invites/send`, data),
  resetPassword: (userIds, redirectUrl) => api.post('/users/reset-password', { user_ids: userIds, redirect_url: redirectUrl }),
  activateUser: (id) => api.post(`/users/${id}/activate`),
}

export const technicianApi = {
  // #1974 T1/T4 师傅档案（直属商户）
  list: (params = {}) => api.get('/technician-profiles', { params }),
  create: (data) => api.post('/technician-profiles', data),
  update: (id, data) => api.put(`/technician-profiles/${id}`, data),
  setStatus: (id, status) => api.put(`/technician-profiles/${id}/status`, { status }),
  // #2049 师傅照片：走媒体管线（原图 WebP + _thumb.jpg 缩略图）
  uploadPhoto: (id, formData) => request(`/technician-profiles/${id}/photo`, { method: 'POST', body: formData }),
  // #3123：窄读选项（`repair:read`；只返回 {id,name}）——转派下拉等「只读选项」场景专用，
  // 不得用 list() 代替（list 属**商户级**档案管理，site_admin 无 member:invite → 403）。
  options: (params = {}) => api.get('/technician-options', { params }),
}

export const lossApi = {
  // #1948 乐器丢失与找回（LS-01/02/05 台账）
  register: (instrumentId, data) => api.post(`/instruments/${instrumentId}/lost`, data),
  restore: (instrumentId, data) => api.post(`/instruments/${instrumentId}/restore`, data),
  list: (params = {}) => api.get('/instrument-loss', { params }),
}

export const inventoryApi = {
  list: (params = {}) => api.get('/instruments', { params }),
  getTransferList: (params) => api.get('/merchant/inventory/transfers', { params }),
  getRentSetting: (params) => api.get('/inventory/rent-setting', { params }),
  batchUpdateRent: (data) => api.put('/inventory/rent-setting/batch', data),
}

export const pricingApi = {
  getTemplates: () => api.get('/pricing/templates'),
  getMerchantConfig: () => api.get('/pricing/merchant-config'),
  updateMerchantConfig: (data) => api.put('/pricing/merchant-config', data),
  batchSetPricing: (data) => api.put('/instruments/batch-pricing', data),
  getInstrumentPricingV2: (id) => api.get(`/instruments/${id}/pricing-v2`),
}

export const ownershipApi = {
  get: (id) => api.get(`/user/ownership/${id}`),
  download: (id) => api.get(`/user/ownership/${id}/download`),
}

export default api

export const adminApi = {
  listUsers: (params = {}) => {
    const query = new URLSearchParams(params).toString()
    return api.get(`/admin/users${query ? '?' + query : ''}`)
  },
  setUserPermissions: (userId, cusPermCodes) => api.put(`/admin/users/${userId}/permissions`, { cus_perm_codes: cusPermCodes }),
  setUserRole: (userId, roleCode) => api.put(`/admin/users/${userId}/roles`, { role_code: roleCode }),
  listRoles: (params = {}) => {
    const query = new URLSearchParams(params).toString()
    return api.get(`/admin/roles${query ? '?' + query : ''}`)
  },
  createRole: (data) => api.post('/admin/roles', data),
  updateRole: (id, data) => api.put(`/admin/roles/${id}`, data),
  deleteRole: (id) => api.delete(`/admin/roles/${id}`),
}

export const leaseApi = {
  list: (params = {}) => {
    const query = new URLSearchParams(params).toString()
    return api.get(`/merchant/leases${query ? '?' + query : ''}`)
  },
  get: (id) => api.get(`/merchant/leases/${id}`),
  create: (data) => api.post('/merchant/leases', data),
  update: (id, data) => api.put(`/merchant/leases/${id}`, data),
  terminate: (id) => api.delete(`/merchant/leases/${id}`),
}

export const depositApi = {
  list: (params = {}) => {
    const query = new URLSearchParams(params).toString()
    return api.get(`/merchant/deposits${query ? '?' + query : ''}`)
  },
  create: (data) => api.post('/merchant/deposits', data),
  update: (id, data) => api.put(`/merchant/deposits/${id}`, data),
}

export const bulkImportApi = {
  previewOrganizations: (file) => {
    const formData = new FormData()
    formData.append('file', file)
    return request('/admin/bulk-import/organizations?dry_run=true', {
      method: 'POST',
      body: formData,
      headers: {}
    })
  },
  importOrganizations: (file) => {
    const formData = new FormData()
    formData.append('file', file)
    return request('/admin/bulk-import/organizations', {
      method: 'POST',
      body: formData,
      headers: {}
    })
  },
  previewAccounts: (file, skipActivation) => {
    const formData = new FormData()
    formData.append('file', file)
    const params = skipActivation ? '?dry_run=true&skip_activation=true' : '?dry_run=true'
    return request('/admin/bulk-import/accounts' + params, {
      method: 'POST',
      body: formData,
      headers: {}
    })
  },
  importAccounts: (file, skipActivation) => {
    const formData = new FormData()
    formData.append('file', file)
    const params = skipActivation ? '?skip_activation=true' : ''
    return request('/admin/bulk-import/accounts' + params, {
      method: 'POST',
      body: formData,
      headers: {}
    })
  },
}

export const categoriesApi = {
  getList: () => api.get('/categories'),
  getById: (id) => api.get(`/categories/${id}`),
  create: (data) => api.post('/categories', data),
  update: (id, data) => api.put(`/categories/${id}`, data),
  delete: (id) => api.delete(`/categories/${id}`)
}

export const propertiesApi = {
  searchOptions: (propertyId, q, limit = 6, scope = {}) => {
    let url = `/properties/${propertyId}/options/search?q=${encodeURIComponent(q)}&limit=${limit}`
    if (scope.categoryId) url += `&category_id=${scope.categoryId}`
    if (scope.parentValue) url += `&parent_value=${encodeURIComponent(scope.parentValue)}`
    return api.get(url)
  },
}

// Permission API (#414)
export const permissionConfigApi = {
  // Fetch permission bit mapping from backend
  getMapping: () => api.get('/config/permissions'),
}

// Initialize permission mapping cache on app load
let permissionMappingLoaded = false

export async function initPermissionMapping() {
  if (permissionMappingLoaded) return
  try {
    const resp = await permissionConfigApi.getMapping()
    if (resp && resp.code === 20000) {
      localStorage.setItem('permission_mapping', JSON.stringify(resp.data.cus_perm_mapping || {}))
      permissionMappingLoaded = true
    }
  } catch (e) {
    console.warn('[Permissions] Failed to load permission mapping, using empty cache')
  }
}

export const auditLogApi = {
  list: (params) => api.get('/admin/audit-logs', { params }),
  get: (id) => api.get(`/admin/audit-logs/${id}`),
  export: async (data) => {
    const token = getToken();
    const headers = { 'Content-Type': 'application/json' };
    if (token) headers['Authorization'] = `Bearer ${token}`;
    const resp = await fetch(`${API_BASE_URL}/admin/audit-logs/export`, {
      method: 'POST', headers, body: JSON.stringify(data),
    });
    if (!resp.ok) throw new Error('导出失败');
    return await resp.blob();
  },
}

export const invoiceApi = {
  list: () => api.get('/merchant/invoices'),
  get: (id) => api.get(`/merchant/invoices/${id}`),
  reply: (id, data) => api.post(`/merchant/invoices/${id}/reply`, data),
}

// #1793 T5: 实名核身人工审核队列
export const faceReviewApi = {
  queue: (params = {}) => api.get('/admin/face-review/queue', { params }),
  // #2242: 审核历史（含审批时实名快照，姓名搜索）
  history: (params = {}) => api.get('/admin/face-review/history', { params }),
  openReviewSession: (batchId) => api.post(`/admin/face-review/${batchId}/open`),
  review: (batchId, data) => api.post(`/admin/face-review/${batchId}`, data),
  // #1810: 按用户查全部采集批次（详情对话框模块 2）
  userBatches: (userId) => api.get(`/admin/face-review/user/${userId}`),
}

// #1795 T6: 平台员工管理
export const platformStaffApi = {
  list: (params = {}) => {
    const query = new URLSearchParams(params).toString()
    return api.get(`/admin/platform-staff${query ? '?' + query : ''}`)
  },
  create: (data) => api.post('/admin/platform-staff', data),
  disable: (id) => api.delete(`/admin/platform-staff/${id}`),
}

// #2114 邀请与成员管理（各级管各级）
export const invitesApi = {
  // 当前商户管理员所属商户上下文（直属成员管理用）
  myMerchant: () => api.get('/admin/my-merchant'),
  // 商户维度邀请管理列表
  list: (params = {}) => api.get('/admin/invites', { params }),
  // 待审批徽标数
  pendingCount: () => api.get('/admin/invites/pending-count'),
  // 商户管理员审批申请
  approve: (id) => api.post(`/admin/invites/${id}/approve`),
  reject: (id, reason) => api.post(`/admin/invites/${id}/reject`, { reason }),
  // 商户直属 / 商户成员邀请
  inviteToMerchant: (merchantId, data) => api.post(`/admin/merchants/${merchantId}/invites`, data),
  // 平台直属邀请
  invitePlatformStaff: (data) => api.post('/admin/platform-staff/invites', data),
  // 网点管理员为（P2/P3）非本商户成员提交加入申请
  applySiteMembership: (siteId, data) => api.post(`/sites/${siteId}/members/apply`, data),
}

// #3623 网点成员转出申请（网点管理员提交 → 商户管理员审批）
export const transferApi = {
  // 网点管理员提交转出申请
  create: (siteId, userId, data = {}) => api.post(`/sites/${siteId}/members/${userId}/transfer-requests`, data),
  // 网点侧查看本网点转出申请
  listSite: (siteId, params = {}) => api.get(`/sites/${siteId}/transfer-requests`, { params }),
  // 商户管理员待办列表 / 待办数 / 详情 / 审批 / 拒绝
  list: (params = {}) => api.get('/admin/member-transfer-requests', { params }),
  pendingCount: () => api.get('/admin/member-transfer-requests/pending-count'),
  detail: (id) => api.get(`/admin/member-transfer-requests/${id}`),
  approve: (id) => api.post(`/admin/member-transfer-requests/${id}/approve`, {}),
  reject: (id, reason) => api.post(`/admin/member-transfer-requests/${id}/reject`, { reason }),
}

// #2114 PC 消息中心（复用既有 notifications 端点）
// #3824: optional scope/group query params; no params keeps the original URL
// (server default = current login context).
const buildNotificationQuery = (params = {}) => {
  const entries = Object.entries(params || {}).filter(([, v]) => v !== undefined && v !== null && v !== '')
  if (entries.length === 0) return ''
  const qs = new URLSearchParams(entries).toString()
  return qs ? `?${qs}` : ''
}

export const notificationsApi = {
  list: (params) => api.get(`/notifications${buildNotificationQuery(params)}`),
  unreadCount: (params) => api.get(`/notifications/unread-count${buildNotificationQuery(params)}`),
  markAllRead: (params) => api.post(`/notifications/mark-all-read${buildNotificationQuery(params)}`),
  markRead: (id) => api.post(`/notifications/${id}/read`),
}

// #3428 PC 担保协议审核（员工侧）
export const agreementApi = {
  // 本租户待审队列（分页）
  listPending: (params = {}) => api.get('/agreements/pending-review', { params }),
  // 通过 / 驳回（decision: approve|reject；驳回必须带 reason，由后端二次校验）
  review: (orderId, data) => api.post(`/orders/${orderId}/agreement/review`, data),
  // 签字件鉴权下载（fetchBlob 自带 Authorization；禁止拼 /uploads 公开路径）
  downloadSigned: (orderId) => fetchBlob(`/orders/${orderId}/agreement/signed`),
}

// #3427 PC 担保协议模板管理（平台级 banner:manage）。
// 上传必须用 FormData（不可被 JSON.stringify 吞掉）；下载走 fetchBlob（自带 Authorization，
// 禁止拼 /uploads 公开路径）；启用 409 后由页面传 { replace: 1 } 重发。
export const agreementAdminApi = {
  list: (params = {}) => api.get('/admin/agreement-templates', { params }),
  upload: (formData) => api.uploadFile('/admin/agreement-templates', formData),
  enable: (id, { replace = 0 } = {}) => api.post(`/admin/agreement-templates/${id}/enable`, { replace }),
  disable: (id) => api.post(`/admin/agreement-templates/${id}/disable`),
  download: (id) => fetchBlob(`/admin/agreement-templates/${id}/file`),
}

export { getToken, request, fetchBlob }
