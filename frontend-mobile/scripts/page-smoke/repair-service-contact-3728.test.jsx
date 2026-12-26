// #3728：维修师可见返程地址与顾客手机号（详情员工卡 / 顾客隐藏 / 工作台待报价卡片 / 空值 fallback）。
// 形态：真实 src/platform + taro-shim.js，vitest jsdom render + fireEvent + waitFor。
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, cleanup, fireEvent, waitFor, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import RepairServiceDetail from '../../src/pages/RepairServiceDetail'
import TechRepairSections from '../../src/components/TechRepairSections'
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

afterEach(() => {
  cleanup()
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
})

const REPAIR_ID = 'repair-3728'
const ADDRESS_SNAPSHOT = '上海市徐汇区返程地址 3728'
const ADDRESS_C = ADDRESS_SNAPSHOT.replace(/\s+/g, '')
const PHONE_VALUE = '13900003728'

const detailFixture = (repairExtra = {}, customerExtra = {}) => ({
  repair: {
    id: REPAIR_ID,
    repair_code: 'R3728',
    description: '钢琴维修 3728',
    status: 'pending_quote',
    technician_id: 'tech-1',
    quote_repair_cents: 20000,
    quote_material_cents: 0,
    quote_logistics_cents: 8000,
    quote_status: 'pending',
    return_address: ADDRESS_SNAPSHOT,
    ...repairExtra,
  },
  customer: { name: '顾客甲', phone: PHONE_VALUE, address: '上海市黄浦区历史地址', ...customerExtra },
  logistics_fees: [],
  timeline: [],
  payments: { made_cents: 0, pending_shortfall_cents: 0, refund_cents: 0, records: [] },
})

const renderDetail = (detailData) => {
  vi.stubGlobal('fetch', vi.fn(async (input) => {
    const url = String(input)
    if (url.includes('/user/repair-services/')) return ok(detailData)
    return ok({ list: [] })
  }))
  window.history.replaceState({}, '', `/repair-service-detail?order_id=${REPAIR_ID}`)
  return render(
    <MemoryRouter initialEntries={[`/repair-service-detail?order_id=${REPAIR_ID}`]}>
      <Routes>
        <Route path="/repair-service-detail" element={<RepairServiceDetail />} />
      </Routes>
    </MemoryRouter>,
  )
}

const cardText = () => {
  const title = screen.getByText('顾客联系信息')
  return (title.parentElement?.textContent || '').replace(/\s+/g, '')
}

const workbenchRow = (overrides = {}) => ({
  id: 'svc-3728',
  repair_code: 'S3728',
  description: '钢琴调律',
  status: 'pending_quote',
  return_address: ADDRESS_SNAPSHOT,
  customer_phone: PHONE_VALUE,
  photos: '[]',
  ...overrides,
})

const stubWorkbenchFetch = (row) => {
  vi.stubGlobal('fetch', vi.fn(async (input) => {
    const url = String(input)
    if (url.includes('status=pending_quote')) return ok({ list: [row] })
    return ok({ list: [] })
  }))
}

describe('#3728 详情员工联系信息卡', () => {
  it('员工 token 显示顾客联系信息卡（返程地址 + 顾客手机号）', async () => {
    vi.spyOn(dialog, 'alert').mockImplementation(() => {})
    setToken(makeToken())
    renderDetail(detailFixture())
    await screen.findByText('钢琴维修 3728', {}, { timeout: 5000 })
    const text = cardText()
    const addressOk = text.includes('返程地址') && text.includes(ADDRESS_C)
    const phoneOk = text.includes('顾客手机号') && text.includes(PHONE_VALUE)
    emit(`DETAIL_STAFF_ADDRESS=${bit(addressOk)}`)
    emit(`DETAIL_STAFF_PHONE=${bit(phoneOk)}`)
    expect(addressOk).toBe(true)
    expect(phoneOk).toBe(true)
    RENDER.staffAddress = addressOk
    RENDER.staffPhone = phoneOk
  })

  it('顾客 token 不渲染员工联系信息卡与手机号（基础卡返程地址仍可见）', async () => {
    vi.spyOn(dialog, 'alert').mockImplementation(() => {})
    setToken(customerToken())
    renderDetail(detailFixture())
    await screen.findByText('钢琴维修 3728', {}, { timeout: 5000 })
    const body = (document.body.textContent || '').replace(/\s+/g, '')
    const hidden = !screen.queryByText('顾客联系信息') &&
      !body.includes('顾客联系信息') &&
      !body.includes('顾客手机号') &&
      !body.includes(PHONE_VALUE)
    const baseAddress = body.includes('返程地址') && body.includes(ADDRESS_C)
    emit(`NEGATIVE_CUSTOMER_STAFF_CARD_HIDDEN=${bit(hidden && baseAddress)}`)
    expect(hidden && baseAddress).toBe(true)
    RENDER.customerHidden = hidden && baseAddress
  })

  it('员工空值夹具：返程地址 fallback customer.address，手机号显示 未提供', async () => {
    vi.spyOn(dialog, 'alert').mockImplementation(() => {})
    setToken(makeToken())
    renderDetail(detailFixture({ return_address: '' }, { phone: '' }))
    await screen.findByText('钢琴维修 3728', {}, { timeout: 5000 })
    const text = cardText()
    const addressFallback = text.includes('返程地址') && text.includes('上海市黄浦区历史地址')
    const phoneFallback = text.includes('顾客手机号') && text.includes('未提供') && !text.includes('undefined')
    expect(addressFallback).toBe(true)
    expect(phoneFallback).toBe(true)
    RENDER.emptyAddress = addressFallback
    RENDER.emptyPhone = phoneFallback
  })

  it('空值 fallback 与工作台空值联合断言', async () => {
    // detail 空值已在上一用例断言；此处重新渲染工作台空值夹具并输出联合 token（自包含）
    vi.spyOn(dialog, 'alert').mockImplementation(() => {})
    cleanup()
    setToken(makeToken())
    renderDetail(detailFixture({ return_address: '' }, { phone: '' }))
    await screen.findByText('钢琴维修 3728', {}, { timeout: 5000 })
    const text = cardText()
    const detailAddressOk = text.includes('返程地址') && text.includes('上海市黄浦区历史地址')
    const detailPhoneOk = text.includes('顾客手机号') && text.includes('未提供') && !text.includes('undefined')
    cleanup()

    setToken(makeToken())
    stubWorkbenchFetch(workbenchRow({ return_address: '', customer_phone: '' }))
    render(<TechRepairSections initialGroup="pending_quote" />)
    await screen.findByText(/编码 S3728/, {}, { timeout: 5000 })
    fireEvent.click(screen.getByText('填写报价'))
    await waitFor(() => {
      expect(document.body.textContent || '').includes('返程地址：未填写')
    }, { timeout: 5000 })
    const body = (document.body.textContent || '').replace(/\s+/g, '')
    const emptyAddressOk = body.includes('返程地址：未填写')
    const emptyPhoneOk = body.includes('顾客手机号：未提供') && !body.includes('undefined')
    emit(`EMPTY_ADDRESS_FALLBACK=${bit(detailAddressOk && emptyAddressOk)}`)
    emit(`EMPTY_PHONE_FALLBACK=${bit(detailPhoneOk && emptyPhoneOk)}`)
    expect(detailAddressOk && emptyAddressOk).toBe(true)
    expect(detailPhoneOk && emptyPhoneOk).toBe(true)
  })
})

describe('#3728 维修师工作台待报价卡片联系信息', () => {
  it('有值时展开显示返程地址与顾客手机号且位于报价表单之前', async () => {
    vi.spyOn(dialog, 'alert').mockImplementation(() => {})
    setToken(makeToken())
    stubWorkbenchFetch(workbenchRow())
    render(<TechRepairSections initialGroup="pending_quote" />)
    await screen.findByText(/编码 S3728/, {}, { timeout: 5000 })
    fireEvent.click(screen.getByText('填写报价'))
    await waitFor(() => {
      expect(document.body.textContent || '').includes(`返程地址：${ADDRESS_SNAPSHOT}`)
    }, { timeout: 5000 })
    const body = (document.body.textContent || '').replace(/\s+/g, '')
    const addressOk = body.includes(`返程地址：${ADDRESS_C}`)
    const phoneOk = body.includes(`顾客手机号：${PHONE_VALUE}`)
    const contactEl = Array.from(document.querySelectorAll('span'))
      .find((el) => (el.textContent || '').includes('顾客手机号'))
    const submitEl = Array.from(document.querySelectorAll('*'))
      .find((el) => (el.textContent || '').trim() === '提交报价')
    const ordered = !!contactEl && !!submitEl &&
      Boolean(contactEl.compareDocumentPosition(submitEl) & Node.DOCUMENT_POSITION_FOLLOWING)
    emit(`WORKBENCH_QUOTE_ADDRESS=${bit(addressOk)}`)
    emit(`WORKBENCH_QUOTE_PHONE=${bit(phoneOk && ordered)}`)
    expect(addressOk).toBe(true)
    expect(phoneOk && ordered).toBe(true)
    RENDER.workbench = addressOk && phoneOk && ordered
  })
})
