// #3314 R5/R6：核身页状态条「多行逐行成块」+ 修复后 uploaded 态采集入口可见可点。
//
// 契约（Accepted Plan §1.6 / §1.7）：
//   R5：5 个状态条形态（verified / 取数失败 unknown / none / pending_review / rejected）
//       渲染后，`[data-testid="face-verify-status-bar"]` 内每个 <span> 的 computed
//       display 必须是 block；另加 H5 的 pending_review 同断言。负例控制：裸 inline
//       span 的 computed display 不得是 block（证明断言有鉴别力）。
//   R6：uploaded + 证件照齐（weapp）→ 出现快门文案「拍照」且**无**状态条；
//       对照 pending_review → 有状态条、**无**快门（未审核不得放行采集）。
//
// 证据 token 走 process.stdout（setup.js 已 mock console.log，见既有 page-smoke 用例）。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, waitFor } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import Taro from '@tarojs/taro'
import * as platformMock from '../../src/platform'
import FaceVerify from '../../src/pages/FaceVerify'

vi.mock('../../src/platform', async () => {
  const actual = await import('../../src/platform/index.weapp')
  const state = { miniProgram: true }
  const env = { ...actual.env, apiBaseUrl: '/api' }
  Object.defineProperty(env, 'isMiniProgram', { get: () => state.miniProgram, configurable: true })
  return { ...actual, env, __envState: state }
})

const emit = (token) => process.stdout.write(`${token}\n`)

// weapp/H5 都经 `platform.request` → `Taro.request`（vitest 别名到 taro-stub），
// 因此这里打桩 Taro.request，而不是全局 fetch。
const stubApi = ({ me, meCode = 20000, capability = { auto_enabled: false } }) => {
  vi.spyOn(Taro, 'request').mockImplementation((opts = {}) => {
    const url = String(opts.url || '')
    let data
    if (url.includes('/users/me')) data = { code: meCode, data: me, message: 'ok' }
    else if (url.includes('/config')) data = { code: 20000, data: { face_verify: capability }, message: 'ok' }
    else data = { code: 20000, data: {}, message: 'ok' }
    opts.success?.({ statusCode: 200, header: { 'content-type': 'application/json' }, data })
    return undefined
  })
}

const idPhoto = {
  id_photo_front: 'https://cdn.example.com/front.jpg',
  id_photo_back: 'https://cdn.example.com/back.jpg',
}

// 5 个状态条形态（weapp 渲染）。
const STATUS_BAR_STATES = [
  { name: 'verified', me: { id_verify_status: 'verified' } },
  { name: 'unknown', me: {}, meCode: 50000 },
  { name: 'none', me: { id_verify_status: 'none' } },
  { name: 'pending_review', me: { id_verify_status: 'pending_review', ...idPhoto } },
  { name: 'rejected', me: { id_verify_status: 'rejected', ...idPhoto } },
]

const renderPage = () => render(
  <MemoryRouter initialEntries={['/face-verify']}>
    <Routes>
      <Route path="/face-verify" element={<FaceVerify />} />
      <Route path="/profile" element={<div data-testid="route-profile">profile</div>} />
    </Routes>
  </MemoryRouter>,
)

const applyFixture = (state) => {
  window.localStorage.clear()
  window.localStorage.setItem('token', 'smoke.token')
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
  window.localStorage.setItem('app_config', JSON.stringify({ face_verify: { auto_enabled: false } }))
  stubApi(state)
  vi.spyOn(Taro, 'getSystemInfoSync').mockReturnValue({
    windowWidth: 375, windowHeight: 667, statusBarHeight: 20, platform: 'devtools',
  })
}

const statusBar = (container) => container.querySelector('[data-testid="face-verify-status-bar"]')

const statusBarSpans = (container) => {
  const bar = statusBar(container)
  return bar ? Array.from(bar.querySelectorAll('span')) : []
}

const displayOf = (el) => window.getComputedStyle(el).display

// 按**精确文本**匹配元素（快门文案「拍照」与说明句「…点击下方快门拍照…」必须区分开）。
const exactTextNodes = (container, text) => Array.from(container.querySelectorAll('*'))
  .filter((el) => el.children.length === 0 && el.textContent.trim() === text)

beforeEach(() => {
  platformMock.__envState.miniProgram = true
  vi.spyOn(Taro, 'navigateBack').mockImplementation(() => {})
  vi.spyOn(Taro, 'reLaunch').mockResolvedValue({})
  vi.spyOn(Taro, 'switchTab').mockImplementation(() => {})
  vi.spyOn(Taro, 'getCurrentPages').mockReturnValue([{}, {}])
})

afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})

describe('R5 状态条多行逐行成块（weapp 5 形态 + H5 pending_review）', () => {
  it('每个状态条内的 span computed display 都是 block', async () => {
    const checked = []
    const inlineOffenders = []

    for (const state of STATUS_BAR_STATES) {
      applyFixture(state)
      const { container } = renderPage()
      await waitFor(() => expect(statusBar(container)).toBeTruthy())

      const spans = statusBarSpans(container)
      expect(spans.length).toBeGreaterThan(0)
      for (const span of spans) {
        if (displayOf(span) !== 'block') {
          inlineOffenders.push(`${state.name}:${span.textContent.slice(0, 12)}=${displayOf(span)}`)
        }
      }
      checked.push(state.name)
      cleanup()
    }

    // 同一函数、同一页面在 H5 也生效（H5 shim 的 span 同为 inline）。
    platformMock.__envState.miniProgram = false
    applyFixture({ me: { id_verify_status: 'pending_review', ...idPhoto } })
    const h5 = renderPage()
    await waitFor(() => expect(statusBar(h5.container)).toBeTruthy())
    for (const span of statusBarSpans(h5.container)) {
      if (displayOf(span) !== 'block') {
        inlineOffenders.push(`h5-pending_review:${span.textContent.slice(0, 12)}=${displayOf(span)}`)
      }
    }
    cleanup()

    expect(checked).toEqual(['verified', 'unknown', 'none', 'pending_review', 'rejected'])
    expect(inlineOffenders).toEqual([])

    emit(`L1_BLOCK_ALL_STATES=${inlineOffenders.length === 0 ? 1 : 0}`)
    emit(`L2_STATES_COVERED=${checked.length}`)
  })

  it('负例控制：裸 inline span 的 computed display 不是 block（断言有鉴别力）', () => {
    const { container } = render(<span style={{ fontSize: 12 }}>bare-inline</span>)
    const span = container.querySelector('span')
    expect(span).toBeTruthy()
    expect(displayOf(span)).not.toBe('block')
    emit(`L3_INLINE_NEGATIVE=${displayOf(span) !== 'block' ? 1 : 0}`)
  })
})

describe('R6 uploaded 态采集入口可见可点（对照 pending_review 不得放行）', () => {
  it('uploaded + 证件照齐 → 出现快门「拍照」且无状态条', async () => {
    applyFixture({ me: { id_verify_status: 'uploaded', ...idPhoto } })
    const { container } = renderPage()

    await waitFor(() => expect(exactTextNodes(container, '拍照').length).toBeGreaterThan(0))
    expect(container.querySelector('[data-testid="face-verify-manual-channel"]')).toBeTruthy()
    expect(statusBar(container)).toBeNull()

    emit('E1_UPLOADED_SHUTTER=1')
    emit('E2_UPLOADED_NO_STATUS_BAR=1')
  })

  it('pending_review → 有状态条、无快门（未审核不得放行采集）', async () => {
    applyFixture({ me: { id_verify_status: 'pending_review', ...idPhoto } })
    const { container } = renderPage()

    await waitFor(() => expect(statusBar(container)).toBeTruthy())
    expect(exactTextNodes(container, '拍照').length).toBe(0)
    expect(container.querySelector('[data-testid="face-verify-manual-channel"]')).toBeNull()

    emit('E3_PENDING_NO_SHUTTER=1')
  })
})
