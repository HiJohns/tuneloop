// #3374 技师端 3 页 H5 滚动容器验收（jsdom + @testing-library/react）。
//
// 覆盖（对应 Accepted Plan 的 R1–R4）：
//   R1 维修师列表：滚动容器三件套（flex/minHeight/overflowY）+ 最后一张卡 CTA 为容器内末位控件且可点（→ 详情）
//                  + 页首「我的维修」与底栏在容器外 + 根层限高
//   R2 维修师详情：同上 + 固定「创建维修订单」是文档末位交互控件且**不在**容器内 + 可点（→ 创建页）
//   R3 维修师工作台：同上 + 容器内末位按钮「填写报价」可点（→ 展开报价面板）
//   R4 weapp 薄壳：3 个 pages-weapp 薄壳仍渲染同一共用页（关键控件 + 容器 testid 在场）
//
// 每页两条自证伪负例：等价容器分别去掉 overflowY / minHeight:0 → 同一守卫函数必须判假。
// token 用 process.stdout.write（setup.js 屏蔽了 console.log），供 scripts/verify-3374.sh 采集。
import { describe, it, expect, vi, afterEach, beforeEach } from 'vitest'
import { render, waitFor, cleanup, fireEvent, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation } from 'react-router-dom'

import TechList from '../../src/pages/TechList'
import TechDetail from '../../src/pages/TechDetail'
import TechRepairWorkbench from '../../src/pages/TechRepairWorkbench'
import TechListShell from '../../src/pages-weapp/tech-list/index'
import TechDetailShell from '../../src/pages-weapp/tech-detail/index'
import TechRepairWorkbenchShell from '../../src/pages-weapp/tech-repair-workbench/index'
import { dialog } from '../../src/platform'
import { customerToken } from './mock-platform'

const token = (line) => process.stdout.write(`${line}\n`)
const bit = (value) => (value ? 1 : 0)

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

// shim 下 View → div、Text → span、Button → button；onClick 走 React 合成事件
// （DOM 无 onclick 属性），因此按元素集合 + 文档顺序取末位交互元素。
const INTERACTIVE = 'button, input, textarea, select, a'

function lastInteractiveIn(scope) {
  if (!scope) return null
  const hits = scope.querySelectorAll(INTERACTIVE)
  return hits.length > 0 ? hits[hits.length - 1] : null
}

const insideScroll = (el, scroll) => Boolean(el && scroll && scroll.contains(el))

// 叶子文本定位（View/Text 的 onClick 挂在 React 合成事件上，无法用 [onclick] 选择器）。
function leafWithText(scope, text) {
  return Array.from(scope.querySelectorAll('*'))
    .find((el) => el.children.length === 0 && (el.textContent || '').trim() === text) || null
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

function stubFetch(handler) {
  const original = globalThis.fetch
  const calls = []
  globalThis.fetch = vi.fn(async (url, options = {}) => {
    calls.push({ url: String(url), options })
    return handler(String(url), options)
  })
  return { calls, restore: () => { globalThis.fetch = original } }
}

// 导航探针（沿用 tech-list-3227 的 useLocation 手法）：回读 pathname+search。
const Probe = () => {
  const location = useLocation()
  return <div data-testid="probe-route">{`${location.pathname}${location.search}`}</div>
}
const route = (container) => container.querySelector('[data-testid="probe-route"]')?.textContent

// ---------------------------------------------------------------- 夹具
const TECHNICIANS = [
  {
    technician_id: 'tech-1',
    name: '张鸿波',
    avatar_thumb: '/uploads/media/zhang_thumb.jpg',
    experience: JSON.stringify([
      { craft: '提琴制作与维修', years: 26 },
      { craft: '琴弓更换弓毛', years: 26 },
    ]),
    bio: '<p>张鸿波，毕业于中央音乐学院提琴制作中心，从事提琴制作、修复与声学调试工作。</p>',
  },
  {
    technician_id: 'tech-2',
    name: '李敏',
    avatar_thumb: null,
    experience: [{ craft: '钢琴', years: 12 }],
    bio: '<p>钢琴维修 12 年，熟悉施坦威、雅马哈立式与三角钢琴调律。</p>',
  },
  {
    technician_id: 'tech-3',
    name: '陈志远',
    experience: [
      { craft: '琴颈校正', years: 8 },
      { craft: '指板更换', years: 8 },
      { craft: '音柱调整', years: 8 },
      { craft: '上门维修', years: 8 },
    ],
    bio: '<p>小提琴维修 8 年，擅长琴颈校正、指板更换与整体手感调校。</p>',
  },
]

const TECH_DETAIL_FIXTURE = {
  technician_id: 'tech-1',
  name: '张鸿波',
  avatar: '/uploads/media/zhang.jpg',
  experience: [
    { craft: '提琴制作与维修', years: 26 },
    { craft: '琴弓更换弓毛', years: 26 },
  ],
  bio: '<p>纯文本介绍：提琴制作、修复与声学调试。</p>',
}

const WORKBENCH_ROW = {
  id: 'rr-1',
  repair_code: 'RS-3374-1',
  status: 'pending_quote',
  user_name: '张三',
  created_at: '2026-12-01T02:00:00Z',
  description: '琴颈校正',
  photos: [],
  video_url: null,
}

// 统一 fetch 分发：三个页面共用一份（各 describe 只声明自己关心的响应）。
function techFetch(url) {
  if (url.includes('/common/repair-technicians/active-session-count')) {
    return jsonResponse({ code: 20000, data: { count: 1 } })
  }
  if (url.includes('/common/repair-technicians/tech-1')) {
    return jsonResponse({ code: 20000, data: TECH_DETAIL_FIXTURE })
  }
  if (url.includes('/common/repair-technicians')) {
    return jsonResponse({ code: 20000, data: { list: TECHNICIANS } })
  }
  if (url.includes('/repair-services')) {
    const pending = url.includes('status=pending_quote')
    return jsonResponse({ code: 20000, data: { list: pending ? [WORKBENCH_ROW] : [] } })
  }
  return jsonResponse({ code: 20000, data: {} })
}

beforeEach(() => {
  // 维修区属顾客域（#2050 员工只渲染空视图）→ 必须显式顾客身份。
  window.localStorage.setItem('token', customerToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
  vi.spyOn(dialog, 'alert').mockResolvedValue(undefined)
})

afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})

describe('h5-scroll-3374: TechList', () => {
  it('scroll container is the H5 scroller, last card CTA clickable, header/nav outside', async () => {
    const { calls, restore } = stubFetch(techFetch)
    try {
      const { container } = render(
        <MemoryRouter initialEntries={['/tech-list']}>
          <Routes>
            <Route path="/tech-list" element={<TechList />} />
            <Route path="/tech-detail" element={<Probe />} />
          </Routes>
        </MemoryRouter>,
      )

      await waitFor(() => {
        expect(container.querySelectorAll('[data-testid="tech-card"]').length).toBe(3)
      })

      const scroll = container.querySelector('[data-testid="tech-list-scroll"]')
      token(`TECH_LIST_SCROLL_PRESENT=${bit(scroll)}`)
      token(`TECH_LIST_SCROLL_FLEX_BASIS_0=${bit(scroll && (scroll.style.flexBasis === '0%' || String(scroll.style.flex || '').includes('1 1 0%')))}`)
      token(`TECH_LIST_SCROLL_MIN_HEIGHT_0=${bit(scroll && Number.parseFloat(scroll.style.minHeight || 'NaN') === 0)}`)
      token(`TECH_LIST_SCROLL_OVERFLOW_AUTO=${bit(scroll && window.getComputedStyle(scroll).overflowY === 'auto')}`)

      // 容器内 DOM 顺序最后一个交互控件 = 最后一张卡的通栏 CTA。
      const cards = container.querySelectorAll('[data-testid="tech-card"]')
      const lastCta = cards[cards.length - 1].querySelector('[data-testid="tech-detail-cta"]')
      const lastAction = lastInteractiveIn(scroll)
      token(`TECH_LIST_LAST_ACTION_IN_SCROLL=${bit(lastAction && lastAction === lastCta)}`)

      // 页首「我的维修」入口与底栏必须在滚动容器之外（H5 不随内容滚走）。
      const headerEntry = leafWithText(container, '我的维修')
      token(`TECH_LIST_HEADER_OUTSIDE=${bit(headerEntry && scroll && !insideScroll(headerEntry, scroll))}`)
      const navHome = leafWithText(container, '首页')
      token(`TECH_LIST_NAV_OUTSIDE=${bit(navHome && scroll && !insideScroll(navHome, scroll))}`)

      // 根层固定视口高（100vh）且本身不是滚动容器。
      const root = scroll ? scroll.parentElement : null
      token(`TECH_LIST_ROOT_BOUNDED=${bit(root && root !== scroll && root.style.height === '100vh' && window.getComputedStyle(root).overflowY !== 'auto')}`)

      const neg = negativeContainers()
      token(`TECH_LIST_NO_OVERFLOW_RED=${bit(neg.overflowRed)}`)
      token(`TECH_LIST_NO_MIN_HEIGHT_RED=${bit(neg.minHeightRed)}`)

      // 全部 token 先落到产物（即使守卫判假也保留诊断信息），再断言。
      expect(isScrollableContainer(scroll)).toBe(true)
      expect(lastAction === lastCta).toBe(true)
      expect(insideScroll(headerEntry, scroll)).toBe(false)
      expect(insideScroll(navHome, scroll)).toBe(false)
      expect(neg).toEqual({ overflowRed: true, minHeightRed: true })

      // 末位 CTA 点击 → 详情路由（可点证明）。
      fireEvent.click(lastAction)
      await waitFor(() => {
        expect(route(container)).toBe('/tech-detail?technician_id=tech-3')
      })
      token('TECH_LIST_LAST_ACTION_CLICK_OK=1')

      expect(calls.some((c) => c.url.includes('/common/repair-technicians'))).toBe(true)
    } finally {
      restore()
    }
  })
})

describe('h5-scroll-3374: TechDetail', () => {
  it('scroll container is the H5 scroller, fixed CTA outside and clickable', async () => {
    const { restore } = stubFetch(techFetch)
    try {
      // H5 路径：TechDetail 从 window.location.search 读 technician_id（setup 已把 URL 复位为 '/'）。
      window.history.replaceState({}, '', '/tech-detail?technician_id=tech-1')

      const { container } = render(
        <MemoryRouter initialEntries={['/tech-detail?technician_id=tech-1']}>
          <Routes>
            <Route path="/tech-detail" element={<TechDetail />} />
            <Route path="/repair-service-create" element={<Probe />} />
          </Routes>
        </MemoryRouter>,
      )

      await screen.findByText('创建维修订单')

      const scroll = container.querySelector('[data-testid="tech-detail-scroll"]')
      token(`TECH_DETAIL_SCROLL_PRESENT=${bit(scroll)}`)
      token(`TECH_DETAIL_SCROLL_FLEX_BASIS_0=${bit(scroll && (scroll.style.flexBasis === '0%' || String(scroll.style.flex || '').includes('1 1 0%')))}`)
      token(`TECH_DETAIL_SCROLL_MIN_HEIGHT_0=${bit(scroll && Number.parseFloat(scroll.style.minHeight || 'NaN') === 0)}`)
      token(`TECH_DETAIL_SCROLL_OVERFLOW_AUTO=${bit(scroll && window.getComputedStyle(scroll).overflowY === 'auto')}`)

      const guard = isScrollableContainer(scroll)

      const cta = Array.from(container.querySelectorAll('button'))
        .find((el) => (el.textContent || '').includes('创建维修订单'))
      token(`TECH_DETAIL_CTA_OUTSIDE=${bit(cta && !insideScroll(cta, scroll))}`)

      // 固定操作区是文档末位交互控件，且不在滚动容器内（不随内容滚走/叠压）。
      const lastInDoc = lastInteractiveIn(document.body)
      token(`TECH_DETAIL_LAST_ACTION_OUTSIDE=${bit(cta && lastInDoc === cta && !insideScroll(lastInDoc, scroll))}`)

      const header = leafWithText(container, '‹')
      token(`TECH_DETAIL_HEADER_OUTSIDE=${bit(header && !insideScroll(header, scroll))}`)

      const neg = negativeContainers()
      token(`TECH_DETAIL_NO_OVERFLOW_RED=${bit(neg.overflowRed)}`)
      token(`TECH_DETAIL_NO_MIN_HEIGHT_RED=${bit(neg.minHeightRed)}`)

      // 全部 token 先落到产物（即使守卫判假也保留诊断信息），再断言。
      expect(guard).toBe(true)
      expect(cta).toBeTruthy()
      expect(insideScroll(cta, scroll)).toBe(false)
      expect(lastInDoc === cta).toBe(true)
      expect(insideScroll(header, scroll)).toBe(false)
      expect(neg).toEqual({ overflowRed: true, minHeightRed: true })

      fireEvent.click(cta)
      await waitFor(() => {
        expect(route(container)).toBe('/repair-service-create?technician_id=tech-1')
      })
      token('TECH_DETAIL_CTA_CLICK_OK=1')
    } finally {
      restore()
    }
  })
})

describe('h5-scroll-3374: TechRepairWorkbench', () => {
  it('scroll container is the H5 scroller, last in-scroll button opens the quote panel', async () => {
    const { restore } = stubFetch(techFetch)
    try {
      const { container } = render(
        <MemoryRouter initialEntries={['/tech-repair-workbench']}>
          <Routes>
            <Route path="/tech-repair-workbench" element={<TechRepairWorkbench />} />
          </Routes>
        </MemoryRouter>,
      )

      await screen.findByText((content) => content.includes('RS-3374-1'), {}, { timeout: 5000 })

      const scroll = container.querySelector('[data-testid="tech-workbench-scroll"]')
      token(`TECH_WORKBENCH_SCROLL_PRESENT=${bit(scroll)}`)
      token(`TECH_WORKBENCH_SCROLL_FLEX_BASIS_0=${bit(scroll && (scroll.style.flexBasis === '0%' || String(scroll.style.flex || '').includes('1 1 0%')))}`)
      token(`TECH_WORKBENCH_SCROLL_MIN_HEIGHT_0=${bit(scroll && Number.parseFloat(scroll.style.minHeight || 'NaN') === 0)}`)
      token(`TECH_WORKBENCH_SCROLL_OVERFLOW_AUTO=${bit(scroll && window.getComputedStyle(scroll).overflowY === 'auto')}`)

      const guard = isScrollableContainer(scroll)

      const lastAction = lastInteractiveIn(scroll)
      token(`TECH_WORKBENCH_LAST_ACTION_IN_SCROLL=${bit(lastAction && (lastAction.textContent || '').includes('填写报价'))}`)

      const header = leafWithText(container, '‹')
      token(`TECH_WORKBENCH_HEADER_OUTSIDE=${bit(header && !insideScroll(header, scroll))}`)

      const neg = negativeContainers()
      token(`TECH_WORKBENCH_NO_OVERFLOW_RED=${bit(neg.overflowRed)}`)
      token(`TECH_WORKBENCH_NO_MIN_HEIGHT_RED=${bit(neg.minHeightRed)}`)

      // 全部 token 先落到产物（即使守卫判假也保留诊断信息），再断言。
      expect(guard).toBe(true)
      expect((lastAction?.textContent || '')).toContain('填写报价')
      expect(insideScroll(header, scroll)).toBe(false)
      expect(neg).toEqual({ overflowRed: true, minHeightRed: true })

      // 末位按钮点击 → 报价面板展开（「提交报价」出现）。
      fireEvent.click(lastAction)
      await screen.findByText('提交报价', {}, { timeout: 5000 })
      token('TECH_WORKBENCH_LAST_ACTION_CLICK_OK=1')
    } finally {
      restore()
    }
  })
})

describe('h5-scroll-3374: weapp shells', () => {
  it('renders the shared pages from the weapp shells (no weapp-side drift)', async () => {
    const { restore } = stubFetch(techFetch)
    try {
      const list = render(
        <MemoryRouter initialEntries={['/tech-list']}>
          <Routes>
            <Route path="/tech-list" element={<TechListShell />} />
          </Routes>
        </MemoryRouter>,
      )
      await waitFor(() => {
        expect(list.container.querySelector('[data-testid="tech-detail-cta"]')).toBeTruthy()
      }, { timeout: 5000 })
      const shellListScroll = list.container.querySelector('[data-testid="tech-list-scroll"]')
      const shellListCta = list.container.querySelector('[data-testid="tech-detail-cta"]')
      token(`WEAPP_SHELL_LIST_RENDER=${bit(shellListScroll && shellListCta)}`)
      expect(shellListScroll).toBeTruthy()
      expect(shellListCta).toBeTruthy()

      window.history.replaceState({}, '', '/tech-detail?technician_id=tech-1')
      const detail = render(
        <MemoryRouter initialEntries={['/tech-detail?technician_id=tech-1']}>
          <Routes>
            <Route path="/tech-detail" element={<TechDetailShell />} />
          </Routes>
        </MemoryRouter>,
      )
      await screen.findByText('创建维修订单')
      const shellDetailScroll = detail.container.querySelector('[data-testid="tech-detail-scroll"]')
      const shellDetailCta = Array.from(detail.container.querySelectorAll('button'))
        .find((el) => (el.textContent || '').includes('创建维修订单'))
      token(`WEAPP_SHELL_DETAIL_RENDER=${bit(shellDetailScroll && shellDetailCta)}`)
      expect(shellDetailScroll).toBeTruthy()
      expect(shellDetailCta).toBeTruthy()

      const workbench = render(
        <MemoryRouter initialEntries={['/tech-repair-workbench']}>
          <Routes>
            <Route path="/tech-repair-workbench" element={<TechRepairWorkbenchShell />} />
          </Routes>
        </MemoryRouter>,
      )
      await waitFor(() => {
        expect(workbench.container.textContent).toContain('RS-3374-1')
      }, { timeout: 5000 })
      const shellWorkbenchScroll = workbench.container.querySelector('[data-testid="tech-workbench-scroll"]')
      const shellWorkbenchCode = workbench.container.textContent.includes('RS-3374-1')
      token(`WEAPP_SHELL_WORKBENCH_RENDER=${bit(shellWorkbenchScroll && shellWorkbenchCode)}`)
      expect(shellWorkbenchScroll).toBeTruthy()
      expect(shellWorkbenchCode).toBe(true)
    } finally {
      restore()
    }
  })
})
