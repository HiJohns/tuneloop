// #3876: merged PC review dialog pure logic + wiring tests (node --test).
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { dirname, resolve } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '../..')
const util = await import(pathToFileURL(resolve(ROOT, 'frontend-pc/src/utils/faceReviewCheck.js')).href)
const page = readFileSync(resolve(ROOT, 'frontend-pc/src/pages/admin/face-review/index.jsx'), 'utf8')
const modals = readFileSync(resolve(ROOT, 'frontend-pc/src/components/FaceReviewModals.jsx'), 'utf8')
const api = readFileSync(resolve(ROOT, 'frontend-pc/src/services/api.js'), 'utf8')

const baseRecord = {
  batch_id: 'b1',
  kind: 'registration',
  includes_second_doc: true,
  id_info_collected: true,
  review_target: '身份证和学生证',
  second_doc_type: 'student',
  id_photo_front: 'f.jpg',
  id_photo_back: 'b.jpg',
  id_photo_other: 's.jpg',
}

test('merged row-level gating: primary accept requires name confirm; second decision required', () => {
  const missingSecond = util.canSubmitMergedReview({
    record: baseRecord, primaryDecision: 'accepted', secondDecision: '', nameConfirmed: true,
  })
  assert.equal(missingSecond.ok, false)
  const noConfirm = util.canSubmitMergedReview({
    record: baseRecord, primaryDecision: 'accepted', secondDecision: 'accepted', nameConfirmed: false,
  })
  assert.equal(noConfirm.ok, false)
  const ok = util.canSubmitMergedReview({
    record: baseRecord, primaryDecision: 'accepted', secondDecision: 'accepted', nameConfirmed: true,
  })
  assert.equal(ok.ok, true)
})

test('primary rejected switches second to retained/rejected; accepted is invalid', () => {
  const invalid = util.canSubmitMergedReview({
    record: baseRecord, primaryDecision: 'rejected', primaryRejectCode: 'id_photo_unclear',
    secondDecision: 'accepted',
  })
  assert.equal(invalid.ok, false)
  const retained = util.canSubmitMergedReview({
    record: baseRecord, primaryDecision: 'rejected', primaryRejectCode: 'id_photo_unclear',
    secondDecision: 'retained',
  })
  assert.equal(retained.ok, true)
  const rejected = util.canSubmitMergedReview({
    record: baseRecord, primaryDecision: 'rejected', primaryRejectCode: 'id_photo_unclear',
    secondDecision: 'rejected', secondRejectCode: 'other', secondRejectReason: '',
  })
  assert.equal(rejected.ok, false)
})

test('payload carries session_token and row-level decisions', () => {
  const payload = util.buildMergedReviewPayload({
    record: baseRecord, sessionToken: 'tok-123',
    primaryDecision: 'accepted', secondDecision: 'rejected',
    secondRejectCode: 'id_photo_unclear', secondRejectReason: '',
    nameConfirmed: true,
  })
  assert.equal(payload.session_token, 'tok-123')
  assert.equal(payload.primary.decision, 'accepted')
  assert.equal(payload.second_doc.decision, 'rejected')
  assert.equal(payload.second_doc.reject_code, 'id_photo_unclear')
  assert.equal(payload.name_matches_id_card, true)

  const rejectedPayload = util.buildMergedReviewPayload({
    record: baseRecord, sessionToken: 'tok-2',
    primaryDecision: 'rejected', primaryRejectCode: 'other', primaryRejectReason: 'blurry',
    secondDecision: 'retained',
  })
  assert.equal(rejectedPayload.primary.decision, 'rejected')
  assert.equal(rejectedPayload.second_doc.decision, 'retained')
})

test('queue review target labels follow session contents', () => {
  assert.equal(util.reviewTargetLabel({ ...baseRecord, includes_second_doc: true, second_doc_type: 'student' }), '身份证和学生证')
  assert.equal(util.reviewTargetLabel({ ...baseRecord, includes_second_doc: false, review_target: '' }), '身份证')
  assert.equal(util.reviewTargetLabel({ kind: 'second_doc', second_doc_type: '' }), '第二证件（未指定类型）')
})

test('PC wiring: open session api + row-level controls + 40904 refresh', () => {
  assert.match(api, /openReviewSession:\s*\(batchId\)\s*=>\s*api\.post\(`\/admin\/face-review\/\$\{batchId\}\/open`\)/)
  assert.match(page, /faceReviewApi\.openReviewSession/)
  assert.match(page, /session_token/)
  assert.match(page, /40904/)
  assert.match(page, /data-testid="queue-review-target"/)
  assert.match(modals, /testPrefix="primary"/)
  assert.match(modals, /testPrefix="second"/)
  assert.match(modals, /values=\{\['retained', 'rejected'\]\}/)
  assert.match(modals, /data-testid="review-confirm"/)
  assert.match(modals, /data-testid="review-cancel"/)
})
