// #3227 R1：维修师列表卡片新布局（108px 头像 + 3 行 craft 固定槽位 + 按句截断 4 行简介 +
// 底部通栏「维修师详情」；整卡不可点）—— jsdom 真实渲染 + fireEvent 交互。
//
// 断言的用户面契约（Accepted Plan #3227 规格表 #1–#5 + Decision Lock D2/D3/D4/D5/D6）：
//   1. 每张卡片恰 3 个 craft 槽位（filled + empty = 3），数据 2/1/4 条时 filled 分别为 2/1/3；
//   2. 整卡无 onClick：点卡片主体路由不变；唯一入口是底部按钮 → /tech-detail?technician_id=…
//   3. 头像 108px（有图 = <img>，无图 = 占位块），旧 `›` 箭头消失；
//   4. 简介 `-webkit-line-clamp: 4` + `max-height:72px`；
//   5. `summarizePlainText` 按句截断（不切半句/不切半个拉丁词），非法 maxChars fail-open。
//
// jsdom 不做布局计算：「108px」「4 行」证明的是**样式契约**与文本截断语义，不是像素位置；
// 产物存活由 scripts/verify-3227.sh r4 的 weapp 编译产物探针承担。
// 证据 token 走 process.stdout（page-smoke 的 setup 已 mock console.log）。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, fireEvent, cleanup, waitFor } from '@testing-library/react'
import { MemoryRouter, Routes, Route, useLocation } from 'react-router-dom'
import TechList from '../../src/pages/TechList'
import { summarizePlainText } from '../../src/utils/content'
import { customerToken } from './mock-platform'

const emit = (token) => process.stdout.write(`${token}\n`)

// 夹具：3 张卡片覆盖 experience 2 / 1 / 4 条、有图 / 无图、多句 / 单句超长 bio。
const TECH_FIXTURES = [
  {
    technician_id: 'tech-1',
    name: '张鸿波',
    avatar_thumb: '/uploads/media/zhang_thumb.jpg',
    experience: JSON.stringify([
      { craft: '提琴制作与维修', years: 26 },
      { craft: '琴弓更换弓毛', years: 26 },
    ]),
    bio: '<p>张鸿波，毕业于中央音乐学院提琴制作中心，师承国际提琴制作大师郑荃教授，从事提琴制作、修复与声学调试工作。提琴制作 26 年。</p>',
  },
  {
    technician_id: 'tech-2',
    name: '李敏',
    avatar_thumb: null,
    experience: [{ craft: '钢琴', years: 12 }],
    bio: '<p>钢琴维修 12 年，熟悉施坦威、雅马哈立式与三角钢琴调律、击弦机整修，可提供琴房长期保养。</p>',
  },
  {
    technician_id: 'tech-3',
    name: '陈志远',
    experience: [
      { craft: '琴颈校正', years: 8 },
      { craft: '指板更换', years: 8 },
      { craft: '音柱调整', years: 8 },
      { craft: '上门维修', years: 8 },
    ],
    bio: '<p>小提琴维修 8 年，2 级技工，擅长琴颈校正、指板更换、音柱调整与整体手感调校，并可提供上门维修与长期保养方案以及跨城寄修服务与到店急修加急通道</p>',
  },
]

const jsonResponse = (data) => ({
  ok: true,
  status: 200,
  headers: { get: () => 'application/json' },
  json: async () => ({ code: 20000, data, message: 'success' }),
  text: async () => JSON.stringify({ code: 20000, data, message: 'success' }),
  clone() { return this },
})

const installTechFetch = () => {
  const mock = vi.fn(async (input) => {
    const url = String(input)
    if (url.includes('/common/repair-technicians/active-session-count')) {
      return jsonResponse({ count: 2 })
    }
    if (url.includes('/common/repair-technicians')) {
      return jsonResponse({ list: TECH_FIXTURES })
    }
    return jsonResponse({ list: [] })
  })
  vi.stubGlobal('fetch', mock)
  return mock
}

// 导航探针（沿用 cart-item-nav-2963 的 useLocation 手法）：回读 pathname+search。
const Probe = () => {
  const location = useLocation()
  return <div data-testid="probe-route">{`${location.pathname}${location.search}`}</div>
}

const renderTechList = () => render(
  <MemoryRouter initialEntries={['/tech-list']}>
    <Routes>
      <Route path="/tech-list" element={<TechList />} />
      <Route path="/tech-detail" element={<Probe />} />
    </Routes>
  </MemoryRouter>
)

const route = (container) => container.querySelector('[data-testid="probe-route"]')?.textContent
const cards = (container) => Array.from(container.querySelectorAll('[data-testid="tech-card"]'))
const slotsOf = (card) => Array.from(card.querySelectorAll('[data-testid="tech-craft-slot"]'))
const emptySlotsOf = (card) => Array.from(card.querySelectorAll('[data-testid="tech-craft-slot-empty"]'))
const biosOf = (container) => Array.from(container.querySelectorAll('[data-testid="tech-bio"]'))
const lineClamp = (el) => el.style.getPropertyValue('-webkit-line-clamp') || el.style.webkitLineClamp || ''

const renderReady = async () => {
  // 渲染期异常计数：window 'error' + render 抛错都算（负例：渲染抛错 → >0）。
  let errors = 0
  const onError = () => { errors += 1 }
  window.addEventListener('error', onError)
  let utils
  try {
    utils = renderTechList()
    await waitFor(() => {
      expect(cards(utils.container).length).toBe(3)
    })
  } catch (e) {
    errors += 1
    throw e
  } finally {
    window.removeEventListener('error', onError)
  }
  emit(`R1_RENDER_ERRORS=${errors}`)
  emit(`R1_CARD_COUNT=${cards(utils.container).length}`)
  return utils
}

describe('维修师列表卡片新布局 (#3227 R1)', () => {
  beforeEach(() => {
    // 维修区属顾客域（#2050 员工只渲染空视图）→ 必须显式顾客身份。
    window.localStorage.setItem('token', customerToken())
    window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))
    installTechFetch()
  })
  afterEach(() => {
    cleanup()
    vi.unstubAllGlobals()
    vi.restoreAllMocks()
  })

  it('R1-1 每张卡片 3 个 craft 固定槽位，数据不足留空槽（2/1/4 条 → filled 2/1/3）', async () => {
    const { container } = await renderReady()
    const rendered = cards(container)
    const filled = rendered.map(card => slotsOf(card).length)
    const empty = rendered.map(card => emptySlotsOf(card).length)
    // 每卡槽位总数恒为 3（filled + empty），空槽只占高不留文案。
    filled.forEach((n, i) => {
      expect(n + empty[i]).toBe(3)
      emit(`R1_CRAFT_SLOTS_CARD${i + 1}=${n + empty[i]}`)
    })
    filled.forEach((n, i) => emit(`R1_CRAFT_FILLED_CARD${i + 1}=${n}`))
    expect(filled).toEqual([2, 1, 3])
    // 空槽必须是定高 20px 的空容器（原型 visibility:hidden 的跨端等价物）。
    emptySlotsOf(rendered[0]).forEach(slot => expect(slot.style.height).toBe('20px'))
    // 第 4 条 experience 不渲染（C3 只有 3 行）。
    expect(rendered[2].textContent).not.toContain('上门维修 8 年')
    // 槽位行高为 px 字符串（禁止 lineHeight 数字倍数陷阱）。
    slotsOf(rendered[0]).forEach(slot => expect(slot.style.lineHeight).toBe('20px'))
  })

  it('R1-2 整卡不可点：点卡片主体路由不变，唯一下沉入口是底部按钮', async () => {
    const { container } = await renderReady()
    const rendered = cards(container)
    // 每卡恰 1 个 CTA，文案「维修师详情」。
    rendered.forEach(card => {
      const ctas = Array.from(card.querySelectorAll('[data-testid="tech-detail-cta"]'))
      expect(ctas.length).toBe(1)
      expect(ctas[0].textContent.trim()).toBe('维修师详情')
    })
    emit('R1_CTA_COUNT_PER_CARD=1')

    fireEvent.click(rendered[0])
    // 整卡 onClick 已移除：点击卡片主体不得跳转（负例：保留 onClick → 1）。
    const navigatedAfterCardClick = container.querySelector('[data-testid="probe-route"]') ? 1 : 0
    emit(`R1_CARD_CLICK_NAV=${navigatedAfterCardClick}`)
    expect(navigatedAfterCardClick).toBe(0)

    fireEvent.click(rendered[0].querySelector('[data-testid="tech-detail-cta"]'))
    await waitFor(() => expect(route(container)).toBe('/tech-detail?technician_id=tech-1'))
    emit('R1_CTA_TARGET_OK=1')
  })

  it('R1-3 头像 108px（1 张有图 + 2 张占位），旧 › 箭头消失', async () => {
    const { container } = await renderReady()
    const images = Array.from(container.querySelectorAll('[data-testid="tech-avatar-img"]'))
    const placeholders = Array.from(container.querySelectorAll('[data-testid="tech-avatar-placeholder"]'))
    expect(images.length).toBe(1)
    expect(placeholders.length).toBe(2)
    expect(images[0].style.width).toBe('108px')
    expect(images[0].style.height).toBe('108px')
    expect(images[0].style.borderRadius).toBe('54px')
    placeholders.forEach(el => {
      expect(el.style.width).toBe('108px')
      expect(el.style.height).toBe('108px')
      expect(el.textContent).toContain('师')
    })
    emit('R1_AVATAR_IMG_108=1')
    emit('R1_AVATAR_PLACEHOLDER_108=2')

    // 整卡不再可点 → 旧右侧箭头必须是 0（负例：保留 `›` → 3）。
    const chevrons = (container.textContent.match(/›/g) || []).length
    emit(`R1_LEGACY_CHEVRON=${chevrons}`)
    expect(chevrons).toBe(0)
  })

  it('R1-4 简介 4 行上限：-webkit-line-clamp:4 + max-height:72px（3 张卡片）', async () => {
    const { container } = await renderReady()
    const bios = biosOf(container)
    expect(bios.length).toBe(3)
    let clamped = 0
    let maxHeight = 0
    bios.forEach(el => {
      if (lineClamp(el) === '4') clamped += 1
      if (el.style.maxHeight === '72px') maxHeight += 1
      expect(el.style.lineHeight).toBe('18px')
    })
    emit(`R1_BIO_CLAMP_4=${clamped}`)
    emit(`R1_BIO_MAX_H_72=${maxHeight}`)
    expect(clamped).toBe(3)
    expect(maxHeight).toBe(3)
  })

  it('R1-5 summarizePlainText：短文本原样、超长按句截断、单句硬截断、非法上限 fail-open', () => {
    // 短文本原样返回，不得追加省略号。
    expect(summarizePlainText('短简介。', 56)).toBe('短简介。')
    emit('R1_SUMMARY_SHORT_PASSTHROUGH=1')

    // 多句超长：截到 <= maxChars 的最后一个句末标点，去 '…' 后仍以句末标点结尾。
    const multi = '第一句话说明来历与师承关系。第二句话补充工龄与擅长工艺。第三句话再补充服务承诺与覆盖范围。'
    const sentenceCut = summarizePlainText(multi, 20)
    const sentenceBody = sentenceCut.endsWith('…') ? sentenceCut.slice(0, -1) : sentenceCut
    expect(sentenceCut.endsWith('…')).toBe(true)
    expect('。！？；!?;'.includes(sentenceBody.slice(-1))).toBe(true)
    expect(multi.startsWith(sentenceBody)).toBe(true)
    expect(sentenceBody.length).toBeGreaterThanOrEqual(10)
    emit('R1_SUMMARY_SENTENCE_ONLY=1')
    // 不得出现「半句」：硬切到 maxChars 会停在句中（此处第 20 字不在句末），
    // 而本实现停在句末标点之后。
    expect('。！？；!?;'.includes(multi.slice(0, 20).slice(-1))).toBe(false)
    expect('。！？；!?;'.includes(sentenceBody.slice(-1))).toBe(true)
    emit('R1_SUMMARY_NO_HALF_SENTENCE=1')

    // 单句无句末标点（C3 形态）：退化为硬截断，长度 = maxChars + 1（省略号）。
    const single = TECH_FIXTURES[2].bio
    const noTerminator = summarizePlainText(single, 56)
    expect(noTerminator.length).toBe(57)
    expect(noTerminator.endsWith('…')).toBe(true)
    emit('R1_SUMMARY_NO_TERMINATOR=1')

    // 拉丁长词：不得切在单词内部（截断点后一位必须是空白分隔）。
    const words = `${'word '.repeat(12)}extraordinarilylongtoken`
    const wordCut = summarizePlainText(words, 56)
    const wordBody = wordCut.slice(0, -1)
    expect(wordCut.endsWith('…')).toBe(true)
    expect(words.startsWith(wordBody)).toBe(true)
    expect(words[wordBody.length]).toBe(' ')
    emit('R1_SUMMARY_WORD_BOUNDARY=1')

    // 富文本入参：输出不含任何标签字符。
    const htmlCut = summarizePlainText(`<p>${'富文本摘要'.repeat(20)}</p>`, 30)
    expect(htmlCut.includes('<')).toBe(false)
    expect(htmlCut.includes('>')).toBe(false)
    emit('R1_SUMMARY_HTML_STRIPPED=1')

    // 非法上限 fail-open：返回全文，绝不静默变成空串。
    const full = summarizePlainText(single, 0)
    expect(full.length).toBeGreaterThan(56)
    expect(full.endsWith('…')).toBe(false)
    emit('R1_SUMMARY_FAILOPEN=1')

    // 全部探针：长度 <= maxChars + 1。
    expect(summarizePlainText(multi, 20).length).toBeLessThanOrEqual(21)
    expect(summarizePlainText(single, 56).length).toBeLessThanOrEqual(57)
    expect(summarizePlainText(words, 56).length).toBeLessThanOrEqual(57)
    emit('R1_SUMMARY_MAX_LEN=1')
  })
})
