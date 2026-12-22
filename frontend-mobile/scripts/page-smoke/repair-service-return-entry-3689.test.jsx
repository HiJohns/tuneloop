// #3689：维修服务详情顾客「返回维修列表」入口置顶（基础信息卡/200px 试奏视频之前）+ 显著样式。
// 覆盖：真实 render(RepairServiceDetail) 含 200px 视频场景下入口位于内容区首个元素、
// 在基础信息/视频/费用明细之前、白底描边深色文字、点击直达 /my-repairs、员工隐藏；
// 可证伪负例：Naive 旧形态（后置 + #F4F4F5 灰底）被同一判定拒绝。
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, cleanup, fireEvent, waitFor, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation } from 'react-router-dom'
import { View, Text, Button, Video } from '@tarojs/components'
import RepairServiceDetail from '../../src/pages/RepairServiceDetail'
import { dialog } from '../../src/platform'
import { makeToken, customerToken } from './mock-platform'

const emit = (token) => process.stdout.write(`${token}\n`)
const bit = (v) => (v ? '1' : '0')

const REPAIR_ID = 'repair-3689-detail'

const jsonResp = (payload) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => payload,
  text: async () => JSON.stringify(payload),
  clone() { return this },
})
const ok = (data) => jsonResp({ code: 20000, data, message: 'success' })

const setToken = (token) => {
  window.localStorage.setItem('token', token)
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const buildDetail = (repair, payments = {}) => ({
  repair,
  logistics_fees: [],
  timeline: [],
  payments: {
    made_cents: 0,
    pending_shortfall_cents: 0,
    refund_cents: 0,
    records: [],
    ...payments,
  },
})

const baseRepair = () => ({
  id: REPAIR_ID,
  repair_code: 'R3689',
  description: '钢琴维修',
  status: 'paid',
  quote_status: 'accepted',
  quote_repair_cents: 20000,
  quote_material_cents: 0,
  quote_logistics_cents: 8000,
  video_url: '/uploads/media/repair-3689-demo.mp4',
})

const LocationProbe = ({ landing }) => {
  const loc = useLocation()
  landing.path = loc.pathname
  return null
}

const renderDetail = (landing) => {
  window.history.replaceState({}, '', `/repair-service-detail?order_id=${REPAIR_ID}`)
  return render(
    <MemoryRouter initialEntries={[`/repair-service-detail?order_id=${REPAIR_ID}`]}>
      <Routes>
        <Route path="/repair-service-detail" element={<><LocationProbe landing={landing} /><RepairServiceDetail /></>} />
        <Route path="/my-repairs" element={<LocationProbe landing={landing} />} />
      </Routes>
    </MemoryRouter>
  )
}

const stubFetch = () => {
  const fetchMock = vi.fn(async (input, init) => {
    const url = String(input)
    const method = String(init?.method || 'GET').toUpperCase()
    if (method === 'GET' && url.includes(`/user/repair-services/${REPAIR_ID}`)) {
      return ok(buildDetail(baseRepair()))
    }
    return ok({ list: [] })
  })
  vi.stubGlobal('fetch', fetchMock)
  return fetchMock
}

const norm = (color) => {
  const el = document.createElement('div')
  el.style.color = color
  return el.style.color
}

const isBefore = (a, b) => !!(a && b && (a.compareDocumentPosition(b) & Node.DOCUMENT_POSITION_FOLLOWING))

const isProminentAndTop = (btn, base, video) => {
  if (!btn || !base || !video) return false
  const topOk = isBefore(btn, base) && isBefore(btn, video)
    && btn.parentElement && btn.parentElement.firstElementChild === btn
  const st = btn.style
  const styleOk = st.backgroundColor === norm('#FFFFFF')
    && st.backgroundColor !== norm('#F4F4F5')
    && st.borderStyle === 'solid'
    && st.borderColor === norm('#D97706')
    && st.color === norm('#18181B')
  return topOk && styleOk
}

const NaiveOldReturnEntry = () => (
  <View>
    <View>
      <Text>R3689</Text>
      <Video src="/uploads/media/repair-3689-demo.mp4" controls
        style={{ width: '100%', height: 200, borderRadius: 8, backgroundColor: '#000000' }} />
    </View>
    <Button style={{
      width: '100%', margin: 0, height: 40, display: 'flex', alignItems: 'center',
      justifyContent: 'center', backgroundColor: '#F4F4F5', color: '#3F3F46',
      borderRadius: 10, fontSize: 13, fontWeight: 'bold',
    }}>
      返回维修列表
    </Button>
  </View>
)

afterEach(() => {
  cleanup()
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
})

describe('#3689 维修服务详情返回维修列表入口置顶与显著样式', () => {
  it('200px 试奏视频场景：入口位于内容区首个元素且在基础信息/视频/费用明细之前，样式显著且可点击', async () => {
    vi.spyOn(dialog, 'alert').mockResolvedValue(undefined)
    setToken(customerToken())
    const landing = { path: '' }
    stubFetch()
    renderDetail(landing)

    await screen.findByText('返回维修列表', {}, { timeout: 5000 })
    const btn = screen.getByText('返回维修列表').closest('button')
    const base = screen.getByText('R3689')
    const video = document.querySelector('video')
    const fee = screen.getByText('费用明细')

    const video200 = !!video && video.style.height === '200px'
    expect(video200).toBe(true)
    emit(`RETURN_ENTRY_VIDEO_200=${bit(video200)}`)

    const firstContent = !!btn && !!btn.parentElement && btn.parentElement.firstElementChild === btn
    expect(firstContent).toBe(true)
    emit(`RETURN_ENTRY_FIRST_CONTENT=${bit(firstContent)}`)

    const topBeforeBase = isBefore(btn, base) && isBefore(btn, video) && isBefore(base, fee)
      && !isBefore(base, btn)
    expect(topBeforeBase).toBe(true)
    emit(`RETURN_ENTRY_TOP_BEFORE_BASE=${bit(topBeforeBase)}`)

    const styleProminent = isProminentAndTop(btn, base, video)
    expect(styleProminent).toBe(true)
    emit(`RETURN_ENTRY_STYLE_PROMINENT=${bit(styleProminent)}`)

    fireEvent.click(btn)
    await waitFor(() => { expect(landing.path).toBe('/my-repairs') }, { timeout: 5000 })
    const navOk = landing.path === '/my-repairs'
    expect(navOk).toBe(true)
    emit(`RETURN_ENTRY_NAV_OK=${bit(navOk)}`)
  })

  it('员工/维修师视角不渲染返回维修列表入口', async () => {
    vi.spyOn(dialog, 'alert').mockResolvedValue(undefined)
    setToken(makeToken())
    const landing = { path: '' }
    stubFetch()
    renderDetail(landing)

    await screen.findByText('等待顾客寄出', {}, { timeout: 5000 })
    const staffHidden = screen.queryByText('返回维修列表') === null
    expect(staffHidden).toBe(true)
    emit(`RETURN_ENTRY_STAFF_HIDDEN=${bit(staffHidden)}`)
  })

  it('Naive 旧形态负例（后置 + #F4F4F5 灰底）被同一判定拒绝', () => {
    const { container } = render(<NaiveOldReturnEntry />)
    const btn = screen.getByText('返回维修列表').closest('button')
    const base = screen.getByText('R3689')
    const video = container.querySelector('video')
    const rejected = !isProminentAndTop(btn, base, video)
    expect(rejected).toBe(true)
    emit(`NEGATIVE_OLD_ENTRY_REJECTED=${bit(rejected)}`)
  })
})
