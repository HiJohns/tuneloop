// #3553 R3：FaceVerify 无证件照状态条改用身份证正反面现行文案（H5 + weapp 真实 render）。
//
// 契约（Accepted Plan R3）：
//   /users/me 返回 id_verify_status=none 且 front/back/other 均为空时，
//   H5 与 weapp 两平台状态条均应显示：
//     「⚠️ 请先上传身份证正反面照片」
//     「人脸识别前需先上传身份证正反面照片。」
//   页面不出现「学生证」，且无 render fatal。
//
// 证据 token 走 process.stdout（setup.js 已静音 console.log）。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, waitFor } from '@testing-library/react'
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

vi.mock('../../src/i18n', () => ({ t: (s) => s }))

const emit = (token) => process.stdout.write(`${token}\n`)

const FATAL_CONSOLE = /TypeError|ReferenceError|is not a function|The above error occurred|Cannot read propert/i
const TITLE = '⚠️ 请先上传身份证正反面照片'
const BODY = '人脸识别前需先上传身份证正反面照片。'

const apiState = vi.hoisted(() => ({
  meHandler: () => ({ code: 20000, data: {} }),
  meCalls: 0,
}))

const stubApi = () => {
  vi.spyOn(Taro, 'request').mockImplementation((opts = {}) => {
    const url = String(opts.url || '')
    const success = opts.success || (() => {})
    if (url.includes('/users/me')) {
      apiState.meCalls += 1
      const payload = apiState.meHandler(apiState.meCalls)
      success({
        statusCode: payload.statusCode || 200,
        header: { 'content-type': 'application/json' },
        data: payload.body || payload,
      })
      return undefined
    }
    if (url.includes('/config')) {
      success({
        statusCode: 200,
        header: { 'content-type': 'application/json' },
        data: { code: 20000, data: { face_verify: { auto_enabled: false } }, message: 'ok' },
      })
      return undefined
    }
    success({
      statusCode: 200,
      header: { 'content-type': 'application/json' },
      data: { code: 20000, data: {}, message: 'ok' },
    })
    return undefined
  })
}

const applyPlatform = (miniProgram) => {
  platformMock.__envState.miniProgram = miniProgram
  window.localStorage.clear()
  window.localStorage.setItem('token', 'smoke.token')
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
  window.localStorage.setItem('app_config', JSON.stringify({ face_verify: { auto_enabled: false } }))
  vi.spyOn(Taro, 'getSystemInfoSync').mockReturnValue({
    windowWidth: 375, windowHeight: 667, statusBarHeight: 20, platform: 'devtools',
  })
  vi.spyOn(Taro, 'getCurrentPages').mockReturnValue([{}, {}])
  vi.spyOn(Taro, 'navigateBack').mockImplementation(() => {})
  vi.spyOn(Taro, 'reLaunch').mockResolvedValue({})
  vi.spyOn(Taro, 'switchTab').mockImplementation(() => {})
  stubApi()
}

const renderFaceVerify = () => render(
  <MemoryRouter initialEntries={['/face-verify']}>
    <Routes>
      <Route path="/face-verify" element={<FaceVerify />} />
      <Route path="/profile" element={<div data-testid="route-profile">profile</div>} />
      <Route path="/profile/edit" element={<div data-testid="route-profile-edit">edit</div>} />
    </Routes>
  </MemoryRouter>,
)

beforeEach(() => {
  apiState.meCalls = 0
  apiState.meHandler = () => ({
    code: 20000,
    data: {
      id_verify_status: 'none',
      id_photo_front: '',
      id_photo_back: '',
      id_photo_other: '',
    },
  })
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

describe('R3 FaceVerify 无证件照状态条现行文案', () => {
  it('H5 与 weapp 都显示身份证正反面文案，无学生证字样、无 render fatal', async () => {
    let h5Ok = 1
    let weappOk = 1
    let studentAbsent = 1
    let renderFatal = 0

    for (const mini of [true, false]) {
      applyPlatform(mini)
      apiState.meCalls = 0
      apiState.meHandler = () => ({
        code: 20000,
        data: {
          id_verify_status: 'none',
          id_photo_front: '',
          id_photo_back: '',
          id_photo_other: '',
        },
      })

      const errors = []
      const onError = (event) => errors.push(event?.error?.stack || event?.message || 'window error')
      const onRejection = (event) => errors.push(event?.reason?.stack || String(event?.reason || 'unhandled rejection'))
      window.addEventListener('error', onError)
      window.addEventListener('unhandledrejection', onRejection)
      const originalError = console.error
      console.error = (...args) => {
        const message = args.map((a) => (a && a.stack) || String(a)).join(' ')
        if (FATAL_CONSOLE.test(message)) errors.push(message)
        originalError(...args)
      }

      let copyOk = 0
      let hasStudent = 0
      try {
        const { container } = renderFaceVerify()
        await waitFor(() => expect(container.querySelector('[data-testid="face-verify-status-bar"]')).toBeTruthy())
        await waitFor(() => expect(container.textContent).toContain(TITLE))
        const text = container.textContent || ''
        copyOk = text.includes(TITLE) && text.includes(BODY) ? 1 : 0
        hasStudent = text.includes('学生证') ? 1 : 0
      } catch (error) {
        errors.push(error?.stack || String(error))
      } finally {
        window.removeEventListener('error', onError)
        window.removeEventListener('unhandledrejection', onRejection)
        console.error = originalError
      }

      if (mini) weappOk = weappOk && copyOk
      else h5Ok = h5Ok && copyOk
      studentAbsent = studentAbsent && (hasStudent ? 0 : 1)
      renderFatal += errors.length
      cleanup()
    }

    emit(`R3_FACEVERIFY_H5_COPY_OK=${h5Ok}`)
    emit(`R3_FACEVERIFY_WEAPP_COPY_OK=${weappOk}`)
    emit(`R3_FACEVERIFY_STUDENT_ABSENT=${studentAbsent}`)
    emit(`R3_FACEVERIFY_RENDER_FATAL=${renderFatal}`)

    expect(h5Ok).toBe(1)
    expect(weappOk).toBe(1)
    expect(studentAbsent).toBe(1)
    expect(renderFatal).toBe(0)
  })
})
