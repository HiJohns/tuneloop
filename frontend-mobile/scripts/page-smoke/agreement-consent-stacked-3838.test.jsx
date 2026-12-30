// #3838 R1：多注册页 stacked 时协议同意结果按 request_id 隔离（真实 render + fireEvent + DOM）。
//
// 机器可判定 token（scripts/verify-3838.sh r1）：
//   R1_TOP_AGREED / R1_HIDDEN_UNTOUCHED / R1_REQUEST_ID_ISOLATED / R1_RESULT_CONSUMED
//   R1_LEGACY_SINGLE_MOUNT / R1_LEGACY_TWO_INSTANCE_RED
import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest'
import { render, fireEvent, screen, cleanup, act, waitFor } from '@testing-library/react'
import { useState } from 'react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import Taro from '@tarojs/taro'
import AgreementCheckbox from '../../src/components/AgreementCheckbox'
import ContentPage from '../../src/pages/ContentPage'

vi.mock('../../src/platform', async () => {
  const actual = await import('../../src/platform/index.weapp')
  const env = { ...actual.env, apiBaseUrl: '/api' }
  return { ...actual, env }
})

const emit = (key, value) => process.stdout.write(`${key}=${value}\n`)

function CheckboxBox({ id, onChange }) {
  const [agreed, setAgreed] = useState(false)
  return (
    <div data-testid={id}>
      <AgreementCheckbox
        agreed={agreed}
        onChange={(v) => {
          onChange(v)
          setAgreed(v)
        }}
      />
    </div>
  )
}

const clickableOf = (box) => box.firstElementChild.firstElementChild
const hasCheck = (box) => String(box.textContent || '').includes('✓')

const stubSettings = () => {
  vi.spyOn(Taro, 'request').mockImplementation((opts = {}) => {
    const url = String(opts.url || '')
    const key = url.split('/public/settings/')[1] || ''
    opts.success?.({
      statusCode: 200,
      header: { 'content-type': 'application/json' },
      data: { code: 20000, data: { value: `<p>${key} content</p>` } },
    })
    return Promise.resolve({})
  })
}

describe('R1 stacked agreement consent isolation (#3838)', () => {
  beforeEach(() => {
    window.localStorage.clear()
    window.sessionStorage.clear()
  })

  afterEach(() => {
    cleanup()
    vi.useRealTimers()
    vi.restoreAllMocks()
  })

  it('stacked: top instance consumes its own request result; hidden instance untouched; legacy paths preserved', async () => {
    const onChangeA = vi.fn()
    const onChangeB = vi.fn()
    const navigateTo = vi.spyOn(Taro, 'navigateTo').mockImplementation(() => {})
    const navigateBack = vi.spyOn(Taro, 'navigateBack').mockImplementation(() => {})
    const setSync = vi.spyOn(Taro, 'setStorageSync')
    const removeSync = vi.spyOn(Taro, 'removeStorageSync')
    Taro.setNavigationBarTitle = vi.fn()
    stubSettings()

    const stacked = render(
      <div>
        <CheckboxBox id="box-a" onChange={onChangeA} />
        <CheckboxBox id="box-b" onChange={onChangeB} />
      </div>,
    )
    const boxA = screen.getByTestId('box-a')
    const boxB = screen.getByTestId('box-b')
    fireEvent.click(clickableOf(boxB))

    expect(navigateTo).toHaveBeenCalled()
    const consentUrl = String(navigateTo.mock.calls[0][0].url || '')
    const requestId = new URLSearchParams(consentUrl.split('?')[1] || '').get('request_id') || ''
    const urlOk = consentUrl.includes('key=related_agreements')
      && consentUrl.includes('consent=1')
      && requestId.length > 0

    vi.useFakeTimers()
    const content = render(
      <MemoryRouter initialEntries={[`/content?key=related_agreements&consent=1&request_id=${encodeURIComponent(requestId)}`]}>
        <Routes>
          <Route path="/content" element={<ContentPage />} />
        </Routes>
      </MemoryRouter>,
    )
    await act(async () => { for (let i = 0; i < 12; i += 1) await Promise.resolve() })
    act(() => { vi.advanceTimersByTime(15000) })
    const agreeBtn = screen.getByText('同意')
    fireEvent.click(agreeBtn)
    await act(async () => { await Promise.resolve() })

    const resultKey = `agreement_consent_result:${requestId}`
    const writtenKeys = setSync.mock.calls.map((c) => c[0])
    const removedKeys = removeSync.mock.calls.map((c) => c[0])
    const wroteResult = writtenKeys.includes(resultKey)
    const wroteLegacy = writtenKeys.includes('agreement_consent_result')
    const consumed = removedKeys.includes(resultKey) && window.localStorage.getItem(resultKey) === null
    const topAgreed = onChangeB.mock.calls.some((c) => c[0] === true) && hasCheck(screen.getByTestId('box-b'))
    const hiddenUntouched = onChangeA.mock.calls.length === 0 && !hasCheck(screen.getByTestId('box-a'))

    emit('R1_TOP_AGREED', topAgreed ? 1 : 0)
    emit('R1_HIDDEN_UNTOUCHED', hiddenUntouched ? 1 : 0)
    emit('R1_REQUEST_ID_ISOLATED', urlOk && wroteResult && !wroteLegacy ? 1 : 0)
    emit('R1_RESULT_CONSUMED', consumed ? 1 : 0)
    expect(topAgreed).toBe(true)
    expect(hiddenUntouched).toBe(true)
    expect(urlOk && wroteResult && !wroteLegacy).toBe(true)
    expect(consumed).toBe(true)
    expect(navigateBack).toHaveBeenCalled()

    content.unmount()
    stacked.unmount()
    cleanup()
    vi.useRealTimers()
    vi.restoreAllMocks()

    // legacy single mount
    const onChangeSingle = vi.fn()
    window.localStorage.setItem('agreement_consent_result', 'agree')
    render(<CheckboxBox id="box-single" onChange={onChangeSingle} />)
    await waitFor(() => expect(onChangeSingle).toHaveBeenCalledWith(true))
    const legacySingle = onChangeSingle.mock.calls.some((c) => c[0] === true)
      && window.localStorage.getItem('agreement_consent_result') === null
    emit('R1_LEGACY_SINGLE_MOUNT', legacySingle ? 1 : 0)
    expect(legacySingle).toBe(true)
    cleanup()

    // legacy global key with two mounted instances: only the first consumes (documented loss)
    const onChangeL1 = vi.fn()
    const onChangeL2 = vi.fn()
    window.localStorage.setItem('agreement_consent_result', 'agree')
    render(
      <div>
        <CheckboxBox id="legacy-1" onChange={onChangeL1} />
        <CheckboxBox id="legacy-2" onChange={onChangeL2} />
      </div>,
    )
    await waitFor(() => expect(window.localStorage.getItem('agreement_consent_result')).toBeNull())
    const totalLegacyCalls = onChangeL1.mock.calls.length + onChangeL2.mock.calls.length
    const legacyRed = totalLegacyCalls === 1
    emit('R1_LEGACY_TWO_INSTANCE_RED', legacyRed ? 1 : 0)
    expect(legacyRed).toBe(true)
  })
})
