// #3727：共享 AddressSelector（内联摘要 + 弹窗选择/新增）与 Checkout H5/weapp 四实例迁移证据。
// 形态：真实 src/platform + taro-shim.js，vitest jsdom render + fireEvent + waitFor。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, cleanup, fireEvent, waitFor, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { readFileSync } from 'node:fs'
import { useState } from 'react'
import AddressSelector from '../../src/components/AddressSelector'
import { formatAddressSnapshot } from '../../src/utils/addressFlow.mjs'
import { dialog } from '../../src/platform'
import { installFetchMock, customerToken } from './mock-platform'

const emit = (token) => process.stdout.write(`${token}\n`)
const bit = (v) => (v ? '1' : '0')
const RENDER = {}

const jsonResp = (payload, status = 200) => ({
  ok: status < 400,
  status,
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
  if (rgb) return [rgb[1], rgb[2], rgb[3]].map(n => Number(n).toString(16).padStart(2, '0')).join('').toUpperCase()
  const hex = raw.replace('#', '')
  return /^[0-9a-f]{6}$/.test(hex) ? hex.toUpperCase() : raw.toUpperCase()
}

const ADDR_A = {
  id: 'addr-a', recipient_name: '张三', phone: '13800000000',
  province: '北京市', city: '东城区', district: '', detail: '某路1号',
  postal_code: '', is_default: true,
}
const ADDR_B = {
  id: 'addr-b', recipient_name: '李四', phone: '13900000000',
  province: '河北省', city: '石家庄市', district: '长安区', detail: '幸福路 8 号',
  postal_code: '050000', is_default: false,
}
const SNAPSHOT_A = '张三 13800000000 北京市东城区 某路1号'
const SNAPSHOT_B = '李四 13900000000 河北省石家庄市长安区 幸福路 8 号 050000'

const stubAddressFetch = (handlers) => {
  const calls = []
  const fetchMock = vi.fn(async (input, init = {}) => {
    const url = String(input)
    const method = String(init.method || 'GET').toUpperCase()
    let body = init.body
    if (typeof body === 'string') {
      try { body = JSON.parse(body) } catch { /* keep raw */ }
    }
    calls.push({ url, method, body })
    if (url.includes('/user/addresses')) {
      if (method === 'GET') {
        return typeof handlers.get === 'function' ? handlers.get(calls) : ok({ list: handlers.list || [] })
      }
      if (method === 'POST') {
        return typeof handlers.post === 'function' ? handlers.post(body, calls) : ok({ id: 'addr-new', ...body })
      }
    }
    return ok({})
  })
  vi.stubGlobal('fetch', fetchMock)
  return { calls, fetchMock }
}

const Harness = ({ mode = 'return', initial = null, autoSelectDefault = false, onPick }) => {
  const [val, setVal] = useState(initial)
  return (
    <div>
      <AddressSelector mode={mode} required value={val} autoSelectDefault={autoSelectDefault}
        onChange={(a) => { setVal(a); if (onPick) onPick(a) }} />
      <div data-testid="picked">{val ? val.id : 'none'}</div>
    </div>
  )
}

beforeEach(() => {
  setToken(customerToken())
})
afterEach(() => {
  cleanup()
  vi.unstubAllGlobals()
  vi.restoreAllMocks()
})

const openModal = async () => {
  const link = screen.queryByText('选择返程地址') || screen.queryByText('修改') || screen.queryByText('选择收货地址')
  fireEvent.click(link)
  await waitFor(() => expect(screen.getByTestId('address-selector-modal')).toBeTruthy(), { timeout: 5000 })
}

describe('#3727 R7 AddressSelector 内联态与弹窗选择', () => {
  it('内联未选显示必填标题/选择链接/提示，链接颜色 #C21838', async () => {
    stubAddressFetch({ list: [ADDR_A] })
    render(<AddressSelector mode="return" required value={null} onChange={() => {}} />)
    const link = screen.getByText('选择返程地址')
    const okInline = !!screen.queryByText('返程地址 *') &&
      !!screen.queryByText('用于维修完成后的寄回') &&
      normColor(link.style.color) === 'C21838'
    emit(`T3727_SELECTOR_INLINE_UNSELECTED=${bit(okInline)}`)
    expect(okInline).toBe(true)
    RENDER.inlineUnselected = okInline
  })

  it('内联已选仅显示摘要+修改，不铺地址列表', () => {
    stubAddressFetch({ list: [ADDR_A] })
    render(<AddressSelector mode="return" required value={ADDR_A} onChange={() => {}} />)
    const body = document.body.textContent || ''
    const okSelected = !!screen.queryByText('修改') && body.includes('张三') &&
      body.includes('北京市东城区 某路1号') && !body.includes('默认')
    emit(`T3727_SELECTOR_INLINE_SELECTED=${bit(okSelected)}`)
    expect(okSelected).toBe(true)
    RENDER.inlineSelected = okSelected
  })

  it('弹窗列表/内部滚动/未选确认禁用/选择后确认回填', async () => {
    const picked = []
    const { calls } = stubAddressFetch({ list: [ADDR_B] })
    render(<Harness initial={null} onPick={(a) => picked.push(a)} />)
    await openModal()
    await waitFor(() => expect(screen.getByTestId('address-option-addr-b')).toBeTruthy(), { timeout: 5000 })
    const modalList = screen.getByTestId('address-selector-list')
    const listOk = !!screen.getByTestId('address-option-addr-b') &&
      (document.body.textContent || '').includes('李四') &&
      calls.some((c) => c.method === 'GET' && c.url.includes('/user/addresses'))
    const scrollOk = modalList.style.overflowY === 'auto' && Boolean(modalList.style.maxHeight)
    const confirmBtn = screen.getByText('确认').closest('button')
    const disabledBefore = Boolean(confirmBtn && confirmBtn.disabled)
    emit(`T3727_SELECTOR_MODAL_LIST=${bit(listOk)}`)
    emit(`T3727_SELECTOR_INTERNAL_SCROLL=${bit(scrollOk)}`)
    emit(`T3727_SELECTOR_CONFIRM_DISABLED=${bit(disabledBefore)}`)
    expect(listOk).toBe(true)
    expect(scrollOk).toBe(true)
    expect(disabledBefore).toBe(true)
    expect(picked.length).toBe(0)

    fireEvent.click(screen.getByTestId('address-option-addr-b'))
    const confirmAfter = screen.getByText('确认').closest('button')
    expect(confirmAfter.disabled).toBe(false)
    fireEvent.click(screen.getByText('确认'))
    await waitFor(() => expect(picked.length).toBe(1), { timeout: 5000 })
    const backfill = picked[0].id === 'addr-b' &&
      screen.queryByTestId('address-selector-modal') === null &&
      !!screen.queryByText('修改') &&
      (document.body.textContent || '').includes('幸福路 8 号')
    emit(`T3727_SELECTOR_CONFIRM_BACKFILL=${bit(backfill)}`)
    expect(backfill).toBe(true)
    RENDER.modal = listOk && scrollOk && disabledBefore && backfill
  })

  it('无当前选择时高亮默认地址但确认前不回填', async () => {
    const picked = []
    stubAddressFetch({ list: [ADDR_B, ADDR_A] })
    render(<Harness initial={null} onPick={(a) => picked.push(a)} />)
    await openModal()
    await waitFor(() => expect(screen.getByTestId('address-option-addr-a')).toBeTruthy(), { timeout: 5000 })
    const defSelected = screen.getByTestId('address-option-addr-a').getAttribute('data-selected') === '1' &&
      screen.getByTestId('address-option-addr-b').getAttribute('data-selected') === '0' &&
      picked.length === 0
    emit(`T3727_SELECTOR_DEFAULT_HIGHLIGHT=${bit(defSelected)}`)
    expect(defSelected).toBe(true)
    RENDER.defaultHighlight = defSelected
  })

  it('取消保留原选择（不改 onChange）', async () => {
    const picked = []
    stubAddressFetch({ list: [ADDR_A, ADDR_B] })
    render(<Harness initial={ADDR_A} onPick={(a) => picked.push(a)} />)
    await openModal()
    await waitFor(() => expect(screen.getByTestId('address-option-addr-b')).toBeTruthy(), { timeout: 5000 })
    fireEvent.click(screen.getByTestId('address-option-addr-b'))
    fireEvent.click(screen.getByText('取消'))
    await waitFor(() => expect(screen.queryByTestId('address-selector-modal')).toBeNull(), { timeout: 5000 })
    const keeps = picked.length === 0 && screen.getByTestId('picked').textContent === 'addr-a' &&
      (document.body.textContent || '').includes('某路1号')
    emit(`T3727_SELECTOR_CANCEL_KEEPS=${bit(keeps)}`)
    expect(keeps).toBe(true)
    RENDER.cancel = keeps
  })
})

describe('#3727 R7 AddressSelector 新增地址成功/重复/错误/列表重试', () => {
  const fillForm = async () => {
    fireEvent.change(screen.getByPlaceholderText('姓名'), { target: { value: '王五' } })
    fireEvent.change(screen.getByPlaceholderText('手机号'), { target: { value: '13700000000' } })
    const selects = () => Array.from(document.querySelectorAll('[data-testid="address-selector-modal"] select'))
    fireEvent.change(selects()[0], { target: { value: '北京市' } })
    await waitFor(() => expect(selects()[1].options.length).toBeGreaterThan(1), { timeout: 5000 })
    fireEvent.change(selects()[1], { target: { value: '东城区' } })
    fireEvent.change(screen.getByPlaceholderText('详细地址'), { target: { value: '新地址 9 号' } })
  }

  it('新增校验缺失字段不 POST；保存成功 201 自动选中并回填', async () => {
    const alertSpy = vi.spyOn(dialog, 'alert').mockResolvedValue(undefined)
    const picked = []
    const { calls } = stubAddressFetch({
      list: [ADDR_A],
      post: (body) => jsonResp({ code: 20000, message: 'success', data: { id: 'addr-new', ...body } }, 201),
    })
    render(<Harness initial={null} onPick={(a) => picked.push(a)} />)
    await openModal()
    await waitFor(() => expect(screen.getByText('+ 新增地址')).toBeTruthy(), { timeout: 5000 })
    fireEvent.click(screen.getByText('+ 新增地址'))
    await waitFor(() => expect(screen.getByPlaceholderText('姓名')).toBeTruthy(), { timeout: 5000 })
    fireEvent.click(screen.getByText('保存地址'))
    await waitFor(() => expect(alertSpy).toHaveBeenCalled(), { timeout: 5000 })
    const validateMsg = String(alertSpy.mock.calls[0][0] || '')
    const noPost = !calls.some((c) => c.method === 'POST' && c.url.includes('/user/addresses'))
    emit(`T3727_SELECTOR_ADD_VALIDATE=${bit(validateMsg.startsWith('请填写') && noPost)}`)
    expect(validateMsg.startsWith('请填写')).toBe(true)
    expect(noPost).toBe(true)

    await fillForm()
    fireEvent.click(screen.getByText('保存地址'))
    await waitFor(() => expect(picked.length).toBe(1), { timeout: 5000 })
    const createAuto = picked[0].id === 'addr-new' && picked[0].recipient_name === '王五' &&
      screen.queryByTestId('address-selector-modal') === null &&
      (document.body.textContent || '').includes('新地址 9 号')
    const postList = calls.filter((c) => c.method === 'POST' && c.url.includes('/user/addresses'))
    emit(`T3727_SELECTOR_CREATE_AUTOSELECT=${bit(createAuto && postList.length === 1)}`)
    emit(`T3727_CHECKOUT_DELIVERY_FORMAT=${bit(
      formatAddressSnapshot(ADDR_A) === SNAPSHOT_A &&
      formatAddressSnapshot(ADDR_B) === SNAPSHOT_B
    )}`)
    expect(createAuto).toBe(true)
    expect(postList.length).toBe(1)
    RENDER.create = createAuto
  })

  it('重复地址 409/40900 + data.address_id → 提示后自动选中既有地址并回填', async () => {
    const alertSpy = vi.spyOn(dialog, 'alert').mockResolvedValue(undefined)
    const picked = []
    stubAddressFetch({
      list: [ADDR_A],
      post: () => jsonResp({ code: 40900, message: '该收货地址已存在', data: { address_id: 'addr-a' } }, 409),
    })
    render(<Harness initial={null} onPick={(a) => picked.push(a)} />)
    await openModal()
    await waitFor(() => expect(screen.getByText('+ 新增地址')).toBeTruthy(), { timeout: 5000 })
    fireEvent.click(screen.getByText('+ 新增地址'))
    await waitFor(() => expect(screen.getByPlaceholderText('姓名')).toBeTruthy(), { timeout: 5000 })
    await fillForm()
    fireEvent.click(screen.getByText('保存地址'))
    await waitFor(() => expect(picked.length).toBe(1), { timeout: 5000 })
    const msgs = alertSpy.mock.calls.map((c) => String(c[0] || ''))
    const dupOk = picked[0].id === 'addr-a' && msgs.includes('该地址已存在，已为您选中') &&
      screen.queryByTestId('address-selector-modal') === null &&
      (document.body.textContent || '').includes('某路1号')
    emit(`T3727_SELECTOR_DUPLICATE_AUTOSELECT=${bit(dupOk)}`)
    expect(dupOk).toBe(true)
    RENDER.duplicate = dupOk
  })

  it('40002 与网络错误保留表单并 alert，不选中', async () => {
    const alertSpy = vi.spyOn(dialog, 'alert').mockResolvedValue(undefined)
    const picked = []
    stubAddressFetch({
      list: [ADDR_A],
      post: () => jsonResp({ code: 40002, message: '参数不合法：省份不能为空' }, 400),
    })
    render(<Harness initial={null} onPick={(a) => picked.push(a)} />)
    await openModal()
    await waitFor(() => expect(screen.getByText('+ 新增地址')).toBeTruthy(), { timeout: 5000 })
    fireEvent.click(screen.getByText('+ 新增地址'))
    await waitFor(() => expect(screen.getByPlaceholderText('姓名')).toBeTruthy(), { timeout: 5000 })
    await fillForm()
    fireEvent.click(screen.getByText('保存地址'))
    await waitFor(() => expect(alertSpy).toHaveBeenCalled(), { timeout: 5000 })
    const kept40002 = picked.length === 0 && !!screen.queryByPlaceholderText('姓名') &&
      screen.getByTestId('address-selector-modal') !== null
    expect(kept40002).toBe(true)
    cleanup()

    vi.spyOn(dialog, 'alert').mockResolvedValue(undefined)
    const alertSpy2 = dialog.alert
    stubAddressFetch({
      list: [ADDR_A],
      post: () => { throw new TypeError('Failed to fetch') },
    })
    render(<Harness initial={null} onPick={(a) => picked.push(a)} />)
    await openModal()
    await waitFor(() => expect(screen.getByText('+ 新增地址')).toBeTruthy(), { timeout: 5000 })
    fireEvent.click(screen.getByText('+ 新增地址'))
    await waitFor(() => expect(screen.getByPlaceholderText('姓名')).toBeTruthy(), { timeout: 5000 })
    await fillForm()
    fireEvent.click(screen.getByText('保存地址'))
    await waitFor(() => expect(alertSpy2.mock.calls.length).toBeGreaterThan(0), { timeout: 5000 })
    const keptNet = picked.length === 0 && !!screen.queryByPlaceholderText('姓名') &&
      screen.getByPlaceholderText('详细地址').value === '新地址 9 号' &&
      screen.getByTestId('address-selector-modal') !== null
    emit(`T3727_SELECTOR_ERROR_KEEPS_FORM=${bit(kept40002 && keptNet)}`)
    expect(keptNet).toBe(true)
    RENDER.errorKeep = kept40002 && keptNet
  })

  it('列表加载失败显示错误+重试（不静默当无地址），重试成功恢复列表', async () => {
    let n = 0
    stubAddressFetch({
      get: () => {
        n += 1
        if (n === 1) throw new TypeError('Failed to fetch')
        return ok({ list: [ADDR_A] })
      },
    })
    render(<AddressSelector mode="return" required value={null} onChange={() => {}} />)
    await openModal()
    await waitFor(() => expect(screen.getByText('地址加载失败，请重试')).toBeTruthy(), { timeout: 5000 })
    const notTreatedEmpty = !screen.queryByPlaceholderText('姓名')
    fireEvent.click(screen.getByText('重试'))
    await waitFor(() => expect(screen.getByTestId('address-option-addr-a')).toBeTruthy(), { timeout: 5000 })
    const retryOk = notTreatedEmpty && n >= 2 && !!screen.getByTestId('address-option-addr-a')
    emit(`T3727_SELECTOR_LIST_RETRY=${bit(retryOk)}`)
    expect(retryOk).toBe(true)
    RENDER.listRetry = retryOk
  })

  it('weapp 分支仅使用 Taro 组件（源码断言）', () => {
    const src = readFileSync('src/components/AddressSelector.jsx', 'utf8')
    const weappBranchMatch = src.match(/env\.isMiniProgram \? \(([\s\S]*?)\) : \(/)
    const weappBranch = weappBranchMatch ? weappBranchMatch[1] : ''
    const usesTaro = src.includes("from '@tarojs/components'") &&
      src.includes('<Picker') && src.includes('<Input') && src.includes('env.isMiniProgram ? (')
    const branchClean = weappBranch.length > 0 &&
      !/<(input|select|div)\b/.test(weappBranch) &&
      (weappBranch.includes('<Input') || weappBranch.includes('<Picker'))
    // 同时确认 raw H5 控件只出现在 else 分支（存在 env.isMiniProgram 条件对）
    const rawCount = (src.match(/<(input|select)\b/g) || []).length
    const conditionalCount = (src.match(/env\.isMiniProgram \? \(/g) || []).length
    const okNoRaw = usesTaro && branchClean && rawCount > 0 && conditionalCount >= 3
    emit(`T3727_SELECTOR_NO_RAW_HTML=${bit(okNoRaw)}`)
    expect(okNoRaw).toBe(true)
    RENDER.noRaw = okNoRaw
  })
})

describe('#3727 R7 Checkout H5/weapp Single/Batch 四实例 + 回归', () => {
  const ADDRESSES = [ADDR_A, ADDR_B]

  const stubCheckout = (capture) => {
    const baseFetch = global.fetch
    const fetchMock = vi.fn(async (input, init = {}) => {
      const url = String(input)
      const method = String(init.method || 'GET').toUpperCase()
      let body = init.body
      if (typeof body === 'string') {
        try { body = JSON.parse(body) } catch { /* keep raw */ }
      }
      if (url.includes('/user/addresses')) {
        if (method === 'GET') return jsonResp({ code: 20000, data: { list: ADDRESSES } })
        if (method === 'POST') return jsonResp({ code: 20000, data: { id: 'addr-new', ...body } }, 201)
      }
      if (url.includes('/user/orders/batch') && method === 'POST') {
        capture.batchBody = body
        return jsonResp({ code: 20000, data: { orders: [{ id: 'order-1', order_no: 'ON-1' }] } })
      }
      if (url.includes('/user/orders') && method === 'POST') {
        capture.singleBody = body
        return jsonResp({ code: 20000, data: { order_id: 'order-1', requires_assessment: false } })
      }
      return baseFetch(input, init)
    })
    vi.stubGlobal('fetch', fetchMock)
  }

  const setCart = () => {
    window.localStorage.setItem('cart_user-1', JSON.stringify({
      items: [{ id: 'inst-1', instrument_id: 'inst-1', rent_qty: 30 }],
    }))
  }

  const renderH5 = async (entry) => {
    const { default: Page } = await import('../../src/pages/Checkout')
    render(
      <MemoryRouter initialEntries={[entry]}>
        <Routes>
          <Route path="/checkout" element={<Page />} />
        </Routes>
      </MemoryRouter>,
    )
    await waitFor(() => expect(screen.queryByText('修改')).toBeTruthy(), { timeout: 5000 })
  }

  const renderWeapp = async (entry) => {
    window.history.replaceState({}, '', entry)
    const { default: Page } = await import('../../src/pages-weapp/Checkout')
    render(<Page />)
    await waitFor(() => expect(screen.queryByText('修改')).toBeTruthy(), { timeout: 5000 })
  }

  beforeEach(() => {
    setToken(customerToken())
    installFetchMock()
  })
  afterEach(() => {
    cleanup()
    window.localStorage.clear()
    window.sessionStorage.clear()
  })

  it('H5 Single：默认地址自动选中，修改选择 B 后提交 delivery_address 精确快照', async () => {
    const capture = {}
    stubCheckout(capture)
    await renderH5('/checkout?id=inst-1')
    const defaultOk = !!screen.queryByText('张三 13800000000') &&
      (document.body.textContent || '').includes('北京市东城区 某路1号') && !!screen.queryByText('修改')
    fireEvent.click(screen.getByText('修改'))
    await waitFor(() => expect(screen.getByTestId('address-option-addr-b')).toBeTruthy(), { timeout: 5000 })
    fireEvent.click(screen.getByTestId('address-option-addr-b'))
    fireEvent.click(screen.getByText('确认'))
    await waitFor(() => expect(screen.queryByText('李四 13900000000')).toBeTruthy(), { timeout: 5000 })
    fireEvent.click(screen.getByText('提交订单'))
    await waitFor(() => expect(capture.singleBody).toBeTruthy(), { timeout: 5000 })
    const okSingle = defaultOk && capture.singleBody.delivery_address === SNAPSHOT_B
    emit(`T3727_CHECKOUT_DEFAULT_SELECTED=${bit(defaultOk)}`)
    emit(`T3727_CHECKOUT_SINGLE_ADDRESS=${bit(okSingle)}`)
    expect(okSingle).toBe(true)
    RENDER.checkoutSingle = okSingle
  })

  it('H5 Batch：默认地址自动选中并提交 delivery_address 快照', async () => {
    const capture = {}
    setCart()
    stubCheckout(capture)
    await renderH5('/checkout')
    const defaultOk = !!screen.queryByText('张三 13800000000') &&
      (document.body.textContent || '').includes('北京市东城区 某路1号')
    const payBtn = Array.from(document.querySelectorAll('button')).find(b => String(b.textContent || '').includes('确认支付'))
    expect(payBtn).toBeTruthy()
    fireEvent.click(payBtn)
    await waitFor(() => expect(capture.batchBody).toBeTruthy(), { timeout: 5000 })
    const okBatch = defaultOk && capture.batchBody.delivery_address === SNAPSHOT_A
    emit(`T3727_CHECKOUT_BATCH_ADDRESS=${bit(okBatch)}`)
    expect(okBatch).toBe(true)
    RENDER.checkoutBatch = okBatch
  })

  it('weapp Single：默认地址自动选中并提交 delivery_address 快照', async () => {
    const capture = {}
    stubCheckout(capture)
    await renderWeapp('/checkout?id=inst-1')
    const defaultOk = !!screen.queryByText('张三 13800000000') &&
      (document.body.textContent || '').includes('北京市东城区 某路1号')
    fireEvent.click(screen.getByText('提交订单'))
    await waitFor(() => expect(capture.singleBody).toBeTruthy(), { timeout: 5000 })
    const okWeappSingle = defaultOk && capture.singleBody.delivery_address === SNAPSHOT_A
    emit(`T3727_CHECKOUT_WEAPP_SINGLE=${bit(okWeappSingle)}`)
    expect(okWeappSingle).toBe(true)
    RENDER.checkoutWeappSingle = okWeappSingle
  })

  it('weapp Batch：默认地址自动选中并提交 delivery_address 快照', async () => {
    const capture = {}
    setCart()
    stubCheckout(capture)
    await renderWeapp('/checkout')
    const defaultOk = !!screen.queryByText('张三 13800000000') &&
      (document.body.textContent || '').includes('北京市东城区 某路1号')
    const payBtn = Array.from(document.querySelectorAll('button')).find(b => String(b.textContent || '').includes('确认支付'))
    expect(payBtn).toBeTruthy()
    fireEvent.click(payBtn)
    await waitFor(() => expect(capture.batchBody).toBeTruthy(), { timeout: 5000 })
    const okWeappBatch = defaultOk && capture.batchBody.delivery_address === SNAPSHOT_A
    emit(`T3727_CHECKOUT_WEAPP_BATCH=${bit(okWeappBatch)}`)
    expect(okWeappBatch).toBe(true)
    RENDER.checkoutWeappBatch = okWeappBatch
  })
})

describe('#3727 R7 汇总', () => {
  it('AddressSelector + Checkout 四实例断言汇总', () => {
    const renderOk = Object.values(RENDER).every(Boolean)
    const checkoutOk = Boolean(RENDER.checkoutSingle && RENDER.checkoutBatch &&
      RENDER.checkoutWeappSingle && RENDER.checkoutWeappBatch)
    emit(`T3727_SELECTOR_RENDER_OK=${bit(renderOk)}`)
    emit(`T3727_CHECKOUT_REGRESSION_FIXED=${bit(checkoutOk)}`)
    expect(renderOk).toBe(true)
    expect(checkoutOk).toBe(true)
  })
})
