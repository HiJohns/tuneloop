// #3164 R6（Rev 3 / Bug 2）：weapp 取图来源对等 —— 相册 + 拍照都必须可达。
//
// 为什么单独一个 spec 文件：`env.isMiniProgram` 在 `src/platform/browser.js` 于
// **模块加载时**求值（`window.__wxjs_environment === 'miniprogram'`），同文件内的
// H5 用例（agreement-3164.test.jsx）已把 `env` 固化为 H5，无法在同一模块注册表里
// 再得到 weapp 分支。这里先设环境标志 → `vi.resetModules()` → 动态 import。
//
// 断言（可证伪）：
//   * 点击 `agreement-sign-choose`（图像入口）→ `Taro.chooseImage` 被真实调用，
//     且 `sourceType` 同时包含 `album` 与 `camera`（旧实现只用 `chooseMessageFile`
//     只列会话文件 → 相册/拍照不可达，两项都会判 0）；
//   * `agreement-sign-choose-pdf`（PDF 入口）仍走 `chooseMessageFile` 且限定 pdf。
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, screen, fireEvent, waitFor, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { installFetchMock } from './mock-platform'

const emit = (token) => process.stdout.write(`${token}\n`)
const bit = (v) => (v ? '1' : '0')

const jsonResp = (payload) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => payload,
  text: async () => JSON.stringify(payload),
  clone() { return this },
})

const agreementPayload = {
  code: 20000,
  data: {
    order_id: 'order-1',
    order_no: 'YL20261207-001',
    required: true,
    status: 'not_uploaded',
    deposit_tier: 'reduced',
    deposit_tier_label: '差额押金',
    can_pay: false,
    message: '请先签署担保协议：在订单详情下载协议，担保人签字后上传扫描件',
    agreement: { status: 'not_uploaded', upload_count: 0 },
  },
}

afterEach(() => {
  cleanup()
  delete window.__wxjs_environment
})

describe('#3164 weapp 取图来源（Rev 3）', () => {
  it('图像入口 → chooseImage 且 sourceType 含 album + camera；PDF 入口 → chooseMessageFile', async () => {
    window.__wxjs_environment = 'miniprogram'
    vi.resetModules()

    const taro = (await import('@tarojs/taro')).default
    const chooseImage = vi.spyOn(taro, 'chooseImage').mockResolvedValue({
      tempFiles: [{ path: 'wxfile://tmp-agreement.jpg', size: 2048 }],
    })
    // taro-stub 未声明 chooseMessageFile：直接挂上可观测实现（不修改 stub 文件本身）。
    const chooseMessageFile = vi.fn(async () => ({
      tempFiles: [{ path: 'wxfile://tmp-agreement.pdf', name: 'signed.pdf', size: 4096 }],
    }))
    taro.chooseMessageFile = chooseMessageFile

    const baseFetch = installFetchMock()
    vi.stubGlobal('fetch', vi.fn(async (input, init) => {
      const url = String(input)
      if (url.includes('/agreement')) return jsonResp(agreementPayload)
      return baseFetch(input, init)
    }))

    const { default: AgreementSign } = await import('../../src/pages/AgreementSign')
    render(
      <MemoryRouter initialEntries={['/agreement-sign?order_id=order-1']}>
        <Routes>
          <Route path="/agreement-sign" element={<AgreementSign />} />
        </Routes>
      </MemoryRouter>
    )

    const imageEntry = await waitFor(() => screen.getByTestId('agreement-sign-choose'), { timeout: 20000 })
    expect(screen.getByTestId('agreement-sign-choose-pdf')).toBeTruthy()

    fireEvent.click(imageEntry)
    await waitFor(() => expect(chooseImage).toHaveBeenCalled())
    const args = chooseImage.mock.calls[0][0] || {}
    const sourceType = args.sourceType || []
    emit(`R6_WEAPP_PICKER_ALBUM=${bit(sourceType.includes('album'))}`)
    emit(`R6_WEAPP_PICKER_CAMERA=${bit(sourceType.includes('camera'))}`)
    expect(sourceType).toContain('album')
    expect(sourceType).toContain('camera')
    // 选中后进入待提交态（控件仍然可见）。
    await waitFor(() => expect(screen.getByTestId('agreement-sign-upload')).toBeTruthy())

    fireEvent.click(screen.getByTestId('agreement-sign-choose-pdf'))
    await waitFor(() => expect(chooseMessageFile).toHaveBeenCalled())
    expect(chooseMessageFile.mock.calls[0][0]?.extension).toEqual(['pdf'])

    chooseImage.mockRestore()
  })
})
