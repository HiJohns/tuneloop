// #2998 R3：40312 文案在 PC 端「可达」+ 跨端分工（node --test，纯函数）。
//
// 链路：后端 403 + {code:40312} → 传输层 resolveHttpFailure 抛 name=ApiError 且带 code
// （#2563 契约，本单不修改）→ 页面 catch 调 userFacingErrorMessage（#2609）→
// 返回 ERROR_CODE_MAP[40312]（文案唯一 owner，前端不得另写字符串）。
//
// #3783 语义变更：PC 后台不提供顾客登录，PC 文案改为引导 H5/微信小程序；
// mobile 40312 字面量保持旧口径（从 frontend-mobile/src/services/errorMessages.js
// 源文件静态抽取，mobile 模块依赖 ../i18n 等运行环境，故不直接 import）。
//
// 输出 token 供 scripts/verify-2998.sh r3 机器断言。
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'

import { resolveHttpFailure, userFacingErrorMessage } from '../src/services/apiError.js'
import { ERROR_CODE_MAP } from '../src/services/errorMessages.js'

const here = dirname(fileURLToPath(import.meta.url))
const bit = (v) => (v ? '1' : '0')

const GENERIC = '创建订单失败'

test('R3 403/40312 → ApiError → userFacingErrorMessage 返回员工可行动文案', () => {
  const out = resolveHttpFailure(403, { code: 40312, message: '' })
  const isApiError = out.kind === 'throw' && out.value instanceof Error && out.value.name === 'ApiError'
  console.log(`R3_403_IS_APIERROR=${bit(isApiError)}`)
  assert.equal(out.kind, 'throw', '403 must throw (transport contract #2563)')
  assert.equal(out.value.name, 'ApiError')
  assert.equal(out.value.code, 40312)

  const shown = userFacingErrorMessage(out.value, GENERIC)
  const equalsMap = shown === ERROR_CODE_MAP[40312]
  console.log(`R3_MESSAGE_EQUALS_CODE_MAP=${bit(equalsMap)}`)
  assert.equal(shown, ERROR_CODE_MAP[40312], 'the page must show the registered actionable copy')

  const notGeneric = shown !== GENERIC
  console.log(`R3_MESSAGE_NOT_GENERIC=${bit(notGeneric)}`)
  assert.equal(notGeneric, true, 'the generic fallback must not be shown for 40312')

  // ASCII 技术串不外溢（api.md §1.3）
  const asciiLeaked = /[A-Za-z]{3,}/.test(shown)
  console.log(`R3_ASCII_NOT_LEAKED=${bit(!asciiLeaked)}`)
  assert.equal(asciiLeaked, false, 'no ASCII technical string may leak to the user')
})

test('R3 后端已中文化的 message 形态经 L2 透传后结果一致', () => {
  const chinese = ERROR_CODE_MAP[40312]
  const out = resolveHttpFailure(403, { code: 40312, message: chinese })
  const shown = userFacingErrorMessage(out.value, GENERIC)
  assert.equal(shown, chinese)
  assert.equal(shown, ERROR_CODE_MAP[40312])
})

test('R3 跨端分工：PC 引导 H5/微信小程序，mobile 保留旧口径', () => {
  const mobileSource = readFileSync(join(here, '../../frontend-mobile/src/services/errorMessages.js'), 'utf8')
  const match = mobileSource.match(/40312:\s*'([^']+)'/)
  assert.ok(match, 'mobile errorMessages.js must register 40312')
  const mobileCopy = match[1]
  const pcCopy = ERROR_CODE_MAP[40312]
  const pcGuides = pcCopy.includes('PC 后台') && pcCopy.includes('H5')
    && pcCopy.includes('微信小程序') && !pcCopy.includes('切换到顾客身份')
  const mobileStays = mobileCopy === '员工账户不支持下单，请切换到顾客身份后使用'
  const split = pcCopy !== mobileCopy
  console.log(`R3_PC_GUIDES_H5_WEAPP=${bit(pcGuides)}`)
  console.log(`R3_MOBILE_COPY_UNCHANGED=${bit(mobileStays)}`)
  console.log(`R3_PC_MOBILE_SPLIT=${bit(split)}`)
  assert.equal(pcGuides, true, 'PC copy must guide to PC backend/H5/weapp (#3783)')
  assert.equal(mobileStays, true, 'mobile 40312 copy must stay unchanged (#3783)')
  assert.equal(split, true, 'PC and mobile copy are intentionally split (#3783)')
})

test('R3 兜底边界：非 ApiError（断网 TypeError）仍回落中文兜底串', () => {
  const networkError = new TypeError('Failed to fetch')
  assert.equal(userFacingErrorMessage(networkError, GENERIC), GENERIC)
})
