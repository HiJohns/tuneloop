// #3699 R2：StaffOrders 进行中/已完成列表的状态集合、分页、竞态与失败重试。
//
// 修前：请求不带 status（服务端全状态分页）+ 客户端 MAIN_INCLUDE 二次过滤，
// active 首屏可能只剩 1 条；两个 useEffect 重复发首屏；无 seq 竞态保护；失败后
// page 已递增导致永久漏页；completed 无「全部」chip。
// 修后：查询始终带 Tab/子筛状态 CSV（后端支持多状态）、单重置+首屏 effect、
// 同步 guard + seq 丢弃旧响应、失败不推进 pageRef、追加按 id 去重。
//
// 红绿自证：无 status/错 status 时桩只返回 completed 混合单 → 旧实现拿不到 active
// 卡片且首屏请求 2 次；本文件断言 `ACTIVE_STATUS_PARAM=1`、`INITIAL_PAGE1_REQUESTS=1`。
import { appendFileSync } from 'node:fs'
import { describe, it, expect, afterEach, afterAll, beforeEach, vi } from 'vitest'
import { render, fireEvent, waitFor, cleanup, act } from '@testing-library/react'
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

const ACTIVE_STATUSES = [
  'reserved', 'paid', 'pending_shipment', 'in_transit', 'shipped', 'in_lease',
  'expired', 'returning', 'pending_damage_response', 'damage_appealing', 'deposit_refunding',
]
const COMPLETED_STATUSES = ['returned', 'completed', 'cancelled', 'transferred']

const activeOrders = Array.from({ length: 45 }, (_, idx) => {
  const n = idx + 1
  return {
    id: `ao-${String(n).padStart(4, '0')}`,
    status: ACTIVE_STATUSES[idx % ACTIVE_STATUSES.length],
    created_at: new Date(Date.UTC(2026, 10, 1, 10, n)).toISOString(),
    start_date: '2026-11-01',
    end_date: '2026-11-08',
    instrument_category: '吉他',
    lease_term: 7,
    total_amount: 7000,
  }
})

const completedOrders = Array.from({ length: 3 }, (_, idx) => {
  const n = idx + 1
  return {
    id: `co-${String(n).padStart(4, '0')}`,
    status: COMPLETED_STATUSES[idx % COMPLETED_STATUSES.length],
    created_at: new Date(Date.UTC(2026, 10, 2, 10, n)).toISOString(),
    start_date: '2026-10-01',
    end_date: '2026-10-08',
    returned_at: '2026-10-09T10:00:00.000Z',
    instrument_category: '吉他',
    lease_term: 7,
    total_amount: 7000,
  }
})

const jsonResponse = (payload, status = 200) => ({
  ok: status < 400,
  status,
  headers: { get: () => 'application/json' },
  json: async () => payload,
  text: async () => JSON.stringify(payload),
  clone() { return this },
})

const parseRequest = (url) => {
  const parsed = new URL(String(url), 'http://localhost')
  const rawStatus = parsed.searchParams.get('status') || ''
  return {
    url: String(url),
    path: parsed.pathname,
    rawStatus,
    statuses: rawStatus.split(',').map(s => s.trim()).filter(Boolean),
    page: Number(parsed.searchParams.get('page') || 1),
    pageSize: Number(parsed.searchParams.get('pageSize') || 20),
  }
}

const sameStatusSet = (got, expected) => {
  const a = [...new Set(got)].sort().join(',')
  const b = [...new Set(expected)].sort().join(',')
  return a === b
}

let restoreFetch = null
let originalConsoleError = null
let capturedConsoleErrors = []
let capturedWindowErrors = []
let expectedLoadMoreFailure = false
let totalRenderErrors = 0

const onWindowError = (event) => { capturedWindowErrors.push(String(event?.message || event)) }
const onUnhandledRejection = (event) => { capturedWindowErrors.push(String(event?.reason || event)) }

beforeEach(() => {
  window.localStorage.setItem('token', makeToken())
  expectedLoadMoreFailure = false
  capturedConsoleErrors = []
  capturedWindowErrors = []
  originalConsoleError = console.error
  console.error = (...args) => {
    const text = args.map(String).join(' ')
    if (expectedLoadMoreFailure && text.includes('Failed to load more orders:')) return
    capturedConsoleErrors.push(text)
  }
  window.addEventListener('error', onWindowError)
  window.addEventListener('unhandledrejection', onUnhandledRejection)
})

afterEach(() => {
  totalRenderErrors += capturedConsoleErrors.length + capturedWindowErrors.length
  cleanup()
  window.removeEventListener('error', onWindowError)
  window.removeEventListener('unhandledrejection', onUnhandledRejection)
  if (originalConsoleError) {
    console.error = originalConsoleError
    originalConsoleError = null
  }
  if (restoreFetch) { restoreFetch(); restoreFetch = null }
})

afterAll(() => {
  emit(`STAFF_ORDERS_RENDER_ERRORS=${totalRenderErrors}`)
  expect(totalRenderErrors).toBe(0)
})

const installOrdersStub = (options = {}) => {
  const original = globalThis.fetch
  const calls = []
  const requests = []
  globalThis.fetch = vi.fn(async (url) => {
    const raw = String(url)
    calls.push(raw)
    if (!raw.includes('/warehouse/orders')) {
      return jsonResponse({ code: 20000, data: { list: [], total: 0 } })
    }
    const req = parseRequest(raw)
    requests.push(req)
    if (options.onRequest) {
      const custom = options.onRequest(req)
      if (custom) return custom
    }
    if (sameStatusSet(req.statuses, ACTIVE_STATUSES)) {
      const start = (req.page - 1) * req.pageSize
      return jsonResponse({
        code: 20000,
        data: {
          list: activeOrders.slice(start, start + req.pageSize),
          total: activeOrders.length,
          page: req.page,
          pageSize: req.pageSize,
        },
      })
    }
    if (sameStatusSet(req.statuses, COMPLETED_STATUSES)) {
      const start = (req.page - 1) * req.pageSize
      return jsonResponse({
        code: 20000,
        data: {
          list: completedOrders.slice(start, start + req.pageSize),
          total: completedOrders.length,
          page: req.page,
          pageSize: req.pageSize,
        },
      })
    }
    // 旧实现/错误状态：服务端未过滤时混入 completed 单，证明带 status 的必要性。
    return jsonResponse({
      code: 20000,
      data: { list: completedOrders, total: completedOrders.length, page: req.page, pageSize: req.pageSize },
    })
  })
  restoreFetch = () => { globalThis.fetch = original }
  return { calls, requests }
}

const renderStaffOrders = () => render(
  <MemoryRouter initialEntries={['/staff/orders']}>
    <Routes>
      <Route path="/staff/orders" element={<StaffOrders />} />
    </Routes>
  </MemoryRouter>,
)

const setMetrics = (el, { scrollTop = 0, clientHeight = 0, scrollHeight = 0 } = {}) => {
  Object.defineProperty(el, 'clientHeight', { value: clientHeight, configurable: true })
  Object.defineProperty(el, 'scrollHeight', { value: scrollHeight, configurable: true })
  el.scrollTop = scrollTop
}

const triggerBottom = (el, scrollTop) => {
  setMetrics(el, { scrollTop, clientHeight: 600, scrollHeight: scrollTop + 600 })
  fireEvent.scroll(el)
}

const findMainTab = (container, label) => Array.from(container.querySelectorAll('div'))
  .find((el) => el.children.length === 0 && (el.textContent || '').trim() === label && el.className.includes('flex-1'))

describe('#3699 StaffOrders 列表状态筛选、分页与竞态', () => {
  it('进行中：全状态 CSV、首屏单发、含定损状态、触底 20→40→45 去重', async () => {
    const { requests } = installOrdersStub()
    const view = renderStaffOrders()
    await waitFor(() => {
      expect(view.container.textContent).toContain('#ao-0001')
    }, { timeout: 5000 })

    const initialRequests = requests.slice()
    const initialPage1Requests = initialRequests.filter((r) => r.page === 1).length
    const activeStatusParamOk = initialRequests.length > 0
      && initialRequests.every((r) => sameStatusSet(r.statuses, ACTIVE_STATUSES)) ? 1 : 0
    const damageStatusVisible = view.container.textContent.includes('定损申诉') ? 1 : 0

    const scrollEl = view.container.querySelector('[data-scroll-y]')
    expect(scrollEl).toBeTruthy()
    triggerBottom(scrollEl, 600)
    await waitFor(() => {
      expect(view.container.textContent).toContain('#ao-0021')
    }, { timeout: 5000 })
    triggerBottom(scrollEl, 650)
    await waitFor(() => {
      expect(view.container.textContent).toContain('#ao-0041')
    }, { timeout: 5000 })

    const uniqueIds = new Set((view.container.textContent.match(/#ao-\d{4}/g) || []))
    const activeUnique = uniqueIds.size

    emit(`STAFF_ORDERS_ACTIVE_STATUS_PARAM=${activeStatusParamOk}`)
    emit(`STAFF_ORDERS_INITIAL_PAGE1_REQUESTS=${initialPage1Requests}`)
    emit(`STAFF_ORDERS_DAMAGE_STATUS_VISIBLE=${damageStatusVisible}`)
    emit(`STAFF_ORDERS_ACTIVE_UNIQUE=${activeUnique}`)

    expect(activeStatusParamOk).toBe(1)
    expect(initialPage1Requests).toBe(1)
    expect(damageStatusVisible).toBe(1)
    expect(activeUnique).toBe(45)
  })

  it('已完成：首个 chip 为全部且请求 completed 全状态集合', async () => {
    const { requests } = installOrdersStub()
    const view = renderStaffOrders()
    await waitFor(() => {
      expect(view.container.textContent).toContain('#ao-0001')
    }, { timeout: 5000 })

    const completedTab = findMainTab(view.container, '已完成')
    expect(completedTab).toBeTruthy()
    fireEvent.click(completedTab)
    await waitFor(() => {
      expect(view.container.textContent).toContain('#co-0001')
    }, { timeout: 5000 })

    const completedReq = requests.find((r) => sameStatusSet(r.statuses, COMPLETED_STATUSES))
    const completedStatusParam = completedReq ? 1 : 0
    const scrollXEl = view.container.querySelector('[data-scroll-x="1"]')
    const chipsWrap = scrollXEl ? scrollXEl.firstElementChild : null
    const chips = chipsWrap ? Array.from(chipsWrap.children) : []
    const firstChip = chips[0] ? (chips[0].textContent || '').trim() : ''
    const completedAllChip = firstChip === '全部' ? 1 : 0

    emit(`STAFF_ORDERS_COMPLETED_ALL_CHIP=${completedAllChip}`)
    emit(`STAFF_ORDERS_COMPLETED_STATUS_PARAM=${completedStatusParam}`)

    expect(completedAllChip).toBe(1)
    expect(completedStatusParam).toBe(1)
  })

  it('切 Tab 时旧 active page2 延迟返回不污染 completed 列表', async () => {
    let resolvePage2 = null
    installOrdersStub({
      onRequest: (req) => {
        if (sameStatusSet(req.statuses, ACTIVE_STATUSES) && req.page === 2) {
          return new Promise((resolve) => {
            resolvePage2 = () => resolve(jsonResponse({
              code: 20000,
              data: {
                list: activeOrders.slice(20, 40),
                total: activeOrders.length,
                page: 2,
                pageSize: 20,
              },
            }))
          })
        }
        return null
      },
    })
    const view = renderStaffOrders()
    await waitFor(() => {
      expect(view.container.textContent).toContain('#ao-0001')
    }, { timeout: 5000 })
    const scrollEl = view.container.querySelector('[data-scroll-y]')
    expect(scrollEl).toBeTruthy()
    triggerBottom(scrollEl, 600)
    await waitFor(() => {
      expect(typeof resolvePage2).toBe('function')
    }, { timeout: 5000 })

    const completedTab = findMainTab(view.container, '已完成')
    expect(completedTab).toBeTruthy()
    fireEvent.click(completedTab)
    await waitFor(() => {
      expect(view.container.textContent).toContain('#co-0001')
    }, { timeout: 5000 })

    await act(async () => {
      resolvePage2()
      await new Promise((resolve) => setTimeout(resolve, 20))
    })
    const staleRaceLeak = view.container.textContent.includes('#ao-') ? 1 : 0
    emit(`STAFF_ORDERS_STALE_RACE_LEAK=${staleRaceLeak}`)
    expect(staleRaceLeak).toBe(0)
  })

  it('page2 首次失败后再次触底仍重试 page2 且从不请求 page3', async () => {
    let page2Attempts = 0
    const { requests } = installOrdersStub({
      onRequest: (req) => {
        if (sameStatusSet(req.statuses, ACTIVE_STATUSES) && req.page === 2) {
          page2Attempts += 1
          if (page2Attempts === 1) return Promise.reject(new Error('mock page2 failure'))
        }
        return null
      },
    })
    expectedLoadMoreFailure = true
    const view = renderStaffOrders()
    await waitFor(() => {
      expect(view.container.textContent).toContain('#ao-0001')
    }, { timeout: 5000 })
    const scrollEl = view.container.querySelector('[data-scroll-y]')
    expect(scrollEl).toBeTruthy()

    triggerBottom(scrollEl, 600)
    await waitFor(() => {
      expect(page2Attempts).toBe(1)
    }, { timeout: 5000 })
    await act(async () => {
      await new Promise((resolve) => setTimeout(resolve, 20))
    })
    triggerBottom(scrollEl, 650)
    await waitFor(() => {
      expect(page2Attempts).toBe(2)
    }, { timeout: 5000 })
    await waitFor(() => {
      expect(view.container.textContent).toContain('#ao-0021')
    }, { timeout: 5000 })

    const page2Requests = requests.filter((r) => r.page === 2 && sameStatusSet(r.statuses, ACTIVE_STATUSES))
    const page3Requests = requests.filter((r) => r.page === 3)
    const retryOk = page2Requests.length >= 2 && page3Requests.length === 0 ? 1 : 0
    emit(`STAFF_ORDERS_LOADMORE_SAME_PAGE_RETRY=${retryOk}`)
    expect(retryOk).toBe(1)
  })
})
