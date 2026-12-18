// #3626: RepairWorkflow acceptance panel gating uses the effective site role
// set (s.roles wins, fallback to primary s.role) instead of only s.role.
//
// Tokens are written directly to stdout (setup.js silences console.log) and
// collected by scripts/verify-3626.sh r1.
import { describe, it, expect, vi, afterEach, beforeEach } from 'vitest'
import { render, waitFor, cleanup, fireEvent, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'

import RepairWorkflow from '../../src/pages/RepairWorkflow'

const tok = (line) => process.stdout.write(`${line}\n`)

const jsonResponse = (body) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => body,
  clone() { return this },
})

const makeStaffToken = (sub) => {
  const payload = {
    sub,
    user_id: sub,
    role: 'STAFF',
    exp: Math.floor(Date.now() / 1000) + 86400,
  }
  return `smoke.${btoa(JSON.stringify(payload))}.signature`
}

// The pre-fix gate only reads the primary role (kept as a falsifiable fixture
// check: for the composite-role fixture it must return false).
const legacyGate = (sites, siteId) => sites.some(
  (s) => s.site_id === siteId && ['site_admin', 'site_member'].includes(s.role),
)

const instrumentFixture = (overrides = {}) => ({
  id: 'inst-1',
  sn: 'SN-3626',
  category_name: '小提琴',
  current_site_id: 'site-1',
  repair_status: 'repair_completed',
  repair_worker_id: 'tech-1',
  repair_worker_name: '维修师甲',
  ...overrides,
})

function renderWorkflow({ sub, roles, sites, instrument, onAccept }) {
  window.localStorage.setItem('token', makeStaffToken(sub))
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))

  const acceptCalls = []
  vi.stubGlobal('fetch', vi.fn(async (input, options = {}) => {
    const url = String(input)
    const method = String(options.method || 'GET').toUpperCase()
    if (url.includes('/site-members/me')) {
      return jsonResponse({ code: 20000, data: { roles, sites } })
    }
    if (url.includes('/instruments/inst-1')) {
      return jsonResponse({ code: 20000, data: instrument })
    }
    if (url.includes('/repair/inst-1/records') && method === 'GET') {
      return jsonResponse({ code: 20000, data: { records: [], damage: null } })
    }
    if (url.includes('/repair/inst-1/accept') && method === 'POST') {
      acceptCalls.push({ url, method })
      if (onAccept) onAccept(acceptCalls)
      return jsonResponse({ code: 20000, data: {} })
    }
    return jsonResponse({ code: 20000, data: {} })
  }))

  const view = render(
    <MemoryRouter initialEntries={['/repair?instrument_id=inst-1']}>
      <Routes>
        <Route path="/repair" element={<RepairWorkflow />} />
      </Routes>
    </MemoryRouter>,
  )
  return { view, acceptCalls }
}

beforeEach(() => {
  window.localStorage.clear()
})

afterEach(() => {
  cleanup()
  vi.unstubAllGlobals()
})

describe('AC3626 RepairWorkflow acceptance gate', () => {
  it('AC3626 composite role member sees accept controls and POSTs accept', async () => {
    const sites = [{
      site_id: 'site-1',
      role: 'repair_technician',
      roles: ['site_member', 'repair_technician'],
    }]
    const { acceptCalls } = renderWorkflow({
      sub: 'staff-1',
      roles: ['site_member', 'repair_technician'],
      sites,
      instrument: instrumentFixture(),
    })

    await screen.findByText('验收通过')
    expect(screen.getByText('验收不通过')).toBeTruthy()
    tok(`ACCEPT3626_COMPOSITE_VISIBLE=${bit(Boolean(screen.queryByText('验收通过')) && Boolean(screen.queryByText('验收不通过')))}`)

    fireEvent.click(screen.getByText('验收通过'))
    await waitFor(() => expect(acceptCalls.length).toBeGreaterThan(0))
    expect(acceptCalls[0].method).toBe('POST')
    tok(`ACCEPT3626_COMPOSITE_ACCEPT_API=${bit(acceptCalls.length > 0)}`)
  })

  it('AC3626 legacy fallback (roles empty or missing) uses primary role', async () => {
    let ok = true
    for (const site of [
      { site_id: 'site-1', role: 'site_admin', roles: [] },
      { site_id: 'site-1', role: 'site_admin' },
    ]) {
      const { view } = renderWorkflow({
        sub: 'staff-2',
        roles: ['site_admin'],
        sites: [site],
        instrument: instrumentFixture(),
      })
      try {
        await screen.findByText('验收通过')
        expect(screen.getByText('验收不通过')).toBeTruthy()
      } catch (err) {
        ok = false
        throw err
      } finally {
        view.unmount()
      }
    }
    tok(`ACCEPT3626_LEGACY_FALLBACK_VISIBLE=${bit(ok)}`)
  })

  it('AC3626 other-site member cannot accept', async () => {
    renderWorkflow({
      sub: 'staff-3',
      roles: ['site_member'],
      sites: [{ site_id: 'site-2', role: 'site_member', roles: ['site_member'] }],
      instrument: instrumentFixture(),
    })

    await screen.findByText('乐器已修复，等待网点员工验收')
    const hidden = screen.queryByText('验收通过') === null && screen.queryByText('验收不通过') === null
    expect(hidden).toBe(true)
    tok(`ACCEPT3626_OTHER_SITE_HIDDEN=${bit(hidden)}`)
  })

  it('AC3626 non-staff technician cannot accept', async () => {
    renderWorkflow({
      sub: 'tech-2',
      roles: ['repair_technician'],
      sites: [{ site_id: 'site-1', role: 'repair_technician', roles: ['repair_technician'] }],
      instrument: instrumentFixture(),
    })

    await screen.findByText('乐器已修复，等待网点员工验收')
    const hidden = screen.queryByText('验收通过') === null && screen.queryByText('验收不通过') === null
    expect(hidden).toBe(true)
    tok(`ACCEPT3626_NO_STAFF_ROLE_HIDDEN=${bit(hidden)}`)
  })

  it('AC3626 assigned repair worker with dual role cannot self-accept', async () => {
    renderWorkflow({
      sub: 'tech-1',
      roles: ['site_member', 'repair_technician'],
      sites: [{
        site_id: 'site-1',
        role: 'repair_technician',
        roles: ['site_member', 'repair_technician'],
      }],
      instrument: instrumentFixture({ repair_worker_id: 'tech-1' }),
    })

    await screen.findByText('乐器已修复，等待网点员工验收')
    const hidden = screen.queryByText('验收通过') === null && screen.queryByText('验收不通过') === null
    expect(hidden).toBe(true)
    tok(`ACCEPT3626_SELF_WORKER_HIDDEN=${bit(hidden)}`)
  })

  it('AC3626 pre-fix primary-role gate is red on composite fixture', () => {
    const compositeSites = [{
      site_id: 'site-1',
      role: 'repair_technician',
      roles: ['site_member', 'repair_technician'],
    }]
    const red = legacyGate(compositeSites, 'site-1') === false
    expect(red).toBe(true)
    tok(`ACCEPT3626_LEGACY_GATE_RED=${bit(red)}`)
  })
})

function bit(value) {
  return value ? 1 : 0
}
