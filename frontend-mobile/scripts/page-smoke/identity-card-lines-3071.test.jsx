// #3071 R1：编辑资料页实名认证「绿色已认证卡片」四行块级契约（真 render，非源码探针）。
//
// 缺陷：四个 <Text> 未显式 display:'block' → weapp <text> / H5 Taro shim <Text>→<span>
// 默认 inline，四段拼接成一行（Issue 截图逐字一致）。
// 本用例断言的是「用户可见文案 + 盒级契约」：
//   * 卡片内四行按序 = ✅ 已认证 / 姓名：… / 身份证：掩码 / 认证时间：…
//   * 每行 display === 'block'（块级计数 = 4；任一行回退到 inline → 计数降为 3）
//   * 负例一：不存在把「姓名：」与「身份证：」并到同一叶子文本单元的形态（禁止连写）
//   * 负例二：修前形态（四个无 display 的 Text）用同一守卫必须判红（自证伪）
//   * 双形态：env.isMiniProgram 真/假各渲染一轮（同一 .jsx，无平台分叉）
//
// 证据 runner：bash scripts/verify-3071.sh r1
import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest'
import { cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { View, Text } from '@tarojs/components'
import { captureRender } from './harness'

// env.isMiniProgram 必须在两轮渲染之间可切换：用 hoisted 可变状态 + getter，
// EditProfile 在导入时拿到的 env 对象因此始终读到当前值。
const { envState } = vi.hoisted(() => ({ envState: { isMiniProgram: false } }))

const USER_VERIFIED_FACE = {
  name: '林维训', nickname: '林维训', phone: '13800000000', email: 'a@b.c',
  id_photo_front: '/uploads/media/front.jpg',
  id_photo_back: '/uploads/media/back.jpg',
  face_verified: true,
  real_name: '林维训',
  // 后端 /users/me 已脱敏（maskIdCardNo），前端 maskIdCard 再跑一次是幂等的。
  id_card_no: '350*********3619',
  face_verified_at: '2026-12-05T03:57:00+08:00',
  id_verify_status: 'verified',
}

const apiFetch = vi.fn()
const dialogToast = vi.fn()

vi.mock('../../src/services/api', () => ({
  apiFetch: (...args) => apiFetch(...args),
  getToken: () => 'test-token',
  resolveErrorMessage: (resp, fallback) => fallback,
}))

vi.mock('../../src/platform', () => ({
  env: {
    apiBaseUrl: 'http://api.test',
    get isMiniProgram() { return envState.isMiniProgram },
  },
  dialog: { toast: (...args) => dialogToast(...args), confirm: async () => false },
  getInputValue: (e) => e?.target?.value ?? e?.detail?.value ?? '',
  storage: { get: () => null, set: () => {}, remove: () => {}, removeItem: () => {} },
  session: { get: () => null, set: () => {}, remove: () => {}, removeItem: () => {} },
  wxLogin: vi.fn(async () => ({})),
}))

vi.mock('../../src/platform/init', () => ({
  parseJWT: () => ({ role: 'USER', sub: 'user-1' }),
}))

vi.mock('../../src/components/AddressManager', () => ({ default: () => null }))
vi.mock('../../src/components/IntroLetterUploader', () => ({ default: () => null }))
vi.mock('../../src/components/IdPhotoUploader', () => ({
  default: (props) => <div data-testid={`uploader-${props.side}`} />,
}))
vi.mock('../../src/i18n', () => ({ t: (s) => s }))

// 修前形态：与 EditProfile.jsx:313-316 修复前等价（四个 <Text> 无 display）。
function PreFixCard() {
  return (
    <View style={{ padding: 12, backgroundColor: '#f0fdf4', borderRadius: 8 }}>
      <Text style={{ fontSize: 13, color: '#16a34a', fontWeight: '600' }}>✅ 已认证</Text>
      <Text style={{ fontSize: 12, color: '#6b7280', marginTop: 4 }}>姓名：林维训</Text>
      <Text style={{ fontSize: 12, color: '#6b7280' }}>身份证：350***********3619</Text>
      <Text style={{ fontSize: 12, color: '#9ca3af', marginTop: 4 }}>认证时间：12月5日 03:57</Text>
    </View>
  )
}

// 合并形态（负例一的自证伪）：四行文案塞进同一个 Text。
function MergedCard() {
  return (
    <View style={{ padding: 12, backgroundColor: '#f0fdf4', borderRadius: 8 }}>
      <Text>✅ 已认证 姓名：林维训 身份证：350***********3619 认证时间：12月5日 03:57</Text>
    </View>
  )
}

async function renderEditProfile(waitMs = 400) {
  apiFetch.mockImplementation(async (url, options = {}) => {
    if ((options.method || 'GET') === 'GET' && String(url).includes('/users/me')) {
      return { json: async () => ({ code: 20000, data: USER_VERIFIED_FACE }) }
    }
    return { json: async () => ({ code: 20000, data: {} }) }
  })
  window.history.replaceState({}, '', '/profile/edit')
  const { default: EditProfile } = await import('../../src/pages-weapp/profile/edit/EditProfile')
  const errors = await captureRender(
    <MemoryRouter initialEntries={['/profile/edit']}>
      <Routes>
        <Route path="/profile/edit" element={<EditProfile />} />
      </Routes>
    </MemoryRouter>,
    waitMs
  )
  expect(errors, `fatal render errors:\n${errors.join('\n\n')}`).toEqual([])
}

// 绿卡定位：不依赖新增 data-testid —— 取「直接子 span 里第一行是『✅ 已认证』」的容器。
function cardLines() {
  const card = Array.from(document.querySelectorAll('div')).find((el) => {
    const spans = Array.from(el.children).filter((child) => child.tagName === 'SPAN')
    return spans.length > 0 && (spans[0].textContent || '').trim() === '✅ 已认证'
  })
  if (!card) return []
  return Array.from(card.children).filter((child) => child.tagName === 'SPAN')
}

// 块级行数：显式 display:'block' 的行计数（修后 4；任一行回退 inline → 3）。
function blockLineCount(lines) {
  return lines.filter((el) => el.style.display === 'block').length
}

// 负例一守卫：叶子文本单元（无子元素的渲染单位）不得把两段并在一行。
function mergedTextPresent() {
  const leaves = Array.from(document.querySelectorAll('body *')).filter((el) => el.children.length === 0)
  return leaves.some((el) => {
    const text = el.textContent || ''
    return text.includes('已认证姓名') || (text.includes('姓名：') && text.includes('身份证：'))
  })
}

async function expectVerifiedCardLines() {
  await renderEditProfile()
  const lines = cardLines()
  const texts = lines.map((el) => (el.textContent || '').trim())

  expect(lines.length, '绿卡必须渲染为 4 个独立行元素').toBe(4)
  expect(texts[0]).toBe('✅ 已认证')
  expect(texts[1]).toBe('姓名：林维训')
  expect(texts[2]).toBe('身份证：350' + '*'.repeat(11) + '3619')
  expect(texts[3].startsWith('认证时间：')).toBe(true)
  expect(texts[3].length).toBeGreaterThan('认证时间：'.length)
  lines.forEach((el, index) => {
    expect(el.style.display, `第 ${index + 1} 行必须显式块级（display:'block'）`).toBe('block')
  })

  return { blockCount: blockLineCount(lines), merged: mergedTextPresent() }
}

describe('EditProfile 实名认证绿卡四行契约 (#3071 R1)', () => {
  beforeEach(() => {
    apiFetch.mockReset()
    dialogToast.mockReset()
  })
  afterEach(() => cleanup())

  it('R1-1: weapp / H5 双形态各四行块级 + 顺序文案 + 合并串负例', async () => {
    envState.isMiniProgram = true
    const weapp = await expectVerifiedCardLines()
    process.stdout.write(`IDENTITY_CARD_LINES_WEAPP=${weapp.blockCount}\n`)
    cleanup()

    envState.isMiniProgram = false
    const h5 = await expectVerifiedCardLines()
    process.stdout.write(`IDENTITY_CARD_LINES_H5=${h5.blockCount}\n`)

    expect(weapp.merged, 'weapp 形态不得出现「姓名：…身份证：…」连写').toBe(false)
    expect(h5.merged, 'H5 形态不得出现「姓名：…身份证：…」连写').toBe(false)
    process.stdout.write(`IDENTITY_MERGE_ABSENT=${weapp.merged || h5.merged ? 0 : 1}\n`)
  })

  it('R1-2: 修前形态（四个无 display 的 Text）同一守卫必判红；合并形态必被判为连写', async () => {
    const preErrors = await captureRender(<PreFixCard />, 50)
    expect(preErrors, `pre-fix fixture render errors:\n${preErrors.join('\n\n')}`).toEqual([])

    const preLines = cardLines()
    // 结构仍是四段文案，缺的是块级契约 —— 因此「行数」断言不具鉴别力，
    // 鉴别力来自块级计数：修前 < 4（inline，视觉拼接成一行）。
    expect(preLines.length).toBe(4)
    const preBlock = blockLineCount(preLines)
    expect(preBlock, '修前形态必须被判红（不得误判为已修复）').toBeLessThan(4)
    expect(mergedTextPresent(), '修前形态本身不是单 Text 连写，这是另一条负例').toBe(false)
    process.stdout.write(`IDENTITY_PRE_FIX_RED=${preBlock < 4 ? 1 : 0}\n`)
    cleanup()

    // 负例一自证伪：四行塞进单个 Text 时，连写守卫必须命中（否则守卫无鉴别力）。
    const mergedErrors = await captureRender(<MergedCard />, 50)
    expect(mergedErrors, `merged fixture render errors:\n${mergedErrors.join('\n\n')}`).toEqual([])
    expect(mergedTextPresent(), '单 Text 连写形态必须被守卫命中').toBe(true)
    cleanup()
  })

  it('R1-3: face_verified=false 不渲染绿卡（分行改造未泄漏到未认证/警告态）', async () => {
    apiFetch.mockImplementation(async (url, options = {}) => {
      if ((options.method || 'GET') === 'GET' && String(url).includes('/users/me')) {
        return {
          json: async () => ({
            code: 20000,
            data: { ...USER_VERIFIED_FACE, face_verified: false, id_verify_status: 'none' },
          }),
        }
      }
      return { json: async () => ({ code: 20000, data: {} }) }
    })
    window.history.replaceState({}, '', '/profile/edit')
    const { default: EditProfile } = await import('../../src/pages-weapp/profile/edit/EditProfile')
    const errors = await captureRender(
      <MemoryRouter initialEntries={['/profile/edit']}>
        <Routes>
          <Route path="/profile/edit" element={<EditProfile />} />
        </Routes>
      </MemoryRouter>,
      400
    )
    expect(errors, `fatal render errors:\n${errors.join('\n\n')}`).toEqual([])
    expect(cardLines().length, '未认证态不得出现绿卡').toBe(0)
    expect((document.body.textContent || '')).not.toContain('认证时间：')
  })
})
