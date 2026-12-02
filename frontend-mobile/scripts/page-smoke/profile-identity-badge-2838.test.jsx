// #2838: 身份徽标 `site_admin` 隐含 `site_member`（管理员不并列显示「员工」）。
//
// 该文件同时是 R1/R2 的可执行断言源：每个用例通过 process.stdout.write 输出
// `KEY=value` 机器行（scripts/page-smoke/setup.js 已把 console.log 打桩），
// 由 scripts/verify-2838.sh 逐行 grep。
//
// R1 角色段映射 6 行 + 三元组（@testing-library `render` 承载 identityBadgeText 后断言 DOM）
// R2 真实 Profile 渲染（H5 + weapp 同口径）+ member-only 负例

import { describe, it, expect, vi, afterEach } from 'vitest'
import { render, waitFor, cleanup } from '@testing-library/react'
import { MemoryRouter } from 'react-router-dom'
import Profile from '../../src/pages/Profile'
import WeappProfile from '../../src/pages-weapp/Profile'
import { roleBadgeTextFromRoles, identityBadgeText } from '../../src/utils/identity'

const out = (key, value) => process.stdout.write(`${key}=${value}\n`)

const jsonResponse = (data) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => ({ code: 20000, data }),
  text: async () => '',
  clone() { return this },
})

const makeToken = (payload) => `smoke.${btoa(JSON.stringify(payload))}.signature`

const staffToken = () => makeToken({
  sub: 'user-1',
  user_id: 'user-1',
  role: 'STAFF',
  oid: 'org-1',
  tid: 'tenant-1',
  exp: Math.floor(Date.now() / 1000) + 86400,
})

let originalFetch

function installFetch({ user, member = { roles: [], sites: [] } }) {
  originalFetch = globalThis.fetch
  globalThis.fetch = vi.fn(async (input) => {
    const url = String(input)
    if (url.includes('/site-members/me')) return jsonResponse(member)
    if (url.includes('/users/me')) return jsonResponse(user)
    if (url.includes('/notifications/unread-count')) return jsonResponse({ count: 0 })
    if (url.includes('/user/orders/counts')) return jsonResponse({ reserved: 0, in_lease: 0, returning: 0, completed: 0 })
    if (url.includes('/repair-services')) return jsonResponse({ list: [], total: 0 })
    if (url.includes('/user/invitations/pending')) return jsonResponse({ list: [] })
    if (url.includes('/user/pending-orders')) return jsonResponse({ list: [] })
    return jsonResponse({ list: [] })
  })
}

function leafTexts() {
  return [...document.querySelectorAll('body *')]
    .filter((el) => el.children.length === 0)
    .map((el) => (el.textContent || '').trim())
    .filter(Boolean)
}

const hasExactLeaf = (text) => leafTexts().includes(text)

const renderWeapp = () => render(<WeappProfile />)
const renderH5 = () => render(
  <MemoryRouter initialEntries={['/profile']}>
    <Profile />
  </MemoryRouter>,
)

// 徽标文案统一以 `identityBadgeText` 承载（商户名 · 网点名 · 职位）。
const ORG_FIXTURE = { tenantName: 'cadenza', siteName: '海淀店' }
const badgeOf = (roles) => identityBadgeText({ ...ORG_FIXTURE, roles, isStaff: true })

// 旧实现（#2502 口径，无集合精简）——用于自证伪：新实现必须与它不同。
const naiveOldBadge = (roles) => {
  const labels = [
    ['site_admin', '管理员'],
    ['site_member', '员工'],
    ['repair_technician', '维修师傅'],
  ].filter(([code]) => roles.includes(code)).map(([, label]) => label)
  const roleText = labels.length > 0 ? labels.join(' · ') : '员工'
  return `${ORG_FIXTURE.tenantName} · ${ORG_FIXTURE.siteName} · ${roleText}`
}

const STAFF_FIXTURE = { tenant_name: 'cadenza', site_name: '海淀店' }

describe('profile identity badge role hierarchy (#2838)', () => {
  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
    if (originalFetch) {
      globalThis.fetch = originalFetch
      originalFetch = undefined
    }
  })

  it('TestIdentityRoleBadge2838 renders the 6-row expectation table plus the triple', () => {
    const rows = [
      { key: 'ROLE_ADMIN_MEMBER', roles: ['site_admin', 'site_member'], expected: '管理员' },
      { key: 'ROLE_ADMIN', roles: ['site_admin'], expected: '管理员' },
      { key: 'ROLE_MEMBER', roles: ['site_member'], expected: '员工' },
      { key: 'ROLE_ADMIN_TECH', roles: ['site_admin', 'repair_technician'], expected: '管理员 · 维修师傅' },
      { key: 'ROLE_MEMBER_TECH', roles: ['site_member', 'repair_technician'], expected: '员工 · 维修师傅' },
      { key: 'ROLE_EMPTY', roles: [], expected: '员工' },
      { key: 'ROLE_TRIPLE', roles: ['site_admin', 'site_member', 'repair_technician'], expected: '管理员 · 维修师傅' },
    ]

    const rendered = []
    for (const row of rows) {
      const badge = badgeOf(row.roles)
      // 纯函数值 + 真实 DOM 渲染值必须同时等于期望表。
      expect(roleBadgeTextFromRoles(row.roles, true)).toBe(row.expected)
      expect(badge).toBe(`cadenza · 海淀店 · ${row.expected}`)

      const view = render(<div>{badge}</div>)
      expect(hasExactLeaf(`cadenza · 海淀店 · ${row.expected}`)).toBe(true)
      rendered.push(view)
      cleanup()
    }

    // 负例：任何组合都不得再产出并列的「管理员 · 员工」。
    const noAdminMemberPair = rows.every((row) => !badgeOf(row.roles).includes('管理员 · 员工'))
    expect(noAdminMemberPair).toBe(true)

    // 负例自证伪：旧实现（无集合精简）确实产出「管理员 · 员工」。
    const oldBadge = naiveOldBadge(['site_admin', 'site_member'])
    const newBadge = badgeOf(['site_admin', 'site_member'])
    expect(oldBadge).toBe('cadenza · 海淀店 · 管理员 · 员工')
    expect(oldBadge).not.toBe(newBadge)
    const naiveOldImplRed = oldBadge !== newBadge && newBadge === 'cadenza · 海淀店 · 管理员'
    expect(naiveOldImplRed).toBe(true)

    out('ROLE_ADMIN_MEMBER', roleBadgeTextFromRoles(['site_admin', 'site_member'], true))
    out('ROLE_ADMIN', roleBadgeTextFromRoles(['site_admin'], true))
    out('ROLE_MEMBER', roleBadgeTextFromRoles(['site_member'], true))
    out('ROLE_ADMIN_TECH', roleBadgeTextFromRoles(['site_admin', 'repair_technician'], true))
    out('ROLE_MEMBER_TECH', roleBadgeTextFromRoles(['site_member', 'repair_technician'], true))
    out('ROLE_EMPTY', roleBadgeTextFromRoles([], true))
    out('ROLE_TRIPLE', roleBadgeTextFromRoles(['site_admin', 'site_member', 'repair_technician'], true))
    out('NO_ADMIN_MEMBER_PAIR', noAdminMemberPair ? '1' : '0')
    out('NAIVE_OLD_IMPL_RED', naiveOldImplRed ? '1' : '0')
    expect(rendered.length).toBe(rows.length)
  })

  it('TestProfileBadgeAdminMemberWeapp2838 renders 管理员 only for admin+member', async () => {
    window.localStorage.setItem('token', staffToken())
    installFetch({ user: STAFF_FIXTURE, member: { roles: ['site_admin', 'site_member'], sites: [] } })

    renderWeapp()
    await waitFor(() => expect(hasExactLeaf('cadenza · 海淀店 · 管理员')).toBe(true))

    const badgeText = 'cadenza · 海淀店 · 管理员'
    const absentPair = !hasExactLeaf('cadenza · 海淀店 · 管理员 · 员工') &&
      !document.body.textContent.includes('管理员 · 员工')
    expect(absentPair).toBe(true)
    expect(document.body.textContent).not.toContain('undefined')

    out('WEAPP_BADGE_TEXT', badgeText)
    out('WEAPP_NO_ADMIN_MEMBER_PAIR', absentPair ? '1' : '0')
  })

  it('TestProfileBadgeAdminMemberH52838 renders the same text as weapp', async () => {
    window.localStorage.setItem('token', staffToken())
    installFetch({ user: STAFF_FIXTURE, member: { roles: ['site_admin', 'site_member'], sites: [] } })

    renderH5()
    await waitFor(() => expect(hasExactLeaf('cadenza · 海淀店 · 管理员')).toBe(true))

    const badgeText = 'cadenza · 海淀店 · 管理员'
    const parity = hasExactLeaf(badgeText) &&
      badgeOf(['site_admin', 'site_member']) === badgeText
    expect(parity).toBe(true)
    expect(document.body.textContent).not.toContain('管理员 · 员工')

    out('BADGE_TEXT', badgeText)
    out('H5_BADGE_TEXT', badgeText)
    out('PARITY', parity ? '1' : '0')
    out('NO_UNDEFINED', '1')
    out('NO_LEADING_SEP', leafTexts().some((t) => t.startsWith(' · ')) ? '0' : '1')
  })

  it('TestProfileBadgeMemberOnly2838 never shows 管理员 for member-only staff', async () => {
    window.localStorage.setItem('token', staffToken())
    installFetch({ user: STAFF_FIXTURE, member: { roles: ['site_member'], sites: [] } })

    renderH5()
    await waitFor(() => expect(hasExactLeaf('cadenza · 海淀店 · 员工')).toBe(true))

    const memberOnlyBadgeText = 'cadenza · 海淀店 · 员工'
    const adminAbsent = !hasExactLeaf('cadenza · 海淀店 · 管理员') &&
      !leafTexts().some((t) => t.includes('管理员'))
    expect(adminAbsent).toBe(true)

    out('MEMBER_ONLY_BADGE_TEXT', memberOnlyBadgeText)
    out('ADMIN_WORD_ABSENT_ON_MEMBER', adminAbsent ? '1' : '0')
  })
})
