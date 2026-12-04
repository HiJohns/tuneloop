// #3065 R2/R3：自动核身跳转失败后的「失败原因区分 + 人工通道兜底」（jsdom 真实 render）。
//
// 契约（Accepted Plan Rev 1 / §3 B5.2、D2、D3、D4）：
//   R2 平台限制串 → 失败卡片（含原因文案）+「改走人工通道」CTA → 点击后进入手动采集通道、
//      自动核身表单收起，且两个出口（返回 / 暂不实名认证）仍在；
//   R3 用户取消串 → 仍提示「已取消核身」，**无**失败卡片、**无** CTA，停在自动表单；
//      未知失败串 → 通用提示 + CTA 同样出现（有鉴别力，不是一律兜底/一律取消）。
// 证据 token 走 process.stdout（setup.js 已 mock console.log，见既有 page-smoke 用例）。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, fireEvent, cleanup, waitFor, act } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import Taro from '@tarojs/taro'
import * as platformMock from '../../src/platform'
import FaceVerify from '../../src/pages/FaceVerify'

// startEid 被桩接：捕获页面传入的回调，再由用例手工注入 fail（jsdom 无真实 wx 小程序栈）。
const eidMock = vi.hoisted(() => ({ calls: [] }))
vi.mock('../../src/mp_ecard_sdk/main', () => ({
  startEid: vi.fn((opts) => { eidMock.calls.push(opts) }),
}))

vi.mock('../../src/platform', async () => {
  const actual = await import('../../src/platform/index.weapp')
  const state = { miniProgram: true }
  const env = { ...actual.env, apiBaseUrl: '/api' }
  Object.defineProperty(env, 'isMiniProgram', { get: () => state.miniProgram, configurable: true })
  return { ...actual, env, __envState: state }
})

const emit = (token) => process.stdout.write(`${token}\n`)

const BLOCKED_MSG = 'navigateToMiniProgram:fail 由于小程序违规，该功能暂时无法使用'
const CANCEL_MSG = 'navigateToMiniProgram:fail cancel'
const UNKNOWN_MSG = 'navigateToMiniProgram:fail 系统错误'

const idPhoto = { id_photo_front: 'https://cdn.example.com/front.jpg', id_photo_back: 'https://cdn.example.com/back.jpg' }

// /users/me = uploaded + 证件照；/config = auto_enabled=true；token 接口返回 biz_token。
// 桩接平台原语 Taro.request（而不是全局 fetch）：保留页面真实链路
// apiFetch → platform.request → Taro.request，仅替换最底层的网络调用（零真实网络）。
const stubApi = () => {
  const ok = (success, data) => success({
    statusCode: 200,
    data: { code: 20000, data, message: 'success' },
    header: { 'content-type': 'application/json' },
  })
  vi.spyOn(Taro, 'request').mockImplementation((opts = {}) => {
    const url = String(opts.url || '')
    const success = opts.success || (() => {})
    if (url.includes('/user/face-verify/token')) return ok(success, { biz_token: 'eid.token.3065' })
    if (url.includes('/users/me')) {
      return ok(success, { id_verify_status: 'uploaded', real_name: '张三', id_card_no: '11010119900307001X', ...idPhoto })
    }
    if (url.includes('/config')) return ok(success, { face_verify: { auto_enabled: true } })
    return ok(success, {})
  })
}

const renderWeapp = () => render(
  <MemoryRouter initialEntries={['/face-verify']}>
    <Routes>
      <Route path="/face-verify" element={<FaceVerify />} />
      <Route path="/profile" element={<div data-testid="route-profile">profile</div>} />
    </Routes>
  </MemoryRouter>,
)

const byTestId = (container, id) => Array.from(container.querySelectorAll(`[data-testid="${id}"]`))

const autoFormVisible = (container) => container.textContent.includes('发起微信核身')

// 进入自动核身表单并点「发起微信核身」，等待 startEid 被调用后注入 fail。
const triggerEidFail = async (msg) => {
  window.localStorage.setItem('app_config', JSON.stringify({ face_verify: { auto_enabled: true } }))
  vi.spyOn(Taro, 'showToast').mockImplementation(() => {})
  stubApi()
  eidMock.calls.length = 0

  const view = renderWeapp()
  await waitFor(() => expect(autoFormVisible(view.container)).toBe(true))

  const nameInput = view.container.querySelector('input[placeholder="真实姓名（与身份证一致）"]')
  const idInput = view.container.querySelector('input[placeholder="身份证号（18 位）"]')
  // 预填已带出实名信息，缺失时手工补齐（保持用例对预填不敏感）。
  if (!nameInput.value) fireEvent.input(nameInput, { target: { value: '张三' } })
  if (!idInput.value) fireEvent.input(idInput, { target: { value: '11010119900307001X' } })

  const submit = Array.from(view.container.querySelectorAll('button'))
    .find((b) => b.textContent.trim() === '发起微信核身')
  expect(submit).toBeTruthy()
  fireEvent.click(submit)

  await waitFor(() => expect(eidMock.calls.length).toBe(1))
  const call = eidMock.calls[0]
  expect(typeof call.cancelCallback).toBe('function')
  await act(async () => { call.cancelCallback({ errMsg: msg }) })
  return view
}

const toastTexts = () => Taro.showToast.mock.calls.map((c) => c[0] && c[0].title).filter(Boolean)

beforeEach(() => {
  platformMock.__envState.miniProgram = true
  window.localStorage.clear()
  window.localStorage.setItem('token', 'smoke.token')
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
  vi.spyOn(Taro, 'getSystemInfoSync').mockReturnValue({ windowWidth: 375, windowHeight: 667, statusBarHeight: 20, platform: 'devtools' })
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

describe('R2 平台拦截后出现失败卡片 + 人工通道兜底', () => {
  it('blocked → 卡片/原因/CTA → 点击进入手动采集通道且自动表单收起、出口保留', async () => {
    const { container } = await triggerEidFail(BLOCKED_MSG)

    // 失败卡片与原因文案（用户可见中文，不是 data-testid 本身）。
    await waitFor(() => expect(byTestId(container, 'face-verify-eid-blocked').length).toBe(1))
    expect(byTestId(container, 'face-verify-eid-blocked')[0].textContent).toContain('暂不可用')
    emit('FY_BLOCKED_CARD=1')
    emit('FY_BLOCKED_REASON=1')

    const cta = byTestId(container, 'face-verify-eid-manual-cta')
    expect(cta.length).toBe(1)
    expect(cta[0].textContent.trim()).toBe('改走人工通道')
    emit('FY_MANUAL_CTA=1')

    await act(async () => { fireEvent.click(cta[0]) })

    // 手动采集通道真实渲染，自动核身表单收起。
    expect(byTestId(container, 'face-verify-manual-channel').length).toBe(1)
    emit('FY_MANUAL_CHANNEL=1')
    expect(autoFormVisible(container)).toBe(false)
    emit('FY_AUTO_FORM_HIDDEN=1')

    // #3006 出口不得回归。
    expect(byTestId(container, 'face-verify-exit-back').length).toBe(1)
    expect(byTestId(container, 'face-verify-exit-profile').length).toBe(1)
    emit('FY_EXIT_KEPT=1')
  })
})

describe('R3 取消与未知失败不得混为一谈', () => {
  it('cancel → 保留「已取消核身」文案，无卡片、无 CTA，仍停在自动表单', async () => {
    const { container } = await triggerEidFail(CANCEL_MSG)

    expect(toastTexts()).toContain('已取消核身')
    expect(toastTexts()).not.toContain('已取消核身，可改用人工通道')
    emit('FY_CANCEL_TOAST=1')

    expect(byTestId(container, 'face-verify-eid-blocked').length).toBe(0)
    emit('FY_CANCEL_NO_CARD=1')
    expect(byTestId(container, 'face-verify-eid-manual-cta').length).toBe(0)
    emit('FY_CANCEL_NO_CTA=1')

    // 取消不是失败：自动表单仍在（D3 默认口径不变）。
    expect(autoFormVisible(container)).toBe(true)
    expect(byTestId(container, 'face-verify-manual-channel').length).toBe(0)
  })

  it('unknown fail → 通用失败提示 + CTA 出现（不是「取消」）', async () => {
    const { container } = await triggerEidFail(UNKNOWN_MSG)

    const texts = toastTexts()
    expect(texts).not.toContain('已取消核身')
    expect(texts.some((s) => s.includes('核身跳转失败'))).toBe(true)
    emit('FY_UNKNOWN_TOAST=1')

    await waitFor(() => expect(byTestId(container, 'face-verify-eid-manual-cta').length).toBe(1))
    emit('FY_UNKNOWN_CTA=1')
  })
})
