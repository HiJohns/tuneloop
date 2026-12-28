// #3377 (S5 of #3370)：会员中心 / 注册 / 发票 —— H5 定高 ScrollView 缺 overflowY 的渲染契约。
//
// 平台事实：H5 构建把 `@tarojs/components` alias 到 `src/taro-shim.js`，其中
// `ScrollView = 'div'`，`scrollY` / `showScrollbar` 在浏览器里没有任何效果。
// 这三个页面的滚动容器本身就定高（根 `h-screen`，或 `height: calc(100vh - Npx)`），
// 因此只有显式 `overflowY: 'auto'` 才是「框内滚动」；否则内容溢出框外、退化成
// document 整页滚动，与 weapp 原生 ScrollView 行为不等价。
//
// 本用例在 jsdom 里真实渲染这三页（render + fireEvent + screen + DOM），断言：
//   ① 容器自身 `getComputedStyle().overflowY === 'auto'`（唯一可滚动判据）；
//   ② 容器是根 / `h-screen` 与 `calc(100vh - Npx)` 字面量逐字保留；
//   ③ 容器内按 DOM 顺序最后一个交互控件可见可点（最底部控件可达）；
//   ④ 等价容器去掉 overflowY → 同一守卫判假（守卫非恒真，含 Invoice 底条移入容器负例）。
//
// 机器可判定 token：MEMBERSHIP_* / REGISTER_* / INVOICE_*，逐条对齐计划
// `## Evidence Contract`。`*_EXIT` 由 scripts/verify-3377.sh 按进程退出码发出。
import { describe, it, expect, afterEach, beforeEach, afterAll, vi } from 'vitest'
import { render, fireEvent, screen, waitFor, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { dialog } from '../../src/platform'

const emit = (line) => process.stdout.write(`${line}\n`)

const jsonResponse = (payload, status = 200) => ({
  ok: status < 400,
  status,
  headers: { get: () => 'application/json' },
  json: async () => payload,
  text: async () => JSON.stringify(payload),
  clone() { return this },
})

// ---------------------------------------------------------------------------
// 守卫（本文件唯一判定；负例与正例共用同一函数，避免「恒真守卫」）
// ---------------------------------------------------------------------------
const isScrollContainer = (el) => Boolean(el) && window.getComputedStyle(el).overflowY === 'auto'

// React 把 props 挂在 DOM 节点上的内部键（`__reactProps$xxxxx`）：View onClick
// 这类非原生控件只有靠它才能被识别为「可交互」。
const reactPropsOf = (el) => {
  if (!el) return null
  const key = Object.keys(el).find((k) => k.startsWith('__reactProps$'))
  return key ? el[key] : null
}
const NATIVE_INTERACTIVE = /^(button|input|select|textarea|a)$/i
const isInteractive = (el) => {
  if (!el || !el.tagName) return false
  if (NATIVE_INTERACTIVE.test(el.tagName)) return true
  const props = reactPropsOf(el)
  return Boolean(props && (props.onClick || props.onChange || props.onInput))
}
// 页面 DOM 顺序最后一个可交互元素（含 View onClick）。
const lastInteractiveIn = (root) => {
  if (!root) return null
  const all = root.querySelectorAll('*')
  for (let i = all.length - 1; i >= 0; i -= 1) {
    if (isInteractive(all[i])) return all[i]
  }
  return null
}
const outside = (root, el) => Boolean(root) && Boolean(el) && !root.contains(el)

// 等价容器负例：同一真实容器去掉 data-testid 与 overflowY 后挂载，
// 守卫必须判假（否则守卫恒真，契约失去可证伪性）。
const overflowlessClone = (el, mount) => {
  const clone = el.cloneNode(false)
  clone.removeAttribute('data-testid')
  clone.style.overflowY = 'visible'
  mount.appendChild(clone)
  return clone
}

const byTestId = (id) => document.querySelector(`[data-testid="${id}"]`)

// token 记录器：取值与期望一致才发出期望值，否则发 0（合同对账即判红）。
function recorder(names) {
  const values = {}
  return {
    want(name, expected, actual) {
      values[name] = String(actual) === String(expected) ? expected : 0
    },
    flush() {
      for (const name of names) emit(`${name}=${name in values ? values[name] : 0}`)
    },
  }
}

// ---------------------------------------------------------------------------
// 会员中心：根 ScrollView（h-screen）必须自己滚动，底部手册入口可达可点
// （#3780 翻转为独立页入口：点击跳转 /membership-handbook）
// ---------------------------------------------------------------------------
const MEMBERSHIP_TOKENS = [
  'MEMBERSHIP_SCROLL_PRESENT',
  'MEMBERSHIP_OVERFLOW_AUTO',
  'MEMBERSHIP_ROOT_CONTAINER',
  'MEMBERSHIP_HSCREEN_KEPT',
  'MEMBERSHIP_BG_KEPT',
  'MEMBERSHIP_PROMO_BTN_IN_SCROLL',
  'MEMBERSHIP_BOTTOM_CARD_IN_SCROLL',
  'MEMBERSHIP_HANDBOOK_CLICKABLE',
  'MEMBERSHIP_NO_OVERFLOW_RED',
]

describe('#3377-MEMBERSHIP 会员中心 H5 定高 ScrollView 契约', () => {
  let casesPassed = 0
  const rec = recorder(MEMBERSHIP_TOKENS)

  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
  })

  afterAll(() => {
    rec.flush()
    emit(`MEMBERSHIP_CASES_PASS=${casesPassed}`)
  })

  async function renderMembership() {
    window.history.replaceState({}, '', '/membership')
    const { default: MembershipCenter } = await import('../../src/pages/MembershipCenter')
    return render(
      <MemoryRouter initialEntries={['/membership']}>
        <Routes>
          <Route path="/membership" element={<MembershipCenter />} />
          <Route path="/membership-handbook" element={<div>MEMBERSHIP_HANDBOOK_STUB_3377</div>} />
        </Routes>
      </MemoryRouter>
    )
  }

  it('R1: 根容器 overflowY=auto，h-screen 与底色保留，底部手册入口为容器后代且可点', async () => {
    const { container } = await renderMembership()
    await screen.findByText('消费总额')

    const scroll = byTestId('membership-scroll')
    rec.want('MEMBERSHIP_SCROLL_PRESENT', 1, scroll ? 1 : 0)
    expect(scroll).toBeTruthy()

    rec.want('MEMBERSHIP_OVERFLOW_AUTO', 1, isScrollContainer(scroll) ? 1 : 0)
    expect(isScrollContainer(scroll)).toBe(true)

    rec.want('MEMBERSHIP_ROOT_CONTAINER', 1, container.firstElementChild === scroll ? 1 : 0)
    expect(container.firstElementChild).toBe(scroll)

    rec.want('MEMBERSHIP_HSCREEN_KEPT', 1, scroll.classList.contains('h-screen') ? 1 : 0)
    expect(scroll.classList.contains('h-screen')).toBe(true)

    const bg = scroll.style.backgroundColor || window.getComputedStyle(scroll).backgroundColor
    rec.want('MEMBERSHIP_BG_KEPT', 1, (bg === '#FDFBF7' || bg === 'rgb(253, 251, 247)') ? 1 : 0)
    expect(bg === '#FDFBF7' || bg === 'rgb(253, 251, 247)').toBe(true)

    // 推广卡按钮（原生 button）在容器内
    const promoBtn = screen.getByText('获取推广二维码').closest('button')
    rec.want('MEMBERSHIP_PROMO_BTN_IN_SCROLL', 1, scroll.contains(promoBtn) ? 1 : 0)
    expect(scroll.contains(promoBtn)).toBe(true)

    // DOM 顺序最后一个可交互控件（页面最底部）= 手册入口，必须在容器内
    const last = lastInteractiveIn(document.body)
    emit(`# last_interactive=${last ? String(last.textContent || '').slice(0, 40) : '<none>'}`)
    const lastInScroll = Boolean(last) && scroll.contains(last)
    rec.want('MEMBERSHIP_BOTTOM_CARD_IN_SCROLL', 1, lastInScroll ? 1 : 0)
    expect(lastInScroll).toBe(true)

    // 该控件可点：#3780 独立页入口点击后跳转 /membership-handbook
    const handbookTitle = screen.getByText('会员规则与权益手册')
    expect(scroll.contains(handbookTitle)).toBe(true)
    fireEvent.click(handbookTitle)
    const stub = await screen.findByText('MEMBERSHIP_HANDBOOK_STUB_3377')
    rec.want('MEMBERSHIP_HANDBOOK_CLICKABLE', 1, stub ? 1 : 0)
    expect(stub).toBeTruthy()

    casesPassed += 1
  })

  it('R1 负例: 等价容器去掉 overflowY → 守卫判假（真容器仍判真）', async () => {
    const { container } = await renderMembership()
    await screen.findByText('消费总额')

    const scroll = byTestId('membership-scroll')
    const clone = overflowlessClone(scroll, container)

    const realIsScrollable = isScrollContainer(scroll)
    const cloneIsScrollable = isScrollContainer(clone)
    emit(`# membership real=${realIsScrollable ? 'auto' : 'none'} clone=${cloneIsScrollable ? 'auto' : window.getComputedStyle(clone).overflowY}`)

    rec.want('MEMBERSHIP_NO_OVERFLOW_RED', 1, realIsScrollable && !cloneIsScrollable ? 1 : 0)
    expect(realIsScrollable).toBe(true)
    expect(cloneIsScrollable).toBe(false)

    casesPassed += 1
  })
})

// ---------------------------------------------------------------------------
// 注册（H5 专有）：根 ScrollView（h-screen）必须自己滚动，最底部输入可编辑、
// 提交按钮可点
// ---------------------------------------------------------------------------
const REGISTER_TOKENS = [
  'REGISTER_SCROLL_PRESENT',
  'REGISTER_OVERFLOW_AUTO',
  'REGISTER_ROOT_CONTAINER',
  'REGISTER_HSCREEN_KEPT',
  'REGISTER_BOTTOM_INPUT_IN_SCROLL',
  'REGISTER_BOTTOM_INPUT_EDITABLE',
  'REGISTER_SUBMIT_IN_SCROLL',
  'REGISTER_SUBMIT_CLICKABLE',
  'REGISTER_NO_OVERFLOW_RED',
]

describe('#3377-REGISTER 注册 H5 定高 ScrollView 契约', () => {
  let casesPassed = 0
  const rec = recorder(REGISTER_TOKENS)

  beforeEach(() => {
    // 协议同意前置：AgreementCheckbox 挂载时读取同意结果（等价于用户已走完阅读同意流）
    window.localStorage.setItem('agreement_consent_result', 'agree')
    vi.spyOn(dialog, 'alert').mockImplementation(() => Promise.resolve())
  })

  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
    vi.unstubAllGlobals()
  })

  afterAll(() => {
    rec.flush()
    emit(`REGISTER_CASES_PASS=${casesPassed}`)
  })

  async function renderRegister() {
    window.history.replaceState({}, '', '/register')
    const { default: Register } = await import('../../src/pages/Register')
    return render(
      <MemoryRouter initialEntries={['/register']}>
        <Routes>
          <Route path="/register" element={<Register />} />
        </Routes>
      </MemoryRouter>
    )
  }

  const submitButton = () => {
    const buttons = Array.from(document.querySelectorAll('button'))
    const target = buttons.find((b) => String(b.textContent || '').replace(/\s+/g, '') === '注册')
    if (!target) throw new Error(`BUTTONS=${buttons.map((b) => JSON.stringify(b.textContent)).join('|')}`)
    return target
  }

  it('R2: 根容器 overflowY=auto 且 h-screen 保留，底部「邮编」可编辑、「注  册」可点', async () => {
    const { container } = await renderRegister()
    await screen.findByPlaceholderText('请输入真实姓名')

    const scroll = byTestId('register-scroll')
    rec.want('REGISTER_SCROLL_PRESENT', 1, scroll ? 1 : 0)
    expect(scroll).toBeTruthy()

    rec.want('REGISTER_OVERFLOW_AUTO', 1, isScrollContainer(scroll) ? 1 : 0)
    expect(isScrollContainer(scroll)).toBe(true)

    rec.want('REGISTER_ROOT_CONTAINER', 1, container.firstElementChild === scroll ? 1 : 0)
    expect(container.firstElementChild).toBe(scroll)

    rec.want('REGISTER_HSCREEN_KEPT', 1, scroll.classList.contains('h-screen') ? 1 : 0)
    expect(scroll.classList.contains('h-screen')).toBe(true)

    const postal = screen.getByPlaceholderText('邮编（选填）')
    rec.want('REGISTER_BOTTOM_INPUT_IN_SCROLL', 1, scroll.contains(postal) ? 1 : 0)
    expect(scroll.contains(postal)).toBe(true)

    fireEvent.change(postal, { target: { value: '350000' } })
    rec.want('REGISTER_BOTTOM_INPUT_EDITABLE', 1, postal.value === '350000' ? 1 : 0)
    expect(postal.value).toBe('350000')

    const submit = submitButton()
    rec.want('REGISTER_SUBMIT_IN_SCROLL', 1, scroll.contains(submit) ? 1 : 0)
    expect(scroll.contains(submit)).toBe(true)

    // 协议前置生效后按钮才可点（disabled=false），点击触发既有必填校验
    await waitFor(() => expect(submit.disabled).toBe(false))
    fireEvent.click(submit)
    await waitFor(() => expect(dialog.alert).toHaveBeenCalled())
    const messages = dialog.alert.mock.calls.map(([msg]) => String(msg))
    const sawNameRequired = messages.some((m) => m.includes('请输入姓名'))
    rec.want('REGISTER_SUBMIT_CLICKABLE', 1, sawNameRequired ? 1 : 0)
    expect(sawNameRequired).toBe(true)

    casesPassed += 1
  })

  it('R2 负例: 等价容器去掉 overflowY → 守卫判假（真容器仍判真）', async () => {
    const { container } = await renderRegister()
    await screen.findByPlaceholderText('请输入真实姓名')

    const scroll = byTestId('register-scroll')
    const clone = overflowlessClone(scroll, container)

    const realIsScrollable = isScrollContainer(scroll)
    const cloneIsScrollable = isScrollContainer(clone)

    rec.want('REGISTER_NO_OVERFLOW_RED', 1, realIsScrollable && !cloneIsScrollable ? 1 : 0)
    expect(realIsScrollable).toBe(true)
    expect(cloneIsScrollable).toBe(false)

    casesPassed += 1
  })
})

// ---------------------------------------------------------------------------
// 发票：两个 Tab 各自定高容器都要自己滚动；固定底条必须留在容器外
// ---------------------------------------------------------------------------
const INVOICE_TOKENS = [
  'INVOICE_ELIGIBLE_PRESENT',
  'INVOICE_ELIGIBLE_OVERFLOW_AUTO',
  'INVOICE_ELIGIBLE_HEIGHT_KEPT',
  'INVOICE_ITEM_CLICKABLE',
  'INVOICE_BAR_OUTSIDE_SCROLL',
  'INVOICE_APPLIED_PRESENT',
  'INVOICE_APPLIED_OVERFLOW_AUTO',
  'INVOICE_APPLIED_HEIGHT_KEPT',
  'INVOICE_VIEW_INVOICE_CLICKABLE',
  'INVOICE_NO_OVERFLOW_RED',
  'INVOICE_BAR_INSIDE_RED',
]

const ELIGIBLE = [
  { order_id: 'order-1', merchant_name: '测试商户', total_cents: 10000, sn: 'SN-3377-1', created_at: '2026-11-01T00:00:00Z' },
  { order_id: 'order-2', merchant_name: '测试商户二', total_cents: 20000, sn: 'SN-3377-2', created_at: '2026-11-01T00:00:00Z' },
]
const APPLIED = [
  {
    id: 'inv-1',
    merchant_name: '测试商户',
    status: 'replied',
    order_count: 2,
    total_amount: 20000,
    created_at: '2026-11-02T00:00:00Z',
    replied_at: '2026-11-03T00:00:00Z',
    reply: '已开票',
    invoice_file: 'https://example.test/inv-3377.pdf',
  },
]

describe('#3377-INVOICE 发票 H5 定高 ScrollView 契约（两个 Tab）', () => {
  let casesPassed = 0
  const rec = recorder(INVOICE_TOKENS)

  beforeEach(() => {
    const baseFetch = global.fetch
    const fetchMock = vi.fn(async (input, init = {}) => {
      const url = String(input)
      if (url.includes('/user/invoices/eligible')) return jsonResponse({ code: 20000, data: ELIGIBLE })
      if (url.includes('/user/invoices')) return jsonResponse({ code: 20000, data: APPLIED })
      return baseFetch(input, init)
    })
    vi.stubGlobal('fetch', fetchMock)
  })

  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
    vi.unstubAllGlobals()
  })

  afterAll(() => {
    rec.flush()
    emit(`INVOICE_CASES_PASS=${casesPassed}`)
  })

  async function renderInvoice() {
    window.history.replaceState({}, '', '/invoice')
    const { default: Invoice } = await import('../../src/pages/Invoice')
    return render(
      <MemoryRouter initialEntries={['/invoice']}>
        <Routes>
          <Route path="/invoice" element={<Invoice />} />
        </Routes>
      </MemoryRouter>
    )
  }

  it('R3a: 未申请 Tab 容器 overflowY=auto、height 保留，列表项可点且底条在容器外', async () => {
    await renderInvoice()
    await screen.findByText('测试商户')

    const scroll = byTestId('invoice-eligible-scroll')
    rec.want('INVOICE_ELIGIBLE_PRESENT', 1, scroll ? 1 : 0)
    expect(scroll).toBeTruthy()

    rec.want('INVOICE_ELIGIBLE_OVERFLOW_AUTO', 1, isScrollContainer(scroll) ? 1 : 0)
    expect(isScrollContainer(scroll)).toBe(true)

    rec.want('INVOICE_ELIGIBLE_HEIGHT_KEPT', 1, scroll.style.height === 'calc(100vh - 120px)' ? 1 : 0)
    expect(scroll.style.height).toBe('calc(100vh - 120px)')

    fireEvent.click(screen.getByText('测试商户'))
    const applyBtn = await screen.findByText('提出申请')
    const clickable = Boolean(applyBtn) && scroll.contains(screen.getByText('测试商户'))
    rec.want('INVOICE_ITEM_CLICKABLE', 1, clickable ? 1 : 0)
    expect(clickable).toBe(true)

    rec.want('INVOICE_BAR_OUTSIDE_SCROLL', 1, outside(scroll, applyBtn) ? 1 : 0)
    expect(outside(scroll, applyBtn)).toBe(true)

    casesPassed += 1
  })

  it('R3b: 已申请 Tab 容器 overflowY=auto、height 保留，「查看发票」可点', async () => {
    await renderInvoice()
    await screen.findByText('测试商户')

    fireEvent.click(screen.getByText('已申请'))
    const viewBtn = await screen.findByText('查看发票')

    const scroll = byTestId('invoice-applied-scroll')
    rec.want('INVOICE_APPLIED_PRESENT', 1, scroll ? 1 : 0)
    expect(scroll).toBeTruthy()

    rec.want('INVOICE_APPLIED_OVERFLOW_AUTO', 1, isScrollContainer(scroll) ? 1 : 0)
    expect(isScrollContainer(scroll)).toBe(true)

    rec.want('INVOICE_APPLIED_HEIGHT_KEPT', 1, scroll.style.height === 'calc(100vh - 60px)' ? 1 : 0)
    expect(scroll.style.height).toBe('calc(100vh - 60px)')

    const openSpy = vi.spyOn(window, 'open').mockImplementation(() => null)
    fireEvent.click(viewBtn)
    const opened = openSpy.mock.calls.some(([url]) => String(url).includes('inv-3377.pdf'))
    rec.want('INVOICE_VIEW_INVOICE_CLICKABLE', 1, opened ? 1 : 0)
    expect(opened).toBe(true)

    casesPassed += 1
  })

  it('R3 负例: 等价容器去 overflowY 判假；底条移入滚动容器 → 「在容器外」判假', async () => {
    const { container } = await renderInvoice()
    await screen.findByText('测试商户')

    const scroll = byTestId('invoice-eligible-scroll')
    fireEvent.click(screen.getByText('测试商户'))
    const applyBtn = await screen.findByText('提出申请')

    const clone = overflowlessClone(scroll, container)
    const realIsScrollable = isScrollContainer(scroll)
    const cloneIsScrollable = isScrollContainer(clone)
    rec.want('INVOICE_NO_OVERFLOW_RED', 1, realIsScrollable && !cloneIsScrollable ? 1 : 0)
    expect(realIsScrollable).toBe(true)
    expect(cloneIsScrollable).toBe(false)

    // 把真实底条整体搬进一个 overflowY:'auto' 的包装容器 → 「在容器外」必须变假
    const wrapper = document.createElement('div')
    wrapper.style.overflowY = 'auto'
    document.body.appendChild(wrapper)
    const bar = applyBtn.closest('div[style*="position: fixed"]') || applyBtn.parentElement
    const movedBar = bar.cloneNode(true)
    wrapper.appendChild(movedBar)
    const movedBtn = movedBar.querySelector('button')
    rec.want('INVOICE_BAR_INSIDE_RED', 1, !outside(wrapper, movedBtn) ? 1 : 0)
    expect(outside(wrapper, movedBtn)).toBe(false)
    wrapper.remove()

    casesPassed += 1
  })
})
