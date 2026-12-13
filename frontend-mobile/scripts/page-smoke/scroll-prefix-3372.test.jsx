// #3372 R3：修前形态自证伪（红绿可证）。
//
// 把 `ScrollView` mock 回字符串 `'div'`（= 修前的 `src/taro-shim.js` 形态），用与
// R2 完全相同的「我的维修」顾客夹具与触底事件，断言 **0** 个 `page=2` 请求：
// R2 的绿必须由修复带来，而不是夹具恒绿。
//
// 第二条用例直接证明机制层事实：裸 `div` + `onScrollToLower`（Taro 专有 camelCase）
// → React 不挂 `onscroll` 监听，派发滚动事件后回调 0 次。
//
// token：PREFIX_PAGE2 / PREFIX_DIV_PROP_INERT / PREFIX_SCROLL_EVENTS
import { appendFileSync } from 'node:fs'
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, fireEvent, waitFor, cleanup, act } from '@testing-library/react'
import { createElement } from 'react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'

// 修前形态：ScrollView 是字符串 'div'（vitest 按解析后 id 匹配，与本文件同源）。
vi.mock('../../src/taro-shim.js', async (importOriginal) => {
  const actual = await importOriginal()
  return { ...actual, ScrollView: 'div' }
})

import MyRepairs from '../../src/pages/MyRepairs'
import { customerToken } from './mock-platform'

// token 唯一源是计划合同；stdout 与 $VERIFY_TOKEN_FILE 双写（并行用例可能交错）。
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

const pageOf = (url) => {
  const m = /[?&]page=(\d+)/.exec(url)
  return m ? Number(m[1]) : null
}

const setMetrics = (el, { scrollTop = 0, clientHeight = 0, scrollHeight = 0 } = {}) => {
  Object.defineProperty(el, 'clientHeight', { value: clientHeight, configurable: true })
  Object.defineProperty(el, 'scrollHeight', { value: scrollHeight, configurable: true })
  el.scrollTop = scrollTop
}

let scrollEvents = 0
let restoreFetch = null

beforeEach(() => {
  window.localStorage.setItem('token', customerToken())
})

afterEach(() => {
  cleanup()
  if (restoreFetch) { restoreFetch(); restoreFetch = null }
})

const svcItems = (page) => Array.from({ length: 20 }, (_, i) => ({
  id: `svc-${(page - 1) * 20 + i + 1}`,
  status: 'closed',
  repair_code: `RS-${(page - 1) * 20 + i + 1}`,
  description: '换弦',
  created_at: '2026-11-01T10:00:00Z',
  reviewed: true,
}))

const installStub = () => {
  const original = globalThis.fetch
  const calls = []
  globalThis.fetch = vi.fn(async (url) => {
    const u = String(url)
    calls.push(u)
    if (u.includes('/user/repair-services')) {
      const page = pageOf(u) || 1
      return jsonResponse({ code: 20000, data: { list: svcItems(page), total: 40, page, page_size: 20 } })
    }
    if (u.includes('/repair-requests')) return jsonResponse({ code: 20000, data: { list: [] } })
    return jsonResponse({ code: 20000, data: { list: [], total: 0 } })
  })
  restoreFetch = () => { globalThis.fetch = original }
  return calls
}

describe('#3372 R3 — 修前形态自证伪', () => {
  it('修前 ScrollView = div：同一顾客夹具触底后 0 个 page=2 请求', async () => {
    const calls = installStub()
    const { container } = render(
      <MemoryRouter initialEntries={['/my-repairs']}>
        <Routes>
          <Route path="/my-repairs" element={<MyRepairs />} />
        </Routes>
      </MemoryRouter>,
    )
    await waitFor(() => expect(container.textContent).toContain('我的维修服务 (20)'), { timeout: 5000 })

    // 修前形态没有 data-scroll-y（shim 未参与），用容器自身的 className 定位。
    const scrollEl = container.querySelector('.overflow-y-auto')
    expect(scrollEl).toBeTruthy()
    setMetrics(scrollEl, { scrollTop: 600, clientHeight: 600, scrollHeight: 1200 })
    fireEvent.scroll(scrollEl)
    scrollEvents += 1
    await act(async () => { await new Promise((resolve) => setTimeout(resolve, 200)) })

    const page2 = calls.filter((u) => u.includes('/user/repair-services') && pageOf(u) === 2).length
    emit(`PREFIX_PAGE2=${page2}`)
    expect(page2).toBe(0)
  })

  it('机制层：裸 div + onScrollToLower，React 不挂 onscroll 监听', () => {
    const onScrollToLower = vi.fn()
    const { container } = render(createElement('div', { onScrollToLower }))
    const el = container.firstChild
    setMetrics(el, { scrollTop: 600, clientHeight: 600, scrollHeight: 1200 })
    fireEvent.scroll(el)
    scrollEvents += 1
    const inert = onScrollToLower.mock.calls.length === 0 && el.onscroll === null
    emit(`PREFIX_DIV_PROP_INERT=${inert ? 1 : 0}`)
    expect(inert).toBe(true)
    emit(`PREFIX_SCROLL_EVENTS=${scrollEvents}`)
    expect(scrollEvents).toBe(2)
  })
})
