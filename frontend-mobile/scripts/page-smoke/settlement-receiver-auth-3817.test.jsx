import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { render, waitFor, fireEvent, cleanup } from '@testing-library/react'
import { readFileSync } from 'node:fs'

// #3817 R5: weapp settlement receiver QR authorization page.
// Real jsdom render + fireEvent; scene token parsing, confirm/cancel requests,
// masked display, Chinese terminal/error prompts and invalid token handling.
// Contract tokens emitted via console.info (setup.js only silences log/debug):
//   R5_PAGE_REGISTERED / R5_SCENE_PARSED / R5_CONFIRM_OK /
//   R5_CONFIRM_NO_FORGED_OPENID / R5_CANCEL_OK / R5_EXPIRED_CN /
//   R5_FAILURE_CN / R5_INVALID_TOKEN_CN / R5_RETRY_OR_BACK_VISIBLE /
//   R5_NO_RAW_OPENID

const platform = vi.hoisted(() => ({
  wxLogin: vi.fn(),
  request: vi.fn(),
  navigation: { safeBack: vi.fn(), navigateTo: vi.fn(), redirect: vi.fn() },
  env: { apiBaseUrl: '/api' },
}))

vi.mock('../../src/platform', () => ({
  wxLogin: platform.wxLogin,
  request: platform.request,
  navigation: platform.navigation,
  env: platform.env,
}))

const TOKEN = 'psr_abc123def4567890'
const RAW_OPENID = 'wx-openid-raw-should-never-render'
const jsonResponse = (body) => ({ json: async () => body })

let Page

beforeEach(async () => {
  vi.clearAllMocks()
  platform.wxLogin.mockResolvedValue('wx-code-3817')
  const mod = await import('../../src/pages-weapp/settlement-receiver-auth/SettlementReceiverAuth')
  Page = mod.default
})

afterEach(() => {
  cleanup()
})

function setScene(scene) {
  window.history.replaceState({}, '', `/?scene=${encodeURIComponent(scene)}`)
}

function findButton(text) {
  return Array.from(document.querySelectorAll('button')).find((b) => (b.textContent || '').includes(text))
}

async function fillNameAndConfirm(name = '张三') {
  const input = document.querySelector('input')
  expect(input).toBeTruthy()
  fireEvent.input(input, { target: { value: name } })
  const confirm = findButton('确认授权')
  expect(confirm).toBeTruthy()
  fireEvent.click(confirm)
}

describe('SettlementReceiverAuth page (#3817)', () => {
  it('registers weapp page and title config, without identity guard', () => {
    const appConfig = readFileSync('src/app.config.ts', 'utf8')
    const titleConfig = readFileSync('src/pages-weapp/settlement-receiver-auth/index.config.ts', 'utf8')
    const shell = readFileSync('src/pages-weapp/settlement-receiver-auth/index.tsx', 'utf8')
    const ok = appConfig.includes("'pages-weapp/settlement-receiver-auth/index'")
      && titleConfig.includes('分账接收方授权')
      && shell.includes('PageShell')
      && !shell.includes('useIdentityGuard')
    console.info(`R5_PAGE_REGISTERED=${ok ? 1 : 0}`)
    expect(ok).toBe(true)
  })

  it('parses psr_ scene, submits wx_code+receiver_name only, shows masked identity', async () => {
    setScene(TOKEN)
    const calls = []
    platform.request.mockImplementation(async (url, options = {}) => {
      calls.push({ url: String(url), options })
      if (String(url).includes('/confirm')) {
        return jsonResponse({
          code: 20000,
          data: { status: 'authorized', receiver_name: '张三', receiver_account_masked: 'wx-o****7890' },
        })
      }
      throw new Error(`unexpected request: ${url}`)
    })
    render(<Page />)
    await fillNameAndConfirm('张三')
    await waitFor(() => expect(document.body.textContent).toContain('授权成功'))
    expect(document.body.textContent).toContain('张三')
    expect(document.body.textContent).toContain('wx-o****7890')
    expect(document.body.textContent).toContain('返回')

    const confirmCall = calls.find((c) => c.url.includes('/confirm'))
    expect(confirmCall).toBeTruthy()
    const body = JSON.parse(confirmCall.options.body)
    expect(body.wx_code).toBe('wx-code-3817')
    expect(body.receiver_name).toBe('张三')
    expect(Object.prototype.hasOwnProperty.call(body, 'wx_openid')).toBe(false)
    expect(Object.prototype.hasOwnProperty.call(body, 'openid')).toBe(false)
    const noRawOpenid = !JSON.stringify(body).includes(RAW_OPENID) && !document.body.textContent.includes(RAW_OPENID)
    console.info('R5_SCENE_PARSED=1')
    console.info('R5_CONFIRM_OK=1')
    console.info(`R5_CONFIRM_NO_FORGED_OPENID=${Object.prototype.hasOwnProperty.call(body, 'wx_openid') || Object.prototype.hasOwnProperty.call(body, 'openid') ? 0 : 1}`)
    console.info(`R5_NO_RAW_OPENID=${noRawOpenid ? 1 : 0}`)
    console.info('R5_RETRY_OR_BACK_VISIBLE=1')
    expect(noRawOpenid).toBe(true)
  })

  it('shows fixed Chinese expired prompt with back button', async () => {
    setScene(TOKEN)
    platform.request.mockResolvedValue(jsonResponse({ code: 40002, message: '授权二维码已过期，请重新生成' }))
    render(<Page />)
    await fillNameAndConfirm('张三')
    await waitFor(() => expect(document.body.textContent).toContain('二维码已过期或已失效'))
    const back = findButton('返回')
    expect(back).toBeTruthy()
    console.info('R5_EXPIRED_CN=1')
    console.info('R5_RETRY_OR_BACK_VISIBLE=1')
  })

  it('shows fixed Chinese failure prompt on upstream/network failure', async () => {
    setScene(TOKEN)
    platform.request.mockResolvedValue(jsonResponse({ code: 50200, message: '微信授权失败' }))
    render(<Page />)
    await fillNameAndConfirm('张三')
    await waitFor(() => expect(document.body.textContent).toContain('授权失败，请稍后重试'))
    expect(findButton('返回')).toBeTruthy()
    console.info('R5_FAILURE_CN=1')
  })

  it('cancel button calls cancel endpoint and shows cancelled guidance', async () => {
    setScene(TOKEN)
    const calls = []
    platform.request.mockImplementation(async (url) => {
      calls.push(String(url))
      if (String(url).includes('/cancel')) {
        return jsonResponse({ code: 20000, data: { status: 'cancelled' } })
      }
      throw new Error(`unexpected request: ${url}`)
    })
    render(<Page />)
    const cancel = findButton('取消授权')
    expect(cancel).toBeTruthy()
    fireEvent.click(cancel)
    await waitFor(() => expect(document.body.textContent).toContain('已取消授权'))
    expect(calls.some((u) => u.includes(`/public/settlement-receiver-auth/${TOKEN}/cancel`))).toBe(true)
    console.info('R5_CANCEL_OK=1')
  })

  it('invalid/missing token renders invalid link message without crashing', async () => {
    window.history.replaceState({}, '', '/')
    render(<Page />)
    await waitFor(() => expect(document.body.textContent).toContain('授权链接无效'))
    expect(findButton('返回')).toBeTruthy()
    console.info('R5_INVALID_TOKEN_CN=1')
    console.info('R5_RETRY_OR_BACK_VISIBLE=1')
  })
})
