// #2849 R4：身份选择页按组织域渲染两条可独立选择的身份（jsdom 真实 render + DOM 断言）。
//
// 输入 fixture（服务端 `contexts[]` 形态）：
//   - 网点域：org_id=site、role=ADMIN、functional_roles=[site_admin]、label=卡丹萨 · 卡丹萨西铁营
//   - 商户域：org_id=merchant、role=repair_technician、functional_roles=[]、label=卡丹萨
//   - 顾客：type=customer
//
// 验收：副标题吃 `role` ∪ `functional_roles`（商户技师不得回退成「员工身份」）、
// 两条身份不得合并、顾客身份被加职位判红。
//
// 机器可判定 token（scripts/verify-2849.sh r4）：
//
//	ITEMS=3
//	ITEM_SITE_LABEL=卡丹萨 · 卡丹萨西铁营
//	ITEM_MERCHANT_LABEL=卡丹萨
//	ITEM_MERCHANT_ROLE=维修师傅
//	ITEM_SITE_ROLE=网点管理员
//	MERGED_ITEM=0
//	CUSTOMER_ROLE=顾客身份
import { describe, it, expect } from 'vitest'
import { render, screen, waitFor } from '@testing-library/react'
import AccountSelect from '../../src/pages-weapp/account-select/AccountSelect'

const out = (line) => process.stdout.write(`${line}\n`)

const accounts = [
  {
    user_id: 'user-1',
    name: '员工甲',
    is_customer: false,
    contexts: [
      {
        type: 'org',
        org_id: 'site-org-1',
        role: 'ADMIN',
        functional_roles: ['site_admin'],
        label: '卡丹萨 · 卡丹萨西铁营',
      },
      {
        type: 'org',
        org_id: 'merchant-org-1',
        role: 'repair_technician',
        functional_roles: [],
        label: '卡丹萨',
      },
    ],
  },
  {
    user_id: 'user-2',
    name: '顾客乙',
    is_customer: true,
    contexts: [{ type: 'customer', label: '顾客' }],
  },
]

describe('身份选择按组织域拆分 (#2849 R4)', () => {
  it('TestAccountSelectRendersDomainIdentities2849', async () => {
    // #3601: legacy wx-account fixture is unauthenticated; clear the shared token.
    window.localStorage.removeItem('token')
    window.sessionStorage.setItem('wx_accounts_prefetched', JSON.stringify({
      accounts,
      exchange_token: 'exchange-2849',
      ts: Date.now(),
    }))

    render(<AccountSelect />)

    await waitFor(() => {
      expect(screen.getByText('卡丹萨 · 卡丹萨西铁营')).toBeTruthy()
      expect(screen.getByText('卡丹萨')).toBeTruthy()
    })

    const body = document.body.textContent || ''
    const items = screen.queryAllByText(/网点管理员|维修师傅|顾客身份/)
    const merged = Array.from(document.querySelectorAll('*')).filter((el) => {
      const t = el.textContent || ''
      return t.includes('网点管理员') && t.includes('维修师傅') && el.children.length === 0
    }).length

    out(`ITEMS=${items.length}`)
    out(`ITEM_SITE_LABEL=${body.includes('卡丹萨 · 卡丹萨西铁营') ? '卡丹萨 · 卡丹萨西铁营' : 'MISSING'}`)
    out(`ITEM_MERCHANT_LABEL=${body.includes('卡丹萨') ? '卡丹萨' : 'MISSING'}`)
    out(`ITEM_MERCHANT_ROLE=${body.includes('维修师傅') ? '维修师傅' : 'MISSING'}`)
    out(`ITEM_SITE_ROLE=${body.includes('网点管理员') ? '网点管理员' : 'MISSING'}`)
    out(`MERGED_ITEM=${merged}`)
    out(`CUSTOMER_ROLE=${body.includes('顾客身份') ? '顾客身份' : 'MISSING'}`)

    expect(items.length).toBe(3)
    expect(merged).toBe(0)
    expect(body).not.toContain('员工身份')
  })
})
