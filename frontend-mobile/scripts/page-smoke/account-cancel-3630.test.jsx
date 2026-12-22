import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { render, screen, waitFor, fireEvent, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { View, Text, Input } from '@tarojs/components'

// #3630：注销账号页提示/标签/错误行块级排版修复的渲染证据。
//
// Taro `Text` 在 H5（taro-shim → `span`）与 weapp 都是 inline；裸 `Text` 上的
// `mt-2`/`mt-4` 不换行也不产生上边距。本测试用真实 `render(` + `fireEvent` +
// `screen` 断言 DOM 块级容器关系，并保留修前 inline 形态的可证伪负例。
//
// 契约 token 由 console.info 输出，scripts/verify-3630.sh r1 逐行校验。

const h = vi.hoisted(() => {
  const storageMap = new Map()
  const sessionMap = new Map()
  const makeStore = (map) => ({
    getItem: vi.fn((key) => (map.has(key) ? map.get(key) : null)),
    setItem: vi.fn((key, value) => { map.set(key, String(value)) }),
    removeItem: vi.fn((key) => { map.delete(key) }),
    getJSON: vi.fn((key) => {
      try { return JSON.parse(map.get(key)) } catch { return null }
    }),
    setJSON: vi.fn((key, value) => { map.set(key, JSON.stringify(value)) }),
  })
  return {
    storageMap,
    sessionMap,
    storage: makeStore(storageMap),
    session: makeStore(sessionMap),
    request: vi.fn(),
    toast: vi.fn(),
    resetToHome: vi.fn(),
    env: { apiBaseUrl: '/api', isMiniProgram: false, isDev: false, version: '1.0.0-test' },
  }
})

vi.mock('../../src/platform', () => ({
  storage: h.storage,
  session: h.session,
  request: h.request,
  dialog: { toast: h.toast, alert: vi.fn(), confirm: vi.fn(() => Promise.resolve(true)) },
  navigation: {
    resetToHome: h.resetToHome,
    redirect: vi.fn(),
    navigateTo: vi.fn(),
    safeBack: vi.fn(),
    getCurrentPath: () => '/account-cancel',
    getOrigin: () => 'http://localhost',
    getQueryParams: () => ({}),
  },
  cookie: { get: () => '', set: vi.fn(), remove: vi.fn() },
  eventBus: { on: vi.fn(), off: vi.fn(), emit: vi.fn() },
  wxLogin: vi.fn(async () => ''),
  useDidShow: () => {},
  previewImage: vi.fn(),
  getInputValue: (e) => e.target?.value ?? '',
  env: h.env,
}))

let AccountCancel
let renderErrors = 0
let getMeResponse = null
let postResponse = null

const jsonResponse = (status, body) => ({
  ok: status >= 200 && status < 300,
  status,
  headers: { get: () => 'application/json' },
  json: async () => body,
  text: async () => JSON.stringify(body),
  clone() { return this },
})

function installRequestMock() {
  h.request.mockImplementation((url) => {
    if (String(url).includes('/users/me')) {
      if (getMeResponse instanceof Error) return Promise.reject(getMeResponse)
      return Promise.resolve(getMeResponse)
    }
    return Promise.resolve(postResponse)
  })
}

function mockMe(phone = '13800008926', extra = {}) {
  getMeResponse = jsonResponse(200, {
    code: 20000,
    data: { id: 'u-3630', phone, email: '3630@example.test', ...extra },
  })
}

function mockError(status, body) {
  postResponse = jsonResponse(status, body)
}

function safeRender(ui) {
  try {
    return render(ui)
  } catch (err) {
    renderErrors += 1
    throw err
  }
}

function renderCancelPage() {
  return safeRender(
    <MemoryRouter initialEntries={['/account-cancel']}>
      <Routes>
        <Route path="/account-cancel" element={<AccountCancel />} />
      </Routes>
    </MemoryRouter>,
  )
}

// 断言 el 位于独立块级父容器（View → div）内，父容器带指定 mt-* class，
// 且父容器只承载该行文本（无其它同级标签/错误节点）。
function blockOwned(el, cls) {
  if (!el) return false
  const parent = el.parentElement
  if (!parent || parent.tagName !== 'DIV') return false
  const classes = String(parent.className || '').split(/\s+/).filter(Boolean)
  if (!classes.includes(cls)) return false
  if (parent.children.length !== 1 || parent.firstElementChild !== el) return false
  return parent.textContent.trim() === el.textContent.trim()
}

// 修前形态负例：相邻裸 Text（span）+ mt-*，共享同一卡片父容器。
// 若 blockOwned 恒真，此负例会失败。
function LegacyInlineLayout() {
  return (
    <View className="mx-4 mt-3 bg-white rounded-2xl shadow-sm p-4">
      <Text className="text-sm text-zinc-500 mt-2" data-testid="legacy-hint">
        将注销手机号 138****8926 绑定的账号，注销后不可恢复
      </Text>
      <Text className="text-base font-bold text-zinc-800 mt-4" data-testid="legacy-label">
        登录密码
      </Text>
    </View>
  )
}

beforeEach(async () => {
  vi.clearAllMocks()
  h.storageMap.clear()
  h.sessionMap.clear()
  h.request.mockReset()
  h.toast.mockReset()
  h.resetToHome.mockReset()
  h.env.isMiniProgram = false
  mockMe()
  mockError(409, { code: 40923, message: '注销确认失败，请重新输入密码' })
  installRequestMock()
  const mod = await import('../../src/pages/AccountCancel')
  AccountCancel = mod.default
})

afterEach(() => {
  cleanup()
  vi.useRealTimers()
})

describe('AC3630 注销页提示/标签/错误行块级排版', () => {
  it('H5: hint and password label live in separate block containers and 40923 error is block-owned', async () => {
    renderErrors = 0
    h.env.isMiniProgram = false
    mockMe('13800008926')
    mockError(409, { code: 40923, message: '注销确认失败，请重新输入密码' })
    renderCancelPage()

    await waitFor(() =>
      expect(screen.getByTestId('account-cancel-readonly-account').textContent).toContain('138****8926'))

    const confirmInputAbsent = screen.queryByTestId('account-cancel-confirm-input') === null
    const confirmErrorAbsent = screen.queryByTestId('account-cancel-confirm-error') === null
    expect(confirmInputAbsent).toBe(true)
    expect(confirmErrorAbsent).toBe(true)

    const hint = screen.getByTestId('account-cancel-confirm-hint')
    const label = screen.getByTestId('account-cancel-password-label')
    expect(hint.textContent).toContain('将注销手机号 138****8926 绑定的账号，注销后不可恢复')
    expect(label.textContent).toBe('登录密码')

    const hintBlock = blockOwned(hint, 'mt-2')
    const labelBlock = blockOwned(label, 'mt-4')
    const separateBlocks = hint.parentElement !== label.parentElement
    expect(hintBlock).toBe(true)
    expect(labelBlock).toBe(true)
    expect(separateBlocks).toBe(true)

    const passwordInput = screen.getByTestId('account-cancel-password-input')
    expect(passwordInput.type).toBe('password')

    fireEvent.input(passwordInput, { target: { value: 'pw-3630' } })
    fireEvent.click(screen.getByTestId('account-cancel-submit'))
    await waitFor(() => expect(screen.getByTestId('account-cancel-password-error')).toBeTruthy())
    const errorEl = screen.getByTestId('account-cancel-password-error')
    expect(errorEl.textContent).toContain('请重新输入密码')
    const errorBlock = blockOwned(errorEl, 'mt-2')
    expect(errorBlock).toBe(true)
    expect(renderErrors).toBe(0)

    console.info(`CANCEL3630_H5_RENDER_ERRORS=${renderErrors}`)
    console.info(`CANCEL3630_H5_CONFIRM_INPUT_ABSENT=${confirmInputAbsent ? 1 : 0}`)
    console.info(`CANCEL3630_H5_CONFIRM_ERROR_ABSENT=${confirmErrorAbsent ? 1 : 0}`)
    console.info(`CANCEL3630_H5_HINT_BLOCK=${hintBlock ? 1 : 0}`)
    console.info(`CANCEL3630_H5_LABEL_BLOCK=${labelBlock ? 1 : 0}`)
    console.info(`CANCEL3630_H5_LABEL_MT4=${labelBlock ? 1 : 0}`)
    console.info(`CANCEL3630_H5_HINT_LABEL_SEPARATE_BLOCKS=${separateBlocks ? 1 : 0}`)
    console.info(`CANCEL3630_H5_PASSWORD_ERROR_BLOCK=${errorBlock ? 1 : 0}`)
  })

  it('H5 negative control: legacy inline layout is rejected by blockOwned', () => {
    safeRender(
      <MemoryRouter initialEntries={['/account-cancel']}>
        <LegacyInlineLayout />
      </MemoryRouter>,
    )
    const legacyHint = screen.getByTestId('legacy-hint')
    const legacyLabel = screen.getByTestId('legacy-label')
    const hintOwned = blockOwned(legacyHint, 'mt-2')
    const labelOwned = blockOwned(legacyLabel, 'mt-4')
    const sharedParent = legacyHint.parentElement === legacyLabel.parentElement
    const legacyRed = hintOwned === false && labelOwned === false && sharedParent
    expect(legacyRed).toBe(true)
    console.info(`CANCEL3630_H5_LEGACY_INLINE_RED=${legacyRed ? 1 : 0}`)
  })

  it('WEAPP: hint is block-owned and no password area or confirm input/error is rendered', async () => {
    renderErrors = 0
    h.env.isMiniProgram = true
    mockMe('13800008926')
    renderCancelPage()

    await waitFor(() =>
      expect(screen.getByTestId('account-cancel-readonly-account').textContent).toContain('138****8926'))

    const hint = screen.getByTestId('account-cancel-confirm-hint')
    expect(hint.textContent).toContain('将注销手机号 138****8926 绑定的账号，注销后不可恢复')
    const hintBlock = blockOwned(hint, 'mt-2')
    expect(hintBlock).toBe(true)

    const passwordLabelAbsent = screen.queryByTestId('account-cancel-password-label') === null
    const passwordInputAbsent = screen.queryByTestId('account-cancel-password-input') === null
    const passwordErrorAbsent = screen.queryByTestId('account-cancel-password-error') === null
    const passwordAbsent = passwordLabelAbsent && passwordInputAbsent && passwordErrorAbsent
    const confirmInputAbsent = screen.queryByTestId('account-cancel-confirm-input') === null
    const confirmErrorAbsent = screen.queryByTestId('account-cancel-confirm-error') === null
    expect(passwordAbsent).toBe(true)
    expect(confirmInputAbsent).toBe(true)
    expect(confirmErrorAbsent).toBe(true)
    expect(renderErrors).toBe(0)

    console.info(`CANCEL3630_WEAPP_RENDER_ERRORS=${renderErrors}`)
    console.info(`CANCEL3630_WEAPP_HINT_BLOCK=${hintBlock ? 1 : 0}`)
    console.info(`CANCEL3630_WEAPP_PASSWORD_ABSENT=${passwordAbsent ? 1 : 0}`)
    console.info(`CANCEL3630_WEAPP_CONFIRM_ERROR_ABSENT=${confirmErrorAbsent ? 1 : 0}`)
  })
})
