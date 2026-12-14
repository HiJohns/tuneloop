// #3428 R7：weapp 取图来源对等 —— 相册 + 拍照 + PDF 都必须可达。
//
// 为什么单独一个 spec 文件：`env.isMiniProgram` 在 `src/platform/browser.js` 于
// **模块加载时**求值（`window.__wxjs_environment === 'miniprogram'`），同一模块
// 注册表里无法再得到 weapp 分支。这里先设环境标志 → `vi.resetModules()` → 动态 import。
//
// 断言（可证伪）：
//   * 点击图像入口 → `Taro.chooseImage` 被真实调用，且 `sourceType` 同时包含
//     `album` 与 `camera`（改回只用 `chooseMessageFile` → 两项都会判 0）；
//   * PDF 入口仍走 `chooseMessageFile` 且限定 `pdf`；
//   * 上传经 `Taro.uploadFile`（weapp 原生），成功后状态切「待审核」。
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
    order_no: 'YL20261213-001',
    required: true,
    status: 'not_uploaded',
    deposit_tier: 'reduced',
    message: '请先上传担保协议签字件（可拍照或从相册选择）',
    agreement: { status: 'not_uploaded', upload_count: 0 },
  },
}

afterEach(() => {
  cleanup()
  delete window.__wxjs_environment
  vi.restoreAllMocks()
})

describe('#3428 weapp 取图来源', () => {
  it('图像入口 → chooseImage(album+camera)；PDF 入口 → chooseMessageFile(pdf)；上传 → 待审核', async () => {
    window.__wxjs_environment = 'miniprogram'
    vi.resetModules()

    const taro = (await import('@tarojs/taro')).default
    const chooseImage = vi.spyOn(taro, 'chooseImage').mockResolvedValue({
      tempFiles: [{ path: 'wxfile://tmp-agreement.jpg', size: 2048 }],
    })
    // taro-stub 未声明 chooseMessageFile：直接挂可观测实现。
    const chooseMessageFile = vi.fn(async () => ({
      tempFiles: [{ path: 'wxfile://tmp-agreement.pdf', name: 'signed.pdf', size: 4096 }],
    }))
    taro.chooseMessageFile = chooseMessageFile
    vi.spyOn(window, 'alert').mockImplementation(() => {})

    // 上传走页面里的 `platform.uploadFile`。vitest 的 jsdom 环境解析到
    // platform/browser.js（weapp 构建解析到 index.weapp.js），两条实现都发
    // `POST /agreement/signed`（fetch 或 Taro.uploadFile）——这里以 fetch 观测。
    const uploads = []
    const baseFetch = installFetchMock()
    vi.stubGlobal('fetch', vi.fn(async (input, init) => {
      const url = String(input)
      if (url.includes('/agreement/signed')) {
        uploads.push({ url, method: (init && init.method) || 'GET', body: init && init.body })
        return jsonResp({ code: 20000, data: { status: 'pending_review', message: '扫描件已提交，等待员工审核' } })
      }
      if (url.includes('/agreement')) return jsonResp(agreementPayload)
      return baseFetch(input, init)
    }))

    const { default: AgreementSign } = await import('../../src/pages/AgreementSign')
    render(
      <MemoryRouter initialEntries={['/agreement-sign?order_id=order-1']}>
        <Routes>
          <Route path="/agreement-sign" element={<AgreementSign />} />
        </Routes>
      </MemoryRouter>,
    )

    const imageEntry = await waitFor(() => screen.getByTestId('agreement-sign-choose'), { timeout: 20000 })
    expect(screen.getByTestId('agreement-sign-choose-pdf')).toBeTruthy()

    fireEvent.click(imageEntry)
    await waitFor(() => expect(chooseImage).toHaveBeenCalled(), { timeout: 20000 })
    const args = chooseImage.mock.calls[0][0] || {}
    const sourceType = args.sourceType || []
    emit(`R7_CHOOSE_IMAGE=${bit(chooseImage.mock.calls.length > 0)}`)
    emit(`R7_ALBUM=${bit(sourceType.includes('album'))}`)
    emit(`R7_CAMERA=${bit(sourceType.includes('camera'))}`)
    expect(sourceType).toContain('album')
    expect(sourceType).toContain('camera')

    // 选中后提交可用 → 上传经 platform.uploadFile（POST /agreement/signed）。
    await waitFor(() => expect(screen.getByTestId('agreement-sign-upload').disabled).toBe(false), { timeout: 20000 })
    fireEvent.click(screen.getByTestId('agreement-sign-upload'))
    await waitFor(() => expect(uploads.length).toBeGreaterThan(0), { timeout: 20000 })
    emit(`R7_UPLOAD_CALL=${bit(uploads.length > 0 && uploads[0].method === 'POST' && String(uploads[0].url).includes('/agreement/signed'))}`)
    expect(uploads[0].method).toBe('POST')
    expect(String(uploads[0].url)).toContain('/agreement/signed')

    await waitFor(() => expect(screen.getByTestId('agreement-sign-status').textContent).toContain('待审核'), { timeout: 20000 })
    emit('R7_PENDING_AFTER_UPLOAD=1')

    // PDF 入口：仍走会话文件选择且限定 pdf。
    fireEvent.click(screen.getByTestId('agreement-sign-choose-pdf'))
    await waitFor(() => expect(chooseMessageFile).toHaveBeenCalled(), { timeout: 20000 })
    emit(`R7_PDF=${bit(JSON.stringify(chooseMessageFile.mock.calls[0][0]?.extension || []) === '["pdf"]')}`)
    expect(chooseMessageFile.mock.calls[0][0]?.extension).toEqual(['pdf'])

    emit('R7_OK=1')
  })
})
