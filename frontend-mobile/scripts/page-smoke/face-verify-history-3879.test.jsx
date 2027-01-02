// #3879: 人脸核身页 H5 真实 history 栈回归（R1–R3）。
//
// 契约（Accepted Plan Rev 1）：
//   R1 H5 /profile → /profile/edit → /face-verify → 提交成功 → back → back：
//      提交后 replace 到 /profile/edit，back1 不落 /face-verify，back2 落 /profile。
//   R2 H5 返回/直达/去上传身份证/逃生入口：有上级 navigate(-1)，直达 replace fallback，
//      goUploadId / goToProfile 使用 replace 且后续 back 不回 /face-verify。
//   R3 weapp 既有导航语义不回归：栈>1 navigateBack，栈1 reLaunch，去上传 navigateTo，
//      逃生 switchTab。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, fireEvent, cleanup, waitFor } from '@testing-library/react'
import { BrowserRouter, MemoryRouter, Routes, Route, useNavigate } from 'react-router-dom'
import Taro from '@tarojs/taro'
import * as platformMock from '../../src/platform'
import EditProfile from '../../src/pages-weapp/profile/edit/EditProfile'
import FaceVerify from '../../src/pages/FaceVerify'

vi.mock('../../src/platform', async () => {
  const actual = await import('../../src/platform/index.weapp')
  const state = { miniProgram: false }
  const env = { ...actual.env, apiBaseUrl: '/api' }
  Object.defineProperty(env, 'isMiniProgram', { get: () => state.miniProgram, configurable: true })
  return { ...actual, env, __envState: state }
})

vi.mock('../../src/components/FaceCaptureUploader', () => ({
  default: ({ onSubmitSuccess }) => (
    <div>
      <button data-testid="mock-face-submit" onClick={() => onSubmitSuccess && onSubmitSuccess()}>提交人脸</button>
    </div>
  ),
}))

vi.mock('../../src/components/IdPhotoUploader', () => ({
  default: () => <div data-testid="mock-id-photo-uploader" />,
}))

vi.mock('../../src/components/AddressManager', () => ({
  default: () => <div data-testid="mock-address-manager" />,
}))

const emit = (token) => process.stdout.write(`${token}\n`)

const ok = (success, data) => success({
  statusCode: 200,
  data: { code: 20000, data, message: 'success' },
  header: { 'content-type': 'application/json' },
})

const idPhoto = {
  id_photo_front: 'https://cdn.example.com/front.jpg',
  id_photo_back: 'https://cdn.example.com/back.jpg',
}

const meData = (overrides = {}) => ({
  name: '张三',
  nickname: '张三',
  phone: '13800000000',
  email: 'a@example.com',
  id_verify_status: 'uploaded',
  ...idPhoto,
  ...overrides,
})

const stubTaroRequest = ({ me = meData(), autoEnabled = false } = {}) => {
  vi.spyOn(Taro, 'request').mockImplementation((opts = {}) => {
    const url = String(opts.url || '')
    const success = opts.success || (() => {})
    if (url.includes('/users/me')) return ok(success, me)
    if (url.includes('/config')) return ok(success, { face_verify: { auto_enabled: autoEnabled } })
    if (url.includes('/user/face-capture/status')) return ok(success, {})
    return ok(success, {})
  })
}

const setupWeappTaro = () => {
  vi.spyOn(Taro, 'getSystemInfoSync').mockReturnValue({
    windowWidth: 375, windowHeight: 667, statusBarHeight: 20, platform: 'devtools',
  })
  vi.spyOn(Taro, 'getCurrentPages').mockReturnValue([{}, {}])
  vi.spyOn(Taro, 'navigateBack').mockImplementation(() => {})
  vi.spyOn(Taro, 'reLaunch').mockResolvedValue({})
  vi.spyOn(Taro, 'navigateTo').mockResolvedValue({})
  vi.spyOn(Taro, 'switchTab').mockImplementation(() => {})
  vi.spyOn(Taro, 'showToast').mockImplementation(() => {})
}

const PushFaceVerify = () => {
  const navigate = useNavigate()
  return <button data-testid="push-face" onClick={() => navigate('/face-verify')}>去核身</button>
}

const GoEdit = () => {
  const navigate = useNavigate()
  return <button data-testid="go-edit" onClick={() => navigate('/profile/edit')}>编辑资料</button>
}

const renderBrowserRoutes = () => render(
  <BrowserRouter>
    <Routes>
      <Route path="/profile" element={<div><div data-testid="route-profile">profile</div><GoEdit /></div>} />
      <Route path="/profile/edit" element={<EditProfile />} />
      <Route path="/face-verify" element={<FaceVerify />} />
    </Routes>
  </BrowserRouter>,
)

const renderBackRoutes = () => render(
  <BrowserRouter>
    <Routes>
      <Route path="/profile/edit" element={<div><div data-testid="route-edit">edit</div><PushFaceVerify /></div>} />
      <Route path="/profile" element={<div data-testid="route-profile">profile</div>} />
      <Route path="/face-verify" element={<FaceVerify />} />
    </Routes>
  </BrowserRouter>,
)

const renderWeapp = () => render(
  <MemoryRouter initialEntries={['/face-verify']}>
    <Routes>
      <Route path="/face-verify" element={<FaceVerify />} />
      <Route path="/profile" element={<div data-testid="route-profile">profile</div>} />
    </Routes>
  </MemoryRouter>,
)

const byTestId = (container, id) => Array.from(container.querySelectorAll(`[data-testid="${id}"]`))

beforeEach(() => {
  platformMock.__envState.miniProgram = false
  setupWeappTaro()
  stubTaroRequest()
})

afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})

describe('R2 H5 直接打开 /face-verify 的 replace fallback', () => {
  it('idx=0 时返回按钮 fallback 到 /profile/edit 且不 push 新历史', async () => {
    platformMock.__envState.miniProgram = false
    stubTaroRequest({ me: meData() })
    window.history.replaceState(null, '', '/face-verify')
    const view = renderBackRoutes()
    await waitFor(() => expect(byTestId(view.container, 'h5-page-back').length).toBe(1))
    await waitFor(() => expect(window.history.state && window.history.state.idx).toBe(0))

    fireEvent.click(byTestId(view.container, 'h5-page-back')[0])
    await waitFor(() => expect(window.location.pathname).toBe('/profile/edit'))
    const idxAfter = window.history.state && window.history.state.idx
    const fallback = window.location.pathname === '/profile/edit' ? 1 : 0
    const noPush = idxAfter === 0 ? 1 : 0
    emit(`H5_DIRECT_OPEN_FALLBACK_EDIT=${fallback}`)
    emit(`H5_DIRECT_OPEN_REPLACE_NO_PUSH=${noPush}`)
    expect(fallback).toBe(1)
    expect(noPush).toBe(1)

    // 浏览器后退不得回到 /face-verify（replace 已替换当前条目）
    window.history.back()
    await new Promise((resolve) => setTimeout(resolve, 50))
    expect(window.location.pathname).not.toBe('/face-verify')
  })
})

describe('R1 H5 提交成功后真实 history 栈不回弹', () => {
  it('/profile → /profile/edit → /face-verify → 提交成功 → back 两次不回 /face-verify', async () => {
    platformMock.__envState.miniProgram = false
    stubTaroRequest({ me: meData() })
    window.history.replaceState(null, '', '/profile')
    const view = renderBrowserRoutes()
    await waitFor(() => expect(view.getByTestId('go-edit')).toBeTruthy())

    fireEvent.click(view.getByTestId('go-edit'))
    await waitFor(() => expect(window.location.pathname).toBe('/profile/edit'))
    await waitFor(() => expect(view.getByTestId('edit-face-verify-cta')).toBeTruthy())

    fireEvent.click(view.getByTestId('edit-face-verify-cta'))
    await waitFor(() => expect(window.location.pathname).toBe('/face-verify'))
    await waitFor(() => expect(view.getByTestId('mock-face-submit')).toBeTruthy())
    expect(window.history.state.idx).toBe(2)

    fireEvent.click(view.getByTestId('mock-face-submit'))
    await waitFor(() => expect(window.location.pathname).toBe('/profile/edit'), { timeout: 3000 })
    const landed = 1
    const pathEdit = window.location.pathname === '/profile/edit' ? 1 : 0
    const idxAfterSubmit = window.history.state.idx
    expect(idxAfterSubmit).toBe(2)

    window.history.back()
    await waitFor(() => expect(window.history.state.idx).toBe(1))
    await waitFor(() => expect(window.location.pathname).toBe('/profile/edit'))
    const back1Path = window.location.pathname
    const back1NotFace = back1Path !== '/face-verify' ? 1 : 0

    window.history.back()
    await waitFor(() => expect(window.history.state.idx).toBe(0))
    await waitFor(() => expect(window.location.pathname).toBe('/profile'))
    const back2Profile = window.location.pathname === '/profile' ? 1 : 0
    const noLoop = (back1NotFace === 1 && back2Profile === 1 && back1Path !== '/face-verify') ? 1 : 0

    emit(`H5_STACK_SUBMIT_LANDED=${landed}`)
    emit(`H5_STACK_SUBMIT_PATH_EDIT=${pathEdit}`)
    emit(`H5_STACK_BACK1_NOT_FACE=${back1NotFace}`)
    emit(`H5_STACK_BACK2_PROFILE=${back2Profile}`)
    emit(`H5_STACK_NO_LOOP=${noLoop}`)
    expect(pathEdit).toBe(1)
    expect(back1NotFace).toBe(1)
    expect(back2Profile).toBe(1)
    expect(noLoop).toBe(1)
  })
})

describe('R2 H5 返回/去上传证件照/逃生入口 replace 语义', () => {
  it('有上级时点击返回 navigate(-1) 回到 /profile/edit 且 idx 递减', async () => {
    platformMock.__envState.miniProgram = false
    stubTaroRequest({ me: meData() })
    window.history.replaceState(null, '', '/profile/edit')
    const view = renderBackRoutes()
    await waitFor(() => expect(view.getByTestId('push-face')).toBeTruthy())
    fireEvent.click(view.getByTestId('push-face'))
    await waitFor(() => expect(window.location.pathname).toBe('/face-verify'))
    await waitFor(() => expect(byTestId(view.container, 'h5-page-back').length).toBe(1))
    expect(window.history.state.idx).toBe(1)

    fireEvent.click(byTestId(view.container, 'h5-page-back')[0])
    await waitFor(() => expect(window.location.pathname).toBe('/profile/edit'))
    const returned = window.location.pathname === '/profile/edit' ? 1 : 0
    const idxDecreased = window.history.state.idx === 0 ? 1 : 0
    emit(`H5_BACK_PARENT_RETURNS_EDIT=${returned && idxDecreased ? 1 : 0}`)
    expect(returned).toBe(1)
    expect(idxDecreased).toBe(1)
  })

  it('无证件照状态点击「去上传身份证 ›」使用 replace，后续 back 不回 /face-verify', async () => {
    platformMock.__envState.miniProgram = false
    stubTaroRequest({ me: { id_verify_status: 'none' } })
    window.history.replaceState(null, '', '/profile/edit')
    const view = renderBackRoutes()
    await waitFor(() => expect(view.getByTestId('push-face')).toBeTruthy())
    fireEvent.click(view.getByTestId('push-face'))
    await waitFor(() => expect(window.location.pathname).toBe('/face-verify'))
    await waitFor(() => expect(view.container.textContent).toContain('去上传身份证'))

    const upload = Array.from(view.container.querySelectorAll('*'))
      .filter(el => el.textContent.trim() === '去上传身份证 ›')
      .pop()
    expect(upload).toBeTruthy()
    fireEvent.click(upload)
    await waitFor(() => expect(window.location.pathname).toBe('/profile/edit'))
    const search = window.location.search
    const idxBeforeBack = window.history.state.idx
    const replaced = (search.includes('section=id-photo') && idxBeforeBack === 1) ? 1 : 0

    window.history.back()
    await waitFor(() => expect(window.history.state.idx).toBe(0))
    await waitFor(() => expect(window.location.pathname).toBe('/profile/edit'))
    const notFace = window.location.pathname !== '/face-verify' ? 1 : 0
    emit(`H5_UPLOAD_ID_REPLACE_CLEARS_FACE=${replaced && notFace ? 1 : 0}`)
    expect(replaced).toBe(1)
    expect(notFace).toBe(1)
  })

  it('逃生入口「暂不实名认证？前往退出登录」使用 replace，后续 back 不回 /face-verify', async () => {
    platformMock.__envState.miniProgram = false
    stubTaroRequest({ me: meData() })
    window.history.replaceState(null, '', '/profile/edit')
    const view = renderBackRoutes()
    await waitFor(() => expect(view.getByTestId('push-face')).toBeTruthy())
    fireEvent.click(view.getByTestId('push-face'))
    await waitFor(() => expect(window.location.pathname).toBe('/face-verify'))
    await waitFor(() => expect(view.container.textContent).toContain('暂不实名认证？前往退出登录'))

    const escape = Array.from(view.container.querySelectorAll('*'))
      .filter(el => el.textContent.trim() === '暂不实名认证？前往退出登录')
      .pop()
    expect(escape).toBeTruthy()
    fireEvent.click(escape)
    await waitFor(() => expect(window.location.pathname).toBe('/profile'))
    const idxBeforeBack = window.history.state.idx
    const replaced = idxBeforeBack === 1 ? 1 : 0

    window.history.back()
    await waitFor(() => expect(window.history.state.idx).toBe(0))
    await waitFor(() => expect(window.location.pathname).toBe('/profile/edit'))
    const notFace = window.location.pathname !== '/face-verify' ? 1 : 0
    emit(`H5_ESCAPE_PROFILE_REPLACE_CLEARS_FACE=${replaced && notFace ? 1 : 0}`)
    expect(replaced).toBe(1)
    expect(notFace).toBe(1)
  })
})

describe('R3 weapp 既有导航语义不回归', () => {
  beforeEach(() => {
    platformMock.__envState.miniProgram = true
  })

  it('栈>1 navigateBack；栈=1 reLaunch("/pages-weapp/profile/index")', async () => {
    stubTaroRequest({ me: meData(), autoEnabled: false })
    vi.spyOn(Taro, 'getCurrentPages').mockReturnValue([{}, {}])
    const view = renderWeapp()
    await waitFor(() => expect(byTestId(view.container, 'face-verify-exit-back').length).toBe(1))

    fireEvent.click(byTestId(view.container, 'face-verify-exit-back')[0])
    const navBack = Taro.navigateBack.mock.calls.length === 1 && Taro.reLaunch.mock.calls.length === 0 ? 1 : 0
    emit(`WEAPP_BACK_STACK_NAVIGATE_BACK=${navBack}`)
    expect(navBack).toBe(1)

    vi.spyOn(Taro, 'getCurrentPages').mockReturnValue([{}])
    fireEvent.click(byTestId(view.container, 'face-verify-exit-back')[0])
    const rel = Taro.reLaunch.mock.calls.some((c) => c[0] && c[0].url === '/pages-weapp/profile/index') ? 1 : 0
    emit(`WEAPP_BACK_EMPTY_RELAUNCH=${rel}`)
    expect(rel).toBe(1)
  })

  it('无证件照「去上传身份证 ›」→ Taro.navigateTo', async () => {
    stubTaroRequest({ me: { id_verify_status: 'none' }, autoEnabled: false })
    const view = renderWeapp()
    await waitFor(() => expect(view.container.textContent).toContain('去上传身份证'))
    const upload = Array.from(view.container.querySelectorAll('*'))
      .filter(el => el.textContent.trim() === '去上传身份证 ›')
      .pop()
    expect(upload).toBeTruthy()
    fireEvent.click(upload)
    const called = Taro.navigateTo.mock.calls.some((c) => c[0] && c[0].url === '/pages-weapp/profile/edit/index?section=id-photo') ? 1 : 0
    emit(`WEAPP_UPLOAD_ID_NAVIGATE_TO=${called}`)
    expect(called).toBe(1)
  })

  it('逃生入口 → Taro.switchTab("/pages-weapp/profile/index")', async () => {
    stubTaroRequest({ me: meData(), autoEnabled: false })
    const view = renderWeapp()
    await waitFor(() => expect(byTestId(view.container, 'face-verify-exit-profile').length).toBe(1))
    fireEvent.click(byTestId(view.container, 'face-verify-exit-profile')[0])
    const called = Taro.switchTab.mock.calls.some((c) => c[0] && c[0].url === '/pages-weapp/profile/index') ? 1 : 0
    emit(`WEAPP_ESCAPE_SWITCH_TAB=${called}`)
    expect(called).toBe(1)
  })
})
