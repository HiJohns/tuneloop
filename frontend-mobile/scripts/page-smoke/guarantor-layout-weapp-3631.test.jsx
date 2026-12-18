// #3631 R1/R2: weapp 确认订单页「差额押金（减免）」担保人表单布局
// R1: 「已选 X/2（需至少 2 位担保人）」与「− 收起 / + 新增担保人」独立 block 行，
//     状态行在切换行上方，点击切换行可收起且结构保持；内联旧结构负例必须判红。
// R2: 三个上传槽（身份证正面/反面/担保合同）纵向逐行、全宽 100%，
//     无同行 30% 宽度遮挡，三槽完整可见可点；内联旧 row+30% 负例必须判红。
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, fireEvent, screen, waitFor, cleanup } from '@testing-library/react'
import { installFetchMock, customerToken } from './mock-platform'

vi.mock('../../src/platform', async () => {
  const browser = await import('../../src/platform/browser')
  const weapp = await import('../../src/platform/index.weapp')
  const state = { miniProgram: false }
  const env = { ...browser.env, apiBaseUrl: '/api' }
  Object.defineProperty(env, 'isMiniProgram', { get: () => state.miniProgram, configurable: true })
  return {
    ...browser,
    env,
    __envState: state,
    uploadFile: (...args) => (state.miniProgram ? weapp.uploadFile : browser.uploadFile)(...args),
  }
})

const emit = (token) => process.stdout.write(`${token}\n`)
const bit = (v) => (v ? '1' : '0')

const jsonResp = (payload) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => payload,
  text: async () => JSON.stringify(payload),
  clone() { return this },
})

const rowLayoutOk = (statusEl, toggleEl) => {
  if (!statusEl || !toggleEl) return false
  if (statusEl.tagName !== 'DIV' || toggleEl.tagName !== 'DIV') return false
  if (statusEl.style.width !== '100%' || toggleEl.style.width !== '100%') return false
  if (statusEl.style.marginBottom !== '8px' || toggleEl.style.marginBottom !== '8px') return false
  if (statusEl.parentElement === toggleEl.parentElement && statusEl.tagName === 'SPAN' && toggleEl.tagName === 'SPAN') return false
  const statusBeforeToggle = Boolean(statusEl.compareDocumentPosition(toggleEl) & Node.DOCUMENT_POSITION_FOLLOWING)
  if (!statusBeforeToggle) return false
  const singleTextChild = (el) => el.children.length === 1 && el.children[0].tagName === 'SPAN'
  if (!singleTextChild(statusEl) || !singleTextChild(toggleEl)) return false
  return true
}

const slotsLayoutOk = (container, slots) => {
  if (!container || !Array.isArray(slots) || slots.length !== 3) return false
  if (container.style.flexDirection !== 'column' || container.style.width !== '100%') return false
  if (!slots.every((slot) => slot.style.width === '100%' && slot.style.flexDirection === 'column')) return false
  const with30 = [container, ...container.querySelectorAll('*')].some((el) => el.style.width === '30%')
  if (with30) return false
  return true
}

const openCheckoutForm = async () => {
  const { default: Checkout } = await import('../../src/pages-weapp/Checkout')
  render(<Checkout />)
  await waitFor(() => expect(screen.getByText('差额押金（减免）')).toBeTruthy(), { timeout: 20000 })
  fireEvent.click(screen.getByText('差额押金（减免）'))
  await waitFor(() => expect(screen.getByText('+ 新增担保人')).toBeTruthy(), { timeout: 20000 })
  fireEvent.click(screen.getByText('+ 新增担保人'))
  await waitFor(() => expect(screen.getByText('− 收起')).toBeTruthy(), { timeout: 20000 })
}

afterEach(() => {
  cleanup()
  delete window.__wxjs_environment
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})

describe('#3631 R1 weapp 担保人状态行与切换行独立 block 行', () => {
  it('R1 status row and toggle row are separate block rows with status above toggle', async () => {
    window.__wxjs_environment = 'miniprogram'
    window.history.replaceState({}, '', '/weapp-checkout?id=inst-1')
    vi.resetModules()

    const dialogMod = await import('../../src/platform')
    dialogMod.__envState.miniProgram = true
    vi.spyOn(dialogMod.dialog, 'alert').mockImplementation(async () => {})
    vi.spyOn(dialogMod.dialog, 'toast').mockImplementation(() => {})
    vi.spyOn(dialogMod.dialog, 'confirm').mockImplementation(async () => true)

    installFetchMock()
    window.localStorage.setItem('token', customerToken())
    window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))

    await openCheckoutForm()
    emit('R1_RENDER=1')

    const statusRow = screen.getByTestId('guarantor-selected-status')
    const toggleRow = screen.getByTestId('guarantor-toggle-row')

    const statusText = statusRow.textContent || ''
    const toggleText = (toggleRow.textContent || '').trim()
    expect(statusRow).toBeTruthy()
    expect(toggleRow).toBeTruthy()
    expect(statusText).toContain('已选 0/2（需至少 2 位担保人）')
    expect(toggleText).toBe('− 收起')

    const separateOk = rowLayoutOk(statusRow, toggleRow)
      && !statusRow.textContent.includes('收起')
      && !statusRow.textContent.includes('新增担保人')
      && !toggleRow.textContent.includes('已选')
    emit(`R1_STATUS_SEPARATE_ROW=${bit(separateOk)}`)
    expect(separateOk).toBe(true)

    const statusBeforeToggle = Boolean(statusRow.compareDocumentPosition(toggleRow) & Node.DOCUMENT_POSITION_FOLLOWING)
    emit(`R1_STATUS_ABOVE_TOGGLE=${bit(statusBeforeToggle)}`)
    expect(statusBeforeToggle).toBe(true)

    const spacingOk = statusRow.style.width === '100%'
      && toggleRow.style.width === '100%'
      && statusRow.style.marginBottom === '8px'
      && toggleRow.style.marginBottom === '8px'
    emit(`R1_ROWS_HAVE_SPACING=${bit(spacingOk)}`)
    expect(spacingOk).toBe(true)

    // Collapse form via toggle row and verify the row structure remains.
    fireEvent.click(toggleRow)
    await waitFor(() => expect(screen.getByText('+ 新增担保人')).toBeTruthy(), { timeout: 20000 })
    const statusAfter = screen.getByTestId('guarantor-selected-status')
    const toggleAfter = screen.getByTestId('guarantor-toggle-row')
    expect(statusAfter.textContent).toContain('已选 0/2（需至少 2 位担保人）')
    expect((toggleAfter.textContent || '').trim()).toBe('+ 新增担保人')
    expect(rowLayoutOk(statusAfter, toggleAfter)).toBe(true)

    // Negative: old DOM fragment (adjacent inline spans under one div) must fail the same predicate.
    const holder = document.createElement('div')
    holder.innerHTML = '<span>− 收起</span><span>已选 0/2（需至少 2 位担保人）</span>'
    const oldToggle = holder.children[0]
    const oldStatus = holder.children[1]
    const negativeRed = !rowLayoutOk(oldStatus, oldToggle)
    emit(`R1_NEGATIVE_RED=${bit(negativeRed)}`)
    expect(negativeRed).toBe(true)

    emit('R1_OK=1')
  })
})

describe('#3631 R2 weapp 担保人三上传槽纵向全宽布局', () => {
  it('R2 three photo slots stack vertically at full width and all are clickable', async () => {
    window.__wxjs_environment = 'miniprogram'
    window.history.replaceState({}, '', '/weapp-checkout?id=inst-1')
    
    const taro = (await import('@tarojs/taro')).default
    const dialogMod = await import('../../src/platform')
    dialogMod.__envState.miniProgram = true
    vi.spyOn(dialogMod.dialog, 'alert').mockImplementation(async () => {})
    vi.spyOn(dialogMod.dialog, 'toast').mockImplementation(() => {})
    vi.spyOn(dialogMod.dialog, 'confirm').mockImplementation(async () => true)

    const chooseQueue = ['/tmp/front.jpg', '/tmp/back.jpg', '/tmp/contract.jpg']
    const chooseImage = vi.spyOn(taro, 'chooseImage').mockImplementation(async () => {
      const next = chooseQueue.shift() || '/tmp/extra.jpg'
      return { tempFilePaths: [next] }
    })
    const uploadFile = vi.spyOn(taro, 'uploadFile').mockImplementation(async (opts = {}) => {
      const filePath = String(opts.filePath || '')
      const suffix = filePath.includes('front') ? 'front' : filePath.includes('back') ? 'back' : 'contract'
      return {
        statusCode: 200,
        data: JSON.stringify({ code: 20000, data: { url: `/uploads/media/3631-${suffix}.jpg` } }),
      }
    })

    const baseFetch = installFetchMock()
    vi.stubGlobal('fetch', vi.fn(async (input, init = {}) => {
      const url = String(input)
      const method = String(init.method || 'GET').toUpperCase()
      if (url.includes('/user/deposit-waiver/eligibility')) {
        return jsonResp({ code: 20000, data: { eligible: true, reasons: [], id_photo_other_verified: true } })
      }
      return baseFetch(input, init)
    }))

    window.localStorage.setItem('token', customerToken())
    window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))

    await openCheckoutForm()
    await waitFor(() => expect(screen.getByText('身份证正面*')).toBeTruthy(), { timeout: 20000 })
    await waitFor(() => expect(screen.getByText('身份证反面*')).toBeTruthy(), { timeout: 20000 })
    await waitFor(() => expect(screen.getByText('担保合同*')).toBeTruthy(), { timeout: 20000 })
    emit('R2_RENDER=1')

    const container = screen.getByTestId('guarantor-photo-slots')
    const slotFront = screen.getByTestId('guarantor-slot-front')
    const slotBack = screen.getByTestId('guarantor-slot-back')
    const slotContract = screen.getByTestId('guarantor-slot-contract')
    const slots = [slotFront, slotBack, slotContract]

    const containerColumn = container.style.flexDirection === 'column' && container.style.width === '100%'
    emit(`R2_SLOTS_CONTAINER_COLUMN=${bit(containerColumn)}`)
    expect(containerColumn).toBe(true)

    const fullWidth = slots.every((slot) => slot.style.width === '100%' && slot.style.flexDirection === 'column')
    emit(`R2_SLOTS_FULL_WIDTH=${bit(fullWidth)}`)
    expect(fullWidth).toBe(true)

    const no30 = ![container, ...container.querySelectorAll('*')].some((el) => el.style.width === '30%')
    emit(`R2_NO_30_PERCENT=${bit(no30)}`)
    expect(no30).toBe(true)

    const orderedIds = Array.from(container.querySelectorAll('[data-testid^="guarantor-slot-"]'))
      .map((el) => el.getAttribute('data-testid'))
    expect(orderedIds).toEqual(['guarantor-slot-front', 'guarantor-slot-back', 'guarantor-slot-contract'])
    expect(slotFront.textContent).toContain('身份证正面*')
    expect(slotFront.textContent).toContain('正面')
    expect(slotBack.textContent).toContain('身份证反面*')
    expect(slotBack.textContent).toContain('反面')
    expect(slotContract.textContent).toContain('担保合同*')
    expect(slotContract.textContent).toContain('担保合同')

    fireEvent.click(screen.getByText('正面'))
    await waitFor(() => expect(chooseImage).toHaveBeenCalledTimes(1), { timeout: 20000 })
    fireEvent.click(screen.getByText('反面'))
    await waitFor(() => expect(chooseImage).toHaveBeenCalledTimes(2), { timeout: 20000 })
    fireEvent.click(screen.getByText('担保合同'))
    await waitFor(() => expect(chooseImage).toHaveBeenCalledTimes(3), { timeout: 20000 })
    await waitFor(() => expect(uploadFile).toHaveBeenCalledTimes(3), { timeout: 5000 })
    const clickable = chooseImage.mock.calls.length === 3 && uploadFile.mock.calls.length === 3
    emit(`R2_SLOTS_CLICKABLE=${bit(clickable)}`)
    expect(clickable).toBe(true)

    // Negative: old DOM fragment (flex row container + three width 30% slots) must fail the same predicate.
    const oldContainer = document.createElement('div')
    oldContainer.style.display = 'flex'
    oldContainer.style.width = '100%'
    oldContainer.style.flexWrap = 'wrap'
    oldContainer.style.justifyContent = 'space-between'
    const oldSlots = [0, 1, 2].map(() => {
      const slot = document.createElement('div')
      slot.style.width = '30%'
      slot.style.display = 'flex'
      slot.style.flexDirection = 'column'
      oldContainer.appendChild(slot)
      return slot
    })
    const negativeRed = !slotsLayoutOk(oldContainer, oldSlots)
    emit(`R2_NEGATIVE_RED=${bit(negativeRed)}`)
    expect(negativeRed).toBe(true)

    emit('R2_OK=1')
  })
})
