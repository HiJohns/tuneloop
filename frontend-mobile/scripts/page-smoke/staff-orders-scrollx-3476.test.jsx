// #3476 R2：StaffOrders 子筛选 chips 行迁移为 <ScrollView scrollX> 后的 H5 render 断言。
//
// 渲染真实 StaffOrders（MemoryRouter `/staff/orders`，默认员工 token），断言：
//   * shim 的横向 ScrollView 容器存在并带 data-scroll-x="1"；
//   * 容器内联 style 带 overflowX:auto / overflowY:hidden / maxWidth:100% 契约；
//   * 直接子元素为普通 View（flex gap-2 whitespace-nowrap），8 个 active chips 全渲染；
//   * 点击「租赁中」发出含 status=in_lease 的 /warehouse/orders 请求；
//   * 页面 DOM 不再出现 overflow-x-auto，渲染错误为 0。
import { appendFileSync } from 'node:fs'
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, fireEvent, waitFor, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'

import StaffOrders from '../../src/pages/StaffOrders'
import { makeToken } from './mock-platform'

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

const orderItems = [
  {
    id: 'order-1',
    status: 'paid',
    created_at: '2026-11-01T10:00:00Z',
    start_date: '2026-11-01',
    end_date: '2026-11-08',
    instrument_category: '吉他',
    lease_term: 7,
    total_amount: 7000,
  },
  {
    id: 'order-2',
    status: 'paid',
    created_at: '2026-11-02T10:00:00Z',
    start_date: '2026-11-02',
    end_date: '2026-11-09',
    instrument_category: '吉他',
    lease_term: 7,
    total_amount: 7000,
  },
]

const CHIP_LABELS = ['全部', '未支付', '待发货', '已发货', '运输中', '租赁中', '已超期', '归还中']

let restoreFetch = null

beforeEach(() => {
  window.localStorage.setItem('token', makeToken())
})

afterEach(() => {
  cleanup()
  if (restoreFetch) { restoreFetch(); restoreFetch = null }
})

const installStub = () => {
  const original = globalThis.fetch
  const calls = []
  globalThis.fetch = vi.fn(async (url) => {
    const u = String(url)
    calls.push(u)
    if (u.includes('/warehouse/orders')) {
      return jsonResponse({ code: 20000, data: { list: orderItems, total: orderItems.length } })
    }
    return jsonResponse({ code: 20000, data: { list: [], total: 0 } })
  })
  restoreFetch = () => { globalThis.fetch = original }
  return calls
}

describe('#3476 StaffOrders 子筛选条 scrollX 契约', () => {
  it('渲染 ScrollView scrollX 契约、8 chips、点击改筛且无 overflow-x-auto 残留', async () => {
    const calls = installStub()
    const renderErrors = []
    const onError = (event) => renderErrors.push(String(event?.message || event))
    const onRejection = (event) => renderErrors.push(String(event?.reason || event))
    const originalConsoleError = console.error
    const consoleErrors = []
    console.error = (...args) => { consoleErrors.push(args.map(String).join(' ')) }
    window.addEventListener('error', onError)
    window.addEventListener('unhandledrejection', onRejection)

    let view
    try {
      view = render(
        <MemoryRouter initialEntries={['/staff/orders']}>
          <Routes>
            <Route path="/staff/orders" element={<StaffOrders />} />
          </Routes>
        </MemoryRouter>,
      )
      await waitFor(() => {
        expect(view.container.textContent).toContain('#order-1')
      }, { timeout: 5000 })

      const scrollEl = view.container.querySelector('[data-scroll-x="1"]')
      const child = scrollEl ? scrollEl.firstElementChild : null
      const childClasses = child ? child.className.split(/\s+/) : []
      const chips = child ? Array.from(child.children) : []

      const containerOk = Boolean(scrollEl && scrollEl.getAttribute('data-scroll-x') === '1')
      const contractOk = Boolean(
        scrollEl
        && scrollEl.style.overflowX === 'auto'
        && scrollEl.style.overflowY === 'hidden'
        && scrollEl.style.maxWidth === '100%',
      )
      const innerViewOk = Boolean(
        child
        && child.tagName === 'DIV'
        && child.getAttribute('data-scroll-x') === null
        && childClasses.includes('flex')
        && childClasses.includes('gap-2')
        && childClasses.includes('whitespace-nowrap'),
      )
      const chipLabels = chips.map((el) => (el.textContent || '').trim())
      const chipsCount = chips.length
      const plainOverflowCount = view.container.querySelectorAll('.overflow-x-auto').length
        + (view.container.innerHTML.includes('overflow-x-auto') ? 1 : 0)

      const beforeClick = calls.length
      const leaseChip = chips.find((el) => (el.textContent || '').trim() === '租赁中')
      if (leaseChip) fireEvent.click(leaseChip)
      await waitFor(() => {
        const matching = calls.slice(beforeClick).filter((u) => u.includes('/warehouse/orders') && u.includes('status=in_lease'))
        expect(matching.length).toBeGreaterThan(0)
      }, { timeout: 5000 })
      const clickRequests = calls.slice(beforeClick).filter((u) => u.includes('/warehouse/orders') && u.includes('status=in_lease')).length

      const renderErrorCount = renderErrors.length + consoleErrors.length

      emit(`STAFF_ORDERS_SCROLLX_CONTAINER=${containerOk ? 1 : 0}`)
      emit(`STAFF_ORDERS_SCROLLX_CONTRACT=${contractOk ? 1 : 0}`)
      emit(`STAFF_ORDERS_CHIPS_INNER_VIEW=${innerViewOk ? 1 : 0}`)
      emit(`STAFF_ORDERS_CHIPS_COUNT=${chipsCount}`)
      emit(`STAFF_ORDERS_CHIP_CLICK_REQUESTS=${clickRequests}`)
      emit(`STAFF_ORDERS_PLAIN_OVERFLOW_X_AUTO=${plainOverflowCount}`)
      emit(`STAFF_ORDERS_RENDER_ERRORS=${renderErrorCount}`)

      expect(containerOk).toBe(true)
      expect(contractOk).toBe(true)
      expect(innerViewOk).toBe(true)
      expect(chipLabels).toEqual(CHIP_LABELS)
      expect(chipsCount).toBe(8)
      expect(clickRequests).toBe(1)
      expect(plainOverflowCount).toBe(0)
      expect(renderErrorCount).toBe(0)
    } finally {
      window.removeEventListener('error', onError)
      window.removeEventListener('unhandledrejection', onRejection)
      console.error = originalConsoleError
    }
  })
})
