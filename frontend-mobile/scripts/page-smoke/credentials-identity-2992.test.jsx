// #2992：设置登录账号页的「会话主体 == 声明目标」预检 + 提交意图回归。
//
// 现场（修复前）：`Credentials.jsx` 只用 `getToken()` 的**存在性**判断登录态，
// 合并成功页只传 `username`（目标账户的建议用户名）。手机残留前一账户 token 时，
// 用户名/密码被写进**另一个账户**（事故：cust2263 合并成功 → 1390000226/Debug@2027
// 写进了 163 账户）。
//
// 本文件用 jsdom + `render(` / `fireEvent` 做真实渲染与交互，覆盖四个 fixture，
// 并把机器可判定的 R3_* token 写入 `R3_TOKEN_FILE`（verify-2992.sh r3 采集）。
import { describe, it, expect, vi, afterEach, afterAll } from 'vitest'
import { writeFileSync } from 'node:fs'
import { render, waitFor, cleanup, fireEvent } from '@testing-library/react'
import Credentials from '../../src/pages-weapp/credentials/Credentials'
import { dialog } from '../../src/platform'
import { makeToken } from './mock-platform'

const jsonResponse = (body, status = 200) => ({
  ok: status < 400,
  status,
  headers: { get: () => 'application/json' },
  json: async () => body,
  clone() { return this },
})

// 会话主体固定为 user-1（setup.js 的 makeToken()），与 ?to_user_id= 形成对照组。
const TOKEN_SUB = 'user-1'
const token = makeToken()

const flags = {
  blocksForm: 0,
  alertZh: 0,
  clearsToken: 0,
  allowsForm: 0,
  expectPresent: 0,
  expectMatchesToken: 0,
  forbiddenHandled: 0,
  mismatch: 0,
}

const mismatchText = () => document.body.textContent.includes('不是目标账号')
const saveButton = () => [...document.querySelectorAll('button')]
  .find(b => String(b.textContent).includes('保存登录账号'))

async function fillAndSubmit({ username, password }) {
  await waitFor(() => expect(saveButton()).toBeTruthy())
  const inputs = document.querySelectorAll('input')
  fireEvent.input(inputs[0], { target: { value: username } })
  fireEvent.input(inputs[1], { target: { value: password } })
  fireEvent.input(inputs[2], { target: { value: password } })
  fireEvent.click(saveButton())
}

describe('credentials page identity guard (#2992)', () => {
  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
  })

  it('blocks the form and clears the session when ?to_user_id= is another account', async () => {
    const originalFetch = globalThis.fetch
    const calls = []
    globalThis.fetch = vi.fn(async (url, options = {}) => {
      calls.push({ url: String(url), options })
      return jsonResponse({ code: 20000, data: { username: '13900002263', phone: '13900002263' } })
    })
    vi.spyOn(dialog, 'alert').mockResolvedValue(undefined)
    vi.spyOn(dialog, 'confirm').mockResolvedValue(true)
    window.history.replaceState({}, '', '/credentials?username=13900002263&to_user_id=user-2')

    render(<Credentials />)

    await waitFor(() => expect(mismatchText()).toBe(true))
    if (!saveButton()) flags.blocksForm = 1
    if (mismatchText()) flags.alertZh = 1
    if (!window.localStorage.getItem('token')) flags.clearsToken = 1
    if (calls.some(c => c.options.method === 'PUT')) flags.mismatch += 1
    if (saveButton()) flags.mismatch += 1

    globalThis.fetch = originalFetch
  })

  it('allows the form and sends expect_iam_sub when the declared target matches', async () => {
    const originalFetch = globalThis.fetch
    const calls = []
    globalThis.fetch = vi.fn(async (url, options = {}) => {
      calls.push({ url: String(url), options })
      if ((options.method || 'GET') === 'GET') {
        return jsonResponse({ code: 20000, data: { username: '13800002446', phone: '13800002446' } })
      }
      return jsonResponse({ code: 20000, data: { relogin: true } })
    })
    vi.spyOn(dialog, 'alert').mockResolvedValue(undefined)
    vi.spyOn(dialog, 'confirm').mockResolvedValue(true)
    window.history.replaceState({}, '', `/credentials?username=newuser2992&to_user_id=${TOKEN_SUB}`)

    render(<Credentials />)

    await waitFor(() => expect(saveButton()).toBeTruthy())
    if (!mismatchText()) flags.allowsForm = 1
    await fillAndSubmit({ username: 'newuser2992', password: 'Abcd1234' })

    await waitFor(() => {
      const put = calls.find(c => c.options.method === 'PUT')
      expect(put, 'must PUT /users/me').toBeTruthy()
      const body = JSON.parse(put.options.body)
      if (body.expect_iam_sub) flags.expectPresent = 1
      if (body.expect_iam_sub === TOKEN_SUB) flags.expectMatchesToken = 1
      expect(body.expect_iam_sub).toBe(TOKEN_SUB)
    })

    globalThis.fetch = originalFetch
  })

  it('falls back to the session subject when no target is declared', async () => {
    const originalFetch = globalThis.fetch
    const calls = []
    globalThis.fetch = vi.fn(async (url, options = {}) => {
      calls.push({ url: String(url), options })
      if ((options.method || 'GET') === 'GET') {
        return jsonResponse({ code: 20000, data: { username: '13800002446', phone: '13800002446' } })
      }
      return jsonResponse({ code: 20000, data: { relogin: true } })
    })
    vi.spyOn(dialog, 'alert').mockResolvedValue(undefined)
    vi.spyOn(dialog, 'confirm').mockResolvedValue(true)
    window.history.replaceState({}, '', '/credentials')

    render(<Credentials />)

    await waitFor(() => expect(saveButton()).toBeTruthy())
    await fillAndSubmit({ username: 'newuser2992', password: 'Abcd1234' })

    await waitFor(() => {
      const put = calls.find(c => c.options.method === 'PUT')
      expect(put, 'must PUT /users/me').toBeTruthy()
      const body = JSON.parse(put.options.body)
      if (body.expect_iam_sub) flags.expectPresent = 1
      if (body.expect_iam_sub === TOKEN_SUB) flags.expectMatchesToken = 1
      expect(body.expect_iam_sub).toBe(TOKEN_SUB)
    })

    globalThis.fetch = originalFetch
  })

  it('handles 40304 by clearing the session instead of retrying', async () => {
    const originalFetch = globalThis.fetch
    const calls = []
    globalThis.fetch = vi.fn(async (url, options = {}) => {
      calls.push({ url: String(url), options })
      if ((options.method || 'GET') === 'GET') {
        return jsonResponse({ code: 20000, data: { username: '13800002446', phone: '13800002446' } })
      }
      return jsonResponse({ code: 40304, message: '当前登录的账号不是目标账号，请重新登录后再设置' }, 403)
    })
    vi.spyOn(dialog, 'alert').mockResolvedValue(undefined)
    vi.spyOn(dialog, 'confirm').mockResolvedValue(true)
    window.history.replaceState({}, '', `/credentials?username=newuser2992&to_user_id=${TOKEN_SUB}`)

    render(<Credentials />)

    await waitFor(() => expect(saveButton()).toBeTruthy())
    await fillAndSubmit({ username: 'newuser2992', password: 'Abcd1234' })

    await waitFor(() => expect(mismatchText()).toBe(true))
    const puts = calls.filter(c => c.options.method === 'PUT')
    const cleared = !window.localStorage.getItem('token')
    if (puts.length === 1 && cleared && mismatchText() && !saveButton()) flags.forbiddenHandled = 1
    if (puts.length !== 1) flags.mismatch += 1

    globalThis.fetch = originalFetch
  })
})

afterAll(() => {
  const out = [
    `R3_MISMATCH_BLOCKS_FORM=${flags.blocksForm}`,
    `R3_MISMATCH_ALERT_ZH=${flags.alertZh}`,
    `R3_MISMATCH_CLEARS_TOKEN=${flags.clearsToken}`,
    `R3_MATCH_ALLOWS_FORM=${flags.allowsForm}`,
    `R3_PUT_EXPECT_PRESENT=${flags.expectPresent}`,
    `R3_PUT_EXPECT_MATCHES_TOKEN=${flags.expectMatchesToken}`,
    `R3_FORBIDDEN_40304_HANDLED=${flags.forbiddenHandled}`,
    `R3_MISMATCH=${flags.mismatch}`,
  ].join('\n')
  process.stdout.write(out + '\n')
  if (process.env.R3_TOKEN_FILE) {
    writeFileSync(process.env.R3_TOKEN_FILE, out + '\n')
  }
  // 断言失败时也留下 token，便于区分「行为错误」与「未执行到断言」。
  expect(token.split('.').length).toBe(3)
})
