// #3727：维修服务线术语统一 + 送修方式说明 + 返程地址选择器（必填快照）+ 金额宽容解析。
// 形态：真实 src/platform + taro-shim.js，vitest jsdom render + fireEvent + waitFor。
// 证据 token 走 process.stdout（page-smoke 的 setup.js 已 mock console.log）。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, fireEvent, waitFor, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { readFileSync } from 'node:fs'
import RepairServiceCreate from '../../src/pages/RepairServiceCreate'
import RepairServiceDetail from '../../src/pages/RepairServiceDetail'
import RepairServiceQuoteForm from '../../src/components/RepairServiceQuoteForm'
import TechRepairSections from '../../src/components/TechRepairSections'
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

const ADDRESS_FIXTURE = {
  id: 'addr-3727',
  recipient_name: '张三',
  phone: '13800000000',
  province: '北京市',
  city: '东城区',
  district: '',
  detail: '某路1号',
  postal_code: '',
  is_default: true,
}

const stubCreateFetch = (calls) => {
  let uploadCount = 0
  return vi.fn(async (input, init) => {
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
    if (method === 'GET' && url.includes('/user/addresses')) {
      return ok({ list: [ADDRESS_FIXTURE] })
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
}

const renderCreate = async ({ selectAddress = true } = {}) => {
  setToken(customerToken())
  const calls = []
  vi.stubGlobal('fetch', stubCreateFetch(calls))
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

  fireEvent.input(screen.getByPlaceholderText('描述乐器问题（无需填写识别码）'), { target: { value: '琴键失灵' } })
  const photoInput = document.querySelector('input[type="file"][accept="image/*"]')
  expect(photoInput).toBeTruthy()
  fireEvent.change(photoInput, { target: { files: [new File(['p'], 'p1.jpg', { type: 'image/jpeg' })] } })
  await screen.findByText(/照片（1\/6）/, {}, { timeout: 5000 })

  if (selectAddress) {
    fireEvent.click(screen.getByText('选择返程地址'))
    await waitFor(() => expect(screen.getByTestId('address-option-addr-3727')).toBeTruthy(), { timeout: 5000 })
    fireEvent.click(screen.getByTestId('address-option-addr-3727'))
    fireEvent.click(screen.getByText('确认'))
    await waitFor(() => expect(screen.queryByText('修改')).toBeTruthy(), { timeout: 5000 })
  }

  fireEvent.click(screen.getByText('提交维修服务单'))
  return { calls }
}

describe('#3727 R3 创建页送修方式说明 / 高亮 / 返程地址选择器', () => {
  it('两段说明逐字、仅到付/用户承担高亮 #C21838、返程地址必填并提交快照', async () => {
    const alertSpy = vi.spyOn(dialog, 'alert').mockResolvedValue(undefined)
    const requiredRun = await renderCreate({ selectAddress: false })
    await waitFor(() => expect(alertSpy).toHaveBeenCalled(), { timeout: 5000 })
    const alertMsgs = alertSpy.mock.calls.map((c) => String(c[0]))
    const requiredBlocked = alertMsgs.includes('请选择返程地址') &&
      !requiredRun.calls.some((c) => c.method === 'POST' && c.url.includes('/user/repair-services'))
    emit(`T3727_CREATE_RETURN_ADDRESS_REQUIRED=${bit(requiredBlocked)}`)
    expect(requiredBlocked).toBe(true)
    RENDER.required = requiredBlocked
    cleanup()

    window.history.replaceState({}, '', '/repair-service-create?technician_id=tech-3727')
    setToken(customerToken())
    const calls = []
    vi.stubGlobal('fetch', stubCreateFetch(calls))
    const alertSpy2 = vi.spyOn(dialog, 'alert').mockResolvedValue(undefined)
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
    RENDER.notice = noticeText

    const highlighted = Array.from(document.querySelectorAll('span'))
      .filter((el) => normColor(el.style.color) === 'C21838')
      .map((el) => (el.textContent || '').trim())
    const highlightColor = highlighted.filter(t => t === '到付').length === 1 &&
      highlighted.filter(t => t === '用户承担').length === 1
    const highlightOnly = highlightColor &&
      Array.from(document.querySelectorAll('span')).every((el) => {
        if (normColor(el.style.color) !== 'C21838') return true
        const txt = (el.textContent || '').trim()
        return txt === '到付' || txt === '用户承担' || txt === '选择返程地址'
      }) &&
      !Array.from(document.querySelectorAll('*')).some((el) => {
        const c = normColor(el.style.color)
        return c === 'DC2626' || c === 'D97706'
      })
    emit(`T3727_CREATE_HIGHLIGHT_COLOR=${bit(highlightColor)}`)
    emit(`T3727_CREATE_HIGHLIGHT_ONLY=${bit(highlightOnly)}`)
    expect(highlightColor).toBe(true)
    expect(highlightOnly).toBe(true)
    RENDER.highlight = highlightColor && highlightOnly

    const bodyBefore = document.body.textContent || ''
    const inlineOk = !!screen.queryByText('返程地址 *') &&
      !!screen.queryByText('选择返程地址') &&
      !!screen.queryByText('用于维修完成后的寄回') &&
      !bodyBefore.includes('上门/发回地址（选填）')
    const linkEl = screen.getByText('选择返程地址')
    const linkColor = normColor(linkEl.style.color) === 'C21838'
    emit(`T3727_CREATE_RETURN_ADDRESS_INLINE=${bit(inlineOk && linkColor)}`)
    expect(inlineOk && linkColor).toBe(true)
    RENDER.inline = inlineOk && linkColor

    // 选择地址 → 摘要 + 修改
    fireEvent.input(screen.getByPlaceholderText('描述乐器问题（无需填写识别码）'), { target: { value: '琴键失灵' } })
    const photoInput = document.querySelector('input[type="file"][accept="image/*"]')
    fireEvent.change(photoInput, { target: { files: [new File(['p'], 'p1.jpg', { type: 'image/jpeg' })] } })
    await screen.findByText(/照片（1\/6）/, {}, { timeout: 5000 })
    fireEvent.click(screen.getByText('选择返程地址'))
    await waitFor(() => expect(screen.getByTestId('address-option-addr-3727')).toBeTruthy(), { timeout: 5000 })
    fireEvent.click(screen.getByTestId('address-option-addr-3727'))
    fireEvent.click(screen.getByText('确认'))
    await waitFor(() => expect(screen.queryByText('修改')).toBeTruthy(), { timeout: 5000 })

    fireEvent.click(screen.getByText('提交维修服务单'))
    await waitFor(() => {
      expect(calls.some((c) => c.method === 'POST' && c.url.includes('/user/repair-services'))).toBe(true)
    }, { timeout: 5000 })
    const post = calls.find((c) => c.method === 'POST' && c.url.includes('/user/repair-services'))
    const payloadOk = post && post.body &&
      post.body.return_address === '张三 13800000000 北京市东城区 某路1号' &&
      !Object.prototype.hasOwnProperty.call(post.body, 'service_address')
    emit(`T3727_CREATE_RETURN_ADDRESS_PAYLOAD=${bit(payloadOk)}`)
    expect(payloadOk).toBe(true)
    expect(alertSpy2).not.toHaveBeenCalled()
    RENDER.payload = payloadOk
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

describe('#3727 R3 详情页术语与返程地址展示', () => {
  it('新术语渲染、旧术语不出现、返程地址有值/fallback/未填写、旧文案清除', async () => {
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
      return_address: '返程快照地址 88 号',
    }
    renderDetail({
      repair: base,
      customer: { name: '顾客甲', phone: '13800000001', address: '默认地址 1 号' },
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
    const addrDisplay = !!screen.queryByText('返程地址') && body.includes('返程快照地址 88 号')
    const oldAddrAbsent = !screen.queryByText('上门/发回地址') && !body.includes('service_address')
    emit(`T3727_DETAIL_TERMS_UPDATED=${bit(newTerms)}`)
    emit(`T3727_DETAIL_OLD_TERMS_ABSENT=${bit(oldAbsent)}`)
    emit(`T3727_DETAIL_RETURN_ADDRESS_DISPLAY=${bit(addrDisplay)}`)
    emit(`T3727_DETAIL_RETURN_ADDRESS_OLD_ABSENT=${bit(oldAddrAbsent)}`)
    RENDER.detailTerms = newTerms && oldAbsent && addrDisplay && oldAddrAbsent
    expect(newTerms).toBe(true)
    expect(oldAbsent).toBe(true)
    expect(addrDisplay).toBe(true)
    expect(oldAddrAbsent).toBe(true)

    // 员工 done_repair 发回面板收件地址使用 return_address 快照（与 customer.address 区分）
    const panelBody = body
    const staffDispatch = panelBody.includes('返程快照地址 88 号') && panelBody.includes('收件人：') &&
      !panelBody.includes('默认地址 1 号')
    emit(`T3727_STAFF_DISPATCH_RETURN_ADDRESS=${bit(staffDispatch)}`)
    expect(staffDispatch).toBe(true)
    RENDER.staffDispatch = staffDispatch
    cleanup()

    // fallback: return_address 为空 → detail.customer.address
    setToken(customerToken())
    renderDetail({
      repair: { ...base, return_address: '' },
      customer: { name: '顾客乙', phone: '13800000002', address: '默认地址 2 号' },
      logistics_fees: [],
      timeline: [],
      payments: { made_cents: 0, pending_shortfall_cents: 0, refund_cents: 0, records: [] },
    })
    await screen.findByText('待发回', {}, { timeout: 5000 })
    const fallbackOk = !!screen.queryByText('返程地址') && (document.body.textContent || '').includes('默认地址 2 号')
    emit(`T3727_DETAIL_RETURN_ADDRESS_FALLBACK=${bit(fallbackOk)}`)
    expect(fallbackOk).toBe(true)
    RENDER.fallback = fallbackOk
    cleanup()

    // 皆空 → 未填写
    setToken(customerToken())
    renderDetail({
      repair: { ...base, return_address: '' },
      customer: {},
      logistics_fees: [],
      timeline: [],
      payments: { made_cents: 0, pending_shortfall_cents: 0, refund_cents: 0, records: [] },
    })
    await screen.findByText('待发回', {}, { timeout: 5000 })
    const unfilledOk = !!screen.queryByText('返程地址') && !!screen.queryByText('未填写')
    emit(`T3727_DETAIL_RETURN_ADDRESS_UNFILLED=${bit(unfilledOk)}`)
    expect(unfilledOk).toBe(true)
    RENDER.unfilled = unfilledOk
  })
})

describe('#3727 R3 维修师工作台返程地址', () => {
  it('待报价卡片展开后展示返程地址与未填写', async () => {
    vi.spyOn(dialog, 'alert').mockImplementation(() => {})
    setToken(makeToken())
    const row = {
      id: 'svc-3727', repair_code: 'S3727', description: '钢琴调律', status: 'pending_quote',
      return_address: '返程地址快照 9 号', photos: '[]',
    }
    vi.stubGlobal('fetch', vi.fn(async (input) => {
      const url = String(input)
      if (url.includes('status=pending_quote')) return ok({ list: [row] })
      return ok({ list: [] })
    }))
    render(<TechRepairSections initialGroup="pending_quote" />)
    await screen.findByText(/编码 S3727/, {}, { timeout: 5000 })
    fireEvent.click(screen.getByText('填写报价'))
    await waitFor(() => expect(document.body.textContent || '').includes('返程地址：返程地址快照 9 号'), { timeout: 5000 })
    const valueShown = (document.body.textContent || '').includes('返程地址：返程地址快照 9 号')
    expect(valueShown).toBe(true)
    cleanup()

    setToken(makeToken())
    const rowEmpty = { ...row, id: 'svc-empty', repair_code: 'S3728', return_address: '' }
    vi.stubGlobal('fetch', vi.fn(async (input) => {
      const url = String(input)
      if (url.includes('status=pending_quote')) return ok({ list: [rowEmpty] })
      return ok({ list: [] })
    }))
    render(<TechRepairSections initialGroup="pending_quote" />)
    await screen.findByText(/编码 S3728/, {}, { timeout: 5000 })
    fireEvent.click(screen.getByText('填写报价'))
    await waitFor(() => expect(document.body.textContent || '').includes('返程地址：未填写'), { timeout: 5000 })
    const emptyShown = (document.body.textContent || '').includes('返程地址：未填写')
    emit(`T3727_TECH_WORKBENCH_RETURN_ADDRESS=${bit(valueShown && emptyShown)}`)
    expect(valueShown && emptyShown).toBe(true)
    RENDER.tech = valueShown && emptyShown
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
    RENDER.quoteTerms = terms

    fireEvent.input(screen.getByPlaceholderText('如 200'), { target: { value: '200' } })
    fireEvent.click(screen.getByText('提交报价'))
    await waitFor(() => {
      expect(calls.some((c) => c.method === 'POST' && c.url.includes('/repair-services/svc-3727/quote'))).toBe(true)
    }, { timeout: 5000 })
    const post = calls.find((c) => c.method === 'POST' && c.url.includes('/repair-services/svc-3727/quote'))
    const emptyZero = post && post.body && post.body.quote_logistics_cents === 0
    emit(`T3727_QUOTE_EMPTY_ZERO=${bit(emptyZero)}`)
    expect(emptyZero).toBe(true)
    RENDER.quoteZero = emptyZero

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
    RENDER.quoteNeg = negBlocked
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
    RENDER.payment = labelsOk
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
      '返程地址 *',
      '选择返程地址',
      '用于维修完成后的寄回',
      '修改',
      '返程地址',
      '请选择返程地址',
      '未填写',
      '取消',
      '确认',
      '+ 新增地址',
      '地址加载失败，请重试',
      '重试',
      '请选择收货地址',
      '选择收货地址',
      '返程地址过长（≤500）',
    ]
    const keysOk = keys.every((k) => dict[k] === k) && dict['物流费'] === '物流费'
    emit(`T3727_I18N_KEYS_PRESENT=${bit(keysOk)}`)
    expect(keysOk).toBe(true)
    RENDER.i18n = keysOk

    const createSrc = readFileSync('src/pages/RepairServiceCreate.jsx', 'utf8')
    const detailSrc = readFileSync('src/pages/RepairServiceDetail.jsx', 'utf8')
    const noOld = !createSrc.includes('上门/发回地址') && !createSrc.includes('service_address') &&
      !detailSrc.includes('上门/发回地址') && !detailSrc.includes('service_address')
    expect(noOld).toBe(true)

    // source-level negative: new notice block has no raw HTML controls and no old highlight colors
    const blockStart = createSrc.indexOf('乐器送修方式*')
    const block = createSrc.slice(Math.max(0, blockStart - 80), blockStart + 2200)
    const noRawHtml = !/<(div|input)\b/.test(block) && !block.includes('#DC2626') && !block.includes('#D97706')
    const noOldColors = !createSrc.includes('#DC2626') && !createSrc.includes('#D97706') &&
      !block.includes('#DC2626') && !block.includes('#D97706')
    expect(noRawHtml && noOldColors).toBe(true)
  })
})

describe('#3727 R3 汇总', () => {
  it('全部移动端 render 断言通过', () => {
    const allOk = Boolean(RENDER.required && RENDER.notice && RENDER.highlight && RENDER.inline &&
      RENDER.payload && RENDER.lines && RENDER.detailTerms && RENDER.staffDispatch &&
      RENDER.fallback && RENDER.unfilled && RENDER.tech && RENDER.quoteTerms &&
      RENDER.quoteZero && RENDER.quoteNeg && RENDER.payment && RENDER.i18n)
    emit(`T3727_MOBILE_RENDER_OK=${bit(allOk)}`)
    expect(allOk).toBe(true)
  })
})
