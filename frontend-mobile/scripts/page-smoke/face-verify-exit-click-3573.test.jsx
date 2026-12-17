// #3573 R2：FaceVerify weapp 出口改为 View 承载点击 + 自动核身表单输入状态更新。
//
// 契约（Accepted Plan Rev 1 / R2）：
//   自动核身分支（auto_enabled=true）：两个出口存在且宿主为 View（shim 下 div，
//     不是 span），内层保留原中文文案；输入姓名/身份证后 input.value 更新且
//     「发起微信核身」按钮不再 disabled；点击逃生入口触发 switchTab。
//   手动采集态（auto_enabled=false + uploaded + 证件照齐 + devtools）：两个出口
//     宿主同为 div（非 span）；点击返回触发 navigateBack；点击逃生入口触发 switchTab。
//   旧结构 span[data-testid=face-verify-exit-*] 计数为 0。
// 证据 token 走 process.stdout（setup.js 已 mock console.log，见既有 page-smoke 用例）。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, fireEvent, cleanup, waitFor } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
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

const idPhoto = {
  id_photo_front: 'https://cdn.example.com/front.jpg',
  id_photo_back: 'https://cdn.example.com/back.jpg',
}

const stubApi = ({ autoEnabled, me = {} }) => {
  const ok = (success, data) => success({
    statusCode: 200,
    data: { code: 20000, data, message: 'success' },
    header: { 'content-type': 'application/json' },
  })
  vi.spyOn(Taro, 'request').mockImplementation((opts = {}) => {
    const url = String(opts.url || '')
    const success = opts.success || (() => {})
    if (url.includes('/users/me')) return ok(success, { id_verify_status: 'uploaded', ...idPhoto, ...me })
    if (url.includes('/config')) return ok(success, { face_verify: { auto_enabled: autoEnabled } })
    if (url.includes('/user/face-capture/status')) return ok(success, {})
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
const directTextHosts = (container) => container.querySelectorAll(
  'span[data-testid="face-verify-exit-back"],span[data-testid="face-verify-exit-profile"]'
).length

let directTextClickCount = 0

const applyFixture = ({ autoEnabled, me }) => {
  platformMock.__envState.miniProgram = true
  window.localStorage.clear()
  window.localStorage.setItem('token', 'smoke.token')
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
  window.localStorage.setItem('app_config', JSON.stringify({ face_verify: { auto_enabled: autoEnabled } }))
  stubApi({ autoEnabled, me })
  vi.spyOn(Taro, 'getSystemInfoSync').mockReturnValue({
    windowWidth: 375, windowHeight: 667, statusBarHeight: 20, platform: 'devtools',
  })
  vi.spyOn(Taro, 'getCurrentPages').mockReturnValue([{}, {}])
  vi.spyOn(Taro, 'navigateBack').mockImplementation(() => {})
  vi.spyOn(Taro, 'reLaunch').mockResolvedValue({})
  vi.spyOn(Taro, 'switchTab').mockImplementation(() => {})
}

beforeEach(() => {
  applyFixture({ autoEnabled: true, me: { real_name: '', id_card_no: '' } })
})

afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})

describe('R2 FaceVerify weapp 出口与自动核身表单输入 (#3573)', () => {
  it('自动核身分支：出口宿主为 View、输入更新且按钮可用、逃生入口触发 switchTab', async () => {
    applyFixture({ autoEnabled: true, me: { real_name: '', id_card_no: '' } })
    const view = renderWeapp()
    await waitFor(() => expect(view.container.textContent).toContain('发起微信核身'))
    await waitFor(() => expect(byTestId(view.container, 'face-verify-exit-back').length).toBe(1))

    const back = byTestId(view.container, 'face-verify-exit-back')[0]
    const profile = byTestId(view.container, 'face-verify-exit-profile')[0]
    const wrapped = back && profile &&
      back.tagName === 'DIV' && profile.tagName === 'DIV' &&
      back.textContent.includes('返回') &&
      profile.textContent.includes('暂不实名认证？前往退出登录')
    emit(`FY3573_AUTO_EXIT_WRAPPED=${wrapped ? 1 : 0}`)
    expect(wrapped).toBe(true)
    directTextClickCount += directTextHosts(view.container)

    const nameInput = view.container.querySelector('input[placeholder="真实姓名（与身份证一致）"]')
    const idInput = view.container.querySelector('input[placeholder="身份证号（18 位）"]')
    const submitButton = () => Array.from(view.container.querySelectorAll('button'))
      .find((b) => b.textContent.trim() === '发起微信核身')
    expect(nameInput).toBeTruthy()
    expect(idInput).toBeTruthy()
    expect(submitButton()).toBeTruthy()
    expect(submitButton().disabled).toBe(true)

    fireEvent.input(nameInput, { target: { value: '张三' } })
    await waitFor(() => expect(nameInput.value).toBe('张三'))
    emit(`FY3573_AUTO_INPUT_NAME=${nameInput.value === '张三' ? 1 : 0}`)

    fireEvent.input(idInput, { target: { value: '11010119900307001X' } })
    await waitFor(() => expect(idInput.value).toBe('11010119900307001X'))
    emit(`FY3573_AUTO_INPUT_ID=${idInput.value === '11010119900307001X' ? 1 : 0}`)

    await waitFor(() => expect(submitButton().disabled).toBe(false))
    emit(`FY3573_AUTO_SUBMIT_ENABLED=${submitButton().disabled ? 0 : 1}`)

    fireEvent.click(byTestId(view.container, 'face-verify-exit-profile')[0])
    expect(Taro.switchTab).toHaveBeenCalledWith({ url: '/pages-weapp/profile/index' })
    const navigated = Taro.switchTab.mock.calls.some((c) => c[0] && c[0].url === '/pages-weapp/profile/index')
    emit(`FY3573_AUTO_PROFILE_NAV=${navigated ? 1 : 0}`)
    expect(navigated).toBe(true)
  })

  it('手动采集态：两个出口宿主同为 View（非 span），返回与逃生点击导航正确', async () => {
    applyFixture({ autoEnabled: false })
    const view = renderWeapp()
    await waitFor(() => expect(byTestId(view.container, 'face-verify-manual-channel').length).toBe(1))
    await waitFor(() => expect(byTestId(view.container, 'face-verify-exit-back').length).toBe(1))

    const back = byTestId(view.container, 'face-verify-exit-back')[0]
    const profile = byTestId(view.container, 'face-verify-exit-profile')[0]
    const wrapped = back && profile &&
      back.tagName === 'DIV' && profile.tagName === 'DIV' &&
      back.textContent.includes('返回') &&
      profile.textContent.includes('暂不实名认证？前往退出登录')
    emit(`FY3573_MANUAL_EXIT_WRAPPED=${wrapped ? 1 : 0}`)
    expect(wrapped).toBe(true)
    directTextClickCount += directTextHosts(view.container)

    fireEvent.click(byTestId(view.container, 'face-verify-exit-back')[0])
    expect(Taro.navigateBack).toHaveBeenCalledTimes(1)
    fireEvent.click(byTestId(view.container, 'face-verify-exit-profile')[0])
    expect(Taro.switchTab).toHaveBeenCalledWith({ url: '/pages-weapp/profile/index' })

    emit(`FY3573_TEXT_DIRECT_CLICK=${directTextClickCount}`)
    expect(directTextClickCount).toBe(0)
  })
})
