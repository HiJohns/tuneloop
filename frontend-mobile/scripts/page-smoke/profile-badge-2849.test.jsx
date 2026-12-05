// #2849 R5（页面级）：weapp「我的」徽标必须消费 JWT `role`。
//
// 报障场景（预生产真机 = weapp）：商户级技师 relation `role=repair_technician`、
// `functional_roles` 为空、无 `site_members` 行 → `/site-members/me` 返回 `roles=[]`。
// 旧实现把空数组直接传给 `identityBadgeText({ roles })`（空数组为 truthy）→ 回退
// 「员工」，与 H5（吃 `jwtRole`）不一致，也与 docs/spec/ui/ui.md §2.5a 的
// 「商户级技师显示『维修师傅』，不得回退成『员工』」相悖。
//
// 验收：`render(` weapp Profile 页面 + DOM 断言 —— 徽标恰为「卡丹萨 · 维修师傅」，
// 且不存在「卡丹萨 · 员工」。
//
// 机器可判定 token（scripts/verify-2849.sh r5）：
//
//	WEAPP_BADGE_TECH=1
//	WEAPP_BADGE_FALLBACK_EMPLOYEE=0
import { describe, it, expect, vi } from 'vitest'
import { render, screen, waitFor } from '@testing-library/react'

import WeappProfile from '../../src/pages-weapp/Profile'

const out = (line) => process.stdout.write(`${line}\n`)

function json(data) {
  return {
    ok: true,
    status: 200,
    headers: { get: () => 'application/json' },
    json: async () => ({ code: 20000, data, message: 'success' }),
    text: async () => JSON.stringify({ code: 20000, data }),
    clone() { return this },
  }
}

// JWT: 商户级技师（role=repair_technician，oid 指向商户组织）。
function merchantTechToken() {
  const payload = {
    sub: 'user-1',
    user_id: 'user-1',
    id: 'user-1',
    role: 'repair_technician',
    oid: 'merchant-org-1',
    tid: 'tenant-1',
    exp: Math.floor(Date.now() / 1000) + 86400,
  }
  return `smoke.${btoa(JSON.stringify(payload))}.signature`
}

describe('weapp「我的」徽标按组织域渲染 (#2849 R5 页面级)', () => {
  it('TestWeappProfileBadgeMerchantTech2849', async () => {
    const token = merchantTechToken()
    window.localStorage.setItem('token', token)
    window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))

    globalThis.fetch = vi.fn(async (input) => {
      const url = String(input)
      // 商户级技师：无网点角色行（roles=[]），这正是旧实现回退「员工」的输入。
      if (url.includes('/site-members/me')) return json({ roles: [], sites: [] })
      if (url.includes('/users/me')) {
        return json({
          id: 'user-1',
          name: '技师甲',
          nickname: '技师甲',
          tenant_name: '卡丹萨',
          site_name: '',
          role: 'repair_technician',
        })
      }
      if (url.includes('/user/orders/counts')) return json({})
      if (url.includes('/user/invitations/pending')) return json({ list: [] })
      if (url.includes('/repair-services')) return json({ list: [], total: 0 })
      if (url.includes('/notifications') || url.includes('/unread')) return json({ total: 0, list: [] })
      return json({ list: [] })
    })

    render(<WeappProfile />)

    await waitFor(() => {
      expect(document.body.textContent).toContain('技师甲')
    })

    const badgeTech = screen.queryAllByText('卡丹萨 · 维修师傅').length > 0 ? 1 : 0
    const badgeFallbackEmployee = screen.queryAllByText('卡丹萨 · 员工').length > 0 ? 1 : 0
    const body = document.body.textContent || ''

    out(`WEAPP_BADGE_TECH=${badgeTech}`)
    out(`WEAPP_BADGE_FALLBACK_EMPLOYEE=${badgeFallbackEmployee}`)
    out(`WEAPP_BADGE_SAMPLE=${badgeTech === 1 ? '卡丹萨 · 维修师傅' : (body.includes('卡丹萨 · 员工') ? '卡丹萨 · 员工' : 'MISSING')}`)

    expect(badgeTech).toBe(1)
    expect(badgeFallbackEmployee).toBe(0)
  }, 20000)
})
