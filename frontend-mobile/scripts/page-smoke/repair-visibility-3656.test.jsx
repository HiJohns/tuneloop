// #3656 Rev2 R6：移动端 `/my-repairs` 角色可见性真实渲染（vitest + @testing-library/react）。
// 输出合同 token（M3656_*，由 scripts/verify-3656.sh r6 提取）。
import { appendFileSync } from 'node:fs'
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, fireEvent, waitFor, cleanup, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'

import MyRepairs from '../../src/pages/MyRepairs'

const emit = (line) => {
  process.stdout.write(`${line}\n`)
  const target = typeof process !== 'undefined' && process.env ? process.env.VERIFY_TOKEN_FILE : ''
  if (target) {
    try { appendFileSync(target, `${line}\n`) } catch { /* evidence mirror is best-effort */ }
  }
}

const jsonResponse = (payload, status = 200) => ({
  ok: status < 400,
  status,
  headers: { get: () => 'application/json' },
  json: async () => payload,
  text: async () => JSON.stringify(payload),
  clone() { return this },
})

const makeJwt = (payload) => {
  const body = { exp: Math.floor(Date.now() / 1000) + 86400, ...payload }
  return `smoke.${btoa(JSON.stringify(body))}.signature`
}

const staffToken = () => makeJwt({ sub: 'staff-1', role: 'STAFF', fn_roles: ['site_member'], oid: 'site-1', tid: 'merchant-a' })
const techToken = () => makeJwt({ sub: 'tech-1', role: 'STAFF', fn_roles: ['repair_technician'], oid: 'merchant-a', tid: 'merchant-a' })
const combinedToken = () => makeJwt({
  sub: 'combo-1', role: 'STAFF', fn_roles: ['site_member', 'repair_technician', 'site_admin'], oid: 'site-1', tid: 'merchant-a',
})
const customerToken = () => makeJwt({ sub: 'cust-1', role: 'USER' })

let restoreFetch = null
let calls = []

const installStub = (handler) => {
  const original = globalThis.fetch
  calls = []
  globalThis.fetch = vi.fn(async (url, options = {}) => {
    const target = String(url)
    calls.push(target)
    return handler(target, options)
  })
  restoreFetch = () => { globalThis.fetch = original }
}

afterEach(() => {
  cleanup()
  if (restoreFetch) { restoreFetch(); restoreFetch = null }
})

function renderMyRepairs(path = '/my-repairs') {
  return render(
    <MemoryRouter initialEntries={[path]}>
      <Routes>
        <Route path="/my-repairs" element={<MyRepairs />} />
      </Routes>
    </MemoryRouter>,
  )
}

const serviceItem = {
  id: 'svc-3656',
  repair_code: 'RS3656',
  status: 'pending_quote',
  description: '换弦',
  created_at: '2026-12-19T01:00:00Z',
  user_name: '顾客',
  photos: [],
}

const workRow = (id, sn, status = 'pending_assessment') => ({
  id,
  instrument_sn: sn,
  instrument_type: '钢琴',
  brand: '雅马哈',
  model: 'U1',
  status,
  reporter_name: '顾客甲',
  created_at: '2026-12-19T01:00:00Z',
})

function installStaffStub({ serviceStatus = 200, serviceBody = null } = {}) {
  installStub((url) => {
    if (url.includes('/site-members/me')) {
      return jsonResponse({ code: 20000, data: { roles: ['site_member'], sites: [{ site_id: 'site-1', role: 'site_member', roles: ['site_member'] }] } })
    }
    if (url.includes('/repair-services')) {
      if (url.includes('scope=mine')) {
        return jsonResponse({ code: 20000, data: { list: [], total: 0 } })
      }
      if (serviceBody) return jsonResponse(serviceBody, serviceStatus)
      return jsonResponse({
        code: 20000,
        data: {
          list: [{
            id: 'svc-staff-1', repair_code: '4A4100', status: 'pending_quote',
            description: '琴键不起', user_name: '顾客甲', created_at: '2026-12-19T01:00:00Z',
          }],
          total: 1,
        },
      })
    }
    if (url.includes('/repair/mine')) return jsonResponse({ code: 20000, data: { list: [] } })
    if (url.includes('/repair/pending')) return jsonResponse({ code: 20000, data: { list: [] } })
    if (url.includes('/repair/acceptance')) return jsonResponse({ code: 20000, data: { list: [] } })
    if (url.includes('/repair-requests')) {
      return jsonResponse({ code: 20000, data: { list: [workRow('r-staff-1', 'S1')] } })
    }
    return jsonResponse({ code: 20000, data: { list: [], total: 0 } })
  })
}

describe('M3656 staff mobile repair visibility', () => {
  it('staff sees both tabs, work row and scope=site service row; 403 shows explicit error', async () => {
    window.localStorage.setItem('token', staffToken())
    installStaffStub()
    const view = renderMyRepairs('/my-repairs')
    await waitFor(() => expect(view.container.textContent).toContain('S1'), { timeout: 5000 })
    const text = view.container.textContent
    const bothTabs = text.includes('维修工单') && text.includes('维修服务')
    const workRowVisible = text.includes('S1')
    emit(`M3656_STAFF_BOTH_TABS=${bothTabs ? 1 : 0}`)
    emit(`M3656_STAFF_WORK_ROW=${workRowVisible ? 1 : 0}`)
    expect(bothTabs).toBe(true)
    expect(workRowVisible).toBe(true)

    fireEvent.click(screen.getByText('维修服务'))
    await waitFor(() => expect(view.container.textContent).toContain('4A4100'), { timeout: 5000 })
    const after = view.container.textContent
    const serviceRowVisible = after.includes('4A4100')
    const scopeSiteCalled = calls.some((u) => u.includes('/repair-services') && u.includes('scope=site'))
    emit(`M3656_STAFF_SERVICE_ROW=${serviceRowVisible ? 1 : 0}`)
    emit(`M3656_STAFF_SERVICE_SCOPE_SITE=${scopeSiteCalled ? 1 : 0}`)
    expect(serviceRowVisible).toBe(true)
    expect(scopeSiteCalled).toBe(true)
    cleanup()

    // 403 场景：显式错误文案，不显示误导性空态
    window.localStorage.setItem('token', staffToken())
    installStaffStub({ serviceStatus: 403, serviceBody: { code: 40305, message: '当前账号无权执行此操作' } })
    const errView = renderMyRepairs('/my-repairs')
    await waitFor(() => expect(errView.container.textContent).toContain('维修服务'), { timeout: 5000 })
    fireEvent.click(screen.getByText('维修服务'))
    await waitFor(() => {
      const t = errView.container.textContent
      expect(t.includes('当前账号无权执行此操作') || t.includes('加载维修服务单失败')).toBe(true)
    }, { timeout: 5000 })
    const errText = errView.container.textContent
    const errorVisible = (errText.includes('当前账号无权执行此操作') || errText.includes('加载维修服务单失败'))
      && !errText.includes('暂无维修服务单')
    emit(`M3656_STAFF_ERROR_VISIBLE=${errorVisible ? 1 : 0}`)
    expect(errorVisible).toBe(true)
  })
})

describe('M3656 pure technician mobile repair visibility', () => {
  it('defaults to service workbench, shows own+unclaimed work orders, never calls admin/merchant endpoints', async () => {
    window.localStorage.setItem('token', techToken())
    installStub((url) => {
      if (url.includes('/site-members/me')) {
        return jsonResponse({ code: 20000, data: { roles: ['repair_technician'], sites: [] } })
      }
      if (url.includes('/repair-services')) {
        if (url.includes('scope=mine') && url.includes('pending_quote')) {
          return jsonResponse({ code: 20000, data: { list: [serviceItem], total: 1 } })
        }
        return jsonResponse({ code: 20000, data: { list: [], total: 0 } })
      }
      if (url.includes('/repair/mine')) return jsonResponse({ code: 20000, data: { list: [] } })
      if (url.includes('/repair/pending')) return jsonResponse({ code: 20000, data: { list: [] } })
      if (url.includes('/repair-requests')) {
        return jsonResponse({
          code: 20000,
          data: { list: [workRow('r-own', 'W-OWN', 'repairing'), workRow('r-unclaimed', 'W-UNCLAIMED')] },
        })
      }
      return jsonResponse({ code: 20000, data: { list: [], total: 0 } })
    })
    const view = renderMyRepairs('/my-repairs')
    await waitFor(() => expect(view.container.textContent).toContain('RS3656'), { timeout: 5000 })
    const text = view.container.textContent
    const defaultService = text.includes('维修师工作台') && text.includes('待报价')
    const serviceMine = calls.some((u) => u.includes('/repair-services') && u.includes('scope=mine'))
    emit(`M3656_TECH_DEFAULT_SERVICE=${defaultService ? 1 : 0}`)
    emit(`M3656_TECH_SERVICE_MINE=${serviceMine ? 1 : 0}`)
    expect(defaultService).toBe(true)
    expect(serviceMine).toBe(true)

    fireEvent.click(screen.getByText('维修工单'))
    await waitFor(() => expect(view.container.textContent).toContain('W-OWN'), { timeout: 5000 })
    const workText = view.container.textContent
    const workOwnUnclaimed = workText.includes('W-OWN') && workText.includes('W-UNCLAIMED')
    const noAdminCall = !calls.some((u) => u.includes('/admin/repair-services') || u.includes('/merchant/repair-requests'))
    emit(`M3656_TECH_WORK_OWN_UNCLAIMED=${workOwnUnclaimed ? 1 : 0}`)
    emit(`M3656_TECH_NO_ADMIN_CALL=${noAdminCall ? 1 : 0}`)
    expect(workOwnUnclaimed).toBe(true)
    expect(noAdminCall).toBe(true)
  })
})

describe('M3656 combined 163 role mobile repair visibility', () => {
  it('site_member+site_admin+repair_technician shows both staff tabs, staff service list and tech workbench', async () => {
    window.localStorage.setItem('token', combinedToken())
    installStub((url) => {
      if (url.includes('/site-members/me')) {
        return jsonResponse({ code: 20000, data: { roles: ['site_member', 'repair_technician', 'site_admin'], sites: [{ site_id: 'site-1', role: 'site_member', roles: ['site_member'] }] } })
      }
      if (url.includes('/repair-services')) {
        if (url.includes('scope=site')) {
          return jsonResponse({
            code: 20000,
            data: { list: [{ id: 'svc-163', repair_code: '4A4100', status: 'pending_quote', description: '琴键不起', user_name: '顾客', created_at: '2026-12-19T01:00:00Z' }], total: 1 },
          })
        }
        if (url.includes('pending_quote')) {
          return jsonResponse({ code: 20000, data: { list: [serviceItem], total: 1 } })
        }
        return jsonResponse({ code: 20000, data: { list: [], total: 0 } })
      }
      if (url.includes('/repair/mine')) return jsonResponse({ code: 20000, data: { list: [] } })
      if (url.includes('/repair/pending')) return jsonResponse({ code: 20000, data: { list: [] } })
      if (url.includes('/repair/acceptance')) return jsonResponse({ code: 20000, data: { list: [] } })
      if (url.includes('/repair-requests')) {
        return jsonResponse({ code: 20000, data: { list: [workRow('r-163', 'S1')] } })
      }
      return jsonResponse({ code: 20000, data: { list: [], total: 0 } })
    })
    const view = renderMyRepairs('/my-repairs')
    await waitFor(() => expect(view.container.textContent).toContain('S1'), { timeout: 5000 })
    const text = view.container.textContent
    const bothTabs = text.includes('维修工单') && text.includes('维修服务')
    fireEvent.click(screen.getByText('维修服务'))
    await waitFor(() => expect(view.container.textContent).toContain('4A4100'), { timeout: 5000 })
    await waitFor(() => expect(view.container.textContent).toContain('维修师工作台'), { timeout: 5000 })
    const after = view.container.textContent
    const combinedBoth = bothTabs && after.includes('4A4100') && after.includes('维修师工作台')
    emit(`M3656_COMBINED_BOTH=${combinedBoth ? 1 : 0}`)
    expect(combinedBoth).toBe(true)
  })
})

describe('M3656 customer mobile repair view unaffected', () => {
  it('customer keeps service view, no internal staff tabs or endpoints', async () => {
    window.localStorage.setItem('token', customerToken())
    installStub((url) => {
      if (url.includes('/user/repair-services')) {
        return jsonResponse({
          code: 20000,
          data: { list: [{ id: 'u-1', repair_code: 'U100', status: 'pending_payment', description: '我的单', created_at: '2026-12-19T01:00:00Z' }], total: 1 },
        })
      }
      if (url.includes('/repair-requests')) {
        return jsonResponse({ code: 20000, data: { list: [workRow('hist-1', 'HIST')] } })
      }
      return jsonResponse({ code: 20000, data: { list: [], total: 0 } })
    })
    const view = renderMyRepairs('/my-repairs')
    await waitFor(() => expect(view.container.textContent).toContain('U100'), { timeout: 5000 })
    const text = view.container.textContent
    const internalTab = screen.queryByText('维修工单') !== null
    const noStaffCalls = !calls.some((u) => u.includes('/repair/mine') || u.includes('/repair/pending') || (u.includes('/repair-services') && u.includes('scope=')))
    const unaffected = text.includes('我的维修服务') && text.includes('U100') && !internalTab && noStaffCalls
      && !text.includes('服务单（本商户）') && !text.includes('维修师工作台')
    emit(`M3656_CUSTOMER_UNAFFECTED=${unaffected ? 1 : 0}`)
    expect(unaffected).toBe(true)
  })
})
