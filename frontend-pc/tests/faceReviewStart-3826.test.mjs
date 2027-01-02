// #3826/#3876: PC 实名审核队列「开始审核 → 合并审核对话框（行级接受/拒绝/保留 + 确认/取消）」
// 标题真值表、源码接线与注入负例（node --test，无 DOM；真实 DOM 由 R5 承担）。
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

function mergedModalWiring(text) {
  const hasComponent = /export function FaceReviewReviewModal\s*\(/.test(text)
  const hasSignature = /export function FaceReviewReviewModal\s*\([^)]*\bonConfirm\b[^)]*\)/.test(text)
  const hasReviewModal = text.includes('data-testid="review-modal"')
  const hasPrimary = text.includes('data-testid="primary-review-row"') &&
    text.includes('testPrefix="primary"') && text.includes("values={['accepted', 'rejected']}")
  const hasSecond = text.includes('data-testid="second-doc-row"') &&
    text.includes('testPrefix="second"') && text.includes("values={['retained', 'rejected']}")
  const hasConfirm = /data-testid="review-confirm"[\s\S]{0,200}disabled=\{!gate\.ok\}/.test(text) ||
    /disabled=\{!gate\.ok\}[\s\S]{0,200}data-testid="review-confirm"/.test(text)
  const hasCancel = text.includes('data-testid="review-cancel"')
  const hasTitle = text.includes('title={faceReviewReviewTitle(record)}')
  const noOldApprovePayload = !text.includes('action: \'approve\'')
  return hasComponent && hasSignature && hasReviewModal && hasPrimary && hasSecond &&
    hasConfirm && hasCancel && hasTitle && noOldApprovePayload
}

function pageMergedWiring(text) {
  const hasReviewModal = /<FaceReviewReviewModal\b/.test(text)
  const onConfirm = /onConfirm=\{handleConfirm\}/.test(text)
  const hasOpen = text.includes('faceReviewApi.openReviewSession') && text.includes('handleStartReview')
  const confirmBlockMatch = text.match(/const handleConfirm = async \(payload\) => \{[\s\S]*?\n  \}/)
  const confirmBlock = confirmBlockMatch ? confirmBlockMatch[0] : ''
  const closesAndRefreshes = confirmBlock.includes('setApproving(null)') && confirmBlock.includes('fetchQueue()')
  const staleHandling = confirmBlock.includes('40904') && confirmBlock.includes('staleSessionMessage')
  const noOldRejectModal = !text.includes('<FaceReviewRejectModal')
  return hasReviewModal && onConfirm && hasOpen && closesAndRefreshes && staleHandling && noOldRejectModal
}

test('#3826/#3876 审核对话框标题真值表', () => {
  const reg = faceReviewReviewTitle({ kind: 'registration' }) === '审核实名核身'
  const identity = faceReviewReviewTitle({ kind: 'identity' }) === '审核身份证复审'
  const second = faceReviewReviewTitle({ kind: 'second_doc' }) === '审核第二证件复审'
  const nullFallback = faceReviewReviewTitle(null) === '审核实名核身'
  const rejectUnchanged = faceReviewRejectTitle({ kind: 'registration' }) === '驳回实名核身审核'
  emit('FR3826_TITLE_REGISTRATION', reg ? 1 : 0)
  emit('FR3826_TITLE_IDENTITY', identity ? 1 : 0)
  emit('FR3826_TITLE_SECOND_DOC', second ? 1 : 0)
  emit('FR3826_TITLE_NULL_FALLBACK', nullFallback ? 1 : 0)
  assert.equal(reg && identity && second && nullFallback && rejectUnchanged, true)
})

test('#3826 队列行内仅「开始审核」按钮（负例：注入旧行内双按钮 → 判红）', () => {
  const ok = pageSingleStartAction(pageSource)
  emit('FR3826_WIRING_START_BUTTON', ok ? 1 : 0)
  assert.equal(ok, true, '队列行内操作列必须只有一个「开始审核」按钮')
  const col = actionColumn(pageSource)
  const plantedCol = col.replace(
    /<Button[\s\S]*?<\/Button>/,
    '<Space><Button size="small" onClick={() => setApproving(record)}>通过</Button>' +
      '<Button size="small" danger onClick={() => setReviewing(record)}>驳回</Button></Space>',
  )
  assert.notEqual(plantedCol, col)
  const plantedOk = pageSingleStartAction(pageSource.replace(col, plantedCol))
  emit('FR3826_NEG_ROW_TWO_BUTTONS_RED', plantedOk === false ? 1 : 0)
  assert.equal(plantedOk, false)
})

test('#3876 合并审核对话框行级控件与确认/取消门控（负例：去掉确认禁用 → 判红）', () => {
  const ok = mergedModalWiring(modalsSource)
  emit('FR3826_WIRING_REVIEW_BUTTONS', ok ? 1 : 0)
  assert.equal(ok, true, '合并审核对话框必须提供行级接受/拒绝/保留 + 确认/取消与门控')
  const planted = modalsSource.replace(
    /disabled=\{!gate\.ok\}/,
    'disabled={false}',
  )
  assert.notEqual(planted, modalsSource)
  const plantedOk = mergedModalWiring(planted)
  emit('FR3826_NEG_CONFIRM_GATE_RED', plantedOk === false ? 1 : 0)
  assert.equal(plantedOk, false)
})

test('#3876 页面接线：开始审核先 open 会话，确认携带 token 并处理 40904 刷新', () => {
  const ok = pageMergedWiring(pageSource)
  emit('FR3826_WIRING_REJECT_CALLBACK', ok ? 1 : 0)
  emit('FR3826_WIRING_CANCEL_KEEPS_REVIEW', ok ? 1 : 0)
  assert.equal(ok, true, '页面必须接线 openReviewSession + handleConfirm + 40904 刷新')
})
