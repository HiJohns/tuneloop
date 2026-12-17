// #3313 R6：H5 旧注册页地址保存失败必须「可见」，不得再静默吞错。
//
// 背景：`POST /api/auth/register` 成功后再补一次 `POST /api/user/addresses`；
// `apiFetch` 对非 2xx 不抛异常，旧实现只 `await` + `catch console.error`，
// 于是地址丢失且用户毫无提示。
//
// 本用例在 jsdom 里真实渲染 H5 `/register`（render + fireEvent），覆盖两态：
//   ① 失败态：地址保存返回 50000 → `dialog.alert` 文案含「收货地址保存失败」，随后仍跳转支付页；
//   ② 对照态：地址保存返回 20000 → 不出现任何告警，同样跳转（防「永远告警」式伪修复）。
// 机器可判定 token：REG_ADDR_H5_CASES_PASS（期望 2）。
import { describe, it, expect, afterEach, beforeEach, afterAll, vi } from 'vitest'
import { render, fireEvent, screen, waitFor, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { dialog } from '../../src/platform'

const emit = (line) => process.stdout.write(`${line}\n`)
// #3562: 注册页新增第二证件类型 Picker（taro-shim 映射为 select），地址用例只定位省/市/区下拉。
const addressSelects = () => Array.from(document.querySelectorAll('select'))
  .filter((sel) => sel.getAttribute('data-testid') !== 'register-second-doc-type-picker')

const jsonResponse = (payload, status = 200) => ({
  ok: status < 400,
  status,
  headers: { get: () => 'application/json' },
  json: async () => payload,
  text: async () => JSON.stringify(payload),
  clone() { return this },
})

// fetch 打桩：注册 + 地址保存；其余交给 smoke 基线 mock（installFetchMock）。
function stubApi({ onAddressPost }) {
  const calls = []
  const baseFetch = global.fetch
  const fetchMock = vi.fn(async (input, init = {}) => {
    const url = String(input)
    const method = String(init.method || 'GET').toUpperCase()
    calls.push({ url, method })
    if (url.includes('/auth/register') && method === 'POST') {
      return jsonResponse({ code: 20000, data: { access_token: 'tok-3313', expires_in: 3600, membership_fee: 99 } })
    }
    if (url.includes('/user/addresses') && method === 'POST') {
      return onAddressPost()
    }
    return baseFetch(input, init)
  })
  vi.stubGlobal('fetch', fetchMock)
  return calls
}

async function fillForm() {
  fireEvent.change(screen.getByPlaceholderText('请输入真实姓名'), { target: { value: '测试会员' } })
  fireEvent.change(screen.getByPlaceholderText('请输入手机号'), { target: { value: '13800139000' } })
  fireEvent.change(screen.getByPlaceholderText('请输入密码'), { target: { value: 'Passw0rd!' } })
  fireEvent.change(screen.getByPlaceholderText('请再次输入密码'), { target: { value: 'Passw0rd!' } })

  const selects = addressSelects()
  expect(selects.length).toBe(2)
  fireEvent.change(selects[0], { target: { value: '上海市' } })
  await waitFor(() => expect(selects[1].options.length).toBeGreaterThan(1))
  fireEvent.change(selects[1], { target: { value: '徐汇区' } })
  // #3558：直辖市无第三级区，第三「区」下拉框不渲染
  expect(addressSelects().length).toBe(2)
  expect(selects[1].value).toBe('徐汇区')
  fireEvent.change(screen.getByPlaceholderText('详细地址'), { target: { value: '五角场' } })
  fireEvent.change(screen.getByPlaceholderText('邮编（选填）'), { target: { value: '200001' } })
}

async function renderRegister() {
  // 协议同意：AgreementCheckbox 挂载时读取同意结果（等价于用户已走完阅读同意流）。
  window.localStorage.setItem('agreement_consent_result', 'agree')
  window.history.replaceState({}, '', '/register')
  const { default: Register } = await import('../../src/pages/Register')
  return render(
    <MemoryRouter initialEntries={['/register']}>
      <Routes>
        <Route path="/register" element={<Register />} />
        <Route path="/payment" element={<div data-testid="payment-page">payment</div>} />
      </Routes>
    </MemoryRouter>
  )
}

// 注册按钮文案为「注  册」（中间两个空格），saving 时为「注册中...」。
const registerButton = () => {
  const btns = Array.from(document.querySelectorAll('button'))
  const target = btns.find(b => String(b.textContent || '').replace(/\s+/g, '') === '注册')
  if (!target) throw new Error('BUTTONS=' + btns.map(b => JSON.stringify(b.textContent)).join('|'))
  return target
}

describe('#3313 H5 注册页地址保存失败必须可见', () => {
  let casesPassed = 0

  beforeEach(() => {
    vi.spyOn(dialog, 'alert').mockImplementation(() => Promise.resolve())
  })

  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
    vi.unstubAllGlobals()
    window.localStorage.clear()
  })

  afterAll(() => {
    emit(`REG_ADDR_H5_CASES_PASS=${casesPassed}`)
  })

  it('失败态：地址 POST 50000 → 告警含「收货地址保存失败」且仍跳转支付页', async () => {
    const calls = stubApi({ onAddressPost: () => jsonResponse({ code: 50000, message: '新增收货地址失败，请稍后重试' }, 500) })
    await renderRegister()
    await fillForm()

    fireEvent.click(registerButton())

    await waitFor(() => expect(dialog.alert).toHaveBeenCalled())
    const messages = dialog.alert.mock.calls.map(([msg]) => String(msg))
    const sawAddressFailure = messages.some(m => m.includes('收货地址保存失败'))
    expect(sawAddressFailure).toBe(true)
    expect(messages.some(m => m.includes('address save failed'))).toBe(false)

    expect(calls.some(c => c.method === 'POST' && c.url.includes('/user/addresses'))).toBe(true)
    await waitFor(() => expect(screen.getByTestId('payment-page')).toBeTruthy())

    if (sawAddressFailure) casesPassed += 1
  })

  it('对照态：地址 POST 20000 → 不告警且跳转支付页', async () => {
    const calls = stubApi({ onAddressPost: () => jsonResponse({ code: 20000, message: '操作成功', data: { id: 'addr-3313' } }) })
    await renderRegister()
    await fillForm()

    fireEvent.click(registerButton())

    await waitFor(() => expect(screen.getByTestId('payment-page')).toBeTruthy())
    const messages = (dialog.alert.mock.calls || []).map(([msg]) => String(msg))
    const sawAddressFailure = messages.some(m => m.includes('收货地址保存失败'))
    expect(sawAddressFailure).toBe(false)
    expect(calls.some(c => c.method === 'POST' && c.url.includes('/user/addresses'))).toBe(true)

    if (!sawAddressFailure) casesPassed += 1
  })
})
