// #3783 R1：PC 40312 员工禁用文案引导 H5/微信小程序 + 解析链（node --test，纯函数）。
//
// 目标：PC 后台不提供顾客登录，40312 提示不得再引导「切换到顾客身份」。
// 文案唯一 owner 仍在 frontend-pc/src/services/errorMessages.js：
//   ERROR_CODE_MAP[40312] 与后端旧中文 message 的 PC ERROR_MESSAGE_MAP 映射共用同一常量。
// mobile 字面量与后端门控保持不变（跨端有分工，不再逐字一致）。
//
// 输出 token 供 scripts/verify-3783.sh r1 机器断言。
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'

import { resolveHttpFailure, userFacingErrorMessage } from '../src/services/apiError.js'
import { ERROR_CODE_MAP, resolveErrorCore } from '../src/services/errorMessages.js'

const here = dirname(fileURLToPath(import.meta.url))
const bit = (v) => (v ? '1' : '0')

const GENERIC = '创建订单失败'
const PC_EXPECTED = '员工账户不支持在 PC 后台下单，请使用 H5 或微信小程序以顾客身份租赁'
const BACKEND_OLD_MSG = '员工账户不支持下单，请切换到顾客身份后使用'

// 与生产断言共用同一判定：旧文案/错误口径必须判红（负例非恒真）。
const evaluateCopy = (copy) => typeof copy === 'string'
  && copy === PC_EXPECTED
  && copy.includes('PC 后台')
  && copy.includes('H5')
  && copy.includes('微信小程序')
  && !copy.includes('切换到顾客身份')

test('R1 PC 40312 文案引导 PC 后台/H5/微信小程序，不含旧切换提示，无 ASCII 串泄漏', () => {
  const copy = ERROR_CODE_MAP[40312]
  const exact = copy === PC_EXPECTED
  const guidesPc = copy.includes('PC 后台')
  const guidesH5Weapp = copy.includes('H5') && copy.includes('微信小程序')
  const noSwitch = !copy.includes('切换到顾客身份')
  const asciiLeaked = /[A-Za-z]{3,}/.test(copy)
  console.log(`R1_PC_COPY_EXACT=${bit(exact)}`)
  console.log(`R1_GUIDES_PC_BACKEND=${bit(guidesPc)}`)
  console.log(`R1_GUIDES_H5_WEAPP=${bit(guidesH5Weapp)}`)
  console.log(`R1_NO_SWITCH_PROMPT=${bit(noSwitch)}`)
  console.log(`R1_ASCII_NOT_LEAKED=${bit(!asciiLeaked)}`)
  assert.equal(copy, PC_EXPECTED)
  assert.equal(guidesPc, true)
  assert.equal(guidesH5Weapp, true)
  assert.equal(noSwitch, true)
  assert.equal(asciiLeaked, false)
})

test('R1 空 message 走 code_map，返回 PC 新文案且不是通用兜底', () => {
  const out = resolveHttpFailure(403, { code: 40312, message: '' })
  assert.equal(out.kind, 'throw')
  const shown = userFacingErrorMessage(out.value, GENERIC)
  const core = resolveErrorCore({ code: 40312, message: '' })
  const ok = shown === PC_EXPECTED && shown !== GENERIC && core.layer === 'code_map'
  console.log(`R1_EMPTY_MSG_USES_CODE_MAP=${bit(ok)}`)
  assert.equal(ok, true)
})

test('R1 后端旧中文 message 经 PC L1 message_map 映射新文案', () => {
  const out = resolveHttpFailure(403, { code: 40312, message: BACKEND_OLD_MSG })
  assert.equal(out.kind, 'throw')
  const shown = userFacingErrorMessage(out.value, GENERIC)
  const core = resolveErrorCore({ code: 40312, message: BACKEND_OLD_MSG })
  const mapsCopy = shown === PC_EXPECTED && !shown.includes('切换到顾客身份')
  const layerOk = core.layer === 'message_map' && core.text === PC_EXPECTED
  console.log(`R1_BACKEND_OLD_MSG_MAPS_PC_COPY=${bit(mapsCopy)}`)
  console.log(`R1_BACKEND_MSG_LAYER_MESSAGE_MAP=${bit(layerOk)}`)
  assert.equal(mapsCopy, true)
  assert.equal(layerOk, true)
})

test('R1 mobile 40312 字面量保持不变（移动端口径不动）', () => {
  const mobileSource = readFileSync(join(here, '../../frontend-mobile/src/services/errorMessages.js'), 'utf8')
  const match = mobileSource.match(/40312:\s*'([^']+)'/)
  assert.ok(match, 'mobile errorMessages.js must register 40312')
  const unchanged = match[1] === BACKEND_OLD_MSG
  console.log(`R1_MOBILE_COPY_UNCHANGED=${bit(unchanged)}`)
  assert.equal(unchanged, true)
})

test('R1 负例：旧文案片段必须判红切引导判定', () => {
  const oldRed = !evaluateCopy(BACKEND_OLD_MSG)
  const newGreen = evaluateCopy(PC_EXPECTED)
  const ok = oldRed && newGreen
  console.log(`R1_NEGATIVE_OLD_COPY_RED=${bit(ok)}`)
  assert.equal(oldRed, true, 'old copy must be rejected by the evaluator')
  assert.equal(newGreen, true, 'new copy must be accepted by the evaluator')
})
