// #3375 乐器报损 3 页 H5 滚动容器验收（jsdom + @testing-library/react）。
//
// 覆盖（对应 Accepted Plan 的 R1–R4）：
//   R1 丢失记录列表：滚动容器三件套（flex/minHeight/overflowY）+ 末位记录行可点 + 页首在容器外
//   R2 丢失记录详情：同上 + 「恢复上架」末位可点（点击展开恢复表单）
//   R3 登记丢失：同上 + 「提交丢失登记」末位可点（未选乐器 → 就地校验，不发请求）
//   R4 weapp 薄壳：3 个 pages-weapp 薄壳仍渲染同一共用页（关键控件 + 容器 testid 在场）
//
// 每页两条自证伪负例：等价容器分别去掉 overflowY / minHeight:0 → 同一守卫函数必须判假。
// token 用 process.stdout.write（setup.js 屏蔽了 console.log），供 scripts/verify-3375.sh 断言。
import { describe, it, expect, vi, afterEach, beforeEach } from 'vitest'
import { render, waitFor, cleanup, fireEvent } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'

import InstrumentLossManage from '../../src/pages/InstrumentLossManage'
import InstrumentLossDetail from '../../src/pages/InstrumentLossDetail'
import InstrumentLossRegister from '../../src/pages/InstrumentLossRegister'
import InstrumentLossManageShell from '../../src/pages-weapp/instrument-loss-manage/index'
import InstrumentLossDetailShell from '../../src/pages-weapp/instrument-loss-detail/index'
import InstrumentLossRegisterShell from '../../src/pages-weapp/instrument-loss-register/index'
import { dialog } from '../../src/platform'

const token = (line) => process.stdout.write(`${line}\n`)

// ---------------------------------------------------------------- 公共守卫
// D1 唯一判定：可滚动性 = 三项显式契约的 AND。任一缺失即判假（不依赖全局 CSS）。
function isScrollableContainer(el) {
  if (!el) return false
  const computed = window.getComputedStyle(el)
  const overflowOK = computed.overflowY === 'auto'
  const flex = String(el.style.flex || '')
  const flexOK = el.style.flexBasis === '0%' || flex.includes('1 1 0%')
  const minHeightOK = Number.parseFloat(el.style.minHeight || 'NaN') === 0
  return overflowOK && flexOK && minHeightOK
}

const bit = (value) => (value ? 1 : 0)

// shim 下 View → div、Text → span、Button → button；onClick 走 React 合成事件
// （DOM 无 onclick 属性），因此按元素集合 + 文档顺序取末位交互元素。
const INTERACTIVE = 'button, input, textarea, select, a, [data-testid="loss-row"]'

function lastInteractiveIn(scope) {
  if (!scope) return null
  const hits = scope.querySelectorAll(INTERACTIVE)
  return hits.length > 0 ? hits[hits.length - 1] : null
}

// 负例：两个等价容器，各自缺一轴 → 守卫必须判假（可证伪）。
function negativeContainers() {
  const a = document.createElement('div')
  a.setAttribute('data-neg', 'no-overflow')
  a.style.flex = '1 1 0%'
  a.style.minHeight = '0px'
  document.body.appendChild(a)

  const b = document.createElement('div')
  b.setAttribute('data-neg', 'no-min-height')
  b.style.flex = '1 1 0%'
  b.style.overflowY = 'auto'
  document.body.appendChild(b)

  const overflowRed = !isScrollableContainer(a)
  const minHeightRed = !isScrollableContainer(b)
  a.remove()
  b.remove()
  return { overflowRed, minHeightRed }
}

const jsonResponse = (body) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => body,
  clone() { return this },
})

const lossRecords = [
  {
    id: 'rec-open-1', instrument_id: 'inst-1', responsible_party: 'user', user_ratio: 100,
    compensation_cents: 100000, user_burden_cents: 100000, description: '运输途中丢失',
    photos: ['k1', 'k2'], restored_at: null, restored_damaged: false,
    created_at: '2026-11-01T10:00:00Z',
    instrument_brief: { id: 'inst-1', sn: 'SN-3375-1', category_name: '吉他', level_name: '专业', cover_image: '', stock_status: 'lost' },
  },
  {
    id: 'rec-open-2', instrument_id: 'inst-2', responsible_party: 'logistics', user_ratio: 0,
    compensation_cents: 50000, user_burden_cents: 0, description: '物流丢件',
    photos: [], restored_at: null, restored_damaged: false,
    created_at: '2026-10-20T10:00:00Z',
    instrument_brief: { id: 'inst-2', sn: 'SN-3375-2', category_name: '贝斯', level_name: '', cover_image: '', stock_status: 'lost' },
  },
  {
    id: 'rec-done-1', instrument_id: 'inst-3', responsible_party: 'site', user_ratio: 0,
    compensation_cents: 20000, user_burden_cents: 0, description: '网点遗失后找回',
    photos: [], restored_at: '2026-10-02T09:00:00Z', restored_damaged: true,
    restore_description: '已找回，外壳有划痕', restore_photos: [],
    created_at: '2026-10-01T10:00:00Z',
    instrument_brief: { id: 'inst-3', sn: 'SN-3375-3', category_name: '提琴', level_name: '', cover_image: '', stock_status: 'available' },
  },
]

function stubFetch(handler) {
  const original = globalThis.fetch
  const calls = []
  globalThis.fetch = vi.fn(async (url, options = {}) => {
    calls.push({ url: String(url), options })
    if (String(url).includes('/users/me')) {
      return jsonResponse({ code: 20000, data: { business_role: 'site_admin' } })
    }
    return handler(String(url), options)
  })
  return { calls, restore: () => { globalThis.fetch = original } }
}

// 页首「‹」回退控件（H5 独有，weapp 用原生导航栏）——必须留在滚动容器外。
function headerBackEl(scope) {
  return Array.from(scope.querySelectorAll('*'))
    .find((el) => el.children.length === 0 && (el.textContent || '').trim() === '‹') || null
}

beforeEach(() => {
  vi.spyOn(dialog, 'alert').mockResolvedValue(undefined)
})

afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
})

describe('h5-scroll-3375: LossManage', () => {
  it('scroll container is the H5 scroller, last row clickable, header outside', async () => {
    const { calls, restore } = stubFetch((url) => {
      if (url.includes('/instrument-loss?')) {
        return jsonResponse({ code: 20000, data: { list: lossRecords, total: lossRecords.length, page: 1, page_size: 20 } })
      }
      return jsonResponse({ code: 20000, data: {} })
    })
    try {
      const { container } = render(
        <MemoryRouter initialEntries={['/instrument-loss-manage']}>
          <Routes>
            <Route path="/instrument-loss-manage" element={<InstrumentLossManage />} />
            <Route path="/instrument-loss-detail" element={<div data-testid="detail-route">detail</div>} />
            <Route path="/instrument-loss-register" element={<div data-testid="register-route">register</div>} />
          </Routes>
        </MemoryRouter>,
      )

      await waitFor(() => {
        expect(container.querySelectorAll('[data-testid="loss-row"]').length).toBe(3)
      })

      const scroll = container.querySelector('[data-testid="loss-manage-scroll"]')
      token(`LOSS_MANAGE_SCROLL_PRESENT=${bit(scroll)}`)
      token(`LOSS_MANAGE_SCROLL_FLEX_BASIS_0=${bit(scroll && (scroll.style.flexBasis === '0%' || String(scroll.style.flex || '').includes('1 1 0%')))}`)
      token(`LOSS_MANAGE_SCROLL_MIN_HEIGHT_0=${bit(scroll && Number.parseFloat(scroll.style.minHeight || 'NaN') === 0)}`)
      token(`LOSS_MANAGE_SCROLL_OVERFLOW_AUTO=${bit(scroll && window.getComputedStyle(scroll).overflowY === 'auto')}`)

      const rows = container.querySelectorAll('[data-testid="loss-row"]')
      const lastAction = lastInteractiveIn(scroll)
      token(`LOSS_MANAGE_LAST_ACTION_IN_SCROLL=${bit(lastAction && lastAction === rows[rows.length - 1])}`)

      // 页首回退控件必须在滚动容器之外（H5 上标题条不随内容滚走）。
      const header = headerBackEl(container)
      token(`LOSS_MANAGE_HEADER_OUTSIDE=${bit(header && scroll && !scroll.contains(header))}`)

      // 根层固定视口高（100vh）且本身不是滚动容器。
      const root = scroll ? scroll.parentElement : null
      token(`LOSS_MANAGE_ROOT_BOUNDED=${bit(root && root !== scroll && root.style.height === '100vh')}`)

      const guard = isScrollableContainer(scroll)
      const neg = negativeContainers()
      token(`LOSS_MANAGE_NO_OVERFLOW_RED=${bit(neg.overflowRed)}`)
      token(`LOSS_MANAGE_NO_MIN_HEIGHT_RED=${bit(neg.minHeightRed)}`)

      expect(guard).toBe(true)

      // 末位记录行（容器内 DOM 顺序最后一个交互控件）点击 → 详情路由。
      fireEvent.click(lastAction)
      await waitFor(() => {
        expect(container.querySelector('[data-testid="detail-route"]')).toBeTruthy()
      })
      token('LOSS_MANAGE_LAST_ACTION_CLICK_OK=1')

      expect(calls.some((c) => c.url.includes('/instrument-loss?'))).toBe(true)
    } finally {
      restore()
    }
  })
})

describe('h5-scroll-3375: LossDetail', () => {
  it('scroll container is the H5 scroller, restore action reachable and clickable', async () => {
    const { restore } = stubFetch((url) => {
      if (url.includes('/instrument-loss/rec-open-1')) {
        return jsonResponse({ code: 20000, data: lossRecords[0] })
      }
      return jsonResponse({ code: 20000, data: {} })
    })
    try {
      const { container } = render(
        <MemoryRouter initialEntries={['/instrument-loss-detail?id=rec-open-1']}>
          <Routes>
            <Route path="/instrument-loss-detail" element={<InstrumentLossDetail />} />
          </Routes>
        </MemoryRouter>,
      )

      await waitFor(() => {
        expect(container.textContent).toContain('SN: SN-3375-1')
      })

      const scroll = container.querySelector('[data-testid="loss-detail-scroll"]')
      token(`LOSS_DETAIL_SCROLL_PRESENT=${bit(scroll)}`)
      token(`LOSS_DETAIL_SCROLL_FLEX_BASIS_0=${bit(scroll && (scroll.style.flexBasis === '0%' || String(scroll.style.flex || '').includes('1 1 0%')))}`)
      token(`LOSS_DETAIL_SCROLL_MIN_HEIGHT_0=${bit(scroll && Number.parseFloat(scroll.style.minHeight || 'NaN') === 0)}`)
      token(`LOSS_DETAIL_SCROLL_OVERFLOW_AUTO=${bit(scroll && window.getComputedStyle(scroll).overflowY === 'auto')}`)

      const restoreBtn = container.querySelector('[data-testid="loss-open-restore"]')
      const lastAction = lastInteractiveIn(scroll)
      token(`LOSS_DETAIL_LAST_ACTION_IN_SCROLL=${bit(restoreBtn && lastAction === restoreBtn)}`)

      const header = headerBackEl(container)
      token(`LOSS_DETAIL_HEADER_OUTSIDE=${bit(header && scroll && !scroll.contains(header))}`)

      const guard = isScrollableContainer(scroll)
      const neg = negativeContainers()
      token(`LOSS_DETAIL_NO_OVERFLOW_RED=${bit(neg.overflowRed)}`)
      token(`LOSS_DETAIL_NO_MIN_HEIGHT_RED=${bit(neg.minHeightRed)}`)

      expect(guard).toBe(true)

      // 末位动作「恢复上架」点击 → 恢复表单展开。
      fireEvent.click(lastAction)
      await waitFor(() => {
        expect(container.querySelector('[data-testid="loss-submit-restore"]')).toBeTruthy()
      })
      token('LOSS_DETAIL_LAST_ACTION_CLICK_OK=1')
    } finally {
      restore()
    }
  })
})

describe('h5-scroll-3375: LossRegister', () => {
  it('scroll container is the H5 scroller, submit reachable and validates in place', async () => {
    const { calls, restore } = stubFetch(() => jsonResponse({ code: 20000, data: {} }))
    try {
      const { container } = render(
        <MemoryRouter initialEntries={['/instrument-loss-register']}>
          <Routes>
            <Route path="/instrument-loss-register" element={<InstrumentLossRegister />} />
          </Routes>
        </MemoryRouter>,
      )

      await waitFor(() => {
        expect(container.textContent).toContain('提交丢失登记')
      })

      const scroll = container.querySelector('[data-testid="loss-register-scroll"]')
      token(`LOSS_REGISTER_SCROLL_PRESENT=${bit(scroll)}`)
      token(`LOSS_REGISTER_SCROLL_FLEX_BASIS_0=${bit(scroll && (scroll.style.flexBasis === '0%' || String(scroll.style.flex || '').includes('1 1 0%')))}`)
      token(`LOSS_REGISTER_SCROLL_MIN_HEIGHT_0=${bit(scroll && Number.parseFloat(scroll.style.minHeight || 'NaN') === 0)}`)
      token(`LOSS_REGISTER_SCROLL_OVERFLOW_AUTO=${bit(scroll && window.getComputedStyle(scroll).overflowY === 'auto')}`)

      const submit = container.querySelector('[data-testid="loss-submit"]')
      const lastAction = lastInteractiveIn(scroll)
      token(`LOSS_REGISTER_LAST_ACTION_IN_SCROLL=${bit(submit && lastAction === submit)}`)

      const header = headerBackEl(container)
      token(`LOSS_REGISTER_HEADER_OUTSIDE=${bit(header && scroll && !scroll.contains(header))}`)

      const guard = isScrollableContainer(scroll)
      const neg = negativeContainers()
      token(`LOSS_REGISTER_NO_OVERFLOW_RED=${bit(neg.overflowRed)}`)
      token(`LOSS_REGISTER_NO_MIN_HEIGHT_RED=${bit(neg.minHeightRed)}`)

      expect(guard).toBe(true)

      // 未选乐器直接点提交 → 就地校验，不发 POST（提交按钮是可点控件）。
      fireEvent.click(lastAction)
      await waitFor(() => expect(dialog.alert).toHaveBeenCalled())
      const noInstrumentAlert = dialog.alert.mock.calls.some((c) => String(c[0]).includes('请选择丢失的乐器'))
      const posted = calls.some((c) => c.url.includes('/instruments/') && c.url.includes('/lost'))
      token(`LOSS_REGISTER_LAST_ACTION_CLICK_OK=${bit(noInstrumentAlert && !posted)}`)
    } finally {
      restore()
    }
  })
})

describe('h5-scroll-3375: weapp shells', () => {
  it('renders the shared pages from the weapp shells (no weapp-side drift)', async () => {
    const { restore } = stubFetch((url) => {
      if (url.includes('/instrument-loss?') && !url.includes('/instrument-loss/')) {
        return jsonResponse({ code: 20000, data: { list: lossRecords, total: lossRecords.length, page: 1, page_size: 20 } })
      }
      if (url.includes('/instrument-loss/rec-open-1')) {
        return jsonResponse({ code: 20000, data: lossRecords[0] })
      }
      return jsonResponse({ code: 20000, data: {} })
    })
    try {
      const manage = render(
        <MemoryRouter initialEntries={['/instrument-loss-manage']}>
          <Routes>
            <Route path="/instrument-loss-manage" element={<InstrumentLossManageShell />} />
          </Routes>
        </MemoryRouter>,
      )
      await waitFor(() => {
        expect(manage.container.querySelector('[data-testid="loss-register-entry"]')).toBeTruthy()
      }, { timeout: 5000 })
      token(`WEAPP_SHELL_MANAGE_RENDER=${bit(
        manage.container.querySelector('[data-testid="loss-register-entry"]')
        && manage.container.querySelector('[data-testid="loss-manage-scroll"]'),
      )}`)

      const detail = render(
        <MemoryRouter initialEntries={['/instrument-loss-detail?id=rec-open-1']}>
          <Routes>
            <Route path="/instrument-loss-detail" element={<InstrumentLossDetailShell />} />
          </Routes>
        </MemoryRouter>,
      )
      await waitFor(() => {
        expect(detail.container.querySelector('[data-testid="loss-open-restore"]')).toBeTruthy()
      }, { timeout: 5000 })
      token(`WEAPP_SHELL_DETAIL_RENDER=${bit(
        detail.container.querySelector('[data-testid="loss-open-restore"]')
        && detail.container.querySelector('[data-testid="loss-detail-scroll"]'),
      )}`)

      const register = render(
        <MemoryRouter initialEntries={['/instrument-loss-register']}>
          <Routes>
            <Route path="/instrument-loss-register" element={<InstrumentLossRegisterShell />} />
          </Routes>
        </MemoryRouter>,
      )
      await waitFor(() => {
        expect(register.container.querySelector('[data-testid="loss-submit"]')).toBeTruthy()
      }, { timeout: 5000 })
      token(`WEAPP_SHELL_REGISTER_RENDER=${bit(
        register.container.querySelector('[data-testid="loss-submit"]')
        && register.container.querySelector('[data-testid="loss-register-scroll"]'),
      )}`)
    } finally {
      restore()
    }
  })
})
