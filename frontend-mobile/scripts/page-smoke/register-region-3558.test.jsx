// #3558：H5 注册页省市区级联与小程序口径一致——直辖市（children 为空）不渲染
// 空的第三「区」下拉框，普通省份保留三框；提交保存地址时 district 按当前城市归一为空。
//
// 真实渲染 H5 `/register`（@testing-library/react render + fireEvent），使用真实
// `src/data/regions.json`；机器可判定 token：R1_*/R2_*/R3_*。
import { describe, it, expect, afterEach, beforeEach, vi } from 'vitest'
import { render, fireEvent, screen, waitFor, cleanup } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import { dialog } from '../../src/platform'
import { installFetchMock } from './mock-platform'

const emit = (line) => process.stdout.write(`${line}\n`)

const jsonResponse = (payload, status = 200) => ({
  ok: status < 400,
  status,
  headers: { get: () => 'application/json' },
  json: async () => payload,
  text: async () => JSON.stringify(payload),
  clone() { return this },
})

const FATAL_CONSOLE = /TypeError|ReferenceError|is not a function|The above error occurred|Cannot read propert/i

async function renderWithCapture(element, waitMs = 150) {
  const errors = []
  const onError = (event) => errors.push(event?.error?.stack || event?.message || 'window error')
  const onRejection = (event) => errors.push(event?.reason?.stack || String(event?.reason || 'unhandled rejection'))
  const originalError = console.error
  console.error = (...args) => {
    const text = args.map((a) => (a && a.stack) || String(a)).join(' ')
    if (FATAL_CONSOLE.test(text)) errors.push(text)
  }
  window.addEventListener('error', onError)
  window.addEventListener('unhandledrejection', onRejection)
  try {
    render(element)
    await waitFor(() => expect(document.querySelector('select')).toBeTruthy(), { timeout: 3000 })
    await new Promise((resolve) => setTimeout(resolve, waitMs))
  } catch (error) {
    errors.push(error.stack || String(error))
  } finally {
    window.removeEventListener('error', onError)
    window.removeEventListener('unhandledrejection', onRejection)
    console.error = originalError
  }
  return errors
}

async function renderRegister() {
  window.localStorage.setItem('agreement_consent_result', 'agree')
  window.history.replaceState({}, '', '/register')
  const { default: Register } = await import('../../src/pages/Register')
  const element = (
    <MemoryRouter initialEntries={['/register']}>
      <Routes>
        <Route path="/register" element={<Register />} />
        <Route path="/payment" element={<div data-testid="payment-page">payment</div>} />
        <Route path="*" element={<div data-testid="other-page">other</div>} />
      </Routes>
    </MemoryRouter>
  )
  return renderWithCapture(element)
}

// #3562: 注册页新增第二证件类型 Picker（taro-shim 映射为 select），地址用例只定位省/市/区下拉。
const selects = () => Array.from(document.querySelectorAll('select'))
  .filter((sel) => sel.getAttribute('data-testid') !== 'register-second-doc-type-picker')
const firstOptionText = (select) => (select && select.options && select.options[0] ? select.options[0].textContent.trim() : '')

// 旧形态（#3558 缺陷）：恒渲染三 select，且第三框只有空「区」option。
function detectsLegacyEmptyThirdDistrict(root = document) {
  const list = Array.from(root.querySelectorAll('select'))
  if (list.length < 3) return false
  const third = list[2]
  return third.options.length === 1 && firstOptionText(third) === '区'
}

const registerButton = () => {
  const btns = Array.from(document.querySelectorAll('button'))
  const target = btns.find(b => String(b.textContent || '').replace(/\s+/g, '') === '注册')
  if (!target) throw new Error('BUTTONS=' + btns.map(b => JSON.stringify(b.textContent)).join('|'))
  return target
}

async function selectOption(selectIndex, value) {
  const sel = selects()[selectIndex]
  fireEvent.change(sel, { target: { value } })
  await waitFor(() => {
    const list = selects()
    if (list.length > 1 && selectIndex === 0) {
      expect(list[1].options.length).toBeGreaterThan(1)
    }
  })
}

beforeEach(() => {
    installFetchMock()
    vi.spyOn(dialog, 'alert').mockImplementation(() => Promise.resolve())
    window.localStorage.setItem('agreement_consent_result', 'agree')
  })

  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
    vi.unstubAllGlobals()
    window.localStorage.clear()
    window.sessionStorage.clear()
  })

  it('R1 直辖市：选上海市→徐汇区后仅 2 个 select、两列各 50%、无空区框；旧形态夹具可检出', async () => {
    const errors = await renderRegister()

    await selectOption(0, '上海市')
    fireEvent.change(selects()[1], { target: { value: '徐汇区' } })
    await waitFor(() => expect(selects()[1].value).toBe('徐汇区'))

    const list = selects()
    const twoSelects = list.length === 2 ? 1 : 0
    const noDistrictOption = list.every(s => firstOptionText(s) !== '区') ? 1 : 0
    const twoColumn = list.length === 2
      && list[0].style.width === '50%'
      && list[1].style.width === '50%' ? 1 : 0

    // synthetic 负例夹具：3 个 select 且第三框只有「区」
    const fixture = document.createElement('div')
    fixture.innerHTML = `<select><option value="">省</option></select><select><option value="">市</option></select><select><option value="">区</option></select>`
    document.body.appendChild(fixture)
    const legacyDetected = detectsLegacyEmptyThirdDistrict(fixture) ? 1 : 0
    document.body.removeChild(fixture)

    emit(`R1_MUNICIPAL_TWO_SELECTS=${twoSelects}`)
    emit(`R1_MUNICIPAL_NO_DISTRICT_OPTION=${noDistrictOption}`)
    emit(`R1_MUNICIPAL_TWO_COLUMN=${twoColumn}`)
    emit(`R1_LEGACY_EMPTY_THIRD_DETECTED=${legacyDetected}`)
    emit(`R1_RENDER_FATAL=${errors.length}`)

    expect(twoSelects, `直辖市 select 数应为 2，实际 ${list.length}`).toBe(1)
    expect(noDistrictOption, '直辖市不应出现首项为「区」的 select').toBe(1)
    expect(twoColumn, '直辖市省市两列应各占 50%').toBe(1)
    expect(legacyDetected, 'synthetic 旧 3-select 空区夹具必须被检出').toBe(1)
    expect(errors, `fatal render errors:\n${errors.join('\n\n')}`).toEqual([])
  })

  it('R2 普通省份：保留三框 50/25/25 且区可选；切直辖市后重置为两框', async () => {
    const errors = await renderRegister()

    await selectOption(0, '河北省')
    fireEvent.change(selects()[1], { target: { value: '石家庄市' } })
    await waitFor(() => expect(selects().length).toBe(3))

    const provList = selects()
    const threeSelects = provList.length === 3 ? 1 : 0
    const threeColumn = provList.length === 3
      && provList[0].style.width === '50%'
      && provList[1].style.width === '25%'
      && provList[2].style.width === '25%' ? 1 : 0
    const third = provList[2]
    const hasChangan = Array.from(third.options).some(o => o.value === '长安区')
    fireEvent.change(third, { target: { value: '长安区' } })
    await waitFor(() => expect(selects()[2].value).toBe('长安区'))
    const districtSelectable = hasChangan && selects()[2].value === '长安区' ? 1 : 0

    await selectOption(0, '北京市')
    fireEvent.change(selects()[1], { target: { value: '东城区' } })
    await waitFor(() => expect(selects().length).toBe(2))
    const afterSwitch = selects()
    const municipalReset = afterSwitch.length === 2
      && afterSwitch.every(s => firstOptionText(s) !== '区')
      && afterSwitch[1].value === '东城区' ? 1 : 0

    emit(`R2_PROVINCE_THREE_SELECTS=${threeSelects}`)
    emit(`R2_PROVINCE_THREE_COLUMN=${threeColumn}`)
    emit(`R2_DISTRICT_SELECTABLE=${districtSelectable}`)
    emit(`R2_MUNICIPAL_SWITCH_RESET=${municipalReset}`)
    emit(`R2_RENDER_FATAL=${errors.length}`)

    expect(threeSelects).toBe(1)
    expect(threeColumn).toBe(1)
    expect(districtSelectable).toBe(1)
    expect(municipalReset, '切直辖市后应回到 2 个 select 且不残留区').toBe(1)
    expect(errors, `fatal render errors:\n${errors.join('\n\n')}`).toEqual([])
  })

  it('R3 直辖市保存地址提交口径：先选普通省份再切上海市→徐汇区，POST body district 为空', async () => {
    let addressPost = null
    const calls = []
    const baseFetch = global.fetch
    const fetchMock = vi.fn(async (input, init = {}) => {
      const url = String(input)
      const method = String(init.method || 'GET').toUpperCase()
      calls.push({ url, method })
      if (url.includes('/auth/register') && method === 'POST') {
        return jsonResponse({ code: 20000, data: { access_token: 'tok-3558', expires_in: 3600, membership_fee: 99 } })
      }
      if (url.includes('/user/addresses') && method === 'POST') {
        try { addressPost = JSON.parse(String(init.body || '{}')) } catch { addressPost = null }
        return jsonResponse({ code: 20000, message: '操作成功', data: { id: 'addr-3558' } })
      }
      return baseFetch(input, init)
    })
    vi.stubGlobal('fetch', fetchMock)

    const errors = await renderRegister()

    // 先普通省份三级选择（留下 district 状态）
    await selectOption(0, '河北省')
    fireEvent.change(selects()[1], { target: { value: '石家庄市' } })
    await waitFor(() => expect(selects().length).toBe(3))
    fireEvent.change(selects()[2], { target: { value: '长安区' } })
    await waitFor(() => expect(selects()[2].value).toBe('长安区'))

    // 再切直辖市：应清空残留区并只保留省市两框
    await selectOption(0, '上海市')
    fireEvent.change(selects()[1], { target: { value: '徐汇区' } })
    await waitFor(() => expect(selects().length).toBe(2))
    expect(selects()[1].value).toBe('徐汇区')

    fireEvent.change(screen.getByPlaceholderText('请输入真实姓名'), { target: { value: '测试会员' } })
    fireEvent.change(screen.getByPlaceholderText('请输入手机号'), { target: { value: '13800139000' } })
    fireEvent.change(screen.getByPlaceholderText('请输入密码'), { target: { value: 'Passw0rd!' } })
    fireEvent.change(screen.getByPlaceholderText('请再次输入密码'), { target: { value: 'Passw0rd!' } })
    fireEvent.change(screen.getByPlaceholderText('详细地址'), { target: { value: '五角场' } })
    fireEvent.change(screen.getByPlaceholderText('邮编（选填）'), { target: { value: '200001' } })

    fireEvent.click(registerButton())
    await waitFor(() => expect(addressPost).toBeTruthy())

    const provinceOk = addressPost.province === '上海市' ? 1 : 0
    const cityDistrictLevel = addressPost.city === '徐汇区' ? 1 : 0
    const districtEmpty = addressPost.district === '' ? 1 : 0
    const saveOk = calls.some(c => c.method === 'POST' && c.url.includes('/user/addresses')) ? 1 : 0

    emit(`R3_SUBMIT_PROVINCE_MUNICIPAL=${provinceOk}`)
    emit(`R3_SUBMIT_CITY_DISTRICT_LEVEL=${cityDistrictLevel}`)
    emit(`R3_SUBMIT_DISTRICT_EMPTY=${districtEmpty}`)
    emit(`R3_SUBMIT_SAVE_OK=${saveOk}`)
    emit(`R3_RENDER_FATAL=${errors.length}`)

    expect(addressPost.province).toBe('上海市')
    expect(addressPost.city).toBe('徐汇区')
    expect(addressPost.district).toBe('')
    expect(saveOk).toBe(1)
    expect(errors, `fatal render errors:\n${errors.join('\n\n')}`).toEqual([])
})
