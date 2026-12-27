import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { render, screen, waitFor, fireEvent, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { View, Input } from '@tarojs/components'

// #3766：H5 注销账号页登录密码输入框高度/内边距基准修复的渲染证据。
//
// 页面共享 JSX 在 H5 下把 Taro `Input` 渲染为原生 `input`；本测试用真实
// `render(` + `fireEvent` + `screen` 断言输入框自身的内联尺寸/盒模型、父级
// 去 `p-3`/border 装饰壳、40923 错误独立块级行与 weapp 无密码区，并保留修前
// `p-3` 包装 + 裸 input 形态的可证伪负例。
//
// 契约 token 由 console.info 输出，scripts/verify-3766.sh r1 逐行校验。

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
    data: { id: 'u-3766', phone, email: '3766@example.test', ...extra },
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

function classTokens(el) {
  return String((el && el.className) || '').split(/\s+/).filter(Boolean)
}

function pxNumber(value) {
  const n = parseInt(value, 10)
  return Number.isFinite(n) ? n : 0
}

// 表单输入基准：输入框自身即唯一控件盒（全宽、44–48px 高、左右 >= 12px padding、
// border-box、可见边框/圆角）。
function isBaselinePasswordInput(el) {
  if (!el) return false
  if (el.tagName !== 'INPUT') return false
  if (el.type !== 'password') return false
  const style = el.style || {}
  const height = pxNumber(style.height)
  const paddingLeft = pxNumber(style.paddingLeft)
  const paddingRight = pxNumber(style.paddingRight)
  if (height < 44 || height > 48) return false
  if (style.width !== '100%') return false
  if (style.boxSizing !== 'border-box') return false
  if (paddingLeft < 12 || paddingRight < 12) return false
  const tokens = classTokens(el)
  const required = ['w-full', 'border', 'rounded-xl', 'border-zinc-200']
  return required.every((cls) => tokens.includes(cls))
}

// 外层包装只作为块级行容器（mt-3），不带 p-3/border 装饰壳，且只含该输入框。
function isSoleControlInUnthemedWrapper(el) {
  if (!el) return false
  const parent = el.parentElement
  if (!parent || parent.tagName !== 'DIV') return false
  const tokens = classTokens(parent)
  if (!tokens.includes('mt-3')) return false
  if (tokens.includes('p-3') || tokens.includes('border')) return false
  return parent.children.length === 1 && parent.firstElementChild === el
}

// 断言 el 位于独立块级父容器（View → div）内，父容器带指定 mt-* class，
// 且父容器只承载该行文本（与 #3630 同语义）。
function blockOwned(el, cls) {
  if (!el) return false
  const parent = el.parentElement
  if (!parent || parent.tagName !== 'DIV') return false
  const tokens = classTokens(parent)
  if (!tokens.includes(cls)) return false
  if (parent.children.length !== 1 || parent.firstElementChild !== el) return false
  return parent.textContent.trim() === el.textContent.trim()
}

// 修前形态负例：外层 p-3 + border 装饰壳包裸 input（无自身尺寸样式）。
// 若基线断言恒真，此负例会失败。
function LegacySmallPasswordInput() {
  return (
    <View className="mt-3 border border-zinc-200 rounded-xl p-3">
      <Input className="text-sm text-zinc-800" type="password" data-testid="legacy-password-input" />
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

describe('AC3766 注销页 H5 登录密码输入框尺寸基准', () => {
  it('H5: password input owns baseline height/padding/box-sizing and 40923 error stays in a separate block', async () => {
    renderErrors = 0
    h.env.isMiniProgram = false
    mockMe('13800008926')
    mockError(409, { code: 40923, message: '注销确认失败，请重新输入密码' })
    renderCancelPage()

    await waitFor(() =>
      expect(screen.getByTestId('account-cancel-readonly-account').textContent).toContain('138****8926'))

    const input = screen.getByTestId('account-cancel-password-input')
    const inputPresent = input !== null
    const inputTypePassword = input.type === 'password'
    const baseline = isBaselinePasswordInput(input)
    const wrapperOk = isSoleControlInUnthemedWrapper(input)
    const style = input.style || {}
    const heightPx = pxNumber(style.height)
    const paddingLeft = pxNumber(style.paddingLeft)
    const paddingRight = pxNumber(style.paddingRight)
    const paddingPx = paddingLeft === paddingRight ? paddingLeft : 0
    const boxSizingOk = style.boxSizing === 'border-box'
    const fullWidthOk = style.width === '100%'
    const tokens = classTokens(input)
    const borderedOk = ['border', 'rounded-xl', 'border-zinc-200'].every((cls) => tokens.includes(cls))

    expect(inputPresent).toBe(true)
    expect(inputTypePassword).toBe(true)
    expect(baseline).toBe(true)
    expect(wrapperOk).toBe(true)
    expect(style.height).toBe('48px')
    expect(style.paddingLeft).toBe('12px')
    expect(style.paddingRight).toBe('12px')
    expect(style.boxSizing).toBe('border-box')
    expect(style.width).toBe('100%')

    fireEvent.input(input, { target: { value: 'pw-3766' } })
    expect(input.value).toBe('pw-3766')
    const passwordValueOk = input.value === 'pw-3766'

    fireEvent.click(screen.getByTestId('account-cancel-submit'))
    await waitFor(() => expect(screen.getByTestId('account-cancel-password-error')).toBeTruthy())
    const errorEl = screen.getByTestId('account-cancel-password-error')
    expect(errorEl.textContent).toContain('请重新输入密码')
    const errorBlockEl = screen.getByTestId('account-cancel-password-error-block')
    const errorBlock = blockOwned(errorEl, 'mt-2') &&
      errorBlockEl !== null &&
      errorBlockEl.parentElement !== input.parentElement &&
      !input.parentElement.contains(errorBlockEl)
    expect(errorBlock).toBe(true)
    expect(renderErrors).toBe(0)

    console.info(`CANCEL3766_H5_RENDER_ERRORS=${renderErrors}`)
    console.info(`CANCEL3766_H5_INPUT_PRESENT=${inputPresent ? 1 : 0}`)
    console.info(`CANCEL3766_H5_INPUT_TYPE_PASSWORD=${inputTypePassword ? 1 : 0}`)
    console.info(`CANCEL3766_H5_INPUT_HEIGHT_PX=${heightPx}`)
    console.info(`CANCEL3766_H5_INPUT_BOXSIZING=${boxSizingOk ? 1 : 0}`)
    console.info(`CANCEL3766_H5_INPUT_FULL_WIDTH=${fullWidthOk ? 1 : 0}`)
    console.info(`CANCEL3766_H5_INPUT_PADDING_PX=${paddingPx}`)
    console.info(`CANCEL3766_H5_INPUT_BORDERED=${borderedOk ? 1 : 0}`)
    console.info(`CANCEL3766_H5_WRAPPER_NO_P3=${wrapperOk ? 1 : 0}`)
    console.info(`CANCEL3766_H5_PASSWORD_VALUE_OK=${passwordValueOk ? 1 : 0}`)
    console.info(`CANCEL3766_H5_PASSWORD_ERROR_BLOCK=${errorBlock ? 1 : 0}`)
  })

  it('H5 negative control: legacy p-3 wrapper + unstyled input is rejected by baseline helpers', () => {
    safeRender(
      <MemoryRouter initialEntries={['/account-cancel']}>
        <LegacySmallPasswordInput />
      </MemoryRouter>,
    )
    const legacyInput = screen.getByTestId('legacy-password-input')
    const baseline = isBaselinePasswordInput(legacyInput)
    const wrapperOk = isSoleControlInUnthemedWrapper(legacyInput)
    const legacyRed = baseline === false && wrapperOk === false
    expect(legacyRed).toBe(true)
    console.info(`CANCEL3766_H5_LEGACY_SMALL_RED=${legacyRed ? 1 : 0}`)
  })

  it('WEAPP: no password label/input/error area is rendered (A34)', async () => {
    renderErrors = 0
    h.env.isMiniProgram = true
    mockMe('13800008926')
    renderCancelPage()

    await waitFor(() =>
      expect(screen.getByTestId('account-cancel-readonly-account').textContent).toContain('138****8926'))

    const passwordLabelAbsent = screen.queryByTestId('account-cancel-password-label') === null
    const passwordInputAbsent = screen.queryByTestId('account-cancel-password-input') === null
    const passwordErrorBlockAbsent = screen.queryByTestId('account-cancel-password-error-block') === null
    const passwordErrorAbsent = screen.queryByTestId('account-cancel-password-error') === null
    const passwordAbsent = passwordLabelAbsent && passwordInputAbsent &&
      passwordErrorBlockAbsent && passwordErrorAbsent
    expect(passwordAbsent).toBe(true)
    expect(renderErrors).toBe(0)

    console.info(`CANCEL3766_WEAPP_RENDER_ERRORS=${renderErrors}`)
    console.info(`CANCEL3766_WEAPP_PASSWORD_ABSENT=${passwordAbsent ? 1 : 0}`)
  })
})
