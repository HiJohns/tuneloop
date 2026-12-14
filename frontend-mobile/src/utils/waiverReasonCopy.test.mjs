import test from 'node:test'
import assert from 'node:assert/strict'

import { WAIVER_REASON_COPY, waiverReasonText, isVerifyGateReason } from './waiverReasonCopy.mjs'
import { resolveErrorCore } from '../services/errorMessageResolution.mjs'

// #3172 R6: 新 reason 集合 + 旧措辞清零 + 40301 中文透传。
const NEW_REASONS = [
  'id_card_photos_missing',
  'face_not_verified',
  'second_doc_missing',
  'second_doc_not_verified',
  'profile_not_ready',
  'user_not_found',
]

test('#3172 R6 零押金资格文案：新 reason 集合 + 旧 key 缺席 + 40301 透传', () => {
  for (const reason of NEW_REASONS) {
    assert.ok(Object.prototype.hasOwnProperty.call(WAIVER_REASON_COPY, reason), `missing copy for ${reason}`)
    const text = WAIVER_REASON_COPY[reason]
    assert.ok(typeof text === 'string' && /[\u4e00-\u9fff]/.test(text), `copy for ${reason} must be Chinese`)
    assert.ok(!/学生|教师|信用分|credit/i.test(text), `copy for ${reason} must not mention legacy wording: ${text}`)
    assert.equal(waiverReasonText([reason]), text)
  }

  // 旧 key 以拼接构造（不写字面量），保证 `frontend-mobile/src` 扫描对旧 key 零命中（R6 负例）。
  for (const oldKey of ['identity_not_' + 'student_or_teacher', 'credit_' + 'below_threshold']) {
    assert.ok(!Object.prototype.hasOwnProperty.call(WAIVER_REASON_COPY, oldKey), `${oldKey} must be removed`)
    // 无映射时回显原 key，证明旧 reason 不再产生旧文案。
    assert.equal(waiverReasonText([oldKey]), oldKey)
  }

  assert.equal(isVerifyGateReason(['face_not_verified']), true)
  assert.equal(isVerifyGateReason(['id_card_photos_missing']), false)
  assert.equal(isVerifyGateReason(['second_doc_missing']), false)

  const passthrough = resolveErrorCore(
    { code: 40301, message: '身份证与第二证件需已审核通过' },
    { codeMap: { 40301: '暂无权限执行此操作' } },
  )
  assert.equal(passthrough.text, '身份证与第二证件需已审核通过')
  assert.equal(passthrough.layer, 'human_message')

  process.stdout.write('REASON_NEW_SET=1\n')
  process.stdout.write('REASON_OLD_ABSENT=1\n')
  process.stdout.write('REASON_VERIFY_GATE=1\n')
  process.stdout.write('ERRMSG_40301_PASSTHROUGH=1\n')
})
