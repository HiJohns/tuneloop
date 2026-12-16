// #3517 R5：证件照删除/替换后编辑资料页与核身入口回归（weapp + H5 真渲染）。
//
// 契约（Accepted Plan Rev 3 / §1.4、R5）：
//   FE1 初始已认证 → 显示「✅ 已认证」；
//   FE2 删除正面 → 刷新返回 face=false/front 空/status none → 置灰待上传、无已认证；
//   FE3 替换正面，刷新返回 face=false/pair 齐/status pending_review → 待审核面板、无已认证；
//   FE4 替换正面，刷新返回 status uploaded → 「身份证照片已上传」+「待完成人脸识别」+ CTA；
//   FE5 FaceVerify uploaded + 双面 → 出现「拍照」且无已认证卡；
//   FE6 删除第二证件 → 触发刷新 /users/me 且已认证绿卡保留。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, waitFor, fireEvent, act } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import Taro from '@tarojs/taro'
import * as platformMock from '../../src/platform'
import FaceVerify from '../../src/pages/FaceVerify'
import EditProfile from '../../src/pages-weapp/profile/edit/EditProfile'

vi.mock('../../src/platform', async () => {
  const actual = await import('../../src/platform/index.weapp')
  const state = { miniProgram: true }
  const env = { ...actual.env, apiBaseUrl: '/api' }
  Object.defineProperty(env, 'isMiniProgram', { get: () => state.miniProgram, configurable: true })
  return { ...actual, env, __envState: state }
})

vi.mock('../../src/components/IdPhotoUploader', () => ({
  default: (props) => {
    const url = props.side === 'front'
      ? '/uploads/media/front-3517-new.jpg'
      : props.side === 'back'
        ? '/uploads/media/back-3517-new.jpg'
        : '/uploads/media/other-3517-new.jpg'
    return (
      <div data-testid={`uploader-${props.side}`}>
        <button type="button" data-testid={`upload-${props.side}`} onClick={() => props.onChange?.(url)}>
          upload-{props.side}
        </button>
        <button type="button" data-testid={`clear-${props.side}`} onClick={() => props.onChange?.('')}>
          clear-{props.side}
        </button>
      </div>
    )
  },
}))

vi.mock('../../src/components/AddressManager', () => ({ default: () => null }))
vi.mock('../../src/i18n', () => ({ t: (s) => s }))

const emit = (token) => process.stdout.write(`${token}\n`)

const apiState = vi.hoisted(() => ({
  meHandler: () => ({ code: 20000, data: {} }),
  meCalls: 0,
}))

const photos = {
  id_photo_front: '/uploads/media/front-3517.jpg',
  id_photo_back: '/uploads/media/back-3517.jpg',
}

const verifiedData = () => ({
  name: '张三',
  real_name: '张三',
  id_card_no: '110101199001011234',
  face_verified: true,
  id_verify_status: 'verified',
  ...photos,
  id_photo_other: '/uploads/media/other-3517.jpg',
  id_photo_other_verified: true,
})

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

const leafByText = (container, text) => Array.from(container.querySelectorAll('*'))
  .find((el) => el.children.length === 0 && (el.textContent || '').trim() === text)

const leafIncludes = (container, text) => Array.from(container.querySelectorAll('*'))
  .some((el) => el.children.length === 0 && (el.textContent || '').includes(text))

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

const renderEditProfile = () => render(
  <MemoryRouter initialEntries={['/profile/edit']}>
    <Routes>
      <Route path="/profile/edit" element={<EditProfile />} />
      <Route path="/face-verify" element={<div data-testid="route-face-verify">face-verify</div>} />
    </Routes>
  </MemoryRouter>,
)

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
  apiState.meHandler = () => ({ code: 20000, data: {} })
})

afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})

describe('R5 id-photo-reset-3517 编辑资料页与核身入口', () => {
  it('FE1 verified shows verified card; FE2 delete front refreshes to disabled; FE3/FE4 replace front refreshes panels', async () => {
    let fe1 = 1
    let fe2 = 1
    let fe3 = 1
    let fe4 = 1

    for (const mini of [true, false]) {
      // FE1: initial verified shows verified card.
      applyPlatform(mini)
      apiState.meCalls = 0
      apiState.meHandler = () => ({ code: 20000, data: verifiedData() })
      let view = renderEditProfile()
      await waitFor(() => expect(view.container.textContent).toContain('✅ 已认证'))
      const fe1Ok = (view.container.textContent || '').includes('✅ 已认证') ? 1 : 0
      fe1 = fe1 && fe1Ok
      cleanup()

      // FE2: delete front → refresh returns face=false / front empty / status none.
      applyPlatform(mini)
      apiState.meCalls = 0
      let phase2 = 'initial'
      apiState.meHandler = () => {
        if (phase2 === 'initial') return { code: 20000, data: verifiedData() }
        return {
          code: 20000,
          data: {
            ...verifiedData(),
            face_verified: false,
            id_verify_status: 'none',
            id_photo_front: '',
          },
        }
      }
      view = renderEditProfile()
      await waitFor(() => expect(view.container.textContent).toContain('✅ 已认证'))
      phase2 = 'after'
      const callsBeforeDelete = apiState.meCalls
      fireEvent.click(view.getByTestId('clear-front'))
      await waitFor(() => expect(apiState.meCalls).toBeGreaterThan(callsBeforeDelete))
      await waitFor(() => expect(view.container.querySelector('[data-testid="edit-identity-panel-disabled"]')).toBeTruthy())
      const text2 = view.container.textContent || ''
      const fe2Ok = text2.includes('上传身份证正反面后开启实名认证') &&
        !text2.includes('✅ 已认证') &&
        !text2.includes('发起人脸识别') ? 1 : 0
      fe2 = fe2 && fe2Ok
      cleanup()

      // FE3: replace front → pending_review panel, no verified card.
      applyPlatform(mini)
      apiState.meCalls = 0
      let phase3 = 'initial'
      apiState.meHandler = () => {
        if (phase3 === 'initial') return { code: 20000, data: verifiedData() }
        return {
          code: 20000,
          data: {
            ...verifiedData(),
            face_verified: false,
            id_verify_status: 'pending_review',
            id_photo_front: '/uploads/media/front-3517-new.jpg',
          },
        }
      }
      view = renderEditProfile()
      await waitFor(() => expect(view.container.textContent).toContain('✅ 已认证'))
      phase3 = 'after'
      const callsBeforeReplace = apiState.meCalls
      fireEvent.click(view.getByTestId('upload-front'))
      await waitFor(() => expect(apiState.meCalls).toBeGreaterThan(callsBeforeReplace))
      await waitFor(() => expect(view.container.textContent).toContain('实名认证待审核'))
      const text3 = view.container.textContent || ''
      const fe3Ok = text3.includes('待审核') && text3.includes('审核中') &&
        !text3.includes('✅ 已认证') && !text3.includes('发起人脸识别') ? 1 : 0
      fe3 = fe3 && fe3Ok
      cleanup()

      // FE4: replace front → uploaded panel with CTA, no verified card.
      applyPlatform(mini)
      apiState.meCalls = 0
      let phase4 = 'initial'
      apiState.meHandler = () => {
        if (phase4 === 'initial') return { code: 20000, data: verifiedData() }
        return {
          code: 20000,
          data: {
            ...verifiedData(),
            face_verified: false,
            id_verify_status: 'uploaded',
            id_photo_front: '/uploads/media/front-3517-new.jpg',
          },
        }
      }
      view = renderEditProfile()
      await waitFor(() => expect(view.container.textContent).toContain('✅ 已认证'))
      phase4 = 'after'
      const callsBeforeUpload = apiState.meCalls
      fireEvent.click(view.getByTestId('upload-front'))
      await waitFor(() => expect(apiState.meCalls).toBeGreaterThan(callsBeforeUpload))
      await waitFor(() => expect(view.container.textContent).toContain('身份证照片已上传'))
      const text4 = view.container.textContent || ''
      const fe4Ok = text4.includes('身份证照片已上传') &&
        text4.includes('待完成人脸识别') &&
        leafIncludes(view.container, '发起人脸识别') &&
        !text4.includes('✅ 已认证') ? 1 : 0
      fe4 = fe4 && fe4Ok
      cleanup()
    }

    emit(`FE1_VERIFIED_CARD=${fe1}`)
    emit(`FE2_DELETE_FRONT_RESET=${fe2}`)
    emit(`FE3_REPLACE_PENDING_RESET=${fe3}`)
    emit(`FE4_REPLACE_UPLOADED_CTA=${fe4}`)
    expect(fe1).toBe(1)
    expect(fe2).toBe(1)
    expect(fe3).toBe(1)
    expect(fe4).toBe(1)
  })

  it('FE5 FaceVerify uploaded + pair shows 拍照 and no verified card; FE6 delete second doc refreshes and keeps verified card', async () => {
    // FE5: weapp FaceVerify in uploaded state with both sides.
    let fe5 = 1
    applyPlatform(true)
    apiState.meCalls = 0
    apiState.meHandler = () => ({
      code: 20000,
      data: {
        face_verified: false,
        id_verify_status: 'uploaded',
        ...photos,
      },
    })
    let view = renderFaceVerify()
    await waitFor(() => expect(view.container.querySelector('[data-testid="face-verify-manual-channel"]')).toBeTruthy())
    await waitFor(() => expect(leafByText(view.container, '拍照')).toBeTruthy())
    const faceText = view.container.textContent || ''
    const fe5Ok = leafByText(view.container, '拍照') && !faceText.includes('✅ 已认证') ? 1 : 0
    fe5 = fe5 && fe5Ok
    cleanup()
    emit(`FE5_FACE_VERIFY_ENTRY=${fe5}`)

    // FE6: delete second document → refresh /users/me, verified card remains.
    let fe6 = 1
    for (const mini of [true, false]) {
      applyPlatform(mini)
      apiState.meCalls = 0
      apiState.meHandler = (call) => {
        if (call === 1) return { code: 20000, data: verifiedData() }
        return {
          code: 20000,
          data: {
            ...verifiedData(),
            face_verified: true,
            id_verify_status: 'verified',
            id_photo_other: '',
            id_photo_other_verified: false,
          },
        }
      }
      view = renderEditProfile()
      await waitFor(() => expect(view.container.textContent).toContain('✅ 已认证'))
      const callsBeforeOther = apiState.meCalls
      fireEvent.click(view.getByTestId('clear-other'))
      await waitFor(() => expect(apiState.meCalls).toBeGreaterThan(callsBeforeOther))
      await waitFor(() => expect(view.container.textContent).toContain('✅ 已认证'))
      const text6 = view.container.textContent || ''
      const fe6Ok = apiState.meCalls > callsBeforeOther && text6.includes('✅ 已认证') ? 1 : 0
      fe6 = fe6 && fe6Ok
      cleanup()
    }
    emit(`FE6_OTHER_DELETE_REFRESH=${fe6}`)
    expect(fe5).toBe(1)
    expect(fe6).toBe(1)
  })
})
