// #3298：PC 审核页接线与「确认态唯一来源」的静态断言（R6，Decision Lock D4 的
// UI static 豁免——运行时渲染/点击由 R4/R5 的真实 DOM 证据承担）。
//
// 这里只钉三件事：
//   * 页面不自己拼载荷（确认字段字面量只在 util 出现，页面走 util）；
//   * 确认态只能由 Checkbox 的 onChange 写入（任何预填/OCR 都不能置确认）；
//   * 历史列表/详情接入了姓名一致性、确认时间与驳回类型。
//
// 每条判据都配一条真实可执行的注入负例，避免恒绿。
import test from 'node:test'
import assert from 'node:assert/strict'
import { appendFileSync, readFileSync } from 'node:fs'
import { dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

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

// 页面必须经 util 生成载荷：引用 util + 不出现确认字段字面量 + 用两个受控弹窗。
function pageUsesUtil(text) {
  const importsUtil = /from '\.\.\/\.\.\/\.\.\/utils\/faceReviewCheck'/.test(text)
  const literalCount = (text.match(/name_matches_id_card/g) || []).length
  const usesModals = /from '\.\.\/\.\.\/\.\.\/components\/FaceReviewModals'/.test(text) &&
    /<FaceReviewApproveModal/.test(text) && /<FaceReviewRejectModal/.test(text)
  return importsUtil && literalCount === 0 && usesModals
}

// 确认态唯一来源：所有 setNameConfirmed 调用里，只有一条写入非 false 值，
// 且必须来自 Checkbox 的 onChange（重置为 false 的调用不授予确认态，允许存在）。
function confirmOnlyFromCheckbox(text) {
  const calls = Array.from(text.matchAll(/setNameConfirmed\(([^)]*)\)/g)).map((m) => ({
    arg: m[1].trim(),
    line: text.slice(text.lastIndexOf('\n', m.index) + 1, text.indexOf('\n', m.index)),
  }))
  const grants = calls.filter((call) => call.arg !== 'false')
  if (grants.length !== 1) return false
  const grant = grants[0]
  return grant.arg === 'e.target.checked' && /onChange=\{\(e\) => setNameConfirmed\(e\.target\.checked\)\}/.test(grant.line)
}

test('页面经 util + 受控弹窗生成载荷，不内联确认字段（负例：内联字面量 → 判红）', () => {
  const ok = pageUsesUtil(pageSource)
  emit('R6_PAGE_USES_UTIL', ok ? 1 : 0)
  assert.equal(ok, true, '页面必须通过 util/弹窗生成载荷')

  // 负例：页面内联确认字段（绕过 util）→ 同一判据必须判红。
  const planted = pageSource.replace(
    "import { faceReviewApi } from '../../../services/api'",
    "import { faceReviewApi } from '../../../services/api'\nconst inlinePayload = { action: 'approve', name_matches_id_card: true }",
  )
  assert.notEqual(planted, pageSource, '负例注入失败：未找到 api 引入行')
  assert.equal(pageUsesUtil(planted), false, '内联确认字段必须被捕获')
})

test('确认态只来自 Checkbox onChange（负例：预填置确认 → 判红）', () => {
  const ok = confirmOnlyFromCheckbox(modalsSource)
  emit('R6_CONFIRM_ONLY_FROM_CHECKBOX', ok ? 1 : 0)
  assert.equal(ok, true, '确认态必须只由勾选框写入')

  // 负例：模拟「OCR/预填把确认态置 true」的注入 → 同一判据必须判红。
  const planted = modalsSource.replace(
    '  const gate = canSubmitApprove({',
    '  if (record && record.real_name) setNameConfirmed(true)\n  const gate = canSubmitApprove({',
  )
  assert.notEqual(planted, modalsSource, '负例注入失败：未找到 gate 计算位置')
  assert.equal(confirmOnlyFromCheckbox(planted), false, '预填置确认必须被捕获')
})

test('历史列表/详情接入姓名一致性、确认时间与驳回类型', () => {
  const checks = {
    utilLabels: /nameConsistencyLabel/.test(pageSource) && /rejectCodeLabel/.test(pageSource),
    filter: /params\.reject_code = historyRejectCode/.test(pageSource),
    columns: /title: '姓名一致性'/.test(pageSource) && /dataIndex: 'name_checked_at'/.test(pageSource) &&
      /dataIndex: 'reject_code'/.test(pageSource),
    detail: /historyDetail\.name_checked_at/.test(pageSource) && /historyDetail\.reject_code/.test(pageSource),
  }
  assert.deepEqual(checks, {
    utilLabels: true, filter: true, columns: true, detail: true,
  })
})
