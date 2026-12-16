// #3166 R5：PC 审核队列批次 kind 词表真值表（node --test）。
// 输出 token 供 scripts/verify-3166.sh r5 做机器断言（同时保留 assert 作为真值）。
import test from 'node:test'
import assert from 'node:assert/strict'

import {
  faceReviewKindLabel,
  faceReviewQueueLabel,
  faceReviewApproveTitle,
  faceReviewRejectTitle,
} from '../src/utils/faceReviewKind.js'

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

test('#3548 faceReviewQueueLabel maps all kinds + empty/unknown', () => {
  assert.equal(faceReviewQueueLabel('registration'), '实名核身审核（身份证+人脸）')
  assert.equal(faceReviewQueueLabel('identity'), '身份证复审（身份证正反面）')
  assert.equal(faceReviewQueueLabel('second_doc'), '第二证件复审（仅第二证件照）')
  assert.equal(faceReviewQueueLabel(''), '实名核身审核（身份证+人脸）')
  assert.equal(faceReviewQueueLabel(undefined), '实名核身审核（身份证+人脸）')
  assert.equal(faceReviewQueueLabel('unknown'), '实名核身审核（身份证+人脸）')
})

test('#3548 approve/reject modal titles vary by kind and stay null-safe', () => {
  assert.equal(faceReviewApproveTitle({ kind: 'registration' }), '通过实名核身审核')
  assert.equal(faceReviewApproveTitle({ kind: 'second_doc' }), '通过第二证件复审')
  assert.equal(faceReviewApproveTitle({ kind: 'identity' }), '通过身份证复审')
  assert.equal(faceReviewApproveTitle(null), '通过实名核身审核')
  assert.equal(faceReviewApproveTitle({}), '通过实名核身审核')

  assert.equal(faceReviewRejectTitle({ kind: 'registration' }), '驳回实名核身审核')
  assert.equal(faceReviewRejectTitle({ kind: 'second_doc' }), '驳回第二证件复审')
  assert.equal(faceReviewRejectTitle({ kind: 'identity' }), '驳回身份证复审')
  assert.equal(faceReviewRejectTitle(null), '驳回实名核身审核')
  assert.equal(faceReviewRejectTitle({}), '驳回实名核身审核')
})
