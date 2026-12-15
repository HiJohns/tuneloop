// #3400 R5: 红绿实证 —— 机械剔除 `#3400-BEGIN … #3400-END` 区间后的页面副本必须判红。
//
// 本文件是 `*.spec.jsx`（不匹配 `npm run smoke` 的 `*.test.jsx`），由
// `scripts/verify-3400.sh r5` 显式运行：
//   1. 生成 `src/pages/PaymentAuditDefect.jsx`（删除会员费装载分支，其余逐字节不变）；
//   2. `M3400_DEFECT_MODE=defect` → 断言「会员费页不得请求 /pay/calculate」→ **期望失败**
//      （缺陷副本回落到 calculate，正是 #3400 的修前形态）；
//   3. `M3400_DEFECT_MODE=fixed` → 同一断言对真实 `Payment.jsx` **期望通过**。
//
// 因此该断言集合可判红：缺陷版 rc != 0，修复版 rc == 0。
import { describe, it, expect } from 'vitest'
import { render, cleanup, waitFor } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { customerToken } from './mock-platform'

const MODE = process.env.M3400_DEFECT_MODE === 'fixed' ? 'fixed' : 'defect'

const emit = (token, value) => process.stdout.write(`${token}=${value}\n`)

const okJson = (payload) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => payload,
  text: async () => JSON.stringify(payload),
  clone() { return this },
})

const instrumentFetch = () => {
  const original = globalThis.fetch
  const record = { calculate: 0 }
  globalThis.fetch = async (input, init) => {
    const url = String(input)
    if (url.includes('/pay/calculate')) {
      record.calculate += 1
      // 生产后端对 membership 的实际响应：default 分支 40002。
      return okJson({ code: 40002, message: '不支持的计算类型，请检查后重试' })
    }
    return original(input, init)
  }
  return { record, restore: () => { globalThis.fetch = original } }
}

describe('M3400R5 会员费装载分支红绿实证', () => {
  it(`M3400R5-1 ${MODE}: 会员费页不得回落到 /pay/calculate`, async () => {
    window.localStorage.setItem('token', customerToken())
    window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
    const { record, restore } = instrumentFetch()
    try {
      const mod = MODE === 'defect'
        ? await import('../../src/pages/PaymentAuditDefect')
        : await import('../../src/pages/Payment')
      const Page = mod.default
      window.history.replaceState({}, '', '/payment?type=membership&amount=9900')
      render(
        <MemoryRouter initialEntries={['/payment?type=membership&amount=9900']}>
          <Routes>
            <Route path="/payment" element={<Page />} />
          </Routes>
        </MemoryRouter>
      )
      await waitFor(() => expect(document.body.textContent).not.toContain('加载中...'))
      // 数据 effect 是异步的：给未被 await 的 calculate 请求一个落盘点。
      await new Promise(resolve => { setTimeout(resolve, 80) })

      emit(`${MODE}_calculate_calls`, record.calculate)

      expect(
        record.calculate,
        MODE === 'defect'
          ? '缺陷副本（无会员费装载分支）必须回落到 /pay/calculate → 本断言判红'
          : '修复版必须不请求 /pay/calculate'
      ).toBe(0)
    } finally {
      restore()
      cleanup()
    }
  })
})
