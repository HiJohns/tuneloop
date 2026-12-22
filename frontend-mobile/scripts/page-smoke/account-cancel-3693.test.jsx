import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { act, render, screen, waitFor, fireEvent, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { View, Button } from '@tarojs/components'
import { api } from '../../src/services/api'

// #3693：注销账号页点击「注销账号」先经平台 `dialog.confirm` 二次确认。
//
//   AC3693-H5               — H5 分支：真实 render( + fireEvent + screen，验证
//                             弹窗挂起期间连点只弹一次且零请求、取消零请求/保留
//                             表单与密码、确认后仅提交 1 次 body `{}`、弹窗异常
//                             显式报错且零请求；旧无确认直接提交负例可证伪。
//   AC3693-WEAPP            — weapp 分支（env.isMiniProgram=true）：无密码框，
//                             取消零请求、确认后提交 `{}` 成功。
//   AC3693-LEGACY-NEGATIVE  — 无二次确认直接 POST 的旧行为负例。
//
// 契约 token 由 console.info 输出，scripts/verify-3693.sh r1 逐行校验。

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
    confirm: vi.fn(),
    env: { apiBaseUrl: '/api', isMiniProgram: false, isDev: false, version: '1.0.0-test' },
  }
})

vi.mock('../../src/platform', () => ({
  storage: h.storage,
  session: h.session,
  request: h.request,
  dialog: { toast: h.toast, alert: vi.fn(), confirm: h.confirm },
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

const CONFIRM_MESSAGE = '注销后账户立即进入删除状态且不可恢复，确定要注销账号吗？'
const CONFIRM_OPTIONS = { title: '确认注销账号', confirmText: '确认注销', cancelText: '取消' }

const SESSION_STORAGE_KEYS = [
  'token',
  'token_expiry',
  'refresh_token',
  'login_contexts',
  'login_context',
  'user_sys_perm',
  'user_cus_perm',
  'user_cus_perm_ext',
]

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
    data: { id: 'u-3693', phone, email: '3693@example.test', ...extra },
  })
}

function mockSuccess() {
  postResponse = jsonResponse(200, {
    code: 20000,
    data: { user_id: 'u-3693', cancelled_at: '2026-12-22T00:00:00Z', wx_unbound: false },
  })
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

function submit() {
  fireEvent.click(screen.getByTestId('account-cancel-submit'))
}

function postCalls() {
  return h.request.mock.calls.filter(([url]) => String(url).includes('/user/account/cancel'))
}

function sessionCleared() {
  return SESSION_STORAGE_KEYS.every((key) => !h.storageMap.has(key))
    && !h.sessionMap.has('token')
    && !h.sessionMap.has('wx_accounts_prefetched')
}

async function flushAsync() {
  await act(async () => {
    for (let i = 0; i < 20; i += 1) await Promise.resolve()
  })
}

function deferred() {
  let resolve
  let reject
  const promise = new Promise((res, rej) => {
    resolve = res
    reject = rej
  })
  return { promise, resolve, reject }
}

function confirmArgsOk() {
  const call = h.confirm.mock.calls[0] || []
  const message = call[0]
  const options = call[1] || {}
  const messageOk = message === CONFIRM_MESSAGE
  const optionsOk = options.title === CONFIRM_OPTIONS.title
    && options.confirmText === CONFIRM_OPTIONS.confirmText
    && options.cancelText === CONFIRM_OPTIONS.cancelText
  return { messageOk, optionsOk }
}

// 负例：无二次确认、点击直接 POST 的旧行为。若「确认前零请求」断言恒真，
// 该负例点击一次即产生 1 次请求，证明断言可被证伪。
function DirectCancelForm() {
  const handleClick = async () => {
    await api.post('/user/account/cancel', {})
  }
  return (
    <View>
      <Button data-testid="legacy-direct-submit" onClick={handleClick}>注销账号</Button>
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
  h.confirm.mockReset()
  h.env.isMiniProgram = false
  mockMe()
  mockSuccess()
  installRequestMock()
  const mod = await import('../../src/pages/AccountCancel')
  AccountCancel = mod.default
})

afterEach(() => {
  cleanup()
  vi.useRealTimers()
})

describe('AC3693-H5 注销二次确认弹窗', () => {
  it('requires dialog.confirm, guards double click, keeps form on cancel, submits once after confirm', async () => {
    renderErrors = 0
    SESSION_STORAGE_KEYS.forEach((key) => h.storageMap.set(key, `v-${key}`))
    h.sessionMap.set('token', 'session-token')
    h.sessionMap.set('wx_accounts_prefetched', '1')

    const pending = deferred()
    h.confirm.mockImplementation(() => pending.promise)
    renderCancelPage()

    await waitFor(() =>
      expect(screen.getByTestId('account-cancel-readonly-account').textContent).toContain('138****8926'))

    const passwordInput = screen.getByTestId('account-cancel-password-input')
    fireEvent.input(passwordInput, { target: { value: 'pw-3693' } })
    await waitFor(() => expect(passwordInput.value).toBe('pw-3693'))

    submit()
    submit()
    const confirmCalls = h.confirm.mock.calls.length
    const { messageOk, optionsOk } = confirmArgsOk()
    await flushAsync()
    const doubleClickGuard = confirmCalls === 1 && postCalls().length === 0
    expect(confirmCalls).toBe(1)
    expect(messageOk).toBe(true)
    expect(optionsOk).toBe(true)
    expect(postCalls().length).toBe(0)
    console.info(`CONFIRM3693_H5_CONFIRM_CALLS=${confirmCalls}`)
    console.info(`CONFIRM3693_H5_MESSAGE_OK=${messageOk ? 1 : 0}`)
    console.info(`CONFIRM3693_H5_OPTIONS_OK=${optionsOk ? 1 : 0}`)
    console.info(`CONFIRM3693_H5_DOUBLE_CLICK_GUARD=${doubleClickGuard ? 1 : 0}`)

    await act(async () => {
      pending.resolve(false)
      for (let i = 0; i < 10; i += 1) await Promise.resolve()
    })
    const cancelZeroPost = postCalls().length === 0
      && h.toast.mock.calls.length === 0
      && h.resetToHome.mock.calls.length === 0
    const cancelKeepsForm = screen.getByTestId('account-cancel-password-input').value === 'pw-3693'
      && screen.getByTestId('account-cancel-submit').disabled === false
    expect(cancelZeroPost).toBe(true)
    expect(cancelKeepsForm).toBe(true)
    console.info(`CONFIRM3693_H5_CONFIRM_CANCEL_ZERO_POST=${cancelZeroPost ? 1 : 0}`)
    console.info(`CONFIRM3693_H5_CANCEL_KEEPS_FORM=${cancelKeepsForm ? 1 : 0}`)

    // 清空密码以断言空表单路径 body 仍为 `{}`（不新增 phone/account/confirm_text）。
    fireEvent.input(screen.getByTestId('account-cancel-password-input'), { target: { value: '' } })
    await waitFor(() => expect(screen.getByTestId('account-cancel-password-input').value).toBe(''))

    h.confirm.mockReset()
    h.confirm.mockResolvedValue(true)
    submit()
    await waitFor(() => expect(postCalls().length).toBe(1))
    const [, options] = postCalls()[0]
    const body = JSON.parse(options.body)
    const bodyEmpty = body && typeof body === 'object'
      && Object.keys(body).length === 0
      && !('phone' in body) && !('account' in body) && !('confirm_text' in body)
    const postOnce = postCalls().length === 1 && bodyEmpty
    expect(postOnce).toBe(true)
    console.info(`CONFIRM3693_H5_CONFIRM_POST_ONCE=${postOnce ? 1 : 0}`)

    await waitFor(() => expect(h.toast.mock.calls.length).toBe(1))
    expect(h.toast.mock.calls[0]?.[0]).toBe('账号已注销')
    expect(sessionCleared()).toBe(true)
    await waitFor(() => expect(h.resetToHome.mock.calls.length).toBe(1), { timeout: 2000 })
    expect(renderErrors).toBe(0)
    console.info(`CONFIRM3693_H5_RENDER_ERRORS=${renderErrors}`)
  })

  it('shows explicit top error and sends zero requests when dialog.confirm rejects', async () => {
    renderErrors = 0
    h.confirm.mockRejectedValueOnce(new Error('dialog failed'))
    renderCancelPage()
    await waitFor(() =>
      expect(screen.getByTestId('account-cancel-readonly-account').textContent).toContain('138****8926'))

    submit()
    await waitFor(() => expect(screen.getByTestId('account-cancel-error')).toBeTruthy())
    const errorText = screen.getByTestId('account-cancel-error').textContent
    const dialogErrorSafe = postCalls().length === 0
      && errorText.includes('确认对话框打开失败，请重试')
      && screen.getByTestId('account-cancel-submit').disabled === false
    expect(dialogErrorSafe).toBe(true)
    expect(renderErrors).toBe(0)
    console.info(`CONFIRM3693_H5_DIALOG_ERROR_SAFE=${dialogErrorSafe ? 1 : 0}`)
  })

  it('legacy direct submit negative control reaches POST without any confirm dialog', async () => {
    renderErrors = 0
    safeRender(
      <MemoryRouter initialEntries={['/account-cancel']}>
        <DirectCancelForm />
      </MemoryRouter>,
    )
    fireEvent.click(screen.getByTestId('legacy-direct-submit'))
    await waitFor(() => expect(postCalls().length).toBe(1))
    const legacyNegative = postCalls().length === 1 ? 1 : 0
    expect(legacyNegative).toBe(1)
    expect(renderErrors).toBe(0)
    console.info(`CONFIRM3693_H5_LEGACY_DIRECT_NEGATIVE=${legacyNegative}`)
  })
})

describe('AC3693-WEAPP 注销二次确认弹窗', () => {
  it('requires confirm on weapp, cancel sends zero requests, confirm submits empty body', async () => {
    renderErrors = 0
    h.env.isMiniProgram = true
    h.confirm.mockResolvedValueOnce(false)
    h.confirm.mockResolvedValue(true)
    renderCancelPage()

    await waitFor(() =>
      expect(screen.getByTestId('account-cancel-readonly-account').textContent).toContain('138****8926'))

    const passwordInputAbsent = screen.queryByTestId('account-cancel-password-input') === null
    expect(passwordInputAbsent).toBe(true)

    submit()
    await flushAsync()
    const { messageOk, optionsOk } = confirmArgsOk()
    const confirmRequired = h.confirm.mock.calls.length === 1
      && messageOk && optionsOk && passwordInputAbsent
    const cancelZeroPost = postCalls().length === 0 && h.toast.mock.calls.length === 0
    expect(confirmRequired).toBe(true)
    expect(cancelZeroPost).toBe(true)
    console.info(`CONFIRM3693_WEAPP_CONFIRM_REQUIRED=${confirmRequired ? 1 : 0}`)
    console.info(`CONFIRM3693_WEAPP_CANCEL_ZERO_POST=${cancelZeroPost ? 1 : 0}`)

    submit()
    await waitFor(() => expect(postCalls().length).toBe(1))
    const body = JSON.parse(postCalls()[0][1].body)
    const bodyEmpty = body && typeof body === 'object' && Object.keys(body).length === 0
    expect(bodyEmpty).toBe(true)
    console.info(`CONFIRM3693_WEAPP_CONFIRM_POST_EMPTY_BODY=${bodyEmpty ? 1 : 0}`)

    await waitFor(() => expect(h.toast.mock.calls.length).toBe(1))
    expect(h.toast.mock.calls[0]?.[0]).toBe('账号已注销')
    expect(sessionCleared()).toBe(true)
    expect(renderErrors).toBe(0)
  })
})
