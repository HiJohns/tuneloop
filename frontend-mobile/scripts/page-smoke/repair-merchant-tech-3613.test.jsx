// #3613：商户级技师（无 site_members 行）在维修工单详情可见报价/记录表单，
// 以及纯维修师进入 /my-repairs（无 tab 参数）默认落「维修服务」Tab 工作台。
//
// 机器可判定 token 逐条对齐计划 `## Evidence Contract` R2/R3 行：
//   RQ3613        : RQ_MERCHANT_TECH_ADD_QUOTE / RQ_MERCHANT_TECH_FORM_OPENS /
//                   RQ_MERCHANT_TECH_QUOTE_LIST / RQ_MERCHANT_TECH_RECORD_FORM /
//                   RQ_SITE_MEMBER_NO_QUOTE / RQ_NON_MERCHANT_FN_NO_QUOTE / RQ_CUSTOMER_NO_QUOTE
//   MYREPAIRS3613 : MYREPAIRS_TECH_DEFAULT_SERVICE / MYREPAIRS_TECH_PENDING_CARD /
//                   MYREPAIRS_TECH_QUOTE_FORM_OPENS / MYREPAIRS_STAFF_DEFAULT_LEGACY /
//                   MYREPAIRS_EXPLICIT_TAB_RESPECTED
import { appendFileSync } from 'node:fs'
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, fireEvent, waitFor, cleanup, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'

import RepairRequestDetail from '../../src/pages/RepairRequestDetail'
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

const merchantTechToken = () => makeJwt({
  sub: 'tech-1', role: 'STAFF', fn_roles: ['repair_technician'], oid: 'merchant-a', tid: 'merchant-a',
})
const siteMemberToken = () => makeJwt({ sub: 'staff-1', role: 'STAFF', oid: 'site-1', tid: 'merchant-a' })
const nonMerchantFnTechToken = () => makeJwt({
  sub: 'tech-2', role: 'STAFF', fn_roles: ['repair_technician'], oid: 'site-1', tid: 'merchant-a',
})
const customerToken = () => makeJwt({ sub: 'cust-1', role: 'USER' })

let restoreFetch = null

const installStub = (handler) => {
  const original = globalThis.fetch
  globalThis.fetch = vi.fn(async (url, options = {}) => handler(String(url), options))
  restoreFetch = () => { globalThis.fetch = original }
}

beforeEach(() => {
  window.localStorage.setItem('token', merchantTechToken())
})

afterEach(() => {
  cleanup()
  if (restoreFetch) { restoreFetch(); restoreFetch = null }
})

const repairRequestData = {
  id: 'rq-1',
  status: 'pending_assessment',
  site_id: 'site-1',
  tenant_id: 'merchant-a',
  merchant_type: 'full',
  user_id: 'cust-user-1',
  description: '琴键异响',
  photos: '[]',
  created_at: '2026-11-01T10:00:00Z',
}

const quoteItem = {
  id: 'q-1',
  quote_no: 'Q3613',
  status: 'pending',
  material_fee: 100,
  service_fee: 200,
  logistics_fee: 0,
  duration: '1天',
  comment: 'ok',
}

function renderRepairRequestDetail() {
  return render(
    <MemoryRouter initialEntries={['/repair-request?request_id=rq-1']}>
      <Routes>
        <Route path="/repair-request" element={<RepairRequestDetail />} />
      </Routes>
    </MemoryRouter>,
  )
}

function accessForRoles(roles = []) {
  const hasTech = roles.includes('repair_technician')
  const hasSite = roles.some((r) => ['site_admin', 'site_member'].includes(r))
  const hasMerchantStaff = roles.some((r) => ['merchant_admin', 'merchant_staff'].includes(r))
  if (hasSite && !hasTech) {
    return {
      context: 'site', roles, tabs: ['warranty'], default_tab: 'warranty',
      work_scopes: ['all', 'mine'], default_work_scope: 'all',
      service_scopes: [], default_service_scope: '', can_claim: false,
    }
  }
  if (hasTech && !hasMerchantStaff) {
    return {
      context: 'merchant', roles, tabs: ['service', 'warranty'], default_tab: 'service',
      work_scopes: ['mine', 'unassigned'], default_work_scope: 'mine',
      service_scopes: ['mine'], default_service_scope: 'mine', can_claim: true,
    }
  }
  return {
    context: 'merchant', roles, tabs: ['service', 'warranty'], default_tab: 'service',
    work_scopes: ['all', 'mine', 'unassigned'], default_work_scope: 'all',
    service_scopes: ['all', 'mine'], default_service_scope: 'all', can_claim: hasTech,
  }
}

function installRepairDetailStub({ roles, sites }) {
  installStub((url) => {
    if (url.includes('/site-members/me')) {
      return jsonResponse({ code: 20000, data: { roles, sites, repair_access: accessForRoles(roles) } })
    }
    if (url.includes('/repair-requests/rq-1/quotes')) {
      return jsonResponse({ code: 20000, data: { list: [quoteItem], accepted_quote: null } })
    }
    if (url.includes('/repair-requests/rq-1/records')) {
      return jsonResponse({ code: 20000, data: { records: [] } })
    }
    if (url.includes('/repair-requests/rq-1')) {
      return jsonResponse({ code: 20000, data: repairRequestData })
    }
    if (url.includes('/id-photos')) {
      return jsonResponse({ code: 20000, data: {} })
    }
    return jsonResponse({ code: 20000, data: { list: [] } })
  })
}

describe('RQ3613 merchant-level technician repair request quote UI', () => {
  it('RQ3613 merchant-level technician sees add quote, quote list and record form; non-authorized roles do not', async () => {
    // Positive: merchant-level technician (oid == tid, fn_roles repair_technician, sites=[]).
    window.localStorage.setItem('token', merchantTechToken())
    installRepairDetailStub({ roles: ['repair_technician'], sites: [] })
    const positive = renderRepairRequestDetail()
    await waitFor(() => expect(positive.container.textContent).toContain('Q3613'), { timeout: 5000 })
    const posInit = positive.container.textContent
    const addQuoteVisible = posInit.includes('添加报价')
    const quoteListVisible = posInit.includes('Q3613')
    const recordFormVisible = posInit.includes('添加记录')

    let formOpens = false
    if (addQuoteVisible) {
      fireEvent.click(screen.getByText('添加报价'))
      await waitFor(() => expect(positive.container.textContent).toContain('提交报价'), { timeout: 5000 })
      formOpens = positive.container.textContent.includes('提交报价')
    }
    emit(`RQ_MERCHANT_TECH_ADD_QUOTE=${addQuoteVisible ? 1 : 0}`)
    emit(`RQ_MERCHANT_TECH_FORM_OPENS=${formOpens ? 1 : 0}`)
    emit(`RQ_MERCHANT_TECH_QUOTE_LIST=${quoteListVisible ? 1 : 0}`)
    emit(`RQ_MERCHANT_TECH_RECORD_FORM=${recordFormVisible ? 1 : 0}`)
    expect(addQuoteVisible).toBe(true)
    expect(formOpens).toBe(true)
    expect(quoteListVisible).toBe(true)
    expect(recordFormVisible).toBe(true)
    cleanup()

    // Negative 1: plain site_member (no technician role) -> no add quote, record form visible.
    window.localStorage.setItem('token', siteMemberToken())
    installRepairDetailStub({
      roles: ['site_member'],
      sites: [{ site_id: 'site-1', role: 'site_member', roles: ['site_member'] }],
    })
    const member = renderRepairRequestDetail()
    await waitFor(() => expect(member.container.textContent).toContain('维修工单信息'), { timeout: 5000 })
    const memberText = member.container.textContent
    const siteMemberNoQuote = !memberText.includes('添加报价') && memberText.includes('添加记录')
    emit(`RQ_SITE_MEMBER_NO_QUOTE=${siteMemberNoQuote ? 1 : 0}`)
    expect(memberText).not.toContain('添加报价')
    expect(memberText).toContain('添加记录')
    expect(siteMemberNoQuote).toBe(true)
    cleanup()

    // Negative 2: fn technician but not merchant root (oid != tid) and no site row -> no add quote.
    window.localStorage.setItem('token', nonMerchantFnTechToken())
    installRepairDetailStub({ roles: ['repair_technician'], sites: [] })
    const nonRoot = renderRepairRequestDetail()
    await waitFor(() => expect(nonRoot.container.textContent).toContain('维修工单信息'), { timeout: 5000 })
    const nonRootNoQuote = !nonRoot.container.textContent.includes('添加报价')
    emit(`RQ_NON_MERCHANT_FN_NO_QUOTE=${nonRootNoQuote ? 1 : 0}`)
    expect(nonRoot.container.textContent).not.toContain('添加报价')
    expect(nonRootNoQuote).toBe(true)
    cleanup()

    // Negative 3: customer -> no add quote.
    window.localStorage.setItem('token', customerToken())
    installRepairDetailStub({ roles: [], sites: [] })
    const customer = renderRepairRequestDetail()
    await waitFor(() => expect(customer.container.textContent).toContain('维修工单信息'), { timeout: 5000 })
    const customerNoQuote = !customer.container.textContent.includes('添加报价')
    emit(`RQ_CUSTOMER_NO_QUOTE=${customerNoQuote ? 1 : 0}`)
    expect(customer.container.textContent).not.toContain('添加报价')
    expect(customerNoQuote).toBe(true)
  })
})

const serviceItem = {
  id: 'rs-3613',
  repair_code: 'RS3613',
  status: 'pending_quote',
  description: '换弦',
  created_at: '2026-11-01T10:00:00Z',
  user_name: '顾客',
  photos: [],
}

function installMyRepairsStub({ roles, sites, withService }) {
  installStub((url) => {
    if (url.includes('/site-members/me')) {
      return jsonResponse({ code: 20000, data: { roles, sites, repair_access: accessForRoles(roles) } })
    }
    if (url.includes('/repair-services')) {
      const u = new URL(url, 'http://localhost')
      const status = u.searchParams.get('status') || ''
      const list = withService && status.includes('pending_quote') ? [serviceItem] : []
      return jsonResponse({ code: 20000, data: { list, total: list.length } })
    }
    if (url.includes('/repair/mine')) return jsonResponse({ code: 20000, data: { list: [] } })
    if (url.includes('/repair/pending')) return jsonResponse({ code: 20000, data: { list: [] } })
    if (url.includes('/repair/acceptance')) return jsonResponse({ code: 20000, data: { list: [] } })
    if (url.includes('/repair-requests')) return jsonResponse({ code: 20000, data: { list: [] } })
    if (url.includes('/user/repair-services')) return jsonResponse({ code: 20000, data: { list: [], total: 0 } })
    return jsonResponse({ code: 20000, data: { list: [], total: 0 } })
  })
}

function renderMyRepairs(path = '/my-repairs') {
  return render(
    <MemoryRouter initialEntries={[path]}>
      <Routes>
        <Route path="/my-repairs" element={<MyRepairs />} />
      </Routes>
    </MemoryRouter>,
  )
}

describe('MYREPAIRS3613 pure technician default service tab and workbench', () => {
  it('MYREPAIRS3613 pure technician without tab defaults to service workbench; staff/legacy negatives', async () => {
    // Positive: pure technician, no ?tab param -> defaults to 维修服务 (维修师工作台).
    window.localStorage.setItem('token', merchantTechToken())
    installMyRepairsStub({ roles: ['repair_technician'], sites: [], withService: true })
    const techView = renderMyRepairs('/my-repairs')
    await waitFor(() => expect(techView.container.textContent).toContain('RS3613'), { timeout: 5000 })
    const techText = techView.container.textContent
    const defaultService = techText.includes('维修师工作台') && techText.includes('待报价')
    const pendingCard = techText.includes('RS3613')

    let quoteFormOpens = false
    if (techText.includes('填写报价')) {
      fireEvent.click(screen.getByText('填写报价'))
      await waitFor(() => expect(techView.container.textContent).toContain('修理费（元）'), { timeout: 5000 })
      quoteFormOpens = techView.container.textContent.includes('提交报价')
    }
    emit(`MYREPAIRS_TECH_DEFAULT_SERVICE=${defaultService ? 1 : 0}`)
    emit(`MYREPAIRS_TECH_PENDING_CARD=${pendingCard ? 1 : 0}`)
    emit(`MYREPAIRS_TECH_QUOTE_FORM_OPENS=${quoteFormOpens ? 1 : 0}`)
    expect(defaultService).toBe(true)
    expect(pendingCard).toBe(true)
    expect(quoteFormOpens).toBe(true)
    cleanup()

    // Negative 1: site_member staff keeps legacy default (维修工单管理, no workbench).
    window.localStorage.setItem('token', siteMemberToken())
    installMyRepairsStub({
      roles: ['site_member'],
      sites: [{ site_id: 'site-1', role: 'site_member', roles: ['site_member'] }],
      withService: false,
    })
    const staffView = renderMyRepairs('/my-repairs')
    await waitFor(() => expect(staffView.container.textContent).toContain('维修工单管理'), { timeout: 5000 })
    const staffText = staffView.container.textContent
    const staffLegacy = staffText.includes('维修工单管理') && !staffText.includes('维修师工作台')
    emit(`MYREPAIRS_STAFF_DEFAULT_LEGACY=${staffLegacy ? 1 : 0}`)
    expect(staffLegacy).toBe(true)
    cleanup()

    // Negative 2: technician with explicit ?tab=legacy keeps legacy tab.
    window.localStorage.setItem('token', merchantTechToken())
    installMyRepairsStub({ roles: ['repair_technician'], sites: [], withService: false })
    const legacyView = renderMyRepairs('/my-repairs?tab=legacy')
    await waitFor(() => expect(legacyView.container.textContent).toContain('扫码查找乐器'), { timeout: 5000 })
    const legacyText = legacyView.container.textContent
    const explicitTab = legacyText.includes('扫码查找乐器') && !legacyText.includes('维修师工作台')
    emit(`MYREPAIRS_EXPLICIT_TAB_RESPECTED=${explicitTab ? 1 : 0}`)
    expect(explicitTab).toBe(true)
  })
})
