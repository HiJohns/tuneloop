// #3571 mobile staff entry role-boundary acceptance (jsdom + @testing-library/react).
//
// R1 business-role whitelist + /users/me authority (not JWT / cus_perm derivation).
// R2 staff instrument list loss entry + loss pages non-manager denial, manager keeps working.
// R3 staff instrument form hides rental pricing for non-manager and omits price keys.
// R4 staff instrument detail hides rental pricing block for non-manager (no ¥0.00 fallback).
//
// Tokens go to stdout (setup.js mocks console.log); the contract plan owns values.
import { describe, it, expect, vi, afterEach, beforeEach } from 'vitest'
import { render, cleanup, fireEvent, waitFor, act } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'

import { INVENTORY_MANAGER_ROLES, normalizeBusinessRole, isInventoryManagerRole } from '../../src/utils/businessRole'
import { useInventoryManagerRole } from '../../src/hooks/useInventoryManagerRole'
import StaffInstruments from '../../src/pages/StaffInstruments'
import StaffInstrumentForm from '../../src/pages/StaffInstrumentForm'
import StaffInstrumentDetail from '../../src/pages/StaffInstrumentDetail'
import InstrumentLossManage from '../../src/pages/InstrumentLossManage'
import InstrumentLossRegister from '../../src/pages/InstrumentLossRegister'
import InstrumentLossDetail from '../../src/pages/InstrumentLossDetail'
import { dialog } from '../../src/platform'

const emit = (line) => process.stdout.write(`${line}\n`)
const bit = (v) => (v ? 1 : 0)

const jsonResponse = (body) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => body,
  text: async () => JSON.stringify(body),
  clone() { return this },
})

const ok = (data) => jsonResponse({ code: 20000, data, message: 'success' })

function stubFetch(handler) {
  const original = globalThis.fetch
  const calls = []
  globalThis.fetch = vi.fn(async (url, options = {}) => {
    const u = String(url)
    calls.push({ url: u, options })
    return handler(u, options)
  })
  return { calls, restore: () => { globalThis.fetch = original } }
}

const flush = async () => {
  await act(async () => { await new Promise((resolve) => setTimeout(resolve, 25)) })
}

const tokenWithRole = (role) => {
  const payload = {
    sub: 'user-1', user_id: 'user-1', id: 'user-1', role,
    oid: 'org-1', tid: 'tenant-1',
    exp: Math.floor(Date.now() / 1000) + 86400,
  }
  return `smoke.${btoa(JSON.stringify(payload))}.signature`
}

const FORBIDDEN_LOSS_RE = /\/instrument-loss(\?|\/|$)|\/instruments\/[^/?]+\/(lost|restore)|\/instruments\?sn=/
const forbiddenCalls = (calls) => calls.filter((c) => FORBIDDEN_LOSS_RE.test(c.url)).length

beforeEach(() => {
  vi.spyOn(dialog, 'alert').mockResolvedValue(undefined)
})

afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
})

// ------------------------------------------------------------------ R1
function RoleProbe() {
  const { role, loading, isInventoryManager } = useInventoryManagerRole()
  return (
    <div
      data-testid="role-probe"
      data-role={role ?? ''}
      data-loading={loading ? '1' : '0'}
      data-manager={bit(isInventoryManager)}
    />
  )
}

async function probeRole({ tokenRole = 'STAFF', businessRole, code = 20000, throwError = false }) {
  window.localStorage.setItem('token', tokenWithRole(tokenRole))
  const { calls, restore } = stubFetch(async (url) => {
    if (url.includes('/users/me')) {
      if (throwError) throw new Error('network down')
      if (code !== 20000) return jsonResponse({ code, data: {}, message: 'error' })
      return ok(businessRole === undefined ? {} : { business_role: businessRole })
    }
    return ok({})
  })
  try {
    const view = render(<RoleProbe />)
    await waitFor(() => {
      expect(view.container.querySelector('[data-testid="role-probe"]').getAttribute('data-loading')).toBe('0')
    }, { timeout: 3000 })
    const el = view.container.querySelector('[data-testid="role-probe"]')
    return {
      isManager: el.getAttribute('data-manager') === '1',
      role: el.getAttribute('data-role'),
      meCalled: calls.some((c) => c.url.includes('/users/me')),
    }
  } finally {
    cleanup()
    restore()
  }
}

describe('R1 mobile business role whitelist and /users/me authority', () => {
  it('R1 whitelist truth table and /users/me authority win over JWT', async () => {
    expect(INVENTORY_MANAGER_ROLES.length).toBe(2)
    expect(INVENTORY_MANAGER_ROLES).toEqual(['merchant_admin', 'site_admin'])
    emit(`ROLE_WHITELIST_SIZE=${INVENTORY_MANAGER_ROLES.length}`)

    emit(`ROLE_SITE_MEMBER_IS_MANAGER=${bit(isInventoryManagerRole('site_member'))}`)
    emit(`ROLE_SITE_ADMIN_IS_MANAGER=${bit(isInventoryManagerRole('site_admin'))}`)
    emit(`ROLE_MERCHANT_ADMIN_IS_MANAGER=${bit(isInventoryManagerRole('merchant_admin'))}`)
    emit(`ROLE_UNKNOWN_IS_MANAGER=${bit(isInventoryManagerRole('unknown'))}`)

    // Normalization trims/lowercases strings; non-strings fail closed.
    expect(normalizeBusinessRole(' SITE_ADMIN ')).toBe('site_admin')
    expect(isInventoryManagerRole(' Merchant_Admin ')).toBe(true)
    for (const value of ['site_member', 'merchant_staff', 'repair_technician', 'customer', 'system_admin', 'platform_staff', '', null, undefined, 1, 'unknown']) {
      expect(isInventoryManagerRole(value)).toBe(false)
    }

    // JWT role=ADMIN, /users/me says site_member -> non-manager (API wins).
    const member = await probeRole({ tokenRole: 'ADMIN', businessRole: 'site_member' })
    expect(member.isManager).toBe(false)
    expect(member.role).toBe('site_member')
    expect(member.meCalled).toBe(true)

    // JWT role=STAFF, /users/me says site_admin -> manager (proves not JWT-derived).
    const admin = await probeRole({ tokenRole: 'STAFF', businessRole: 'site_admin' })
    expect(admin.isManager).toBe(true)
    expect(admin.role).toBe('site_admin')
    expect(admin.meCalled).toBe(true)

    // Fail-closed: missing field / non-20000 / network error -> non-manager.
    const missing = await probeRole({ tokenRole: 'ADMIN', businessRole: undefined })
    expect(missing.isManager).toBe(false)
    const failed = await probeRole({ tokenRole: 'ADMIN', businessRole: 'site_admin', code: 50000 })
    expect(failed.isManager).toBe(false)
    const netErr = await probeRole({ tokenRole: 'ADMIN', businessRole: 'site_admin', throwError: true })
    expect(netErr.isManager).toBe(false)

    emit(`ROLE_API_AUTHORITY_WINS=${bit(!member.isManager && admin.isManager)}`)
    emit(`ROLE_ME_ENDPOINT_CALLED=${bit(member.meCalled && admin.meCalled)}`)
  })
})

// ------------------------------------------------------------------ R2
const lossRecord = {
  id: 'rec-1',
  instrument_id: 'inst-1',
  responsible_party: 'user',
  user_ratio: 100,
  compensation_cents: 1000,
  user_burden_cents: 1000,
  description: '运输途中丢失',
  photos: [],
  restored_at: null,
  restored_damaged: false,
  created_at: '2026-11-01T10:00:00Z',
  instrument_brief: { id: 'inst-1', sn: 'SN-LOSS-1', category_name: '吉他', level_name: '', cover_image: '', stock_status: 'lost' },
}

function renderStaffInstruments(role) {
  const stub = stubFetch((url) => {
    if (url.includes('/users/me')) return ok({ business_role: role })
    if (url.includes('/categories')) return ok({ list: [] })
    if (url.includes('/instruments')) {
      return ok({ list: [{ id: 'inst-1', sn: 'SN-R2', stock_status: 'available', category_name: '吉他', site_name: '网点A' }], total: 1 })
    }
    return ok({})
  })
  const view = render(
    <MemoryRouter initialEntries={['/staff/instruments']}>
      <Routes>
        <Route path="/staff/instruments" element={<StaffInstruments />} />
      </Routes>
    </MemoryRouter>,
  )
  return { ...stub, view }
}

function renderLossPage(path, element, role, extraHandler) {
  const stub = stubFetch((url, options) => {
    if (url.includes('/users/me')) return ok({ business_role: role })
    if (extraHandler) {
      const res = extraHandler(url, options)
      if (res) return res
    }
    return ok({ list: [], total: 0 })
  })
  const view = render(
    <MemoryRouter initialEntries={[path]}>
      <Routes>
        <Route path={path.split('?')[0]} element={element} />
      </Routes>
    </MemoryRouter>,
  )
  return { ...stub, view }
}

describe('R2 staff list loss entry and loss pages role guards', () => {
  it('R2 StaffInstruments hides loss entry for site_member and shows it for site_admin', async () => {
    const member = renderStaffInstruments('site_member')
    try {
      await waitFor(() => expect(member.view.container.textContent).toContain('SN-R2'), { timeout: 3000 })
      await flush()
      expect(member.view.container.textContent).not.toContain('丢失 / 恢复')
      emit(`STAFF_INSTRUMENTS_MEMBER_LOSS_ENTRY=${bit(member.view.container.textContent.includes('丢失 / 恢复'))}`)
    } finally {
      member.view.unmount()
      member.restore()
    }

    const admin = renderStaffInstruments('site_admin')
    try {
      await waitFor(() => expect(admin.view.container.textContent).toContain('丢失 / 恢复'), { timeout: 3000 })
      await waitFor(() => expect(admin.view.container.textContent).toContain('SN-R2'), { timeout: 3000 })
      emit(`STAFF_INSTRUMENTS_ADMIN_LOSS_ENTRY=${bit(admin.view.container.textContent.includes('丢失 / 恢复'))}`)
    } finally {
      admin.view.unmount()
      admin.restore()
    }
  })

  it('R2 loss manage: non-manager denied with zero loss calls, manager renders list', async () => {
    const member = renderLossPage('/instrument-loss-manage', <InstrumentLossManage />, 'site_member')
    try {
      await waitFor(() => expect(member.view.container.querySelector('[data-testid="loss-no-permission"]')).toBeTruthy(), { timeout: 3000 })
      await flush()
      const denied = member.view.container.querySelector('[data-testid="loss-no-permission"]').textContent.includes('无权限访问该页面')
      emit(`LOSS_MANAGE_MEMBER_DENIED=${bit(denied)}`)
      emit(`LOSS_MANAGE_MEMBER_FORBIDDEN_CALLS=${forbiddenCalls(member.calls)}`)
    } finally {
      member.view.unmount()
      member.restore()
    }

    const admin = renderLossPage('/instrument-loss-manage', <InstrumentLossManage />, 'site_admin', (url) => {
      if (url.includes('/instrument-loss')) return ok({ list: [lossRecord], total: 1 })
      return null
    })
    try {
      await waitFor(() => expect(admin.view.container.querySelectorAll('[data-testid="loss-row"]').length).toBe(1), { timeout: 3000 })
      const rendered = admin.view.container.querySelector('[data-testid="loss-register-entry"]')
        && admin.calls.some((c) => c.url.includes('/instrument-loss?'))
      emit(`LOSS_MANAGE_ADMIN_RENDERED=${bit(rendered)}`)
    } finally {
      admin.view.unmount()
      admin.restore()
    }
  })

  it('R2 loss register: non-manager denied with zero loss calls, manager renders form', async () => {
    const member = renderLossPage('/instrument-loss-register', <InstrumentLossRegister />, 'site_member')
    try {
      await waitFor(() => expect(member.view.container.querySelector('[data-testid="loss-no-permission"]')).toBeTruthy(), { timeout: 3000 })
      await flush()
      const denied = member.view.container.querySelector('[data-testid="loss-no-permission"]').textContent.includes('无权限访问该页面')
      emit(`LOSS_REGISTER_MEMBER_DENIED=${bit(denied)}`)
      emit(`LOSS_REGISTER_MEMBER_FORBIDDEN_CALLS=${forbiddenCalls(member.calls)}`)
    } finally {
      member.view.unmount()
      member.restore()
    }

    const admin = renderLossPage('/instrument-loss-register', <InstrumentLossRegister />, 'site_admin')
    try {
      await waitFor(() => expect(admin.view.container.querySelector('[data-testid="loss-submit"]')).toBeTruthy(), { timeout: 3000 })
      const rendered = admin.view.container.querySelector('[data-testid="loss-inst-sn"]')
        && admin.view.container.querySelector('[data-testid="loss-submit"]')
      emit(`LOSS_REGISTER_ADMIN_RENDERED=${bit(rendered)}`)
    } finally {
      admin.view.unmount()
      admin.restore()
    }
  })

  it('R2 loss detail: non-manager denied with zero loss calls, manager renders record', async () => {
    const member = renderLossPage('/instrument-loss-detail?id=rec-1', <InstrumentLossDetail />, 'site_member', (url) => {
      if (url.includes('/instrument-loss/rec-1')) return ok(lossRecord)
      return null
    })
    try {
      await waitFor(() => expect(member.view.container.querySelector('[data-testid="loss-no-permission"]')).toBeTruthy(), { timeout: 3000 })
      await flush()
      const denied = member.view.container.querySelector('[data-testid="loss-no-permission"]').textContent.includes('无权限访问该页面')
      emit(`LOSS_DETAIL_MEMBER_DENIED=${bit(denied)}`)
      emit(`LOSS_DETAIL_MEMBER_FORBIDDEN_CALLS=${forbiddenCalls(member.calls)}`)
    } finally {
      member.view.unmount()
      member.restore()
    }

    const admin = renderLossPage('/instrument-loss-detail?id=rec-1', <InstrumentLossDetail />, 'site_admin', (url) => {
      if (url.includes('/instrument-loss/rec-1')) return ok(lossRecord)
      return null
    })
    try {
      await waitFor(() => expect(admin.view.container.textContent).toContain('运输途中丢失'), { timeout: 3000 })
      const rendered = admin.view.container.querySelector('[data-testid="loss-open-restore"]')
        && admin.calls.some((c) => c.url.includes('/instrument-loss/rec-1'))
      emit(`LOSS_DETAIL_ADMIN_RENDERED=${bit(rendered)}`)
    } finally {
      admin.view.unmount()
      admin.restore()
    }
  })
})

// ------------------------------------------------------------------ R3
function renderStaffForm(role) {
  const stub = stubFetch((url, options = {}) => {
    const method = String(options.method || 'GET').toUpperCase()
    if (url.includes('/users/me')) return ok({ site_id: 'site-1', business_role: role })
    if (url.includes('/categories')) return ok({ list: [{ id: 'cat-1', name: '吉他' }] })
    if (url.includes('/common/sites')) return ok({ list: [{ id: 'site-1', name: '网点A' }] })
    if (url.includes('/instruments/levels')) return ok([{ id: 'level-1', caption: '专业' }])
    if (url.includes('/properties')) return ok([])
    if (url.includes('/instruments/check')) return ok({ exists: false })
    if (method === 'POST' && /\/instruments$/.test(url)) return ok({ id: 'inst-new' })
    return ok({})
  })
  const view = render(
    <MemoryRouter initialEntries={['/staff/instrument/new']}>
      <Routes>
        <Route path="/staff/instrument/new" element={<StaffInstrumentForm />} />
        <Route path="/staff/instruments" element={<div data-testid="instruments-route">ok</div>} />
      </Routes>
    </MemoryRouter>,
  )
  return { ...stub, view }
}

async function fillAndSubmitForm(container, calls) {
  const inputs = Array.from(container.querySelectorAll('input'))
  const snInput = inputs.find((el) => el.getAttribute('placeholder') === '请输入识别码')
  fireEvent.input(snInput, { target: { value: 'SN-3571-1' } })
  // SN checker is debounced 800ms; wait for it to settle to avoid stray timers.
  await waitFor(() => expect(calls.some((c) => c.url.includes('/instruments/check'))).toBe(true), { timeout: 4000 })

  const categoryBtn = Array.from(container.querySelectorAll('button')).find((b) => b.textContent.includes('请选择分类'))
  fireEvent.click(categoryBtn)
  await waitFor(() => expect(container.textContent).toContain('吉他'), { timeout: 3000 })
  const option = Array.from(container.querySelectorAll('span')).find((el) => el.textContent === '吉他' && el.children.length === 0)
  fireEvent.click(option)
  await waitFor(() => expect(container.textContent).not.toContain('请选择分类'), { timeout: 3000 })

  const submitBtn = Array.from(container.querySelectorAll('button')).find((b) => b.textContent.includes('创建乐器'))
  fireEvent.click(submitBtn)
  await waitFor(() => {
    expect(calls.some((c) => String(c.options.method || 'GET').toUpperCase() === 'POST' && /\/instruments$/.test(c.url))).toBe(true)
  }, { timeout: 3000 })
  return calls.find((c) => String(c.options.method || 'GET').toUpperCase() === 'POST' && /\/instruments$/.test(c.url))
}

const hasPriceKeys = (payload) => ['base_daily_rate', 'pricing', 'deposit', 'shipping_fee', 'overdue_daily_fee']
  .some((key) => Object.prototype.hasOwnProperty.call(payload, key))

describe('R3 staff instrument form price gate', () => {
  it('R3 non-manager hides price block and omits price keys from POST payload', async () => {
    const session = renderStaffForm('site_member')
    try {
      await waitFor(() => expect(session.view.container.textContent).toContain('网点A'), { timeout: 3000 })
      await flush()
      const memberBlock = session.view.container.textContent.includes('租金设置')
      const priceInputs = session.view.container.querySelectorAll('input[type="number"]').length
      expect(memberBlock).toBe(false)
      emit(`FORM_MEMBER_PRICE_BLOCK=${bit(memberBlock)}`)
      emit(`FORM_MEMBER_PRICE_INPUTS=${priceInputs}`)

      const post = await fillAndSubmitForm(session.view.container, session.calls)
      emit(`FORM_MEMBER_SUBMIT_POSTED=${bit(Boolean(post))}`)
      const payload = JSON.parse(post.options.body)
      emit(`FORM_MEMBER_PAYLOAD_HAS_BASE_RATE=${bit(Object.prototype.hasOwnProperty.call(payload, 'base_daily_rate'))}`)
      emit(`FORM_MEMBER_PAYLOAD_HAS_PRICING=${bit(Object.prototype.hasOwnProperty.call(payload, 'pricing'))}`)
      emit(`FORM_MEMBER_PAYLOAD_HAS_SN=${bit(payload.sn === 'SN-3571-1')}`)
      expect(payload.category_id).toBe('cat-1')
      expect(hasPriceKeys(payload)).toBe(false)

      // Falsifiable negative: the same detector must flag a naive always-submit payload.
      expect(hasPriceKeys({ sn: 'SN-3571-1', base_daily_rate: 100, pricing: { daily_rent: 100 } })).toBe(true)
    } finally {
      session.view.unmount()
      session.restore()
    }
  })

  it('R3 manager sees price block', async () => {
    const session = renderStaffForm('site_admin')
    try {
      await waitFor(() => expect(session.view.container.textContent).toContain('租金设置'), { timeout: 3000 })
      expect(session.view.container.textContent).toContain('第一阶梯日均价')
      emit(`FORM_ADMIN_PRICE_BLOCK=${bit(session.view.container.textContent.includes('租金设置'))}`)
    } finally {
      session.view.unmount()
      session.restore()
    }
  })
})

// ------------------------------------------------------------------ R4
const detailInstrument = (overrides = {}) => ({
  id: 'inst-1',
  sn: 'SN-DETAIL-1',
  stock_status: 'available',
  category_name: '吉他',
  level_name: '专业',
  site_name: '网点A',
  properties: {},
  images: [],
  ...overrides,
})

function renderDetail(id, role, instrument) {
  const stub = stubFetch((url) => {
    if (url.includes('/users/me')) return ok({ business_role: role })
    if (url.includes('/activity-log')) return ok({ sessions: [] })
    if (url.includes(`/instruments/${id}`)) return ok(instrument)
    return ok({})
  })
  const view = render(
    <MemoryRouter initialEntries={[`/staff/instrument?id=${id}`]}>
      <Routes>
        <Route path="/staff/instrument" element={<StaffInstrumentDetail />} />
      </Routes>
    </MemoryRouter>,
  )
  return { ...stub, view }
}

const hasRentalBlock = (text) => text.includes('租赁设置')
const hasZeroYuan = (text) => /¥0\.00/.test(text)

describe('R4 staff instrument detail price gate', () => {
  it('R4 non-manager hides rental block and never shows ¥0.00 fallback', async () => {
    const withPrice = renderDetail('inst-1', 'site_member', detailInstrument({
      base_daily_rate: 12345,
      pricing: JSON.stringify([{ daily_rent: 12345, deposit: 50000, shipping_fee: 2000, overdue_daily_fee: 3000 }]),
    }))
    let rentalBlock = 1
    let zeroYuan = 1
    let basicRendered = false
    try {
      await waitFor(() => expect(withPrice.view.container.textContent).toContain('SN-DETAIL-1'), { timeout: 3000 })
      await flush()
      const text = withPrice.view.container.textContent
      rentalBlock = bit(hasRentalBlock(text))
      zeroYuan = bit(hasZeroYuan(text))
      basicRendered = text.includes('SN-DETAIL-1') && text.includes('吉他') && text.includes('网点A')
      expect(rentalBlock).toBe(0)
      expect(zeroYuan).toBe(0)
      expect(basicRendered).toBe(true)
    } finally {
      withPrice.view.unmount()
      withPrice.restore()
    }

    const withoutPrice = renderDetail('inst-1', 'site_member', detailInstrument({ sn: 'SN-DETAIL-2' }))
    try {
      await waitFor(() => expect(withoutPrice.view.container.textContent).toContain('SN-DETAIL-2'), { timeout: 3000 })
      await flush()
      zeroYuan = bit(zeroYuan || hasZeroYuan(withoutPrice.view.container.textContent))
      expect(hasRentalBlock(withoutPrice.view.container.textContent)).toBe(false)
      expect(hasZeroYuan(withoutPrice.view.container.textContent)).toBe(false)
    } finally {
      withoutPrice.view.unmount()
      withoutPrice.restore()
    }

    emit(`DETAIL_MEMBER_RENTAL_BLOCK=${rentalBlock}`)
    emit(`DETAIL_MEMBER_ZERO_YUAN=${zeroYuan}`)
    emit(`DETAIL_MEMBER_BASIC_RENDERED=${bit(basicRendered)}`)

    // Falsifiable negative: the detector must flag the old always-render / ¥0.00 form.
    const naiveText = '租赁设置 ¥0.00'
    expect(hasRentalBlock(naiveText)).toBe(true)
    expect(hasZeroYuan(naiveText)).toBe(true)
  })

  it('R4 manager sees rental block and prices', async () => {
    const admin = renderDetail('inst-1', 'site_admin', detailInstrument({
      base_daily_rate: 12345,
      pricing: JSON.stringify([{ daily_rent: 12345, deposit: 50000, shipping_fee: 2000, overdue_daily_fee: 3000 }]),
    }))
    try {
      await waitFor(() => expect(admin.view.container.textContent).toContain('租赁设置'), { timeout: 3000 })
      const text = admin.view.container.textContent
      emit(`DETAIL_ADMIN_RENTAL_BLOCK=${bit(hasRentalBlock(text))}`)
      emit(`DETAIL_ADMIN_PRICE_SHOWN=${bit(text.includes('¥123.45') && text.includes('¥500.00'))}`)
      expect(text).toContain('¥123.45')
      expect(text).toContain('¥500.00')
    } finally {
      admin.view.unmount()
      admin.restore()
    }
  })
})
