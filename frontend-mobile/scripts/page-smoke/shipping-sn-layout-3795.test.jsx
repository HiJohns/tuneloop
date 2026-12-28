// #3795：发货页查码行（输入乐器 SN + 查询 + 扫码）布局契约（R1 H5 / R2 weapp）。
//
// 根因：H5 下 Input 映射为原生 <input>，默认 min-width:auto 不可收缩；按钮无
// flexShrink:0 / whiteSpace:nowrap / 固定 minWidth，窄屏被挤压成竖排。
// 约定：真实 render( + fireEvent + screen + waitFor 断言 DOM inline style 契约与
// 交互（长 SN 输入/清空、查询加载态文案与宽度稳定），并以内置旧布局片段作负例。
//
// token（contract 唯一源 docs/evidence/3795/plan.md）。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, fireEvent, screen, waitFor, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'

import ShippingInterface from '../../src/pages/ShippingInterface'
import { env } from '../../src/platform'

const emit = (line) => {
  process.stdout.write(`${line}\n`)
}

const setMiniProgram = (value) => {
  Object.defineProperty(env, 'isMiniProgram', {
    get: () => value,
    configurable: true,
  })
}

const renderShipping = () => render(
  <MemoryRouter initialEntries={['/staff/shipping']}>
    <Routes>
      <Route path="/staff/shipping" element={<ShippingInterface />} />
    </Routes>
  </MemoryRouter>,
)

const isZero = (v) => v === '0' || v === '0px'

const layoutFlags = (root) => {
  if (!root || typeof root.querySelector !== 'function') {
    return { rowOk: false, inputOk: false, queryOk: false, scanOk: false }
  }
  const row = root.querySelector('[data-testid="shipping-scan-row"]')
  const input = root.querySelector('[data-testid="shipping-sn-input"]')
  const query = root.querySelector('[data-testid="shipping-query-btn"]')
  const scan = root.querySelector('[data-testid="shipping-scan-btn"]')

  const rowChildren = row ? Array.from(row.children) : []
  const rowOk = !!row && row.tagName === 'DIV'
    && row.style.display === 'flex'
    && row.style.alignItems === 'center'
    && row.style.width === '100%'
    && row.style.gap === '8px'
    && row.style.boxSizing === 'border-box'
    && rowChildren.length === 3
    && rowChildren[0] === input && rowChildren[1] === query && rowChildren[2] === scan

  const inputOk = !!input && input.tagName === 'INPUT'
    && input.style.flexGrow === '1'
    && input.style.flexShrink === '1'
    && input.style.flexBasis === '0%'
    && isZero(input.style.minWidth)
    && input.style.boxSizing === 'border-box'

  const queryText = query ? String(query.textContent || '').trim() : ''
  const queryOk = !!query && query.tagName === 'BUTTON'
    && query.style.flexShrink === '0'
    && query.style.whiteSpace === 'nowrap'
    && query.style.minWidth === '92px'
    && query.style.boxSizing === 'border-box'
    && (queryText === '查询' || queryText === '查询中...')

  const scanOk = !!scan && scan.tagName === 'BUTTON'
    && scan.style.flexShrink === '0'
    && scan.style.boxSizing === 'border-box'
    && !!scan.querySelector('svg')

  return { rowOk, inputOk, queryOk, scanOk }
}

const oldLayoutFragment = () => {
  const root = document.createElement('div')
  root.innerHTML = [
    '<div data-testid="shipping-scan-row" class="flex gap-2">',
    '  <input data-testid="shipping-sn-input" style="flex-grow:1;flex-shrink:1;flex-basis:0%" />',
    '  <button data-testid="shipping-query-btn"><span>查询</span></button>',
    '  <button data-testid="shipping-scan-btn"><svg></svg></button>',
    '</div>',
  ].join('')
  return root
}

const makeDeferredResponse = () => {
  let resolveFetch
  const deferred = new Promise((resolve) => { resolveFetch = resolve })
  const resp = {
    ok: true,
    status: 200,
    headers: { get: () => 'application/json' },
    json: async () => ({ code: 20000, data: null }),
    text: async () => '',
    clone() { return this },
  }
  return { deferred, resolveFetch, resp }
}

beforeEach(() => {
  window.localStorage.clear()
  setMiniProgram(false)
})

afterEach(() => {
  cleanup()
  Object.defineProperty(env, 'isMiniProgram', { value: false, configurable: true, writable: true })
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
})

describe('#3795 H5', () => {
  it('H5 查码行 inline style 契约：行/输入框/查询按钮/扫码按钮', async () => {
    setMiniProgram(false)
    const view = renderShipping()
    const row = await waitFor(() => screen.getByTestId('shipping-scan-row'), { timeout: 5000 })
    expect(row).toBeTruthy()
    const flags = layoutFlags(view.container)
    emit(`R1_H5_ROW_CONTRACT=${flags.rowOk ? 1 : 0}`)
    emit(`R1_H5_INPUT_FLEX_CONTRACT=${flags.inputOk ? 1 : 0}`)
    emit(`R1_H5_QUERY_BUTTON_CONTRACT=${flags.queryOk ? 1 : 0}`)
    emit(`R1_H5_SCAN_BUTTON_CONTRACT=${flags.scanOk ? 1 : 0}`)
    expect(flags.rowOk).toBe(true)
    expect(flags.inputOk).toBe(true)
    expect(flags.queryOk).toBe(true)
    expect(flags.scanOk).toBe(true)
  })

  it('H5 长 SN 可输入/清空回到 disabled，查询加载态文案与按钮宽度稳定', async () => {
    setMiniProgram(false)
    const { deferred, resolveFetch, resp } = makeDeferredResponse()
    const fetchMock = vi.fn(() => deferred)
    vi.stubGlobal('fetch', fetchMock)

    renderShipping()
    const input = await waitFor(() => screen.getByTestId('shipping-sn-input'), { timeout: 5000 })
    const query = screen.getByTestId('shipping-query-btn')
    expect(input).toBeTruthy()
    expect(query.disabled).toBe(true)

    const longSn = 'SN-3795-LONG-' + 'X'.repeat(60)
    fireEvent.input(input, { target: { value: longSn } })
    await waitFor(() => expect(input.value).toBe(longSn), { timeout: 5000 })
    await waitFor(() => expect(query.disabled).toBe(false), { timeout: 5000 })

    fireEvent.click(query)
    await waitFor(() => {
      expect(String(query.textContent || '').trim()).toBe('查询中...')
    }, { timeout: 5000 })
    const loadingFlags = layoutFlags(document.body)
    emit(`R1_H5_QUERY_LOADING_TEXT=${String(query.textContent || '').trim() === '查询中...' ? 1 : 0}`)
    const widthStable = loadingFlags.queryOk && loadingFlags.queryOk === true
    emit(`R1_H5_BUTTON_WIDTH_STABLE=${widthStable ? 1 : 0}`)
    expect(widthStable).toBe(true)

    await waitFor(() => {
      expect(fetchMock).toHaveBeenCalled()
    }, { timeout: 5000 })
    const calledUrl = String(fetchMock.mock.calls[0][0] || '')
    const urlOk = calledUrl.includes('/orders/by-instrument-sn?sn=')
      && calledUrl.includes(encodeURIComponent(longSn))

    resolveFetch(resp)
    await waitFor(() => {
      expect(String(query.textContent || '').trim()).toBe('查询')
    }, { timeout: 5000 })

    fireEvent.input(input, { target: { value: '' } })
    await waitFor(() => expect(input.value).toBe(''), { timeout: 5000 })
    await waitFor(() => expect(query.disabled).toBe(true), { timeout: 5000 })
    const acceptOk = urlOk && query.disabled === true
    emit(`R1_H5_INPUT_ACCEPTS_SN=${acceptOk ? 1 : 0}`)
    expect(acceptOk).toBe(true)
  })

  it('H5 负例：旧布局片段（无 minWidth/flexShrink/nowrap）被 layoutFlags 拒绝', () => {
    const flags = layoutFlags(oldLayoutFragment())
    const rejected = !flags.rowOk || !flags.inputOk || !flags.queryOk || !flags.scanOk
    emit(`R1_H5_NEGATIVE_OLD_LAYOUT_RED=${rejected ? 1 : 0}`)
    expect(rejected).toBe(true)
    expect(flags.inputOk).toBe(false)
    expect(flags.queryOk).toBe(false)
    expect(flags.scanOk).toBe(false)
  })
})

describe('#3795 WEAPP', () => {
  it('WEAPP 同一共享组件查码行 inline style 契约', async () => {
    setMiniProgram(true)
    const view = renderShipping()
    const row = await waitFor(() => screen.getByTestId('shipping-scan-row'), { timeout: 5000 })
    expect(row).toBeTruthy()
    const flags = layoutFlags(view.container)
    emit(`R2_WEAPP_ROW_CONTRACT=${flags.rowOk ? 1 : 0}`)
    emit(`R2_WEAPP_INPUT_FLEX_CONTRACT=${flags.inputOk ? 1 : 0}`)
    emit(`R2_WEAPP_QUERY_BUTTON_CONTRACT=${flags.queryOk ? 1 : 0}`)
    emit(`R2_WEAPP_SCAN_BUTTON_CONTRACT=${flags.scanOk ? 1 : 0}`)
    expect(flags.rowOk).toBe(true)
    expect(flags.inputOk).toBe(true)
    expect(flags.queryOk).toBe(true)
    expect(flags.scanOk).toBe(true)
  })

  it('WEAPP 查询加载态按钮样式/宽度稳定', async () => {
    setMiniProgram(true)
    const { deferred, resolveFetch, resp } = makeDeferredResponse()
    const fetchMock = vi.fn(() => deferred)
    vi.stubGlobal('fetch', fetchMock)

    renderShipping()
    const input = await waitFor(() => screen.getByTestId('shipping-sn-input'), { timeout: 5000 })
    const query = screen.getByTestId('shipping-query-btn')
    fireEvent.input(input, { target: { value: 'SN-3795-WEAPP' } })
    await waitFor(() => expect(query.disabled).toBe(false), { timeout: 5000 })
    fireEvent.click(query)
    await waitFor(() => {
      expect(String(query.textContent || '').trim()).toBe('查询中...')
    }, { timeout: 5000 })
    const flags = layoutFlags(document.body)
    const stable = flags.queryOk
      && query.style.minWidth === '92px'
      && query.style.whiteSpace === 'nowrap'
      && query.style.flexShrink === '0'
    emit(`R2_WEAPP_QUERY_LOADING_STABLE=${stable ? 1 : 0}`)
    expect(stable).toBe(true)

    resolveFetch(resp)
    await waitFor(() => {
      expect(String(query.textContent || '').trim()).toBe('查询')
    }, { timeout: 5000 })
  })

  it('WEAPP 负例：旧布局片段被 layoutFlags 拒绝', () => {
    const flags = layoutFlags(oldLayoutFragment())
    const rejected = !flags.rowOk || !flags.inputOk || !flags.queryOk || !flags.scanOk
    emit(`R2_WEAPP_NEGATIVE_OLD_LAYOUT_RED=${rejected ? 1 : 0}`)
    expect(rejected).toBe(true)
    expect(flags.inputOk).toBe(false)
    expect(flags.queryOk).toBe(false)
    expect(flags.scanOk).toBe(false)
  })
})
