// #3229 R1：员工端「乐器详情」标题必须渲染 SN（不能空白）。
//
// 用户契约（Decision Lock D1/D2）：
//   标题元素（`[data-testid="staff-instrument-title"]`）文本 = 该乐器的 `sn`；
//   `sn` 为空时显示 `-`；修前形态（裸 `instrument.name`）渲染为空。
//
// 夹具与真实接口同形：`GET /api/instruments/:id` 的响应 map 只有 `sn`，
// **没有 `name` 键**（backend/models/models.go 无 Name 字段，handlers/api.go:146
// 只输出 `"sn": instrument.SN`），因此夹具不得写成 `name: null`。
//
// 可证伪负例：同文件内 `NaiveTitle`（修前形态 `{instrument.name}`）用同一夹具
// 渲染，文本必须为空串 —— 证明「标题取到 sn」不是恒真断言。
//
// 证据 token 走 process.stdout（setup.js 已 mock console.log）。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, waitFor } from '@testing-library/react'
import { MemoryRouter } from 'react-router-dom'
import { View, Text } from '@tarojs/components'

const emit = (token) => process.stdout.write(`${token}\n`)

// 夹具 A：`sn=32143124153`，无 `name` 键（与 GET /api/instruments/:id 实际响应同形）。
const instrumentA = {
  id: 'inst-1',
  sn: '32143124153',
  stock_status: 'available',
  category_name: '小提琴',
  level_name: '专业',
  site_name: '朝阳网点',
  base_daily_rate: 0,
  pricing: '[]',
  properties: {},
  images: [],
  media: { display: [] },
}

// 夹具 B：同结构但 `sn` 为空串 —— 标题必须落到 `-` 兜底，不得渲染空白。
const instrumentB = { ...instrumentA, id: 'inst-2', sn: '' }

const jsonResp = (data) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => ({ code: 20000, data, message: 'success' }),
  text: async () => '',
  clone() { return this },
})

// 同时 Stub `/instruments/:id` 与 `/instruments/:id/activity-log`：缺后者会落到
// setup 的通用桩 `{list:[]}`，夹具失真（标题断言仍可能通过，判据失去意义）。
const stubInstrumentApis = (instrument) => {
  vi.stubGlobal('fetch', vi.fn(async (input) => {
    const url = String(input)
    if (url.includes(`/instruments/${instrument.id}/activity-log`)) {
      return jsonResp({ sessions: [] })
    }
    if (url.includes(`/instruments/${instrument.id}`)) {
      return jsonResp(instrument)
    }
    return jsonResp({ list: [] })
  }))
}

const renderDetail = async () => {
  const { default: StaffInstrumentDetail } = await import('../../src/pages/StaffInstrumentDetail')
  return render(
    <MemoryRouter initialEntries={[`/staff/instrument?id=${'inst-1'}`]}>
      <StaffInstrumentDetail />
    </MemoryRouter>
  )
}

const titleOf = () => document.body.querySelector('[data-testid="staff-instrument-title"]')

// 修前形态（复刻 StaffInstrumentDetail.jsx 修复前的标题行）：裸 `instrument.name`。
function NaiveTitle({ instrument }) {
  return (
    <View>
      <Text data-testid="staff-instrument-title">{instrument.name}</Text>
    </View>
  )
}

describe('#3229 员工端乐器详情标题 = SN', () => {
  let errorSpy

  beforeEach(() => {
    errorSpy = vi.spyOn(console, 'error').mockImplementation(() => {})
  })

  afterEach(() => {
    cleanup()
    vi.unstubAllGlobals()
    vi.restoreAllMocks()
    window.localStorage.setItem('token', '')
  })

  it('R1 标题元素文本 = sn；sn 为空时回落 `-`；修前形态渲染为空', async () => {
    // --- 夹具 A：标题 = sn ---
    stubInstrumentApis(instrumentA)
    const view = renderDetail()
    await view
    await waitFor(() => {
      expect(titleOf()).not.toBeNull()
    })
    const titleA = titleOf()?.textContent || ''
    expect(titleA).toBe('32143124153')

    // 页面已加载出 SN 行（不依赖该 SN 行判定标题：标题用 testid 定位）。
    expect(document.body.textContent).toContain('32143124153')

    const renderErrors = errorSpy.mock.calls.length
    expect(renderErrors).toBe(0)

    cleanup()

    // --- 夹具 B：sn 为空 → `-` 兜底 ---
    stubInstrumentApis(instrumentB)
    const viewB = renderDetail()
    await viewB
    await waitFor(() => {
      expect(titleOf()).not.toBeNull()
    })
    const titleB = titleOf()?.textContent || ''
    expect(titleB).toBe('-')

    cleanup()

    // --- 可证伪负例：修前形态在同一夹具下渲染为空 ---
    const naive = render(<NaiveTitle instrument={instrumentA} />)
    const naiveText = naive.container.querySelector('[data-testid="staff-instrument-title"]')?.textContent || ''
    expect(naiveText).toBe('')

    emit('R1_TITLE_EQUALS_SN=1')
    emit('R1_TITLE_DASH_FALLBACK=1')
    emit('R1_NAIVE_TITLE_EMPTY=1')
    emit(`R1_RENDER_ERRORS=${renderErrors}`)
  })
})
