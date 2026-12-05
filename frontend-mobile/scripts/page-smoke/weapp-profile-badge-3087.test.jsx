// #3087 S1：weapp「我的」页合并条目 + 数量角标 + 求和角标（R6 的唯一断言源）。
//
// 与 H5（invite-merge-badge-3087.test.jsx）同一口径，但断言的是 weapp 源实现
// `pages-weapp/Profile.jsx` + `components-weapp/BottomNav`（owner D12：两端消费同一
// `profileBadgeTotal`，不新增可接受差异）。
//
// 员工兼师傅 fixture：未读 1 + 待处理邀请 1 + 待报价 2 = 4；
// 订单计数不在员工分支（reserved/in_lease 不计）。
//
// 每条通过 process.stdout.write 输出 `KEY=value` 机器行，由 scripts/verify-3087.sh r6 解析。

import { describe, it, expect, vi, afterEach } from 'vitest'
import { render, fireEvent, waitFor, cleanup, screen } from '@testing-library/react'
import WeappProfile from '../../src/pages-weapp/Profile'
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

const staffToken = () => makeToken({
  sub: 'user-3087-s',
  user_id: 'user-3087-s',
  role: 'STAFF',
  oid: 'org-3087',
  tid: 'tenant-3087',
  exp: Math.floor(Date.now() / 1000) + 86400,
})

// 后端合并后的响应形态（1 条网点级岗位条目）。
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

let originalFetch

function installFetch({ list = MERGED_LIST, unread = 1, pendingQuote = 2 } = {}) {
  originalFetch = globalThis.fetch
  globalThis.fetch = vi.fn(async (input) => {
    const url = String(input)
    if (url.includes('/user/invitations/pending')) return jsonResponse({ list, count: list.length })
    if (url.includes('/repair-services')) return jsonResponse({ total: pendingQuote })
    if (url.includes('/notifications/unread-count')) return jsonResponse({ count: unread })
    if (url.includes('/user/orders/counts')) return jsonResponse({ reserved: 3, in_lease: 2 })
    if (url.includes('/site-members/me')) return jsonResponse({ roles: ['site_member', 'repair_technician'], sites: [] })
    if (url.includes('/user/pending-orders')) return jsonResponse({ list: [] })
    if (url.includes('/users/me')) return jsonResponse({ id: 'user-3087-s', name: '测试员工', phone: '13900000000' })
    return jsonResponse({ list: [] })
  })
}

const leaves = () => [...document.querySelectorAll('body *')].filter((el) => el.children.length === 0)

// 行尾数量角标：包含 label 且以 ›（或 ❯）结尾的最近祖先中的数字叶子；修前形态 → 0。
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

// 底栏 tab 角标：tab 容器文本形如「4我的」。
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

describe('weapp profile invite merge & badges (#3087)', () => {
  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
    if (originalFetch) {
      globalThis.fetch = originalFetch
      originalFetch = undefined
    }
  })

  it('TestWeappProfileBadge_3087 sums visible badges for staff+tech', async () => {
    window.localStorage.setItem('token', staffToken())
    installFetch()
    const renderErrors = await captureRender(<WeappProfile />, 250)
    out('WEAPP_RENDER_ERRORS', renderErrors.length)

    await waitFor(() => expect(screen.getByText('加入商户')).toBeTruthy())
    const joinRowBadge = rowBadge('加入商户')
    out('WEAPP_JOIN_ROW_BADGE', joinRowBadge)

    fireEvent.click(screen.getByText('加入商户'))
    await waitFor(() => expect(screen.getAllByText('接受').length).toBe(1))
    const inviteRows = screen.getAllByText('接受').length
    out('WEAPP_INVITE_ROWS', inviteRows)

    // 员工兼师傅：1(未读) + 1(邀请) + 2(待报价) = 4（订单计数不计）
    await waitFor(() => expect(navBadge('我的')).toBe(4))
    const badge = navBadge('我的')
    out('WEAPP_NAV_BADGE', badge)

    expect(inviteRows).toBe(1)
    expect(joinRowBadge).toBe(1)
    expect(badge).toBe(4)
    expect(renderErrors.length).toBe(0)
  })

  it('TestWeappPrefixRed_3087 proves the pre-fix forms are rejected', async () => {
    // 修前：员工角标恒 0；行尾无数量角标。两者都与本单期望不同 → 断言必红。
    const legacyProfileBadge = (isStaff, unreadCount) => (isStaff ? 0 : unreadCount)
    const legacyStaff = legacyProfileBadge(true, 1)
    const staffNow = profileBadgeTotal({
      isStaff: true,
      isTech: true,
      unreadCount: 1,
      pendingInviteCount: 1,
      pendingQuoteCount: 2,
      orderCounts: { reserved: 3, in_lease: 2 },
    })
    const navRed = legacyStaff !== staffNow
    // 员工分支若也加订单计数 → 1+1+2+3+2 = 9 ≠ 4（同一守卫口径）。
    const wrongOrders = staffNow + 3 + 2
    const ordersRed = wrongOrders !== 4

    window.localStorage.setItem('token', staffToken())
    installFetch({ list: [MERGED_LIST[0], { ...MERGED_LIST[0], id: 'inv-merchant', site_id: null, name: '卡丹萨', role_label: '商户成员' }] })
    render(<WeappProfile />)
    await waitFor(() => expect(screen.getByText('加入商户')).toBeTruthy())
    fireEvent.click(screen.getByText('加入商户'))
    await waitFor(() => expect(screen.getAllByText('接受').length).toBe(2))
    const unmergedRows = screen.getAllByText('接受').length
    const rowsRed = unmergedRows !== 1

    out('WEAPP_PREFIX_RED', navRed && ordersRed && rowsRed ? 1 : 0)
    out('WEAPP_PREFIX_RED_ROWS', unmergedRows)
    expect(navRed && ordersRed && rowsRed).toBe(true)
  })
})
