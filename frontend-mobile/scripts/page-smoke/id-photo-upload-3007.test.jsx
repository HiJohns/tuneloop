// #3007：证件照 / 人脸素材上传链路「失败必须显式」+「保存不得假成功」的 render 级契约。
//
// 断言（Accepted Plan Rev 1 R1/R2/R3）：
//   R1 IdPhotoUploader：选图后必须真的发起上传（uploadFile → POST /user/id-photo）；
//      上传失败不得把失败吞成 skip（不调用 onChange），且必须出现中文可读原因；
//      weapp chooseImage 失败不得走空 catch（必须中文提示可重试）。
//   R2 FaceCaptureUploader：chooseMedia 失败（照片/视频两路）必须中文提示，静默次数为 0；
//      chooseMedia 成功时预览必须出现（不是「选了没反应」）。
//   R3 EditProfile：已选图但上传未成功时，点「保存」必须被阻断并给出中文原因，
//      不得发出 PUT /users/me，不得出现「保存成功」。
//
// 证据 token 走 process.stdout（page-smoke 的 setup.js 已静音 console.log）。
import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { render, fireEvent, waitFor, cleanup } from '@testing-library/react'
import { MemoryRouter } from 'react-router-dom'
import Taro from '@tarojs/taro'
import { dialog, env } from '../../src/platform'
import IdPhotoUploader from '../../src/components/IdPhotoUploader'
import FaceCaptureUploader from '../../src/components/FaceCaptureUploader'
import EditProfile from '../../src/pages-weapp/profile/edit/EditProfile'
import { resetIdPhotoUploadStore } from '../../src/utils/idPhotoUploadStore'

const emit = (token) => process.stdout.write(`${token}\n`)

const jsonFailure = (status = 500, code = 50015) => ({
  ok: false,
  status,
  headers: { get: () => 'application/json' },
  json: async () => ({ code, message: 'internal error' }),
})

const makeFile = (name = 'front.jpg') => new File(['fake-image'], name, { type: 'image/jpeg' })

let originalMiniProgram
let toastSpy
let alertSpy

beforeEach(() => {
  originalMiniProgram = env.isMiniProgram
  toastSpy = vi.spyOn(dialog, 'toast').mockImplementation(() => {})
  alertSpy = vi.spyOn(dialog, 'alert').mockImplementation(() => {})
})

afterEach(() => {
  cleanup()
  env.isMiniProgram = originalMiniProgram
  vi.restoreAllMocks()
})

describe('IdPhotoUploader', () => {
  it('issues the upload after a file is picked and never reports success on failure', async () => {
    const fetchMock = vi.fn(async (input) => {
      const url = String(input)
      if (url.includes('/user/id-photo')) return jsonFailure()
      return { ok: true, status: 200, json: async () => ({ code: 20000, data: {} }) }
    })
    vi.stubGlobal('fetch', fetchMock)

    const onChange = vi.fn()
    const { container } = render(<IdPhotoUploader side="front" onChange={onChange} />)

    const input = container.querySelector('input[type="file"]')
    expect(input).toBeTruthy()
    fireEvent.change(input, { target: { files: [makeFile()] } })

    await waitFor(() => {
      const posts = fetchMock.mock.calls.filter(
        ([url, init]) => String(url).includes('/user/id-photo') && init && init.method === 'POST',
      )
      expect(posts.length).toBeGreaterThan(0)
    })

    const uploadCalls = fetchMock.mock.calls.filter(
      ([url, init]) => String(url).includes('/user/id-photo') && init && init.method === 'POST',
    )
    const uploadCalled = uploadCalls.length > 0 ? 1 : 0
    emit(`UPLOAD_CALLED=${uploadCalled}`)
    expect(uploadCalled).toBe(1)

    await waitFor(() => expect(alertSpy).toHaveBeenCalled())
    const reason = String(alertSpy.mock.calls.at(-1)[0] || '')
    emit(`FAILURE_REASON_ZH=${/[\u4e00-\u9fa5]/.test(reason) ? 1 : 0}`)
    // #3160 F1（语义变更，翻转旧断言）：夹具 `50015` + ASCII message 命中 `ERROR_CODE_MAP`
    // → 必须给码表文案「身份服务配置异常…」；修前的通用兜底串不得再复现（旧断言编码的
    // 正是修前缺陷产物「任何失败都只提示证件照上传失败」）。
    const genericFallback = reason === '证件照上传失败，请检查网络后重试'
    emit(`UPLOAD_MAPPED_MSG=${reason.includes('身份服务配置异常') ? 1 : 0}`)
    emit(`UPLOAD_GENERIC_FALLBACK=${genericFallback ? 1 : 0}`)
    expect(reason).toContain('身份服务配置异常')
    expect(reason).not.toBe('证件照上传失败，请检查网络后重试')

    const onChangeOnFail = onChange.mock.calls.length > 0 ? 1 : 0
    emit(`ONCHANGE_ON_FAIL=${onChangeOnFail}`)
    expect(onChangeOnFail).toBe(0)
  })

  it('surfaces a readable toast when weapp chooseImage fails (no empty catch)', async () => {
    env.isMiniProgram = true
    const chooseSpy = vi.spyOn(Taro, 'chooseImage').mockRejectedValue({ errMsg: 'chooseImage:fail cancel' })
    const onChange = vi.fn()
    const { getByText } = render(<IdPhotoUploader side="front" onChange={onChange} />)

    fireEvent.click(getByText('点击上传'))

    await waitFor(() => expect(chooseSpy).toHaveBeenCalled())
    await waitFor(() => expect(toastSpy).toHaveBeenCalled())

    const chooseFailToast = toastSpy.mock.calls.some(([msg]) => /[\u4e00-\u9fa5]/.test(String(msg)))
      ? 1
      : 0
    emit(`CHOOSE_FAIL_TOAST=${chooseFailToast}`)
    expect(chooseFailToast).toBe(1)
    expect(onChange).not.toHaveBeenCalled()
  })
})

describe('FaceCapture', () => {
  it('shows a readable toast for both image and video choose failures and previews on success', async () => {
    env.isMiniProgram = true
    const chooseSpy = vi.spyOn(Taro, 'chooseMedia')
    chooseSpy.mockRejectedValueOnce({ errMsg: 'chooseMedia:fail auth deny' })
    chooseSpy.mockRejectedValueOnce({ errMsg: 'chooseMedia:fail cancel' })

    const { getByText, container } = render(<FaceCaptureUploader initialStatus="uploaded" />)

    fireEvent.click(getByText('自拍照片（必选）'))
    await waitFor(() => expect(chooseSpy).toHaveBeenCalledTimes(1))
    fireEvent.click(getByText('动态视频（可选）'))
    await waitFor(() => expect(chooseSpy).toHaveBeenCalledTimes(2))
    await waitFor(() => expect(toastSpy.mock.calls.length).toBeGreaterThanOrEqual(2))

    const failurePicks = 2
    const readableToasts = toastSpy.mock.calls
      .filter(([msg]) => /[\u4e00-\u9fa5]/.test(String(msg)))
      .length
    const chooseToast = readableToasts >= failurePicks ? 1 : 0
    const silentCatch = readableToasts < failurePicks ? 1 : 0
    emit(`FACE_CHOOSE_TOAST=${chooseToast}`)
    emit(`FACE_SILENT_CATCH=${silentCatch}`)
    expect(chooseToast).toBe(1)
    expect(silentCatch).toBe(0)

    // chooseMedia 成功 → 预览图必须出现（选图不再「无反应」）。
    chooseSpy.mockResolvedValueOnce({
      tempFiles: [{ tempFilePath: '/tmp/face-3007.png', thumbTempFilePath: '/tmp/face-3007.png' }],
    })
    fireEvent.click(getByText('自拍照片（必选）'))
    await waitFor(() => {
      const img = container.querySelector('img[src="/tmp/face-3007.png"]')
      expect(img).toBeTruthy()
    })
    emit('FACE_PICK_PREVIEW=1')
  })
})

describe('EditProfile', () => {
  // #3531: 上传聚合态提升为模块级 store，用例间必须清理，避免失败态泄漏到后续用例。
  beforeEach(() => resetIdPhotoUploadStore())
  afterEach(() => resetIdPhotoUploadStore())

  const renderProfile = () => render(
    <MemoryRouter>
      <EditProfile />
    </MemoryRouter>,
  )

  it('blocks save with a readable reason when a selected id photo never uploaded', async () => {
    const baseFetch = global.fetch
    const fetchMock = vi.fn(async (input, init) => {
      const url = String(input)
      if (url.includes('/user/id-photo')) return jsonFailure()
      return baseFetch(input, init)
    })
    vi.stubGlobal('fetch', fetchMock)

    const { container, getByText } = renderProfile()
    await waitFor(() => expect(fetchMock).toHaveBeenCalled())

    // 第一个 file input = 身份证正面槽（EditProfile 顺序：front → back → other）。
    const fileInputs = container.querySelectorAll('input[type="file"]')
    expect(fileInputs.length).toBeGreaterThan(0)
    fireEvent.change(fileInputs[0], { target: { files: [makeFile()] } })

    await waitFor(() => expect(alertSpy).toHaveBeenCalled())

    fireEvent.click(getByText('保存'))

    await waitFor(() => {
      const blocked = toastSpy.mock.calls.some(([msg]) => String(msg).includes('证件照上传未成功'))
      expect(blocked).toBe(true)
    })

    const putCalls = fetchMock.mock.calls.filter(
      ([url, init]) => String(url).includes('/users/me') && init && init.method === 'PUT',
    )
    const falseSuccess = toastSpy.mock.calls.some(([msg]) => String(msg).includes('保存成功'))
    const saveBlocked = putCalls.length === 0 && falseSuccess === false ? 1 : 0

    emit(`SAVE_BLOCKED_ON_UPLOAD_FAIL=${saveBlocked}`)
    emit(`FALSE_SUCCESS_TOAST=${falseSuccess ? 1 : 0}`)
    expect(saveBlocked).toBe(1)
    expect(falseSuccess).toBe(false)
    // 中文可读原因（不是空白/英文堆栈）
    const blockMessage = toastSpy.mock.calls
      .map(([msg]) => String(msg))
      .find((msg) => msg.includes('证件照上传未成功'))
    expect(blockMessage).toMatch(/身份证正面|证件照/)
  })

  it('still saves normally when no id photo upload failed', async () => {
    const baseFetch = global.fetch
    const fetchMock = vi.fn(async (input, init) => {
      const url = String(input)
      if (url.includes('/users/me') && init && init.method === 'PUT') {
        return { ok: true, status: 200, json: async () => ({ code: 20000, data: {} }) }
      }
      return baseFetch(input, init)
    })
    vi.stubGlobal('fetch', fetchMock)

    const { getByText } = renderProfile()
    await waitFor(() => expect(fetchMock).toHaveBeenCalled())

    fireEvent.click(getByText('保存'))
    await waitFor(() => expect(toastSpy.mock.calls.some(([msg]) => String(msg).includes('保存成功'))).toBe(true))
    emit('NORMAL_SAVE_OK=1')
    expect(true).toBe(true)
  })
})
