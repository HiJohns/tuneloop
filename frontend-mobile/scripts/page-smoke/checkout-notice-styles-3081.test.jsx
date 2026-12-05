// #3081 R1：下单页辅助文案（协议提示 / 物流费警示）统一样式契约。
//
// 断言的用户契约（Accepted Plan #3081 §B1–B5 + Decision Lock D1/D2/D3/D4/D8）：
//   1. 协议提示与物流费提示共用同一 base：13px / 500 / `20px` / `#C21838`；
//   2. 语义差异保留：协议提示居中、物流费左对齐；外边距方向不同；
//   3. weapp 协议提示的垂直间距只出现一次（Text `marginBottom: 8`，外层 View 无 marginBottom）；
//   4. 旧形态（12px / `#a1a1aa` / `1.625`；物流费 `#ef4444`）在修后产物中为 0；
//   5. 同一判定函数对修前形态必须判假（避免断言恒真）。
//
// jsdom 不做布局：本文件证明**显式样式契约**（渲染后的内联 style），不是像素几何；
// weapp 编译产物存活由 scripts/verify-3081.sh r2 承担。
// 证据 token 走 process.stdout（page-smoke 的 setup 已 mock console.log）。
import { describe, it, expect, afterEach, beforeEach } from 'vitest'
import { render, cleanup, waitFor } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { customerToken } from './mock-platform'

const emit = (token) => process.stdout.write(`${token}\n`)

const LEGAL_PREFIX = '下单之前请您仔细阅读'
const WARN_PREFIX = '尊敬的顾客您好，乐器往返物流费需您承担'

// #2964：下单页属顾客域（默认 token 是员工），本文件显式声明顾客身份。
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
  marginBottom: el.style.marginBottom,
})

// 共享 base：字号 / 字重 / 行高 / 颜色四项相等（D1）。
const isNoticeBase = (s) => s.fontSize === '13px'
  && s.fontWeight === '500'
  && s.lineHeight === '20px'
  && s.color === 'C21838'

// 修前形态（D8 historical_baseline，只用于负例自证伪与残留计数）。
const isOldGray = (s) => s.fontSize === '12px' || s.color === 'A1A1AA' || s.lineHeight === '1.625'
const isOldRed = (s) => s.color === 'EF4444' || s.fontSize !== '13px'

// 取以 prefix 开头的最深 span（页面里父级 Text 也会包含同样文案）。
const leavesByPrefix = (prefix) => {
  const all = Array.from(document.body.querySelectorAll('span'))
    .filter(el => (el.textContent || '').trim().startsWith(prefix))
  return all.filter(el => !Array.from(el.querySelectorAll('span'))
    .some(child => (child.textContent || '').trim().startsWith(prefix)))
}

const renderSite = async ({ entry, path, module }) => {
  window.history.replaceState({}, '', entry)
  const { default: Page } = await import(module)
  render(
    <MemoryRouter initialEntries={[entry]}>
      <Routes>
        <Route path={path} element={<Page />} />
      </Routes>
    </MemoryRouter>
  )
  await waitFor(() => {
    expect(document.body.textContent).toContain(LEGAL_PREFIX)
    expect(document.body.textContent).toContain(WARN_PREFIX)
  })
  const legal = leavesByPrefix(LEGAL_PREFIX)
  const warning = leavesByPrefix(WARN_PREFIX)
  const snapshot = {
    legal: legal.map(styleOf),
    warning: warning.map(styleOf),
    // 垂直间距归属：Text 自身 8px，外层容器不得再有 marginBottom（否则 weapp 8+8=16px）。
    legalParentMarginBottom: legal.map(el => (el.parentElement ? el.parentElement.style.marginBottom : 'MISSING')),
  }
  cleanup()
  return snapshot
}

const SITES = [
  { name: 'h5-single-deposit', entry: '/checkout?id=inst-1', path: '/checkout', module: '../../src/pages/Checkout', expectWarn: 1 },
  { name: 'h5-single-zero', entry: '/checkout?id=inst-zero', path: '/checkout', module: '../../src/pages/Checkout', expectWarn: 1 },
  { name: 'h5-batch', entry: '/checkout', path: '/checkout', module: '../../src/pages/Checkout', expectWarn: 1 },
  { name: 'weapp-single-deposit', entry: '/weapp-checkout?id=inst-1', path: '/weapp-checkout', module: '../../src/pages-weapp/Checkout', expectWarn: 1 },
  { name: 'weapp-single-zero', entry: '/weapp-checkout?id=inst-zero', path: '/weapp-checkout', module: '../../src/pages-weapp/Checkout', expectWarn: 1 },
  { name: 'weapp-batch', entry: '/weapp-checkout', path: '/weapp-checkout', module: '../../src/pages-weapp/Checkout', expectWarn: 1 },
]

describe('下单页提示统一样式契约 (#3081 R1)', () => {
  beforeEach(() => {
    useCustomerToken()
  })
  afterEach(() => {
    cleanup()
  })

  it('R1-1 六个渲染站点：共享 base + 语义差异（对齐/外边距）', async () => {
    const seen = []
    for (const site of SITES) {
      const snap = await renderSite(site)
      const legalCount = site.expectWarn === 1 && snap.legal.length
      expect(
        snap.warning.length,
        `${site.name}: 物流费提示叶子数应为 ${site.expectWarn}，实际 ${snap.warning.length}`
      ).toBe(site.expectWarn)
      expect(
        legalCount,
        `${site.name}: 协议提示叶子数应为 1，实际 ${snap.legal.length}`
      ).toBeTruthy()
      seen.push({ site: site.name, ...snap })
    }

    const legalSites = seen.reduce((n, s) => n + s.legal.length, 0)
    // 计划合同的 LEGAL_SITES=4 指「协议提示源码站点」：H5 单件 / H5 批量 / weapp 单件 /
    // weapp 批量（单件的两个押金分支渲染的是同一源码站点，不重复计数）；每个渲染站点
    // 仍必须各出现 1 个叶子（上面的逐站点断言），因此不降低覆盖。
    const legalSourceSites = new Set(
      seen.filter(s => s.legal.length > 0).map(s => `${s.site.split('-')[0]}:${s.site.includes('batch') ? 'batch' : 'single'}`)
    ).size
    const warnSites = seen.reduce((n, s) => n + s.warning.length, 0)
    const legalStyles = seen.flatMap(s => s.legal)
    const warnStyles = seen.flatMap(s => s.warning)

    // 协议提示：共享 base + 居中。
    const legalFont13 = legalStyles.length > 0 && legalStyles.every(s => s.fontSize === '13px')
    const legalLine20 = legalStyles.length > 0 && legalStyles.every(s => s.lineHeight === '20px')
    const legalColor = legalStyles.length > 0 && legalStyles.every(s => s.color === 'C21838')
    const legalAlign = legalStyles.length > 0 && legalStyles.every(s => s.textAlign === 'center' && s.display === 'block')

    // 物流费提示：共享 base + 左对齐。
    const warnFont13 = warnStyles.length > 0 && warnStyles.every(s => s.fontSize === '13px')
    const warnLine20 = warnStyles.length > 0 && warnStyles.every(s => s.lineHeight === '20px')
    const warnColor = warnStyles.length > 0 && warnStyles.every(s => s.color === 'C21838')
    const warnAlign = warnStyles.length > 0 && warnStyles.every(s => s.textAlign === 'left' && s.display === 'block')

    const weight500 = [...legalStyles, ...warnStyles].every(s => s.fontWeight === '500')

    // 同一 base：两组的字号/字重/行高/颜色逐项相等。
    const baseOf = (s) => `${s.fontSize}|${s.fontWeight}|${s.lineHeight}|${s.color}`
    const sharedBaseSame = legalStyles.length > 0
      && warnStyles.length > 0
      && new Set([...legalStyles, ...warnStyles].map(baseOf)).size === 1

    // weapp 垂直间距只出现一次：Text 自身 marginBottom=8px，外层容器无 marginBottom。
    const legalGapOnce = seen.every(s => s.legal.every((style, i) => (
      style.marginBottom === '8px'
      && (s.legalParentMarginBottom[i] === '' || s.legalParentMarginBottom[i] === '0px')
    )))

    // 物流费外边距仍为上 8px（语义保留）。
    const warnGapTop = warnStyles.every(s => s.marginTop === '8px')

    // 修后不得残留旧形态。
    const oldGraySites = legalStyles.filter(isOldGray).length
    const oldRedSites = warnStyles.filter(isOldRed).length

    // 断言（任一失配即失败，token 不会写出，runner 回落到 0）。
    expect(legalSourceSites, `LEGAL_SITES 应为 4，实际 ${legalSourceSites}`).toBe(4)
    expect(legalSites, `6 个渲染站点必须各出现 1 个协议提示叶子，实际 ${legalSites}`).toBe(6)
    expect(warnSites, `WARN_SITES 应为 6，实际 ${warnSites}`).toBe(6)
    expect(legalFont13, '协议提示字号必须为 13px').toBe(true)
    expect(legalLine20, "协议提示行高必须为 '20px'").toBe(true)
    expect(legalColor, '协议提示颜色必须为 #C21838').toBe(true)
    expect(legalAlign, '协议提示必须居中且块级').toBe(true)
    expect(warnFont13, '物流费提示字号必须为 13px').toBe(true)
    expect(warnLine20, "物流费提示行高必须为 '20px'").toBe(true)
    expect(warnColor, '物流费提示颜色必须为 #C21838').toBe(true)
    expect(warnAlign, '物流费提示必须左对齐且块级').toBe(true)
    expect(weight500, '两处字重必须为 500').toBe(true)
    expect(sharedBaseSame, '两处必须共用同一 base').toBe(true)
    expect(legalGapOnce, 'weapp 协议提示垂直间距只允许出现一次（8px）').toBe(true)
    expect(warnGapTop, '物流费提示外边距必须为上 8px').toBe(true)
    expect(oldGraySites, `不得残留旧的灰色 12px 协议提示形态（${oldGraySites}）`).toBe(0)
    expect(oldRedSites, `不得残留旧的 #ef4444 / 16px 物流费形态（${oldRedSites}）`).toBe(0)

    emit(`LEGAL_SITES=${legalSourceSites}`)
    emit(`WARN_SITES=${warnSites}`)
    emit(`LEGAL_FONT_13=${legalFont13 ? 1 : 0}`)
    emit(`LEGAL_LINE_20=${legalLine20 ? 1 : 0}`)
    emit(`LEGAL_COLOR_BRAND=${legalColor ? 1 : 0}`)
    emit(`LEGAL_ALIGN_CENTER=${legalAlign ? 1 : 0}`)
    emit(`WARN_FONT_13=${warnFont13 ? 1 : 0}`)
    emit(`WARN_LINE_20=${warnLine20 ? 1 : 0}`)
    emit(`WARN_COLOR_BRAND=${warnColor ? 1 : 0}`)
    emit(`WARN_ALIGN_LEFT=${warnAlign ? 1 : 0}`)
    emit(`BASE_WEIGHT_500=${weight500 ? 1 : 0}`)
    emit(`SHARED_BASE_SAME=${sharedBaseSame ? 1 : 0}`)
    emit(`LEGAL_GAP_ONCE=${legalGapOnce ? 1 : 0}`)
    emit(`OLD_GRAY_SITES=${oldGraySites}`)
    emit(`OLD_RED_SITES=${oldRedSites}`)
  })

  it('R1-2 负例自证伪：修前形态必须被同一判定函数判假', () => {
    render(
      <div style={{ display: 'flex', flexDirection: 'column' }}>
        <span style={{ display: 'block', textAlign: 'center', fontSize: 12, color: '#a1a1aa', lineHeight: 1.625 }}>
          {LEGAL_PREFIX}《租用服务协议》、《平台规则文档》、《乐器损耗与赔偿标准》细则
        </span>
        <span style={{ display: 'block', fontSize: 13, color: '#ef4444', fontWeight: 500, lineHeight: '18px' }}>
          {WARN_PREFIX}，乐器寄出时我们将选择顺丰快递到付且保价。
        </span>
      </div>
    )
    const oldLegal = leavesByPrefix(LEGAL_PREFIX).map(styleOf)
    const oldWarn = leavesByPrefix(WARN_PREFIX).map(styleOf)
    expect(oldLegal.length).toBe(1)
    expect(oldWarn.length).toBe(1)
    expect(isNoticeBase(oldLegal[0])).toBe(false)
    expect(isNoticeBase(oldWarn[0])).toBe(false)
    expect(oldLegal.filter(isOldGray).length).toBe(1)
    expect(oldWarn.filter(isOldRed).length).toBe(1)
    cleanup()
    emit('NAIVE_SELFTEST_RED=1')
  })
})
