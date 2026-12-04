// #3061: 「加入商户」弹窗的角色标签必须是中文用户名词。
//
// 缺陷形态：商户级邀请（kind=merchant_member / role=member）后端 role_label 回显英文
// `member`，前端 `invite.role_label || invite.role` 原样渲染 → 用户看到 `member`。
//
// 本文件是 R2 的唯一断言源：真实 `render(` 共享组件 JoinSiteModal（源码零改动），
// 逐条输出 `KEY=value` 机器行，由 scripts/verify-3061.sh r2 解析。

import { describe, it, expect, vi, afterEach } from 'vitest'
import { render, waitFor, cleanup, screen } from '@testing-library/react'
import JoinSiteModal from '../../src/components/JoinSiteModal'

const out = (key, value) => process.stdout.write(`${key}=${value}\n`)

const jsonResponse = (data) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => ({ code: 20000, data }),
  text: async () => '',
  clone() { return this },
})

// 与后端修后语义一致：商户级邀请（site_id 为空）只展示角色标签；
// 网点级邀请展示「网点名 · 角色标签」。
const MERCHANT_INVITE = {
  id: 'inv-merchant-3061',
  kind: 'merchant_member',
  site_id: null,
  name: '卡丹萨',
  merchant_name: '卡丹萨',
  role: 'member',
  role_label: '商户成员',
}

const SITE_INVITE = {
  id: 'inv-site-3061',
  kind: 'site_member',
  site_id: 'site-1',
  name: '西铁营店',
  merchant_name: '卡丹萨',
  role: 'site_member',
  role_label: '网点员工',
}

// 用户可见文案里禁止出现的 ASCII 业务码。
const RAW_CODE_RE = /(merchant_member|merchant_staff|platform_staff|repair_technician|site_member|member)/

let originalFetch

function installFetch(list) {
  originalFetch = globalThis.fetch
  globalThis.fetch = vi.fn(async (input) => {
    const url = String(input)
    if (url.includes('/user/invitations/pending')) return jsonResponse({ list })
    return jsonResponse({ list: [] })
  })
}

const bodyText = () => document.body.textContent || ''

describe('join-site modal role label (#3061)', () => {
  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
    if (originalFetch) {
      globalThis.fetch = originalFetch
      originalFetch = undefined
    }
  })

  it('TestJoinSiteModalRoleLabel_3061 renders 商户成员 / 网点员工 without raw codes', async () => {
    installFetch([MERCHANT_INVITE, SITE_INVITE])
    render(<JoinSiteModal visible onClose={() => {}} />)

    // 商户级：副标题就是中文角色标签（不再回显 `member`）。
    await waitFor(() => expect(screen.getByText('商户成员')).toBeTruthy())
    const merchantOK = screen.queryByText('商户成员') ? 1 : 0
    out('RENDER_MERCHANT_OK', merchantOK)

    // 网点级：网点名 · 角色标签。
    await waitFor(() => expect(bodyText()).toContain('西铁营店 · 网点员工'))
    const siteOK = bodyText().includes('西铁营店 · 网点员工') ? 1 : 0
    out('RENDER_SITE_OK', siteOK)

    // 负例：正文不得出现任何 ASCII 角色业务码（旧口径的 `member` 亦不得出现）。
    const rawLeak = RAW_CODE_RE.test(bodyText()) ? 1 : 0
    expect(rawLeak).toBe(0)
    out('RENDER_NO_RAW_CODE', rawLeak === 0 ? 1 : 0)

    expect(merchantOK).toBe(1)
    expect(siteOK).toBe(1)
  })

  it('TestJoinSiteModalRawLabelRed_3061 proves the pre-fix label is rejected', async () => {
    // 红证：桩数据换成修前形态（role_label 回显 risk=member）→ 同一断言必须判红。
    installFetch([{ ...MERCHANT_INVITE, role_label: 'member' }])
    render(<JoinSiteModal visible onClose={() => {}} />)

    await waitFor(() => expect(screen.getByText('member')).toBeTruthy())
    const rawLeak = RAW_CODE_RE.test(bodyText()) ? 1 : 0
    expect(rawLeak).toBe(1)
    expect(screen.queryByText('商户成员')).toBeNull()
    out('RENDER_OLD_LABEL_RED', rawLeak === 1 ? 1 : 0)
  })
})
