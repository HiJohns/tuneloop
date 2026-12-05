// #3084 R1：支付页与归还页辅助说明文案的渲染样式契约。
//
// 断言的用户契约（Accepted Plan #3084 §B1–B4 + Decision Lock D1/D2/D3/D4/D7）：
//   1. 两处提示与下单页共用 #3081 的 `noticeStyles.mjs` 同一 base：
//      13px / 500 / `20px` / `#C21838`（target_semantics）；
//   2. 支付页两个押金分支（押金扣除 / 快递到付）各渲染 1 个提示叶子，文案互不相同；
//   3. 归还页提示是 card 的唯一子节点，`marginTop` 必须显式为 0（留白由 `p-4` 提供）；
//   4. 修后不得残留旧形态（18px 行高 / `#ef4444` / 未设字号）；
//   5. 同一判定函数对修前形态必须判假（避免断言恒真）。
//
// jsdom 不做布局：本文件证明**显式样式契约**（渲染后的内联 style），不是像素几何；
// weapp 编译产物存活由 scripts/verify-3084.sh r2 承担。
// 证据 token 走 process.stdout（page-smoke 的 setup 已 mock console.log）。
import { describe, it, expect, afterEach, beforeEach } from 'vitest'
import { render, cleanup, waitFor } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { customerToken } from './mock-platform'

const emit = (token) => process.stdout.write(`${token}\n`)

const PAY_PREFIX = '尊敬的顾客您好，乐器往返物流费需您承担'
const RETURN_PREFIX = '尊敬的顾客您好，感谢您选择'
// 两个押金分支的判别串（互斥文案），用于证明分支确实分流。
const PAY_BRANCH_DEPOSIT = '乐器寄出时的物流费届时将从您的押金中扣除'
const PAY_BRANCH_COD = '乐器寄出时我们将选择快递到付且保价'

// #2964：支付页/归还页属顾客域（默认 token 是员工），本文件显式声明顾客身份。
const useCustomerToken = () => {
  window.localStorage.setItem('token', customerToken())
  window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
}

// jsdom 会把 `#C21838` 序列化成 `rgb(194, 24, 56)`；两种形态都接受（同一归一化）。
const normColor = (value) => {
  const raw = String(value || '').trim().toLowerCase()
  if (!raw) return ''
  const rgb = raw.match(/^rgba?\((\d+)[,\s]+(\d+)[,\s]+(\d+)/)
  if (rgb) {
    return [rgb[1], rgb[2], rgb[3]]
      .map(n => Number(n).toString(16).padStart(2, '0'))
      .join('')
      .toUpperCase()
  }
  const hex = raw.replace('#', '')
  return /^[0-9a-f]{6}$/.test(hex) ? hex.toUpperCase() : raw.toUpperCase()
}

const styleOf = (el) => ({
  display: el.style.display,
  fontSize: el.style.fontSize,
  fontWeight: el.style.fontWeight,
  lineHeight: el.style.lineHeight,
  color: normColor(el.style.color),
  textAlign: el.style.textAlign,
  marginTop: el.style.marginTop,
})

// 共享 base：字号 / 字重 / 行高 / 颜色四项相等（D1）。
const isNoticeBase = (s) => s.fontSize === '13px'
  && s.fontWeight === '500'
  && s.lineHeight === '20px'
  && s.color === 'C21838'

const baseOf = (s) => `${s.fontSize}|${s.fontWeight}|${s.lineHeight}|${s.color}`

// 修前形态（D7 historical_baseline，只用于负例自证伪与残留计数）。
const isOldShape = (s) => s.color === 'EF4444'
  || s.fontSize !== '13px'
  || s.lineHeight === '18px'
  || s.lineHeight === '1.625'

// 取以 prefix 开头的最深 span（页面里父级 Text 也会包含同样文案）。
const leavesByPrefix = (prefix) => {
  const all = Array.from(document.body.querySelectorAll('span'))
    .filter(el => (el.textContent || '').trim().startsWith(prefix))
  return all.filter(el => !Array.from(el.querySelectorAll('span'))
    .some(child => (child.textContent || '').trim().startsWith(prefix)))
}

// 以包装 fetch 覆盖 /pay/calculate 的押金字段（共享夹具原值 details.deposit = 10000）。
const withDepositOverride = (deposit) => {
  const original = globalThis.fetch
  globalThis.fetch = async (input, init) => {
    if (!String(input).includes('/pay/calculate')) return original(input, init)
    const base = await original(input, init)
    const body = await base.json()
    return {
      ...base,
      json: async () => ({
        ...body,
        data: { ...body.data, details: { ...body.data.details, deposit } },
      }),
    }
  }
  return () => { globalThis.fetch = original }
}

const renderPayment = async (deposit) => {
  const restore = withDepositOverride(deposit)
  try {
    window.history.replaceState({}, '', '/weapp-payment?type=rent&id=order-1')
    const { default: Page } = await import('../../src/pages-weapp/payment/Payment')
    render(
      <MemoryRouter initialEntries={['/weapp-payment?type=rent&id=order-1']}>
        <Routes>
          <Route path="/weapp-payment" element={<Page />} />
        </Routes>
      </MemoryRouter>
    )
    await waitFor(() => {
      expect(document.body.textContent).toContain(PAY_PREFIX)
    })
    const leaves = leavesByPrefix(PAY_PREFIX)
    const snapshot = {
      styles: leaves.map(styleOf),
      texts: leaves.map(el => (el.textContent || '').trim()),
    }
    cleanup()
    return snapshot
  } finally {
    restore()
  }
}

const renderReturn = async () => {
  window.history.replaceState({}, '', '/return?order_id=order-1&instrument=inst-1')
  const { default: Page } = await import('../../src/pages/ReturnConfirm')
  render(
    <MemoryRouter initialEntries={['/return?order_id=order-1&instrument=inst-1']}>
      <Routes>
        <Route path="/return" element={<Page />} />
      </Routes>
    </MemoryRouter>
  )
  await waitFor(() => {
    expect(document.body.textContent).toContain(RETURN_PREFIX)
  })
  const leaves = leavesByPrefix(RETURN_PREFIX)
  const snapshot = { styles: leaves.map(styleOf) }
  cleanup()
  return snapshot
}

describe('支付页/归还页提示样式契约 (#3084 R1)', () => {
  beforeEach(() => {
    useCustomerToken()
  })
  afterEach(() => {
    cleanup()
  })

  it('R1-1 支付页两个押金分支 + 归还页：共享 base + 归还页零上间距', async () => {
    const depositSite = await renderPayment(10000)
    const codSite = await renderPayment(0)
    const returnSite = await renderReturn()

    const payStyles = [...depositSite.styles, ...codSite.styles]
    const payTexts = [...depositSite.texts, ...codSite.texts]
    const paySites = payStyles.length
    const payBranchDistinct = depositSite.texts.length === 1
      && codSite.texts.length === 1
      && depositSite.texts[0].includes(PAY_BRANCH_DEPOSIT)
      && codSite.texts[0].includes(PAY_BRANCH_COD)
      && depositSite.texts[0] !== codSite.texts[0]
    const returnSites = returnSite.styles.length

    const payFont13 = paySites > 0 && payStyles.every(s => s.fontSize === '13px')
    const payLine20 = paySites > 0 && payStyles.every(s => s.lineHeight === '20px')
    const payColorBrand = paySites > 0 && payStyles.every(s => s.color === 'C21838')
    const payWeight500 = paySites > 0 && payStyles.every(s => s.fontWeight === '500')
    const payAlignLeft = paySites > 0 && payStyles.every(s => s.textAlign === 'left' && s.display === 'block')

    const returnFont13 = returnSites > 0 && returnSite.styles.every(s => s.fontSize === '13px')
    const returnLine20 = returnSites > 0 && returnSite.styles.every(s => s.lineHeight === '20px')
    const returnColorBrand = returnSites > 0 && returnSite.styles.every(s => s.color === 'C21838')
    const returnWeight500 = returnSites > 0 && returnSite.styles.every(s => s.fontWeight === '500')
    // D2：归还页提示是卡片唯一子节点，上间距必须为 0（不得照搬 base 的 8px）。
    const returnGapZero = returnSites > 0 && returnSite.styles.every(s => s.marginTop === '0px')

    // D1：两处四项逐项相等（同一 base，无本地副本）。
    const sharedBaseSame = paySites > 0
      && returnSites > 0
      && new Set([...payStyles, ...returnSite.styles].map(baseOf)).size === 1

    // 修后不得残留旧形态。
    const oldRedSites = [...payStyles, ...returnSite.styles].filter(isOldShape).length

    expect(paySites, `PAY_NOTICE_SITES 应为 2（两个押金分支各 1），实际 ${paySites}`).toBe(2)
    expect(payBranchDistinct, '支付页两个押金分支必须渲染互不相同的文案').toBe(true)
    expect(payFont13, '支付页提示字号必须为 13px').toBe(true)
    expect(payLine20, "支付页提示行高必须为 '20px'").toBe(true)
    expect(payColorBrand, '支付页提示颜色必须为 #C21838').toBe(true)
    expect(payWeight500, '支付页提示字重必须为 500').toBe(true)
    expect(payAlignLeft, '支付页提示必须左对齐且块级').toBe(true)
    expect(returnSites, `RETURN_NOTICE_SITES 应为 1，实际 ${returnSites}`).toBe(1)
    expect(returnFont13, '归还页提示字号必须为 13px').toBe(true)
    expect(returnLine20, "归还页提示行高必须为 '20px'").toBe(true)
    expect(returnColorBrand, '归还页提示颜色必须为 #C21838').toBe(true)
    expect(returnWeight500, '归还页提示字重必须为 500').toBe(true)
    expect(returnGapZero, '归还页提示上间距必须为 0px').toBe(true)
    expect(sharedBaseSame, '支付页与归还页必须共用同一 base').toBe(true)
    expect(oldRedSites, `不得残留旧形态（18px 行高 / #ef4444 / 未设字号），实际 ${oldRedSites}`).toBe(0)

    emit(`PAY_NOTICE_SITES=${paySites}`)
    emit(`PAY_BRANCH_DISTINCT=${payBranchDistinct ? 1 : 0}`)
    emit(`PAY_FONT_13=${payFont13 ? 1 : 0}`)
    emit(`PAY_LINE_20=${payLine20 ? 1 : 0}`)
    emit(`PAY_COLOR_BRAND=${payColorBrand ? 1 : 0}`)
    emit(`PAY_WEIGHT_500=${payWeight500 ? 1 : 0}`)
    emit(`PAY_ALIGN_LEFT=${payAlignLeft ? 1 : 0}`)
    emit(`RETURN_NOTICE_SITES=${returnSites}`)
    emit(`RETURN_FONT_13=${returnFont13 ? 1 : 0}`)
    emit(`RETURN_LINE_20=${returnLine20 ? 1 : 0}`)
    emit(`RETURN_COLOR_BRAND=${returnColorBrand ? 1 : 0}`)
    emit(`RETURN_WEIGHT_500=${returnWeight500 ? 1 : 0}`)
    emit(`RETURN_GAP_ZERO=${returnGapZero ? 1 : 0}`)
    emit(`SHARED_BASE_SAME=${sharedBaseSame ? 1 : 0}`)
    emit(`OLD_RED_SITES=${oldRedSites}`)
  })

  it('R1-2 负例自证伪：修前形态必须被同一判定函数判假', () => {
    render(
      <div style={{ display: 'flex', flexDirection: 'column' }}>
        {/* 修前支付页形态：18px 行高 + #ef4444 */}
        <span style={{ fontSize: 13, color: '#ef4444', fontWeight: 500, lineHeight: '18px', display: 'block', textAlign: 'left', marginTop: 8 }}>
          {PAY_PREFIX}，乐器寄出时我们将选择快递到付且保价。
        </span>
        {/* 修前归还页形态：未设字号 + 1.625 倍行高 + #ef4444 */}
        <span style={{ display: 'block', color: '#ef4444', fontWeight: 500, lineHeight: 1.625 }}>
          {RETURN_PREFIX}云租吧的乐器，乐器寄回时请优先选择顺丰快递并保价。
        </span>
      </div>
    )
    const oldPay = leavesByPrefix(PAY_PREFIX).map(styleOf)
    const oldReturn = leavesByPrefix(RETURN_PREFIX).map(styleOf)
    expect(oldPay.length).toBe(1)
    expect(oldReturn.length).toBe(1)
    expect(isNoticeBase(oldPay[0])).toBe(false)
    expect(isNoticeBase(oldReturn[0])).toBe(false)
    expect(oldPay.filter(isOldShape).length).toBe(1)
    expect(oldReturn.filter(isOldShape).length).toBe(1)
    cleanup()
    emit('NAIVE_SELFTEST_RED=1')
  })
})
