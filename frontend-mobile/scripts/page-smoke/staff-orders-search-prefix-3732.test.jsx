// #3732：员工订单管理搜索按订单号头部前缀匹配列表（R2/R3/R4）。
//
// R2（#3732 H5）：搜索按钮/Enter 触发带 order_prefix 的列表请求，结果按前缀过滤、
//   不跳详情；空输入不请求；清空恢复；状态筛选与关键字协同；#5b 与 5b 等价且 # 不入查询。
// R3（#3732 WEAPP）：搜索栏 inline style 契约（行/可收缩输入容器/按钮完整）+
//   点击可见「搜索」发前缀请求且不调用 Taro.navigateTo；空输入不请求（负例）。
// R4（#3732 PREFIX PAGINATION）：45 条匹配 + 5 条中间子串非匹配；触底分页持续携带
//   order_prefix/active status，唯一 45、无重复、无非前缀混入。
//
// token（contract 唯一源 docs/evidence/3732/plan.md）。
import { appendFileSync } from 'node:fs'
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, fireEvent, screen, waitFor, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useParams } from 'react-router-dom'
import Taro from '@tarojs/taro'

import StaffOrders from '../../src/pages/StaffOrders'
import { env } from '../../src/platform'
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

const DetailProbe = () => {
  const { id } = useParams()
  return <div data-testid="detail-probe">{id}</div>
}

const setMiniProgram = (value) => {
  Object.defineProperty(env, 'isMiniProgram', {
    get: () => value,
    configurable: true,
  })
}

const order = (id, status, minute) => ({
  id,
  status,
  created_at: new Date(Date.UTC(2026, 11, 20, 10, minute)).toISOString(),
  start_date: '2026-12-20',
  end_date: '2026-12-25',
  instrument_category: '吉他',
  lease_term: 5,
  total_amount: 6000,
})

const SMALL_ORDERS = [
  order('5b000001-0000-4000-8000-000000000001', 'paid', 1),
  order('5b000002-0000-4000-8000-000000000002', 'in_lease', 2),
  order('a5b00003-0000-4000-8000-000000000003', 'paid', 3),
  order('ffff0004-0000-4000-8000-000000000004', 'in_lease', 4),
]

const parseRequest = (url) => {
  const parsed = new URL(String(url), 'http://localhost')
  const rawStatus = parsed.searchParams.get('status') || ''
  return {
    url: String(url),
    statuses: rawStatus.split(',').map((s) => s.trim()).filter(Boolean),
    orderPrefix: parsed.searchParams.get('order_prefix'),
    page: Number(parsed.searchParams.get('page') || 1),
    pageSize: Number(parsed.searchParams.get('pageSize') || 20),
  }
}

const sameStatusSet = (a, b) => [...new Set(a)].sort().join(',') === [...new Set(b)].sort().join(',')

let restoreFetch = null
let originalConsoleError = null
let capturedConsoleErrors = []
let capturedWindowErrors = []

const onWindowError = (event) => { capturedWindowErrors.push(String(event?.message || event)) }
const onUnhandledRejection = (event) => { capturedWindowErrors.push(String(event?.reason || event)) }

beforeEach(() => {
  window.localStorage.clear()
  window.localStorage.setItem('token', makeToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
  capturedConsoleErrors = []
  capturedWindowErrors = []
  originalConsoleError = console.error
  console.error = (...args) => { capturedConsoleErrors.push(args.map(String).join(' ')) }
  window.addEventListener('error', onWindowError)
  window.addEventListener('unhandledrejection', onUnhandledRejection)
  setMiniProgram(false)
})

afterEach(() => {
  const isWeapp = env.isMiniProgram === true
  cleanup()
  if (restoreFetch) {
    restoreFetch()
    restoreFetch = null
  }
  window.removeEventListener('error', onWindowError)
  window.removeEventListener('unhandledrejection', onUnhandledRejection)
  if (originalConsoleError) {
    console.error = originalConsoleError
    originalConsoleError = null
  }
  Object.defineProperty(env, 'isMiniProgram', { value: false, configurable: true, writable: true })
  vi.restoreAllMocks()
  // H5 negative: no window error/rejection/console.error (weapp H5-shim dev
  // warnings for Taro-only props confirmType/onConfirm are not app errors).
  if (!isWeapp) {
    expect(capturedWindowErrors).toEqual([])
    expect(capturedConsoleErrors).toEqual([])
  }
})

const installStub = (allOrders) => {
  const original = globalThis.fetch
  const requests = []
  globalThis.fetch = vi.fn(async (input) => {
    const raw = String(input)
    if (!raw.includes('/warehouse/orders')) {
      return jsonResponse({ code: 20000, data: { list: [], total: 0 } })
    }
    const req = parseRequest(raw)
    requests.push(req)
    const prefix = (req.orderPrefix || '').toLowerCase()
    const filtered = allOrders.filter((o) => {
      const statusOk = req.statuses.length === 0 || req.statuses.includes(o.status)
      const prefixOk = !prefix || String(o.id).toLowerCase().startsWith(prefix)
      return statusOk && prefixOk
    })
    const start = (req.page - 1) * req.pageSize
    return jsonResponse({
      code: 20000,
      data: {
        list: filtered.slice(start, start + req.pageSize),
        total: filtered.length,
        page: req.page,
        pageSize: req.pageSize,
      },
    })
  })
  restoreFetch = () => { globalThis.fetch = original }
  return { requests }
}

const renderOrders = () => render(
  <MemoryRouter initialEntries={['/staff/orders']}>
    <Routes>
      <Route path="/staff/orders" element={<StaffOrders />} />
      <Route path="/staff/orders/:id" element={<DetailProbe />} />
    </Routes>
  </MemoryRouter>,
)

const waitForSearchInput = async () => {
  const input = await waitFor(() => screen.getByPlaceholderText('输入订单号搜索'), { timeout: 5000 })
  expect(input).toBeTruthy()
  return input
}

const orderRequests = (requests) => requests.filter((r) => r.url.includes('/warehouse/orders'))

const findSubFilter = (container, label) => Array.from(container.querySelectorAll('div'))
  .find((el) => el.children.length === 0 && (el.textContent || '').trim() === label && el.className.includes('rounded-full'))

const setMetrics = (el, { scrollTop = 0, clientHeight = 0, scrollHeight = 0 } = {}) => {
  Object.defineProperty(el, 'clientHeight', { value: clientHeight, configurable: true })
  Object.defineProperty(el, 'scrollHeight', { value: scrollHeight, configurable: true })
  el.scrollTop = scrollTop
}

const triggerBottom = (el, scrollTop) => {
  setMetrics(el, { scrollTop, clientHeight: 600, scrollHeight: scrollTop + 600 })
  fireEvent.scroll(el)
}

describe('#3732 H5', () => {
  it('H5 搜索 5b 触发 order_prefix 请求、结果只显示前缀匹配且不跳详情', async () => {
    const { requests } = installStub(SMALL_ORDERS)
    const view = renderOrders()
    const input = await waitForSearchInput()
    await waitFor(() => {
      expect(view.container.textContent).toContain('#a5b00003')
    }, { timeout: 5000 })

    fireEvent.input(input, { target: { value: '5b' } })
    fireEvent.click(screen.getByText('搜索'))
    await waitFor(() => {
      expect(orderRequests(requests).some((r) => r.orderPrefix === '5b')).toBe(true)
    }, { timeout: 5000 })
    await waitFor(() => {
      const text = view.container.textContent
      expect(text).toContain('#5b000001')
      expect(text).toContain('#5b000002')
      expect(text).not.toContain('#a5b00003')
      expect(text).not.toContain('#ffff0004')
    }, { timeout: 5000 })

    const prefixRequests = orderRequests(requests).filter((r) => r.orderPrefix === '5b')
    const activeStatusOk = prefixRequests.length > 0
      && prefixRequests.every((r) => r.statuses.includes('in_lease') && r.statuses.includes('paid'))
    const filteredOk = !view.container.textContent.includes('#a5b00003') ? 1 : 0
    emit(`H5_PREFIX_REQUEST=${prefixRequests.length > 0 && activeStatusOk ? 1 : 0}`)
    emit(`H5_PREFIX_RESULTS_FILTERED=${filteredOk}`)
    expect(prefixRequests.length).toBeGreaterThan(0)
    expect(activeStatusOk).toBe(true)
    expect(filteredOk).toBe(1)

    expect(view.container.querySelector('[data-testid="detail-probe"]')).toBeNull()
    expect(requests.some((r) => r.url.includes('/staff/orders/'))).toBe(false)
    emit('H5_SEARCH_NO_DETAIL_NAV=1')
  })

  it('H5 输入 #5b 与 5b 等价且 # 不进入查询参数', async () => {
    const { requests } = installStub(SMALL_ORDERS)
    const view = renderOrders()
    const input = await waitForSearchInput()
    await waitFor(() => {
      expect(view.container.textContent).toContain('#5b000001')
    }, { timeout: 5000 })

    fireEvent.input(input, { target: { value: '#5b' } })
    fireEvent.click(screen.getByText('搜索'))
    await waitFor(() => {
      expect(orderRequests(requests).some((r) => r.orderPrefix === '5b')).toBe(true)
    }, { timeout: 5000 })
    await waitFor(() => {
      expect(view.container.textContent).toContain('#5b000002')
      expect(view.container.textContent).not.toContain('#a5b00003')
    }, { timeout: 5000 })

    const prefixRequests = orderRequests(requests).filter((r) => r.orderPrefix === '5b')
    expect(prefixRequests.length).toBeGreaterThan(0)
    expect(requests.every((r) => !r.url.includes('#') && !r.url.includes('%23'))).toBe(true)
    expect(requests.every((r) => r.orderPrefix === null || r.orderPrefix === '5b')).toBe(true)
    expect(view.container.querySelector('[data-testid="detail-probe"]')).toBeNull()
  })

  it('H5 按 Enter 触发 order_prefix 请求且不跳详情', async () => {
    const { requests } = installStub(SMALL_ORDERS)
    const view = renderOrders()
    const input = await waitForSearchInput()
    fireEvent.input(input, { target: { value: '5b' } })
    await waitFor(() => expect(input.value).toBe('5b'), { timeout: 5000 })
    fireEvent.keyDown(input, { key: 'Enter' })
    await waitFor(() => {
      expect(orderRequests(requests).some((r) => r.orderPrefix === '5b')).toBe(true)
    }, { timeout: 5000 })
    await waitFor(() => {
      expect(view.container.textContent).toContain('#5b000002')
      expect(view.container.textContent).not.toContain('#a5b00003')
    }, { timeout: 5000 })
    expect(view.container.querySelector('[data-testid="detail-probe"]')).toBeNull()
    emit('H5_ENTER_PREFIX_REQUEST=1')
  })

  it('H5 负例：空白输入点击搜索/Enter 不发起请求', async () => {
    const { requests } = installStub(SMALL_ORDERS)
    const view = renderOrders()
    const input = await waitForSearchInput()
    await waitFor(() => {
      expect(orderRequests(requests).length).toBeGreaterThanOrEqual(1)
    }, { timeout: 5000 })
    const before = orderRequests(requests).length
    fireEvent.input(input, { target: { value: '   ' } })
    await waitFor(() => expect(input.value).toBe('   '), { timeout: 5000 })
    fireEvent.click(screen.getByText('搜索'))
    fireEvent.keyDown(input, { key: 'Enter' })
    await new Promise((resolve) => setTimeout(resolve, 100))
    const ok = orderRequests(requests).length === before
      && !requests.some((r) => r.orderPrefix)
    emit(`H5_EMPTY_NO_SEARCH=${ok ? 1 : 0}`)
    expect(ok).toBe(true)
    expect(view.container.querySelector('[data-testid="detail-probe"]')).toBeNull()
  })

  it('H5 清空输入恢复当前 Tab/子筛原列表（请求不再带 order_prefix）', async () => {
    const { requests } = installStub(SMALL_ORDERS)
    const view = renderOrders()
    const input = await waitForSearchInput()
    await waitFor(() => {
      expect(view.container.textContent).toContain('#a5b00003')
    }, { timeout: 5000 })
    const noPrefixBefore = orderRequests(requests).filter((r) => !r.orderPrefix).length

    fireEvent.input(input, { target: { value: '5b' } })
    fireEvent.click(screen.getByText('搜索'))
    await waitFor(() => {
      expect(view.container.textContent).not.toContain('#a5b00003')
    }, { timeout: 5000 })

    fireEvent.input(input, { target: { value: '' } })
    await waitFor(() => {
      expect(orderRequests(requests).filter((r) => !r.orderPrefix).length).toBeGreaterThan(noPrefixBefore)
    }, { timeout: 5000 })
    await waitFor(() => {
      const text = view.container.textContent
      expect(text).toContain('#5b000001')
      expect(text).toContain('#a5b00003')
      expect(text).toContain('#ffff0004')
    }, { timeout: 5000 })
    const text = view.container.textContent
    const ok = text.includes('#5b000001') && text.includes('#5b000002')
      && text.includes('#a5b00003') && text.includes('#ffff0004')
    emit(`H5_CLEAR_RESTORES=${ok ? 1 : 0}`)
    expect(ok).toBe(true)
  })

  it('H5 状态子筛与激活关键字协同（status 与 order_prefix 同时发送）', async () => {
    const { requests } = installStub(SMALL_ORDERS)
    const view = renderOrders()
    const input = await waitForSearchInput()
    await waitFor(() => {
      expect(view.container.textContent).toContain('#5b000001')
    }, { timeout: 5000 })
    fireEvent.input(input, { target: { value: '5b' } })
    fireEvent.click(screen.getByText('搜索'))
    await waitFor(() => {
      expect(view.container.textContent).toContain('#5b000002')
      expect(view.container.textContent).not.toContain('#a5b00003')
    }, { timeout: 5000 })

    const chip = findSubFilter(view.container, '租赁中')
    expect(chip).toBeTruthy()
    const before = orderRequests(requests).length
    fireEvent.click(chip)
    await waitFor(() => {
      expect(orderRequests(requests).length).toBeGreaterThan(before)
    }, { timeout: 5000 })
    const combined = orderRequests(requests).slice(before)
    const ok = combined.length > 0 && combined.every((r) => r.orderPrefix === '5b'
      && r.statuses.includes('in_lease'))
    emit(`H5_STATUS_PREFIX_COMBINED=${ok ? 1 : 0}`)
    expect(ok).toBe(true)
    await waitFor(() => {
      expect(view.container.textContent).toContain('#5b000002')
      expect(view.container.textContent).not.toContain('#5b000001')
    }, { timeout: 5000 })
    expect(view.container.querySelector('[data-testid="detail-probe"]')).toBeNull()
  })
})

describe('#3732 WEAPP', () => {
  it('WEAPP 搜索栏 inline style 契约：行/可收缩输入容器/固定按钮完整', async () => {
    setMiniProgram(true)
    const { requests } = installStub(SMALL_ORDERS)
    renderOrders()
    await waitForSearchInput()
    await waitFor(() => {
      expect(orderRequests(requests).length).toBeGreaterThanOrEqual(1)
    }, { timeout: 5000 })

    const row = screen.getByTestId('staff-orders-search-row')
    const wrap = screen.getByTestId('staff-orders-search-input-wrap')
    const input = screen.getByTestId('staff-orders-search-input')
    const submit = screen.getByTestId('staff-orders-search-submit')
    const isZero = (v) => v === '0' || v === '0px'
    const isBlack = (v) => v === 'rgb(0, 0, 0)' || v === '#000000' || v === 'black'

    const rowOk = row.style.display === 'flex'
      && row.style.alignItems === 'center'
      && row.style.boxSizing === 'border-box'
    const shrinkableOk = wrap.style.flexGrow === '1'
      && wrap.style.flexShrink === '1'
      && wrap.style.flexBasis === '0%'
      && isZero(wrap.style.minWidth)
      && wrap.style.boxSizing === 'border-box'
      && input.style.width === '100%'
      && input.style.height === '40px'
      && input.style.boxSizing === 'border-box'
    const buttonOk = submit.style.flexShrink === '0'
      && submit.style.height === '40px'
      && submit.style.boxSizing === 'border-box'
      && isBlack(submit.style.backgroundColor)
      && submit.style.display === 'flex'
      && submit.style.alignItems === 'center'
      && submit.style.justifyContent === 'center'
      && submit.style.paddingLeft !== '' && submit.style.paddingLeft !== '0px'
      && submit.style.paddingRight !== '' && submit.style.paddingRight !== '0px'

    emit(`WEAPP_LAYOUT_ROW_CONTRACT=${rowOk ? 1 : 0}`)
    emit(`WEAPP_LAYOUT_INPUT_SHRINKABLE=${shrinkableOk ? 1 : 0}`)
    emit(`WEAPP_LAYOUT_BUTTON_INTACT=${buttonOk ? 1 : 0}`)
    expect(rowOk).toBe(true)
    expect(shrinkableOk).toBe(true)
    expect(buttonOk).toBe(true)
  })

  it('WEAPP 点击可见「搜索」按钮发前缀请求且不调用 Taro.navigateTo', async () => {
    setMiniProgram(true)
    const navigateTo = vi.spyOn(Taro, 'navigateTo').mockImplementation(() => {})
    const { requests } = installStub(SMALL_ORDERS)
    const view = renderOrders()
    const input = await waitForSearchInput()
    await waitFor(() => {
      expect(view.container.textContent).toContain('#a5b00003')
    }, { timeout: 5000 })

    fireEvent.input(input, { target: { value: '5b' } })
    fireEvent.click(screen.getByText('搜索'))
    await waitFor(() => {
      expect(orderRequests(requests).some((r) => r.orderPrefix === '5b')).toBe(true)
    }, { timeout: 5000 })
    await waitFor(() => {
      expect(view.container.textContent).toContain('#5b000002')
      expect(view.container.textContent).not.toContain('#a5b00003')
    }, { timeout: 5000 })
    await new Promise((resolve) => setTimeout(resolve, 50))
    expect(navigateTo).not.toHaveBeenCalled()
    expect(view.container.querySelector('[data-testid="detail-probe"]')).toBeNull()
    emit('WEAPP_BUTTON_PREFIX_REQUEST=1')
    emit('WEAPP_NO_DETAIL_NAV=1')
  })

  it('WEAPP 负例：空白输入点击搜索不请求、不导航', async () => {
    setMiniProgram(true)
    const navigateTo = vi.spyOn(Taro, 'navigateTo').mockImplementation(() => {})
    const { requests } = installStub(SMALL_ORDERS)
    const view = renderOrders()
    const input = await waitForSearchInput()
    await waitFor(() => {
      expect(orderRequests(requests).length).toBeGreaterThanOrEqual(1)
    }, { timeout: 5000 })
    const before = orderRequests(requests).length
    fireEvent.input(input, { target: { value: '   ' } })
    await waitFor(() => expect(input.value).toBe('   '), { timeout: 5000 })
    fireEvent.click(screen.getByText('搜索'))
    await new Promise((resolve) => setTimeout(resolve, 100))
    const ok = orderRequests(requests).length === before
      && !requests.some((r) => r.orderPrefix)
      && navigateTo.mock.calls.length === 0
      && view.container.querySelector('[data-testid="detail-probe"]') === null
    emit(`WEAPP_EMPTY_NO_SEARCH=${ok ? 1 : 0}`)
    expect(ok).toBe(true)
  })
})

describe('#3732 PREFIX PAGINATION', () => {
  it('前缀搜索触底分页 45 条唯一、无重复、持续携带 order_prefix 与 active status', async () => {
    const matching = Array.from({ length: 45 }, (_, i) => {
      const n = String(i + 1).padStart(3, '0')
      const statuses = ['paid', 'in_lease', 'shipped']
      return order(`5b-p-${n}`, statuses[i % statuses.length], i + 1)
    })
    const nonMatching = Array.from({ length: 5 }, (_, i) => {
      const n = String(i + 1).padStart(3, '0')
      return order(`a5b-x-${n}`, 'in_lease', 100 + i)
    })
    const { requests } = installStub([...matching, ...nonMatching])
    const view = renderOrders()
    const input = await waitForSearchInput()
    await waitFor(() => {
      expect(orderRequests(requests).length).toBeGreaterThanOrEqual(1)
    }, { timeout: 5000 })
    const initialStatuses = orderRequests(requests)[0].statuses.slice()

    fireEvent.input(input, { target: { value: '5b' } })
    fireEvent.click(screen.getByText('搜索'))
    await waitFor(() => {
      expect(requests.some((r) => r.orderPrefix === '5b' && r.page === 1)).toBe(true)
    }, { timeout: 5000 })
    await waitFor(() => {
      expect(view.container.textContent).toContain('#5b-p-001')
    }, { timeout: 5000 })

    const scrollEl = view.container.querySelector('[data-scroll-y]')
    expect(scrollEl).toBeTruthy()
    triggerBottom(scrollEl, 600)
    await waitFor(() => {
      expect(requests.some((r) => r.orderPrefix === '5b' && r.page === 2)).toBe(true)
    }, { timeout: 5000 })
    await waitFor(() => {
      expect(view.container.textContent).toContain('#5b-p-021')
    }, { timeout: 5000 })

    triggerBottom(scrollEl, 650)
    await waitFor(() => {
      expect(requests.some((r) => r.orderPrefix === '5b' && r.page === 3)).toBe(true)
    }, { timeout: 5000 })
    await waitFor(() => {
      expect(view.container.textContent).toContain('#5b-p-045')
    }, { timeout: 5000 })

    const prefixRequests = requests.filter((r) => r.orderPrefix === '5b')
    const firstRequests = prefixRequests.filter((r) => r.page === 1).length
    const totalRequests = prefixRequests.length
    const matches = view.container.textContent.match(/#5b-p-\d{3}/g) || []
    const unique = new Set(matches).size
    const duplicates = matches.length - unique
    const statusKept = prefixRequests.length > 0
      && prefixRequests.every((r) => sameStatusSet(r.statuses, initialStatuses)) ? 1 : 0
    const nonPrefixLeak = view.container.textContent.includes('#a5b-x-') ? 1 : 0

    emit(`PREFIX_PAGINATION_FIRST_REQUESTS=${firstRequests}`)
    emit(`PREFIX_PAGINATION_REQUESTS=${totalRequests}`)
    emit(`PREFIX_PAGINATION_UNIQUE=${unique}`)
    emit(`PREFIX_PAGINATION_DUP=${duplicates}`)
    emit(`PREFIX_PAGINATION_STATUS_KEPT=${statusKept}`)
    expect(firstRequests).toBe(1)
    expect(totalRequests).toBe(3)
    expect(unique).toBe(45)
    expect(duplicates).toBe(0)
    expect(statusKept).toBe(1)
    expect(nonPrefixLeak).toBe(0)
  })
})
