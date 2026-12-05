// #3004 R1/R2：浏览放行——核身判据不得做全局跳转（jsdom 真实 render + fetch 打桩）。
//
// 口径（Owner 2026-12-04）：强制实名 = 不能下单，**不是**不能浏览。
//   R1：useIdentityGuard 在 5 种 id_verify_status（none/uploaded/rejected/pending_review/verified）
//       下都只写缓存、零导航；网络失败也不抛、不导航。
//   R2：request() 遇 403 + 40310 抛带 code/data.reasons 的 Error（不再返回 [] 吞错、不再 redirect）；
//       apiFetch() 原样返回 403 响应（不 redirect），调用点可自行按 code 分流（#3005）。
//
// 证据 token 走 process.stdout（page-smoke 的 setup 已 mock console.log）；
// 供 scripts/verify-3004.sh r1/r2 机器断言。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, waitFor } from '@testing-library/react'
import * as platformMock from '../../src/platform'
import { useIdentityGuard } from '../../src/hooks/useIdentityGuard'
import { api, apiFetch } from '../../src/services/api'
import { customerToken } from './mock-platform'

vi.mock('../../src/platform', async () => {
  const weapp = await import('../../src/platform/index.weapp')
  const browser = await import('../../src/platform/browser')
  const state = { miniProgram: false }
  const env = { ...weapp.env, apiBaseUrl: '/api' }
  Object.defineProperty(env, 'isMiniProgram', { get: () => state.miniProgram, configurable: true })
  // 数据面取浏览器实现（jsdom 下真实 fetch，由用例 stubGlobal 打桩）；env 暴露 miniProgram 切换。
  return { ...weapp, ...browser, env, __envState: state }
})

const emit = (token) => process.stdout.write(`${token}\n`)

const jsonResponse = (data, status = 200) => ({
  ok: status >= 200 && status < 300,
  status,
  statusText: '',
  headers: { get: () => 'application/json' },
  json: async () => data,
  text: async () => JSON.stringify(data),
  clone() { return this },
})

const STATUSES = ['none', 'uploaded', 'rejected', 'pending_review', 'verified']

const stubUsersMe = (status) => vi.stubGlobal('fetch', vi.fn(async () => (
  jsonResponse({ code: 20000, data: { id: 'user-1', id_verify_status: status }, message: 'success' })
)))

const Harness = () => {
  useIdentityGuard()
  return <div data-testid="harness" />
}

const readCache = () => {
  const raw = window.localStorage.getItem('identity_verify_cache')
  if (!raw) return null
  try { return JSON.parse(raw) } catch { return null }
}

describe('浏览放行 (#3004 R1 useIdentityGuard)', () => {
  let redirectSpy

  beforeEach(() => {
    platformMock.__envState.miniProgram = false
    redirectSpy = vi.spyOn(platformMock.navigation, 'redirect').mockImplementation(() => {})
    window.localStorage.clear()
    window.localStorage.setItem('token', customerToken())
    window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
  })
  afterEach(() => {
    cleanup()
    vi.unstubAllGlobals()
    vi.restoreAllMocks()
  })

  it('R1-1 五种核身状态均零导航且写缓存', async () => {
    let written = 0
    for (const status of STATUSES) {
      stubUsersMe(status)
      // 每轮清掉上一轮的缓存，确保断言的是本轮写入（否则会读到上一次的状态）。
      window.localStorage.removeItem('identity_verify_cache')
      const { unmount } = render(<Harness />)
      const cached = await waitFor(() => {
        const value = readCache()
        expect(value?.status).toBe(status)
        return value
      }, { timeout: 15000 })
      expect(cached.status).toBe(status)
      written += 1
      unmount()
      cleanup()
    }
    expect(redirectSpy).not.toHaveBeenCalled()
    emit(`GUARD_STATUSES=${STATUSES.length}`)
    emit(`GUARD_REDIRECTS=${redirectSpy.mock.calls.length}`)
    emit(`GUARD_CACHE_WRITTEN=${written}`)
  })

  it('R1-2 weapp 形态同样零导航（miniProgram=true）', async () => {
    platformMock.__envState.miniProgram = true
    stubUsersMe('none')
    const { unmount } = render(<Harness />)
    await waitFor(() => { expect(readCache()).toBeTruthy() }, { timeout: 15000 })
    expect(redirectSpy).not.toHaveBeenCalled()
    expect(redirectSpy.mock.calls.filter(c => String(c[0] || '').includes('face-verify'))).toHaveLength(0)
    unmount()
  })

  it('R1-3 网络失败：不抛、不导航（浏览路径不因核身查询失败中断）', async () => {
    vi.stubGlobal('fetch', vi.fn(async () => { throw new TypeError('Failed to fetch') }))
    const { container } = render(<Harness />)
    await waitFor(() => { expect(container.querySelector('[data-testid="harness"]')).toBeTruthy() })
    // 让 hook 的 promise 链走完（catch 分支）
    await new Promise(resolve => setTimeout(resolve, 50))
    expect(redirectSpy).not.toHaveBeenCalled()
    emit('GUARD_NETWORK_SAFE=1')
  })
})

describe('40310 不得全局跳转 (#3004 R2 api 层)', () => {
  const staffBlockedBody = {
    code: 40310,
    message: 'please verify identity first',
    data: { reasons: ['not_verified'] },
  }

  beforeEach(() => {
    platformMock.__envState.miniProgram = false
    window.localStorage.clear()
    window.localStorage.setItem('token', customerToken())
    window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
  })
  afterEach(() => {
    cleanup()
    vi.unstubAllGlobals()
    vi.restoreAllMocks()
  })

  it('R2-1 request() 抛带 code=40310 与 data.reasons 的 Error，且不 redirect', async () => {
    const redirectSpy = vi.spyOn(platformMock.navigation, 'redirect').mockImplementation(() => {})
    vi.stubGlobal('fetch', vi.fn(async () => jsonResponse(staffBlockedBody, 403)))

    let caught = null
    try {
      await api.post('/user/orders', { instrument_id: 'inst-1' })
    } catch (error) {
      caught = error
    }
    expect(caught).toBeTruthy()
    expect(caught.code).toBe(40310)
    expect(caught.data?.reasons).toEqual(['not_verified'])
    expect(Array.isArray(caught)).toBe(false)
    expect(redirectSpy).not.toHaveBeenCalled()
    emit(`API_REDIRECTS=${redirectSpy.mock.calls.length}`)
    emit('REQ_THROWS_40310=1')
    emit(`REQ_KEEPS_REASONS=${caught.data?.reasons?.length ? 1 : 0}`)
  })

  it('R2-2 apiFetch() 原样返回 403/40310 响应，不 redirect（调用点自行分流）', async () => {
    const redirectSpy = vi.spyOn(platformMock.navigation, 'redirect').mockImplementation(() => {})
    vi.stubGlobal('fetch', vi.fn(async () => jsonResponse(staffBlockedBody, 403)))

    const response = await apiFetch('/api/user/orders')
    expect(response.status).toBe(403)
    const body = await response.json()
    expect(body.code).toBe(40310)
    expect(redirectSpy).not.toHaveBeenCalled()
    emit(`FETCH_RETURNS_40310=${body.code === 40310 ? 1 : 0}`)
  })
})
