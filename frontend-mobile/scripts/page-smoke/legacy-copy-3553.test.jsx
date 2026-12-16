// #3553 R3：核身页无证件照状态条改用身份证正反面现行文案（H5 + weapp 真 render）。
//
// 契约（Accepted Plan R3）：/users/me 返回三槽证件照均为空、id_verify_status='none'，
// H5 与 weapp 两平台状态条均显示「⚠️ 请先上传身份证正反面照片」与
// 「人脸识别前需先上传身份证正反面照片。」；整页不出现「学生证」；render fatal=0。
//
// 证据 token 走 process.stdout（setup.js 已静音 console.log）。
import { describe, it, expect, afterEach, vi } from 'vitest'
import { cleanup, waitFor } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import Taro from '@tarojs/taro'
import * as platformMock from '../../src/platform'
import { captureRender } from './harness'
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

const TITLE = '⚠️ 请先上传身份证正反面照片'
const BODY = '人脸识别前需先上传身份证正反面照片。'

const stubApi = () => {
  vi.spyOn(Taro, 'request').mockImplementation((opts = {}) => {
    const url = String(opts.url || '')
    const success = opts.success || (() => {})
    if (url.includes('/users/me')) {
      success({
        statusCode: 200,
        header: { 'content-type': 'application/json' },
        data: {
          code: 20000,
          data: {
            id_verify_status: 'none',
            id_photo_front: '',
            id_photo_back: '',
            id_photo_other: '',
          },
          message: 'ok',
        },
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

const renderFaceVerify = () => (
  <MemoryRouter initialEntries={['/face-verify']}>
    <Routes>
      <Route path="/face-verify" element={<FaceVerify />} />
      <Route path="/profile" element={<div data-testid="route-profile">profile</div>} />
      <Route path="/profile/edit" element={<div data-testid="route-profile-edit">edit</div>} />
    </Routes>
  </MemoryRouter>
)

afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})

describe('R3 FaceVerify 无证件照状态条文案', () => {
  it('H5 + weapp show id-card front/back copy, no school-id copy, no render fatal', async () => {
    let h5Ok = 1
    let weappOk = 1
    let studentAbsent = 1
    let fatal = 0

    for (const mini of [false, true]) {
      applyPlatform(mini)
      const errors = await captureRender(renderFaceVerify(), 400)
      if (errors.length > 0) {
        fatal += errors.length
        cleanup()
        if (mini) weappOk = 0
        else h5Ok = 0
        continue
      }
      await waitFor(() => {
        expect(document.querySelector('[data-testid="face-verify-status-bar"]')).toBeTruthy()
      })
      const bar = document.querySelector('[data-testid="face-verify-status-bar"]')
      const text = document.body.textContent || ''
      const barText = bar ? (bar.textContent || '') : ''
      const copyOk = barText.includes(TITLE) && barText.includes(BODY) ? 1 : 0
      const noStudent = text.includes('学生证') ? 0 : 1

      if (mini) weappOk = weappOk && copyOk
      else h5Ok = h5Ok && copyOk
      studentAbsent = studentAbsent && noStudent
      cleanup()
    }

    emit(`R3_FACEVERIFY_H5_COPY_OK=${h5Ok}`)
    emit(`R3_FACEVERIFY_WEAPP_COPY_OK=${weappOk}`)
    emit(`R3_FACEVERIFY_STUDENT_ABSENT=${studentAbsent}`)
    emit(`R3_FACEVERIFY_RENDER_FATAL=${fatal}`)

    expect(h5Ok).toBe(1)
    expect(weappOk).toBe(1)
    expect(studentAbsent).toBe(1)
    expect(fatal).toBe(0)
  })
})
