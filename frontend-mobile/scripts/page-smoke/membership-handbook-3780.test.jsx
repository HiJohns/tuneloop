// #3780 R4 — membership handbook independent page + membership center entry.
// H5: entry visible + navigates + no inline accordion; page rich/fallback/H5 header back.
// weapp: route map + Taro.navigateTo + no H5 header.
import { describe, it, expect, vi, afterEach, afterAll } from 'vitest'
import { render, screen, waitFor, fireEvent, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import Taro from '@tarojs/taro'
import { env, navigation, toWeappRoute } from '../../src/platform'
import MembershipCenter from '../../src/pages/MembershipCenter'
import MembershipHandbook from '../../src/pages/MembershipHandbook'

// jsdom renders weapp canvas as React DOM; the page passes a string style for
// the native Taro Canvas (same fixture as #3612 smoke).
vi.mock('@tarojs/components', async (importOriginal) => {
  const actual = await importOriginal()
  const React = await import('react')
  return {
    ...actual,
    Canvas: (props) => {
      const { style, ...rest } = props
      return React.createElement('canvas', { ...rest, style: typeof style === 'string' ? {} : style })
    },
  }
})

const TOKENS = [
  'M3780_ENTRY_VISIBLE',
  'M3780_ENTRY_NAVIGATES_H5',
  'M3780_INLINE_ACCORDION_REMOVED',
  'M3780_PAGE_RENDERS_RICH',
  'M3780_PAGE_FALLBACK_STATIC',
  'M3780_H5_HEADER_BACK',
  'M3780_WEAPP_ROUTE_MAP',
  'M3780_WEAPP_NAVIGATE',
  'M3780_WEAPP_NO_H5_HEADER',
  'M3780_NEGATIVE_OLD_ACCORDION_RED',
]

const values = {}
const record = (token, ok) => { values[token] = ok ? '1' : '0' }

// Shared guard: old inline accordion DOM uses these literal labels.
const hasInlineAccordion = (node) => {
  const text = String(node?.textContent || '')
  return text.includes('展开 ▼') || text.includes('收起 ▲')
}

const jsonResponse = (payload, status = 200) => ({
  ok: status < 400,
  status,
  headers: { get: () => 'application/json' },
  json: async () => payload,
  text: async () => JSON.stringify(payload),
  clone() { return this },
})

let baseFetch = null

afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
  if (baseFetch) globalThis.fetch = baseFetch
  baseFetch = null
})

afterAll(() => {
  for (const token of TOKENS) {
    process.stdout.write(`${token}=${values[token] || '0'}\n`)
  }
})

function installFetch({ handbookHtml = '', usersMe = { total_spending: 0, promo_points: 0 } } = {}) {
  baseFetch = globalThis.fetch
  globalThis.fetch = vi.fn(async (input) => {
    const url = String(input)
    if (url.includes('/public/settings/membership_handbook')) {
      return jsonResponse({ code: 20000, data: { value: handbookHtml } })
    }
    if (url.includes('/users/me')) {
      return jsonResponse({ code: 20000, data: usersMe })
    }
    return jsonResponse({ code: 20000, data: { list: [] } })
  })
}

describe('M3780-H5 membership handbook entry and page', () => {
  it('renders the entry in MembershipCenter, removes inline accordion and navigates to /membership-handbook', async () => {
    installFetch()
    render(
      <MemoryRouter initialEntries={['/membership']}>
        <Routes>
          <Route path="/membership" element={<MembershipCenter />} />
          <Route path="/membership-handbook" element={<div>HANDBOOK_PAGE_STUB_3780</div>} />
        </Routes>
      </MemoryRouter>,
    )
    await screen.findByText('消费总额')

    const row = screen.getByTestId('membership-handbook-entry-row')
    const entry = screen.getByTestId('membership-handbook-entry')
    const entryVisible = Boolean(row) && entry.contains(row)
      && String(row.textContent || '').includes('会员规则与权益手册')
      && String(row.textContent || '').includes('❯')
    record('M3780_ENTRY_VISIBLE', entryVisible)

    const accordionRemoved = !hasInlineAccordion(document.body)
      && !String(document.body.textContent || '').includes('会员体系')
    record('M3780_INLINE_ACCORDION_REMOVED', accordionRemoved)

    fireEvent.click(row)
    await waitFor(() => expect(document.body.textContent).toContain('HANDBOOK_PAGE_STUB_3780'))
    record('M3780_ENTRY_NAVIGATES_H5', document.body.textContent.includes('HANDBOOK_PAGE_STUB_3780'))

    expect(entryVisible).toBe(true)
    expect(accordionRemoved).toBe(true)
  })

  it('renders rich handbook content, H5 header title and back to /membership', async () => {
    const safeBackSpy = vi.spyOn(navigation, 'safeBack').mockImplementation(() => {})
    installFetch({ handbookHtml: '<p>会员手册富文本内容3780</p><p><img src="/uploads/media/3780-demo.webp"></p>' })
    render(
      <MemoryRouter initialEntries={['/membership-handbook']}>
        <Routes>
          <Route path="/membership-handbook" element={<MembershipHandbook />} />
        </Routes>
      </MemoryRouter>,
    )
    await screen.findByText('会员手册富文本内容3780')

    const richRendered = Boolean(screen.getByTestId('membership-handbook-content'))
      && String(document.body.textContent || '').includes('会员手册富文本内容3780')
      && Boolean(document.querySelector('img[src*="3780-demo.webp"]'))
    record('M3780_PAGE_RENDERS_RICH', richRendered)

    const header = screen.getByTestId('h5-page-header')
    const title = screen.getByTestId('h5-page-title')
    const back = screen.getByTestId('h5-page-back')
    const headerOk = Boolean(header && title && back) && title.textContent === '会员规则与权益手册'
    fireEvent.click(back)
    const backOk = safeBackSpy.mock.calls.length === 1 && safeBackSpy.mock.calls[0][0] === '/membership'
    record('M3780_H5_HEADER_BACK', headerOk && backOk)

    expect(richRendered).toBe(true)
    expect(headerOk && backOk).toBe(true)
  })

  it('falls back to static HANDBOOK_SECTIONS when backend value is empty', async () => {
    installFetch({ handbookHtml: '' })
    render(
      <MemoryRouter initialEntries={['/membership-handbook']}>
        <Routes>
          <Route path="/membership-handbook" element={<MembershipHandbook />} />
        </Routes>
      </MemoryRouter>,
    )
    await screen.findByText('会员体系')
    const fallbackOk = Boolean(screen.getByText('会员体系'))
      && Boolean(screen.getByText('升级门槛'))
      && Boolean(screen.getByText('返现乐币'))
    record('M3780_PAGE_FALLBACK_STATIC', fallbackOk)
    expect(fallbackOk).toBe(true)
  })
})

describe('M3780-WEAPP membership handbook route and page', () => {
  it('maps /membership-handbook, navigates via Taro.navigateTo and renders no H5 header', async () => {
    const descriptor = Object.getOwnPropertyDescriptor(env, 'isMiniProgram')
    const navSpy = vi.spyOn(Taro, 'navigateTo').mockImplementation(() => {})
    installFetch({ handbookHtml: '<p>WEAPP_HANDBOOK_3780</p>' })
    try {
      Object.defineProperty(env, 'isMiniProgram', { get: () => true, configurable: true })
      const route = toWeappRoute('/membership-handbook')
      const routeOk = Boolean(route)
        && route.type === 'navigateTo'
        && route.url === '/pages-weapp/membership-handbook/index'
      record('M3780_WEAPP_ROUTE_MAP', routeOk)

      render(
        <MemoryRouter initialEntries={['/membership']}>
          <Routes>
            <Route path="/membership" element={<MembershipCenter />} />
          </Routes>
        </MemoryRouter>,
      )
      await screen.findByText('消费总额')
      fireEvent.click(screen.getByTestId('membership-handbook-entry-row'))
      await waitFor(() => expect(navSpy).toHaveBeenCalledWith({ url: '/pages-weapp/membership-handbook/index' }))
      const navOk = navSpy.mock.calls.some(([arg]) => arg && arg.url === '/pages-weapp/membership-handbook/index')
      record('M3780_WEAPP_NAVIGATE', navOk)
      expect(routeOk).toBe(true)
      expect(navOk).toBe(true)
      cleanup()

      render(
        <MemoryRouter initialEntries={['/membership-handbook']}>
          <Routes>
            <Route path="/membership-handbook" element={<MembershipHandbook />} />
          </Routes>
        </MemoryRouter>,
      )
      await screen.findByText('WEAPP_HANDBOOK_3780')
      const noHeader = document.querySelector('[data-testid="h5-page-header"]') === null
      record('M3780_WEAPP_NO_H5_HEADER', noHeader)
      expect(noHeader).toBe(true)
    } finally {
      if (descriptor) Object.defineProperty(env, 'isMiniProgram', descriptor)
      navSpy.mockRestore()
    }
  })
})

describe('M3780-NEGATIVE old inline accordion detection', () => {
  it('detects legacy accordion DOM while current MembershipCenter has none', async () => {
    installFetch()
    render(
      <MemoryRouter initialEntries={['/membership']}>
        <Routes>
          <Route path="/membership" element={<MembershipCenter />} />
        </Routes>
      </MemoryRouter>,
    )
    await screen.findByText('消费总额')
    const currentHasAccordion = hasInlineAccordion(document.body)

    const legacy = document.createElement('div')
    legacy.innerHTML = '<span>会员规则与权益手册</span><span>展开 ▼</span>'
    document.body.appendChild(legacy)
    const legacyDetected = hasInlineAccordion(legacy)
    legacy.remove()

    const ok = legacyDetected && !currentHasAccordion
    record('M3780_NEGATIVE_OLD_ACCORDION_RED', ok)
    expect(ok).toBe(true)
  })
})
