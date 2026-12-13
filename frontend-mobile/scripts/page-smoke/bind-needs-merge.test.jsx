import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { writeFileSync } from 'node:fs'
import { render, waitFor, cleanup, fireEvent } from '@testing-library/react'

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

let Bind

beforeEach(async () => {
  vi.clearAllMocks()
  platform.wxLogin.mockResolvedValue('code-1')
  platform.dialog.confirm.mockResolvedValue(true)
  const mod = await import('../../src/pages-weapp/bind/Bind')
  Bind = mod.default
})

afterEach(() => {
  cleanup()
})

const needsMergeConfirm = (ticket) => ({
  code: 40900,
  message: '该微信已绑定其他账户，需要合并',
  data: {
    needs_merge: true,
    existing_user_id: 'u-y',
    target_user_id: 'u-x',
    openid: 'o-1',
    merge_ticket: ticket,
  },
})

describe('Bind page needs_merge (#2445)', () => {
  it('shows the in-page merge confirmation and never claims success before merging', async () => {
    window.history.replaceState({}, '', '/?token=abcd1234abcd1234')
    platform.request.mockImplementation(async (url) => {
      const target = String(url)
      if (target.includes('/auth/wx-accounts?code=code-1')) {
        return jsonResponse({
          code: 20000,
          data: { openid: 'o-1', accounts: [{ user_id: 'u-y' }], exchange_token: 'ex-1' },
        })
      }
      if (target.includes('/wechat-bind/confirm')) {
        return jsonResponse(needsMergeConfirm('ticket-2445'))
      }
      throw new Error(`unexpected request: ${target}`)
    })

    render(<Bind />)

    await waitFor(() => expect(document.body.textContent).toContain('确认合并'))
    expect(document.body.textContent).toContain('原员工账户将被废止')
    expect(document.body.textContent).not.toContain('绑定成功')

    const confirmCall = platform.request.mock.calls.find(([url]) =>
      String(url).includes('/wechat-bind/confirm'))
    expect(confirmCall, 'must call confirm with the exchange token').toBeTruthy()
    const body = JSON.parse(confirmCall[1].body)
    expect(body.exchange_token).toBe('ex-1')
    expect(body.token).toBe('abcd1234abcd1234')
  })

  it('shows success after merge (and does not show the old unreachable 编辑资料 path)', async () => {
    window.history.replaceState({}, '', '/?token=abcd1234abcd1234')
    platform.request.mockImplementation(async (url) => {
      const target = String(url)
      if (target.includes('/auth/wx-accounts?code=code-1')) {
        return jsonResponse({
          code: 20000,
          data: { openid: 'o-1', accounts: [{ user_id: 'u-y' }], exchange_token: 'ex-1' },
        })
      }
      if (target.includes('/wechat-bind/confirm')) {
        return jsonResponse(needsMergeConfirm('ticket-2445'))
      }
      if (target.includes('/wechat-bind/merge')) {
        return jsonResponse({
          code: 20000,
          data: { merged: true, to_user_id: 'u-y', needs_credentials: true, suggested_username: '13900002445' },
        })
      }
      throw new Error(`unexpected request: ${target}`)
    })

    render(<Bind />)
    await waitFor(() => expect(document.body.textContent).toContain('确认合并'))
    const mergeBtn = Array.from(document.querySelectorAll('button, [role="button"]'))
      .find((node) => node.textContent.includes('确认合并'))
    expect(mergeBtn).toBeTruthy()
    fireEvent.click(mergeBtn)

    await waitFor(() => expect(document.body.textContent).toContain('合并成功'))
    expect(document.body.textContent).toContain('切换登录点')
    expect(document.body.textContent).not.toContain('切换身份')
    expect(document.body.textContent).not.toContain('编辑资料')
    const bindCopy = (document.body.textContent.includes('切换登录点')
      && !document.body.textContent.includes('切换身份')) ? 1 : 0
    process.stdout.write(`UI_BIND_COPY=${bindCopy}\n`)

    const mergeCall = platform.request.mock.calls.find(([url]) =>
      String(url).includes('/wechat-bind/merge'))
    expect(mergeCall, 'must call merge with token + ticket').toBeTruthy()
    const body = JSON.parse(mergeCall[1].body)
    expect(body.token).toBe('abcd1234abcd1234')
    expect(body.merge_ticket).toBe('ticket-2445')
  })

  // #2992：合并成功页必须把「合并目标」带到设置页，否则设置页无从判断
  // 「当前会话是不是目标账户」，残留他人 token 时会把凭据写错账户。
  it('passes the merge target to the credentials page (#2992)', async () => {
    window.history.replaceState({}, '', '/?token=abcd1234abcd1234')
    platform.request.mockImplementation(async (url) => {
      const target = String(url)
      if (target.includes('/auth/wx-accounts?code=code-1')) {
        return jsonResponse({
          code: 20000,
          data: { openid: 'o-1', accounts: [{ user_id: 'u-y' }], exchange_token: 'ex-1' },
        })
      }
      if (target.includes('/wechat-bind/confirm')) {
        return jsonResponse(needsMergeConfirm('ticket-2445'))
      }
      if (target.includes('/wechat-bind/merge')) {
        return jsonResponse({
          code: 20000,
          data: { merged: true, to_user_id: 'u-y', needs_credentials: true, suggested_username: '13900002445' },
        })
      }
      throw new Error(`unexpected request: ${target}`)
    })

    render(<Bind />)
    await waitFor(() => expect(document.body.textContent).toContain('确认合并'))
    const mergeBtn = Array.from(document.querySelectorAll('button, [role="button"]'))
      .find((node) => node.textContent.includes('确认合并'))
    fireEvent.click(mergeBtn)

    await waitFor(() => expect(document.body.textContent).toContain('合并成功'))
    const toCredentials = Array.from(document.querySelectorAll('button, [role="button"]'))
      .find((node) => node.textContent.includes('设置登录账号'))
    expect(toCredentials, 'must render the credentials entry').toBeTruthy()
    fireEvent.click(toCredentials)

    const nav = platform.navigation.navigateTo.mock.calls.map(([url]) => String(url))
      .find((url) => url.includes('/credentials/index'))
    expect(nav, 'must navigate to the credentials page').toBeTruthy()

    const hasToUserId = nav.includes('to_user_id=u-y') ? 1 : 0
    const hasUsername = nav.includes('username=13900002445') ? 1 : 0
    // #3243 R5：入口名统一为「切换登录点」（token 名沿用 #2992 合同 R4_*，断言口径已翻转）。
    const keepsSwitch = document.body.textContent.includes('切换登录点') ? 1 : 0
    let mismatch = 0
    if (!hasToUserId) mismatch += 1
    if (!hasUsername) mismatch += 1
    if (!keepsSwitch) mismatch += 1

    const out = [
      `R4_CREDENTIALS_URL_HAS_TO_USER_ID=${hasToUserId}`,
      `R4_CREDENTIALS_URL_HAS_USERNAME=${hasUsername}`,
      `R4_MERGED_COPY_KEEPS_SWITCH=${keepsSwitch}`,
      `R4_MISMATCH=${mismatch}`,
    ].join('\n')
    process.stdout.write(out + '\n')
    if (process.env.R4_TOKEN_FILE) {
      writeFileSync(process.env.R4_TOKEN_FILE, out + '\n')
    }

    expect(nav).toContain('to_user_id=u-y')
    expect(nav).toContain('username=13900002445')
  })
})
