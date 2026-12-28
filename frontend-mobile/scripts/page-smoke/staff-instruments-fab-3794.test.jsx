// #3794 R1：员工乐器管理「新建乐器」FAB 的跨端显式内联固定定位 + 安全区 + 权限门控 + 跳转。
//
// H5 与 weapp 共用唯一 StaffInstruments.jsx：
//   * FAB 外层与按钮均使用内联样式（不依赖 Tailwind fixed/bottom-6/right-6）；
//   * FAB 固定在根 flex 子层、ScrollView 外且位于其后，触底追加不重挂载；
//   * bottom 使用共享 safeBottomPadding(16)，滚动内容底部留白 safeBottomPadding(96)；
//   * 保留 instrument:create 权限位门控；无权限不渲染；
//   * 点击 H5 跳 /staff/instrument/new，weapp 调 Taro.navigateTo。
//
// token 同时写入 stdout 与 VERIFY_TOKEN_FILE（唯一源 docs/evidence/3794/plan.md）。
import { appendFileSync } from 'node:fs'
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, fireEvent, screen, waitFor, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import Taro from '@tarojs/taro'

import StaffInstruments from '../../src/pages/StaffInstruments'
import { env } from '../../src/platform'
import { safeBottomPadding } from '../../src/utils/safeArea'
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

const ITEMS = Array.from({ length: 45 }, (_, idx) => {
  const n = idx + 1
  return instrument(`inst-${String(n).padStart(4, '0')}`, `cs05-${String(n).padStart(4, '0')}`)
})

const parseInstrumentsUrl = (raw) => {
  const parsed = new URL(String(raw), 'http://localhost')
  return {
    page: Number(parsed.searchParams.get('page') || 1),
    pageSize: Number(parsed.searchParams.get('pageSize') || 20),
  }
}

const setPermissions = ({ mapping, cusPerm = '1' }) => {
  window.localStorage.setItem('permission_mapping', JSON.stringify(mapping))
  window.localStorage.setItem('user_cus_perm', cusPerm)
}

const setScrollMetrics = (el, { scrollTop = 0, clientHeight = 0, scrollHeight = 0 } = {}) => {
  Object.defineProperty(el, 'clientHeight', { value: clientHeight, configurable: true })
  Object.defineProperty(el, 'scrollHeight', { value: scrollHeight, configurable: true })
  el.scrollTop = scrollTop
}

let restoreFetch = null
let originalConsoleError = null

beforeEach(() => {
  window.localStorage.clear()
  window.localStorage.setItem('token', makeToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
  originalConsoleError = console.error
  console.error = () => {}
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
  setMiniProgram(false)
  vi.restoreAllMocks()
})

const installStub = () => {
  const original = globalThis.fetch
  globalThis.fetch = vi.fn(async (input) => {
    const raw = String(input)
    if (raw.includes('/categories')) {
      return jsonResponse({ code: 20000, data: { list: [] } })
    }
    if (raw.includes('/instruments?')) {
      const req = parseInstrumentsUrl(raw)
      const start = (req.page - 1) * req.pageSize
      return jsonResponse({
        code: 20000,
        data: {
          list: ITEMS.slice(start, start + req.pageSize),
          total: ITEMS.length,
          page: req.page,
          page_size: req.pageSize,
        },
      })
    }
    if (raw.includes('/users/me')) {
      return jsonResponse({ code: 20000, data: { business_role: 'staff' } })
    }
    return jsonResponse({ code: 20000, data: { list: [], total: 0 } })
  })
  restoreFetch = () => { globalThis.fetch = original }
}

const renderPage = () => render(
  <MemoryRouter initialEntries={['/staff/instruments']}>
    <Routes>
      <Route path="/staff/instruments" element={<StaffInstruments />} />
      <Route path="/staff/instrument/new" element={<div data-testid="create-probe">create</div>} />
    </Routes>
  </MemoryRouter>,
)

const waitForList = async () => {
  await waitFor(() => {
    expect(document.querySelectorAll('[data-instrument-id]').length).toBe(20)
  }, { timeout: 5000 })
}

describe('#3794 FAB H5', () => {
  it('内联 fixed 定位 + 安全区 + 滚动区外 + 权限/按钮样式', async () => {
    setPermissions({ mapping: { 'instrument:create': 0 }, cusPerm: '1' })
    installStub()
    renderPage()
    await waitForList()

    const fab = screen.getByTestId('staff-instruments-fab')
    const button = screen.getByTestId('staff-instruments-fab-button')
    const scrollEl = screen.getByTestId('staff-instruments-scroll')
    const root = screen.getByTestId('staff-instruments-root')

    const positionFixed = fab.style.position === 'fixed'
      && window.getComputedStyle(fab).position === 'fixed'
      && fab.style.right === '16px'
      && fab.style.zIndex === '40'
    const outsideScroll = !scrollEl.contains(fab)
      && Array.from(root.children).indexOf(fab) > Array.from(root.children).indexOf(scrollEl)
    const safeBottom = fab.style.bottom === safeBottomPadding(16)
    const contentPadding = scrollEl.firstElementChild
      ? scrollEl.firstElementChild.style.paddingBottom === safeBottomPadding(96)
      : false
    const noLegacyClasses = !/fixed|bottom-6|right-6/.test(String(fab.className || ''))
      && !/w-14|h-14|bg-black/.test(String(button.className || ''))
    const buttonStyle = button.style.width === '56px'
      && button.style.height === '56px'
      && button.style.margin === '0px'
      && button.style.lineHeight === '28px'

    expect(positionFixed).toBe(true)
    expect(outsideScroll).toBe(true)
    expect(safeBottom).toBe(true)
    expect(contentPadding).toBe(true)
    expect(noLegacyClasses).toBe(true)
    expect(buttonStyle).toBe(true)

    emit(`R1_H5_FAB_POSITION_FIXED=${positionFixed ? 1 : 0}`)
    emit(`R1_H5_FAB_OUTSIDE_SCROLL=${outsideScroll ? 1 : 0}`)
    emit(`R1_H5_FAB_SAFE_BOTTOM=${safeBottom && contentPadding ? 1 : 0}`)
  })

  it('触底追加 page2 后 FAB 节点与样式不变、仍固定且不在滚动区内', async () => {
    setPermissions({ mapping: { 'instrument:create': 0 }, cusPerm: '1' })
    installStub()
    renderPage()
    await waitForList()

    const fabRef = document.querySelector('[data-testid="staff-instruments-fab"]')
    const styleBefore = fabRef.style.cssText
    const scrollEl = screen.getByTestId('staff-instruments-scroll')

    Object.defineProperty(scrollEl, 'clientHeight', { value: 600, configurable: true })
    Object.defineProperty(scrollEl, 'scrollHeight', { value: 1200, configurable: true })
    scrollEl.scrollTop = 600
    fireEvent.scroll(scrollEl)

    await waitFor(() => {
      expect(document.querySelector('[data-instrument-id="inst-0021"]')).toBeTruthy()
    }, { timeout: 5000 })

    const fabAfter = document.querySelector('[data-testid="staff-instruments-fab"]')
    const stays = fabAfter === fabRef
      && fabAfter.style.cssText === styleBefore
      && fabAfter.style.position === 'fixed'
      && !screen.getByTestId('staff-instruments-scroll').contains(fabAfter)
    expect(stays).toBe(true)
    emit(`R1_H5_FAB_STAYS_AFTER_SCROLL=${stays ? 1 : 0}`)
  })

  it('点击 FAB 跳转 H5 新建页且不调用 Taro.navigateTo', async () => {
    setPermissions({ mapping: { 'instrument:create': 0 }, cusPerm: '1' })
    const navigateTo = vi.spyOn(Taro, 'navigateTo').mockImplementation(() => {})
    installStub()
    renderPage()
    await waitForList()

    fireEvent.click(screen.getByTestId('staff-instruments-fab-button'))
    const navigates = await waitFor(() => {
      expect(screen.getByTestId('create-probe')).toBeTruthy()
      return true
    }, { timeout: 5000 })
    expect(navigateTo).not.toHaveBeenCalled()
    emit(`R1_H5_FAB_NAVIGATES_CREATE=${navigates ? 1 : 0}`)
  })

  it('负例：无 instrument:create 权限不渲染 FAB', async () => {
    setPermissions({ mapping: {}, cusPerm: '0' })
    installStub()
    renderPage()
    await waitForList()

    const hidden = screen.queryByTestId('staff-instruments-fab') === null
      && screen.queryByTestId('staff-instruments-fab-button') === null
    expect(hidden).toBe(true)
    emit(`R1_H5_FAB_HIDDEN_WITHOUT_PERMISSION=${hidden ? 1 : 0}`)
  })
})

describe('#3794 FAB WEAPP', () => {
  it('weapp 分支内联 fixed + 安全区 + 点击 Taro.navigateTo 新建页', async () => {
    setPermissions({ mapping: { 'instrument:create': 0 }, cusPerm: '1' })
    setMiniProgram(true)
    const navigateTo = vi.spyOn(Taro, 'navigateTo').mockImplementation(() => {})
    installStub()
    renderPage()
    await waitForList()

    const fab = screen.getByTestId('staff-instruments-fab')
    const positionFixed = fab.style.position === 'fixed'
      && fab.style.right === '16px'
      && fab.style.zIndex === '40'
    const safeBottom = fab.style.bottom === safeBottomPadding(16)
    expect(positionFixed).toBe(true)
    expect(safeBottom).toBe(true)
    emit(`R1_WEAPP_FAB_POSITION_FIXED=${positionFixed ? 1 : 0}`)
    emit(`R1_WEAPP_FAB_SAFE_BOTTOM=${safeBottom ? 1 : 0}`)

    fireEvent.click(screen.getByTestId('staff-instruments-fab-button'))
    const navigates = await waitFor(() => {
      expect(navigateTo).toHaveBeenCalled()
      return navigateTo.mock.calls.some(([arg]) => arg && arg.url === '/pages-weapp/staff-instrument-form/index')
    }, { timeout: 5000 })
    emit(`R1_WEAPP_FAB_NAVIGATES_CREATE=${navigates ? 1 : 0}`)
  })
})
