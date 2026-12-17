// #3574：宿主接管的 DialogHost 弹窗不得因 fallback timer 自动消失；
// 排队项在宿主可用时不误杀；无宿主/卸载后 fallback 保留；toast duration 不变。
import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest'
import { render, fireEvent, screen, cleanup, act } from '@testing-library/react'

import { DialogHost, showDialog, __resetDialogQueueForTest } from '../../src/components/AppDialog'

const out = (key, value) => process.stdout.write(`${key}=${value}\n`)

const advance = async (ms) => {
  await act(async () => {
    await vi.advanceTimersByTimeAsync(ms)
  })
}

beforeEach(() => {
  __resetDialogQueueForTest()
  vi.useFakeTimers()
})

afterEach(() => {
  cleanup()
  __resetDialogQueueForTest()
  vi.useRealTimers()
})

describe('R1 confirm persist (#3574)', () => {
  it('R1 keeps confirm visible past 3s and resolves cancel/confirm', async () => {
    render(<DialogHost />)
    const onTimeout = vi.fn(() => 'native')
    let settled = false
    let settledValue
    let p
    await act(async () => {
      p = showDialog({ type: 'confirm', title: '提示', message: '确认继续？', onTimeout })
    })
    p.then((value) => { settled = true; settledValue = value })

    await advance(1800)
    const visible1800 = screen.queryByText('确认继续？') ? 1 : 0
    await advance(1200)
    const visible3000 = screen.queryByText('确认继续？') ? 1 : 0
    const unresolved3000 = settled ? 0 : 1
    const onTimeoutNotCalled = onTimeout.mock.calls.length === 0 ? 1 : 0
    const prematureDismiss = (visible1800 === 0 || visible3000 === 0 || !unresolved3000) ? 1 : 0

    await act(async () => {
      fireEvent.click(screen.getByText('取消'))
    })
    await act(async () => { await p })
    const cancelFalse = settledValue === false ? 1 : 0

    let q
    let okSettled = false
    let okValue
    await act(async () => {
      q = showDialog({ type: 'confirm', title: '提示', message: '确认继续？' })
    })
    q.then((value) => { okSettled = true; okValue = value })
    await advance(3000)
    expect(screen.queryByText('确认继续？')).toBeTruthy()
    await act(async () => {
      fireEvent.click(screen.getByText('确定'))
    })
    await act(async () => { await q })
    const okTrue = (okSettled && okValue === true) ? 1 : 0

    out('D3574_CONFIRM_VISIBLE_1800', visible1800)
    out('D3574_CONFIRM_VISIBLE_3000', visible3000)
    out('D3574_CONFIRM_UNRESOLVED_3000', unresolved3000)
    out('D3574_CONFIRM_ON_TIMEOUT_NOT_CALLED', onTimeoutNotCalled)
    out('D3574_CONFIRM_CANCEL_FALSE', cancelFalse)
    out('D3574_CONFIRM_OK_TRUE', okTrue)
    out('D3574_CONFIRM_PREMATURE_DISMISS', prematureDismiss)

    expect(visible1800).toBe(1)
    expect(visible3000).toBe(1)
    expect(unresolved3000).toBe(1)
    expect(cancelFalse).toBe(1)
    expect(okTrue).toBe(1)
  })
})

describe('R2 alert queue toast (#3574)', () => {
  it('R2 keeps alert, protects queued item, and keeps toast duration', async () => {
    render(<DialogHost />)

    let alertP
    let alertSettled = false
    let alertValue
    await act(async () => {
      alertP = showDialog({ type: 'alert', title: '提示', message: '操作完成' })
    })
    alertP.then((value) => { alertSettled = true; alertValue = value })
    await advance(3000)
    const alertVisible3000 = screen.queryByText('操作完成') ? 1 : 0
    await act(async () => {
      fireEvent.click(screen.getByText('确定'))
    })
    await act(async () => { await alertP })
    const alertOkUndefined = (alertSettled && alertValue === undefined) ? 1 : 0

    let p1
    let p2
    let secondSettled = false
    let secondValue
    await act(async () => {
      p1 = showDialog({ type: 'confirm', title: '提示', message: '第一条' })
      p2 = showDialog({ type: 'confirm', title: '提示', message: '第二条' })
    })
    p2.then((value) => { secondSettled = true; secondValue = value })
    await advance(3000)
    const firstVisible3000 = screen.queryByText('第一条') ? 1 : 0
    const secondHidden = screen.queryByText('第二条') ? 0 : 1
    const secondUnresolved = secondSettled ? 0 : 1
    await act(async () => {
      fireEvent.click(screen.getByText('取消'))
    })
    await act(async () => { await p1 })
    expect(screen.queryByText('第二条')).toBeTruthy()
    await advance(3000)
    const secondVisible3000 = screen.queryByText('第二条') ? 1 : 0
    await act(async () => {
      fireEvent.click(screen.getByText('确定'))
    })
    await act(async () => { await p2 })
    const secondOkTrue = (secondSettled && secondValue === true) ? 1 : 0

    let toastP
    let toastSettled = false
    let toastValue
    await act(async () => {
      toastP = showDialog({ type: 'toast', message: '已保存', duration: 250 })
    })
    toastP.then((value) => { toastSettled = true; toastValue = value })
    await advance(100)
    const toastVisibleHalf = screen.queryByText('已保存') ? 1 : 0
    await advance(160)
    const toastAutoDismiss = (!screen.queryByText('已保存') && toastSettled && toastValue === undefined) ? 1 : 0

    out('D3574_ALERT_VISIBLE_3000', alertVisible3000)
    out('D3574_ALERT_OK_UNDEFINED', alertOkUndefined)
    out('D3574_QUEUE_FIRST_VISIBLE_3000', firstVisible3000)
    out('D3574_QUEUE_SECOND_HIDDEN', secondHidden)
    out('D3574_QUEUE_SECOND_UNRESOLVED', secondUnresolved)
    out('D3574_QUEUE_SECOND_VISIBLE_3000', secondVisible3000)
    out('D3574_QUEUE_SECOND_OK_TRUE', secondOkTrue)
    out('D3574_TOAST_VISIBLE_HALF', toastVisibleHalf)
    out('D3574_TOAST_AUTO_DISMISS', toastAutoDismiss)

    expect(alertVisible3000).toBe(1)
    expect(alertOkUndefined).toBe(1)
    expect(firstVisible3000).toBe(1)
    expect(secondHidden).toBe(1)
    expect(secondUnresolved).toBe(1)
    expect(secondVisible3000).toBe(1)
    expect(secondOkTrue).toBe(1)
    expect(toastVisibleHalf).toBe(1)
    expect(toastAutoDismiss).toBe(1)
  })
})

describe('R3 fallback no host unmount (#3574)', () => {
  it('R3 keeps 1500ms fallback without host and restores it after unmount', async () => {
    let p
    let settled = false
    let value
    p = showDialog({ type: 'alert', message: '无宿主', onTimeout: () => 'native' })
    p.then((v) => { settled = true; value = v })
    await advance(1499)
    const notBefore1500 = settled ? 0 : 1
    await advance(1)
    const defaultFallback = settled ? 1 : 0
    const onTimeoutResult = value === 'native' ? 1 : 0

    let q
    let qSettled = false
    let qValue
    q = showDialog({ type: 'confirm', message: '显式超时', timeoutMs: 20, onTimeout: () => 'native' })
    q.then((v) => { qSettled = true; qValue = v })
    await advance(20)
    const explicitTimeout = (qSettled && qValue === 'native') ? 1 : 0

    const { unmount } = render(<DialogHost />)
    let r
    let rSettled = false
    let rValue
    await act(async () => {
      r = showDialog({ type: 'confirm', message: '卸载回收', timeoutMs: 20, onTimeout: () => 'native' })
    })
    r.then((v) => { rSettled = true; rValue = v })
    const visibleBefore = screen.queryByText('卸载回收') ? 1 : 0
    unmount()
    await advance(30)
    const unmountFallback = (rSettled && rValue === 'native') ? 1 : 0

    out('D3574_NO_HOST_NOT_BEFORE_1500', notBefore1500)
    out('D3574_NO_HOST_DEFAULT_FALLBACK', defaultFallback)
    out('D3574_NO_HOST_ON_TIMEOUT_RESULT', onTimeoutResult)
    out('D3574_EXPLICIT_TIMEOUT_FALLBACK', explicitTimeout)
    out('D3574_UNMOUNT_VISIBLE_BEFORE', visibleBefore)
    out('D3574_UNMOUNT_RELEASE_FALLBACK', unmountFallback)

    expect(notBefore1500).toBe(1)
    expect(defaultFallback).toBe(1)
    expect(onTimeoutResult).toBe(1)
    expect(explicitTimeout).toBe(1)
    expect(visibleBefore).toBe(1)
    expect(unmountFallback).toBe(1)
  })
})
