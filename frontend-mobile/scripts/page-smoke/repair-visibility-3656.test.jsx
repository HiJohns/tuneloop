// #3656 Rev3 R6：移动端 `/my-repairs` 按 repair_access 角色矩阵真实渲染（vitest + @testing-library/react）。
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

const merchantStaffToken = () => makeJwt({ sub: 'ms-1', role: 'STAFF', fn_roles: ['merchant_staff'], oid: 'merchant-a', tid: 'merchant-a' })
const siteMemberToken = () => makeJwt({ sub: 'site-1', role: 'STAFF', fn_roles: ['site_member'], oid: 'site-1', tid: 'merchant-a' })
const techToken = () => makeJwt({ sub: 'tech-1', role: 'STAFF', fn_roles: ['repair_technician'], oid: 'merchant-a', tid: 'merchant-a' })
const combinedToken = () => makeJwt({ sub: 'combo-1', role: 'STAFF', fn_roles: ['merchant_admin', 'repair_technician'], oid: 'merchant-a', tid: 'merchant-a' })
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

const serviceRow = (id, code) => ({
  id,
  repair_code: code,
  status: 'pending_quote',
  description: '琴键不起',
  user_name: '顾客甲',
  created_at: '2026-12-19T01:00:00Z',
})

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

const merchantStaffAccess = {
  context: 'merchant', roles: ['merchant_staff'], tabs: ['service', 'warranty'], default_tab: 'service',
  work_scopes: ['all', 'unassigned'], default_work_scope: 'all',
  service_scopes: ['all'], default_service_scope: 'all', can_claim: false,
}
const siteAccess = {
  context: 'site', roles: ['site_member'], tabs: ['warranty'], default_tab: 'warranty',
  work_scopes: ['all', 'mine'], default_work_scope: 'all',
  service_scopes: [], default_service_scope: '', can_claim: false,
}
const techAccess = {
  context: 'merchant', roles: ['repair_technician'], tabs: ['service', 'warranty'], default_tab: 'service',
  work_scopes: ['mine', 'unassigned'], default_work_scope: 'mine',
  service_scopes: ['mine'], default_service_scope: 'mine', can_claim: true,
}
const combinedAccess = {
  context: 'merchant', roles: ['merchant_admin', 'repair_technician'], tabs: ['service', 'warranty'], default_tab: 'service',
  work_scopes: ['all', 'mine', 'unassigned'], default_work_scope: 'all',
  service_scopes: ['all', 'mine'], default_service_scope: 'all', can_claim: true,
}

const emptyLegacy = (url) => {
  if (url.includes('/repair/mine')) return jsonResponse({ code: 20000, data: { list: [] } })
  if (url.includes('/repair/pending')) return jsonResponse({ code: 20000, data: { list: [] } })
  if (url.includes('/repair/acceptance')) return jsonResponse({ code: 20000, data: { list: [] } })
  return null
}

describe('M3656 Rev3 mobile role matrix', () => {
  it('merchant staff defaults to service tab (scope=all list) and work defaults scope=all', async () => {
    window.localStorage.setItem('token', merchantStaffToken())
    installStub((url) => {
      const legacy = emptyLegacy(url)
      if (legacy) return legacy
      if (url.includes('/site-members/me')) {
        return jsonResponse({ code: 20000, data: { roles: ['merchant_staff'], sites: [], repair_access: merchantStaffAccess } })
      }
      if (url.includes('/admin/repair-services')) {
        return jsonResponse({ code: 20000, data: { list: [serviceRow('svc-ms-1', '4A4100')], total: 1 } })
      }
      if (url.includes('/repair-requests')) {
        if (url.includes('scope=all')) {
          return jsonResponse({ code: 20000, data: { list: [workRow('r-ms-1', 'MS-WORK')] } })
        }
        return jsonResponse({ code: 20000, data: { list: [] } })
      }
      return jsonResponse({ code: 20000, data: { list: [], total: 0 } })
    })
    const view = renderMyRepairs('/my-repairs')
    await waitFor(() => expect(view.container.textContent).toContain('4A4100'), { timeout: 5000 })
    const defaultService = view.container.textContent.includes('4A4100') && !view.container.textContent.includes('扫码查找乐器')
    const workScopeAll = calls.some((u) => u.includes('/repair-requests') && u.includes('scope=all'))
    const adminAll = calls.some((u) => u.includes('/admin/repair-services') && u.includes('scope=all') && u.includes('page_size=25'))
    emit(`M3656_MERCHANT_STAFF_SERVICE_DEFAULT=${defaultService ? 1 : 0}`)
    emit(`M3656_MERCHANT_STAFF_WORK_SCOPE_ALL=${workScopeAll && adminAll ? 1 : 0}`)
    expect(defaultService).toBe(true)
    expect(workScopeAll).toBe(true)
    expect(adminAll).toBe(true)

    fireEvent.click(screen.getByText('维修工单'))
    await waitFor(() => expect(view.container.textContent).toContain('MS-WORK'), { timeout: 5000 })
  })

  it('site staff only sees warranty tab/block, never calls service endpoints', async () => {
    window.localStorage.setItem('token', siteMemberToken())
    installStub((url) => {
      const legacy = emptyLegacy(url)
      if (legacy) return legacy
      if (url.includes('/site-members/me')) {
        // 163 混合形态：顶层 roles 旧并集仍含 repair_technician，但 repair_access 是网点上下文。
        return jsonResponse({ code: 20000, data: { roles: ['repair_technician', 'site_member'], sites: [{ site_id: 'site-1', role: 'site_member', roles: ['site_member'] }], repair_access: siteAccess } })
      }
      if (url.includes('/admin/repair-services') || url.includes('/repair-services')) {
        return jsonResponse({ code: 20000, data: { list: [serviceRow('svc-site', 'SITE-SVC')], total: 1 } })
      }
      if (url.includes('/repair-requests')) {
        return jsonResponse({ code: 20000, data: { list: [workRow('r-site-1', 'SITE-WORK')] } })
      }
      return jsonResponse({ code: 20000, data: { list: [], total: 0 } })
    })
    // 显式 ?tab=service 在网点上下文（tabs=['warranty']）必须回退维修工单，不得渲染服务视图。
    const view = renderMyRepairs('/my-repairs?tab=service')
    await waitFor(() => expect(view.container.textContent).toContain('SITE-WORK'), { timeout: 5000 })
    const text = view.container.textContent
    const siteBlockVisible = text.includes('维修工单（本网点全部）')
      && text.includes('扫码收货') && text.includes('待验收乐器')
      && !text.includes('维修师工作台') && !text.includes('服务单（本商户）')
    const explicitFallback = text.includes('SITE-WORK') && screen.queryByText('维修服务') === null && !text.includes('SITE-SVC')
    const onlyWork = explicitFallback && siteBlockVisible
    const noServiceCall = !calls.some((u) => u.includes('/repair-services') || u.includes('/admin/repair-services'))
    emit(`M3656_SITE_ONLY_WORK=${onlyWork ? 1 : 0}`)
    emit(`M3656_SITE_NO_SERVICE_CALL=${noServiceCall ? 1 : 0}`)
    expect(onlyWork).toBe(true)
    expect(noServiceCall).toBe(true)
  })

  it('pure technician defaults service mine, work loads mine + unassigned', async () => {
    window.localStorage.setItem('token', techToken())
    installStub((url) => {
      const legacy = emptyLegacy(url)
      if (legacy) return legacy
      if (url.includes('/site-members/me')) {
        return jsonResponse({ code: 20000, data: { roles: ['repair_technician'], sites: [], repair_access: techAccess } })
      }
      if (url.includes('/repair-services')) {
        const list = url.includes('status=pending_quote') ? [serviceItem] : []
        return jsonResponse({ code: 20000, data: { list, total: list.length } })
      }
      if (url.includes('/admin/repair-services')) {
        return jsonResponse({ code: 20000, data: { list: [], total: 0 } })
      }
      if (url.includes('/repair-requests')) {
        if (url.includes('scope=mine')) {
          return jsonResponse({ code: 20000, data: { list: [workRow('r-own', 'TECH-OWN', 'repairing')] } })
        }
        if (url.includes('scope=unassigned')) {
          return jsonResponse({ code: 20000, data: { list: [workRow('r-unclaimed', 'TECH-UNCLAIMED')] } })
        }
        return jsonResponse({ code: 20000, data: { list: [] } })
      }
      return jsonResponse({ code: 20000, data: { list: [], total: 0 } })
    })
    const view = renderMyRepairs('/my-repairs')
    await waitFor(() => expect(view.container.textContent).toContain('RS3656'), { timeout: 5000 })
    const serviceMine = calls.some((u) => u.includes('/repair-services') && u.includes('scope=mine'))
    const noAdminCall = !calls.some((u) => u.includes('/admin/repair-services') || u.includes('/merchant/repair-requests'))
    emit(`M3656_TECH_SERVICE_MINE=${serviceMine ? 1 : 0}`)
    expect(serviceMine).toBe(true)
    expect(noAdminCall).toBe(true)

    fireEvent.click(screen.getByText('维修工单'))
    await waitFor(() => expect(view.container.textContent).toContain('TECH-OWN'), { timeout: 5000 })
    await waitFor(() => expect(view.container.textContent).toContain('TECH-UNCLAIMED'), { timeout: 5000 })
    const workText = view.container.textContent
    const mineCall = calls.some((u) => u.includes('/repair-requests') && u.includes('scope=mine'))
    const unassignedCall = calls.some((u) => u.includes('/repair-requests') && u.includes('scope=unassigned'))
    const workOK = workText.includes('TECH-OWN') && workText.includes('TECH-UNCLAIMED') && mineCall && unassignedCall
    emit(`M3656_TECH_WORK_MINE_AND_UNASSIGNED=${workOK ? 1 : 0}`)
    expect(workOK).toBe(true)
  })

  it('mixed legacy roles do not amplify pure merchant technician repair_access', async () => {
    window.localStorage.setItem('token', techToken())
    installStub((url) => {
      const legacy = emptyLegacy(url)
      if (legacy) return legacy
      if (url.includes('/site-members/me')) {
        // 163 商户上下文混合形态：顶层 roles 旧并集仍含西铁营 site_member/site_admin。
        return jsonResponse({
          code: 20000,
          data: {
            roles: ['repair_technician', 'site_admin', 'site_member', 'merchant_staff'],
            sites: [{ site_id: 'site-1', role: 'site_admin', roles: ['site_admin'] }],
            repair_access: techAccess,
          },
        })
      }
      if (url.includes('/repair-services')) {
        const list = url.includes('status=pending_quote') ? [serviceItem] : []
        return jsonResponse({ code: 20000, data: { list, total: list.length } })
      }
      if (url.includes('/admin/repair-services')) {
        return jsonResponse({ code: 20000, data: { list: [], total: 0 } })
      }
      if (url.includes('/repair-requests')) {
        if (url.includes('scope=mine')) {
          return jsonResponse({ code: 20000, data: { list: [workRow('r-mix-own', 'MIX-OWN')] } })
        }
        if (url.includes('scope=unassigned')) {
          return jsonResponse({ code: 20000, data: { list: [workRow('r-mix-unassigned', 'MIX-UNASSIGNED')] } })
        }
        return jsonResponse({ code: 20000, data: { list: [] } })
      }
      return jsonResponse({ code: 20000, data: { list: [], total: 0 } })
    })
    const view = renderMyRepairs('/my-repairs')
    await waitFor(() => expect(view.container.textContent).toContain('维修师工作台'), { timeout: 5000 })
    const serviceText = view.container.textContent
    const defaultPureTech = serviceText.includes('维修师工作台')
      && !serviceText.includes('扫码收货')
      && !serviceText.includes('待验收乐器')
      && !serviceText.includes('维修工单（本网点全部）')
    const noSiteCalls = !calls.some((u) => u.includes('/repair/acceptance'))
      && !calls.some((u) => u.includes('/admin/repair-services'))
    emit(`M3656_MIXED_ROLES_PURE_TECH=${defaultPureTech && noSiteCalls ? 1 : 0}`)
    expect(defaultPureTech).toBe(true)
    expect(noSiteCalls).toBe(true)

    fireEvent.click(screen.getByText('维修工单'))
    await waitFor(() => expect(view.container.textContent).toContain('MIX-OWN'), { timeout: 5000 })
    await waitFor(() => expect(view.container.textContent).toContain('MIX-UNASSIGNED'), { timeout: 5000 })
    const workText = view.container.textContent
    const workMine = calls.some((u) => u.includes('/repair-requests') && u.includes('scope=mine'))
    const workUnassigned = calls.some((u) => u.includes('/repair-requests') && u.includes('scope=unassigned'))
    const pureTechBlockOnly = workText.includes('维修工单（本人/未认领）')
      && !workText.includes('维修工单（本网点全部）')
      && !workText.includes('维修工单（本商户）')
      && !workText.includes('扫码收货')
      && !workText.includes('待验收乐器')
      && !calls.some((u) => u.includes('/repair/acceptance'))
    emit(`M3656_MIXED_ROLES_WORK_BLOCK=${pureTechBlockOnly && workMine && workUnassigned ? 1 : 0}`)
    expect(pureTechBlockOnly).toBe(true)
    expect(workMine).toBe(true)
    expect(workUnassigned).toBe(true)
  })

  it('combined identity shows merchant service all list and tech workbench', async () => {
    window.localStorage.setItem('token', combinedToken())
    installStub((url) => {
      const legacy = emptyLegacy(url)
      if (legacy) return legacy
      if (url.includes('/site-members/me')) {
        return jsonResponse({ code: 20000, data: { roles: ['merchant_admin', 'repair_technician'], sites: [], repair_access: combinedAccess } })
      }
      if (url.includes('/admin/repair-services')) {
        return jsonResponse({ code: 20000, data: { list: [serviceRow('svc-comb', 'COMBO-SVC')], total: 1 } })
      }
      if (url.includes('/repair-services')) {
        const list = url.includes('status=pending_quote') ? [serviceItem] : []
        return jsonResponse({ code: 20000, data: { list, total: list.length } })
      }
      if (url.includes('/repair-requests')) {
        return jsonResponse({ code: 20000, data: { list: [workRow('r-comb', 'COMBO-WORK')] } })
      }
      return jsonResponse({ code: 20000, data: { list: [], total: 0 } })
    })
    const view = renderMyRepairs('/my-repairs')
    await waitFor(() => expect(view.container.textContent).toContain('COMBO-SVC'), { timeout: 5000 })
    await waitFor(() => expect(view.container.textContent).toContain('维修师工作台'), { timeout: 5000 })
    const serviceAll = calls.some((u) => u.includes('/admin/repair-services') && u.includes('scope=all'))
    const combined = view.container.textContent.includes('COMBO-SVC') && view.container.textContent.includes('维修师工作台') && serviceAll
    emit(`M3656_COMBINED_SERVICE_ALL=${combined ? 1 : 0}`)
    expect(combined).toBe(true)
  })

  it('403 service response shows explicit Chinese error and is not silent empty', async () => {
    window.localStorage.setItem('token', merchantStaffToken())
    installStub((url) => {
      const legacy = emptyLegacy(url)
      if (legacy) return legacy
      if (url.includes('/site-members/me')) {
        return jsonResponse({ code: 20000, data: { roles: ['merchant_staff'], sites: [], repair_access: merchantStaffAccess } })
      }
      if (url.includes('/admin/repair-services')) {
        return jsonResponse({ code: 40305, message: '当前账号无权执行此操作' }, 403)
      }
      if (url.includes('/repair-requests')) return jsonResponse({ code: 20000, data: { list: [] } })
      return jsonResponse({ code: 20000, data: { list: [], total: 0 } })
    })
    const view = renderMyRepairs('/my-repairs')
    await waitFor(() => {
      const t = view.container.textContent
      expect(t.includes('当前账号无权执行此操作') || t.includes('加载维修服务单失败')).toBe(true)
    }, { timeout: 5000 })
    const text = view.container.textContent
    const explicitError = (text.includes('当前账号无权执行此操作') || text.includes('加载维修服务单失败')) && !text.includes('暂无维修服务单')
    emit(`M3656_SCOPE_403_EXPLICIT_ERROR=${explicitError ? 1 : 0}`)
    expect(explicitError).toBe(true)
  })
})

describe('M3656 customer mobile repair view unchanged', () => {
  it('customer keeps service view, no staff tabs or internal list calls', async () => {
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
    const noStaffCalls = !calls.some((u) => u.includes('/repair/mine') || u.includes('/repair/pending')
      || u.includes('/admin/repair-services') || (u.includes('/repair-services') && u.includes('scope=')))
    const unaffected = text.includes('我的维修服务') && text.includes('U100') && !internalTab && noStaffCalls
      && !text.includes('服务单（本商户）') && !text.includes('维修师工作台')
    emit(`M3656_CUSTOMER_UNCHANGED=${unaffected ? 1 : 0}`)
    expect(unaffected).toBe(true)
  })
})
