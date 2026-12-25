// #3558：H5 结算页（Single `/checkout?id=` 与 Batch `/checkout`）新地址省市区级联
// 与小程序/AddressManager 一致——直辖市无第三级区时隐藏第三框并切换为两列网格，
// 保存地址时 district 归一为空；普通省份保留三框与三列网格。
//
// 真实渲染 H5 Checkout（@testing-library/react render + fireEvent），使用真实
// `src/data/regions.json`；机器可判定 token：R4_*/R5_*/R6_*/R7_*。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, fireEvent, screen, waitFor, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { installFetchMock, customerToken } from './mock-platform'
import { dialog } from '../../src/platform'

const emit = (line) => process.stdout.write(`${line}\n`)

const jsonResponse = (payload, status = 200) => ({
  ok: status < 400,
  status,
  headers: { get: () => 'application/json' },
  json: async () => payload,
  text: async () => JSON.stringify(payload),
  clone() { return this },
})

const FATAL_CONSOLE = /TypeError|ReferenceError|is not a function|The above error occurred|Cannot read propert/i

function stubCheckoutApi({ onAddressPost } = {}) {
  const calls = []
  const captured = { addressPost: null }
  const baseFetch = global.fetch
  const fetchMock = vi.fn(async (input, init = {}) => {
    const url = String(input)
    const method = String(init.method || 'GET').toUpperCase()
    calls.push({ url, method })
    if (url.includes('/user/addresses')) {
      if (method === 'POST') {
        try { captured.addressPost = JSON.parse(String(init.body || '{}')) } catch { captured.addressPost = null }
        return onAddressPost ? onAddressPost(captured.addressPost) : jsonResponse({ code: 20000, message: '操作成功', data: { id: 'addr-3558' } })
      }
      if (method === 'GET') {
        return jsonResponse({ code: 20000, data: { list: [] } })
      }
    }
    if (url.includes('/user/orders') && method === 'POST') {
      return jsonResponse({ code: 20000, data: { order_id: 'order-3558', requires_assessment: false } })
    }
    return baseFetch(input, init)
  })
  vi.stubGlobal('fetch', fetchMock)
  return { calls, captured }
}

async function renderWithCapture(element, waitMs = 150) {
  const errors = []
  const onError = (event) => errors.push(event?.error?.stack || event?.message || 'window error')
  const onRejection = (event) => errors.push(event?.reason?.stack || String(event?.reason || 'unhandled rejection'))
  const originalError = console.error
  console.error = (...args) => {
    const text = args.map((a) => (a && a.stack) || String(a)).join(' ')
    if (FATAL_CONSOLE.test(text)) errors.push(text)
  }
  window.addEventListener('error', onError)
  window.addEventListener('unhandledrejection', onRejection)
  try {
    render(element)
    // #3727：共享地址选择器内联态 → 打开弹窗（无地址时直接进入新建表单）
    await screen.findByText('选择收货地址', {}, { timeout: 5000 })
    fireEvent.click(screen.getByText('选择收货地址'))
    await screen.findByPlaceholderText('姓名', {}, { timeout: 5000 })
    await new Promise((resolve) => setTimeout(resolve, waitMs))
  } catch (error) {
    errors.push(error.stack || String(error))
  } finally {
    window.removeEventListener('error', onError)
    window.removeEventListener('unhandledrejection', onRejection)
    console.error = originalError
  }
  return errors
}

async function renderCheckout(entry) {
  window.history.replaceState({}, '', entry)
  const { default: Page } = await import('../../src/pages/Checkout')
  const element = (
    <MemoryRouter initialEntries={[entry]}>
      <Routes>
        <Route path="/checkout" element={<Page />} />
        <Route path="*" element={<div data-testid="other-page">other</div>} />
      </Routes>
    </MemoryRouter>
  )
  return renderWithCapture(element)
}

const selects = () => Array.from(document.querySelectorAll('select'))
const firstOptionText = (select) => (select && select.options && select.options[0] ? select.options[0].textContent.trim() : '')
const regionGrid = () => {
  const first = selects()[0]
  return first ? first.parentElement : null
}

async function chooseProvinceCity(province, city) {
  fireEvent.change(selects()[0], { target: { value: province } })
  await waitFor(() => expect(selects()[1].options.length).toBeGreaterThan(1))
  fireEvent.change(selects()[1], { target: { value: city } })
  await waitFor(() => expect(selects()[1].value).toBe(city))
}

beforeEach(() => {
    vi.spyOn(dialog, 'alert').mockImplementation(() => Promise.resolve())
    window.localStorage.setItem('token', customerToken())
    window.localStorage.setItem('cart_user-1', JSON.stringify({ items: [{ id: 'inst-1', instrument_id: 'inst-1', rent_qty: 30 }] }))
    installFetchMock()
  })

  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
    vi.unstubAllGlobals()
    window.localStorage.clear()
    window.sessionStorage.clear()
  })

  it('R4 Single 直辖市：两框 + grid-cols-2 + 保存 body district 为空', async () => {
    const api = stubCheckoutApi()
    const errors = await renderCheckout('/checkout?id=inst-1')

    await chooseProvinceCity('上海市', '徐汇区')
    await waitFor(() => expect(selects().length).toBe(2))

    const list = selects()
    const twoSelects = list.length === 2 ? 1 : 0
    const grid = regionGrid()
    const gridTwo = grid && String(grid.className || '').includes('grid-cols-2') && !String(grid.className || '').includes('grid-cols-3') ? 1 : 0

    fireEvent.change(screen.getByPlaceholderText('姓名'), { target: { value: '张三' } })
    fireEvent.change(screen.getByPlaceholderText('手机号'), { target: { value: '13800000000' } })
    fireEvent.change(screen.getByPlaceholderText('详细地址'), { target: { value: '某路1号' } })
    fireEvent.click(screen.getByText('保存地址'))

    await waitFor(() => expect(api.captured.addressPost).toBeTruthy())
    const body = api.captured.addressPost
    const saveDistrictEmpty = body && body.district === '' && body.province === '上海市' && body.city === '徐汇区' ? 1 : 0

    emit(`R4_SINGLE_MUNICIPAL_TWO_SELECTS=${twoSelects}`)
    emit(`R4_SINGLE_MUNICIPAL_GRID_TWO=${gridTwo}`)
    emit(`R4_SINGLE_SAVE_DISTRICT_EMPTY=${saveDistrictEmpty}`)
    emit(`R4_RENDER_FATAL=${errors.length}`)

    expect(twoSelects).toBe(1)
    expect(gridTwo, `地址网格应为 grid-cols-2（实际 ${grid && grid.className}）`).toBe(1)
    expect(body.district).toBe('')
    expect(body.province).toBe('上海市')
    expect(body.city).toBe('徐汇区')
    expect(errors, `fatal render errors:\n${errors.join('\n\n')}`).toEqual([])
  })

  it('R5 Single 普通省份：保留三框 + grid-cols-3 + 区可选', async () => {
    stubCheckoutApi()
    const errors = await renderCheckout('/checkout?id=inst-1')

    fireEvent.change(selects()[0], { target: { value: '河北省' } })
    await waitFor(() => expect(selects()[1].options.length).toBeGreaterThan(1))
    fireEvent.change(selects()[1], { target: { value: '石家庄市' } })
    await waitFor(() => expect(selects().length).toBe(3))

    const list = selects()
    const threeSelects = list.length === 3 ? 1 : 0
    const grid = regionGrid()
    const gridThree = grid && String(grid.className || '').includes('grid-cols-3') ? 1 : 0
    const third = list[2]
    const hasChangan = third && Array.from(third.options).some(o => o.value === '长安区')
    fireEvent.change(third, { target: { value: '长安区' } })
    await waitFor(() => expect(selects()[2].value).toBe('长安区'))
    const districtSelectable = hasChangan && selects()[2].value === '长安区' ? 1 : 0

    emit(`R5_SINGLE_PROVINCE_THREE_SELECTS=${threeSelects}`)
    emit(`R5_SINGLE_PROVINCE_GRID_THREE=${gridThree}`)
    emit(`R5_SINGLE_DISTRICT_SELECTABLE=${districtSelectable}`)
    emit(`R5_RENDER_FATAL=${errors.length}`)

    expect(threeSelects).toBe(1)
    expect(gridThree, `地址网格应为 grid-cols-3（实际 ${grid && grid.className}）`).toBe(1)
    expect(districtSelectable).toBe(1)
    expect(errors, `fatal render errors:\n${errors.join('\n\n')}`).toEqual([])
  })

  it('R6 Batch 直辖市：两框 + grid-cols-2 + 无空区框', async () => {
    stubCheckoutApi()
    const errors = await renderCheckout('/checkout')

    await chooseProvinceCity('上海市', '徐汇区')
    await waitFor(() => expect(selects().length).toBe(2))

    const list = selects()
    const twoSelects = list.length === 2 ? 1 : 0
    const grid = regionGrid()
    const gridTwo = grid && String(grid.className || '').includes('grid-cols-2') && !String(grid.className || '').includes('grid-cols-3') ? 1 : 0
    const noEmptyDistrict = list.every(s => firstOptionText(s) !== '区') && !detectEmptyThirdDistrict() ? 1 : 0

    emit(`R6_BATCH_MUNICIPAL_TWO_SELECTS=${twoSelects}`)
    emit(`R6_BATCH_MUNICIPAL_GRID_TWO=${gridTwo}`)
    emit(`R6_RENDER_FATAL=${errors.length}`)

    expect(twoSelects).toBe(1)
    expect(gridTwo, `地址网格应为 grid-cols-2（实际 ${grid && grid.className}）`).toBe(1)
    expect(noEmptyDistrict).toBe(1)
    expect(errors, `fatal render errors:\n${errors.join('\n\n')}`).toEqual([])
  })

  it('R7 Batch 普通省份：保留三框 + grid-cols-3 + 区可选', async () => {
    stubCheckoutApi()
    const errors = await renderCheckout('/checkout')

    fireEvent.change(selects()[0], { target: { value: '河北省' } })
    await waitFor(() => expect(selects()[1].options.length).toBeGreaterThan(1))
    fireEvent.change(selects()[1], { target: { value: '石家庄市' } })
    await waitFor(() => expect(selects().length).toBe(3))

    const list = selects()
    const threeSelects = list.length === 3 ? 1 : 0
    const grid = regionGrid()
    const gridThree = grid && String(grid.className || '').includes('grid-cols-3') ? 1 : 0
    const third = list[2]
    const hasChangan = third && Array.from(third.options).some(o => o.value === '长安区')
    fireEvent.change(third, { target: { value: '长安区' } })
    await waitFor(() => expect(selects()[2].value).toBe('长安区'))
    const districtSelectable = hasChangan && selects()[2].value === '长安区' ? 1 : 0

    emit(`R7_BATCH_PROVINCE_THREE_SELECTS=${threeSelects}`)
    emit(`R7_BATCH_PROVINCE_GRID_THREE=${gridThree}`)
    emit(`R7_BATCH_DISTRICT_SELECTABLE=${districtSelectable}`)
    emit(`R7_RENDER_FATAL=${errors.length}`)

    expect(threeSelects).toBe(1)
    expect(gridThree, `地址网格应为 grid-cols-3（实际 ${grid && grid.className}）`).toBe(1)
    expect(districtSelectable).toBe(1)
    expect(errors, `fatal render errors:\n${errors.join('\n\n')}`).toEqual([])
})

function detectEmptyThirdDistrict() {
  const list = selects()
  if (list.length < 3) return false
  return firstOptionText(list[2]) === '区' && list[2].options.length === 1
}
