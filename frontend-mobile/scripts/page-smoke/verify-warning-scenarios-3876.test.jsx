// #3876: VerifyWarningBar five-scenario warnings (H5/weapp shared component).
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, cleanup, waitFor, screen } from '@testing-library/react'
import { MemoryRouter, Routes, Route } from 'react-router-dom'
import VerifyWarningBar from '../../src/components/VerifyWarningBar'
import { fixtures } from './fixtures'
import { customerToken } from './mock-platform'

vi.mock('../../src/platform', async () => {
  const browser = await import('../../src/platform/browser')
  const state = { miniProgram: false }
  const env = { ...browser.env, apiBaseUrl: '/api' }
  Object.defineProperty(env, 'isMiniProgram', { get: () => state.miniProgram, configurable: true })
  return { ...browser, env, __envState: state }
})

const emit = (token) => process.stdout.write(`${token}\n`)

afterEach(() => cleanup())

function textFor(props) {
  const { container } = render(<VerifyWarningBar {...props} />)
  const text = container.textContent || ''
  cleanup()
  return text
}

describe('#3876 VerifyWarningBar five scenarios', () => {
  it('scenario 1/2 block all, 3/4 warn reduced deposit only, pending copy never says 未提供, 5 no warning', () => {
    const s1 = textFor({ scenario: 1, substate: '' })
    expect(s1).toContain('证件照不齐')
    const s2a = textFor({ scenario: 2, substate: '2a' })
    expect(s2a).toContain('请先完成实名认证')
    const s2b = textFor({ scenario: 2, substate: '2b' })
    expect(s2b).toContain('认证处理中')
    const s2c = textFor({ scenario: 2, substate: '2c' })
    expect(s2c).toContain('实名认证未通过')
    const s3 = textFor({ scenario: 3 })
    expect(s3).toContain('完整押金可租赁')
    expect(s3).toContain('第二证件照')
    const s4pending = textFor({ scenario: 4, second_doc_status: 'pending' })
    expect(s4pending).toContain('第二证件照审核中，请等待审核通过')
    expect(s4pending).not.toContain('未提供')
    const s4rejected = textFor({ scenario: 4, second_doc_status: 'rejected' })
    expect(s4rejected).toContain('第二证件审核未通过，请重新提交')
    expect(s4rejected).not.toContain('未提供')
    const s4order = textFor({ scenario: 4, second_doc_status: 'pending', surface: 'order' })
    expect(s4order).not.toContain('未提供')
    const { container } = render(<VerifyWarningBar scenario={5} status="verified" />)
    expect(container.firstChild).toBeNull()
    cleanup()
    const noMissing = ![s1, s2a, s2b, s2c, s3, s4pending, s4rejected, s4order].some((t) => t.includes('未提供'))
    expect(noMissing).toBe(true)
    emit('R6_SCENARIO_COPY_OK=1')
    emit('R6_PENDING_NO_MISSING_TEXT=1')
  })

  it('order detail H5 and weapp render scenario 4 warning from API fields (audit Bug 5)', async () => {
    const ORDER_ID = 'order-3876'
    const jsonBody = (status, body) => ({
      ok: status >= 200 && status < 300,
      status,
      headers: { get: () => 'application/json' },
      json: async () => body,
      text: async () => JSON.stringify(body),
      clone() { return this },
    })
    const order = () => ({
      ...fixtures.order,
      id: ORDER_ID,
      user_id: 'cust-3876',
      status: 'paid',
      user_id_verify_status: 'verified',
    })
    const responseFor = (url) => {
      if (url.endsWith('/users/me')) {
        return {
          status: 200,
          body: {
            code: 20000,
            data: {
              id: 'cust-3876',
              identity_scenario: 4,
              identity_scenario_substate: '',
              identity_scenario_copy: 'second_doc_review_pending',
              id_photo_other_status: 'pending',
            },
            message: 'success',
          },
        }
      }
      if (url.endsWith(`/orders/${ORDER_ID}`)) return { status: 200, body: { code: 20000, data: order(), message: 'success' } }
      if (url.includes(`/orders/${ORDER_ID}/logs`)) return { status: 200, body: { code: 20000, data: { logs: [], total: 0 }, message: 'success' } }
      if (url.includes(`/orders/${ORDER_ID}/agreement`)) return { status: 200, body: { code: 20000, data: { required: false }, message: 'success' } }
      if (url.includes('/public/instruments/')) return { status: 200, body: { code: 20000, data: fixtures.instrument, message: 'success' } }
      return { status: 200, body: { code: 20000, data: { list: [] }, message: 'success' } }
    }
    const fetchMock = vi.fn(async (input) => {
      const entry = responseFor(String(input))
      return jsonBody(entry.status, entry.body)
    })
    vi.stubGlobal('fetch', fetchMock)
    window.localStorage.setItem('token', customerToken())
    window.localStorage.setItem('token_expiry', String(Date.now() + 86400000))

    window.history.replaceState({}, '', `/order?id=${ORDER_ID}`)
    const { default: OrderDetail } = await import('../../src/pages/OrderDetail')
    const h5 = render(
      <MemoryRouter initialEntries={[`/order?id=${ORDER_ID}`]}>
        <Routes>
          <Route path="/order" element={<OrderDetail />} />
          <Route path="/order/:id" element={<OrderDetail />} />
        </Routes>
      </MemoryRouter>,
    )
    await waitFor(() => expect(screen.getByTestId('verify-warning-bar')).toBeTruthy(), { timeout: 20000 })
    const h5Text = screen.getByTestId('verify-warning-bar').textContent || ''
    const h5Ok = h5Text.includes('第二证件照审核中，请等待审核通过') &&
      h5Text.includes('完整押金可租赁') && !h5Text.includes('未提供')
    expect(h5Ok).toBe(true)
    h5.unmount()
    cleanup()

    window.history.replaceState({}, '', `/weapp-order-detail?id=${ORDER_ID}`)
    const { default: WeappOrderDetail } = await import('../../src/pages-weapp/order-detail/OrderDetail')
    render(<WeappOrderDetail />)
    await waitFor(() => expect(screen.getByTestId('verify-warning-bar')).toBeTruthy(), { timeout: 20000 })
    const weappText = screen.getByTestId('verify-warning-bar').textContent || ''
    const weappOk = weappText.includes('第二证件照审核中，请等待审核通过') &&
      weappText.includes('完整押金可租赁') && !weappText.includes('未提供')
    expect(weappOk).toBe(true)
    vi.unstubAllGlobals()
  })
})
