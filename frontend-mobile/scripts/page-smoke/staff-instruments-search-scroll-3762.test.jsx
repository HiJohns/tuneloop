// #3762 R1/R2：员工乐器管理 SN 搜索与触底自动追加（H5 + weapp 共用唯一 .jsx）。
//
// R1 SEARCH H5/WEAPP：
//   * 受控输入、搜索按钮 / Enter 发 sn= 列表请求、结果过滤；空白不发请求（负例）；
//   * 清空按钮 / 删空输入恢复默认列表；搜索态切换分类同时携带 category_id + sn；
//   * weapp 分支：按钮/清空/空白不发请求，且不调用 Taro.navigateTo。
//
// R2 PAGINATION：
//   * 根/滚动容器 H5 滚动契约；触底自动追加且保留首屏项与 scrollTop；
//   * page2 含重复 id 去重；未触底不请求 page2（负例）；搜索态翻页携带 sn；
//   * page2 首次失败不推进页码，再次触底重试 page2 成功；旧「加载更多」按钮移除；
//   * weapp 分支同样触底追加。
//
// token 同时写入 stdout 与 VERIFY_TOKEN_FILE（contract 唯一源 docs/evidence/3762/plan.md）。
import { appendFileSync } from 'node:fs'
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, fireEvent, screen, waitFor, cleanup, act } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useParams } from 'react-router-dom'
import Taro from '@tarojs/taro'

import StaffInstruments from '../../src/pages/StaffInstruments'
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
    value,
    configurable: true,
    writable: true,
  })
}

const instrument = (id, sn) => ({
  id,
  sn,
  category_name: '小提琴',
  stock_status: 'available',
  site_name: '网点A',
})

const SEARCH_ITEMS = [
  instrument('i-cs05', 'cs05'),
  instrument('i-ab12', 'ab12'),
  instrument('i-cs05b', 'cs05-002'),
]

const PAGINATION_ITEMS = Array.from({ length: 45 }, (_, idx) => {
  const n = idx + 1
  return instrument(`inst-${String(n).padStart(4, '0')}`, `cs05-${String(n).padStart(4, '0')}`)
})

const parseInstrumentsUrl = (raw) => {
  const parsed = new URL(String(raw), 'http://localhost')
  return {
    raw: String(raw),
    page: Number(parsed.searchParams.get('page') || 1),
    pageSize: Number(parsed.searchParams.get('pageSize') || 20),
    sn: parsed.searchParams.get('sn'),
    categoryId: parsed.searchParams.get('category_id'),
  }
}

let restoreFetch = null
let originalConsoleError = null
let capturedConsoleErrors = []

const onWindowError = (event) => { capturedConsoleErrors.push(String(event?.message || event)) }

beforeEach(() => {
  window.localStorage.clear()
  window.localStorage.setItem('token', makeToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
  capturedConsoleErrors = []
  originalConsoleError = console.error
  console.error = (...args) => { capturedConsoleErrors.push(args.map(String).join(' ')) }
  window.addEventListener('error', onWindowError)
  setMiniProgram(false)
})

afterEach(() => {
  cleanup()
  if (restoreFetch) {
    restoreFetch()
    restoreFetch = null
  }
  if (originalConsoleError) {
    console.error = originalConsoleError
    originalConsoleError = null
  }
  window.removeEventListener('error', onWindowError)
  setMiniProgram(false)
  vi.restoreAllMocks()
})

const installStub = (options = {}) => {
  const requests = []
  const original = globalThis.fetch
  const items = options.items || SEARCH_ITEMS
  globalThis.fetch = vi.fn(async (input) => {
    const raw = String(input)
    requests.push(raw)
    if (raw.includes('/categories')) {
      return jsonResponse({ code: 20000, data: { list: [{ id: 'cat-1', name: '吉他' }] } })
    }
    if (raw.includes('/instruments?')) {
      const req = parseInstrumentsUrl(raw)
      if (options.onRequest) {
        const custom = options.onRequest(req)
        if (custom) return custom
      }
      let filtered = items
      if (req.sn) {
        const needle = req.sn.toLowerCase()
        filtered = filtered.filter((it) => String(it.sn).toLowerCase().includes(needle))
      }
      if (options.filterCategory && req.categoryId) {
        filtered = filtered.filter((it) => it.category_id === req.categoryId)
      }
      const start = (req.page - 1) * req.pageSize
      return jsonResponse({
        code: 20000,
        data: {
          list: filtered.slice(start, start + req.pageSize),
          total: filtered.length,
          page: req.page,
          page_size: req.pageSize,
        },
      })
    }
    return jsonResponse({ code: 20000, data: { list: [], total: 0 } })
  })
  restoreFetch = () => { globalThis.fetch = original }
  return { requests }
}

const instrumentRequests = (requests) => requests.filter((u) => u.includes('/instruments?'))
const pageRequests = (requests, page) => instrumentRequests(requests)
  .map(parseInstrumentsUrl)
  .filter((r) => r.page === page)

const renderPage = () => render(
  <MemoryRouter initialEntries={['/staff/instruments']}>
    <Routes>
      <Route path="/staff/instruments" element={<StaffInstruments />} />
      <Route path="/staff/instrument" element={<DetailProbe />} />
    </Routes>
  </MemoryRouter>,
)

const waitForInput = async () => {
  const input = await waitFor(
    () => screen.getByTestId('staff-instruments-search-input'),
    { timeout: 5000 },
  )
  expect(input).toBeTruthy()
  return input
}

const setScrollMetrics = (el, { scrollTop = 0, clientHeight = 0, scrollHeight = 0 } = {}) => {
  Object.defineProperty(el, 'clientHeight', { value: clientHeight, configurable: true })
  Object.defineProperty(el, 'scrollHeight', { value: scrollHeight, configurable: true })
  el.scrollTop = scrollTop
}

const triggerScroll = (el, scrollTop) => {
  setScrollMetrics(el, { scrollTop, clientHeight: 600, scrollHeight: 1200 })
  fireEvent.scroll(el)
}

describe('#3762 SEARCH H5', () => {
  it('输入受控、按钮/Enter 发 sn 请求、结果过滤、清空恢复、分类与搜索组合', async () => {
    const { requests } = installStub()
    renderPage()
    const input = await waitForInput()
    await waitFor(() => {
      expect(screen.getByText('SN: cs05')).toBeTruthy()
      expect(screen.getByText('SN: ab12')).toBeTruthy()
    }, { timeout: 5000 })

    fireEvent.input(input, { target: { value: 'cs05' } })
    await waitFor(() => expect(input.value).toBe('cs05'), { timeout: 5000 })
    emit('R1_H5_INPUT_ACCEPTS_TEXT=1')

    // 点击「搜索」→ 请求带 sn=cs05，结果仅保留匹配项
    fireEvent.click(screen.getByTestId('staff-instruments-search-submit'))
    await waitFor(() => {
      expect(instrumentRequests(requests).some((u) => {
        const r = parseInstrumentsUrl(u)
        return r.page === 1 && r.sn === 'cs05'
      })).toBe(true)
    }, { timeout: 5000 })
    await waitFor(() => {
      expect(screen.queryByText('SN: ab12')).toBeNull()
      expect(screen.getByText('SN: cs05')).toBeTruthy()
    }, { timeout: 5000 })
    emit('R1_H5_BUTTON_SEARCH_SN_REQUEST=1')
    emit('R1_H5_RESULTS_FILTERED=1')

    // 清空按钮恢复默认列表且请求无 sn
    const reqsBeforeClear = instrumentRequests(requests).length
    fireEvent.click(screen.getByTestId('staff-instruments-search-clear'))
    await waitFor(() => {
      const after = instrumentRequests(requests).slice(reqsBeforeClear)
      expect(after.length).toBeGreaterThanOrEqual(1)
      expect(after.every((u) => parseInstrumentsUrl(u).sn === null)).toBe(true)
    }, { timeout: 5000 })
    await waitFor(() => {
      expect(screen.getByText('SN: ab12')).toBeTruthy()
      expect(input.value).toBe('')
    }, { timeout: 5000 })
    emit('R1_H5_CLEAR_RESTORES=1')

    // 分类 + 搜索组合：先选分类（带 category_id），再搜索（同时带 category_id 与 sn）
    fireEvent.click(screen.getByText(/全部分类/))
    fireEvent.click(await screen.findByText('吉他'))
    await waitFor(() => {
      expect(instrumentRequests(requests).some((u) => parseInstrumentsUrl(u).categoryId === 'cat-1')).toBe(true)
    }, { timeout: 5000 })

    fireEvent.input(input, { target: { value: 'cs05' } })
    await waitFor(() => expect(input.value).toBe('cs05'), { timeout: 5000 })
    fireEvent.click(screen.getByTestId('staff-instruments-search-submit'))
    await waitFor(() => {
      expect(instrumentRequests(requests).some((u) => {
        const r = parseInstrumentsUrl(u)
        return r.categoryId === 'cat-1' && r.sn === 'cs05'
      })).toBe(true)
    }, { timeout: 5000 })
    emit('R1_H5_CATEGORY_SN_COMBINED=1')
  })

  it('按 Enter 触发 sn 请求且不导航详情', async () => {
    const { requests } = installStub()
    const view = renderPage()
    const input = await waitForInput()
    fireEvent.input(input, { target: { value: 'cs05' } })
    await waitFor(() => expect(input.value).toBe('cs05'), { timeout: 5000 })
    fireEvent.keyDown(input, { key: 'Enter' })
    await waitFor(() => {
      expect(instrumentRequests(requests).some((u) => parseInstrumentsUrl(u).sn === 'cs05')).toBe(true)
    }, { timeout: 5000 })
    await waitFor(() => expect(screen.queryByText('SN: ab12')).toBeNull(), { timeout: 5000 })
    expect(view.container.querySelector('[data-testid="detail-probe"]')).toBeNull()
    emit('R1_H5_ENTER_SEARCH_SN_REQUEST=1')
  })

  it('负例：空白输入点击搜索/Enter 不触发新请求', async () => {
    const { requests } = installStub()
    renderPage()
    const input = await waitForInput()
    await waitFor(() => {
      expect(instrumentRequests(requests).length).toBeGreaterThanOrEqual(1)
    }, { timeout: 5000 })
    const before = instrumentRequests(requests).length
    fireEvent.input(input, { target: { value: '   ' } })
    await waitFor(() => expect(input.value).toBe('   '), { timeout: 5000 })
    fireEvent.click(screen.getByTestId('staff-instruments-search-submit'))
    fireEvent.keyDown(input, { key: 'Enter' })
    await new Promise((resolve) => setTimeout(resolve, 120))
    expect(instrumentRequests(requests).length).toBe(before)
    expect(instrumentRequests(requests).some((u) => parseInstrumentsUrl(u).sn !== null)).toBe(false)
    emit('R1_H5_BLANK_NO_SEARCH=1')
  })
})

describe('#3762 SEARCH WEAPP', () => {
  it('weapp 输入/按钮搜索/清空恢复/空白不发请求且不导航', async () => {
    setMiniProgram(true)
    const navigateTo = vi.spyOn(Taro, 'navigateTo').mockImplementation(() => {})
    const { requests } = installStub()
    const view = renderPage()
    const input = await waitForInput()
    await waitFor(() => {
      expect(screen.getByText('SN: cs05')).toBeTruthy()
    }, { timeout: 5000 })

    fireEvent.input(input, { target: { value: 'cs05' } })
    await waitFor(() => expect(input.value).toBe('cs05'), { timeout: 5000 })
    emit('R1_WEAPP_INPUT_ACCEPTS_TEXT=1')

    fireEvent.click(screen.getByTestId('staff-instruments-search-submit'))
    await waitFor(() => {
      expect(instrumentRequests(requests).some((u) => parseInstrumentsUrl(u).sn === 'cs05')).toBe(true)
    }, { timeout: 5000 })
    await waitFor(() => expect(screen.queryByText('SN: ab12')).toBeNull(), { timeout: 5000 })
    emit('R1_WEAPP_BUTTON_SEARCH_SN_REQUEST=1')

    const reqsBeforeClear = instrumentRequests(requests).length
    fireEvent.click(screen.getByTestId('staff-instruments-search-clear'))
    await waitFor(() => {
      const after = instrumentRequests(requests).slice(reqsBeforeClear)
      expect(after.length).toBeGreaterThanOrEqual(1)
      expect(after.every((u) => parseInstrumentsUrl(u).sn === null)).toBe(true)
    }, { timeout: 5000 })
    await waitFor(() => {
      expect(screen.getByText('SN: ab12')).toBeTruthy()
      expect(input.value).toBe('')
    }, { timeout: 5000 })
    emit('R1_WEAPP_CLEAR_RESTORES=1')

    const beforeBlank = instrumentRequests(requests).length
    fireEvent.input(input, { target: { value: '   ' } })
    await waitFor(() => expect(input.value).toBe('   '), { timeout: 5000 })
    fireEvent.click(screen.getByTestId('staff-instruments-search-submit'))
    await new Promise((resolve) => setTimeout(resolve, 120))
    expect(instrumentRequests(requests).length).toBe(beforeBlank)
    expect(instrumentRequests(requests).slice(beforeBlank).some((u) => parseInstrumentsUrl(u).sn !== null)).toBe(false)
    expect(navigateTo).not.toHaveBeenCalled()
    expect(view.container.querySelector('[data-testid="detail-probe"]')).toBeNull()
    emit('R1_WEAPP_BLANK_NO_SEARCH=1')
  })
})

describe('#3762 PAGINATION', () => {
  it('H5 滚动契约、触底追加去重、保留 scrollTop、未触底不请求、移除加载更多', async () => {
    const { requests } = installStub({
      items: PAGINATION_ITEMS,
      onRequest: (req) => {
        if (req.page === 2) {
          const rows = [PAGINATION_ITEMS[19], ...PAGINATION_ITEMS.slice(20, 39)]
          return jsonResponse({
            code: 20000,
            data: { list: rows, total: PAGINATION_ITEMS.length, page: 2, page_size: req.pageSize },
          })
        }
        return null
      },
    })
    const view = renderPage()
    const container = view.container
    await waitFor(() => {
      expect(container.querySelectorAll('[data-instrument-id]').length).toBe(20)
    }, { timeout: 5000 })

    const root = screen.getByTestId('staff-instruments-root')
    const scrollEl = screen.getByTestId('staff-instruments-scroll')
    const rootStyle = window.getComputedStyle(root)
    const scrollStyle = window.getComputedStyle(scrollEl)
    const flexBasisOk = scrollStyle.flexBasis === '0%'
      || /(^|\s)0%$/.test(String(scrollEl.style.flex || '').trim())
    const minHeightOk = parseFloat(scrollStyle.minHeight || scrollEl.style.minHeight || 'NaN') === 0
    const overflowOk = (scrollStyle.overflowY || scrollEl.style.overflowY) === 'auto'
    const contractOk = rootStyle.display === 'flex'
      && rootStyle.flexDirection === 'column'
      && root.style.height === '100vh'
      && scrollEl.getAttribute('data-scroll-y') === '1'
      && flexBasisOk && minHeightOk && overflowOk
    emit(`R2_H5_SCROLL_CONTRACT=${contractOk ? 1 : 0}`)
    expect(contractOk).toBe(true)

    // 负例：未触底不请求 page2
    triggerScroll(scrollEl, 0)
    await new Promise((resolve) => setTimeout(resolve, 60))
    expect(pageRequests(requests, 2).length).toBe(0)
    emit('R2_H5_FAR_NO_PAGE2=1')

    // 触底 page2：追加且保留首屏、去重、scrollTop 保持
    triggerScroll(scrollEl, 600)
    await waitFor(() => {
      expect(container.querySelector('[data-instrument-id="inst-0021"]')).toBeTruthy()
    }, { timeout: 5000 })

    const cards = Array.from(container.querySelectorAll('[data-instrument-id]'))
    const ids = cards.map((el) => el.getAttribute('data-instrument-id'))
    const uniqueIds = new Set(ids)
    const firstKept = ids.includes('inst-0001')
    const appended = ids.includes('inst-0021')
    const appendedOk = firstKept && appended && cards.length === 39 && uniqueIds.size === 39
    emit(`R2_H5_TOUCH_BOTTOM_APPENDS=${appendedOk ? 1 : 0}`)
    emit(`R2_H5_DEDUPE=${uniqueIds.size === cards.length && cards.length === 39 ? 1 : 0}`)
    expect(appendedOk).toBe(true)

    const scrollTopPreserved = scrollEl.scrollTop === 600
    emit(`R2_H5_SCROLL_TOP_PRESERVED=${scrollTopPreserved ? 1 : 0}`)
    expect(scrollTopPreserved).toBe(true)

    // 不整页替换为加载态；无「加载更多」按钮
    expect(container.textContent.includes('加载中...')).toBe(false)
    const hasLoadMoreButton = Array.from(container.querySelectorAll('button'))
      .some((b) => (b.textContent || '').includes('加载更多'))
    const noLoadMoreText = !container.textContent.includes('加载更多')
    emit(`R2_H5_NO_LOAD_MORE_BUTTON=${hasLoadMoreButton || !noLoadMoreText ? 0 : 1}`)
    expect(hasLoadMoreButton).toBe(false)
    expect(noLoadMoreText).toBe(true)
  })

  it('搜索态触底翻页持续携带 sn', async () => {
    const { requests } = installStub({ items: PAGINATION_ITEMS })
    const view = renderPage()
    const container = view.container
    const input = await waitForInput()
    await waitFor(() => {
      expect(container.querySelectorAll('[data-instrument-id]').length).toBe(20)
    }, { timeout: 5000 })

    fireEvent.input(input, { target: { value: 'cs05' } })
    await waitFor(() => expect(input.value).toBe('cs05'), { timeout: 5000 })
    fireEvent.click(screen.getByTestId('staff-instruments-search-submit'))
    await waitFor(() => {
      expect(pageRequests(requests, 1).some((r) => r.sn === 'cs05')).toBe(true)
    }, { timeout: 5000 })
    await waitFor(() => {
      expect(container.textContent.includes('加载中...')).toBe(false)
      expect(container.querySelectorAll('[data-instrument-id]').length).toBe(20)
    }, { timeout: 5000 })

    const scrollEl = screen.getByTestId('staff-instruments-scroll')
    triggerScroll(scrollEl, 600)
    await waitFor(() => {
      expect(container.querySelector('[data-instrument-id="inst-0021"]')).toBeTruthy()
    }, { timeout: 5000 })
    const carried = pageRequests(requests, 2).some((r) => r.sn === 'cs05')
    emit(`R2_H5_LOAD_MORE_CARRIES_SN=${carried ? 1 : 0}`)
    expect(carried).toBe(true)
  })

  it('page2 首次失败不推进页码，再次触底重试 page2 成功且不请求 page3', async () => {
    let page2Attempts = 0
    const { requests } = installStub({
      items: PAGINATION_ITEMS,
      onRequest: (req) => {
        if (req.page === 2) {
          page2Attempts += 1
          if (page2Attempts === 1) {
            return jsonResponse({ code: 40000, data: null, message: 'mock page2 failure' }, 422)
          }
        }
        return null
      },
    })
    const view = renderPage()
    const container = view.container
    await waitFor(() => {
      expect(container.querySelectorAll('[data-instrument-id]').length).toBe(20)
    }, { timeout: 5000 })

    const scrollEl = screen.getByTestId('staff-instruments-scroll')
    triggerScroll(scrollEl, 600)
    await waitFor(() => expect(page2Attempts).toBe(1), { timeout: 5000 })
    await act(async () => { await new Promise((resolve) => setTimeout(resolve, 60)) })
    expect(container.querySelector('[data-instrument-id="inst-0021"]')).toBeNull()
    expect(pageRequests(requests, 3).length).toBe(0)

    // taro-shim 触底去重按三元组去重，换位置重新武装
    triggerScroll(scrollEl, 650)
    await waitFor(() => expect(page2Attempts).toBe(2), { timeout: 5000 })
    await waitFor(() => {
      expect(container.querySelector('[data-instrument-id="inst-0021"]')).toBeTruthy()
    }, { timeout: 5000 })
    const retryOk = page2Attempts === 2 && pageRequests(requests, 3).length === 0 ? 1 : 0
    emit(`R2_H5_FAILURE_RETRY=${retryOk}`)
    expect(retryOk).toBe(1)
  })

  it('WEAPP 分支触底追加下一页', async () => {
    setMiniProgram(true)
    const { requests } = installStub({
      items: PAGINATION_ITEMS,
      onRequest: (req) => {
        if (req.page === 2) {
          return jsonResponse({
            code: 20000,
            data: { list: PAGINATION_ITEMS.slice(20, 40), total: PAGINATION_ITEMS.length, page: 2, page_size: req.pageSize },
          })
        }
        return null
      },
    })
    const view = renderPage()
    const container = view.container
    await waitFor(() => {
      expect(container.querySelectorAll('[data-instrument-id]').length).toBe(20)
    }, { timeout: 5000 })
    const scrollEl = screen.getByTestId('staff-instruments-scroll')
    triggerScroll(scrollEl, 600)
    await waitFor(() => {
      expect(container.querySelector('[data-instrument-id="inst-0021"]')).toBeTruthy()
    }, { timeout: 5000 })
    const appended = pageRequests(requests, 2).length >= 1
      && container.querySelector('[data-instrument-id="inst-0001"]')
      && container.querySelector('[data-instrument-id="inst-0021"]')
    emit(`R2_WEAPP_TOUCH_BOTTOM_APPENDS=${appended ? 1 : 0}`)
    expect(Boolean(appended)).toBe(true)
  })
})
