// #3727：维修服务线「物流费/上门费」术语统一 + 下单页送修方式说明与地址输入。
// 形态：真实 src/platform + taro-shim.js，vitest jsdom render( + fireEvent + waitFor。
// 证据 token 走 process.stdout（page-smoke 的 setup.js 已 mock console.log）。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, fireEvent, waitFor, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { readFileSync } from 'node:fs'
import RepairServiceCreate from '../../src/pages/RepairServiceCreate'
import RepairServiceDetail from '../../src/pages/RepairServiceDetail'
import RepairServiceQuoteForm from '../../src/components/RepairServiceQuoteForm'
import Payment from '../../src/pages/Payment'
import { dialog } from '../../src/platform'
import { customerToken, makeToken } from './mock-platform'

const emit = (token) => process.stdout.write(`${token}\n`)
const bit = (v) => (v ? '1' : '0')
const RENDER = {}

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

const normColor = (value) => {
  const raw = String(value || '').trim().toLowerCase()
  if (!raw) return ''
  const rgb = raw.match(/^rgba?\((\d+)[,\s]+(\d+)[,\s]+(\d+)/)
  if (rgb) {
    return [rgb[1], rgb[2], rgb[3]]
      .map(n => Number(n).toString(16).padStart(2, '0'))
      .join('')
      .toUpperCase()
  }
  const hex = raw.replace('#', '')
  return /^[0-9a-f]{6}$/.test(hex) ? hex.toUpperCase() : raw.toUpperCase()
}

const originalCreateObjectURL = URL.createObjectURL
beforeEach(() => {
  URL.createObjectURL = vi.fn(() => 'blob:3727')
})
afterEach(() => {
  cleanup()
  URL.createObjectURL = originalCreateObjectURL
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
})

const renderCreate = async (address) => {
  setToken(customerToken())
  const calls = []
  let uploadCount = 0
  const fetchMock = vi.fn(async (input, init) => {
    const url = String(input)
    const method = String(init?.method || 'GET').toUpperCase()
    let body = init?.body
    if (typeof body === 'string') {
      try { body = JSON.parse(body) } catch { /* keep raw */ }
    }
    calls.push({ url, method, body })
    if (method === 'GET' && url.includes('/common/repair-technicians/tech-3727')) {
      return ok({ technician_id: 'tech-3727', name: '张师傅' })
    }
    if (method === 'POST' && url.includes('/upload')) {
      uploadCount += 1
      return ok({ file_key: `photo_key_${uploadCount}` })
    }
    if (method === 'POST' && url.includes('/user/repair-services')) {
      return ok({ id: 'rs-3727', repair_code: 'RS3727' })
    }
    return ok({ list: [] })
  })
  vi.stubGlobal('fetch', fetchMock)
  window.history.replaceState({}, '', '/repair-service-create?technician_id=tech-3727')
  render(
    <MemoryRouter initialEntries={['/repair-service-create?technician_id=tech-3727']}>
      <Routes>
        <Route path="/repair-service-create" element={<RepairServiceCreate />} />
        <Route path="/repair-service-complete" element={<div>完成</div>} />
        <Route path="/profile" element={<div>我的</div>} />
      </Routes>
    </MemoryRouter>,
  )
  await screen.findByText('乐器送修方式*', {}, { timeout: 5000 })

  const input = screen.getByPlaceholderText('请填写（上门或发回地址）')
  if (address !== undefined) fireEvent.input(input, { target: { value: address } })
  fireEvent.input(screen.getByPlaceholderText('描述乐器问题（无需填写识别码）'), { target: { value: '琴键失灵' } })

  const photoInput = document.querySelector('input[type="file"][accept="image/*"]')
  expect(photoInput).toBeTruthy()
  fireEvent.change(photoInput, { target: { files: [new File(['p'], 'p1.jpg', { type: 'image/jpeg' })] } })
  await screen.findByText(/照片（1\/6）/, {}, { timeout: 5000 })

  fireEvent.click(screen.getByText('提交维修服务单'))
  await waitFor(() => {
    expect(calls.some((c) => c.method === 'POST' && c.url.includes('/user/repair-services'))).toBe(true)
  }, { timeout: 5000 })
  const post = calls.find((c) => c.method === 'POST' && c.url.includes('/user/repair-services'))
  return { post, calls }
}

describe('#3727 R3 创建页送修方式说明 / 高亮 / 地址输入', () => {
  it('两段说明逐字、仅到付/用户承担高亮 #C21838、地址 trim 提交', async () => {
    vi.spyOn(dialog, 'alert').mockImplementation(() => {})
    window.history.replaceState({}, '', '/repair-service-create?technician_id=tech-3727')
    setToken(customerToken())
    const calls = []
    let uploadCount = 0
    vi.stubGlobal('fetch', vi.fn(async (input, init) => {
      const url = String(input)
      const method = String(init?.method || 'GET').toUpperCase()
      let body = init?.body
      if (typeof body === 'string') {
        try { body = JSON.parse(body) } catch { /* keep raw */ }
      }
      calls.push({ url, method, body })
      if (method === 'GET' && url.includes('/common/repair-technicians/tech-3727')) {
        return ok({ technician_id: 'tech-3727', name: '张师傅' })
      }
      if (method === 'POST' && url.includes('/upload')) {
        uploadCount += 1
        return ok({ file_key: `photo_key_${uploadCount}` })
      }
      if (method === 'POST' && url.includes('/user/repair-services')) {
        return ok({ id: 'rs-3727', repair_code: 'RS3727' })
      }
      return ok({ list: [] })
    }))
    render(
      <MemoryRouter initialEntries={['/repair-service-create?technician_id=tech-3727']}>
        <Routes>
          <Route path="/repair-service-create" element={<RepairServiceCreate />} />
          <Route path="/repair-service-complete" element={<div>完成</div>} />
        </Routes>
      </MemoryRouter>,
    )
    await screen.findByText('乐器送修方式*', {}, { timeout: 5000 })

    const compact = (document.body.textContent || '').replace(/\s+/g, '')
    const noticeText = compact.includes('乐器送修方式*') &&
      compact.includes('自行送修：支持自送或快递寄送，维修完成并验收确认后，可前来自取或快递到付寄回。') &&
      compact.includes('预约上门：支持预约维修师上门服务。根据上门地址所在地的距离，超距产生额外的维修师交通费及住宿费，由用户承担。')
    emit(`T3727_CREATE_NOTICE_TEXT=${bit(noticeText)}`)
    expect(noticeText).toBe(true)

    const highlighted = Array.from(document.querySelectorAll('span'))
      .filter((el) => normColor(el.style.color) === 'C21838')
      .map((el) => (el.textContent || '').trim())
    const highlightColor = highlighted.length === 2 &&
      highlighted.includes('到付') && highlighted.includes('用户承担')
    const highlightOnly = highlightColor &&
      Array.from(document.querySelectorAll('span')).every((el) => {
        if (normColor(el.style.color) !== 'C21838') return true
        const txt = (el.textContent || '').trim()
        return txt === '到付' || txt === '用户承担'
      }) &&
      !Array.from(document.querySelectorAll('*')).some((el) => {
        const c = normColor(el.style.color)
        return c === 'DC2626' || c === 'D97706'
      })
    emit(`T3727_CREATE_HIGHLIGHT_COLOR=${bit(highlightColor)}`)
    emit(`T3727_CREATE_HIGHLIGHT_ONLY=${bit(highlightOnly)}`)
    expect(highlightColor).toBe(true)
    expect(highlightOnly).toBe(true)

    const input = screen.getByPlaceholderText('请填写（上门或发回地址）')
    const addressInput = !!screen.queryByText('上门/发回地址（选填）') && !!input
    emit(`T3727_CREATE_ADDRESS_INPUT=${bit(addressInput)}`)
    expect(addressInput).toBe(true)

    fireEvent.input(input, { target: { value: '  北京市朝阳区 1 号  ' } })
    fireEvent.input(screen.getByPlaceholderText('描述乐器问题（无需填写识别码）'), { target: { value: '琴键失灵' } })
    const photoInput = document.querySelector('input[type="file"][accept="image/*"]')
    fireEvent.change(photoInput, { target: { files: [new File(['p'], 'p1.jpg', { type: 'image/jpeg' })] } })
    await screen.findByText(/照片（1\/6）/, {}, { timeout: 5000 })
    fireEvent.click(screen.getByText('提交维修服务单'))
    await waitFor(() => {
      expect(calls.some((c) => c.method === 'POST' && c.url.includes('/user/repair-services'))).toBe(true)
    }, { timeout: 5000 })
    const post = calls.find((c) => c.method === 'POST' && c.url.includes('/user/repair-services'))
    const payloadOk = post && post.body && post.body.service_address === '北京市朝阳区 1 号'
    emit(`T3727_CREATE_ADDRESS_PAYLOAD=${bit(payloadOk)}`)
    expect(payloadOk).toBe(true)
    cleanup()

    const emptyRun = await renderCreate('   ')
    const emptyOmit = emptyRun.post && emptyRun.post.body && !Object.prototype.hasOwnProperty.call(emptyRun.post.body, 'service_address')
    emit(`T3727_CREATE_ADDRESS_EMPTY_OMIT=${bit(emptyOmit)}`)
    expect(emptyOmit).toBe(true)
    RENDER.create = noticeText && highlightColor && highlightOnly && addressInput && payloadOk && emptyOmit
  })

  it('创建页第 263/267 行保持原视频文案', () => {
    const file = 'src/pages/RepairServiceCreate.jsx'
    const lines = readFileSync(file, 'utf8').split('\n')
    const line263 = (lines[262] || '').trim()
    const line267 = (lines[266] || '').trim()
    const okLines = line263 === "<Text style={{ fontSize: 13, color: '#A1A1AA' }}>＋ 录制/选择试奏视频（≤60s）</Text>" &&
      line267 === "<Text style={{ fontSize: 13, color: '#A1A1AA' }}>＋ 选择试奏视频</Text>"
    emit(`T3727_CREATE_LINES_263_267=${bit(okLines)}`)
    expect(okLines).toBe(true)
    RENDER.lines = okLines
  })
})

const installDetailFetch = (detailData) => {
  const fetchMock = vi.fn(async (input) => {
    const url = String(input)
    if (url.includes('/user/repair-services/')) return ok(detailData)
    return ok({ list: [] })
  })
  vi.stubGlobal('fetch', fetchMock)
}

const renderDetail = (detailData) => {
  installDetailFetch(detailData)
  window.history.replaceState({}, '', '/repair-service-detail?order_id=repair-3727')
  return render(
    <MemoryRouter initialEntries={['/repair-service-detail?order_id=repair-3727']}>
      <Routes>
        <Route path="/repair-service-detail" element={<RepairServiceDetail />} />
      </Routes>
    </MemoryRouter>,
  )
}

describe('#3727 R3 详情页术语与地址展示', () => {
  it('新术语渲染、旧术语不出现、service_address 有值显示/空值不显示、分段标签保留', async () => {
    vi.spyOn(dialog, 'alert').mockImplementation(() => {})
    setToken(makeToken())
    const base = {
      id: 'repair-3727',
      repair_code: 'R3727',
      description: '钢琴维修',
      status: 'done_repair',
      quote_repair_cents: 20000,
      quote_material_cents: 0,
      quote_logistics_cents: 8000,
      quote_status: 'accepted',
      service_address: '北京市朝阳区 1 号',
    }
    renderDetail({
      repair: base,
      logistics_fees: [{ id: 'f1', leg: 1, amount_cents: 5000 }],
      timeline: [{ id: 't1', record_type: 'leg_fee', comment: '第 1 段物流费 50.00 元', created_at: '2026-12-24T02:00:00Z' }],
      payments: { made_cents: 0, pending_shortfall_cents: 0, refund_cents: 0, records: [] },
    })
    await screen.findByText('待发回', {}, { timeout: 5000 })
    const newTerms = !!screen.queryByText('物流费/上门费预估') &&
      !!screen.queryByText('物流费/上门费校正') &&
      !!screen.queryByText(/物流费\/上门费（元）/) &&
      !!screen.queryByText('分段物流费登记') &&
      !!screen.queryByText('第 1 段物流费 50.00 元')
    const body = document.body.textContent || ''
    const oldAbsent = !body.includes('物流费预估') && !body.includes('物流费校正') && !body.includes('物流费（元）')
    const addrDisplay = !!screen.queryByText('上门/发回地址') && body.includes('北京市朝阳区 1 号')
    emit(`T3727_DETAIL_TERMS_UPDATED=${bit(newTerms)}`)
    emit(`T3727_DETAIL_OLD_TERMS_ABSENT=${bit(oldAbsent)}`)
    emit(`T3727_DETAIL_ADDRESS_DISPLAY=${bit(addrDisplay)}`)
    expect(newTerms).toBe(true)
    expect(oldAbsent).toBe(true)
    expect(addrDisplay).toBe(true)
    cleanup()

    setToken(makeToken())
    renderDetail({
      repair: { ...base, service_address: '' },
      logistics_fees: [],
      timeline: [],
      payments: { made_cents: 0, pending_shortfall_cents: 0, refund_cents: 0, records: [] },
    })
    await screen.findByText('待发回', {}, { timeout: 5000 })
    const emptyAbsent = screen.queryByText('上门/发回地址') === null &&
      !(document.body.textContent || '').includes('北京市朝阳区 1 号')
    expect(emptyAbsent).toBe(true)
    RENDER.detail = newTerms && oldAbsent && addrDisplay && emptyAbsent
  })
})

describe('#3727 R3 报价表单术语与空值/负数', () => {
  it('新标题、空输入发 0、负数拦截并提示', async () => {
    const alertSpy = vi.spyOn(dialog, 'alert').mockImplementation(() => {})
    const calls = []
    vi.stubGlobal('fetch', vi.fn(async (input, init) => {
      const url = String(input)
      const method = String(init?.method || 'GET').toUpperCase()
      let body = init?.body
      if (typeof body === 'string') {
        try { body = JSON.parse(body) } catch { /* keep raw */ }
      }
      calls.push({ url, method, body })
      return ok({})
    }))
    render(<RepairServiceQuoteForm serviceId="svc-3727" />)
    const terms = !!screen.queryByText('物流费/上门费预估（元）') &&
      !(document.body.textContent || '').includes('物流费预估（元）')
    emit(`T3727_QUOTE_TERMS_UPDATED=${bit(terms)}`)
    expect(terms).toBe(true)

    fireEvent.input(screen.getByPlaceholderText('如 200'), { target: { value: '200' } })
    fireEvent.click(screen.getByText('提交报价'))
    await waitFor(() => {
      expect(calls.some((c) => c.method === 'POST' && c.url.includes('/repair-services/svc-3727/quote'))).toBe(true)
    }, { timeout: 5000 })
    const post = calls.find((c) => c.method === 'POST' && c.url.includes('/repair-services/svc-3727/quote'))
    const emptyZero = post && post.body && post.body.quote_logistics_cents === 0
    emit(`T3727_QUOTE_EMPTY_ZERO=${bit(emptyZero)}`)
    expect(emptyZero).toBe(true)

    calls.length = 0
    alertSpy.mockClear()
    fireEvent.input(screen.getByPlaceholderText('如 50'), { target: { value: '-5' } })
    fireEvent.click(screen.getByText('提交报价'))
    await waitFor(() => {
      expect(alertSpy).toHaveBeenCalled()
    }, { timeout: 5000 })
    const alertMsg = alertSpy.mock.calls.map((c) => String(c[0]))
    const negBlocked = alertMsg.includes('请填写正确的物流费/上门费预估') &&
      !calls.some((c) => c.method === 'POST' && c.url.includes('/quote'))
    emit(`T3727_QUOTE_NEGATIVE_ALERT=${bit(negBlocked)}`)
    expect(negBlocked).toBe(true)
    RENDER.quote = terms && emptyZero && negBlocked
  })
})

describe('#3727 R3 支付页 label 渲染与 i18n', () => {
  it('支付页渲染后端新 label 且旧 label 不出现；zh-CN.json 新 key 齐全', async () => {
    setToken(customerToken())
    const UUID = '7f3c1e2a-9d4b-4c8f-a1b2-3c4d5e6f7081'
    vi.stubGlobal('fetch', vi.fn(async (input) => {
      const url = String(input)
      if (url.includes('/pay/calculate')) {
        return ok({
          type: 'repair_service',
          title: '物流费/上门费补缴',
          amount: 1500,
          details: {
            items: [
              { label: '物流费/上门费补缴', amount: 1500 },
              { label: '物流费/上门费预估', amount: 1000 },
            ],
            total: 1500,
          },
          wallet: { promo_points: 0, max_gift_amount: 0 },
        })
      }
      return ok({ list: [] })
    }))
    render(
      <MemoryRouter initialEntries={[`/payment?type=repair_service&id=${UUID}`]}>
        <Routes>
          <Route path="/payment" element={<Payment />} />
        </Routes>
      </MemoryRouter>,
    )
    await waitFor(() => {
      expect(screen.queryAllByText('物流费/上门费补缴').length).toBeGreaterThan(0)
    }, { timeout: 5000 })
    const body = document.body.textContent || ''
    const labelsOk = body.includes('物流费/上门费补缴') && body.includes('物流费/上门费预估') &&
      !body.includes('物流费补缴') && !body.includes('物流费预估')
    emit(`T3727_PAYMENT_LABEL_RENDER=${bit(labelsOk)}`)
    expect(labelsOk).toBe(true)
    cleanup()

    const zhPath = 'src/i18n/locales/zh-CN.json'
    const dict = JSON.parse(readFileSync(zhPath, 'utf8'))
    const keys = [
      '乐器送修方式*',
      '自行送修：支持自送或快递寄送，维修完成并验收确认后，可前来自取或快递',
      '到付',
      '寄回。',
      '预约上门：支持预约维修师上门服务。根据上门地址所在地的距离，超距产生额外的维修师交通费及住宿费，由',
      '用户承担',
      '。',
      '上门/发回地址（选填）',
      '请填写（上门或发回地址）',
      '上门/发回地址',
    ]
    const keysOk = keys.every((k) => dict[k] === k) && dict['物流费'] === '物流费'
    emit(`T3727_I18N_KEYS_PRESENT=${bit(keysOk)}`)
    expect(keysOk).toBe(true)
    RENDER.i18n = labelsOk && keysOk

    // source-level negative: new notice block has no raw HTML controls and no old highlight colors
    const createSrc = readFileSync('src/pages/RepairServiceCreate.jsx', 'utf8')
    const blockStart = createSrc.indexOf('乐器送修方式*')
    const block = createSrc.slice(Math.max(0, blockStart - 80), blockStart + 2200)
    const noRawHtml = !/<(div|input)\b/.test(block) && !block.includes('#DC2626') && !block.includes('#D97706')
    const noOldColors = !createSrc.includes('#DC2626') && !createSrc.includes('#D97706') &&
      !block.includes('#DC2626') && !block.includes('#D97706')
    const sourceChecks = noRawHtml && noOldColors
    expect(sourceChecks).toBe(true)
    RENDER.source = sourceChecks
  })
})

describe('#3727 R3 汇总', () => {
  it('全部移动端 render 断言通过', () => {
    const allOk = Boolean(RENDER.create && RENDER.lines && RENDER.detail && RENDER.quote && RENDER.i18n && RENDER.source)
    emit(`T3727_MOBILE_RENDER_OK=${bit(allOk)}`)
    expect(allOk).toBe(true)
  })
})
