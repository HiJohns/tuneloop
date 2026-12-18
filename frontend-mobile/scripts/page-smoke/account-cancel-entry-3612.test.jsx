// #3612：注销账号入口从协议页（Setting）迁移至会员中心（MembershipCenter）。
//
//   AC3612-H5     — H5 会员中心危险入口（红色文案 + 独立区块）点击可达 /account-cancel；
//                   协议页 Setting 恢复纯协议列表（8 行协议、无注销入口、无「注销账号」文案）。
//   AC3612-WEAPP  — weapp 路由映射 toWeappRoute('/account-cancel') 与点击后
//                   Taro.navigateTo('/pages-weapp/account-cancel/index')。
//   AC3612-NEGATIVE — 修前形态 LegacySettingEntry 仍命中「注销账号」、未映射路径为 null，
//                   证明「协议页无入口」断言不是恒真。
//
// 契约 token 经 process.stdout.write 输出，由 scripts/verify-3612.sh r1 提取：
//   H5_MEMBERSHIP_ENTRY / H5_MEMBERSHIP_NAV / H5_SETTING_NO_ENTRY /
//   WEAPP_MEMBERSHIP_ROUTE / WEAPP_MEMBERSHIP_NAV / R1_NEGATIVE_RED
import { describe, it, expect, vi, afterEach, afterAll } from 'vitest'
import { render, screen, waitFor, fireEvent, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import Taro from '@tarojs/taro'
import { View, Text } from '@tarojs/components'
import { env, toWeappRoute } from '../../src/platform'
import MembershipCenter from '../../src/pages/MembershipCenter'
import Setting from '../../src/pages/Setting'

// jsdom 渲染 weapp 形态时，MembershipCenter 会挂载 <Canvas style="...">（原页面文案
// 为字符串 style，weapp 原生组件允许，但 H5/jsdom 的 React DOM 会拒绝字符串 style）。
// 测试夹具把 Canvas 的字符串 style 转成对象，保持其余 @tarojs/components 真实实现。
vi.mock('@tarojs/components', async (importOriginal) => {
  const actual = await importOriginal()
  const React = await import('react')
  return {
    ...actual,
    Canvas: (props) => {
      const { style, ...rest } = props
      return React.createElement('canvas', { ...rest, style: typeof style === 'string' ? {} : style })
    },
  }
})

const TOKENS = [
  'H5_MEMBERSHIP_ENTRY',
  'H5_MEMBERSHIP_NAV',
  'H5_SETTING_NO_ENTRY',
  'WEAPP_MEMBERSHIP_ROUTE',
  'WEAPP_MEMBERSHIP_NAV',
  'R1_NEGATIVE_RED',
]

const values = {}
const record = (token, ok) => { values[token] = ok ? '1' : '0' }

afterAll(() => {
  for (const token of TOKENS) {
    process.stdout.write(`${token}=${values[token] || '0'}\n`)
  }
})

afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
})

const normColor = (color) => String(color || '').toLowerCase().replace(/\s+/g, '')

describe('AC3612-H5 会员中心注销入口与协议页清理', () => {
  it('renders the red danger entry on MembershipCenter and navigates to /account-cancel', async () => {
    let entryOk = false
    let navOk = false
    render(
      <MemoryRouter initialEntries={['/membership']}>
        <Routes>
          <Route path="/membership" element={<MembershipCenter />} />
          <Route path="/account-cancel" element={<div>ACCOUNT_CANCEL_STUB</div>} />
        </Routes>
      </MemoryRouter>,
    )
    await screen.findByText('消费总额')

    const entry = screen.getByTestId('account-cancel-entry')
    const danger = screen.getByTestId('account-cancel-entry-danger')
    const labelEl = Array.from(entry.querySelectorAll('*'))
      .find((el) => String(el.textContent || '').trim() === '注销账号')
    const color = normColor(labelEl && labelEl.style.color)
    const isRed = color === '#ef4444' || color === 'rgb(239,68,68)'
    const hasWarningIcon = String(entry.textContent || '').includes('⚠️')
    const hasChevron = String(entry.textContent || '').includes('❯')
    const outsideAgreement = screen.queryByTestId('agreement-list') === null

    entryOk = Boolean(entry)
      && String(entry.textContent || '').includes('注销账号')
      && isRed
      && hasWarningIcon
      && hasChevron
      && danger.contains(entry)
      && outsideAgreement
    record('H5_MEMBERSHIP_ENTRY', entryOk)

    fireEvent.click(entry)
    await waitFor(() => expect(document.body.textContent).toContain('ACCOUNT_CANCEL_STUB'))
    navOk = document.body.textContent.includes('ACCOUNT_CANCEL_STUB')
    record('H5_MEMBERSHIP_NAV', navOk)

    expect(entryOk).toBe(true)
    expect(navOk).toBe(true)
  })

  it('keeps Setting as a pure 8-row agreement list with no account-cancel entry', async () => {
    render(
      <MemoryRouter initialEntries={['/setting']}>
        <Routes>
          <Route path="/setting" element={<Setting />} />
        </Routes>
      </MemoryRouter>,
    )

    const agreementList = screen.getByTestId('agreement-list')
    const agreementRows = agreementList.children.length
    const noEntry = screen.queryByTestId('account-cancel-entry') === null
      && screen.queryByTestId('account-cancel-entry-danger') === null
      && !String(document.body.textContent || '').includes('注销账号')
    const ok = agreementRows === 8 && noEntry

    record('H5_SETTING_NO_ENTRY', ok)
    expect(agreementRows).toBe(8)
    expect(noEntry).toBe(true)
  })
})

describe('AC3612-WEAPP 会员中心入口经路由映射跳转注销页', () => {
  it('maps /account-cancel and calls Taro.navigateTo with the weapp page url', async () => {
    const originalDescriptor = Object.getOwnPropertyDescriptor(env, 'isMiniProgram')
    const navSpy = vi.spyOn(Taro, 'navigateTo').mockImplementation(() => {})
    let routeOk = false
    let navOk = false

    try {
      Object.defineProperty(env, 'isMiniProgram', { get: () => true, configurable: true })
      const route = toWeappRoute('/account-cancel')
      routeOk = Boolean(route)
        && route.type === 'navigateTo'
        && route.url === '/pages-weapp/account-cancel/index'
      record('WEAPP_MEMBERSHIP_ROUTE', routeOk)

      render(
        <MemoryRouter initialEntries={['/membership']}>
          <Routes>
            <Route path="/membership" element={<MembershipCenter />} />
          </Routes>
        </MemoryRouter>,
      )
      await screen.findByText('消费总额')

      fireEvent.click(screen.getByTestId('account-cancel-entry'))
      await waitFor(() => expect(navSpy).toHaveBeenCalledWith({ url: '/pages-weapp/account-cancel/index' }))
      navOk = navSpy.mock.calls.some(([arg]) => arg && arg.url === '/pages-weapp/account-cancel/index')
      record('WEAPP_MEMBERSHIP_NAV', navOk)
    } finally {
      if (originalDescriptor) Object.defineProperty(env, 'isMiniProgram', originalDescriptor)
      navSpy.mockRestore()
    }

    expect(routeOk).toBe(true)
    expect(navOk).toBe(true)
  })
})

// 修前形态（协议页危险区块）——用于证明「协议页无注销入口」断言可证伪。
function LegacySettingEntry() {
  return (
    <View data-testid="account-cancel-entry-danger">
      <View data-testid="account-cancel-entry">
        <View>
          <Text>⚠️</Text>
          <Text style={{ color: '#ef4444' }}>注销账号</Text>
        </View>
        <Text>❯</Text>
      </View>
    </View>
  )
}

describe('AC3612-NEGATIVE 负例可证伪', () => {
  it('legacy Setting entry still matches 注销账号 and unmapped weapp route is null', () => {
    render(<LegacySettingEntry />)
    const legacyHit = String(document.body.textContent || '').includes('注销账号')
    const unmappedNull = toWeappRoute('/not-mapped-3612') === null
    const ok = legacyHit && unmappedNull

    record('R1_NEGATIVE_RED', ok)
    expect(legacyHit).toBe(true)
    expect(unmappedNull).toBe(true)
  })
})
