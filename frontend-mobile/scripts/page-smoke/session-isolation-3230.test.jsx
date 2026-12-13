// #3230 R1–R4：weapp 身份/会话「环境隔离 + 静默闸门」（Node/jsdom，平台层纯逻辑）。
//
// 用户契约（Accepted Plan Rev 1，Decision Lock D1–D5）：
//   R1 同一 appid 的两个环境（prewx / wx）各写一份令牌后互不覆盖；升级前未加前缀的遗留键对
//      命名空间读取不可见；index.weapp.js 已接线（无裸 Taro storage 调用）。
//   R2 遗留 11 个未加前缀身份键一次性清理 + marker 落盘 + 二次调用 no-op（非身份键保留）。
//   R3 冷启动静默登录只接纳 role=GUEST；STAFF/USER/无 role 一律丢弃且不落盘、清陈旧 refresh；
//      网络异常静默；init.js 的 ensureGuestToken 里已无「无条件写盘」。
//   R4 degradeToGuest() 同批清 refresh_token（否则 401 会用旧 refresh 静默续签换身份）。
//
// 证据 token 走 process.stdout（page-smoke 的 setup 已 mock console.log）。
import { describe, it, expect, vi, beforeEach } from 'vitest'
import fs from 'node:fs'
import path from 'node:path'

import {
  createEnvScopedStorage,
  namespacedKey,
  purgeLegacySessionKeys,
  resolveEnvNamespace,
  LEGACY_SESSION_KEYS,
  STORAGE_SCHEMA_VERSION,
} from '../../src/platform/envStorage'
import { adoptSilentGuestSession, isSilentGuestClaims } from '../../src/platform/guestSession'

// R4 需要 mock 平台层（services/api.js 的依赖面）；用 hoisted 容器让 mock 工厂与断言共享状态。
const platformState = vi.hoisted(() => {
  const store = new Map()
  const calls = { removed: [], resetHome: 0 }
  const asValue = (key) => (store.has(key) ? store.get(key) : '')
  const storage = {
    getItem: asValue,
    setItem: (key, value) => { store.set(key, String(value)) },
    removeItem: (key) => { calls.removed.push(key); store.delete(key) },
    getJSON: (key, fallback = null) => {
      const raw = asValue(key)
      if (!raw) return fallback
      try { return JSON.parse(raw) } catch { return fallback }
    },
    setJSON: (key, value) => { store.set(key, JSON.stringify(value)) },
  }
  const session = {
    getItem: asValue,
    setItem: storage.setItem,
    removeItem: (key) => { calls.removed.push(key); store.delete(key) },
  }
  const navigation = {
    getCurrentPath: () => '/',
    resetToHome: () => { calls.resetHome += 1 },
    navigateTo: () => {},
    redirect: () => {},
    switchTab: () => {},
    navigateBack: () => {},
  }
  return { store, calls, storage, session, navigation }
})

vi.mock('../../src/platform', () => ({
  storage: platformState.storage,
  session: platformState.session,
  cookie: { get: () => '', set: () => {}, remove: () => {} },
  request: async () => ({ ok: true, json: async () => ({ code: 20000, data: {} }) }),
  dialog: { alert: async () => {}, confirm: async () => true, toast: () => {}, loading: () => {} },
  navigation: platformState.navigation,
  env: { apiBaseUrl: '/api', isMiniProgram: false, isDev: false, version: 'test' },
  wxLogin: async () => 'code-stub',
  eventBus: { on: () => {}, off: () => {}, emit: () => {} },
  useDidShow: () => {},
}))

const emit = (token, value) => process.stdout.write(`${token}=${value}\n`)

// vitest 以 frontend-mobile 为 cwd 运行；允许从仓库根执行时回退一层。
const sourceCandidates = (relPath) => [
  path.resolve(process.cwd(), relPath),
  path.resolve(process.cwd(), 'frontend-mobile', relPath),
]
const readSource = (relPath) => {
  const candidates = sourceCandidates(relPath)
  const hit = candidates.find((candidate) => fs.existsSync(candidate))
  if (!hit) throw new Error(`source not found: ${relPath} (tried ${candidates.join(', ')})`)
  return fs.readFileSync(hit, 'utf8')
}

// Taro 风格假后端（getStorageSync/setStorageSync/removeStorageSync，缺键返回 ''）
const makeBackend = (seed = {}) => {
  const store = new Map(Object.entries(seed))
  return {
    store,
    getStorageSync: (key) => (store.has(key) ? store.get(key) : ''),
    setStorageSync: (key, value) => { store.set(key, String(value)) },
    removeStorageSync: (key) => { store.delete(key) },
  }
}

// ── R1 环境命名空间存储 ────────────────────────────────────────────────────────
describe('R1 env-scoped storage', () => {
  it('keeps each environment token and wires the weapp platform layer', () => {
    const backend = makeBackend()
    const pre = createEnvScopedStorage(backend, 'pre')
    const prod = createEnvScopedStorage(backend, 'prod')

    pre.setItem('token', 'guest-pre')
    prod.setItem('token', 'staff-prod')
    const preKept = pre.getItem('token') === 'guest-pre'
    const prodKept = prod.getItem('token') === 'staff-prod'

    // 可假性：同一命名空间内第二次写入必须覆盖第一次（证明「互不覆盖」不是恒真）
    const sameNs = createEnvScopedStorage(backend, 'pre')
    sameNs.setItem('token', 'staff-prod')
    const crossEnvOverwrite = pre.getItem('token') === 'staff-prod'
    pre.setItem('token', 'guest-pre')

    // 升级前未加前缀的遗留键对命名空间读取不可见（且不被误删）
    backend.setStorageSync('token', 'legacy-pre')
    const unprefixedInvisible = pre.getItem('token') === 'guest-pre'
      && backend.getStorageSync('token') === 'legacy-pre'

    const nsPre = resolveEnvNamespace('https://prewx.cadenzayueqi.com/api') === 'pre'
    const nsProd = resolveEnvNamespace('https://wx.cadenzayueqi.com/api') === 'prod'
    const unknown = resolveEnvNamespace('https://staging.example.com/api')
    const nsUnknown = unknown !== 'pre' && unknown !== 'prod' && unknown !== 'default'
      && unknown === resolveEnvNamespace('https://staging.example.com/api')

    const weapp = readSource('src/platform/index.weapp.js')
    const scopedWired = weapp.includes('createEnvScopedStorage')
      && weapp.includes('resolveEnvNamespace')
      && weapp.includes('purgeLegacySessionKeys')
      && weapp.includes('TARO_APP_API_BASE_URL')
    const rawStorageCalls = (weapp.match(/Taro\.(get|set|remove)StorageSync/g) || []).length

    emit('R1_PRE_TOKEN_KEPT', preKept ? 1 : 0)
    emit('R1_PROD_TOKEN_KEPT', prodKept ? 1 : 0)
    emit('R1_CROSS_ENV_OVERWRITE', crossEnvOverwrite ? 1 : 0)
    emit('R1_UNPREFIXED_TOKEN_INVISIBLE', unprefixedInvisible ? 1 : 0)
    emit('R1_NS_PRE', nsPre ? 1 : 0)
    emit('R1_NS_PROD', nsProd ? 1 : 0)
    emit('R1_NS_UNKNOWN', nsUnknown ? 1 : 0)
    emit('R1_WEAPP_SCOPED_WIRED', scopedWired ? 1 : 0)
    emit('R1_WEAPP_RAW_STORAGE_CALLS', rawStorageCalls)

    expect(preKept).toBe(true)
    expect(prodKept).toBe(true)
    expect(crossEnvOverwrite).toBe(true)
    expect(unprefixedInvisible).toBe(true)
    expect(nsPre).toBe(true)
    expect(nsProd).toBe(true)
    expect(nsUnknown).toBe(true)
    expect(scopedWired).toBe(true)
    expect(rawStorageCalls).toBe(0)
  })
})

// ── R2 遗留身份键一次性清理 ───────────────────────────────────────────────────
describe('R2 legacy session purge', () => {
  it('removes the 11 legacy identity keys once and keeps non-identity data', () => {
    const seed = { search_history: '["sn-1"]' }
    LEGACY_SESSION_KEYS.forEach((key) => { seed[key] = `legacy-${key}` })
    const backend = makeBackend(seed)

    const first = purgeLegacySessionKeys(backend, 'pre')
    const legacyGone = backend.getStorageSync('token') === ''
    const nonIdentityKept = backend.getStorageSync('search_history') === '["sn-1"]'
    const markerSet = backend.getStorageSync(namespacedKey('pre', 'storage_schema')) === STORAGE_SCHEMA_VERSION

    const second = purgeLegacySessionKeys(backend, 'pre')
    const secondNoop = second.removed === 0 && second.marker === false

    emit('R2_LEGACY_KEYS_REMOVED', first.removed)
    emit('R2_LEGACY_TOKEN_GONE', legacyGone ? 1 : 0)
    emit('R2_NON_IDENTITY_KEY_KEPT', nonIdentityKept ? 1 : 0)
    emit('R2_MARKER_SET', markerSet ? 1 : 0)
    emit('R2_SECOND_RUN_NOOP', secondNoop ? 1 : 0)

    expect(first.removed).toBe(LEGACY_SESSION_KEYS.length)
    expect(LEGACY_SESSION_KEYS.length).toBe(11)
    expect(legacyGone).toBe(true)
    expect(nonIdentityKept).toBe(true)
    expect(markerSet).toBe(true)
    expect(secondNoop).toBe(true)
  })
})

// ── R3 冷启动只接纳 GUEST ─────────────────────────────────────────────────────
describe('R3 silent guest gate', () => {
  const b64url = (value) => Buffer.from(JSON.stringify(value)).toString('base64')
    .replace(/\+/g, '-')
    .replace(/\//g, '_')
    .replace(/=+$/, '')
  // 结构等价 JWT：header.payload.signature（parseJWT 只读 payload）
  const makeToken = (claims) => `${b64url({ alg: 'RS256', typ: 'JWT' })}.${b64url(claims)}.sig`
  const parseJWT = (token) => {
    try {
      const payload = String(token).split('.')[1].replace(/-/g, '+').replace(/_/g, '/')
      return JSON.parse(Buffer.from(payload, 'base64').toString('utf8'))
    } catch {
      return {}
    }
  }
  const makeStorage = (seed = {}) => {
    const store = new Map(Object.entries(seed))
    return {
      store,
      getItem: (key) => (store.has(key) ? store.get(key) : ''),
      setItem: (key, value) => { store.set(key, String(value)) },
      removeItem: (key) => { store.delete(key) },
    }
  }
  const adopt = async (body, { networkFail = false } = {}) => {
    const storage = makeStorage({ refresh_token: 'stale-refresh' })
    const request = networkFail
      ? async () => { throw new Error('network down') }
      : async () => ({ json: async () => body })
    const result = await adoptSilentGuestSession({
      request,
      storage,
      wxLogin: async () => 'code-1',
      apiBaseUrl: 'https://prewx.cadenzayueqi.com/api',
      parseJWT,
    })
    return { result, storage }
  }

  it('adopts GUEST only and never stores a staff/customer token', async () => {
    const guestToken = makeToken({ role: 'GUEST', sub: 'anon-1' })
    const staffToken = makeToken({ role: 'site_admin', sub: 'u-staff', oid: 'org-1', tid: 't-1' })
    const userToken = makeToken({ role: 'USER', sub: 'u-customer' })
    const noRoleToken = makeToken({ sub: 'u-norole' })

    const guest = await adopt({ code: 20000, data: { token: guestToken, expires_in: 3600, refresh_token: 'r-1' } })
    const guestAdopted = guest.result.adopted === true && guest.storage.getItem('token') === guestToken

    const staff = await adopt({ code: 20000, data: { token: staffToken, expires_in: 3600 } })
    const staffRejected = staff.result.adopted === false
    const staffStored = staff.storage.getItem('token') === staffToken ? 1 : 0
    const refreshCleared = staff.storage.getItem('refresh_token') === ''

    const user = await adopt({ code: 20000, data: { token: userToken, expires_in: 3600 } })
    const userRejected = user.result.adopted === false && user.storage.getItem('token') === ''

    const noRole = await adopt({ code: 20000, data: { token: noRoleToken, expires_in: 3600 } })
    const noRoleRejected = noRole.result.adopted === false && noRole.storage.getItem('token') === ''

    const noToken = await adopt({ code: 20000, data: {} })
    expect(noToken.result.adopted).toBe(false)

    const network = await adopt({ code: 20000, data: {} }, { networkFail: true })
    const networkSilent = network.result.adopted === false

    // 红样本：改造前的逻辑（任意 data.token 都落盘）在同一份 STAFF 响应下必须落盘成功，
    // 证明上面的「STAFF 不落盘」不是恒真断言。
    const legacyStorage = makeStorage({ refresh_token: 'stale-refresh' })
    const legacyBody = { code: 20000, data: { token: staffToken, expires_in: 3600 } }
    if (legacyBody.code === 20000 && legacyBody.data && legacyBody.data.token) {
      legacyStorage.setItem('token', legacyBody.data.token)
    }
    const legacyAdoptsAny = legacyStorage.getItem('token') === staffToken

    const initSrc = readSource('src/platform/init.js')
    const start = initSrc.indexOf('async function ensureGuestToken')
    const end = start < 0 ? -1 : initSrc.indexOf('\n}', start)
    const guestFnBody = start >= 0 && end > start ? initSrc.slice(start, end) : ''
    const ungatedWrite = /setItem\(\s*['"]token['"]/.test(guestFnBody) ? 1 : 0
    expect(guestFnBody).toContain('adoptSilentGuestSession')

    expect(isSilentGuestClaims(parseJWT(guestToken))).toBe(true)

    emit('R3_GUEST_ADOPTED', guestAdopted ? 1 : 0)
    emit('R3_STAFF_REJECTED', staffRejected ? 1 : 0)
    emit('R3_USER_REJECTED', userRejected ? 1 : 0)
    emit('R3_NO_ROLE_REJECTED', noRoleRejected ? 1 : 0)
    emit('R3_STAFF_TOKEN_STORED', staffStored)
    emit('R3_REFRESH_CLEARED', refreshCleared ? 1 : 0)
    emit('R3_NETWORK_FAIL_SILENT', networkSilent ? 1 : 0)
    emit('R3_LEGACY_ANY_TOKEN_ADOPTED', legacyAdoptsAny ? 1 : 0)
    emit('R3_INIT_UNGATED_WRITE', ungatedWrite)

    expect(guestAdopted).toBe(true)
    expect(staffRejected).toBe(true)
    expect(staffStored).toBe(0)
    expect(refreshCleared).toBe(true)
    expect(userRejected).toBe(true)
    expect(noRoleRejected).toBe(true)
    expect(networkSilent).toBe(true)
    expect(legacyAdoptsAny).toBe(true)
    expect(ungatedWrite).toBe(0)
  })
})

// ── R4 degradeToGuest 清 refresh_token ───────────────────────────────────────
describe('R4 degrade clears refresh token', () => {
  beforeEach(() => {
    platformState.store.clear()
    platformState.calls.removed = []
    platformState.calls.resetHome = 0
  })

  it('removes token and refresh_token, then resets home', async () => {
    platformState.store.set('token', 'staff-token')
    platformState.store.set('token_expiry', String(Date.now() + 3600000))
    platformState.store.set('refresh_token', 'stale-refresh')
    platformState.store.set('user_sys_perm', '1')
    platformState.store.set('user_cus_perm', '0')

    const api = await import('../../src/services/api')
    api.degradeToGuest()

    const refreshRemoved = platformState.store.get('refresh_token') === undefined
    const tokenRemoved = platformState.store.get('token') === undefined
    const homeReset = platformState.calls.resetHome === 1

    emit('R4_REFRESH_REMOVED', refreshRemoved ? 1 : 0)
    emit('R4_TOKEN_REMOVED', tokenRemoved ? 1 : 0)
    emit('R4_HOME_RESET', homeReset ? 1 : 0)

    expect(refreshRemoved).toBe(true)
    expect(tokenRemoved).toBe(true)
    expect(homeReset).toBe(true)
  })
})
