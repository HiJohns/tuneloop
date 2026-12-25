// #3721：weapp 维修服务详情 onShow 采用后台静默刷新，不置整页 loading、不卸载加价表单；
// 刷新在途禁用陈旧拒绝报价，刷新 accepted 后旧按钮消失、去支付可见。
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, cleanup, fireEvent, waitFor, screen, act } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import Taro from '@tarojs/taro'
import RepairServiceDetail from '../../src/pages/RepairServiceDetail'
import { customerToken, makeToken } from './mock-platform'

vi.mock('../../src/platform', async () => {
  const actual = await import('../../src/platform/index.weapp')
  return {
    ...actual,
    dialog: {
      ...actual.dialog,
      alert: vi.fn().mockResolvedValue(undefined),
      toast: vi.fn(),
    },
  }
})

const emit = (token) => process.stdout.write(`${token}\n`)
const bit = (v) => (v ? '1' : '0')

const REPAIR_ID = 'repair-3721-weapp'

const setToken = (token) => {
  window.localStorage.setItem('token', token)
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const buildDetail = (repair) => ({
  repair,
  logistics_fees: [],
  timeline: [],
  payments: { made_cents: 0, pending_shortfall_cents: 0, refund_cents: 0, records: [] },
})

const baseRepair = (repair) => ({
  id: REPAIR_ID,
  repair_code: 'R3721W',
  description: '钢琴维修',
  status: 'repairing',
  quote_status: 'pending',
  quote_repair_cents: 20000,
  quote_material_cents: 0,
  quote_logistics_cents: 5000,
  ...repair,
})

const reactProps = (el) => {
  const key = Object.keys(el).find(k => k.startsWith('__reactProps$'))
  return key ? el[key] : null
}

const taroInput = async (el, value) => {
  await act(async () => {
    reactProps(el).onInput({ detail: { value }, target: { value } })
  })
}

const renderDetail = () => {
  window.history.replaceState({}, '', `/repair-service-detail?order_id=${REPAIR_ID}`)
  return render(
    <MemoryRouter initialEntries={[`/repair-service-detail?order_id=${REPAIR_ID}`]}>
      <Routes>
        <Route path="/repair-service-detail" element={<RepairServiceDetail />} />
      </Routes>
    </MemoryRouter>
  )
}

const installTaroRequest = () => {
  const state = {
    repair: baseRepair({}),
    gets: 0,
    deferNextGet: false,
    resolveDeferred: null,
  }
  const answer = (opts) => {
    opts.success?.({
      statusCode: 200,
      data: { code: 20000, data: buildDetail(state.repair), message: 'success' },
      header: { 'content-type': 'application/json' },
    })
  }
  vi.spyOn(Taro, 'request').mockImplementation((opts = {}) => {
    const url = String(opts.url || '')
    if (url.includes(`/user/repair-services/${REPAIR_ID}`)) {
      state.gets += 1
      if (state.deferNextGet) {
        state.resolveDeferred = () => answer(opts)
        return Promise.resolve({})
      }
      answer(opts)
      return Promise.resolve({})
    }
    answer(opts)
    return Promise.resolve({})
  })
  return state
}

afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})

describe('#3721 weapp 详情页 onShow 静默刷新与表单保留', () => {
  it('onShow 加价表单保留、无整页 loading、静默刷新', async () => {
    setToken(makeToken())
    const state = installTaroRequest()
    renderDetail()

    await screen.findByText('发起加价', {}, { timeout: 5000 })
    await waitFor(() => { expect(state.gets).toBe(1) }, { timeout: 5000 })
    emit(`WEAPP_MOUNT_GET_ONCE=${bit(state.gets === 1)}`)
    expect(state.gets).toBe(1)

    fireEvent.click(screen.getByText('发起加价'))
    await screen.findByText('可选增项', {}, { timeout: 5000 })
    fireEvent.click(screen.getByText('可选增项'))
    await taroInput(screen.getByPlaceholderText('请说明加价理由/费用依据'), '更换琴桥')
    await taroInput(screen.getByPlaceholderText('全量，如 250'), '250')
    await taroInput(screen.getByPlaceholderText('全量，如 30'), '30')

    state.deferNextGet = true
    await act(async () => {
      Taro.__fireDidShow()
      await new Promise((resolve) => { setTimeout(resolve, 30) })
    })
    await waitFor(() => { expect(state.gets).toBe(2) }, { timeout: 5000 })

    const noLoadingInFlight = screen.queryByText('加载中...') === null
    const formInFlight = screen.getByPlaceholderText('请说明加价理由/费用依据').value === '更换琴桥' &&
      screen.getByPlaceholderText('全量，如 250').value === '250' &&
      screen.getByPlaceholderText('全量，如 30').value === '30'
    emit(`WEAPP_NO_LOADING_ON_RESHOW=${bit(noLoadingInFlight)}`)
    expect(noLoadingInFlight).toBe(true)
    expect(formInFlight).toBe(true)

    state.deferNextGet = false
    state.repair = { ...state.repair, description: '钢琴维修-已刷新' }
    await act(async () => {
      state.resolveDeferred()
      await new Promise((resolve) => { setTimeout(resolve, 30) })
    })
    await screen.findByText('钢琴维修-已刷新', {}, { timeout: 5000 })

    const noLoadingAfter = screen.queryByText('加载中...') === null
    const formAfter = screen.getByPlaceholderText('请说明加价理由/费用依据').value === '更换琴桥' &&
      screen.getByPlaceholderText('全量，如 250').value === '250' &&
      screen.getByPlaceholderText('全量，如 30').value === '30'
    emit(`WEAPP_FORM_PRESERVED=${bit(noLoadingAfter && formAfter && formInFlight)}`)
    emit(`WEAPP_RESHOW_GET_COUNT=${state.gets}`)
    expect(noLoadingAfter).toBe(true)
    expect(formAfter).toBe(true)
    expect(state.gets).toBe(2)
  })

  it('onShow 在途禁用陈旧拒绝报价，刷新 accepted 后旧按钮消失、去支付可见', async () => {
    setToken(customerToken())
    const state = installTaroRequest()
    state.repair = baseRepair({ status: 'pending_payment', quote_status: 'pending' })
    renderDetail()

    await screen.findByText('拒绝报价', {}, { timeout: 5000 })
    await waitFor(() => { expect(state.gets).toBe(1) }, { timeout: 5000 })

    state.deferNextGet = true
    await act(async () => {
      Taro.__fireDidShow()
      await new Promise((resolve) => { setTimeout(resolve, 30) })
    })
    await waitFor(() => { expect(state.gets).toBe(2) }, { timeout: 5000 })

    const noLoading = screen.queryByText('加载中...') === null
    const rejectBtn = screen.getByText('拒绝报价')
    const disabledInFlight = rejectBtn.disabled === true
    fireEvent.click(rejectBtn)
    await new Promise((resolve) => { setTimeout(resolve, 10) })
    const overlayNotOpened = screen.queryByText('请选择拒绝原因') === null
    emit(`WEAPP_STALE_REJECT_DISABLED=${bit(noLoading && disabledInFlight && overlayNotOpened)}`)
    expect(noLoading).toBe(true)
    expect(disabledInFlight).toBe(true)
    expect(overlayNotOpened).toBe(true)

    state.deferNextGet = false
    state.repair = { ...state.repair, quote_status: 'accepted' }
    await act(async () => {
      state.resolveDeferred()
      await new Promise((resolve) => { setTimeout(resolve, 30) })
    })
    await waitFor(() => {
      expect(screen.queryByText('拒绝报价')).toBeNull()
      expect(screen.queryByText(/去支付/)).toBeTruthy()
    }, { timeout: 5000 })
    emit(`WEAPP_STALE_REJECT_GONE=${bit(screen.queryByText('拒绝报价') === null)}`)
    emit(`WEAPP_ACCEPTED_PAY_VISIBLE=${bit(!!screen.queryByText(/去支付/))}`)
    expect(screen.queryByText('拒绝报价')).toBeNull()
    expect(screen.queryByText(/去支付/)).toBeTruthy()
  })
})
