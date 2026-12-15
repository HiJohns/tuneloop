// #3166 R5：PC 审核队列批次 kind 词表真值表（node --test）。
// 输出 token 供 scripts/verify-3166.sh r5 做机器断言（同时保留 assert 作为真值）。
import test from 'node:test'
import assert from 'node:assert/strict'

import { faceReviewKindLabel } from '../src/utils/faceReviewKind.js'

const bit = (v) => (v ? '1' : '0')

test('faceReviewKindLabel maps identity / second_doc / default', () => {
  assert.equal(faceReviewKindLabel('identity'), '身份证复审')
  assert.equal(faceReviewKindLabel('second_doc'), '第二证件复审')
  assert.equal(faceReviewKindLabel('registration'), '注册核身')
  assert.equal(faceReviewKindLabel(''), '注册核身')
  assert.equal(faceReviewKindLabel(undefined), '注册核身')

  console.log(`KIND_IDENTITY_LABEL=${bit(faceReviewKindLabel('identity') === '身份证复审')}`)
  console.log(`KIND_SECOND_DOC_LABEL=${bit(faceReviewKindLabel('second_doc') === '第二证件复审')}`)
  console.log(`KIND_DEFAULT_LABEL=${bit(faceReviewKindLabel('registration') === '注册核身' && faceReviewKindLabel('') === '注册核身')}`)
})
