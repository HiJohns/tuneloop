// #3402：会员费支付页「VIP 权益」提示卡渲染契约（H5 + weapp + 回退 + 红绿）。
//
// 断言口径（Accepted Plan #3402 R1–R4）：
//   R1 H5 会员费页：服务端 150 / 0.5 → 标题 + 获赠 150 赠点 + 50%；
//      只请求一次 /api/user/points/balance，不再请求裸 /api/user/points。
//   R2 weapp 会员费页：同一组件同一数值/同文案，错误路由调用为 0。
//   R3 回退：接口 500 或 data 缺字段 → 标题/静态行保留、两个数值行消失、
//      console.warn 显式记录（含 membership-benefits），不发明 99 / 0.3。
//   R4 红绿：同 fixture 下修复前形态（字面量 99 + 裸 /user/points）渲染 99 且
//      错误路由 1 次；修复版渲染 150 且错误路由 0 次（证明判据可被证伪）。
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, cleanup, waitFor, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { useState, useEffect } from 'react'
import { apiFetch } from '../../src/services/api'
import { env } from '../../src/platform'
import { customerToken } from './mock-platform'

const emit = (token) => process.stdout.write(`${token}\n`)

const jsonResponse = (payload, status = 200) => ({
  ok: status < 400,
  status,
  headers: { get: () => 'application/json' },
  json: async () => payload,
  text: async () => JSON.stringify(payload),
  clone() { return this },
})

const useCustomerToken = () => {
  window.localStorage.setItem('token', customerToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

// 包装 fetch：记录所有 URL，对指定路由返回自定义响应，其余交回 setup 的桩。
const installBenefitFetch = (handler) => {
  const original = globalThis.fetch
  const calls = []
  globalThis.fetch = async (input, init) => {
    const url = String(input)
    calls.push(url)
    const custom = await handler(url, init)
    if (custom) return custom
    return original(input, init)
  }
  return {
    calls,
    restore: () => { globalThis.fetch = original },
  }
}

const balanceHandler = (url) => {
  if (url.endsWith('/api/user/points/balance')) {
    return jsonResponse({
      code: 20000,
      data: { promo_points: 9900, max_pay_ratio: 0.5, membership_gift_points: 150 },
    })
  }
  return null
}

const cardTokens = (prefix, calls) => {
  const text = document.body.textContent || ''
  const title = text.includes('成为 VIP 会员后，你将获得以下权益：') ? 1 : 0
  const gift = (text.match(/获赠\s+(\d+(?:\.\d+)?)\s*赠点/) || [])[1] || '0'
  const ratio = (text.match(/每次最多抵扣租金的\s*(\d+)%/) || [])[1] || '0'
  const balanceCalls = calls.filter((u) => u.endsWith('/api/user/points/balance')).length
  const wrongCalls = calls.filter((u) => u.endsWith('/api/user/points')).length
  emit(`${prefix}_CARD_TITLE=${title}`)
  emit(`${prefix}_GIFT_POINTS=${gift}`)
  emit(`${prefix}_RATIO_PERCENT=${ratio}`)
  emit(`${prefix}_BALANCE_CALLS=${balanceCalls}`)
  emit(`${prefix}_WRONG_ROUTE_CALLS=${wrongCalls}`)
  return { title, gift, ratio, balanceCalls, wrongCalls }
}

// 修复前形态的内联副本（R4 红样本；仅测试文件内，不进入产品源码）。
function LegacyBenefitCard() {
  const [maxPayRatio, setMaxPayRatio] = useState(0.3)
  useEffect(() => {
    let cancelled = false
    ;(async () => {
      try {
        const resp = await apiFetch(`${env.apiBaseUrl}/user/points`)
        const result = await resp.json()
        if (!cancelled && result.code === 20000) {
          setMaxPayRatio(result.data?.max_pay_ratio ?? 0.3)
        }
      } catch {}
    })()
    return () => { cancelled = true }
  }, [])
  return (
    <div>
      <div>成为 VIP 会员后，你将获得以下权益：</div>
      <div>· 解锁全部乐器租赁服务</div>
      <div>
        <span>· 获赠 99 赠点，可用于抵扣租金</span>
        <span>（每次最多抵扣租金的 {Math.round((maxPayRatio || 0.3) * 100)}%）</span>
      </div>
    </div>
  )
}

describe('#3402 会员费权益卡', () => {
  afterEach(() => {
    cleanup()
  })

  it('R1 H5 会员费页：服务端值渲染 + 只请求 balance 路由', async () => {
    useCustomerToken()
    const { calls, restore } = installBenefitFetch(async (url) => balanceHandler(url))
    try {
      window.history.replaceState({}, '', '/payment?type=membership&amount=9900')
      const { default: Payment } = await import('../../src/pages/Payment')
      render(
        <MemoryRouter initialEntries={['/payment?type=membership&amount=9900']}>
          <Routes>
            <Route path="/payment" element={<Payment />} />
          </Routes>
        </MemoryRouter>
      )
      await waitFor(() => {
        expect(screen.getByText('成为 VIP 会员后，你将获得以下权益：')).toBeTruthy()
        expect(screen.getByText(/获赠\s+150\s+赠点/)).toBeTruthy()
      })
      const tokens = cardTokens('M3402_H5', calls)
      expect(tokens.title).toBe(1)
      expect(tokens.gift).toBe('150')
      expect(tokens.ratio).toBe('50')
      expect(tokens.balanceCalls).toBe(1)
      expect(tokens.wrongCalls).toBe(0)
    } finally {
      restore()
      cleanup()
    }
  })

  it('R2 weapp 会员费页：同一组件同一数值，错误路由彻底移除', async () => {
    useCustomerToken()
    const { calls, restore } = installBenefitFetch(async (url) => balanceHandler(url))
    try {
      window.history.replaceState({}, '', '/weapp-payment?type=membership&amount=99')
      const { default: Payment } = await import('../../src/pages-weapp/payment/Payment')
      render(
        <MemoryRouter initialEntries={['/weapp-payment?type=membership&amount=99']}>
          <Routes>
            <Route path="/weapp-payment" element={<Payment />} />
          </Routes>
        </MemoryRouter>
      )
      await waitFor(() => {
        expect(screen.getByText('成为 VIP 会员后，你将获得以下权益：')).toBeTruthy()
        expect(screen.getByText(/获赠\s+150\s+赠点/)).toBeTruthy()
      })
      const tokens = cardTokens('M3402_WEAPP', calls)
      expect(tokens.title).toBe(1)
      expect(tokens.gift).toBe('150')
      expect(tokens.ratio).toBe('50')
      expect(tokens.balanceCalls).toBe(1)
      expect(tokens.wrongCalls).toBe(0)
    } finally {
      restore()
      cleanup()
    }
  })

  it('R3 回退口径：500 与缺字段均隐藏数值行并显式 warn', async () => {
    const { default: MembershipBenefitsCard } = await import('../../src/components/MembershipBenefitsCard')
    const warnSpy = vi.spyOn(console, 'warn').mockImplementation(() => {})
    let mode = 'http500'
    const { restore } = installBenefitFetch(async (url) => {
      if (!url.endsWith('/api/user/points/balance')) return null
      if (mode === 'http500') return jsonResponse({ code: 40000, message: 'mock error' }, 500)
      return jsonResponse({ code: 20000, data: {} })
    })
    try {
      let titleOk = 1
      let giftLineHits = 0
      let ratioLineHits = 0
      let warnOk = 1

      for (const nextMode of ['http500', 'empty']) {
        mode = nextMode
        warnSpy.mockClear()
        render(<MembershipBenefitsCard />)
        await waitFor(() => {
          expect(warnSpy).toHaveBeenCalled()
        })
        if (!(document.body.textContent || '').includes('成为 VIP 会员后，你将获得以下权益：')) titleOk = 0
        if (screen.queryByText(/获赠/)) giftLineHits += 1
        if (screen.queryByText(/每次最多抵扣租金的/)) ratioLineHits += 1
        const warned = warnSpy.mock.calls.some((args) => String(args[0]).includes('membership-benefits'))
        if (!warned) warnOk = 0
        cleanup()
      }

      emit(`M3402_FALLBACK_CARD_TITLE=${titleOk}`)
      emit(`M3402_FALLBACK_GIFT_LINE=${giftLineHits ? 1 : 0}`)
      emit(`M3402_FALLBACK_RATIO_LINE=${ratioLineHits ? 1 : 0}`)
      emit(`M3402_FALLBACK_WARN=${warnOk}`)
      expect(titleOk).toBe(1)
      expect(giftLineHits).toBe(0)
      expect(ratioLineHits).toBe(0)
      expect(warnOk).toBe(1)
    } finally {
      restore()
      warnSpy.mockRestore()
      cleanup()
    }
  })

  it('R4 红绿实证：修前形态判红，修复版判绿', async () => {
    useCustomerToken()
    const { default: MembershipBenefitsCard } = await import('../../src/components/MembershipBenefitsCard')

    // 红：修前形态（字面量 99 + 裸 /user/points）。
    const legacyFetch = installBenefitFetch(async () => null)
    try {
      render(<LegacyBenefitCard />)
      await waitFor(() => {
        expect(document.body.textContent || '').toContain('获赠 99 赠点')
      })
      const text = document.body.textContent || ''
      const legacyGift = (text.match(/获赠\s+(\d+)\s+赠点/) || [])[1] || '0'
      const legacyWrongCalls = legacyFetch.calls.filter((u) => u.endsWith('/api/user/points')).length
      emit(`M3402_RG_LEGACY_GIFT_TEXT=${legacyGift}`)
      emit(`M3402_RG_LEGACY_WRONG_ROUTE=${legacyWrongCalls}`)
      expect(legacyGift).toBe('99')
      expect(legacyWrongCalls).toBe(1)
    } finally {
      legacyFetch.restore()
      cleanup()
    }

    // 绿：修复版（服务端 150 / 0.5）。
    const fixedFetch = installBenefitFetch(async (url) => balanceHandler(url))
    try {
      render(<MembershipBenefitsCard />)
      await waitFor(() => {
        expect(screen.getByText(/获赠\s+150\s+赠点/)).toBeTruthy()
      })
      const text = document.body.textContent || ''
      const fixedGift = (text.match(/获赠\s+(\d+)\s+赠点/) || [])[1] || '0'
      const fixedWrongCalls = fixedFetch.calls.filter((u) => u.endsWith('/api/user/points')).length
      emit(`M3402_RG_FIXED_GIFT_TEXT=${fixedGift}`)
      emit(`M3402_RG_FIXED_WRONG_ROUTE=${fixedWrongCalls}`)
      expect(fixedGift).toBe('150')
      expect(fixedWrongCalls).toBe(0)
    } finally {
      fixedFetch.restore()
      cleanup()
    }
  })
})
