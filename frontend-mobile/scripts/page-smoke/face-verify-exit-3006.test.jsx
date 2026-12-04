// #3006 R1/R2：核身页「任何状态可退出」（jsdom 真实渲染）。
//
// 契约（Accepted Plan Rev 3 / D2、D3、D10）：
//   weapp 静态状态共 7 个 render 形态（loading / verified / 无证件照 / pending_review /
//   能力加载中 / 自动核身 / 桌面微信），每个都必须同时具备
//   [data-testid=face-verify-exit-back] 与 [data-testid=face-verify-exit-profile]；
//   点击「返回」= 栈>1 → navigateBack，栈=1 → reLaunch('/pages-weapp/profile/index')；
//   点击逃生入口 → switchTab('/pages-weapp/profile/index')。
//   H5 卡片态（#2202 回归）：逃生入口存在且点击进入 /profile。
//
// 证据 token 走 process.stdout（setup.js 已 mock console.log，见既有 page-smoke 用例）。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, fireEvent, cleanup, waitFor } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation } from 'react-router-dom'
import Taro from '@tarojs/taro'
import * as platformMock from '../../src/platform'
import FaceVerify from '../../src/pages/FaceVerify'

vi.mock('../../src/platform', async () => {
  const actual = await import('../../src/platform/index.weapp')
  const state = { miniProgram: true }
  const env = { ...actual.env, apiBaseUrl: '/api' }
  Object.defineProperty(env, 'isMiniProgram', { get: () => state.miniProgram, configurable: true })
  return { ...actual, env, __envState: state }
})

const emit = (token) => process.stdout.write(`${token}\n`)

const json = (data) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => ({ code: 20000, data, message: 'success' }),
  text: async () => '',
  clone() { return this },
})

const pending = () => new Promise(() => {})

// 每个 fixture 显式打桩 /users/me 与 /config，避免落入 setup 的默认响应。
const stubApi = ({ me, capability = { auto_enabled: false }, configPending = false }) => {
  vi.stubGlobal('fetch', vi.fn(async (input) => {
    const url = String(input)
    if (url.includes('/users/me')) {
      if (me === 'pending') return pending()
      return json(me)
    }
    if (url.includes('/config')) {
      if (configPending) return pending()
      return json({ face_verify: capability })
    }
    return json({})
  }))
}

const idPhoto = { id_photo_front: 'https://cdn.example.com/front.jpg', id_photo_back: 'https://cdn.example.com/back.jpg' }

const STATES = [
  { name: 'loading', me: 'pending', capability: { auto_enabled: false } },
  { name: 'verified', me: { id_verify_status: 'verified' } },
  { name: 'no_id_photo', me: { id_verify_status: 'none' } },
  { name: 'pending_review', me: { id_verify_status: 'pending_review', ...idPhoto } },
  { name: 'capability_loading', me: { id_verify_status: 'uploaded', ...idPhoto }, configPending: true },
  { name: 'auto_available', me: { id_verify_status: 'uploaded', ...idPhoto }, capability: { auto_enabled: true } },
  { name: 'desktop_weapp', me: { id_verify_status: 'uploaded', ...idPhoto }, capability: { auto_enabled: false }, desktop: true },
]

const renderWeapp = () => render(
  <MemoryRouter initialEntries={['/face-verify']}>
    <Routes>
      <Route path="/face-verify" element={<FaceVerify />} />
      <Route path="/profile" element={<div data-testid="route-profile">profile</div>} />
    </Routes>
  </MemoryRouter>,
)

const byTestId = (container, id) => Array.from(container.querySelectorAll(`[data-testid="${id}"]`))

const applyFixture = (state) => {
  window.localStorage.clear()
  window.localStorage.setItem('token', 'smoke.token')
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
  if (state.capability) {
    window.localStorage.setItem('app_config', JSON.stringify({ face_verify: state.capability }))
  }
  stubApi(state)
  vi.spyOn(Taro, 'getSystemInfoSync').mockReturnValue({ windowWidth: 375, windowHeight: 667, statusBarHeight: 20, platform: state.desktop ? 'mac' : 'devtools' })
}

beforeEach(() => {
  platformMock.__envState.miniProgram = true
  vi.spyOn(Taro, 'navigateBack').mockImplementation(() => {})
  vi.spyOn(Taro, 'reLaunch').mockResolvedValue({})
  vi.spyOn(Taro, 'switchTab').mockImplementation(() => {})
  vi.spyOn(Taro, 'getCurrentPages').mockReturnValue([{}, {}])
})

afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})

describe('R1 weapp 七个静态状态均有「返回」+「暂不实名认证」出口', () => {
  it('七个 render 状态各渲染两个出口', async () => {
    const seen = []
    for (const state of STATES) {
      applyFixture(state)
      const { container } = renderWeapp()
      // 等两类出口出现（状态/能力加载完成或保持挂起都有出口）
      await waitFor(() => {
        expect(byTestId(container, 'face-verify-exit-back').length).toBe(1)
        expect(byTestId(container, 'face-verify-exit-profile').length).toBe(1)
      })
      seen.push(state.name)
      cleanup()
    }
    expect(seen).toEqual(['loading', 'verified', 'no_id_photo', 'pending_review', 'capability_loading', 'auto_available', 'desktop_weapp'])
    emit(`FY_STATES=${seen.length}`)
    emit(`FY_EXIT_BACK=${seen.length}`)
    emit(`FY_EXIT_PROFILE=${seen.length}`)
  })

  it('点击「返回」按栈长分流，点击逃生入口切到我的', async () => {
    applyFixture(STATES[3])
    const { container } = renderWeapp()
    await waitFor(() => expect(byTestId(container, 'face-verify-exit-back').length).toBe(1))

    // 栈=2 → navigateBack
    fireEvent.click(byTestId(container, 'face-verify-exit-back')[0])
    expect(Taro.navigateBack).toHaveBeenCalledTimes(1)
    expect(Taro.reLaunch).toHaveBeenCalledTimes(0)
    emit('FY_BACK_NAV=1')

    // 栈=1 → reLaunch 我的（#2238）
    vi.spyOn(Taro, 'getCurrentPages').mockReturnValue([{}])
    fireEvent.click(byTestId(container, 'face-verify-exit-back')[0])
    expect(Taro.reLaunch).toHaveBeenCalledTimes(1)
    expect(Taro.reLaunch.mock.calls[0][0]).toEqual({ url: '/pages-weapp/profile/index' })
    expect(Taro.navigateBack).toHaveBeenCalledTimes(1)
    emit('FY_BACK_RELAUNCH=1')

    fireEvent.click(byTestId(container, 'face-verify-exit-profile')[0])
    expect(Taro.switchTab).toHaveBeenCalledTimes(1)
    expect(Taro.switchTab.mock.calls[0][0]).toEqual({ url: '/pages-weapp/profile/index' })
    emit('FY_PROFILE_NAV=1')
  })

  it('负例控制：无出口的桩组件查不到两个锚点（断言有鉴别力）', () => {
    const { container } = render(<div data-testid="no-exit-stub">无出口</div>)
    expect(byTestId(container, 'face-verify-exit-back').length).toBe(0)
    expect(byTestId(container, 'face-verify-exit-profile').length).toBe(0)
    emit('FY_NEG_CONTROL_EMPTY=1')
  })
})

describe('R2 H5 卡片态逃生入口不退化（#2202 回归）', () => {
  it('逃生入口存在且点击落到 /profile', async () => {
    platformMock.__envState.miniProgram = false
    applyFixture({ me: { id_verify_status: 'rejected' } })
    const { container } = renderWeapp()
    await waitFor(() => expect(container.textContent).toContain('暂不实名认证？前往退出登录'))

    const entry = Array.from(container.querySelectorAll('*'))
      .filter(el => el.textContent.trim() === '暂不实名认证？前往退出登录')
      .pop()
    expect(entry).toBeTruthy()
    emit('H5_EXIT_PROFILE=1')

    fireEvent.click(entry)
    await waitFor(() => expect(container.querySelector('[data-testid="route-profile"]')).toBeTruthy())
    emit('H5_PROFILE_NAV=1')
  })
})
