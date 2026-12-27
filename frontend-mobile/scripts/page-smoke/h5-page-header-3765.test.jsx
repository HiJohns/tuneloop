// #3765 R1: H5PageHeader shared component — real render + fireEvent + screen assertions.
import { describe, it, expect, afterEach, afterAll, vi } from 'vitest'
import { render, cleanup, fireEvent, screen } from '@testing-library/react'
import { Text } from '@tarojs/components'
import H5PageHeader from '../../src/components/H5PageHeader'
import { env } from '../../src/platform'

const emit = (token) => process.stdout.write(`${token}\n`)
const bit = (v) => (v ? '1' : '0')

const values = {
  R1_H5_TITLE_RENDER: 0,
  R1_BACK_CLICK_CALLS: 0,
  R1_HEIGHT_SAFEAREA: 0,
  R1_NO_BACK_WHEN_OMITTED: 0,
  R1_RIGHT_SLOT: 0,
  R1_TESTID_OVERRIDE: 0,
  R1_WEAPP_RENDER_NULL: 0,
}

const restoreEnv = (descriptor) => {
  if (descriptor) Object.defineProperty(env, 'isMiniProgram', descriptor)
}

afterEach(() => {
  cleanup()
  vi.restoreAllMocks()
})

afterAll(() => {
  for (const [name, value] of Object.entries(values)) emit(`${name}=${bit(value)}`)
})

describe('#3765 COMPONENT H5PageHeader', () => {
  it('renders title and clickable back leaf ‹ with fixed height + safe area style', () => {
    const onBack = vi.fn()
    render(<H5PageHeader title="平台规则" onBack={onBack} />)

    const header = screen.getByTestId('h5-page-header')
    const title = screen.getByTestId('h5-page-title')
    const back = screen.getByTestId('h5-page-back')

    const titleOk = title.textContent === '平台规则'
    const propsKey = Object.keys(header).find((k) => k.startsWith('__reactProps$'))
    const renderedStyle = propsKey ? header[propsKey]?.style : null
    const styleOk = renderedStyle?.height === 'calc(48px + env(safe-area-inset-top, 0px))'
      && renderedStyle?.paddingTop === 'env(safe-area-inset-top, 0px)'
    const backLeafOk = back.textContent.trim() === '‹'

    fireEvent.click(back)
    const clickOk = onBack.mock.calls.length === 1

    values.R1_H5_TITLE_RENDER = bit(titleOk && backLeafOk)
    values.R1_BACK_CLICK_CALLS = bit(clickOk)
    values.R1_HEIGHT_SAFEAREA = bit(styleOk)

    expect(titleOk).toBe(true)
    expect(backLeafOk).toBe(true)
    expect(clickOk).toBe(true)
    expect(styleOk).toBe(true)
  })

  it('omits the back control when onBack is not provided', () => {
    render(<H5PageHeader title="商城" />)
    const omitted = screen.queryByTestId('h5-page-back') === null
    values.R1_NO_BACK_WHEN_OMITTED = bit(omitted)
    expect(omitted).toBe(true)
  })

  it('renders the right slot and honors testId/titleTestId overrides', () => {
    render(
      <H5PageHeader
        title="消息"
        onBack={() => {}}
        testId="custom-header"
        titleTestId="custom-title"
        right={<Text data-testid="right-slot">全部已读</Text>}
      />,
    )
    const rightOk = screen.getByTestId('right-slot').textContent === '全部已读'
    const overrideOk = screen.getByTestId('custom-header') !== null
      && screen.getByTestId('custom-title').textContent === '消息'
    values.R1_RIGHT_SLOT = bit(rightOk)
    values.R1_TESTID_OVERRIDE = bit(overrideOk)
    expect(rightOk).toBe(true)
    expect(overrideOk).toBe(true)
  })

  it('renders null in weapp (native navigation bar owns the title)', () => {
    const descriptor = Object.getOwnPropertyDescriptor(env, 'isMiniProgram')
    Object.defineProperty(env, 'isMiniProgram', { value: true, configurable: true, writable: true })
    try {
      render(<H5PageHeader title="平台规则" onBack={() => {}} />)
      const nullOk = screen.queryByTestId('h5-page-header') === null
      values.R1_WEAPP_RENDER_NULL = bit(nullOk)
      expect(nullOk).toBe(true)
    } finally {
      restoreEnv(descriptor)
    }
  })
})
