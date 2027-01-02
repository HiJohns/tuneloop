// #3876: VerifyWarningBar five-scenario warnings (H5/weapp shared component).
import { describe, it, expect, afterEach, vi } from 'vitest'
import { render, cleanup } from '@testing-library/react'
import VerifyWarningBar from '../../src/components/VerifyWarningBar'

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
})
