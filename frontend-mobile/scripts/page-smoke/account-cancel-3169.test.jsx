import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { render, screen, waitFor, fireEvent, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'

// #3169 S2：注销账号页（我的 → 设置 → 注销账号）的渲染 / 交互 / 阻断 / 成功态。
// #3615：注销不再要求输入登录密码（页面无密码框、提交体仅 confirm_text）。
//
// 契约 token 由 console.info 输出（scripts/page-smoke/setup.js 只静音 console.log/debug）：
//   #3169 历史证据 runner 已冻结（pinned commit），当前断言随 #3615 翻转：
//   R2_PASSWORD_INPUT=0（无密码框），R5 仅覆盖 40002/40924/40303/50000。
//   #3615 runner（scripts/verify-3615.sh r2）校验：
//   FRONTEND_PASSWORD_INPUT_ABSENT / FRONTEND_PASSWORD_LABEL_ABSENT /
//   FRONTEND_REQUEST_NO_PASSWORD / FRONTEND_REQUEST_CONFIRM_TEXT /
//   FRONTEND_OLD_PASSWORD_MESSAGE_ABSENT
//   （其余既有 token：R1_* / R2_* / R3_* / R4_* / R5_FORBIDDEN_NO_RETRY /
//     R5_SERVER_ERROR_RETRY / R6_* 保持输出）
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
  }
})

vi.mock('../../src/platform', () => ({
  storage: h.storage,
  session: h.session,
  request: h.request,
  dialog: { toast: h.toast, alert: vi.fn(), confirm: vi.fn() },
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
  env: { apiBaseUrl: '/api', isMiniProgram: false, isDev: false, version: '1.0.0-test' },
}))

const CONFIRM_TEXT = '注销账号'
const NOTICE_ITEMS = [
  '注销后账户立即进入删除状态，且不可恢复',
  '历史订单与发票记录保留，并归属原账户',
  '账户余额、乐币与会员等级不随注销继承',
  '微信绑定将解绑，可用同一手机号重新注册',
]

let AccountCancel
let Setting
let renderErrors = 0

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

function mockSuccess() {
  h.request.mockResolvedValue(jsonResponse(200, {
    code: 20000,
    data: { user_id: 'u-3169', cancelled_at: '2026-12-13T00:00:00Z', wx_unbound: true },
  }))
}

function mockError(status, body) {
  h.request.mockResolvedValue(jsonResponse(status, body))
}

async function typeConfirm(value) {
  fireEvent.input(screen.getByTestId('account-cancel-confirm-input'), { target: { value } })
}

async function submit() {
  fireEvent.click(screen.getByTestId('account-cancel-submit'))
}

beforeEach(async () => {
  vi.clearAllMocks()
  h.storageMap.clear()
  h.sessionMap.clear()
  h.request.mockReset()
  h.toast.mockReset()
  h.resetToHome.mockReset()
  const cancelMod = await import('../../src/pages/AccountCancel')
  AccountCancel = cancelMod.default
  const settingMod = await import('../../src/pages/Setting')
  Setting = settingMod.default
})

afterEach(() => {
  cleanup()
  vi.useRealTimers()
})

describe('#3169 R1 设置页危险入口', () => {
  it('renders the entry outside the agreement card and navigates to the confirm page', async () => {
    renderErrors = 0
    safeRender(
      <MemoryRouter initialEntries={['/setting']}>
        <Routes>
          <Route path="/setting" element={<Setting />} />
          <Route path="/account-cancel" element={<div>ACCOUNT_CANCEL_STUB</div>} />
        </Routes>
      </MemoryRouter>,
    )

    const entry = screen.getByTestId('account-cancel-entry')
    expect(entry).toBeTruthy()
    expect(entry.textContent).toContain('注销账号')

    const agreementList = screen.getByTestId('agreement-list')
    const agreementRows = agreementList.children.length
    expect(agreementRows).toBe(8)
    // 入口必须在协议卡片之外（独立危险区块）。
    expect(agreementList.contains(entry)).toBe(false)
    expect(screen.getByTestId('account-cancel-entry-danger').contains(entry)).toBe(true)

    fireEvent.click(entry)
    await waitFor(() => expect(document.body.textContent).toContain('ACCOUNT_CANCEL_STUB'))

    expect(renderErrors).toBe(0)
    console.info('R1_RENDER_ERRORS=0')
    console.info('R1_ENTRY_PRESENT=1')
    console.info('R1_ENTRY_NAV=1')
    console.info(`R1_AGREEMENT_ROWS=${agreementRows}`)
  })
})

describe('#3169 R2 确认页渲染', () => {
  it('renders notices, the confirm input only (no password input) and the 48px submit button', async () => {
    renderErrors = 0
    mockSuccess()
    renderCancelPage()

    const noticeHits = NOTICE_ITEMS.filter((text) => screen.queryByText(text) !== null).length
    expect(noticeHits).toBe(4)

    expect(screen.getByTestId('account-cancel-confirm-input')).toBeTruthy()
    // #3615：注销不再要求输入登录密码——密码框与「登录密码」标签必须不存在。
    expect(screen.queryByTestId('account-cancel-password-input')).toBeNull()
    expect(document.body.textContent).not.toContain('登录密码')

    const submitButton = screen.getByTestId('account-cancel-submit')
    expect(submitButton).toBeTruthy()
    const submitHeight = parseFloat(submitButton.style.height || '0')
    expect(submitHeight).toBe(48)
    expect(submitButton.textContent).toContain('注销账号')
    expect(submitButton.style.margin).toContain('0')

    expect(renderErrors).toBe(0)
    console.info('R2_RENDER_ERRORS=0')
    console.info(`R2_NOTICE_ITEMS=${noticeHits}`)
    console.info('R2_CONFIRM_INPUT=1')
    console.info('R2_PASSWORD_INPUT=0')
    console.info('R2_SUBMIT_BUTTON=1')
    console.info(`R2_SUBMIT_HEIGHT=${submitHeight}`)
  })
})

describe('#3169 R3 逐字确认客户端拦截', () => {
  it('blocks mismatched confirm text without any request, then submits once on match', async () => {
    mockSuccess()
    renderCancelPage()

    await typeConfirm('注销')
    await submit()
    await waitFor(() => expect(screen.getByTestId('account-cancel-confirm-error')).toBeTruthy())
    expect(screen.getByTestId('account-cancel-confirm-error').textContent).toContain('请输入「注销账号」以确认')
    const callsOnMismatch = h.request.mock.calls.length
    expect(callsOnMismatch).toBe(0)

    await typeConfirm(CONFIRM_TEXT)
    await submit()
    await waitFor(() => expect(h.request.mock.calls.length).toBe(1))
    const callsOnMatch = h.request.mock.calls.length
    expect(callsOnMatch).toBe(1)

    console.info(`R3_NO_REQUEST_ON_MISMATCH=${callsOnMismatch === 0 ? 1 : 0}`)
    console.info('R3_CONFIRM_INLINE_ERROR=1')
    console.info(`R3_REQUEST_ON_MATCH=${callsOnMatch === 1 ? 1 : 0}`)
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

    await typeConfirm(CONFIRM_TEXT)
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

    await typeConfirm(CONFIRM_TEXT)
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

describe('#3169 R5 错误分支 40002 / 40924 / 40303 / 50000（#3615 起移除密码错误/频控/锁定倒计时）', () => {
  it('shows inline confirm error, terminal for IAM refusal / staff accounts, retry for 5xx', async () => {
    // 40002 服务端确认文本错误 → 落确认框下方行内错误，表单保留可重试。
    mockError(400, { code: 40002, message: '请输入「注销账号」以确认' })
    renderCancelPage()
    await typeConfirm(CONFIRM_TEXT)
    await submit()
    await waitFor(() => expect(screen.getByTestId('account-cancel-confirm-error')).toBeTruthy())
    expect(screen.getByTestId('account-cancel-confirm-error').textContent).toContain('请输入「注销账号」以确认')
    expect(screen.getByTestId('account-cancel-submit').disabled).toBe(false)
    cleanup()

    // 40924 IAM 拒绝终止 → 联系客服、不可重试（终态禁用）。
    mockError(409, { code: 40924, reason: 'iam_forbidden', message: 'IAM forbidden' })
    renderCancelPage()
    await typeConfirm(CONFIRM_TEXT)
    await submit()
    await waitFor(() => expect(document.body.textContent).toContain('联系客服'))
    const forbiddenDisabled = screen.getByTestId('account-cancel-submit').disabled
    expect(forbiddenDisabled).toBe(true)
    cleanup()

    // 40303 员工账户 → 终态禁用（不可自助注销）。
    mockError(403, { code: 40303, message: '员工账户不支持自助注销，请联系管理员处理' })
    renderCancelPage()
    await typeConfirm(CONFIRM_TEXT)
    await submit()
    await waitFor(() => expect(document.body.textContent).toContain('员工账户不支持自助注销'))
    const staffDisabled = screen.getByTestId('account-cancel-submit').disabled
    expect(staffDisabled).toBe(true)
    cleanup()

    // 502/50000 → 顶部错误，可重试。
    mockError(502, { code: 50000, message: '注销未完成，请联系客服处理' })
    renderCancelPage()
    await typeConfirm(CONFIRM_TEXT)
    await submit()
    await waitFor(() => expect(screen.getByTestId('account-cancel-error')).toBeTruthy())
    const serverRetryEnabled = screen.getByTestId('account-cancel-submit').disabled === false
    expect(serverRetryEnabled).toBe(true)

    console.info(`R5_FORBIDDEN_NO_RETRY=${forbiddenDisabled ? 1 : 0}`)
    console.info(`R5_STAFF_NO_RETRY=${staffDisabled ? 1 : 0}`)
    console.info(`R5_SERVER_ERROR_RETRY=${serverRetryEnabled ? 1 : 0}`)
  })
})

describe('#3615 无密码注销', () => {
  it('renders no password input and submits only confirm_text', async () => {
    renderErrors = 0
    mockSuccess()
    renderCancelPage()

    const passwordInputAbsent = screen.queryByTestId('account-cancel-password-input') === null
    const bodyText = document.body.textContent || ''
    const passwordLabelAbsent = !bodyText.includes('登录密码')
    const oldPasswordMessageAbsent = !bodyText.includes('请输入登录密码以确认注销')
    expect(passwordInputAbsent).toBe(true)
    expect(passwordLabelAbsent).toBe(true)
    expect(oldPasswordMessageAbsent).toBe(true)

    await typeConfirm(CONFIRM_TEXT)
    await submit()
    await waitFor(() => expect(h.request.mock.calls.length).toBe(1))

    const [url, options] = h.request.mock.calls[0]
    const submitted = JSON.parse(options.body || '{}')
    const requestNoPassword = !Object.prototype.hasOwnProperty.call(submitted, 'password')
    const requestConfirmText = submitted.confirm_text === CONFIRM_TEXT
    expect(String(url)).toContain('/user/account/cancel')
    expect(options.method).toBe('POST')
    expect(requestNoPassword).toBe(true)
    expect(requestConfirmText).toBe(true)

    await waitFor(() => expect(h.toast.mock.calls.length).toBe(1))
    expect(h.toast.mock.calls[0][0]).toBe('账号已注销')
    expect(renderErrors).toBe(0)

    console.info(`FRONTEND_PASSWORD_INPUT_ABSENT=${passwordInputAbsent ? 1 : 0}`)
    console.info(`FRONTEND_PASSWORD_LABEL_ABSENT=${passwordLabelAbsent ? 1 : 0}`)
    console.info(`FRONTEND_REQUEST_NO_PASSWORD=${requestNoPassword ? 1 : 0}`)
    console.info(`FRONTEND_REQUEST_CONFIRM_TEXT=${requestConfirmText ? 1 : 0}`)
    console.info(`FRONTEND_OLD_PASSWORD_MESSAGE_ABSENT=${oldPasswordMessageAbsent ? 1 : 0}`)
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
    await typeConfirm(CONFIRM_TEXT)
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
