// #3160：证件照上传/删除与核身页取数失败的 render 级契约（R1–R8）。
//
// 断言（Accepted Plan Rev 1 / Decision Lock D1–D11）：
//   R1 立即上传失败必须展示服务端中文原因（不只通用「证件照上传失败」），不泄漏 ASCII 原文，
//      失败不得调用 onChange（假成功）。
//   R2 延迟上传（defer/会话）失败同一语义，且 uploadPending() 返回 null（父组件可感知失败）。
//   R3 第二证件上传在身份证正反面缺失时零请求 + 中文前置提示；两图齐备时必须真的发请求
//      （防「永久拦截」）。
//   R4 删除需二次确认；取消 → 零 DELETE 请求 + 照片仍在。
//   R5 删除失败 → 照片仍在、提示为中文、onChange/onClear/上传态都不变。
//   R6 删除成功 → 清除该槽失败态，保存不再被误阻断。
//   R4/R5/R6 各有一例 weapp 形态回放（`Taro.request` 的 `data` 是对象，不同于上传路径的
//   字符串）——Round 1 审计 Bug 1 的回归保护：删除成功不得被判失败（`readUploadJson`）。
//   为遵守 Acceptance Freeze，这些回放复用同一 describe 的既有 token，不新增合同行。
//   R7 weapp 取数失败 → 「加载失败，请稍后重试」+ 重试入口 + 两个出口控件，不渲染相机，
//      且不得出现「请先上传身份证」假提示；旧文案「加载失败，请重试」不再出现（#3486 F1 翻转）。
//   R8 H5 取数失败同上且不渲染采集组件；点重试并成功后采集组件出现（核心流程可继续）。
//
// 证据 token 走 process.stdout（page-smoke 的 setup.js 已静音 console.log）。
import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { render, fireEvent, waitFor, cleanup, act } from '@testing-library/react'
import { MemoryRouter } from 'react-router-dom'
import Taro from '@tarojs/taro'
import { dialog } from '../../src/platform'
import * as platformMock from '../../src/platform'
import IdPhotoUploader from '../../src/components/IdPhotoUploader'
import EditProfile from '../../src/pages-weapp/profile/edit/EditProfile'
import FaceVerify from '../../src/pages/FaceVerify'

// 平台层按 env.isMiniProgram 分流（与 src/platform/index.js 的条件导出同语义，
// 但可在测试内切换）：H5 走真实 browser.js，weapp 形态走 index.weapp。
vi.mock('../../src/platform', async () => {
  const browser = await import('../../src/platform/browser')
  const weapp = await import('../../src/platform/index.weapp')
  const state = { miniProgram: false }
  const env = { ...browser.env, apiBaseUrl: '/api' }
  Object.defineProperty(env, 'isMiniProgram', { get: () => state.miniProgram, configurable: true })
  return {
    ...browser,
    env,
    __envState: state,
    uploadFile: (...args) => (state.miniProgram ? weapp.uploadFile : browser.uploadFile)(...args),
  }
})

const emit = (token) => process.stdout.write(`${token}\n`)

const FATAL_RE = /TypeError|ReferenceError|is not a function|The above error occurred|Cannot read propert/i

const CJK_RE = /[\u3400-\u4dbf\u4e00-\u9fff]/
const hasCjk = (text) => CJK_RE.test(String(text || ''))
const hasLatinWord = (text) => /[A-Za-z]{3,}/.test(String(text || ''))

const makeFile = (name = 'front.jpg') => new File(['fake-image'], name, { type: 'image/jpeg' })

const jsonOk = (data = {}) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => ({ code: 20000, data, message: 'success' }),
})

const jsonBody = (status, body) => ({
  ok: status >= 200 && status < 300,
  status,
  headers: { get: () => 'application/json' },
  json: async () => body,
})

// 403 + 40902：后端「请先上传身份证正反面，再提交第二证件」（预生产实测形状）。
const SERVER_ID_PHOTO_MESSAGE = '请先上传身份证正反面，再提交第二证件'
const secondDocRejection = () => jsonBody(403, {
  code: 40902,
  message: SERVER_ID_PHOTO_MESSAGE,
  data: { reasons: ['no_id_photo'] },
})

const DELETE_FAILURE_MESSAGE = '同步用户资料失败，请稍后重试'

let alertSpy
let toastSpy
let fatals
let errorSpy

const startFatalWatch = () => {
  fatals = []
  errorSpy = vi.spyOn(console, 'error').mockImplementation((...args) => {
    const text = args.map((a) => (a && a.stack) || String(a)).join(' ')
    if (FATAL_RE.test(text)) fatals.push(text)
  })
}

const stopFatalWatch = () => {
  const count = fatals ? fatals.length : 0
  if (errorSpy) errorSpy.mockRestore()
  return count
}

beforeEach(() => {
  platformMock.__envState.miniProgram = false
  // jsdom 不实现 createObjectURL（defer 模式的本地预览走它）——补一个哑实现。
  if (typeof URL.createObjectURL !== 'function') {
    URL.createObjectURL = () => 'blob:preview'
  }
  alertSpy = vi.spyOn(dialog, 'alert').mockImplementation(() => {})
  toastSpy = vi.spyOn(dialog, 'toast').mockImplementation(() => {})
  startFatalWatch()
})

afterEach(() => {
  cleanup()
  stopFatalWatch()
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})

const renderInRouter = (element, initialEntries = ['/']) => render(
  <MemoryRouter initialEntries={initialEntries}>{element}</MemoryRouter>,
)

describe('R1 immediate upload error surfaces the server message', () => {
  it('shows the server reason, never the generic-only string, no ASCII leak, no false success', async () => {
    const fetchMock = vi.fn(async (input) => {
      const url = String(input)
      if (url.includes('/user/id-photo')) return secondDocRejection()
      return jsonOk({})
    })
    vi.stubGlobal('fetch', fetchMock)

    const onChange = vi.fn()
    const { container } = render(<IdPhotoUploader side="other" onChange={onChange} />)
    fireEvent.change(container.querySelector('input[type="file"]'), { target: { files: [makeFile('other.jpg')] } })

    await waitFor(() => expect(alertSpy).toHaveBeenCalled())

    const message = String(alertSpy.mock.calls.at(-1)[0] || '')
    const serverMsgPresent = message.includes(SERVER_ID_PHOTO_MESSAGE) ? 1 : 0
    // 负例：只显示通用兜底串 = 缺陷复现（修前行为）
    const genericOnly = serverMsgPresent === 1 ? 0 : 1
    const asciiLeak = hasLatinWord(message) ? 1 : 0
    const onChangeCalls = onChange.mock.calls.length

    emit(`UPLOAD_SERVER_MSG_PRESENT=${serverMsgPresent}`)
    emit(`UPLOAD_GENERIC_ONLY=${genericOnly}`)
    emit(`UPLOAD_ASCII_LEAK=${asciiLeak}`)
    emit(`UPLOAD_ONCHANGE_CALLS=${onChangeCalls}`)

    expect(serverMsgPresent).toBe(1)
    expect(genericOnly).toBe(0)
    expect(asciiLeak).toBe(0)
    expect(onChangeCalls).toBe(0)
  })
})

describe('R2 deferred upload error surfaces the server message', () => {
  it('carries the server reason for uploadPending() and reports failure to the parent', async () => {
    const fetchMock = vi.fn(async (input) => {
      const url = String(input)
      if (url.includes('/auth/registration-sessions/s-3160/id-photo')) return secondDocRejection()
      return jsonOk({})
    })
    vi.stubGlobal('fetch', fetchMock)

    const onChange = vi.fn()
    const ref = { current: null }
    const { container } = render(
      <IdPhotoUploader
        ref={ref}
        side="other"
        defer
        sessionUpload={{ sessionId: 's-3160' }}
        onChange={onChange}
      />,
    )
    fireEvent.change(container.querySelector('input[type="file"]'), { target: { files: [makeFile('other.jpg')] } })

    let returned = 'unset'
    await act(async () => {
      returned = await ref.current.uploadPending()
    })

    await waitFor(() => expect(alertSpy).toHaveBeenCalled())
    const message = String(alertSpy.mock.calls.at(-1)[0] || '')
    const serverMsgPresent = message.includes(SERVER_ID_PHOTO_MESSAGE) ? 1 : 0
    const genericOnly = serverMsgPresent === 1 ? 0 : 1
    const returnNull = returned === null ? 1 : 0

    emit(`DEFER_SERVER_MSG_PRESENT=${serverMsgPresent}`)
    emit(`DEFER_GENERIC_ONLY=${genericOnly}`)
    emit(`DEFER_RETURN_NULL=${returnNull}`)

    expect(serverMsgPresent).toBe(1)
    expect(genericOnly).toBe(0)
    expect(returnNull).toBe(1)
  })
})

describe('R3 second document gate requires front and back', () => {
  it('blocks the upload without a request when either side is missing, and allows it once both exist', async () => {
    const meWithoutPhotos = { code: 20000, data: { name: '张三', id_photo_other_type: 'teacher' } }
    const meWithPhotos = {
      code: 20000,
      data: { name: '张三', id_photo_other_type: 'teacher', id_photo_front: '/uploads/media/f.jpg', id_photo_back: '/uploads/media/b.jpg' },
    }

    const mount = async (mePayload) => {
      const uploadPosts = []
      const fetchMock = vi.fn(async (input, init) => {
        const url = String(input)
        if (url.includes('/users/me') && (!init || !init.method || init.method === 'GET')) {
          return jsonOk(mePayload.data)
        }
        if (url.includes('/user/id-photo')) {
          uploadPosts.push(init)
          return jsonOk({ url: '/uploads/media/other.jpg' })
        }
        return jsonOk({})
      })
      vi.stubGlobal('fetch', fetchMock)
      const view = renderInRouter(<EditProfile />)
      await waitFor(() => expect(fetchMock).toHaveBeenCalled())
      return { view, uploadPosts }
    }

    const sideOf = (init) => {
      try {
        return init?.body?.get?.('side') ?? ''
      } catch {
        return ''
      }
    }

    // A：正反面缺失 → 零请求 + 中文前置提示（不发请求）
    const a = await mount(meWithoutPhotos)
    // EditProfile 的 file input 顺序：front → back → other（无介绍信时）。
    const aInputs = a.view.container.querySelectorAll('input[type="file"]')
    fireEvent.change(aInputs[aInputs.length - 1], { target: { files: [makeFile('other.jpg')] } })
    await waitFor(() => expect(alertSpy).toHaveBeenCalled())

    const otherRequests = a.uploadPosts.filter((init) => {
      const side = sideOf(init)
      return side === 'other' || side === ''
    }).length
    const hintMessage = String(alertSpy.mock.calls.at(-1)[0] || '')
    const hintPresent = hintMessage.includes('请先上传身份证正反面') ? 1 : 0

    emit(`GATE_OTHER_REQUESTS=${otherRequests}`)
    emit(`GATE_HINT_PRESENT=${hintPresent}`)
    expect(otherRequests).toBe(0)
    expect(hintPresent).toBe(1)

    cleanup()

    // B：两图俱在 → 请求必须真的发出（防「永久拦截」）
    const b = await mount(meWithPhotos)
    const bInputs = b.view.container.querySelectorAll('input[type="file"]')
    fireEvent.change(bInputs[bInputs.length - 1], { target: { files: [makeFile('other.jpg')] } })
    await waitFor(() => expect(b.uploadPosts.length).toBeGreaterThan(0))
    const readyRequests = b.uploadPosts.length

    emit(`GATE_READY_REQUESTS=${readyRequests}`)
    expect(readyRequests).toBe(1)
  })
})

describe('R4 delete confirmation cancel keeps photo', () => {
  it('asks for confirmation and performs no DELETE and no state change when cancelled', async () => {
    const fetchMock = vi.fn(async () => jsonOk({}))
    vi.stubGlobal('fetch', fetchMock)
    const confirmSpy = vi.spyOn(dialog, 'confirm').mockResolvedValue(false)
    const onChange = vi.fn()

    const { container, getByText } = render(
      <IdPhotoUploader side="front" initialUrl="/uploads/media/front.jpg" onChange={onChange} />,
    )
    fireEvent.click(getByText('✕'))
    await waitFor(() => expect(confirmSpy).toHaveBeenCalled())

    const deleteRequests = fetchMock.mock.calls.filter(
      ([url, init]) => String(url).includes('/user/id-photo') && init && init.method === 'DELETE',
    ).length
    const photoKept = container.querySelector('img') ? 1 : 0

    emit(`CONFIRM_SHOWN=${confirmSpy.mock.calls.length > 0 ? 1 : 0}`)
    emit(`CANCEL_DELETE_REQUESTS=${deleteRequests}`)
    emit(`CANCEL_PHOTO_KEPT=${photoKept}`)

    expect(deleteRequests).toBe(0)
    expect(photoKept).toBe(1)
    expect(onChange).not.toHaveBeenCalled()
  })

  // Round 1 审计 Bug 1 回归：删除路径在 weapp 走 Taro.request，`data` 是**已解析对象**
  // （wx.request dataType=json），与上传路径的字符串形态不同。取消语义必须两端一致。
  it('weapp: cancelling the confirmation sends no DELETE request and keeps the photo', async () => {
    platformMock.__envState.miniProgram = true
    const requestSpy = vi.spyOn(Taro, 'request')
    const confirmSpy = vi.spyOn(dialog, 'confirm').mockResolvedValue(false)
    const onChange = vi.fn()

    const { container, getByText } = render(
      <IdPhotoUploader side="front" initialUrl="/uploads/media/front.jpg" onChange={onChange} />,
    )
    fireEvent.click(getByText('✕'))
    await waitFor(() => expect(confirmSpy).toHaveBeenCalled())

    const deleteRequests = requestSpy.mock.calls.filter(
      ([opts]) => opts && String(opts.method || '').toUpperCase() === 'DELETE',
    ).length

    expect(confirmSpy.mock.calls.length).toBeGreaterThan(0)
    expect(deleteRequests).toBe(0)
    expect(container.querySelector('img')).not.toBeNull()
    expect(onChange).not.toHaveBeenCalled()
  })
})

describe('R5 delete failure keeps photo and state', () => {
  it('keeps the photo, shows a readable Chinese reason and never mutates local state on failure', async () => {
    const fetchMock = vi.fn(async (input, init) => {
      const url = String(input)
      if (url.includes('/user/id-photo') && init && init.method === 'DELETE') {
        return jsonBody(500, { code: 50000, message: DELETE_FAILURE_MESSAGE })
      }
      return jsonOk({})
    })
    vi.stubGlobal('fetch', fetchMock)
    vi.spyOn(dialog, 'confirm').mockResolvedValue(true)

    const onChange = vi.fn()
    const onClear = vi.fn()
    const onUploadStateChange = vi.fn()

    const { container, getByText } = render(
      <IdPhotoUploader
        side="front"
        initialUrl="/uploads/media/front.jpg"
        onChange={onChange}
        onClear={onClear}
        onUploadStateChange={onUploadStateChange}
      />,
    )
    fireEvent.click(getByText('✕'))
    await waitFor(() => expect(alertSpy).toHaveBeenCalled())

    const message = String(alertSpy.mock.calls.at(-1)[0] || '')
    const photoKept = container.querySelector('img') ? 1 : 0
    const msgZh = hasCjk(message) && (message.includes(DELETE_FAILURE_MESSAGE) || message.includes('删除失败'))
      ? 1
      : 0
    const stateUnchanged = onChange.mock.calls.length === 0
      && onClear.mock.calls.length === 0
      && onUploadStateChange.mock.calls.length === 0
      ? 1
      : 0

    emit(`FAIL_DELETE_PHOTO_KEPT=${photoKept}`)
    emit(`FAIL_DELETE_MSG_ZH=${msgZh}`)
    emit(`FAIL_DELETE_STATE_UNCHANGED=${stateUnchanged}`)

    expect(photoKept).toBe(1)
    expect(msgZh).toBe(1)
    expect(stateUnchanged).toBe(1)
  })

  // Round 1 审计 Bug 1：weapp 删除失败的 `data` 是对象——必须仍保留照片、且透出服务端中文原因。
  it('weapp: an object-shaped failure keeps the photo and surfaces the server reason', async () => {
    platformMock.__envState.miniProgram = true
    vi.spyOn(Taro, 'request').mockResolvedValue({
      statusCode: 500,
      data: { code: 50000, message: DELETE_FAILURE_MESSAGE },
    })
    vi.spyOn(dialog, 'confirm').mockResolvedValue(true)

    const onChange = vi.fn()
    const onClear = vi.fn()
    const onUploadStateChange = vi.fn()

    const { container, getByText } = render(
      <IdPhotoUploader
        side="front"
        initialUrl="/uploads/media/front.jpg"
        onChange={onChange}
        onClear={onClear}
        onUploadStateChange={onUploadStateChange}
      />,
    )
    fireEvent.click(getByText('✕'))
    await waitFor(() => expect(toastSpy).toHaveBeenCalled())

    const message = String(toastSpy.mock.calls.at(-1)[0] || '')
    expect(message).toContain(DELETE_FAILURE_MESSAGE)
    expect(container.querySelector('img')).not.toBeNull()
    expect(onChange).not.toHaveBeenCalled()
    expect(onClear).not.toHaveBeenCalled()
    expect(onUploadStateChange.mock.calls.some(([state]) => state === 'done')).toBe(false)
  })
})

describe('R6 delete success clears the upload failure state', () => {
  it('unblocks save after a failed upload is followed by a successful delete', async () => {
    const fetchMock = vi.fn(async (input, init) => {
      const url = String(input)
      if (url.includes('/user/id-photo') && init && init.method === 'POST') return secondDocRejection()
      if (url.includes('/user/id-photo') && init && init.method === 'DELETE') return jsonOk({})
      if (url.includes('/users/me') && init && init.method === 'PUT') return jsonOk({})
      return jsonOk({ name: '张三', id_photo_front: '/uploads/media/front.jpg' })
    })
    vi.stubGlobal('fetch', fetchMock)
    vi.spyOn(dialog, 'confirm').mockResolvedValue(true)

    const { container, getByText } = renderInRouter(<EditProfile />)
    await waitFor(() => expect(fetchMock).toHaveBeenCalled())

    // 先制造该槽的失败态（上传 403/40902）
    const inputs = container.querySelectorAll('input[type="file"]')
    fireEvent.change(inputs[0], { target: { files: [makeFile('front.jpg')] } })
    await waitFor(() => expect(alertSpy).toHaveBeenCalled())

    // 失败态在保存时被阻断（前置基线，证明断言有鉴别力）
    fireEvent.click(getByText('保存'))
    await waitFor(() => {
      expect(toastSpy.mock.calls.some(([msg]) => String(msg).includes('证件照上传未成功'))).toBe(true)
    })
    const blockedBefore = toastSpy.mock.calls.filter(([msg]) => String(msg).includes('证件照上传未成功')).length

    // 确认删除成功 → 该槽失败态清除
    fireEvent.click(getByText('✕'))
    await waitFor(() => {
      const deletes = fetchMock.mock.calls.filter(
        ([url, init]) => String(url).includes('/user/id-photo') && init && init.method === 'DELETE',
      )
      expect(deletes.length).toBe(1)
    })
    const deleteRequests = fetchMock.mock.calls.filter(
      ([url, init]) => String(url).includes('/user/id-photo') && init && init.method === 'DELETE',
    ).length

    await waitFor(() => expect(container.querySelector('img')).toBeNull())

    fireEvent.click(getByText('保存'))
    await waitFor(() => {
      expect(toastSpy.mock.calls.some(([msg]) => String(msg).includes('保存成功'))).toBe(true)
    })
    // 第二次保存后不得再出现新的阻断提示（计数不变即「失败态已清除」）
    const blockedAfter = toastSpy.mock.calls.filter(([msg]) => String(msg).includes('证件照上传未成功')).length
    const clearsFailure = blockedBefore === 1 && blockedAfter === blockedBefore ? 1 : 0
    const saveNotBlocked = toastSpy.mock.calls.some(([msg]) => String(msg).includes('保存成功')) ? 1 : 0

    emit(`OK_DELETE_REQUESTS=${deleteRequests}`)
    emit(`OK_DELETE_CLEARS_FAILURE=${clearsFailure}`)
    emit(`OK_DELETE_SAVE_NOT_BLOCKED=${saveNotBlocked}`)

    expect(deleteRequests).toBe(1)
    expect(clearsFailure).toBe(1)
    expect(saveNotBlocked).toBe(1)
  })

  // Round 1 审计 Bug 1 的核心回归：weapp 的 Taro.request 成功响应 `data` 是对象，
  // 修前 `JSON.parse(<object>)` 抛错 → 恒判失败（照片永不消失）。此处必须清空并报 done。
  it('weapp: a successful object-shaped DELETE clears the photo and reports done', async () => {
    platformMock.__envState.miniProgram = true
    const requestSpy = vi.spyOn(Taro, 'request').mockResolvedValue({
      statusCode: 200,
      data: { code: 20000, message: 'success' },
    })
    vi.spyOn(dialog, 'confirm').mockResolvedValue(true)

    const onChange = vi.fn()
    const onClear = vi.fn()
    const onUploadStateChange = vi.fn()

    const { container, getByText } = render(
      <IdPhotoUploader
        side="front"
        initialUrl="/uploads/media/front.jpg"
        onChange={onChange}
        onClear={onClear}
        onUploadStateChange={onUploadStateChange}
      />,
    )
    fireEvent.click(getByText('✕'))

    await waitFor(() => expect(requestSpy).toHaveBeenCalled())
    await waitFor(() => expect(container.querySelector('img')).toBeNull())

    expect(toastSpy).not.toHaveBeenCalled()
    expect(onChange).toHaveBeenCalledWith('')
    expect(onClear).toHaveBeenCalledTimes(1)
    expect(onUploadStateChange.mock.calls.at(-1)[0]).toBe('done')
  })
})

describe('R7 face verify weapp state load failure', () => {
  it('shows the retry state, keeps both exits and never renders the camera or the fake hint', async () => {
    platformMock.__envState.miniProgram = true
    window.localStorage.clear()
    window.localStorage.setItem('token', 'smoke.token')
    window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
    vi.spyOn(Taro, 'getSystemInfoSync').mockReturnValue({ windowWidth: 375, windowHeight: 667, statusBarHeight: 20, platform: 'devtools' })
    vi.spyOn(Taro, 'getCurrentPages').mockReturnValue([{}, {}])

    vi.stubGlobal('fetch', vi.fn(async (input) => {
      const url = String(input)
      if (url.includes('/users/me')) return jsonBody(500, { code: 50000, message: 'internal error' })
      if (url.includes('/config')) return jsonOk({ face_verify: { auto_enabled: false } })
      return jsonOk({})
    }))

    const { container } = renderInRouter(<FaceVerify />, ['/face-verify'])
    await waitFor(() => expect(container.textContent).toContain('加载失败，请稍后重试'))

    const text = container.textContent || ''
    const failMsgPresent = text.includes('加载失败，请稍后重试') ? 1 : 0
    const oldMsgAbsent = text.includes('加载失败，请重试') ? 0 : 1
    const fakeHint = text.includes('请先上传身份证') ? 1 : 0
    const retryEntry = container.querySelector('[data-testid="face-verify-retry"]') ? 1 : 0
    const exitControls = [
      container.querySelector('[data-testid="face-verify-exit-back"]'),
      container.querySelector('[data-testid="face-verify-exit-profile"]'),
    ].filter(Boolean).length
    const cameraRendered = container.querySelector('[data-testid="face-verify-manual-channel"]') ? 1 : 0
    const renderFatal = stopFatalWatch() > 0 ? 1 : 0

    emit(`WEAPP_FAIL_MSG_PRESENT=${failMsgPresent}`)
    emit(`WEAPP_OLD_MSG_ABSENT=${oldMsgAbsent}`)
    emit(`WEAPP_FAKE_HINT=${fakeHint}`)
    emit(`WEAPP_RETRY_ENTRY=${retryEntry}`)
    emit(`WEAPP_EXIT_CONTROLS=${exitControls}`)
    emit(`WEAPP_CAMERA_RENDERED=${cameraRendered}`)
    emit(`WEAPP_RENDER_FATAL=${renderFatal}`)

    expect(failMsgPresent).toBe(1)
    expect(oldMsgAbsent).toBe(1)
    expect(fakeHint).toBe(0)
    expect(retryEntry).toBe(1)
    expect(exitControls).toBe(2)
    expect(cameraRendered).toBe(0)
    expect(renderFatal).toBe(0)
  })
})

describe('R8 face verify h5 state load failure and retry', () => {
  it('hides the capture entry while unknown and restores it after a successful retry', async () => {
    window.localStorage.clear()
    window.localStorage.setItem('token', 'smoke.token')
    window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))

    let meCalls = 0
    vi.stubGlobal('fetch', vi.fn(async (input) => {
      const url = String(input)
      if (url.includes('/users/me')) {
        meCalls += 1
        if (meCalls === 1) return jsonBody(500, { code: 50000, message: 'internal error' })
        return jsonOk({ id_verify_status: 'none', id_photo_front: '/uploads/media/f.jpg' })
      }
      if (url.includes('/config')) return jsonOk({ face_verify: { auto_enabled: false } })
      return jsonOk({})
    }))

    const { container, getByTestId } = renderInRouter(<FaceVerify />, ['/face-verify'])
    await waitFor(() => expect(container.textContent).toContain('加载失败，请稍后重试'))

    const initialText = container.textContent || ''
    const failMsgPresent = initialText.includes('加载失败，请稍后重试') ? 1 : 0
    const oldMsgAbsent = initialText.includes('加载失败，请重试') ? 0 : 1
    const fakeHint = initialText.includes('请先上传身份证') ? 1 : 0
    const captureRenderedBeforeRetry = initialText.includes('自拍照片（必选）') ? 1 : 0

    fireEvent.click(getByTestId('face-verify-retry'))
    await waitFor(() => expect(container.textContent).toContain('自拍照片（必选）'))
    const retryRecovers = (container.textContent || '').includes('自拍照片（必选）') ? 1 : 0
    const renderFatal = stopFatalWatch() > 0 ? 1 : 0

    emit(`H5_FAIL_MSG_PRESENT=${failMsgPresent}`)
    emit(`H5_OLD_MSG_ABSENT=${oldMsgAbsent}`)
    emit(`H5_FAKE_HINT=${fakeHint}`)
    emit(`H5_RETRY_RECOVERS=${retryRecovers}`)
    emit(`H5_CAPTURE_RENDERED=${captureRenderedBeforeRetry}`)
    emit(`H5_RENDER_FATAL=${renderFatal}`)

    expect(failMsgPresent).toBe(1)
    expect(oldMsgAbsent).toBe(1)
    expect(fakeHint).toBe(0)
    expect(retryRecovers).toBe(1)
    expect(captureRenderedBeforeRetry).toBe(0)
    expect(renderFatal).toBe(0)
  })
})
