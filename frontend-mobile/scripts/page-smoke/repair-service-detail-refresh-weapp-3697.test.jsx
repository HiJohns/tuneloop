// #3697：维修服务详情页在 weapp 页面再次显示（onShow / Taro.useDidShow）后重新拉取详情，
// 接受报价后的旧「拒绝报价」消失并显示「去支付」；初次挂载仅 1 次 GET；
// 源码导入来源必须来自 platform（不得从 @tarojs/taro 命名导入 useDidShow）。
//
// 形态：mock ../../src/platform 取 index.weapp（env.isMiniProgram=true），
// 再次显示由 taro-stub 的 Taro.__fireDidShow() 驱动（#2993 注册表）；请求走 Taro.request stub。
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, cleanup, waitFor, screen, act } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import fs from 'node:fs'
import path from 'node:path'
import Taro from '@tarojs/taro'
import RepairServiceDetail from '../../src/pages/RepairServiceDetail'
import { customerToken } from './mock-platform'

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

const REPAIR_ID = 'repair-3697-weapp'

const setToken = () => {
  window.localStorage.setItem('token', customerToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

const buildDetail = (repair) => ({
  repair,
  logistics_fees: [],
  timeline: [],
  payments: { made_cents: 0, pending_shortfall_cents: 0, refund_cents: 0, records: [] },
})

const baseRepair = () => ({
  id: REPAIR_ID,
  repair_code: 'R3697W',
  description: '钢琴维修',
  status: 'pending_payment',
  quote_status: 'pending',
  quote_repair_cents: 20000,
  quote_material_cents: 0,
  quote_logistics_cents: 8000,
})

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
  const state = { repair: baseRepair(), gets: 0 }
  vi.spyOn(Taro, 'request').mockImplementation((opts = {}) => {
    const url = String(opts.url || '')
    if (url.includes(`/user/repair-services/${REPAIR_ID}`)) {
      state.gets += 1
      opts.success?.({
        statusCode: 200,
        data: { code: 20000, data: buildDetail(state.repair), message: 'success' },
        header: { 'content-type': 'application/json' },
      })
      return Promise.resolve({})
    }
    opts.success?.({
      statusCode: 200,
      data: { code: 20000, data: { list: [] }, message: 'success' },
      header: { 'content-type': 'application/json' },
    })
    return Promise.resolve({})
  })
  return state
}

afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
  vi.unstubAllGlobals()
})

describe('#3697 weapp 详情页 onShow 刷新与导入来源', () => {
  it('Taro.__fireDidShow 后重新 GET 并切换为已接受待支付（旧拒绝报价消失）', async () => {
    setToken()
    const state = installTaroRequest()
    renderDetail()

    await screen.findByText('拒绝报价', {}, { timeout: 5000 })
    await waitFor(() => { expect(state.gets).toBe(1) }, { timeout: 5000 })
    const mountOnce = state.gets === 1
    emit(`WEAPP_MOUNT_GET_ONCE=${bit(mountOnce)}`)
    expect(mountOnce).toBe(true)

    state.repair = { ...state.repair, quote_status: 'accepted' }
    await act(async () => {
      Taro.__fireDidShow()
      await new Promise((resolve) => { setTimeout(resolve, 30) })
    })
    await waitFor(() => { expect(state.gets).toBeGreaterThanOrEqual(2) }, { timeout: 5000 })
    await waitFor(() => {
      expect(screen.queryByText('拒绝报价')).toBeNull()
      expect(screen.queryByText(/去支付/)).toBeTruthy()
    }, { timeout: 5000 })

    const bodyText = document.body.textContent || ''
    const refreshed = state.gets >= 2 && screen.queryByText('拒绝报价') === null
    const acceptedPay = !!screen.queryByText(/去支付/) && bodyText.includes('待支付')
    emit(`WEAPP_DIDSHOW_REFRESH=${bit(refreshed)}`)
    emit(`WEAPP_STALE_REJECT_GONE=${bit(screen.queryByText('拒绝报价') === null)}`)
    emit(`WEAPP_ACCEPTED_PAY_VISIBLE=${bit(acceptedPay)}`)
    expect(refreshed).toBe(true)
    expect(acceptedPay).toBe(true)
  })

  it('源码导入来源：platform 导入 useDidShow，@tarojs/taro 不导入 useDidShow', () => {
    const sourcePath = path.resolve(process.cwd(), 'src/pages/RepairServiceDetail.jsx')
    const lines = fs.readFileSync(sourcePath, 'utf8').split('\n')
    const platformImportLine = lines.find((line) => /from\s+['"]\.\.\/platform['"]/.test(line)) || ''
    const taroImportLine = lines.find((line) => /from\s+['"]@tarojs\/taro['"]/.test(line)) || ''
    const platformHasDidShow = /useDidShow/.test(platformImportLine)
    const taroHasDidShow = /useDidShow/.test(taroImportLine)
    emit(`PLATFORM_IMPORT_USE_DIDSHOW=${bit(platformHasDidShow)}`)
    emit(`TARO_IMPORT_NO_DIDSHOW=${bit(!taroHasDidShow)}`)
    expect(platformHasDidShow, 'platform 导入行必须包含 useDidShow').toBe(true)
    expect(taroHasDidShow, '@tarojs/taro 导入行不得包含 useDidShow').toBe(false)
  })
})
