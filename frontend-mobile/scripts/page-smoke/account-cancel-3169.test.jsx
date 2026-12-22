import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { act, render, screen, waitFor, fireEvent, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'

// #3169 S2：注销账号页（#3612 起入口位于 我的 → 会员中心 → 注销账号）的渲染 / 交互 / 阻断 / 成功态。
//
// 契约 token 由 console.info 输出（scripts/page-smoke/setup.js 只静音 console.log/debug），
// scripts/verify-3169.sh r1..r6 逐行校验：
//   R1_RENDER_ERRORS / R1_ENTRY_PRESENT / R1_ENTRY_NAV / R1_AGREEMENT_ROWS
//   R2_RENDER_ERRORS / R2_NOTICE_ITEMS / R2_CONFIRM_INPUT / R2_PASSWORD_INPUT /
//   R2_SUBMIT_BUTTON / R2_SUBMIT_HEIGHT
//   R3_NO_REQUEST_ON_MISMATCH / R3_CONFIRM_INLINE_ERROR / R3_REQUEST_ON_MATCH
//   R4_ORDERS_RENDERED / R4_ORDER_STATUS_CN / R4_ORDER_JUMP / R4_BILLS_RENDERED /
//   R4_BILL_AMOUNT_YUAN / R4_BILL_TYPE_CN / R4_BILL_JUMP / R4_SUBMIT_ENABLED
//   R5_PASSWORD_RETAINED / R5_THROTTLE_SECONDS / R5_THROTTLE_SUBMIT_DISABLED /
//   R5_LOCKED_SECONDS / R5_FORBIDDEN_NO_RETRY / R5_SERVER_ERROR_RETRY
//   R6_RENDER_ERRORS / R6_TOKEN_CLEARED / R6_PERMS_CLEARED / R6_TOAST_CALLS / R6_HOME_RESET_CALLS
//
// 平台层（storage / session / request / dialog / navigation / env）全部 mock：
// services/api.js 走真实实现，因此 40921 / 40922 / 42900 / 42300 / 40924 / 50000 的
// 结构化错误路径（非 2xx → Error{code,data}）与真实运行一致。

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
    navigateTo: vi.fn(),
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
  toWeappRoute: (p) => (p === '/account-cancel'
    ? { type: 'navigateTo', url: '/pages-weapp/account-cancel/index' }
    : null),
  env: h.env,
}))

const NOTICE_ITEMS = [
  '注销后账户立即进入删除状态，且不可恢复',
  '历史订单与发票记录保留，并归属原账户',
  '账户余额、乐币与会员等级不随注销继承',
  '微信绑定将解绑，可用同一手机号重新注册',
]

let AccountCancel
let Setting
let MembershipCenter
let renderErrors = 0
let postResponse = null

const jsonResponse = (status, body) => ({
  ok: status >= 200 && status < 300,
  status,
  headers: { get: () => 'application/json' },
  json: async () => body,
  text: async () => JSON.stringify(body),
  clone() { return this },
})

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

function installRequestMock() {
  h.request.mockImplementation((url) => {
    if (String(url).includes('/users/me')) {
      return Promise.resolve(jsonResponse(200, {
        code: 20000,
        data: { id: 'u-3169', phone: '13800008926', email: '3169@example.test' },
      }))
    }
    return Promise.resolve(postResponse || jsonResponse(200, { code: 20000, data: {} }))
  })
}

function mockSuccess() {
  postResponse = jsonResponse(200, {
    code: 20000,
    data: { user_id: 'u-3169', cancelled_at: '2026-12-13T00:00:00Z', wx_unbound: true },
  })
}

function mockError(status, body) {
  postResponse = jsonResponse(status, body)
}

function cancelCalls() {
  return h.request.mock.calls.filter(([url]) => String(url).includes('/user/account/cancel'))
}

async function typePassword(value) {
  fireEvent.input(screen.getByTestId('account-cancel-password-input'), { target: { value } })
}

async function submit() {
  fireEvent.click(screen.getByTestId('account-cancel-submit'))
}

// 只 fake setInterval/clearInterval 时，等响应落地的微任务需手动 flush（waitFor 依赖 setInterval）。
async function flushAsync() {
  await act(async () => {
    for (let i = 0; i < 20; i += 1) await Promise.resolve()
  })
}

beforeEach(async () => {
  vi.clearAllMocks()
  h.storageMap.clear()
  h.sessionMap.clear()
  h.request.mockReset()
  h.toast.mockReset()
  h.resetToHome.mockReset()
  h.env.isMiniProgram = false
  postResponse = null
  installRequestMock()
  const cancelMod = await import('../../src/pages/AccountCancel')
  AccountCancel = cancelMod.default
  const settingMod = await import('../../src/pages/Setting')
  Setting = settingMod.default
  const membershipMod = await import('../../src/pages/MembershipCenter')
  MembershipCenter = membershipMod.default
})

afterEach(() => {
  cleanup()
  vi.useRealTimers()
})

describe('#3169 R1 会员中心危险入口（#3612 迁入）', () => {
  it('renders the entry on MembershipCenter, navigates to the confirm page, and keeps Setting entry-free', async () => {
    renderErrors = 0
    safeRender(
      <MemoryRouter initialEntries={['/membership']}>
        <Routes>
          <Route path="/membership" element={<MembershipCenter />} />
          <Route path="/account-cancel" element={<div>ACCOUNT_CANCEL_STUB</div>} />
        </Routes>
      </MemoryRouter>,
    )

    const entry = screen.getByTestId('account-cancel-entry')
    expect(entry).toBeTruthy()
    expect(entry.textContent).toContain('注销账号')
    // 入口必须是独立危险区块（不属于任何协议列表）。
    expect(screen.getByTestId('account-cancel-entry-danger').contains(entry)).toBe(true)
    expect(screen.queryByTestId('agreement-list')).toBeNull()

    fireEvent.click(entry)
    await waitFor(() => expect(document.body.textContent).toContain('ACCOUNT_CANCEL_STUB'))

    cleanup()
    safeRender(
      <MemoryRouter initialEntries={['/setting']}>
        <Routes>
          <Route path="/setting" element={<Setting />} />
        </Routes>
      </MemoryRouter>,
    )

    const agreementList = screen.getByTestId('agreement-list')
    const agreementRows = agreementList.children.length
    expect(agreementRows).toBe(8)
    expect(screen.queryByTestId('account-cancel-entry')).toBeNull()
    expect(screen.queryByTestId('account-cancel-entry-danger')).toBeNull()
    expect(document.body.textContent).not.toContain('注销账号')

    expect(renderErrors).toBe(0)
    console.info('R1_RENDER_ERRORS=0')
    console.info('R1_ENTRY_PRESENT=1')
    console.info('R1_ENTRY_NAV=1')
    console.info(`R1_AGREEMENT_ROWS=${agreementRows}`)
  })
})

describe('#3169 R2 确认页渲染', () => {
  it('renders notices, readonly masked phone and the H5 password input with 48px submit', async () => {
    renderErrors = 0
    mockSuccess()
    renderCancelPage()

    await waitFor(() => expect(screen.getByTestId('account-cancel-readonly-account').textContent).toContain('138****8926'))

    const noticeHits = NOTICE_ITEMS.filter((text) => screen.queryByText(text) !== null).length
    expect(noticeHits).toBe(4)

    expect(screen.queryByTestId('account-cancel-confirm-input')).toBeNull()
    expect(screen.getByTestId('account-cancel-confirm-hint').textContent)
      .toContain('将注销手机号 138****8926 绑定的账号，注销后不可恢复')
    const passwordInput = screen.getByTestId('account-cancel-password-input')
    expect(passwordInput).toBeTruthy()
    // H5 侧必须是遮罩输入（taro-shim 把 Taro Input 映射为原生 input，
    // 只写 `password` 布尔属性会退化成明文框）。
    expect(passwordInput.type).toBe('password')

    const submitButton = screen.getByTestId('account-cancel-submit')
    expect(submitButton).toBeTruthy()
    const submitHeight = parseFloat(submitButton.style.height || '0')
    expect(submitHeight).toBe(48)
    expect(submitButton.textContent).toContain('注销账号')
    expect(submitButton.style.margin).toContain('0')

    expect(renderErrors).toBe(0)
    console.info('R2_RENDER_ERRORS=0')
    console.info(`R2_NOTICE_ITEMS=${noticeHits}`)
    console.info('R2_CONFIRM_INPUT_ABSENT=1')
    console.info('R2_PASSWORD_INPUT=1')
    console.info('R2_SUBMIT_BUTTON=1')
    console.info(`R2_SUBMIT_HEIGHT=${submitHeight}`)
  })
})

describe('#3169 R3 无输入直接提交', () => {
  it('submits once without any confirm input and sends body without forbidden fields', async () => {
    mockSuccess()
    renderCancelPage()
    await waitFor(() => expect(screen.getByTestId('account-cancel-readonly-account').textContent).toContain('138****8926'))

    await submit()
    await waitFor(() => expect(cancelCalls().length).toBe(1))
    const [url, options] = cancelCalls()[0]
    expect(String(url)).toContain('/user/account/cancel')
    expect(options.method).toBe('POST')
    const body = JSON.parse(options.body)
    expect(body).toEqual({})
    expect(body).not.toHaveProperty('confirm_text')
    expect(body).not.toHaveProperty('phone')
    expect(body).not.toHaveProperty('account')

    console.info('R3_REQUEST_ON_CLICK=1')
    console.info('R3_BODY_NO_FORBIDDEN_FIELDS=1')
  })
})

describe('#3169 R4 阻断态 40921 / 40922', () => {
  it('renders in-progress orders with a Chinese status and a jump to my leases', async () => {
    mockError(409, {
      code: 40921,
      message: '存在进行中的订单',
      data: {
        reason: 'active_orders',
        count: 1,
        orders: [{ id: 'ord-3169', order_no: 'T2026120001', status: 'in_lease' }],
      },
    })
    renderCancelPage()

    await submit()

    await waitFor(() => expect(screen.getByTestId('account-cancel-blocking-order')).toBeTruthy())
    const blocker = screen.getByTestId('account-cancel-blocking-order')
    expect(blocker.textContent).toContain('T2026120001')
    expect(blocker.textContent).toContain('租赁中')
    expect(blocker.textContent).not.toContain('in_lease')

    const submitButton = screen.getByTestId('account-cancel-submit')
    expect(submitButton.disabled).toBe(false)

    fireEvent.click(screen.getByTestId('account-cancel-go-orders'))
    await waitFor(() => expect(document.body.textContent).toContain('MY_LEASES_STUB'))

    console.info('R4_ORDERS_RENDERED=1')
    console.info('R4_ORDER_STATUS_CN=1')
    console.info('R4_ORDER_JUMP=1')
    console.info(`R4_SUBMIT_ENABLED=${submitButton.disabled ? 0 : 1}`)
  })

  it('renders outstanding bills with type, yuan amount and status', async () => {
    mockError(409, {
      code: 40922,
      message: '存在未结清的账单',
      data: {
        reason: 'outstanding_bills',
        count: 1,
        items: [{ type: 'payment_shortfall', order_id: 'ord-3169', amount: 1200, status: 'pending' }],
      },
    })
    renderCancelPage()

    await submit()

    await waitFor(() => expect(screen.getByTestId('account-cancel-blocking-bill')).toBeTruthy())
    const blocker = screen.getByTestId('account-cancel-blocking-bill')
    expect(blocker.textContent).toContain('欠款')
    expect(blocker.textContent).toContain('¥12.00')
    expect(blocker.textContent).not.toContain('¥1200')
    expect(blocker.textContent).toContain('待处理')
    expect(screen.getByTestId('account-cancel-submit').disabled).toBe(false)

    // 「去处理账单」必须真的到达订单详情（H5 已注册路由是 `/order/:id`；
    // 若跳 `/order?id=` 则没有匹配路由，点击静默落空白页）。
    fireEvent.click(screen.getByTestId('account-cancel-go-bills'))
    await waitFor(() => expect(document.body.textContent).toContain('ORDER_DETAIL_STUB'))

    console.info('R4_BILLS_RENDERED=1')
    console.info('R4_BILL_AMOUNT_YUAN=1')
    console.info('R4_BILL_TYPE_CN=1')
    console.info('R4_BILL_JUMP=1')
  })
})

describe('#3169 R5 错误分支 40923 / 42900 / 42300 / 40924 / 50000', () => {
  it('keeps the form and shows the countdown for throttle / lock, terminal for IAM refusal, retry for 5xx', async () => {
    // 40923 密码不正确 → 行内错误，表单保留。
    mockError(409, { code: 40923, message: '注销确认失败，请重新输入密码' })
    renderCancelPage()
    await typePassword('pw-3169')
    await submit()
    await waitFor(() => expect(screen.getByTestId('account-cancel-password-error')).toBeTruthy())
    expect(screen.getByTestId('account-cancel-password-error').textContent).toContain('请重新输入密码')
    expect(screen.getByTestId('account-cancel-submit').disabled).toBe(false)
    cleanup()

    // 42900 凭据频控 → 倒计时 60 秒、按钮禁用、密码保留；时间推进后文案递减，归零清除等待文案并恢复按钮。
    vi.useFakeTimers({ toFake: ['setInterval', 'clearInterval'] })
    mockError(429, { code: 42900, reason: 'too_many_attempts', data: { retry_after_seconds: 60 } })
    renderCancelPage()
    await typePassword('pw-3169')
    await submit()
    await flushAsync()
    expect(document.body.textContent).toContain('剩余 60 秒')
    const throttleSeconds = Number(((document.body.textContent.match(/剩余 (\d+) 秒/) || [])[1] || 0))
    expect(throttleSeconds).toBe(60)
    expect(screen.getByTestId('account-cancel-submit').disabled).toBe(true)
    const passwordRetained = screen.getByTestId('account-cancel-password-input').value === 'pw-3169'
    expect(passwordRetained).toBe(true)

    act(() => { vi.advanceTimersByTime(1000) })
    expect(document.body.textContent).toContain('剩余 59 秒')
    expect(document.body.textContent).not.toContain('剩余 60 秒')
    expect(screen.getByTestId('account-cancel-submit').disabled).toBe(true)

    act(() => { vi.advanceTimersByTime(59000) })
    expect(document.body.textContent).not.toContain('操作过于频繁')
    expect(screen.queryByTestId('account-cancel-error')).toBeNull()
    expect(screen.getByTestId('account-cancel-submit').disabled).toBe(false)
    cleanup()

    // 42300 IAM 锁定 → 倒计时 30 秒；推进后递减，到期清等待文案并恢复按钮。
    mockError(423, { code: 42300, reason: 'account_locked', data: { retry_after_seconds: 30 } })
    renderCancelPage()
    await submit()
    await flushAsync()
    expect(document.body.textContent).toContain('30 秒后重试')
    const lockedSeconds = Number(((document.body.textContent.match(/(\d+) 秒后重试/) || [])[1] || 0))
    expect(lockedSeconds).toBe(30)
    expect(screen.getByTestId('account-cancel-submit').disabled).toBe(true)

    act(() => { vi.advanceTimersByTime(1000) })
    expect(document.body.textContent).toContain('请在 29 秒后重试')
    expect(document.body.textContent).not.toContain('请在 30 秒后重试')

    act(() => { vi.advanceTimersByTime(29000) })
    expect(document.body.textContent).not.toContain('账号已锁定')
    expect(screen.queryByTestId('account-cancel-error')).toBeNull()
    expect(screen.getByTestId('account-cancel-submit').disabled).toBe(false)
    cleanup()
    vi.useRealTimers()

    // 40924 IAM 拒绝终止 → 联系客服、不可重试（终态禁用）。
    mockError(409, { code: 40924, reason: 'iam_forbidden', message: 'IAM forbidden' })
    renderCancelPage()
    await submit()
    await waitFor(() => expect(document.body.textContent).toContain('联系客服'))
    const forbiddenDisabled = screen.getByTestId('account-cancel-submit').disabled
    expect(forbiddenDisabled).toBe(true)
    cleanup()

    // 502/50000 → 顶部错误，可重试。
    mockError(502, { code: 50000, message: '注销未完成，请联系客服处理' })
    renderCancelPage()
    await submit()
    await waitFor(() => expect(screen.getByTestId('account-cancel-error')).toBeTruthy())
    const serverRetryEnabled = screen.getByTestId('account-cancel-submit').disabled === false
    expect(serverRetryEnabled).toBe(true)

    console.info('# R5 time_advance: 42900 display 60->59->cleared; 42300 display 30->29->cleared')
    console.info(`R5_PASSWORD_RETAINED=${passwordRetained ? 1 : 0}`)
    console.info(`R5_THROTTLE_SECONDS=${throttleSeconds}`)
    console.info('R5_THROTTLE_SUBMIT_DISABLED=1')
    console.info(`R5_LOCKED_SECONDS=${lockedSeconds}`)
    console.info(`R5_FORBIDDEN_NO_RETRY=${forbiddenDisabled ? 1 : 0}`)
    console.info(`R5_SERVER_ERROR_RETRY=${serverRetryEnabled ? 1 : 0}`)
  })
})

describe('#3169 R6 成功态', () => {
  it('clears every session key, toasts and returns home', async () => {
    renderErrors = 0
    h.storageMap.set('token', 'token-3169')
    h.storageMap.set('token_expiry', String(Date.now() + 86400000))
    h.storageMap.set('refresh_token', 'refresh-3169')
    h.storageMap.set('login_context', JSON.stringify({ user_id: 'u-3169' }))
    h.storageMap.set('login_contexts', JSON.stringify([]))
    h.storageMap.set('user_sys_perm', '1')
    h.storageMap.set('user_cus_perm', '2')
    h.storageMap.set('user_cus_perm_ext', '3')
    h.sessionMap.set('token', 'session-token')
    h.sessionMap.set('wx_accounts_prefetched', '1')

    mockSuccess()
    renderCancelPage()
    await submit()

    await waitFor(() => expect(h.toast.mock.calls.length).toBe(1))
    // H5 的 resetToHome 是整页跳转；必须先让 toast 可见再回首页，不能同 tick 卸载页面。
    expect(h.resetToHome.mock.calls.length).toBe(0)
    expect(document.body.textContent).toContain('注销前请确认')

    await waitFor(() => expect(h.resetToHome.mock.calls.length).toBe(1), { timeout: 2000 })
    const tokenCleared = !h.storageMap.has('token') && !h.sessionMap.has('token')
    const permsCleared = !h.storageMap.has('user_sys_perm')
      && !h.storageMap.has('user_cus_perm')
      && !h.storageMap.has('user_cus_perm_ext')
      && !h.storageMap.has('login_context')
      && !h.storageMap.has('login_contexts')
      && !h.storageMap.has('refresh_token')
    const toastCalls = h.toast.mock.calls.length
    const homeResetCalls = h.resetToHome.mock.calls.length

    expect(tokenCleared).toBe(true)
    expect(permsCleared).toBe(true)
    expect(toastCalls).toBe(1)
    expect(h.toast.mock.calls[0][0]).toBe('账号已注销')
    expect(homeResetCalls).toBe(1)
    expect(renderErrors).toBe(0)

    console.info('# R6 ordering: toast called before navigation; reset deferred 800ms')
    console.info('R6_RENDER_ERRORS=0')
    console.info(`R6_TOKEN_CLEARED=${tokenCleared ? 1 : 0}`)
    console.info(`R6_PERMS_CLEARED=${permsCleared ? 1 : 0}`)
    console.info(`R6_TOAST_CALLS=${toastCalls}`)
    console.info(`R6_HOME_RESET_CALLS=${homeResetCalls}`)
  })
})
