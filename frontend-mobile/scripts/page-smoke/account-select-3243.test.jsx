// #3243 R5：登录点选择页真实 render（jsdom + render/fireEvent/screen DOM 断言）。
//
// 口径（docs/evidence/3243/plan.md D1–D6）：登录时选择的是**登录点**，不是身份。
// 页面必须：
//   1. 按 D3 顺序渲染（rank 升序 → label 码点序 → user_id）——顾客恒在最后；
//   2. 徽标优先用服务端 `role_badges`，字段缺失时回退 identityRoleText（旧服务端）；
//   3. 命中本地 `login_context` 的行显示「当前登录点」徽标 + 按钮「当前」，点击**不发起登录**；
//   4. 比较器幂等（同集合重复/逆序排序结果一致）；
//   5. #2849 回归：按组织域拆分的两条登录点不得合并、职位仍由 role ∪ fn_roles 产出。
//
// 机器可判定 token（scripts/verify-3243.sh r5）：
//
//	UI_ITEMS=4
//	UI_CUSTOMER_LAST=1
//	UI_CURRENT_BADGE=1
//	UI_CURRENT_BUTTON=1
//	UI_CURRENT_NOOP=1
//	UI_BADGE_TEXT=1
//	UI_BADGE_FALLBACK=1
//	UI_COMPARATOR_IDEMPOTENT=1
//	UI_REGRESSION=1
//	UI_CROSS_ACCOUNT_ORDER=1
//	UI_RANK_NULL_FALLBACK=1
import { describe, it, expect } from 'vitest'
import { render, screen, fireEvent, waitFor } from '@testing-library/react'
import AccountSelect from '../../src/pages-weapp/account-select/AccountSelect'
import {
  sortLoginPoints,
  compareLoginPoints,
  buildLoginPoints,
  loginPointRank,
} from '../../src/utils/accountSelect.mjs'

const out = (line) => process.stdout.write(`${line}\n`)

// 服务端顺序**故意不是规范序**（顾客置首、组织乱序），其中 org-C 不带 role_badges
// （模拟旧服务端），org-A 的徽标含全部角色（员工 · 维修师傅）。
const accounts = [
  {
    user_id: 'user-1',
    name: '员工甲',
    is_customer: false,
    contexts: [
      { type: 'customer', label: '顾客', rank: 1, role_badges: ['顾客'] },
      { type: 'org', org_id: 'org-C', org_name: '卡丹萨', role: 'repair_technician', functional_roles: [], label: '卡丹萨', rank: 0 },
      { type: 'org', org_id: 'org-A', org_name: '西铁营店', role: 'STAFF', functional_roles: ['repair_technician'], label: '西铁营店', rank: 0, role_badges: ['员工', '维修师傅'] },
      { type: 'org', org_id: 'org-B', org_name: '海淀店', role: 'ADMIN', functional_roles: [], label: '海淀店', rank: 0, role_badges: ['网点管理员'] },
    ],
  },
]

const seed = (payload = accounts) => {
  window.sessionStorage.setItem('wx_accounts_prefetched', JSON.stringify({
    accounts: payload,
    exchange_token: 'exchange-3243',
    ts: Date.now(),
  }))
}

// 规范序（D3）：卡丹萨 (U+5361) < 海淀店 (U+6D77) < 西铁营店 (U+897F) < 顾客。
const expectedOrder = ['卡丹萨', '海淀店', '西铁营店', '顾客']

const rowOf = (label) => {
  let node = screen.getByText(label)
  while (node && !(node.textContent || '').includes('登录') && !(node.textContent || '').includes('当前')) {
    node = node.parentElement
  }
  return node
}

const renderedLabels = () => Array.from(document.querySelectorAll('div'))
  .map((el) => {
    const spans = el.querySelectorAll(':scope > span')
    if (spans.length === 0) return ''
    return (spans[0].textContent || '').trim()
  })

describe('登录点选择页展示口径 (#3243 R5)', () => {
  it('TestAccountSelectLoginPoints3243', async () => {
    // #3601: these legacy wx-account fixtures are unauthenticated; clear the shared token.
    window.localStorage.removeItem('token')
    seed()
    window.localStorage.setItem('login_context', JSON.stringify({ type: 'org', context: 'org-C' }))

    render(<AccountSelect />)

    await waitFor(() => {
      expect(screen.getByText('西铁营店')).toBeTruthy()
    })

    const body = document.body.textContent || ''
    const buttons = screen.queryAllByText(/^(登录|当前)$/)
    const currentBadges = screen.queryAllByText('当前登录点')
    const currentButtons = screen.queryAllByText('当前')

    out(`UI_ITEMS=${buttons.length}`)
    out(`UI_CURRENT_BADGE=${currentBadges.length}`)
    out(`UI_CURRENT_BUTTON=${currentButtons.length}`)

    expect(buttons.length).toBe(4)
    expect(currentBadges.length).toBe(1)
    expect(currentButtons.length).toBe(1)

    // 1) 顺序 = 规范序（顾客最后）。
    const labels = renderedLabels().filter((t) => expectedOrder.includes(t))
    const dedup = labels.filter((t, i) => labels.indexOf(t) === i)
    const customerLast = dedup.length === 4 && dedup[3] === '顾客' ? 1 : 0
    out(`UI_CUSTOMER_LAST=${customerLast}`)
    expect(dedup).toEqual(expectedOrder)
    expect(customerLast).toBe(1)

    // 2) 徽标：服务端 role_badges 原样渲染（含多角色并集）。
    const badgeText = (body.includes('员工 · 维修师傅') && body.includes('网点管理员')) ? 1 : 0
    out(`UI_BADGE_TEXT=${badgeText}`)
    expect(badgeText).toBe(1)

    // 3) 缺失 role_badges → 回退 identityRoleText（org-C 是技师，不是「员工身份」）。
    const fallbackRow = rowOf('卡丹萨')
    const fallbackText = (fallbackRow && fallbackRow.textContent || '').trim()
    const badgeFallback = (fallbackText.includes('维修师傅') && !fallbackText.includes('员工身份')) ? 1 : 0
    out(`UI_BADGE_FALLBACK=${badgeFallback}`)
    expect(badgeFallback).toBe(1)

    // 4) 当前登录点行点击不发请求（不重复登录）。
    const fetchMock = global.fetch
    const callsBefore = fetchMock.mock.calls.length
    fireEvent.click(rowOf('卡丹萨'))
    const selectCalls = fetchMock.mock.calls
      .slice(callsBefore)
      .filter((args) => String(args[0]).includes('/auth/wx-login-select')).length
    const noop = selectCalls === 0 ? 1 : 0
    out(`UI_CURRENT_NOOP=${noop}`)
    expect(noop).toBe(1)

    // 5) 比较器幂等：重复排序 / 逆序输入得到同一序列。
    const points = buildLoginPoints(accounts)
    const once = sortLoginPoints(points).map((p) => p.key).join('|')
    const twice = sortLoginPoints(sortLoginPoints(points)).map((p) => p.key).join('|')
    const reversed = sortLoginPoints(points.slice().reverse()).map((p) => p.key).join('|')
    const idempotent = (once === twice && once === reversed) ? 1 : 0
    out(`UI_COMPARATOR_IDEMPOTENT=${idempotent}`)
    expect(idempotent).toBe(1)

    // 顺序必须与比较器一致（页面不得自排第二套序）。
    const byComparator = sortLoginPoints(points).map((p) => p.label)
    expect(byComparator).toEqual(expectedOrder)
    expect(compareLoginPoints(sortLoginPoints(points)[0], sortLoginPoints(points)[0])).toBe(0)
  })

  it('TestAccountSelectWithoutLoginContext3243', async () => {
    // 无 login_context（首次登录 / 历史会话）→ 不显示徽标，行为与今天一致。
    window.localStorage.removeItem('token')
    seed()
    render(<AccountSelect />)

    await waitFor(() => {
      expect(screen.getByText('西铁营店')).toBeTruthy()
    })

    const badges = screen.queryAllByText('当前登录点')
    const buttons = screen.queryAllByText(/^(登录|当前)$/)
    out(`UI_NO_LOGIN_CURRENT_BADGE=${badges.length}`)
    out(`UI_NO_LOGIN_ITEMS=${buttons.length}`)
    expect(badges.length).toBe(0)
    expect(buttons.length).toBe(4)
  })

  it('TestAccountSelectDomainIdentitiesRegression3243', async () => {
    // #2849 回归：按组织域拆分的两条登录点不得合并，职位仍由 role ∪ fn_roles 产出。
    window.localStorage.removeItem('token')
    const domainAccounts = [
      {
        user_id: 'user-1',
        name: '员工甲',
        is_customer: false,
        contexts: [
          { type: 'org', org_id: 'site-org-1', role: 'ADMIN', functional_roles: ['site_admin'], label: '卡丹萨 · 卡丹萨西铁营', rank: 0 },
          { type: 'org', org_id: 'merchant-org-1', role: 'repair_technician', functional_roles: [], label: '卡丹萨', rank: 0 },
        ],
      },
      {
        user_id: 'user-2',
        name: '顾客乙',
        is_customer: true,
        contexts: [{ type: 'customer', label: '顾客', rank: 1 }],
      },
    ]
    window.sessionStorage.setItem('wx_accounts_prefetched', JSON.stringify({
      accounts: domainAccounts,
      exchange_token: 'exchange-3243-regression',
      ts: Date.now(),
    }))

    render(<AccountSelect />)

    await waitFor(() => {
      expect(screen.getByText('卡丹萨 · 卡丹萨西铁营')).toBeTruthy()
    })

    const body = document.body.textContent || ''
    const merged = Array.from(document.querySelectorAll('*')).filter((el) => {
      const t = el.textContent || ''
      return t.includes('网点管理员') && t.includes('维修师傅') && el.children.length === 0
    }).length
    const items = screen.queryAllByText(/^(登录|当前)$/)
    const regression = (
      items.length === 3
      && merged === 0
      && body.includes('网点管理员')
      && body.includes('维修师傅')
      && !body.includes('员工身份')
    ) ? 1 : 0
    out(`UI_REGRESSION=${regression}`)
    expect(regression).toBe(1)
  })

  it('TestAccountSelectCrossAccountOrder3243', async () => {
    window.localStorage.removeItem('token')
    // #3243 R5（Rev 3 观察项 2）：两账户平铺后必须按**全局**规范序渲染，
    // 不得按 accounts[] 分块呈现（账户块序与规范序相反）。
    const crossAccounts = [
      {
        user_id: 'user-x',
        name: '员工甲',
        is_customer: false,
        contexts: [
          { type: 'customer', label: '顾客', rank: 1, role_badges: ['顾客'] },
          { type: 'org', org_id: 'org-z', org_name: '西铁营店', role: 'STAFF', functional_roles: [], label: '西铁营店', rank: 0, role_badges: ['员工'] },
        ],
      },
      {
        user_id: 'user-y',
        name: '员工乙',
        is_customer: false,
        contexts: [
          { type: 'org', org_id: 'org-a', org_name: '卡丹萨', role: 'ADMIN', functional_roles: [], label: '卡丹萨', rank: 0, role_badges: ['网点管理员'] },
        ],
      },
    ]
    window.sessionStorage.setItem('wx_accounts_prefetched', JSON.stringify({
      accounts: crossAccounts,
      exchange_token: 'exchange-3243-cross',
      ts: Date.now(),
    }))

    render(<AccountSelect />)

    await waitFor(() => {
      expect(screen.getByText('西铁营店')).toBeTruthy()
    })

    const labels = renderedLabels().filter((t) => ['卡丹萨', '西铁营店', '顾客'].includes(t))
    const dedup = labels.filter((t, i) => labels.indexOf(t) === i)
    // 规范序：卡丹萨 < 西铁营店 < 顾客（顾客恒最后）；分块渲染会得到西铁营店在前。
    const crossOrder = (dedup.length === 3 && dedup.join('|') === '卡丹萨|西铁营店|顾客') ? 1 : 0
    out(`UI_CROSS_ACCOUNT_ORDER=${crossOrder}`)
    expect(dedup).toEqual(['卡丹萨', '西铁营店', '顾客'])
    expect(crossOrder).toBe(1)

    // 比较器本身也必须是跨账户的全局序（页面与契约同源）。
    const flat = sortLoginPoints(buildLoginPoints(crossAccounts)).map((p) => p.label)
    expect(flat).toEqual(['卡丹萨', '西铁营店', '顾客'])
  })

  it('TestLoginPointRankNullFallback3243', () => {
    // #3243 D3（Rev 3 观察项 1）：`rank` 为 null/undefined 才按 type 回退；
    // 旧实现 `Number(null) === 0` 会把顾客判成组织档（本用例即负例探针）。
    const customerNull = loginPointRank({ rank: null, type: 'customer' })
    const orgNull = loginPointRank({ rank: null, type: 'org' })
    const customerUndefined = loginPointRank({ type: 'customer' })
    const explicitCustomer = loginPointRank({ rank: 1, type: 'customer' })
    const explicitOrg = loginPointRank({ rank: 0, type: 'org' })
    const rankNullOK = (
      customerNull === 1
      && orgNull === 0
      && customerUndefined === 1
      && explicitCustomer === 1
      && explicitOrg === 0
    ) ? 1 : 0
    out(`UI_RANK_NULL_FALLBACK=${rankNullOK}`)
    expect(customerNull).toBe(1)
    expect(orgNull).toBe(0)
    expect(rankNullOK).toBe(1)
  })
})
