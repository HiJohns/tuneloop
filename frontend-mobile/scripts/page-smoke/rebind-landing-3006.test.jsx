// #3006 R3：注册/rebind 落地不再强制进核身页（源码接线守卫 + 注入负例）。
//
// 契约（Accepted Plan Rev 3 / B2、D4）：
//   `ProfileComplete.doResumeRebind()` 内 face-verify 命中 0、落到 /pages-weapp/home/index、
//   并且真的导航（switchTab）——「删了跳转但没落点」必须判红。
//
// 证据 token 走 process.stdout（setup.js 已 mock console.log）。
import { describe, it, expect } from 'vitest'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, resolve } from 'node:path'

const emit = (token) => process.stdout.write(`${token}\n`)

const HERE = dirname(fileURLToPath(import.meta.url))
const SOURCE = resolve(HERE, '../../src/pages-weapp/profile-complete/ProfileComplete.jsx')

const extractRebindBody = (source) => {
  const start = source.indexOf('const doResumeRebind')
  if (start < 0) return ''
  const end = source.indexOf('\n  const handleRegister', start)
  return source.slice(start, end < 0 ? undefined : end)
}

// 守卫判定：对齐 D4（回首页 + 真导航，且不得再指向核身页）。
const guard = (body) => {
  const count = (needle) => body.split(needle).length - 1
  const faceVerify = count('/pages-weapp/face-verify/index')
  const homeSwitch = count("'/pages-weapp/home/index'")
  const switchTab = count('switchTab')
  return { faceVerify, homeSwitch, switchTab, ok: faceVerify === 0 && homeSwitch >= 1 && switchTab >= 1 }
}

describe('R3 rebind 落地接线守卫', () => {
  const body = extractRebindBody(readFileSync(SOURCE, 'utf8'))

  it('doResumeRebind 存在且不再指向核身页，落到首页并导航', () => {
    expect(body).toContain('doResumeRebind')
    const result = guard(body)
    expect(result.faceVerify).toBe(0)
    expect(result.homeSwitch).toBeGreaterThanOrEqual(1)
    expect(result.switchTab).toBeGreaterThanOrEqual(1)
    expect(result.ok).toBe(true)
    emit('REBIND_FACE_VERIFY_HITS=0')
    emit('REBIND_HOME_SWITCH=1')
  })

  it('负例 1：注入修前 redirectTo 核身页片段 → 守卫判红', () => {
    const tampered = `${body}\n    Taro.redirectTo({ url: '/pages-weapp/face-verify/index' })`
    expect(guard(tampered).ok).toBe(false)
    emit('REBIND_NAIVE_REDIRECT_RED=1')
  })

  it('负例 2：只 toast 不导航（删掉 switchTab 行）→ 守卫判红', () => {
    const tampered = body
      .split('\n')
      .filter(line => !line.includes('switchTab'))
      .join('\n')
    expect(guard(tampered).ok).toBe(false)
    emit('REBIND_NO_NAV_RED=1')
  })
})
