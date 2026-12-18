// #3618 R1–R2：员工「代收货」必须进入独立代收货页并提交
// `PUT /api/warehouse/orders/:id/delivery`，不得再进入归还验收页
// (`/staff/receive` → `PUT /api/warehouse/orders/:id/return-inspect`)。
//
// 证据形态：vitest + jsdom 真实 render/fireEvent/waitFor；每个平台行内置
// 可证伪负例（旧路由 / return-inspect 调用）证明断言不是恒真。
// 证据 token 走 process.stdout（setup.js 已 mock console.log）。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { useEffect } from 'react'
import { render, cleanup, waitFor, screen, fireEvent } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation } from 'react-router-dom'
import Taro from '@tarojs/taro'
import { View, Text } from '@tarojs/components'
import { installFetchMock } from './mock-platform'
import { fixtures } from './fixtures'
import { toWeappRoute } from '../../src/platform/navigation'
import { dialog, env } from '../../src/platform'
import { apiFetch } from '../../src/services/api'

const emit = (token) => process.stdout.write(`${token}\n`)

const ORDER_ID = 'order-3618'
const INSTRUMENT_ID = 'inst-1'
const DELIVERY_PHOTO_URL = '/uploads/media/3618-delivery.jpg'

const order3618 = {
  ...fixtures.order,
  id: ORDER_ID,
  order_no: 'ORDER-3618',
  status: 'shipped',
  instrument_id: INSTRUMENT_ID,
  user_name: '测试下单人',
  user_phone: '13800000000',
  delivery_address: JSON.stringify(fixtures.address),
  pricing_breakdown: {
    final_daily_rent: 1000,
    base_daily_rent: 1000,
    rent_days: 30,
    total_amount: 30000,
    shipping_fee: 0,
  },
  deposit: 10000,
}

const jsonResp = (data, code = 20000, message = 'success') => {
  const ok = code === 20000
  return {
    ok,
    status: ok ? 200 : 400,
    headers: { get: () => 'application/json' },
    json: async () => ({ code, data, message }),
    text: async () => JSON.stringify({ code, data, message }),
    clone() { return this },
  }
}

let fetchCalls = []

const installDeliverStub = () => {
  const baseFetch = installFetchMock()
  fetchCalls = []
  const wrapped = vi.fn(async (input, init) => {
    const url = String(input)
    fetchCalls.push({ url, init })
    if (url.includes('/upload')) return jsonResp({ url: DELIVERY_PHOTO_URL })
    if (url.includes(`/warehouse/orders/${ORDER_ID}/delivery`)) {
      return jsonResp({ order_id: ORDER_ID, status: 'in_lease' })
    }
    if (url.includes(`/warehouse/orders/${ORDER_ID}/return-inspect`)) {
      return jsonResp({}, 40002, 'order not found or not in returning status')
    }
    if (url.includes(`/orders/${ORDER_ID}/logs`)) return jsonResp({ logs: [], total: 0 })
    if (url.includes(`/orders/${ORDER_ID}/agreement`)) return jsonResp({ required: false })
    if (url.includes(`/orders/${ORDER_ID}`)) return jsonResp(order3618)
    if (url.includes(`/public/instruments/${INSTRUMENT_ID}`)) return jsonResp(fixtures.instrument)
    return baseFetch(input, init)
  })
  vi.stubGlobal('fetch', wrapped)
  return wrapped
}

const originalCreateObjectURL = URL.createObjectURL

beforeEach(() => {
  installDeliverStub()
  URL.createObjectURL = vi.fn(() => 'blob:3618-preview')
})

afterEach(() => {
  cleanup()
  URL.createObjectURL = originalCreateObjectURL
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})

function LocationProbe({ label }) {
  const location = useLocation()
  return <div data-testid={label}>{location.pathname}{location.search}</div>
}

const renderH5OrderDetail = async () => {
  const { default: OrderDetail } = await import('../../src/pages/OrderDetail')
  return render(
    <MemoryRouter initialEntries={[`/staff/orders/${ORDER_ID}`]}>
      <Routes>
        <Route path="/staff/orders/:id" element={<OrderDetail />} />
        <Route path="/staff/deliver" element={<LocationProbe label="h5-deliver-location" />} />
        <Route path="/staff/receive" element={<LocationProbe label="h5-receive-location" />} />
      </Routes>
    </MemoryRouter>
  )
}

const renderStaffDeliver = async () => {
  const { default: StaffDeliverConfirm } = await import('../../src/pages/StaffDeliverConfirm')
  return render(
    <MemoryRouter initialEntries={[`/staff/deliver?order_id=${ORDER_ID}&instrument=${INSTRUMENT_ID}`]}>
      <Routes>
        <Route path="/staff/deliver" element={<StaffDeliverConfirm />} />
        <Route path="/staff/orders" element={<div data-testid="staff-orders-page">员工订单</div>} />
        <Route path="/instrument" element={<div data-testid="instrument-detail-page">乐器详情</div>} />
      </Routes>
    </MemoryRouter>
  )
}

// 修前形态负例：员工代收货误调归还验收端点。
function NaiveReturnInspect() {
  useEffect(() => {
    apiFetch(`${env.apiBaseUrl}/warehouse/orders/${ORDER_ID}/return-inspect`, {
      method: 'PUT',
      body: JSON.stringify({
        instrument_sn: fixtures.instrument.sn,
        scan_time: new Date().toISOString(),
        photos: [],
      }),
    }).catch(() => {})
  }, [])
  return <View><Text>接收确认</Text></View>
}

describe('SDC3618-H5 员工代收货', () => {
  it('R1-1 订单详情「代收货」跳转 /staff/deliver 且 query 完整', async () => {
    await renderH5OrderDetail()
    await waitFor(() => {
      expect(screen.getByTestId('staff-order-deliver-btn')).toBeTruthy()
    })
    fireEvent.click(screen.getByTestId('staff-order-deliver-btn'))
    await waitFor(() => {
      expect(screen.getByTestId('h5-deliver-location')).toBeTruthy()
    })
    const locationText = screen.getByTestId('h5-deliver-location').textContent || ''
    const [pathname, query = ''] = locationText.split('?')
    const params = new URLSearchParams(query)
    const navDeliver = pathname === '/staff/deliver' ? 1 : 0
    const navOldRoute = pathname.includes('/staff/receive') ? 1 : 0
    const queryOk = params.get('order_id') === ORDER_ID && params.get('instrument') === INSTRUMENT_ID ? 1 : 0

    expect(navDeliver, '代收货应落到 /staff/deliver').toBe(1)
    expect(navOldRoute, '不得落到 /staff/receive 归还验收路由').toBe(0)
    expect(queryOk, 'query 必须携带 order_id 与 instrument').toBe(1)
    emit(`H5_ORDER_NAV_DELIVER=${navDeliver}`)
    emit(`H5_ORDER_NAV_OLD_ROUTE=${navOldRoute}`)
  })

  it('R1-2 代收货页：标题/照片门禁/delivery 提交/0 次 return-inspect/成功提示', async () => {
    const alertSpy = vi.spyOn(dialog, 'alert').mockImplementation(() => Promise.resolve())
    const view = await renderStaffDeliver()
    await waitFor(() => {
      expect(screen.getByTestId('staff-deliver-submit')).toBeTruthy()
    })
    await waitFor(() => {
      expect(screen.getByText('代收货')).toBeTruthy()
    })
    const titleOk = screen.getByText('代收货') ? 1 : 0

    const button = screen.getByTestId('staff-deliver-submit')
    const photoGateDisabled = button.disabled && String(button.textContent || '').includes('请先拍照存档') ? 1 : 0
    expect(photoGateDisabled, '未选照片时提交按钮必须 disabled 且提示请先拍照存档').toBe(1)

    const fileInput = view.container.querySelector('input[type="file"]')
    expect(fileInput, 'H5 ImageUploader 必须渲染 hidden file input').toBeTruthy()
    const file = new File(['delivery-photo'], 'delivery.jpg', { type: 'image/jpeg' })
    fireEvent.change(fileInput, { target: { files: [file] } })

    await waitFor(() => {
      const btn = screen.getByTestId('staff-deliver-submit')
      expect(btn.disabled).toBe(false)
      expect(String(btn.textContent || '')).toContain('代收货')
    })
    fireEvent.click(screen.getByTestId('staff-deliver-submit'))

    await waitFor(() => {
      const deliveryCall = fetchCalls.find((call) => call.url.endsWith(`/warehouse/orders/${ORDER_ID}/delivery`))
      expect(deliveryCall).toBeTruthy()
      expect(alertSpy).toHaveBeenCalled()
      expect(screen.getByTestId('staff-orders-page')).toBeTruthy()
    })

    const deliveryCall = fetchCalls.find((call) => call.url.endsWith(`/warehouse/orders/${ORDER_ID}/delivery`))
    const deliveryApiCalled = deliveryCall ? 1 : 0
    let bodyOk = 0
    try {
      const body = JSON.parse(deliveryCall.init?.body || '{}')
      const deliveredAtOk = typeof body.delivered_at === 'string' && !Number.isNaN(Date.parse(body.delivered_at))
      const photosOk = Array.isArray(body.photos) && body.photos.includes(DELIVERY_PHOTO_URL)
      bodyOk = deliveryCall.init?.method === 'PUT' && deliveredAtOk && photosOk ? 1 : 0
    } catch { bodyOk = 0 }
    const returnInspectCalls = fetchCalls.filter((call) => call.url.includes('/return-inspect')).length
    const successAlert = alertSpy.mock.calls.some((call) => String(call[0]).includes('代收货成功')) ? 1 : 0

    expect(titleOk).toBe(1)
    expect(deliveryApiCalled).toBe(1)
    expect(bodyOk, 'body 必须含 ISO delivered_at 与上传后的 photos URL').toBe(1)
    expect(returnInspectCalls, '代收货页不得调用 return-inspect').toBe(0)
    expect(successAlert).toBe(1)
    emit(`H5_ORDER_DELIVER_PAGE_TITLE=${titleOk}`)
    emit(`H5_DELIVERY_API_CALLED=${deliveryApiCalled}`)
    emit(`H5_DELIVERY_BODY_OK=${bodyOk}`)
    emit(`H5_RETURN_INSPECT_CALLS=${returnInspectCalls}`)
    emit(`H5_PHOTO_GATE_DISABLED=${photoGateDisabled}`)
    emit(`H5_SUCCESS_ALERT=${successAlert}`)
  })

  it('R1-3 可证伪负例：NaiveReturnInspect 确实命中 return-inspect', async () => {
    render(<NaiveReturnInspect />)
    await waitFor(() => {
      expect(fetchCalls.some((call) => call.url.includes(`/warehouse/orders/${ORDER_ID}/return-inspect`))).toBe(true)
    })
    const red = fetchCalls.some((call) => call.url.includes(`/warehouse/orders/${ORDER_ID}/return-inspect`)) ? 1 : 0
    expect(red).toBe(1)
    emit(`H5_NEGATIVE_RED=${red}`)
  })
})

const renderWeappOrderDetail = async () => {
  window.history.replaceState({}, '', `/weapp-order-detail?id=${ORDER_ID}`)
  const { default: WeappOrderDetail } = await import('../../src/pages-weapp/order-detail/OrderDetail')
  return render(<WeappOrderDetail />)
}

// 修前形态负例：weapp 仍在代收货按钮调用旧归还验收页。
function NaiveOldDeliverButton() {
  return (
    <View
      data-testid="naive-old-deliver-btn"
      onClick={() => Taro.navigateTo({ url: `/pages-weapp/staff-receive-confirm/index?order_id=${ORDER_ID}&instrument=${INSTRUMENT_ID}` })}
    >
      <Text>代收货</Text>
    </View>
  )
}

describe('SDC3618-WEAPP 员工代收货', () => {
  it('R2-1 weapp 订单详情「代收货」跳转新页面且 query 完整', async () => {
    const navSpy = vi.spyOn(Taro, 'navigateTo').mockImplementation(() => {})
    await renderWeappOrderDetail()
    await waitFor(() => {
      expect(screen.getByTestId('staff-order-deliver-btn')).toBeTruthy()
    })
    fireEvent.click(screen.getByTestId('staff-order-deliver-btn'))
    await waitFor(() => {
      expect(navSpy).toHaveBeenCalled()
    })
    const urls = navSpy.mock.calls.map(([arg]) => (typeof arg === 'string' ? arg : arg?.url))
    const targetUrl = `/pages-weapp/staff-deliver-confirm/index?order_id=${ORDER_ID}&instrument=${INSTRUMENT_ID}`
    const navDeliver = urls.some((url) => url === targetUrl) ? 1 : 0
    const targetOk = urls.includes(targetUrl) ? 1 : 0
    const oldRoute = urls.some((url) => typeof url === 'string' && url.includes('/pages-weapp/staff-receive-confirm/index')) ? 1 : 0

    expect(navDeliver, 'weapp 代收货必须跳转 staff-deliver-confirm').toBe(1)
    expect(targetOk, 'weapp 目标 URL 必须携带 order_id 与 instrument').toBe(1)
    expect(oldRoute, '不得跳转旧 staff-receive-confirm').toBe(0)
    emit(`WEAPP_ORDER_NAV_DELIVER=${navDeliver}`)
    emit(`WEAPP_NAV_TARGET_OK=${targetOk}`)
    emit(`WEAPP_ORDER_NAV_OLD_ROUTE=${oldRoute}`)
  })

  it('R2-2 navigation 映射 /staff/deliver 保留 query', () => {
    const route = toWeappRoute(`/staff/deliver?order_id=${ORDER_ID}&instrument=${INSTRUMENT_ID}`)
    const expected = {
      type: 'navigateTo',
      url: `/pages-weapp/staff-deliver-confirm/index?order_id=${ORDER_ID}&instrument=${INSTRUMENT_ID}`,
    }
    expect(route).toEqual(expected)
    emit('WEAPP_ROUTE_MAP_OK=1')
  })

  it('R2-3 可证伪负例：NaiveOldDeliverButton 确实命中旧路由', async () => {
    const navSpy = vi.spyOn(Taro, 'navigateTo').mockImplementation(() => {})
    render(<NaiveOldDeliverButton />)
    fireEvent.click(screen.getByTestId('naive-old-deliver-btn'))
    const hitOld = navSpy.mock.calls.some(([arg]) => {
      const url = typeof arg === 'string' ? arg : arg?.url
      return typeof url === 'string' && url.includes('/pages-weapp/staff-receive-confirm/index')
    })
    expect(hitOld).toBe(true)
    emit('WEAPP_NEGATIVE_RED=1')
  })
})
