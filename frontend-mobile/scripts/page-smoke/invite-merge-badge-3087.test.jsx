// #3087 S1：H5「加入商户」合并展示 + 计数 + 「我的」tab 角标（R5 的唯一断言源）。
//
// 用户可见语义（Owner D1/D2/D3）：
//   - 同一商户 1 条网点级 + 1 条 merchant_member → 弹窗只显示 1 条岗位条目
//     「卡丹萨」/「卡丹萨西铁营 · 网点员工」；
//   - 「加入商户」行右侧数量角标 = 合并后的条目数（1）；
//   - 底栏「我的」角标 = 个人中心可见数字徽标之和（未读 2 + 邀请 1 + 待支付 3 + 服务中 2 = 8）。
//
// 断言对象是真实 DOM 文本（jsdom `render(` + `screen`），不是源码字符串。
// 每条通过 process.stdout.write 输出 `KEY=value` 机器行，由 scripts/verify-3087.sh r5 解析。

import { describe, it, expect, vi, afterEach } from 'vitest'
import { render, fireEvent, waitFor, cleanup, screen } from '@testing-library/react'
import { MemoryRouter } from 'react-router-dom'
import Profile from '../../src/pages/Profile'
import { profileBadgeTotal } from '../../src/utils/profileBadge.mjs'
import { captureRender } from './harness'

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

const customerToken = () => makeToken({
  sub: 'user-3087-c',
  user_id: 'user-3087-c',
  role: 'USER',
  exp: Math.floor(Date.now() / 1000) + 86400,
})

// 后端合并后的响应形态（1 条网点级岗位条目；merchant_member 已被抑制）。
const MERGED_LIST = [{
  id: 'inv-site',
  group_key: 'm-1',
  group_count: 1,
  group_invite_ids: ['inv-site', 'inv-merchant'],
  merchant_id: 'm-1',
  kind: 'site_member',
  site_id: 'site-1',
  name: '卡丹萨西铁营',
  merchant_name: '卡丹萨',
  role: 'site_member',
  role_label: '网点员工',
}]

const RAW_CODE_RE = /(\bmerchant_member\b|\bmerchant_staff\b|\bplatform_staff\b|\brepair_technician\b|\bsite_member\b|\bmember\b)/

let originalFetch

function installFetch({ list = MERGED_LIST, unread = 2, counts = { reserved: 3, in_lease: 2 } } = {}) {
  originalFetch = globalThis.fetch
  globalThis.fetch = vi.fn(async (input) => {
    const url = String(input)
    if (url.includes('/user/invitations/pending')) return jsonResponse({ list, count: list.length })
    if (url.includes('/notifications/unread-count')) return jsonResponse({ count: unread })
    if (url.includes('/user/orders/counts')) return jsonResponse(counts)
    if (url.includes('/site-members/me')) return jsonResponse({ roles: [], sites: [] })
    if (url.includes('/user/pending-orders')) return jsonResponse({ list: [] })
    if (url.includes('/users/me')) return jsonResponse({ id: 'user-3087-c', name: '测试顾客', phone: '13800000000' })
    return jsonResponse({ list: [] })
  })
}

const leaves = () => [...document.querySelectorAll('body *')].filter((el) => el.children.length === 0)

// 行尾数量角标：找到包含 label 且以 ›（或 ❯）结尾的最近祖先，取其数字叶子。
// 修前形态（无数量角标）→ 0。
function rowBadge(label) {
  const leaf = leaves().find((el) => (el.textContent || '').trim() === label)
  if (!leaf) return null
  let node = leaf
  for (let i = 0; i < 6 && node && node !== document.body; i += 1) {
    const txt = (node.textContent || '').trim()
    if (txt.includes(label) && /[›❯]$/.test(txt)) {
      const nums = [...node.querySelectorAll('*')]
        .filter((el) => el.children.length === 0)
        .map((el) => (el.textContent || '').trim())
        .filter((t) => /^\d+$/.test(t))
      return nums.length ? Number(nums[0]) : 0
    }
    node = node.parentElement
  }
  return null
}

// 底栏 tab 角标：tab 容器文本形如「8我的」/「我的」。
function navBadge(label) {
  const leaf = leaves().find((el) => (el.textContent || '').trim() === label)
  if (!leaf) return null
  let node = leaf.parentElement
  for (let i = 0; i < 5 && node && node !== document.body; i += 1) {
    const txt = (node.textContent || '').trim()
    const m = txt.match(/^(\d{1,3}\+?)?我的$/)
    if (m) return m[1] ? Number(String(m[1]).replace('+', '')) : 0
    node = node.parentElement
  }
  return null
}

const renderProfile = () => render(
  <MemoryRouter initialEntries={['/profile']}>
    <Profile />
  </MemoryRouter>,
)

describe('profile invite merge & badges (#3087)', () => {
  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
    if (originalFetch) {
      globalThis.fetch = originalFetch
      originalFetch = undefined
    }
  })

  it('TestH5InviteMergeBadge_3087 shows 1 merged entry and summed nav badge', async () => {
    window.localStorage.setItem('token', customerToken())
    installFetch()
    const renderErrors = await captureRender(
      <MemoryRouter initialEntries={['/profile']}>
        <Profile />
      </MemoryRouter>,
      250,
    )
    out('H5_RENDER_ERRORS', renderErrors.length)

    // 「加入商户」行（合并后仍有 1 条待处理邀请）。
    await waitFor(() => expect(screen.getByText('加入商户')).toBeTruthy())
    const joinRowBadge = rowBadge('加入商户')
    out('H5_JOIN_ROW_BADGE', joinRowBadge)

    // 打开弹窗：只有 1 条岗位条目。
    fireEvent.click(screen.getByText('加入商户'))
    await waitFor(() => expect(screen.getAllByText('接受').length).toBe(1))
    const inviteRows = screen.getAllByText('接受').length
    out('H5_INVITE_ROWS', inviteRows)

    const bodyText = document.body.textContent || ''
    const merchantOK = bodyText.includes('卡丹萨') ? 1 : 0
    const siteRoleOK = bodyText.includes('卡丹萨西铁营 · 网点员工') ? 1 : 0
    const rawLeak = RAW_CODE_RE.test(bodyText) ? 1 : 0
    out('H5_MODAL_MERCHANT', merchantOK)
    out('H5_MODAL_SITE_ROLE', siteRoleOK)
    out('H5_MODAL_RAW_CODE', rawLeak)

    // 底栏「我的」角标 = 2(未读) + 1(邀请) + 3(待支付) + 2(服务中) = 8
    await waitFor(() => expect(navBadge('我的')).toBe(8))
    const badge = navBadge('我的')
    out('H5_NAV_BADGE', badge)

    expect(inviteRows).toBe(1)
    expect(joinRowBadge).toBe(1)
    expect(merchantOK).toBe(1)
    expect(siteRoleOK).toBe(1)
    expect(rawLeak).toBe(0)
    expect(badge).toBe(8)
    expect(renderErrors.length).toBe(0)
  })

  it('TestH5PrefixRed_3087 proves the pre-fix forms are rejected', async () => {
    // 修前角标公式（员工恒 0 / 顾客只取未读）→ 顾客得 2，与修后期望 8 不同。
    const legacyProfileBadge = (isStaff, unreadCount) => (isStaff ? 0 : unreadCount)
    const legacyCustomer = legacyProfileBadge(false, 2)
    const legacyStaff = legacyProfileBadge(true, 2)
    const customerNow = profileBadgeTotal({
      isStaff: false,
      unreadCount: 2,
      pendingInviteCount: 1,
      orderCounts: { reserved: 3, in_lease: 2 },
    })
    const staffNow = profileBadgeTotal({
      isStaff: true,
      isTech: true,
      unreadCount: 2,
      pendingInviteCount: 1,
      pendingQuoteCount: 2,
    })
    const navRed = legacyCustomer !== customerNow && legacyStaff !== staffNow

    // 修前形态（后端未合并 → 每条邀请一行）时弹窗会渲染 2 条：本文件的 1 条断言必红。
    installFetch({ list: [MERGED_LIST[0], { ...MERGED_LIST[0], id: 'inv-merchant', site_id: null, name: '卡丹萨', role_label: '商户成员' }] })
    window.localStorage.setItem('token', customerToken())
    renderProfile()
    await waitFor(() => expect(screen.getByText('加入商户')).toBeTruthy())
    fireEvent.click(screen.getByText('加入商户'))
    await waitFor(() => expect(screen.getAllByText('接受').length).toBe(2))
    const unmergedRows = screen.getAllByText('接受').length
    const rowsRed = unmergedRows !== 1

    out('H5_PREFIX_RED', navRed && rowsRed ? 1 : 0)
    out('H5_PREFIX_RED_ROWS', unmergedRows)
    expect(navRed && rowsRed).toBe(true)
  })
})
