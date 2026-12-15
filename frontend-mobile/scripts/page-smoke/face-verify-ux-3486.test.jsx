// #3486 R3/R4/R5：实名核身取数失败文案/分行 + 五态展示 + 编辑资料实名面板状态化。
//
// 契约（Accepted Plan Rev 1 / §1.3、§1.4、§1.5）：
//   R3 FaceVerify 取数失败（weapp + H5）→ 新文案「加载失败，请稍后重试」、旧文案不出现、
//      重试入口为独立行（与标题不同文本节点且 marginTop >= 12）、点击重试恢复。
//   R4 FaceVerify 状态渲染（weapp + H5）：rejected 展示驳回原因与重新发起控件；
//      pending_review 展示待审核/审核中且无审核未通过/重新发起/采集控件；uploaded 无误报。
//   R5 EditProfile：缺正反面置灰占位无自指按钮；上传两侧后刷新状态并出现 CTA；
//      rejected 展示驳回原因 + CTA；pending_review 与 rejected 明确区分。
// 证据 token 走 process.stdout（page-smoke 的 setup.js 已静音 console.log）。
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
      ? '/uploads/media/front-3486.jpg'
      : props.side === 'back'
        ? '/uploads/media/back-3486.jpg'
        : '/uploads/media/other-3486.jpg'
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
  id_photo_front: '/uploads/media/front-3486.jpg',
  id_photo_back: '/uploads/media/back-3486.jpg',
}

const REJECT_REASON = '身份证照片不清晰或不完整：请重新上传清晰、完整的身份证正反面照片'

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

const reactProps = (el) => {
  const key = Object.keys(el).find((k) => k.startsWith('__reactProps$'))
  return key ? el[key] : null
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

const renderFaceVerify = () => render(
  <MemoryRouter initialEntries={['/face-verify']}>
    <Routes>
      <Route path="/face-verify" element={<FaceVerify />} />
      <Route path="/profile" element={<div data-testid="route-profile">profile</div>} />
      <Route path="/profile/edit" element={<div data-testid="route-profile-edit">edit</div>} />
    </Routes>
  </MemoryRouter>,
)

const renderEditProfile = () => render(
  <MemoryRouter initialEntries={['/profile/edit']}>
    <Routes>
      <Route path="/profile/edit" element={<EditProfile />} />
      <Route path="/face-verify" element={<div data-testid="route-face-verify">face-verify</div>} />
    </Routes>
  </MemoryRouter>,
)

beforeEach(() => {
  apiState.meCalls = 0
  apiState.meHandler = () => ({ code: 20000, data: {} })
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

describe('R3 FaceVerify 断网文案与重试分行', () => {
  it('weapp + H5 failure copy updated, old copy absent, retry on a separate row, retry recovers', async () => {
    let allNew = 1
    let allAbsent = 1
    let allSeparate = 1
    let allRecover = 1

    for (const mini of [true, false]) {
      applyPlatform(mini)
      apiState.meCalls = 0
      apiState.meHandler = (call) => {
        if (call === 1) return { code: 50000, data: null, message: 'internal error' }
        return { code: 20000, data: { id_verify_status: 'uploaded', ...photos } }
      }
      const { container } = renderFaceVerify()
      await waitFor(() => expect(container.textContent).toContain('加载失败，请稍后重试'))

      const text = container.textContent || ''
      const newCopy = text.includes('加载失败，请稍后重试') ? 1 : 0
      const oldAbsent = text.includes('加载失败，请重试') ? 0 : 1

      const bar = container.querySelector('[data-testid="face-verify-status-bar"]')
      const retry = bar ? bar.querySelector('[data-testid="face-verify-retry"]') : null
      const titleEl = bar
        ? Array.from(bar.querySelectorAll('*')).find((el) => el.children.length === 0 && (el.textContent || '').includes('加载失败，请稍后重试'))
        : null
      const retryLeaf = retry ? (retry.children.length ? retry.children[0] : retry) : null
      const marginTop = retry ? parseFloat(retry.style.marginTop || '0') : 0
      const separate = Boolean(
        bar && retry && titleEl && retryLeaf &&
        titleEl !== retry && titleEl !== retryLeaf &&
        !titleEl.contains(retry) && !retry.contains(titleEl) &&
        (retry.style.display || '') === 'block' &&
        marginTop >= 12
      ) ? 1 : 0

      fireEvent.click(retry)
      await waitFor(() => expect(container.textContent).not.toContain('加载失败，请稍后重试'))
      if (mini) {
        await waitFor(() => expect(container.querySelector('[data-testid="face-verify-manual-channel"]')).toBeTruthy())
      } else {
        await waitFor(() => expect(container.textContent).toContain('自拍照片（必选）'))
      }
      const recovered = (container.textContent || '').includes('自拍照片（必选）') || (mini && container.querySelector('[data-testid="face-verify-manual-channel"]')) ? 1 : 0

      allNew = allNew && newCopy
      allAbsent = allAbsent && oldAbsent
      allSeparate = allSeparate && separate
      allRecover = allRecover && recovered
      cleanup()
    }

    emit(`LF1_NEW_COPY=${allNew}`)
    emit(`LF2_OLD_COPY_ABSENT=${allAbsent}`)
    emit(`LF3_RETRY_SEPARATE=${allSeparate}`)
    emit(`LF4_RETRY_RECOVERS=${allRecover}`)

    expect(allNew).toBe(1)
    expect(allAbsent).toBe(1)
    expect(allSeparate).toBe(1)
    expect(allRecover).toBe(1)
  })
})

describe('R4 FaceVerify 待审核/已拒绝/已上传状态展示', () => {
  it('rejected shows reason + restart control; pending shows pending copy without rejection; uploaded no false rejection', async () => {
    let fs1 = 1
    let fs2 = 1
    let fs3 = 1
    let fs4 = 1
    let fs5 = 1

    for (const mini of [true, false]) {
      // rejected + reason
      applyPlatform(mini)
      apiState.meCalls = 0
      apiState.meHandler = () => ({
        code: 20000,
        data: { id_verify_status: 'rejected', id_verify_reject_reason: REJECT_REASON, ...photos },
      })
      let view = renderFaceVerify()
      if (mini) {
        await waitFor(() => expect(view.container.querySelector('[data-testid="face-verify-status-bar"]')).toBeTruthy())
        await waitFor(() => expect(leafByText(view.container, '拍照')).toBeTruthy())
      } else {
        await waitFor(() => expect(leafByText(view.container, '发起人脸识别')).toBeTruthy())
        await waitFor(() => expect(view.container.textContent).toContain('驳回原因：'))
      }
      const rejText = view.container.textContent || ''
      const rejReason = rejText.includes('审核未通过') && rejText.includes(`驳回原因：${REJECT_REASON}`) ? 1 : 0
      const rejEntry = mini
        ? (leafByText(view.container, '拍照') ? 1 : 0)
        : (leafByText(view.container, '发起人脸识别') ? 1 : 0)
      fs1 = fs1 && rejReason
      fs2 = fs2 && rejEntry
      cleanup()

      // pending_review
      applyPlatform(mini)
      apiState.meCalls = 0
      apiState.meHandler = () => ({
        code: 20000,
        data: { id_verify_status: 'pending_review', ...photos },
      })
      view = renderFaceVerify()
      await waitFor(() => expect(view.container.querySelector('[data-testid="face-verify-status-bar"]')).toBeTruthy())
      await waitFor(() => expect(view.container.textContent).toContain('待审核'))
      const pendText = view.container.textContent || ''
      const pendCopy = pendText.includes('待审核') && pendText.includes('审核中') ? 1 : 0
      const noCamera = !view.container.querySelector('[data-testid="face-verify-manual-channel"]')
      const noEntry = !leafByText(view.container, '拍照') && !leafByText(view.container, '发起人脸识别')
      const pendNoReject = !pendText.includes('审核未通过') && !pendText.includes('重新发起') && noCamera && noEntry ? 1 : 0
      fs3 = fs3 && pendCopy
      fs4 = fs4 && pendNoReject
      cleanup()

      // uploaded
      applyPlatform(mini)
      apiState.meCalls = 0
      apiState.meHandler = () => ({
        code: 20000,
        data: { id_verify_status: 'uploaded', ...photos },
      })
      view = renderFaceVerify()
      if (mini) {
        await waitFor(() => expect(view.container.querySelector('[data-testid="face-verify-manual-channel"]')).toBeTruthy())
      } else {
        await waitFor(() => expect(view.container.textContent).toContain('自拍照片（必选）'))
      }
      await waitFor(() => expect(apiState.meCalls).toBeGreaterThan(0))
      const uploadText = view.container.textContent || ''
      const uploadNoReject = !uploadText.includes('审核未通过') && !uploadText.includes('重新发起') ? 1 : 0
      fs5 = fs5 && uploadNoReject
      cleanup()
    }

    emit(`FS1_REJECTED_REASON=${fs1}`)
    emit(`FS2_REJECTED_ENTRY=${fs2}`)
    emit(`FS3_PENDING_COPY=${fs3}`)
    emit(`FS4_PENDING_NO_REJECT=${fs4}`)
    emit(`FS5_UPLOADED_NO_REJECT=${fs5}`)

    expect(fs1).toBe(1)
    expect(fs2).toBe(1)
    expect(fs3).toBe(1)
    expect(fs4).toBe(1)
    expect(fs5).toBe(1)
  })
})

describe('R5 EditProfile 实名面板状态化', () => {
  it('missing pair shows disabled panel with no CTA/self button', async () => {
    let ep1 = 1
    let ep2 = 1
    const fixtures = [
      { name: 'empty', data: { name: '张三', id_photo_front: '', id_photo_back: '', id_verify_status: 'none' } },
      { name: 'front-only', data: { name: '张三', id_photo_front: '/uploads/media/front-3486.jpg', id_photo_back: '', id_verify_status: 'none' } },
    ]
    for (const fixture of fixtures) {
      applyPlatform(true)
      apiState.meCalls = 0
      apiState.meHandler = () => ({ code: 20000, data: fixture.data })
      const { container } = renderEditProfile()
      await waitFor(() => expect(container.querySelector('[data-testid="edit-identity-panel-disabled"]')).toBeTruthy())
      const panel = container.querySelector('[data-testid="edit-identity-panel-disabled"]')
      const text = container.textContent || ''
      const noCta = !text.includes('发起人脸识别') && !text.includes('去上传身份证') && panel.querySelectorAll('button, [role="button"]').length === 0
      const noSelfBtn = !text.includes('去上传身份证')
      ep1 = ep1 && (panel && noCta ? 1 : 0)
      ep2 = ep2 && (noSelfBtn ? 1 : 0)
      cleanup()
    }
    emit(`EP1_MISSING_NO_CTA=${ep1}`)
    emit(`EP2_NO_SELF_UPLOAD_BTN=${ep2}`)
    expect(ep1).toBe(1)
    expect(ep2).toBe(1)
  })

  it('uploading both sides refreshes /users/me and reveals the face-verify CTA', async () => {
    applyPlatform(true)
    apiState.meCalls = 0
    apiState.meHandler = () => ({
      code: 20000,
      data: { name: '张三', nickname: '服务端旧昵称', id_photo_front: '', id_photo_back: '', id_verify_status: 'none' },
    })
    const view = renderEditProfile()
    await waitFor(() => expect(view.container.querySelector('[data-testid="edit-identity-panel-disabled"]')).toBeTruthy())

    // #3486 fix (Bug 2): 用户在保存前编辑昵称，随后上传证件照——刷新不得覆盖未保存输入。
    const nicknameInput = view.container.querySelectorAll('input')[1]
    await act(async () => {
      reactProps(nicknameInput).onInput({ detail: { value: '用户正在编辑的昵称' }, target: { value: '用户正在编辑的昵称' } })
    })
    expect(nicknameInput.value).toBe('用户正在编辑的昵称')

    const callsBefore = apiState.meCalls
    apiState.meHandler = () => ({
      code: 20000,
      data: { name: '张三', nickname: '服务端旧昵称', id_photo_front: '/uploads/media/front-3486.jpg', id_photo_back: '', id_verify_status: 'none' },
    })
    fireEvent.click(view.getByTestId('upload-front'))
    await waitFor(() => expect(apiState.meCalls).toBeGreaterThan(callsBefore))
    await waitFor(() => expect(view.container.querySelector('[data-testid="edit-identity-panel-disabled"]')).toBeTruthy())
    await waitFor(() => expect(view.container.querySelector('[data-testid="edit-id-photo-saved"]')).toBeTruthy())
    await waitFor(() => expect(view.container.querySelectorAll('input')[1].value).toBe('用户正在编辑的昵称'))
    const callsAfterFront = apiState.meCalls

    apiState.meHandler = () => ({
      code: 20000,
      data: { name: '张三', nickname: '服务端旧昵称', id_photo_front: '/uploads/media/front-3486.jpg', id_photo_back: '/uploads/media/back-3486.jpg', id_verify_status: 'uploaded' },
    })
    fireEvent.click(view.getByTestId('upload-back'))
    await waitFor(() => expect(apiState.meCalls).toBeGreaterThan(callsAfterFront))
    await waitFor(() => expect(view.container.textContent).toContain('身份证照片已上传'))
    await waitFor(() => expect(leafIncludes(view.container, '发起人脸识别')).toBe(true))
    const text = view.container.textContent || ''
    const nicknamePreserved = view.container.querySelectorAll('input')[1].value === '用户正在编辑的昵称' ? 1 : 0
    const savedVisible = view.container.querySelector('[data-testid="edit-id-photo-saved"]') && text.includes('已保存') ? 1 : 0
    const refreshed = apiState.meCalls >= callsAfterFront + 1 && text.includes('待完成人脸识别') && nicknamePreserved && savedVisible ? 1 : 0
    const ctaAfterPair = leafIncludes(view.container, '发起人脸识别') && !text.includes('审核未通过') && !text.includes('重新发起') ? 1 : 0
    expect(nicknamePreserved).toBe(1)
    expect(savedVisible).toBe(1)

    emit(`EP3_CTA_AFTER_PAIR=${ctaAfterPair ? 1 : 0}`)
    emit(`EP4_UPLOAD_REFRESH=${refreshed}`)
    expect(ctaAfterPair).toBe(1)
    expect(refreshed).toBe(1)
  })

  it('rejected shows reject reason + CTA; pending_review is distinct and has no CTA/red title', async () => {
    // rejected + reason
    applyPlatform(true)
    apiState.meCalls = 0
    apiState.meHandler = () => ({
      code: 20000,
      data: { name: '张三', ...photos, id_verify_status: 'rejected', id_verify_reject_reason: REJECT_REASON },
    })
    let view = renderEditProfile()
    await waitFor(() => expect(view.container.textContent).toContain('审核未通过'))
    const rejText = view.container.textContent || ''
    const rejectedOk = rejText.includes('审核未通过') && rejText.includes(`驳回原因：${REJECT_REASON}`) && leafIncludes(view.container, '发起人脸识别') ? 1 : 0
    emit(`EP5_REJECT_REASON=${rejectedOk}`)
    expect(rejectedOk).toBe(1)
    cleanup()

    // pending_review
    applyPlatform(true)
    apiState.meCalls = 0
    apiState.meHandler = () => ({
      code: 20000,
      data: { name: '张三', ...photos, id_verify_status: 'pending_review' },
    })
    view = renderEditProfile()
    await waitFor(() => expect(view.container.textContent).toContain('实名认证待审核'))
    const pendText = view.container.textContent || ''
    const titleEl = Array.from(view.container.querySelectorAll('*'))
      .find((el) => el.children.length === 0 && (el.textContent || '').includes('实名认证待审核'))
    const titleColor = (titleEl?.style?.color || '').toLowerCase()
    const notRed = titleColor !== '#dc2626' && titleColor !== 'rgb(220, 38, 38)'
    const pendingOk = pendText.includes('待审核') && pendText.includes('审核中') &&
      !pendText.includes('审核未通过') && !pendText.includes('发起人脸识别') && !pendText.includes('重新发起') &&
      notRed ? 1 : 0
    emit(`EP6_PENDING_DISTINCT=${pendingOk}`)
    expect(pendingOk).toBe(1)
  })
})
