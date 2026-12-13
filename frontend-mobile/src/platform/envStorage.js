// #3230: 小程序 Storage 以 appid 为维度（开发版/体验版/正式版共用同一份），而预生产与生产
// 是同一个 appid（wxcb44a1be70e356ed），只有构建期 TARO_APP_API_BASE_URL 不同。
// 键名不带环境 → 两个环境的 token / refresh_token / login_context(s) 互相覆盖，
// 回到原环境后冷启动静默登录可能把双身份账号签成另一个身份（员工）。
//
// 本模块把 weapp 的身份/会话键按**构建期环境**做命名空间隔离：
//   https://prewx.cadenzayueqi.com/api → 'pre'
//   https://wx.cadenzayueqi.com/api    → 'prod'
//   未知 host → 归一化 host（不同 host 永不共享命名空间）
//   空/相对路径（本地 dev 构建、jsdom 冒烟）→ 'default'（单环境，沿用无前缀的 legacy 键名）
//
// 设计约束（见 Accepted Plan D1/D2）：
//   * 导出面与现有一致：缺键 getItem 返回 ''（Taro.getStorageSync 语义），读写异常静默；
//   * 不迁移遗留未加前缀 token：同一份 Storage 无法判定它属于哪个环境（迁移=把跨环境身份引回来）。
export const STORAGE_SCHEMA_KEY = 'storage_schema'
export const STORAGE_SCHEMA_VERSION = 'v2'

// 未加前缀的身份/会话键（升级前写入的全局键）；不含非身份数据（购物车/搜索历史等）。
export const LEGACY_SESSION_KEYS = [
  'token',
  'token_expiry',
  'refresh_token',
  'login_context',
  'login_contexts',
  'user_info',
  'user_sys_perm',
  'user_cus_perm',
  'user_cus_perm_ext',
  'permission_mapping',
  'identity_verify_cache',
]

const PRE_HOSTS = ['prewx.cadenzayueqi.com']
const PROD_HOSTS = ['wx.cadenzayueqi.com', 'cadenzayueqi.com']

// extractHost 从 apiBaseUrl 取小写 host；相对路径/裸路径返回 ''。
function extractHost(apiBaseUrl) {
  const raw = typeof apiBaseUrl === 'string' ? apiBaseUrl.trim() : ''
  if (!raw) return ''
  try {
    const { hostname } = new URL(raw)
    return (hostname || '').toLowerCase()
  } catch {
    // 相对路径（'/api'）或无 scheme 的裸 host（'prewx.cadenzayueqi.com/api'）
  }
  const bare = raw.replace(/^[a-z]+:\/\//i, '').replace(/^\/+/, '').split('/')[0].toLowerCase()
  return /^[a-z0-9.-]+\.[a-z]{2,}$/.test(bare) ? bare : ''
}

// resolveEnvNamespace 是纯函数：同一个 apiBaseUrl 永远得到同一个命名空间。
export function resolveEnvNamespace(apiBaseUrl) {
  const host = extractHost(apiBaseUrl)
  if (!host) return 'default'
  if (PRE_HOSTS.includes(host)) return 'pre'
  if (PROD_HOSTS.includes(host)) return 'prod'
  return host.replace(/[^a-z0-9.-]/g, '_')
}

export function namespacedKey(namespace, key) {
  const ns = namespace || 'default'
  // 'default' 是「单一环境」：本地 dev 构建 + jsdom/page-smoke 运行时（未注入
  // TARO_APP_API_BASE_URL）都落在这里。它不与任何发布环境共存，故沿用 legacy 无前缀键名，
  // 避免把「环境隔离」变成「本地/测试数据全部失效」。
  // 真正需要隔离的 pre / prod / 未知 host 一律加前缀。
  if (ns === 'default') return key
  return `${ns}:${key}`
}

function readRaw(backend, key) {
  try {
    const value = backend.getStorageSync(key)
    return value === undefined || value === null ? '' : value
  } catch {
    return null
  }
}

function writeRaw(backend, key, value) {
  try {
    backend.setStorageSync(key, value)
    return true
  } catch {
    return false
  }
}

function removeRaw(backend, key) {
  try {
    backend.removeStorageSync(key)
    return true
  } catch {
    return false
  }
}

// createEnvScopedStorage 接受 Taro 风格的存储后端（getStorageSync/setStorageSync/removeStorageSync），
// 返回与 platform `storage` 导出面对齐的对象（调用方零改动）。
export function createEnvScopedStorage(backend, namespace) {
  const ns = namespace || 'default'
  const k = (key) => namespacedKey(ns, key)

  return {
    namespace: ns,
    getItem: (key) => readRaw(backend, k(key)),
    setItem: (key, value) => {
      writeRaw(backend, k(key), value)
    },
    removeItem: (key) => {
      removeRaw(backend, k(key))
    },
    getJSON: (key, defaultValue = null) => {
      const raw = readRaw(backend, k(key))
      if (raw === '' || raw === null) return defaultValue
      try {
        const parsed = JSON.parse(raw)
        return parsed === null ? defaultValue : parsed
      } catch {
        return defaultValue
      }
    },
    setJSON: (key, value) => {
      writeRaw(backend, k(key), JSON.stringify(value))
    },
  }
}

// purgeLegacySessionKeys 一次性清掉未加前缀的身份/会话键（升级后用户需重新登录一次），
// 并在命名空间内写 marker；marker 已存在即 no-op。
// 返回 { removed, marker } —— removed 只统计**实际存在**并被删除的遗留键。
export function purgeLegacySessionKeys(backend, namespace) {
  const ns = namespace || 'default'
  const markerKey = namespacedKey(ns, STORAGE_SCHEMA_KEY)
  const result = { removed: 0, marker: false }

  if (readRaw(backend, markerKey) === STORAGE_SCHEMA_VERSION) return result

  for (const key of LEGACY_SESSION_KEYS) {
    const existing = readRaw(backend, key)
    if (existing === '' || existing === null) continue
    if (removeRaw(backend, key)) result.removed += 1
  }

  result.marker = writeRaw(backend, markerKey, STORAGE_SCHEMA_VERSION)
  return result
}
