// #3573 R1：weapp Taro 4.2.0 removeEventListener 的 `_num` 崩溃与兼容层红绿断言。
//
// 真实加载 @tarojs/runtime（不经 taro-shim），验证：
//   红：未安装 compat 时，带 data-testid 的 text 元素用 options 对象 / 两参
//       removeEventListener 均抛 `Cannot read properties of undefined (reading '_num')`；
//   绿：安装 compat 后两种调用均不抛错、handler 真正移除、pure-text/pure-image
//       别名补齐且 _num 与 static-text/static-image 一致、重复安装幂等。
import { describe, it, expect, vi } from 'vitest'

vi.hoisted(() => {
  globalThis.ENABLE_INNER_HTML = false
  globalThis.ENABLE_ADJACENT_HTML = false
  globalThis.ENABLE_CLONE_NODE = false
  globalThis.ENABLE_CONTAINS = false
  globalThis.ENABLE_MUTATION_OBSERVER = false
  globalThis.ENABLE_SIZE_APIS = false
  globalThis.ENABLE_TEMPLATE_CONTENT = false
  process.env.TARO_ENV = 'weapp'
  process.env.TARO_PLATFORM = 'mini'
})

import { TaroElement, getComponentsAlias } from '@tarojs/runtime'
import { installTaroRuntimeCompat } from '../../src/platform/taroRuntimeCompat'

const emit = (token) => process.stdout.write(`${token}\n`)

const makeText = () => {
  const el = new TaroElement()
  el.nodeName = 'text'
  el.setAttribute('data-testid', 'face-verify-exit-profile')
  return el
}

const throwsNum = (fn) => {
  try {
    fn()
    return false
  } catch (e) {
    return /_num/.test(String(e && e.message))
  }
}

describe('R1 weapp runtime removeEventListener compat (#3573)', () => {
  it('raw runtime throws _num for options object and two-arg removal (red)', () => {
    const aliases = getComponentsAlias()
    expect(aliases['pure-text']).toBeFalsy()
    expect(aliases['pure-image']).toBeFalsy()

    const fnOptions = () => {}
    const elOptions = makeText()
    elOptions.addEventListener('tap', fnOptions)
    const optionsThrows = throwsNum(() => {
      elOptions.removeEventListener('tap', fnOptions, { isCapture: false, sideEffect: false })
    })
    emit(`WRT_RAW_OPTIONS_THROWS=${optionsThrows ? 1 : 0}`)
    expect(optionsThrows).toBe(true)

    const fnTwoArg = () => {}
    const elTwoArg = makeText()
    elTwoArg.addEventListener('tap', fnTwoArg)
    const twoArgThrows = throwsNum(() => {
      elTwoArg.removeEventListener('tap', fnTwoArg)
    })
    emit(`WRT_RAW_MISSING_ALIAS_THROWS=${twoArgThrows ? 1 : 0}`)
    expect(twoArgThrows).toBe(true)
  })

  it('installed compat makes both removal forms safe, removes handlers, fills aliases (green)', () => {
    expect(installTaroRuntimeCompat()).toBe(true)

    const aliases = getComponentsAlias()
    const aliasFallbackOk = Boolean(
      aliases['pure-text'] && aliases['pure-image'] &&
      aliases['pure-text']._num === aliases['static-text']._num &&
      aliases['pure-image']._num === aliases['static-image']._num
    )
    emit(`WRT_ALIAS_FALLBACK_OK=${aliasFallbackOk ? 1 : 0}`)
    expect(aliasFallbackOk).toBe(true)

    const fnOptions = () => {}
    const elOptions = makeText()
    elOptions.addEventListener('tap', fnOptions)
    let optionsSafe = true
    try {
      elOptions.removeEventListener('tap', fnOptions, { isCapture: false, sideEffect: false })
    } catch {
      optionsSafe = false
    }
    const optionsRemoved = elOptions.__handlers.tap.length === 0
    emit(`WRT_PATCHED_OPTIONS_SAFE=${optionsSafe ? 1 : 0}`)
    expect(optionsSafe).toBe(true)

    const fnTwoArg = () => {}
    const elTwoArg = makeText()
    elTwoArg.addEventListener('tap', fnTwoArg)
    let twoArgSafe = true
    try {
      elTwoArg.removeEventListener('tap', fnTwoArg)
    } catch {
      twoArgSafe = false
    }
    const twoArgRemoved = elTwoArg.__handlers.tap.length === 0
    emit(`WRT_PATCHED_MISSING_ALIAS_SAFE=${twoArgSafe ? 1 : 0}`)
    expect(twoArgSafe).toBe(true)

    const handlerRemoved = optionsRemoved && twoArgRemoved
    emit(`WRT_HANDLER_REMOVED=${handlerRemoved ? 1 : 0}`)
    expect(handlerRemoved).toBe(true)

    const wrapped = TaroElement.prototype.removeEventListener
    expect(wrapped.__taroRuntimeCompatWrapped).toBe(true)
    expect(installTaroRuntimeCompat()).toBe(true)
    expect(TaroElement.prototype.removeEventListener).toBe(wrapped)
  })
})
