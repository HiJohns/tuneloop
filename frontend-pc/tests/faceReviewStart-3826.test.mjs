// #3826：PC 实名审核队列「开始审核 → 审核对话框 通过/拒绝 → 拒绝再弹驳回框」
// 的标题真值表、源码接线与注入负例（node --test，无 DOM；真实 DOM 由 R2 承担）。
import test from 'node:test'
import assert from 'node:assert/strict'
import { appendFileSync, readFileSync } from 'node:fs'
import { dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

import {
  faceReviewReviewTitle,
  faceReviewRejectTitle,
} from '../src/utils/faceReviewKind.js'

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '../..')
const PAGE = 'frontend-pc/src/pages/admin/face-review/index.jsx'
const MODALS = 'frontend-pc/src/components/FaceReviewModals.jsx'
const TOKEN_FILE = process.env.VERIFY_TOKEN_FILE || ''

const pageSource = readFileSync(resolve(ROOT, PAGE), 'utf8')
const modalsSource = readFileSync(resolve(ROOT, MODALS), 'utf8')

function emit(name, value) {
  const line = `${name}=${value}`
  console.log(line)
  if (TOKEN_FILE) appendFileSync(TOKEN_FILE, `${line}\n`)
}

function actionColumn(text) {
  const start = text.indexOf("title: '操作'")
  const end = text.indexOf('// #2242: 历史列表列')
  if (start < 0 || end < 0 || end <= start) return ''
  return text.slice(start, end)
}

// 队列行内操作列只允许一个「开始审核」按钮：无行内通过/驳回按钮与旧回调。
function pageSingleStartAction(text) {
  const col = actionColumn(text)
  if (!col) return false
  const buttonCount = (col.match(/<Button\b/g) || []).length
  const hasStart = col.includes('data-testid="queue-start-review"') && col.includes('开始审核')
  const hasOldRow = />\s*(通过|驳回)\s*</.test(col) ||
    col.includes('setReviewing(record)') ||
    col.includes('CheckCircleOutlined') ||
    col.includes('CloseCircleOutlined')
  return buttonCount === 1 && hasStart && !hasOldRow
}

// 审核对话框必须同时有「拒绝」「通过」两个按钮、通过门控仍绑定 !gate.ok，
// 且标题走中性 faceReviewReviewTitle，不再出现旧「确认通过」文案。
function reviewModalWiring(text) {
  const hasComponent = /export function FaceReviewReviewModal\s*\(/.test(text)
  const hasSignature = /export function FaceReviewReviewModal\s*\([^)]*\bonReject\b[^)]*\)/.test(text)
  const hasReviewModal = text.includes('data-testid="review-modal"')
  const hasRejectBtn = /data-testid="review-reject"[\s\S]{0,200}>\s*拒绝\s*</.test(text)
  const hasApproveBtn = /data-testid="approve-submit"[\s\S]{0,200}>\s*通过\s*</.test(text)
  const hasGate = /data-testid="approve-submit"[\s\S]{0,200}disabled=\{!gate\.ok\}/.test(text) ||
    /disabled=\{!gate\.ok\}[\s\S]{0,200}data-testid="approve-submit"/.test(text)
  const hasTitle = text.includes('title={faceReviewReviewTitle(record)}')
  const noOldOkText = !text.includes('确认通过')
  return hasComponent && hasSignature && hasReviewModal && hasRejectBtn &&
    hasApproveBtn && hasGate && hasTitle && noOldOkText
}

function pageRejectCallbackWiring(text) {
  const hasReviewModal = /<FaceReviewReviewModal\b/.test(text)
  const onReject = /onReject=\{\(\)\s*=>\s*setReviewing\(approving\)\}/.test(text)
  const hasApproveCancel = /<FaceReviewReviewModal[\s\S]*?onCancel=\{\(\)\s*=>\s*setApproving\(null\)\}/.test(text)
  const rejectBlockMatch = text.match(/const handleReject = async \(payload\) => \{[\s\S]*?\n  \}/)
  const rejectBlock = rejectBlockMatch ? rejectBlockMatch[0] : ''
  const closesBoth = rejectBlock.includes('setReviewing(null)') && rejectBlock.includes('setApproving(null)')
  const approveBlockMatch = text.match(/const handleApprove = async \(payload\) => \{[\s\S]*?\n  \}/)
  const approveBlock = approveBlockMatch ? approveBlockMatch[0] : ''
  const approveCloses = approveBlock.includes('setApproving(null)') && approveBlock.includes('setReviewing(null)')
  return hasReviewModal && onReject && hasApproveCancel && closesBoth && approveCloses
}

function rejectCancelKeepsReview(text) {
  const blockMatch = text.match(/<FaceReviewRejectModal[\s\S]*?\/>/)
  const block = blockMatch ? blockMatch[0] : ''
  const cancelOnlyReviewing = block.includes('onCancel={() => setReviewing(null)}') &&
    !block.includes('setApproving(null)')
  const reviewOnRejectKeepsApproving = /onReject=\{\(\)\s*=>\s*setReviewing\(approving\)\}/.test(text)
  return Boolean(block) && cancelOnlyReviewing && reviewOnRejectKeepsApproving
}

test('#3826 审核对话框标题真值表（旧「通过…」标题不再是审核框标题）', () => {
  const reg = faceReviewReviewTitle({ kind: 'registration' }) === '审核实名核身'
  const identity = faceReviewReviewTitle({ kind: 'identity' }) === '审核身份证复审'
  const second = faceReviewReviewTitle({ kind: 'second_doc' }) === '审核第二证件复审'
  const nullFallback = faceReviewReviewTitle(null) === '审核实名核身' &&
    faceReviewReviewTitle({}) === '审核实名核身' &&
    faceReviewReviewTitle({ kind: '' }) === '审核实名核身' &&
    faceReviewReviewTitle({ kind: 'unknown' }) === '审核实名核身'
  const oldTitlesAbsent = faceReviewReviewTitle({ kind: 'registration' }) !== '通过实名核身审核' &&
    faceReviewReviewTitle({ kind: 'identity' }) !== '通过身份证复审' &&
    faceReviewReviewTitle({ kind: 'second_doc' }) !== '通过第二证件复审'
  const rejectUnchanged = faceReviewRejectTitle({ kind: 'registration' }) === '驳回实名核身审核' &&
    faceReviewRejectTitle({ kind: 'identity' }) === '驳回身份证复审' &&
    faceReviewRejectTitle({ kind: 'second_doc' }) === '驳回第二证件复审'

  emit('FR3826_TITLE_REGISTRATION', reg ? 1 : 0)
  emit('FR3826_TITLE_IDENTITY', identity ? 1 : 0)
  emit('FR3826_TITLE_SECOND_DOC', second ? 1 : 0)
  emit('FR3826_TITLE_NULL_FALLBACK', nullFallback ? 1 : 0)

  assert.equal(reg, true)
  assert.equal(identity, true)
  assert.equal(second, true)
  assert.equal(nullFallback, true)
  assert.equal(oldTitlesAbsent, true, '审核框标题不得再使用旧「通过…」文案')
  assert.equal(rejectUnchanged, true, '驳回标题保持既有「驳回…」口径')
})

test('#3826 队列行内仅「开始审核」按钮（负例：注入旧行内双按钮 → 判红）', () => {
  const ok = pageSingleStartAction(pageSource)
  emit('FR3826_WIRING_START_BUTTON', ok ? 1 : 0)
  assert.equal(ok, true, '队列行内操作列必须只有一个「开始审核」按钮')

  const col = actionColumn(pageSource)
  assert.ok(col, '未定位到队列操作列')
  const plantedCol = col.replace(
    /<Button[\s\S]*?<\/Button>/,
    '<Space><Button size="small" onClick={() => setApproving(record)}>通过</Button>' +
      '<Button size="small" danger onClick={() => setReviewing(record)}>驳回</Button></Space>',
  )
  assert.notEqual(plantedCol, col, '负例注入失败：未找到行内开始审核按钮')
  const planted = pageSource.replace(col, plantedCol)
  const plantedOk = pageSingleStartAction(planted)
  emit('FR3826_NEG_ROW_TWO_BUTTONS_RED', plantedOk === false ? 1 : 0)
  assert.equal(plantedOk, false, '注入旧行内双按钮后判据必须判红')
})

test('#3826 审核对话框同时渲染拒绝/通过并保留门控（负例：去掉拒绝回调/按钮 → 判红）', () => {
  const ok = reviewModalWiring(modalsSource)
  emit('FR3826_WIRING_REVIEW_BUTTONS', ok ? 1 : 0)
  assert.equal(ok, true, '审核对话框必须提供「拒绝」「通过」并保留通过门控')

  const planted = modalsSource
    .replace(/export function FaceReviewReviewModal\(\{([^}]*)\}\)/, (m, params) => {
      const cleaned = params.split(',').map((p) => p.trim()).filter((p) => p && !p.startsWith('onReject')).join(', ')
      return `export function FaceReviewReviewModal({${cleaned}})`
    })
    .replace(/<Button\s+key="reject"[\s\S]*?<\/Button>,/, '')
  assert.notEqual(planted, modalsSource, '负例注入失败：未找到拒绝按钮/回调')
  const plantedOk = reviewModalWiring(planted)
  emit('FR3826_NEG_REJECT_BUTTON_MISSING_RED', plantedOk === false ? 1 : 0)
  assert.equal(plantedOk, false, '去掉拒绝按钮/回调后判据必须判红')
})

test('#3826 页面接线：审核框拒绝回调与驳回/通过后关闭刷新', () => {
  const ok = pageRejectCallbackWiring(pageSource)
  emit('FR3826_WIRING_REJECT_CALLBACK', ok ? 1 : 0)
  assert.equal(ok, true, '页面必须把当前 approving 传给 setReviewing，成功后关闭两层并刷新')
})

test('#3826 取消驳回只关闭驳回框、保留审核框', () => {
  const ok = rejectCancelKeepsReview(pageSource)
  emit('FR3826_WIRING_CANCEL_KEEPS_REVIEW', ok ? 1 : 0)
  assert.equal(ok, true, '驳回弹窗取消只能清 reviewing，不得误关审核框')
})
