import { useState } from 'react'
import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { act, render, screen, waitFor, fireEvent, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { View, Input, Button } from '@tarojs/components'
import { api } from '../../src/services/api'

// #3614：注销账号页交互修订（Owner Decision 2026-12-18）真实渲染/交互证据。
//
//   AC3614-H5    — H5 分支：无确认输入、只读脱敏手机号 + 确认文案、保留密码框、
//                  无输入点击一次提交 `{}`、成功清会话/toast/回首页、无手机号回退、
//                  修前 PriorForm 可证伪负例。
//   AC3614-WEAPP — weapp 分支（env.isMiniProgram=true）：无确认输入、无密码框、
//                  只读脱敏手机号可见、点击提交 `{}` 成功。
//   AC3614-STATE — 无输入直接提交的阻断/错误/终态回归（40921/40922/40924/40303/50000/40923）。
//
// 契约 token 由 console.info 输出，scripts/verify-3614.sh r3/r4 逐行校验。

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

const NOTICE_ITEMS = [
  '注销后账户立即进入删除状态，且不可恢复',
  '历史订单与发票记录保留，并归属原账户',
  '账户余额、乐币与会员等级不随注销继承',
  '微信绑定将解绑，可用同一手机号重新注册',
]

const STORAGE_KEYS = [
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
    data: { id: 'u-3614', phone, email: '3614@example.test', ...extra },
  })
}

function mockMeNoPhone(extra = {}) {
  getMeResponse = jsonResponse(200, {
    code: 20000,
    data: { id: 'u-3614', phone: '', ...extra },
  })
}

function mockSuccess() {
  postResponse = jsonResponse(200, {
    code: 20000,
    data: { user_id: 'u-3614', cancelled_at: '2026-12-18T00:00:00Z', wx_unbound: false },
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
        <Route path="/my-leases" element={<div>MY_LEASES_STUB</div>} />
        <Route path="/order/:id" element={<div>ORDER_DETAIL_STUB</div>} />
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
  return STORAGE_KEYS.every((key) => !h.storageMap.has(key))
    && !h.sessionMap.has('token')
    && !h.sessionMap.has('wx_accounts_prefetched')
}

async function flushAsync() {
  await act(async () => {
    for (let i = 0; i < 20; i += 1) await Promise.resolve()
  })
}

// 修前形态负例（#3169）：两个输入框 + 空确认文本客户端拦截。若新断言恒真，
// 这个负例必须失败——它证明「确认输入存在且空值点击 0 请求」可被观测到。
function PriorForm() {
  const [confirmText, setConfirmText] = useState('')
  const [password, setPassword] = useState('')
  const handleSubmit = async () => {
    const trimmed = confirmText.trim()
    if (trimmed !== '注销账号') return
    const body = { confirm_text: trimmed }
    if (password) body.password = password
    await api.post('/user/account/cancel', body)
  }
  return (
    <View>
      <Input
        data-testid="account-cancel-confirm-input"
        value={confirmText}
        placeholder="请输入「注销账号」以确认"
        onInput={(e) => setConfirmText(e.target?.value ?? '')}
      />
      <Input
        data-testid="account-cancel-password-input"
        type="password"
        value={password}
        onInput={(e) => setPassword(e.target?.value ?? '')}
      />
      <Button data-testid="prior-form-submit" onClick={handleSubmit}>注销账号</Button>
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
  mockSuccess()
  installRequestMock()
  const mod = await import('../../src/pages/AccountCancel')
  AccountCancel = mod.default
})

afterEach(() => {
  cleanup()
  vi.useRealTimers()
})

describe('AC3614-H5 无确认输入、只读手机号、保留密码框', () => {
  it('renders readonly masked phone, no confirm input, keeps H5 password input and submits {} once', async () => {
    renderErrors = 0
    STORAGE_KEYS.forEach((key) => h.storageMap.set(key, `v-${key}`))
    h.sessionMap.set('token', 'session-token')
    h.sessionMap.set('wx_accounts_prefetched', '1')

    mockMe('13800008926')
    mockSuccess()
    renderCancelPage()

    await waitFor(() =>
      expect(screen.getByTestId('account-cancel-readonly-account').textContent).toContain('138****8926'))

    const noticeHits = NOTICE_ITEMS.filter((text) => screen.queryByText(text) !== null).length
    expect(noticeHits).toBe(4)

    const confirmInputAbsent = screen.queryByTestId('account-cancel-confirm-input') === null
    expect(confirmInputAbsent).toBe(true)

    const readonlyText = screen.getByTestId('account-cancel-readonly-account').textContent
    const maskedPhoneVisible = readonlyText.includes('138****8926')
    expect(maskedPhoneVisible).toBe(true)

    const confirmHint = screen.getByTestId('account-cancel-confirm-hint').textContent
    const hintVisible = confirmHint.includes('将注销手机号 138****8926 绑定的账号，注销后不可恢复')
    expect(hintVisible).toBe(true)

    const passwordInput = screen.getByTestId('account-cancel-password-input')
    const passwordPresent = Boolean(passwordInput) && passwordInput.type === 'password'
    expect(passwordPresent).toBe(true)

    const submitButton = screen.getByTestId('account-cancel-submit')
    const submitHeight = parseFloat(submitButton.style.height || '0')
    expect(submitHeight).toBe(48)
    expect(submitButton.style.margin).toContain('0')

    await submit()
    await waitFor(() => expect(postCalls().length).toBe(1))
    const [url, options] = postCalls()[0]
    const body = JSON.parse(options.body)
    const requestOnClick = String(url).includes('/user/account/cancel')
      && options.method === 'POST'
      && postCalls().length === 1
    const bodyNoForbidden = body && typeof body === 'object'
      && !('phone' in body) && !('account' in body) && !('confirm_text' in body)
      && Object.keys(body).length === 0
    expect(requestOnClick).toBe(true)
    expect(bodyNoForbidden).toBe(true)

    await waitFor(() => expect(h.toast.mock.calls.length).toBe(1))
    const toastCalls = h.toast.mock.calls.length
    const toastText = h.toast.mock.calls[0]?.[0]
    expect(toastText).toBe('账号已注销')
    const tokenCleared = sessionCleared()
    expect(tokenCleared).toBe(true)

    await waitFor(() => expect(h.resetToHome.mock.calls.length).toBe(1), { timeout: 2000 })
    const homeResetCalls = h.resetToHome.mock.calls.length
    expect(homeResetCalls).toBe(1)
    expect(renderErrors).toBe(0)

    console.info('R3_H5_RENDER_ERRORS=0')
    console.info(`R3_H5_CONFIRM_INPUT_ABSENT=${confirmInputAbsent ? 1 : 0}`)
    console.info(`R3_H5_PASSWORD_INPUT_PRESENT=${passwordPresent ? 1 : 0}`)
    console.info(`R3_H5_MASKED_PHONE_VISIBLE=${maskedPhoneVisible ? 1 : 0}`)
    console.info(`R3_H5_CONFIRM_HINT_VISIBLE=${hintVisible ? 1 : 0}`)
    console.info(`R3_H5_NOTICE_ITEMS=${noticeHits}`)
    console.info(`R3_H5_SUBMIT_HEIGHT=${submitHeight}`)
    console.info(`R3_H5_REQUEST_ON_CLICK=${requestOnClick ? 1 : 0}`)
    console.info(`R3_H5_BODY_NO_FORBIDDEN_FIELDS=${bodyNoForbidden ? 1 : 0}`)
    console.info(`R3_H5_TOKEN_CLEARED=${tokenCleared ? 1 : 0}`)
    console.info(`R3_H5_TOAST_CALLS=${toastCalls}`)
    console.info(`R3_H5_HOME_RESET_CALLS=${homeResetCalls}`)
  })

  it('falls back to account identifier when phone is missing or /users/me fails without blocking submit', async () => {
    renderErrors = 0
    mockMeNoPhone({ email: 'fallback-3614@example.test' })
    mockSuccess()
    renderCancelPage()

    await waitFor(() =>
      expect(screen.getByTestId('account-cancel-readonly-account').textContent)
        .toContain('fallback-3614@example.test'))
    const noPhoneHint = screen.getByTestId('account-cancel-confirm-hint').textContent
    expect(noPhoneHint).toContain('未获取到手机号')
    expect(noPhoneHint).toContain('fallback-3614@example.test')
    await submit()
    await waitFor(() => expect(postCalls().length).toBe(1))
    const noPhoneBody = JSON.parse(postCalls()[0][1].body)
    expect(noPhoneBody).toEqual({})
    await waitFor(() => expect(h.toast.mock.calls.length).toBe(1))
    cleanup()

    // /users/me 失败：回退到「当前登录账号」提示且仍可提交。
    h.request.mockClear()
    h.toast.mockClear()
    h.resetToHome.mockClear()
    getMeResponse = new Error('users/me unavailable')
    mockSuccess()
    renderCancelPage()
    await waitFor(() =>
      expect(screen.getByTestId('account-cancel-readonly-account').textContent).toContain('当前登录账号'))
    const failedHint = screen.getByTestId('account-cancel-confirm-hint').textContent
    expect(failedHint).toContain('未获取到手机号')
    await submit()
    await waitFor(() => expect(postCalls().length).toBe(1))
    const failedBody = JSON.parse(postCalls()[0][1].body)
    const fallbackOk = failedBody && Object.keys(failedBody).length === 0 && renderErrors === 0
    expect(fallbackOk).toBe(true)
    console.info(`R3_H5_NO_PHONE_FALLBACK=${fallbackOk ? 1 : 0}`)
  })

  it('PriorForm negative control renders the old confirm input and blocks empty submit with 0 requests', async () => {
    renderErrors = 0
    safeRender(
      <MemoryRouter initialEntries={['/account-cancel']}>
        <PriorForm />
      </MemoryRouter>,
    )
    expect(screen.getByTestId('account-cancel-confirm-input')).toBeTruthy()
    fireEvent.click(screen.getByTestId('prior-form-submit'))
    await flushAsync()
    const priorRequestCount = postCalls().length
    expect(priorRequestCount).toBe(0)
    expect(renderErrors).toBe(0)
    console.info(`R3_H5_PRIOR_FORM_NEGATIVE=${priorRequestCount === 0 ? 1 : 0}`)
  })
})

describe('AC3614-WEAPP 无确认输入、无密码框、直接提交', () => {
  it('does not render password input on weapp and submits {} successfully', async () => {
    renderErrors = 0
    h.env.isMiniProgram = true
    mockMe('13800008926')
    mockSuccess()
    renderCancelPage()

    await waitFor(() =>
      expect(screen.getByTestId('account-cancel-readonly-account').textContent).toContain('138****8926'))

    const confirmInputAbsent = screen.queryByTestId('account-cancel-confirm-input') === null
    const passwordInputAbsent = screen.queryByTestId('account-cancel-password-input') === null
    const maskedPhoneVisible = screen.getByTestId('account-cancel-readonly-account').textContent
      .includes('138****8926')
    expect(confirmInputAbsent).toBe(true)
    expect(passwordInputAbsent).toBe(true)
    expect(maskedPhoneVisible).toBe(true)

    await submit()
    await waitFor(() => expect(postCalls().length).toBe(1))
    const body = JSON.parse(postCalls()[0][1].body)
    const bodyEmpty = body && typeof body === 'object' && Object.keys(body).length === 0
    expect(bodyEmpty).toBe(true)

    await waitFor(() => expect(h.toast.mock.calls.length).toBe(1))
    const success = h.toast.mock.calls[0]?.[0] === '账号已注销' && sessionCleared()
    expect(success).toBe(true)
    await waitFor(() => expect(h.resetToHome.mock.calls.length).toBe(1), { timeout: 2000 })
    expect(renderErrors).toBe(0)

    console.info('R4_WEAPP_RENDER_ERRORS=0')
    console.info(`R4_WEAPP_CONFIRM_INPUT_ABSENT=${confirmInputAbsent ? 1 : 0}`)
    console.info(`R4_WEAPP_PASSWORD_INPUT_ABSENT=${passwordInputAbsent ? 1 : 0}`)
    console.info(`R4_WEAPP_MASKED_PHONE_VISIBLE=${maskedPhoneVisible ? 1 : 0}`)
    console.info(`R4_WEAPP_SUBMIT_BODY_EMPTY=${bodyEmpty ? 1 : 0}`)
    console.info(`R4_WEAPP_SUCCESS=${success ? 1 : 0}`)
  })
})

describe('AC3614-STATE 阻断/错误/终态回归', () => {
  it('renders 40921 order and 40922 bill blockers and jumps to the right routes', async () => {
    mockMe()
    mockError(409, {
      code: 40921,
      message: '存在进行中的订单',
      data: {
        reason: 'active_orders',
        count: 1,
        orders: [{ id: 'ord-3614', order_no: 'T20261203614', status: 'in_lease' }],
      },
    })
    renderCancelPage()
    await submit()
    await waitFor(() => expect(screen.getByTestId('account-cancel-blocking-order')).toBeTruthy())
    const orderBlocker = screen.getByTestId('account-cancel-blocking-order')
    const ordersRendered = orderBlocker.textContent.includes('T20261203614')
      && orderBlocker.textContent.includes('租赁中')
      && !orderBlocker.textContent.includes('in_lease')
    expect(ordersRendered).toBe(true)
    fireEvent.click(screen.getByTestId('account-cancel-go-orders'))
    await waitFor(() => expect(document.body.textContent).toContain('MY_LEASES_STUB'))
    const orderJump = document.body.textContent.includes('MY_LEASES_STUB')
    expect(orderJump).toBe(true)
    cleanup()

    mockError(409, {
      code: 40922,
      message: '存在未结清的账单',
      data: {
        reason: 'unsettled_bills',
        count: 1,
        items: [{ type: 'payment_shortfall', order_id: 'ord-3614', amount: 1200, status: 'pending' }],
      },
    })
    renderCancelPage()
    await submit()
    await waitFor(() => expect(screen.getByTestId('account-cancel-blocking-bill')).toBeTruthy())
    const billBlocker = screen.getByTestId('account-cancel-blocking-bill')
    const billsRendered = billBlocker.textContent.includes('欠款')
      && billBlocker.textContent.includes('¥12.00')
      && billBlocker.textContent.includes('待处理')
    expect(billsRendered).toBe(true)
    fireEvent.click(screen.getByTestId('account-cancel-go-bills'))
    await waitFor(() => expect(document.body.textContent).toContain('ORDER_DETAIL_STUB'))
    const billJump = document.body.textContent.includes('ORDER_DETAIL_STUB')
    expect(billJump).toBe(true)

    console.info(`R4_ORDERS_RENDERED=${ordersRendered ? 1 : 0}`)
    console.info(`R4_ORDER_JUMP=${orderJump ? 1 : 0}`)
    console.info(`R4_BILLS_RENDERED=${billsRendered ? 1 : 0}`)
    console.info(`R4_BILL_JUMP=${billJump ? 1 : 0}`)
  })

  it('keeps 40924/40303 terminal disabled, 50000 retryable, and maps 40923 to H5 inline / weapp top', async () => {
    mockMe()
    mockError(409, { code: 40924, reason: 'iam_forbidden', message: 'IAM forbidden' })
    renderCancelPage()
    await submit()
    await waitFor(() => expect(document.body.textContent).toContain('联系客服'))
    const forbiddenNoRetry = screen.getByTestId('account-cancel-submit').disabled === true
    expect(forbiddenNoRetry).toBe(true)
    cleanup()

    mockError(403, { code: 40303, message: '员工账户不支持自助注销，请联系管理员处理' })
    renderCancelPage()
    await submit()
    await waitFor(() => expect(document.body.textContent).toContain('员工账户不支持自助注销'))
    const staffTerminalDisabled = screen.getByTestId('account-cancel-submit').disabled === true
    expect(staffTerminalDisabled).toBe(true)
    cleanup()

    mockError(502, { code: 50000, message: '注销未完成，请联系客服处理' })
    renderCancelPage()
    await submit()
    await waitFor(() => expect(screen.getByTestId('account-cancel-error')).toBeTruthy())
    const serverErrorRetry = screen.getByTestId('account-cancel-submit').disabled === false
    expect(document.body.textContent).toContain('注销未完成')
    expect(serverErrorRetry).toBe(true)
    cleanup()

    // 40923：H5 有密码框 → 行内错误；weapp 无密码框 → 顶部错误（防御性）。
    h.env.isMiniProgram = false
    mockError(409, { code: 40923, message: '注销确认失败，请重新输入密码' })
    renderCancelPage()
    fireEvent.input(screen.getByTestId('account-cancel-password-input'), { target: { value: 'pw-3614' } })
    await submit()
    await waitFor(() => expect(screen.getByTestId('account-cancel-password-error')).toBeTruthy())
    expect(screen.getByTestId('account-cancel-password-error').textContent).toContain('请重新输入密码')
    cleanup()

    h.env.isMiniProgram = true
    mockError(409, { code: 40923, message: '注销确认失败，请重新输入密码' })
    renderCancelPage()
    await submit()
    await waitFor(() => expect(screen.getByTestId('account-cancel-error')).toBeTruthy())
    expect(screen.queryByTestId('account-cancel-password-input')).toBeNull()
    expect(document.body.textContent).toContain('请重新输入密码')

    console.info(`R4_FORBIDDEN_NO_RETRY=${forbiddenNoRetry && staffTerminalDisabled ? 1 : 0}`)
    console.info(`R4_SERVER_ERROR_RETRY=${serverErrorRetry ? 1 : 0}`)
  })
})
