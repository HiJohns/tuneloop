// #2480 v2 R7：业务可纠正冲突判定 / 文案的纯函数用例（node --test）。
//
// frontend-pc 无组件测试运行器（devDependencies 无 vitest/@testing-library），
// 因此把可判定逻辑收敛到 utils/formConflict.js，用 Node 内置测试运行器覆盖。
import test from 'node:test'
import assert from 'node:assert/strict'

import {
  BUSINESS_CORRECTABLE_CODES,
  conflictText,
  isBusinessCorrectableConflict,
} from '../src/utils/formConflict.js'
import { resolveHttpFailure } from '../src/services/apiError.js'

const bit = (v) => (v ? '1' : '0')
// FALSE_* 键的契约口径（#2480 v2 R7）：取值 = 「断言成立」（1），不是函数原始返回值。
// 即 FALSE_40901=1 表示「40901 被正确判定为非可纠正冲突」；若 40901 被误列为可纠正 → FALSE_40901=0 → 合同 FAIL。
const holds = (v) => bit(!v)

test('40900 / 40002 are business-correctable conflicts', () => {
  console.log(`TRUE_40900=${bit(isBusinessCorrectableConflict({ code: 40900 }))}`)
  console.log(`TRUE_40002=${bit(isBusinessCorrectableConflict({ code: 40002 }))}`)
  console.log(`TRUE_40004=${bit(isBusinessCorrectableConflict({ code: 40004 }))}`)
  console.log(`TRUE_40005=${bit(isBusinessCorrectableConflict({ code: 40005 }))}`)
  assert.equal(isBusinessCorrectableConflict({ code: 40900 }), true)
  assert.equal(isBusinessCorrectableConflict({ code: 40002 }), true)
  assert.equal(isBusinessCorrectableConflict({ code: 40004 }), true)
  assert.equal(isBusinessCorrectableConflict({ code: 40005 }), true)
})

test('server faults / success / null are not correctable conflicts', () => {
  console.log(`FALSE_50000=${holds(isBusinessCorrectableConflict({ code: 50000 }))}`)
  console.log(`FALSE_20000=${holds(isBusinessCorrectableConflict({ code: 20000 }))}`)
  console.log(`FALSE_NULL=${holds(isBusinessCorrectableConflict(null))}`)
  console.log(`FALSE_UNDEFINED=${holds(isBusinessCorrectableConflict(undefined))}`)
  assert.equal(isBusinessCorrectableConflict({ code: 50000 }), false)
  assert.equal(isBusinessCorrectableConflict({ code: 20000 }), false)
  assert.equal(isBusinessCorrectableConflict(null), false)
  assert.equal(isBusinessCorrectableConflict(undefined), false)
})

test('40901 (existing account, Modal guided) is excluded', () => {
  console.log(`FALSE_40901=${holds(isBusinessCorrectableConflict({ code: 40901 }))}`)
  console.log(`FALSE_40902=${holds(isBusinessCorrectableConflict({ code: 40902 }))}`)
  assert.equal(BUSINESS_CORRECTABLE_CODES.includes(40901), false)
  assert.equal(BUSINESS_CORRECTABLE_CODES.includes(40902), false)
  assert.equal(isBusinessCorrectableConflict({ code: 40901 }), false)
  assert.equal(isBusinessCorrectableConflict({ code: 40902 }), false)
})

test('conflictText prefers the backend message', () => {
  console.log(`TEXT_MESSAGE=${conflictText({ code: 40900, message: '网点名称已存在' })}`)
  assert.equal(conflictText({ code: 40900, message: '网点名称已存在' }), '网点名称已存在')
  assert.equal(conflictText({ code: 40900, message: '  网点名称已存在  ' }), '网点名称已存在')
})

test('conflictText falls back when message is empty or not a string', () => {
  console.log(`TEXT_FALLBACK=${conflictText({ code: 40900, message: '' })}`)
  console.log(`TEXT_OBJECT_FALLBACK=${conflictText({ code: 40900, message: { x: 1 } }, '请修改后重新提交')}`)
  assert.equal(conflictText({ code: 40900, message: '' }), '请修改后重新提交')
  assert.equal(conflictText({ code: 40900, message: '   ' }), '请修改后重新提交')
  assert.equal(conflictText({ code: 40900, message: { x: 1 } }), '请修改后重新提交')
  assert.equal(conflictText({ code: 40900, message: '' }, '网点名称已存在'), '网点名称已存在')
  assert.equal(conflictText(null), '请修改后重新提交')
})

// #2563：传输层把业务 code 挂到 Error 上后，rubric 必须能直接判定 Error 实例；
// 普通 Error（无 code）仍判 false，文案取 Error.message。
//
// #2729（翻转既有断言）：`conflictText` 增加「必须含 CJK」守卫 —— 普通 Error 的
// ASCII message（如 `boom`）不再透传，回落调用点兜底（#2504 ASCII 不外溢口径）。
test('enriched Error is a correctable conflict, plain Error is not', () => {
  const enriched = new Error('分类名称已存在')
  enriched.code = 40002
  const plain = new Error('boom')
  console.log(`TRUE_ENRICHED_ERROR=${bit(isBusinessCorrectableConflict(enriched))}`)
  console.log(`FALSE_PLAIN_ERROR=${holds(isBusinessCorrectableConflict(plain))}`)
  console.log(`TEXT_ERROR_MESSAGE=${conflictText(enriched, '请修改后重新提交')}`)
  console.log(`TEXT_PLAIN_FALLBACK=${conflictText(plain, '请修改后重新提交')}`)
  assert.equal(isBusinessCorrectableConflict(enriched), true)
  assert.equal(isBusinessCorrectableConflict(plain), false)
  assert.equal(conflictText(enriched, '请修改后重新提交'), '分类名称已存在')
  assert.equal(conflictText(plain, '请修改后重新提交'), '请修改后重新提交')
})

// #2729：IAM namespace 级唯一性冲突必须进白名单（改输入即可重试）；
// 40910/40901/40902 仍排除（需自助加入/既有账户 Modal），保持 D1/D2 口径。
test('40911/40913/40914 are business-correctable, 40910/40901/40902 stay excluded', () => {
  console.log(`GREEN_40911_RUBRIC=${bit(isBusinessCorrectableConflict({ code: 40911 }))}`)
  console.log(`GREEN_40913_RUBRIC=${bit(isBusinessCorrectableConflict({ code: 40913 }))}`)
  console.log(`GREEN_40914_RUBRIC=${bit(isBusinessCorrectableConflict({ code: 40914 }))}`)
  console.log(`GREEN_40910_EXCLUDED=${holds(isBusinessCorrectableConflict({ code: 40910 }))}`)
  console.log(`GREEN_40901_EXCLUDED=${holds(isBusinessCorrectableConflict({ code: 40901 }))}`)
  console.log(`GREEN_40902_EXCLUDED=${holds(isBusinessCorrectableConflict({ code: 40902 }))}`)

  assert.equal(isBusinessCorrectableConflict({ code: 40911 }), true, '用户名/登录名冲突可改输入')
  assert.equal(isBusinessCorrectableConflict({ code: 40913 }), true, '手机号冲突可改输入')
  assert.equal(isBusinessCorrectableConflict({ code: 40914 }), true, '邮箱冲突可改输入')
  assert.equal(isBusinessCorrectableConflict({ code: 40910 }), false, '未细分 IAM 冲突需自助加入')
  assert.equal(isBusinessCorrectableConflict({ code: 40901 }), false)
  assert.equal(isBusinessCorrectableConflict({ code: 40902 }), false)
})

// #2729：ASCII-only message（英文机器串 / 上游 err.Error()）不得成为用户文案；
// 含 CJK 的具体原因逐字保留（不得被兜底通用文案遮蔽）。
test('conflictText guards ASCII-only messages but keeps CJK reasons verbatim', () => {
  const ascii = { code: 40900, message: 'technician profile already exists' }
  const cjk = { code: 40900, message: '该员工已是本商户的维修师，请选择其他人' }
  console.log(`GREEN_ASCII_GUARD=${bit(conflictText(ascii, '该员工已是维修师，请选择其他人') === '该员工已是维修师，请选择其他人')}`)
  console.log(`GREEN_CJK_KEPT=${bit(conflictText(cjk, '该员工已是维修师，请选择其他人') === cjk.message)}`)

  assert.equal(conflictText(ascii, '该员工已是维修师，请选择其他人'), '该员工已是维修师，请选择其他人')
  assert.equal(conflictText(cjk, '该员工已是维修师，请选择其他人'), cjk.message)
})

// #2729：生产链路（409 对象态 → rubric → conflictText）逐字命中维修师重复关联文案。
test('409 + CJK reason reaches conflictText verbatim through the transport layer', () => {
  const out = resolveHttpFailure(409, { code: 40900, message: '该员工已是本商户的维修师，请选择其他人' })
  console.log(`GREEN_CHAIN_KIND=${out.kind}`)
  console.log(`GREEN_CHAIN_RUBRIC=${bit(isBusinessCorrectableConflict(out.value))}`)
  console.log(`GREEN_CHAIN_TEXT_MATCH=${bit(conflictText(out.value, '请修改后重新提交') === '该员工已是本商户的维修师，请选择其他人')}`)

  assert.equal(out.kind, 'result')
  assert.equal(isBusinessCorrectableConflict(out.value), true)
  assert.equal(conflictText(out.value, '请修改后重新提交'), '该员工已是本商户的维修师，请选择其他人')
})
