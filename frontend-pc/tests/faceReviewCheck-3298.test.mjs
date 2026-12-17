// #3298：实名审核弹窗纯函数层的定向用例（node --test，无 DOM）。
//
// 覆盖：通过门控真值表（已采录 / 未采录 / second_doc）、载荷键集合、驳回码必填，
// 以及三条「判据可假」的注入负例（确认门移除 / 码表漂移 / 历史旧记录不推断）。
// 运行时渲染与点击由 scripts/verify-3298.mjs 的真实 DOM 证据承担（R4/R5）。
import test from 'node:test'
import assert from 'node:assert/strict'
import { appendFileSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '../..')
const UTIL_PATH = resolve(ROOT, 'frontend-pc/src/utils/faceReviewCheck.js')
const BACKEND_HANDLER = resolve(ROOT, 'backend/handlers/face_review.go')
const TOKEN_FILE = process.env.VERIFY_TOKEN_FILE || ''

const util = await import(pathToFileURL(UTIL_PATH).href)

function emit(name, value) {
  const line = `${name}=${value}`
  console.log(line)
  if (TOKEN_FILE) appendFileSync(TOKEN_FILE, `${line}\n`)
}

const COLLECTED = {
  batch_id: 'b-collected',
  kind: 'registration',
  id_info_collected: true,
  real_name: '王五',
  id_card_no_masked: '****1234',
}
const UNCOLLECTED = { batch_id: 'b-new', kind: 'registration', id_info_collected: false, id_photos: ['f.jpg', 'b.jpg'] }
const SECOND_DOC = { batch_id: 'b-second', kind: 'second_doc' }

const FULL_FORM = {
  realName: '赵六',
  idCardNo: '110101199004041234',
  idCardExpire: '2036-04-04',
  idCardAuthority: '北京市公安局',
  idCardAddress: '北京市海淀区XX路4号',
}

// 把源码写入临时模块后动态 import，用于「注入负例」：负例必须真的改变判据结果，
// 否则断言恒绿、证据无意义。
async function loadMutated(source) {
  const dir = mkdtempSync(join(tmpdir(), 'fr3298-'))
  const file = join(dir, 'mutated.mjs')
  writeFileSync(file, source, 'utf8')
  try {
    return { module: await import(`${pathToFileURL(file).href}?v=${Date.now()}`), cleanup: () => rmSync(dir, { recursive: true, force: true }) }
  } catch (error) {
    rmSync(dir, { recursive: true, force: true })
    throw error
  }
}

// 后端 validRejectCode 的唯一判定：从 case 列表提取码值集合。
function backendRejectCodes() {
  const source = readFileSync(BACKEND_HANDLER, 'utf8')
  const start = source.indexOf('func validRejectCode(')
  assert.ok(start >= 0, 'face_review.go 缺少 validRejectCode')
  const end = source.indexOf('\n}\n', start)
  assert.ok(end > start, 'validRejectCode 函数体未闭合')
  const body = source.slice(start, end)
  return Array.from(body.matchAll(/"([a-z_]+)"/g)).map((m) => m[1])
}

test('通过门控：已采录分支未勾选一律不通过，勾选后才允许提交', () => {
  const unchecked = util.canSubmitApprove({ record: COLLECTED, nameConfirmed: false })
  assert.equal(unchecked.ok, false)
  assert.equal(unchecked.needsConfirm, true)
  assert.match(unchecked.message, /未确认姓名一致性不能通过/)

  const checked = util.canSubmitApprove({ record: COLLECTED, nameConfirmed: true })
  assert.equal(checked.ok, true)
  assert.equal(checked.message, '')
})

test('通过门控：未采录分支 5 项必填 + 18 位证号 + 确认门', () => {
  const empty = util.validateApproveForm({ record: UNCOLLECTED })
  assert.deepEqual(Object.keys(empty.errors).sort(), [
    'id_card_address', 'id_card_authority', 'id_card_expire', 'id_card_no', 'real_name',
  ])

  const badNo = util.validateApproveForm({ record: UNCOLLECTED, ...FULL_FORM, idCardNo: '11010119900' })
  assert.equal(badNo.ok, false)
  assert.match(badNo.errors.id_card_no, /18 位/)

  const filledNoConfirm = util.canSubmitApprove({ record: UNCOLLECTED, ...FULL_FORM, nameConfirmed: false })
  assert.equal(filledNoConfirm.ok, false)
  assert.equal(filledNoConfirm.form.ok, true, '表单本身合法，只是缺确认')

  const filledConfirmed = util.canSubmitApprove({ record: UNCOLLECTED, ...FULL_FORM, nameConfirmed: true })
  assert.equal(filledConfirmed.ok, true)

  const lowerX = util.validateApproveForm({ record: UNCOLLECTED, ...FULL_FORM, idCardNo: '11010119900404123x' })
  assert.equal(lowerX.ok, false, '小写 x 不接受（与后端 18 位校验口径一致）')
  const upperX = util.validateApproveForm({ record: UNCOLLECTED, ...FULL_FORM, idCardNo: '11010119900404123X' })
  assert.equal(upperX.ok, true)
})

test('通过门控：second_doc 批次不要求姓名确认，类型由用户提交只读展示（#3562 + D1）', () => {
  // #3562：审核端无类型选择控件/无介绍信门禁 → 直接可提交（用户类型为权威）。
  const gate = util.canSubmitApprove({ record: SECOND_DOC })
  assert.equal(gate.ok, true)
  assert.equal(gate.needsConfirm, false)

  // 旧客户端仍传类型（含「学生证」）：接受并忽略，不再因缺介绍信判红。
  const legacyStudent = util.canSubmitApprove({ record: SECOND_DOC, secondDocType: 'student' })
  assert.equal(legacyStudent.ok, true, '审核端不选择类型/无介绍信门禁（#3562）')

  // #3562: 只读类型标签函数（空历史值 → 未指定（历史数据））。
  assert.equal(util.secondDocTypeLabel(''), '未指定（历史数据）')
  assert.equal(util.secondDocTypeLabel(null), '未指定（历史数据）')
  assert.equal(util.secondDocTypeLabel('student'), '学生证')
  assert.equal(util.secondDocTypeLabel('legacy-value'), 'legacy-value')
  assert.deepEqual(Object.keys(util.SECOND_DOC_TYPE_LABELS).sort(), ['other', 'student', 'teacher', 'work'])
})

test('通过载荷键集合：注册核身必带确认字段，second_doc 不带', () => {
  const collected = util.buildApprovePayload({ record: COLLECTED, nameConfirmed: true })
  assert.deepEqual(collected, { action: 'approve', name_matches_id_card: true })

  const uncollected = util.buildApprovePayload({ record: UNCOLLECTED, ...FULL_FORM, nameConfirmed: true })
  assert.deepEqual(Object.keys(uncollected).sort(), [
    'action', 'id_card_address', 'id_card_authority', 'id_card_expire', 'id_card_no', 'name_matches_id_card', 'real_name',
  ])
  assert.equal(uncollected.name_matches_id_card, true)
  assert.equal(uncollected.real_name, '赵六')

  // #3562：second_doc 既不带类型（用户提交值唯一权威），也不带姓名确认（D1）。
  const secondDoc = util.buildApprovePayload({ record: SECOND_DOC, secondDocType: 'work', nameConfirmed: true })
  assert.deepEqual(secondDoc, { action: 'approve' })
  assert.equal(Object.prototype.hasOwnProperty.call(secondDoc, 'second_doc_type'), false)
  assert.equal(Object.prototype.hasOwnProperty.call(secondDoc, 'name_matches_id_card'), false)
})

test('驳回：类型必填，仅其他（见审核备注）必填原因（#3547），载荷为 {action, reject_code, reason}', () => {
  assert.equal(util.validateRejectForm({}).ok, false)
  // #3547: 标准 4 类原因选填（翻转旧断言：旧语义「标准码缺原因不通过」已废止）。
  assert.equal(util.validateRejectForm({ rejectCode: 'name_mismatch' }).ok, true)
  assert.equal(util.validateRejectForm({ reason: '照片与本人不符' }).ok, false)
  assert.equal(util.validateRejectForm({ rejectCode: 'bogus', reason: 'x' }).ok, false)
  assert.equal(util.validateRejectForm({ rejectCode: 'other' }).ok, false)

  const ok = util.validateRejectForm({ rejectCode: 'name_mismatch', reason: '  证件与本人不符  ' })
  assert.equal(ok.ok, true)
  assert.deepEqual(util.buildRejectPayload({ rejectCode: 'name_mismatch', reason: '  证件与本人不符  ' }), {
    action: 'reject', reject_code: 'name_mismatch', reason: '证件与本人不符',
  })
  emit('R3_LEGACY_3298_FLIP', 1)
})

test('历史展示：旧记录没有确认留痕 → 未记录（不推断为已确认）', () => {
  assert.equal(util.nameConsistencyLabel({ name_checked: false }), '未记录')
  assert.equal(util.nameConsistencyLabel({}), '未记录')
  assert.equal(util.nameConsistencyLabel(null), '未记录')
  assert.equal(util.nameConsistencyLabel({ name_checked: true, name_consistency: 'matched' }), '已确认一致')
})

test('码表一致性：前端选项集 ≡ 后端 validRejectCode（逐字同集）', async () => {
  const backend = backendRejectCodes().sort()
  const frontend = Array.from(util.REJECT_CODE_VALUES).sort()
  const matched = backend.length === 5 && JSON.stringify(backend) === JSON.stringify(frontend)
  emit('R6_CODES_MATCH_BACKEND', matched ? 1 : 0)
  assert.deepEqual(frontend, backend, '前端驳回码必须与后端 validRejectCode 逐字一致')
  assert.equal(frontend.length, 5)

  // 负例：前端多一个后端不认的码 → 同一判据必须判红（否则断言恒绿）。
  const source = readFileSync(UTIL_PATH, 'utf8')
  const mutatedSource = source.replace(
    "  { value: 'other', label: '其他（见审核备注）' },",
    "  { value: 'other', label: '其他（见审核备注）' },\n  { value: 'name_mismatch_v2', label: '重复码' },",
  )
  assert.notEqual(mutatedSource, source, '负例注入失败：未找到 other 选项行')
  const { module: mutated, cleanup } = await loadMutated(mutatedSource)
  try {
    const drifted = Array.from(mutated.REJECT_CODE_VALUES).sort()
    const detected = JSON.stringify(drifted) !== JSON.stringify(backend) && drifted.length === 6
    emit('R6_NEG_CODE_PARITY_RED', detected ? 1 : 0)
    assert.equal(detected, true, '码表漂移必须被同一判据捕获')
  } finally {
    cleanup()
  }
})

test('注入负例：确认门被移除后，未勾选也能提交（判据必须变红）', async () => {
  const source = readFileSync(UTIL_PATH, 'utf8')
  const gate = 'const ok = form.ok && (!needsConfirm || confirmed)'
  assert.ok(source.includes(gate), '负例注入失败：未找到确认门表达式')
  const mutatedSource = source.replace(gate, 'const ok = form.ok')
  const { module: mutated, cleanup } = await loadMutated(mutatedSource)
  try {
    const leaked = mutated.canSubmitApprove({ record: COLLECTED, nameConfirmed: false })
    const detected = leaked.ok === true
    emit('R6_NEG_CONFIRM_GATE_RED', detected ? 1 : 0)
    assert.equal(detected, true, '移除确认门后同一判据必须判红')
    // 正例在同一判据下必须为 false（对照）。
    assert.equal(util.canSubmitApprove({ record: COLLECTED, nameConfirmed: false }).ok, false)
  } finally {
    cleanup()
  }
})
