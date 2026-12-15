// #3528 R1：H5 注册页「密码」「确认密码」必须掩码显示。
//
// 背景：Taro `<Input password>` 在 H5 经 taro-shim 映射；修前 `Input = 'input'`（字符串），
// password 被当普通 DOM 属性透传，浏览器渲染为文本框。修复后 taro-shim 的 Input 组件
// 剥离 password 并把真值映射为 DOM `type="password"`，且保留既有 props/type/ref。
//
// 机器可判定 token 对齐计划 `## Evidence Contract` R1 行：
//   R1_SHIM_PASSWORD_TYPE / R1_SHIM_PASSWORD_ATTR_STRIPPED / R1_SHIM_TYPE_PRESERVED /
//   R1_SHIM_REF_DOM / R1_LEGACY_PASSWORD_PROP_UNMASKED / R1_REGISTER_PASSWORD_TYPE /
//   R1_REGISTER_CONFIRM_TYPE / R1_REGISTER_TEXT_INPUT_UNMASKED / R1_REGISTER_SUBMIT_OK
import { appendFileSync } from 'node:fs'
import React, { createRef } from 'react'
import { describe, it, expect, vi, afterEach, beforeEach } from 'vitest'
import { render, fireEvent, screen, waitFor, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation } from 'react-router-dom'
import { Input } from '../../src/taro-shim'
import { dialog } from '../../src/platform'

const emit = (line) => {
  process.stdout.write(`${line}\n`)
  const target = typeof process !== 'undefined' && process.env ? process.env.VERIFY_TOKEN_FILE : ''
  if (target) {
    try { appendFileSync(target, `${line}\n`) } catch { /* evidence mirror is best-effort */ }
  }
}

const jsonResponse = (payload, status = 200) => ({
  ok: status < 400,
  status,
  headers: { get: () => 'application/json' },
  json: async () => payload,
  text: async () => JSON.stringify(payload),
  clone() { return this },
})

const LocationProbe = () => {
  const loc = useLocation()
  return <div data-testid="route-probe">{`${loc.pathname}${loc.search}`}</div>
}

const registerButton = () => {
  const btns = Array.from(document.querySelectorAll('button'))
  const target = btns.find(b => String(b.textContent || '').replace(/\s+/g, '') === '注册')
  if (!target) throw new Error('BUTTONS=' + btns.map(b => JSON.stringify(b.textContent)).join('|'))
  return target
}

describe('R1 H5 注册页密码掩码 + taro-shim Input password 映射', () => {
  beforeEach(() => {
    vi.spyOn(dialog, 'alert').mockImplementation(() => Promise.resolve())
  })

  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
    vi.unstubAllGlobals()
    window.localStorage.clear()
  })

  it('R1 shim: <Input password> 渲染 type=password 且不透传 password 属性', () => {
    const { container } = render(<Input password placeholder="pw" />)
    const input = container.querySelector('input')
    expect(input).toBeTruthy()
    expect(input.type).toBe('password')
    expect(input.getAttribute('password')).toBeNull()
    emit('R1_SHIM_PASSWORD_TYPE=1')
    emit('R1_SHIM_PASSWORD_ATTR_STRIPPED=1')
  })

  it('R1 shim: 保留显式 type / 普通 Input，password 优先于显式 type', () => {
    const { container: ordinary } = render(<Input />)
    const { container: numberInput } = render(<Input type="number" />)
    const { container: explicit } = render(<Input password type="text" />)
    expect(ordinary.querySelector('input').type).toBe('text')
    expect(numberInput.querySelector('input').type).toBe('number')
    expect(explicit.querySelector('input').type).toBe('password')
    cleanup()
    emit('R1_SHIM_TYPE_PRESERVED=1')
  })

  it('R1 shim: ref 透传到真实 HTMLInputElement', () => {
    const ref = createRef()
    render(<Input ref={ref} />)
    expect(ref.current).toBeInstanceOf(HTMLInputElement)
    emit('R1_SHIM_REF_DOM=1')
  })

  it('R1 负例：旧形态字符串 input 带 password prop 仍为非 password type', () => {
    const errorSpy = vi.spyOn(console, 'error').mockImplementation(() => {})
    const { container } = render(React.createElement('input', { password: true, 'data-testid': 'legacy' }))
    const legacy = container.querySelector('input')
    expect(legacy).toBeTruthy()
    expect(legacy.type).not.toBe('password')
    expect(legacy.type).toBe('text')
    errorSpy.mockRestore()
    emit('R1_LEGACY_PASSWORD_PROP_UNMASKED=1')
  })

  it('R1 页面：/register 密码/确认密码掩码、非密码框仍明文、提交含密码并跳转支付', async () => {
    window.localStorage.setItem('agreement_consent_result', 'agree')
    const calls = []
    const baseFetch = global.fetch
    vi.stubGlobal('fetch', vi.fn(async (input, init = {}) => {
      const url = String(input)
      const method = String(init.method || 'GET').toUpperCase()
      calls.push({ url, method, body: init.body })
      if (url.includes('/auth/register') && method === 'POST') {
        return jsonResponse({ code: 20000, data: { access_token: 'tok-3528', expires_in: 3600, membership_fee: 99 } })
      }
      return baseFetch(input, init)
    }))

    window.history.replaceState({}, '', '/register')
    const { default: Register } = await import('../../src/pages/Register')
    render(
      <MemoryRouter initialEntries={['/register']}>
        <Routes>
          <Route path="/register" element={<Register />} />
          <Route path="/payment" element={<LocationProbe />} />
        </Routes>
      </MemoryRouter>
    )

    const passwordInput = screen.getByPlaceholderText('请输入密码')
    const confirmInput = screen.getByPlaceholderText('请再次输入密码')
    const nameInput = screen.getByPlaceholderText('请输入真实姓名')
    expect(passwordInput.type).toBe('password')
    expect(confirmInput.type).toBe('password')
    expect(nameInput.type).toBe('text')
    emit('R1_REGISTER_PASSWORD_TYPE=1')
    emit('R1_REGISTER_CONFIRM_TYPE=1')
    emit('R1_REGISTER_TEXT_INPUT_UNMASKED=1')

    fireEvent.change(nameInput, { target: { value: '测试会员' } })
    fireEvent.change(screen.getByPlaceholderText('请输入手机号'), { target: { value: '13800138000' } })
    fireEvent.change(passwordInput, { target: { value: 'Passw0rd!' } })
    fireEvent.change(confirmInput, { target: { value: 'Passw0rd!' } })

    await waitFor(() => expect(registerButton().disabled).toBe(false))
    fireEvent.click(registerButton())

    await waitFor(() => expect(screen.getByTestId('route-probe').textContent).toBe('/payment?type=membership&amount=9900'))
    const registerCall = calls.find(c => c.method === 'POST' && c.url.includes('/auth/register'))
    expect(registerCall).toBeTruthy()
    const body = JSON.parse(registerCall.body)
    expect(body.password).toBe('Passw0rd!')
    expect(body.name).toBe('测试会员')
    emit('R1_REGISTER_SUBMIT_OK=1')
  })
})
