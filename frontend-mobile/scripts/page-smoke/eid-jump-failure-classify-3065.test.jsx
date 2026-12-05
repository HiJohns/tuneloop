// #3065 R1：自动核身跳转失败分类的单一出口（纯函数表驱动，零渲染）。
//
// 契约（Accepted Plan Rev 1 / D1、D2、D5）：
//   7 条 fixture 逐条断言分类；用户文案不得泄漏 errMsg 原文 / appid / 内部串；
//   「undefined / 空串」必须归为 failed（不是 cancel），不得抛错。
// 证据 token 走 process.stdout（setup.js 已 mock console.log，见既有 page-smoke 用例）。
import { describe, it, expect } from 'vitest'
import {
  classifyEidJumpFailure,
  eidJumpFailReason,
  EID_JUMP_CANCEL,
  EID_JUMP_BLOCKED,
  EID_JUMP_FAILED,
  EID_JUMP_TOAST,
} from '../../src/utils/eidJumpFailure'

const emit = (token) => process.stdout.write(`${token}\n`)

// §3 B5.1 的 7 条 fixture（顺序即契约顺序）。
const CASES = [
  {
    name: 'platform-blocked-zh',
    fail: { errMsg: 'navigateToMiniProgram:fail 由于小程序违规，该功能暂时无法使用' },
    expect: EID_JUMP_BLOCKED,
  },
  {
    name: 'platform-blocked-en',
    fail: { errMsg: 'navigateToMiniProgram:fail not allowed' },
    expect: EID_JUMP_BLOCKED,
  },
  {
    name: 'user-cancel',
    fail: { errMsg: 'navigateToMiniProgram:fail cancel' },
    expect: EID_JUMP_CANCEL,
  },
  {
    name: 'system-error',
    fail: { errMsg: 'navigateToMiniProgram:fail 系统错误' },
    expect: EID_JUMP_FAILED,
  },
  {
    name: 'appid-leak',
    fail: { errMsg: 'navigateToMiniProgram:fail wx0e2cb0b052a91c92 invalid' },
    expect: EID_JUMP_FAILED,
  },
  { name: 'undefined', fail: undefined, expect: EID_JUMP_FAILED },
  { name: 'empty-errmsg', fail: { errMsg: '' }, expect: EID_JUMP_FAILED },
]

describe('R1 跳转失败分类（cancel / blocked / failed）', () => {
  it('7 条 fixture 逐条命中期望分类', () => {
    const actual = CASES.map((c) => classifyEidJumpFailure(c.fail))
    const expected = CASES.map((c) => c.expect)
    expect(actual).toEqual(expected)
    actual.forEach((got, i) => {
      expect(`${CASES[i].name}:${got}`).toBe(`${CASES[i].name}:${expected[i]}`)
    })
    emit(`CLASSIFY_CASES=${CASES.length}`)
  })

  it('取消分支：只有 cancel 串归为 cancel，且文案逐字保留「已取消核身」', () => {
    const cancelCases = CASES.filter((c) => c.expect === EID_JUMP_CANCEL)
    expect(cancelCases.length).toBe(1)
    expect(cancelCases.every((c) => classifyEidJumpFailure(c.fail) === EID_JUMP_CANCEL)).toBe(true)
    expect(EID_JUMP_TOAST.cancel).toBe('已取消核身')
    emit('CLASSIFY_CANCEL_OK=1')
  })

  it('平台限制分支：违规/not allowed 归为 blocked（不得降级为 cancel）', () => {
    const blocked = CASES.filter((c) => c.expect === EID_JUMP_BLOCKED)
    expect(blocked.length).toBe(2)
    expect(blocked.every((c) => classifyEidJumpFailure(c.fail) === EID_JUMP_BLOCKED)).toBe(true)
    expect(classifyEidJumpFailure(blocked[0].fail)).not.toBe(EID_JUMP_CANCEL)
    // §1 损坏输入规则 3：平台拦截串与取消串同现 → blocked 优先（顺序固定，D2）。
    expect(classifyEidJumpFailure({ errMsg: 'navigateToMiniProgram:fail cancel 由于小程序违规' })).toBe(EID_JUMP_BLOCKED)
    emit('CLASSIFY_BLOCKED_OK=1')
  })

  it('其它失败分支：系统错误 / appid 串归为 failed，不抛错', () => {
    const failed = CASES.filter((c) => c.name === 'system-error' || c.name === 'appid-leak')
    expect(failed.length).toBe(2)
    expect(failed.every((c) => classifyEidJumpFailure(c.fail) === EID_JUMP_FAILED)).toBe(true)
    expect(eidJumpFailReason(failed[1].fail)).toContain('wx0e2cb0b052a91c92')
    emit('CLASSIFY_FAILED_OK=1')
  })

  it('损坏输入：undefined / 空串归一为 failed（不是 cancel），且不抛错', () => {
    expect(() => classifyEidJumpFailure(undefined)).not.toThrow()
    expect(() => classifyEidJumpFailure({})).not.toThrow()
    expect(classifyEidJumpFailure(undefined)).toBe(EID_JUMP_FAILED)
    expect(classifyEidJumpFailure({ errMsg: '' })).toBe(EID_JUMP_FAILED)
    expect(classifyEidJumpFailure(null)).toBe(EID_JUMP_FAILED)
    expect(eidJumpFailReason(undefined)).toBe('')
    emit('CLASSIFY_EMPTY_OK=1')
  })

  it('负例：用户可见文案不得泄漏 errMsg 原文 / appid / navigateToMiniProgram', () => {
    const toasts = Object.values(EID_JUMP_TOAST)
    const leaks = toasts.filter((s) => /wx0|navigateToMiniProgram|errMsg/i.test(s))
    const undefinedLeak = toasts.filter((s) => s.includes('undefined') || s.includes('null'))
    expect(leaks).toEqual([])
    expect(undefinedLeak).toEqual([])
    expect(toasts.length).toBe(3)
    emit(`CLASSIFY_RAW_LEAK=${leaks.length + undefinedLeak.length}`)
  })
})
