import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { render, waitFor, cleanup, fireEvent } from '@testing-library/react'

// #3837：Bind 页 success / error / merge_error 多行文案的内联样式回归。
// 微信小程序 <Text> 默认 inline，marginBottom 不生效；必须显式 display: 'block'。
// 契约 token 由 process.stdout.write 输出（setup.js 会静音 console.log/debug），
// scripts/verify-3837.sh r1 逐行校验。

const platform = vi.hoisted(() => ({
  wxLogin: vi.fn(),
  request: vi.fn(),
  storage: { getItem: vi.fn(), setItem: vi.fn(), removeItem: vi.fn() },
  session: { getItem: vi.fn(), setItem: vi.fn(), removeItem: vi.fn() },
  navigation: { safeBack: vi.fn(), navigateTo: vi.fn(), redirect: vi.fn(), getOrigin: vi.fn() },
  dialog: { confirm: vi.fn() },
}))

vi.mock('../../src/platform', () => ({
  wxLogin: platform.wxLogin,
  request: platform.request,
  storage: platform.storage,
  session: platform.session,
  navigation: platform.navigation,
  dialog: platform.dialog,
  env: { apiBaseUrl: '/api' },
}))

const jsonResponse = (body) => ({ json: async () => body })

const TOKEN = '3837abcd3837abcd'
const isBlockText = (el) => Boolean(el && el.style && el.style.display === 'block')
const hasBlockStyleInSource = (line) => /style=\{\{[^}]*display:\s*'block'/.test(line)

let Bind

beforeEach(async () => {
  vi.clearAllMocks()
  platform.wxLogin.mockResolvedValue('code-3837')
  platform.dialog.confirm.mockResolvedValue(true)
  const mod = await import('../../src/pages-weapp/bind/Bind')
  Bind = mod.default
})

afterEach(() => {
  cleanup()
})

const spanByText = (text) => Array.from(document.querySelectorAll('span'))
  .find((el) => (el.textContent || '').trim() === text)

const spansByText = (text) => Array.from(document.querySelectorAll('span'))
  .filter((el) => (el.textContent || '').trim() === text)

describe('Bind page text spacing (#3837)', () => {
  it('adds display:block and keeps margins/textAlign in success state (#3837)', async () => {
    window.history.replaceState({}, '', `/?token=${TOKEN}`)
    platform.request.mockImplementation(async (url) => {
      const target = String(url)
      if (target.includes('/auth/wx-accounts')) {
        return jsonResponse({ code: 20000, data: { openid: 'o-3837' } })
      }
      if (target.includes('/wechat-bind/confirm')) {
        return jsonResponse({ code: 20000 })
      }
      throw new Error(`unexpected request: ${target}`)
    })

    render(<Bind />)
    await waitFor(() => expect(document.body.textContent).toContain('绑定成功'))
    await waitFor(() => expect(document.body.textContent).toContain('PC 端将自动刷新'))

    const checkSpan = spanByText('✅')
    const titleSpan = spanByText('绑定成功')
    const subtitleSpan = spanByText('PC 端将自动刷新')
    expect(checkSpan, '✅ Text must render').toBeTruthy()
    expect(titleSpan, '绑定成功 Text must render').toBeTruthy()
    expect(subtitleSpan, 'PC 端将自动刷新 Text must render').toBeTruthy()

    const allBlock = [checkSpan, titleSpan, subtitleSpan].every(isBlockText) ? 1 : 0
    const marginsKept = (
      checkSpan.style.marginBottom === '16px'
      && titleSpan.style.marginBottom === '8px'
      && subtitleSpan.style.marginBottom === '24px'
    ) ? 1 : 0
    const textCenter = (
      titleSpan.style.textAlign === 'center'
      && subtitleSpan.style.textAlign === 'center'
    ) ? 1 : 0

    const backBtn = Array.from(document.querySelectorAll('button, [role="button"]'))
      .find((el) => (el.textContent || '').trim() === '返回')
    let returnButton = 0
    if (backBtn) {
      fireEvent.click(backBtn)
      returnButton = platform.navigation.safeBack.mock.calls.length > 0 ? 1 : 0
    }

    process.stdout.write(`R1_SUCCESS_ALL_TEXTS_BLOCK=${allBlock}\n`)
    process.stdout.write(`R1_SUCCESS_MARGINS_KEPT=${marginsKept}\n`)
    process.stdout.write(`R1_SUCCESS_TEXT_CENTER=${textCenter}\n`)
    process.stdout.write(`R1_SUCCESS_RETURN_BUTTON=${returnButton}\n`)

    expect(allBlock, 'success Text style.display must be block').toBe(1)
    expect(marginsKept, 'success marginBottom 16/8/24px must be kept').toBe(1)
    expect(textCenter, 'success title/subtitle textAlign must be center').toBe(1)
    expect(returnButton, 'success return button must exist and call safeBack').toBe(1)
  })

  it('adds display:block to error state texts (#3837)', async () => {
    window.history.replaceState({}, '', `/?token=${TOKEN}`)
    platform.request.mockImplementation(async (url) => {
      const target = String(url)
      if (target.includes('/auth/wx-accounts')) {
        return jsonResponse({ code: 20000, data: { openid: 'o-3837' } })
      }
      if (target.includes('/wechat-bind/confirm')) {
        return jsonResponse({ code: 40002, message: '绑定失败' })
      }
      throw new Error(`unexpected request: ${target}`)
    })

    render(<Bind />)
    await waitFor(() => expect(document.body.textContent).toContain('绑定失败'))

    const crossSpans = spansByText('❌')
    const failSpans = spansByText('绑定失败')
    expect(crossSpans.length, 'error ❌ Text must render').toBeGreaterThan(0)
    expect(failSpans.length, 'error 绑定失败 Text rows must render').toBeGreaterThanOrEqual(2)
    const allBlock = (
      crossSpans.every(isBlockText)
      && failSpans.every(isBlockText)
      && failSpans[failSpans.length - 1].style.textAlign === 'center'
    ) ? 1 : 0

    process.stdout.write(`R1_ERROR_ALL_TEXTS_BLOCK=${allBlock}\n`)
    expect(allBlock, 'error ❌/title/description Text style.display must be block').toBe(1)
  })

  it('adds display:block to merge_error state texts (#3837)', async () => {
    window.history.replaceState({}, '', `/?token=${TOKEN}`)
    platform.request.mockImplementation(async (url) => {
      const target = String(url)
      if (target.includes('/auth/wx-accounts')) {
        return jsonResponse({ code: 20000, data: { openid: 'o-3837' } })
      }
      if (target.includes('/wechat-bind/confirm')) {
        return jsonResponse({
          code: 40900,
          message: '该微信已绑定其他账户，需要合并',
          data: { needs_merge: true, openid: 'o-3837', merge_ticket: 'ticket-3837' },
        })
      }
      if (target.includes('/wechat-bind/merge')) {
        return jsonResponse({ code: 40002, message: '合并失败' })
      }
      throw new Error(`unexpected request: ${target}`)
    })

    render(<Bind />)
    await waitFor(() => expect(document.body.textContent).toContain('确认合并'))
    const mergeBtn = Array.from(document.querySelectorAll('button, [role="button"]'))
      .find((el) => (el.textContent || '').includes('确认合并'))
    expect(mergeBtn, '合并确认按钮必须存在').toBeTruthy()
    fireEvent.click(mergeBtn)
    await waitFor(() => expect(document.body.textContent).toContain('合并失败'))
    await waitFor(() => expect(document.body.textContent).toContain('请让管理员重新生成绑定二维码后再扫码。'))

    const crossSpans = spansByText('❌')
    const failSpans = spansByText('合并失败')
    const hintSpan = spanByText('请让管理员重新生成绑定二维码后再扫码。')
    expect(crossSpans.length, 'merge_error ❌ Text must render').toBeGreaterThan(0)
    expect(failSpans.length, 'merge_error 合并失败 Text rows must render').toBeGreaterThanOrEqual(1)
    expect(hintSpan, 'merge_error hint Text must render').toBeTruthy()
    const allBlock = (
      crossSpans.every(isBlockText)
      && failSpans.every(isBlockText)
      && isBlockText(hintSpan)
      && failSpans[failSpans.length - 1].style.textAlign === 'center'
      && hintSpan.style.textAlign === 'center'
    ) ? 1 : 0

    process.stdout.write(`R1_MERGE_ERROR_ALL_TEXTS_BLOCK=${allBlock}\n`)
    expect(allBlock, 'merge_error ❌/title/description/hint Text style.display must be block').toBe(1)
  })

  it('negative guard rejects the old inline-only style shape (#3837)', () => {
    const legacySpan = document.createElement('span')
    legacySpan.style.fontSize = '18px'
    legacySpan.style.marginBottom = '8px'
    expect(isBlockText(legacySpan), 'legacy inline-only span must not satisfy isBlockText').toBe(false)

    const legacySnippet = "<Text style={{ fontSize: 18, fontWeight: '700', color: '#000', marginBottom: 8 }}>绑定成功</Text>"
    expect(
      hasBlockStyleInSource(legacySnippet),
      'legacy success title snippet without display:block must be rejected',
    ).toBe(false)
    expect(hasBlockStyleInSource("<Text style={{ display: 'block', fontSize: 18, marginBottom: 8 }}>绑定成功</Text>")).toBe(true)

    process.stdout.write('R1_NEGATIVE_INLINE_ONLY_GUARD_REJECTS=1\n')
  })
})
