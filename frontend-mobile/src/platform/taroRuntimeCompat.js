// #3573: Taro 4.2.0 runtime compat for weapp.
//
// Two defects combine to crash React updates on clickable <Text>/<Image>:
//   1. getComponentsAlias() has no `pure-text` / `pure-image` entries, so
//      TaroElement.removeEventListener() throws when it reads `_num` from the
//      missing alias after the last handler is removed.
//   2. @tarojs/react passes `false` (and, on removal, no third argument) while
//      callers passing an options object rely on `sideEffect` being parsed
//      rather than treated as truthy.
//
// This layer is installed once from the app entry (weapp only) and is a no-op
// on H5. It never swallows errors from the original runtime method.
import { TaroElement, getComponentsAlias } from '@tarojs/runtime'

let installed = false

const addAliasFallback = (aliases, target, fallbacks) => {
  if (!aliases || aliases[target]) return
  for (const key of fallbacks) {
    if (aliases[key]) {
      aliases[target] = aliases[key]
      return
    }
  }
}

export function installTaroRuntimeCompat() {
  if (process.env.TARO_ENV !== 'weapp') return false
  if (installed) return true
  if (typeof TaroElement !== 'function' || typeof getComponentsAlias !== 'function') return false
  const proto = TaroElement.prototype
  if (!proto || typeof proto.removeEventListener !== 'function') return false

  const aliases = getComponentsAlias()
  addAliasFallback(aliases, 'pure-text', ['static-text', 'text'])
  addAliasFallback(aliases, 'pure-image', ['static-image', 'image'])

  const original = proto.removeEventListener
  if (original.__taroRuntimeCompatWrapped !== true) {
    const wrapped = function removeEventListener(type, handler, sideEffect) {
      let normalized = sideEffect
      if (sideEffect !== null && typeof sideEffect === 'object') {
        normalized = sideEffect.sideEffect !== false
      }
      if (arguments.length >= 3) {
        return original.call(this, type, handler, normalized)
      }
      return original.call(this, type, handler)
    }
    wrapped.__taroRuntimeCompatWrapped = true
    wrapped.__taroRuntimeCompatOriginal = original
    proto.removeEventListener = wrapped
  }

  installed = true
  return true
}
