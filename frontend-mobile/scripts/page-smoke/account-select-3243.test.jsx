// #3243 R4：身份选择页真实 render（jsdom + DOM 断言）。
//
// 页面必须**按服务端给的顺序渲染**（D2：排序是服务端的唯一职责，前端不得重排），
// 命中 `login_context` 的行显示「当前身份」徽标 + 按钮「当前」（不可再点），
// 维修师仍为独立一行（不得并成「员工兼技师」）。
//
// fixture 的 contexts 顺序**故意不是 rank 顺序**（顾客排第一）：任何前端重排
// （按 rank 稳定排序 / 按 rank+label 排序）都会得到与 RENDER_ORDER 不同的序列，
// 因此「前端不得重排」这条断言是可失败的（#3243 Round 1 审计 Bug 2）。
//
// 机器可判定 token（scripts/verify-3243.sh r4）：
//
//	ITEMS=4
//	CURRENT_BADGE=1
//	CURRENT_ROW_LABEL=卡丹萨西铁营
//	CURRENT_BUTTON=当前
//	TECH_ITEM=1
//	MERGED_ITEM=0
//	RENDER_ORDER=顾客>卡丹萨>海淀店>卡丹萨西铁营
import { describe, it, expect } from 'vitest'
import { render, screen, waitFor } from '@testing-library/react'
import AccountSelect from '../../src/pages-weapp/account-select/AccountSelect'

const out = (line) => process.stdout.write(`${line}\n`)

const accounts = [
  {
    user_id: 'user-1',
    name: '员工甲',
    is_customer: false,
    // 故意打乱：顾客在前、维修师在员工前 → 前端一旦重排，渲染顺序立刻与 RENDER_ORDER 不符。
    contexts: [
      { type: 'customer', label: '顾客' },
      { type: 'org', org_id: 'org-3', org_name: '卡丹萨', role: 'repair_technician', functional_roles: [], label: '卡丹萨' },
      { type: 'org', org_id: 'org-1', org_name: '海淀店', role: 'site_admin', functional_roles: ['site_admin'], label: '海淀店' },
      { type: 'org', org_id: 'org-2', org_name: '卡丹萨西铁营', role: 'site_member', functional_roles: ['site_member'], label: '卡丹萨西铁营' },
    ],
  },
]

const seed = () => {
  window.sessionStorage.setItem('wx_accounts_prefetched', JSON.stringify({
    accounts,
    exchange_token: 'exchange-3243',
    ts: Date.now(),
  }))
}

const rowLabels = ['海淀店', '卡丹萨西铁营', '卡丹萨', '顾客']

const renderedOrder = () => Array.from(document.querySelectorAll('*'))
  .filter((el) => el.children.length === 0 && rowLabels.includes((el.textContent || '').trim()))
  .map((el) => el.textContent.trim())
  .join('>')

describe('身份选择页展示口径 (#3243 R4)', () => {
  it('TestAccountSelectCurrentIdentity3243', async () => {
    seed()
    window.localStorage.setItem('login_context', JSON.stringify({ type: 'org', context: 'org-2' }))

    render(<AccountSelect />)

    await waitFor(() => {
      expect(screen.getByText('卡丹萨西铁营')).toBeTruthy()
    })

    const body = document.body.textContent || ''
    // 每行一个按钮（登录/当前）；行数 = 服务端 contexts 数。
    const buttons = screen.queryAllByText(/^(登录|当前)$/)
    const badges = screen.queryAllByText('当前身份')
    const currentButtons = screen.queryAllByText('当前')

    // 当前身份行：从徽标向上找到同时含本行 label 的容器。
    let currentRowLabel = 'MISSING'
    let node = badges[0] ? badges[0] : null
    while (node) {
      const text = node.textContent || ''
      if (text.includes('当前身份') && text.includes('卡丹萨西铁营')) { currentRowLabel = '卡丹萨西铁营'; break }
      node = node.parentElement
    }

    // 维修师独立一行（不得出现同一叶子节点同时含员工与维修师职位）。
    const merged = Array.from(document.querySelectorAll('*')).filter((el) => {
      const t = el.textContent || ''
      return t.includes('网点管理员') && t.includes('维修师傅') && el.children.length === 0
    }).length

    const techItem = body.includes('维修师傅') ? 1 : 0
    const order = renderedOrder()

    out(`ITEMS=${buttons.length}`)
    out(`CURRENT_BADGE=${badges.length}`)
    out(`CURRENT_ROW_LABEL=${currentRowLabel}`)
    out(`CURRENT_BUTTON=${currentButtons.length === 1 ? '当前' : 'MISSING'}`)
    out(`TECH_ITEM=${techItem}`)
    out(`MERGED_ITEM=${merged}`)
    out(`RENDER_ORDER=${order}`)

    expect(buttons.length).toBe(4)
    expect(badges.length).toBe(1)
    expect(currentButtons.length).toBe(1)
    expect(currentRowLabel).toBe('卡丹萨西铁营')
    expect(techItem).toBe(1)
    expect(merged).toBe(0)
    // 页面渲染顺序 = 服务端给的顺序（不得前端重排）。
    expect(order).toBe('顾客>卡丹萨>海淀店>卡丹萨西铁营')
  })

  it('TestAccountSelectWithoutLoginContext3243', async () => {
    // 无 login_context（首次登录 / 历史会话）→ 不显示徽标，行为与今天一致。
    seed()
    render(<AccountSelect />)

    await waitFor(() => {
      expect(screen.getByText('卡丹萨西铁营')).toBeTruthy()
    })

    const badges = screen.queryAllByText('当前身份')
    const buttons = screen.queryAllByText(/^(登录|当前)$/)
    out(`NO_LOGIN_CURRENT_BADGE=${badges.length}`)
    out(`NO_LOGIN_ITEMS=${buttons.length}`)
    expect(badges.length).toBe(0)
    expect(buttons.length).toBe(4)
  })
})
