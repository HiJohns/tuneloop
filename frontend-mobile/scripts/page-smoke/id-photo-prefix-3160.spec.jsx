// #3160 R9：红绿负例——修前「只显示通用串」必须可复现为红，修后为绿。
//
// 本文件是 `.spec.jsx`（不在 `npm run smoke` 的 `*.test.jsx` 收集范围内），
// 只由 `scripts/verify-3160.sh r9` 经 `vitest.prefix3160.config.js` 显式运行：
// runner 先用
//   git show <fix_commit>^:frontend-mobile/src/components/IdPhotoUploader.jsx
// 生成 `src/components/IdPhotoUploaderPrefix.jsx`（修前副本），跑完即删除。
//
// 同一 403+40902 夹具分别打给副本与现源码：副本必须只给出通用兜底串，
// 现源码必须含服务端原文，两者结论不同才算红绿成立。
import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { render, fireEvent, waitFor, cleanup } from '@testing-library/react'
import { dialog } from '../../src/platform'
import IdPhotoUploader from '../../src/components/IdPhotoUploader'
import IdPhotoUploaderPrefix from '../../src/components/IdPhotoUploaderPrefix'

const emit = (token) => process.stdout.write(`${token}\n`)

const SERVER_MESSAGE = '请先上传身份证正反面，再提交第二证件'

const rejection = () => ({
  ok: false,
  status: 403,
  headers: { get: () => 'application/json' },
  json: async () => ({ code: 40902, message: SERVER_MESSAGE, data: { reasons: ['no_id_photo'] } }),
})

const makeFile = () => new File(['fake-image'], 'other.jpg', { type: 'image/jpeg' })

let alertSpy

beforeEach(() => {
  alertSpy = vi.spyOn(dialog, 'alert').mockImplementation(() => {})
  vi.stubGlobal('fetch', vi.fn(async () => rejection()))
})

afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})

const pickAndWait = async (Component) => {
  const { container } = render(<Component side="other" />)
  fireEvent.change(container.querySelector('input[type="file"]'), { target: { files: [makeFile()] } })
  await waitFor(() => expect(alertSpy).toHaveBeenCalled())
  const message = String(alertSpy.mock.calls.at(-1)[0] || '')
  alertSpy.mockClear()
  cleanup()
  return message
}

describe('R9 red-green: pre-fix copy is generic-only, current source carries the server reason', () => {
  it('fails on the pre-fix copy and passes on the current source for the same 403/40902 fixture', async () => {
    const prefixMessage = await pickAndWait(IdPhotoUploaderPrefix)
    const postfixMessage = await pickAndWait(IdPhotoUploader)

    // 修前副本：只出现通用兜底串（服务端原文缺失）
    const prefixGenericOnly = prefixMessage.includes(SERVER_MESSAGE) ? 0 : 1
    // 副本测试确实执行到断言（消息非空且为中文兜底）
    const prefixSpecRan = prefixMessage.length > 0 && /[\u3400-\u4dbf\u4e00-\u9fff]/.test(prefixMessage) ? 1 : 0
    const postfixServerMsg = postfixMessage.includes(SERVER_MESSAGE) ? 1 : 0
    const redGreenDiffers = prefixMessage !== postfixMessage && postfixServerMsg === 1 && prefixGenericOnly === 1 ? 1 : 0

    emit(`PREFIX_GENERIC_ONLY=${prefixGenericOnly}`)
    emit(`PREFIX_SPEC_RAN=${prefixSpecRan}`)
    emit(`POSTFIX_SERVER_MSG=${postfixServerMsg}`)
    emit(`REDGREEN_DIFFERS=${redGreenDiffers}`)

    expect(prefixGenericOnly).toBe(1)
    expect(prefixSpecRan).toBe(1)
    expect(postfixServerMsg).toBe(1)
    expect(redGreenDiffers).toBe(1)
  })
})
