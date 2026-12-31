// #3604：第二证件复审（kind=second_doc）驳回文案/选项按 kind 区分（node --test，无 DOM）。
//
// 覆盖：second_doc 选项集仅 2 项且无身份证文案、registration/identity 保持 5 项原口径、
// rejectCodeLabel/validateRejectForm 的 kind 分支、前后端码表/标签一致性（解析 Go 源码），
// 以及两条可执行注入负例。真实 DOM 渲染由 scripts/verify-3604.mjs 承担（R3）。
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

async function loadMutated(source) {
  const dir = mkdtempSync(join(tmpdir(), 'fr3604-'))
  const file = join(dir, 'mutated.mjs')
  writeFileSync(file, source, 'utf8')
  try {
    return {
      module: await import(`${pathToFileURL(file).href}?v=${Date.now()}`),
      cleanup: () => rmSync(dir, { recursive: true, force: true }),
    }
  } catch (error) {
    rmSync(dir, { recursive: true, force: true })
    throw error
  }
}

function backendRejectCodes(source) {
  const start = source.indexOf('func validRejectCode(')
  assert.ok(start >= 0, 'face_review.go 缺少 validRejectCode')
  const end = source.indexOf('\n}\n', start)
  assert.ok(end > start, 'validRejectCode 函数体未闭合')
  const body = source.slice(start, end)
  return Array.from(body.matchAll(/"([a-z_]+)"/g)).map((m) => m[1])
}

// 按顶层逗号切分（忽略字符串字面量内的逗号）。
function splitTopLevelComma(raw) {
  const parts = []
  let cur = ''
  let inStr = false
  let esc = false
  for (const ch of raw) {
    if (inStr) {
      cur += ch
      if (esc) esc = false
      else if (ch === '\\') esc = true
      else if (ch === '"') inStr = false
      continue
    }
    if (ch === '"') {
      inStr = true
      cur += ch
      continue
    }
    if (ch === ',') {
      parts.push(cur.trim())
      cur = ''
      continue
    }
    cur += ch
  }
  if (cur.trim()) parts.push(cur.trim())
  return parts
}

// #3828: secondDocRejectCodeText 现以动态表达式（label + "..."）返回；
// 以 label='第二证件' 对 Go 字符串拼接表达式求值。
function evalSecondDocExpr(expr, labelValue) {
  const operands = []
  let cur = ''
  let inStr = false
  let esc = false
  for (const ch of expr) {
    if (inStr) {
      cur += ch
      if (esc) esc = false
      else if (ch === '\\') esc = true
      else if (ch === '"') inStr = false
      continue
    }
    if (ch === '"') {
      inStr = true
      cur += ch
      continue
    }
    if (ch === '+') {
      operands.push(cur.trim())
      cur = ''
      continue
    }
    cur += ch
  }
  if (cur.trim()) operands.push(cur.trim())
  return operands.map((operand) => {
    if (operand === 'label') return labelValue
    const m = operand.match(/^"((?:[^"\\]|\\.)*)"$/)
    assert.ok(m, `secondDocRejectCodeText 返回表达式无法求值: ${operand}`)
    return m[1].replace(/\\(.)/g, '$1')
  }).join('')
}

// 解析后端 secondDocRejectCodeText 的 (code -> [label, guidance]) 映射（含 default → other）。
function backendSecondDocCopy(source) {
  const start = source.indexOf('func secondDocRejectCodeText(')
  assert.ok(start >= 0, 'face_review.go 缺少 secondDocRejectCodeText')
  const end = source.indexOf('\n}\n', start)
  assert.ok(end > start, 'secondDocRejectCodeText 函数体未闭合')
  const body = source.slice(start, end)
  const map = {}
  const labelValue = '第二证件'
  const returnPair = (raw) => {
    const parts = splitTopLevelComma(raw)
    assert.equal(parts.length, 2, `secondDocRejectCodeText 返回值必须成对: ${raw}`)
    return parts.map((p) => evalSecondDocExpr(p, labelValue))
  }
  const caseRe = /case "([a-z_]+)":\s*\n\s*return ([^\n]+)/g
  for (const m of body.matchAll(caseRe)) {
    map[m[1]] = returnPair(m[2].trim())
  }
  const defRe = /default:\s*\n\s*return ([^\n]+)/m
  const def = body.match(defRe)
  if (def) map.other = returnPair(def[1].trim())
  return map
}

test('second_doc 选项集恰 2 项（第二证件语义，无身份证文案）；其他 kind 保持 5 项原口径', () => {
  const sdOptions = util.rejectCodeOptionsForKind('second_doc')
  const sdValues = sdOptions.map((o) => o.value)
  const sdTwo = sdOptions.length === 2
    && sdValues.includes('id_photo_unclear')
    && sdValues.includes('other')
  emit('S3604_FE_SD_OPTIONS_TWO', sdTwo ? 1 : 0)
  assert.equal(sdTwo, true, 'second_doc 选项集必须恰为 id_photo_unclear/other 2 项')

  const noIdCard = sdOptions.every((o) => !String(o.label).includes('身份证'))
    && sdOptions.some((o) => o.label === '第二证件照片不清晰或不完整')
  emit('S3604_FE_SD_NO_ID_CARD_LABEL', noIdCard ? 1 : 0)
  assert.equal(noIdCard, true, 'second_doc 选项标签不得含身份证文案')

  const regOptions = util.rejectCodeOptionsForKind('registration')
  const identityOptions = util.rejectCodeOptionsForKind('identity')
  const defaultOptions = util.rejectCodeOptionsForKind(undefined)
  const regFive = regOptions.length === 5 && identityOptions.length === 5 && defaultOptions.length === 5
    && regOptions.every((o) => util.REJECT_CODE_OPTIONS.some((r) => r.value === o.value && r.label === o.label))
  emit('S3604_FE_REG_OPTIONS_FIVE', regFive ? 1 : 0)
  assert.equal(regFive, true)

  const regUnchanged = util.REJECT_CODE_VALUES.length === 5
    && util.rejectCodeLabel('id_photo_unclear', 'registration') === '身份证照片不清晰或不完整'
    && util.rejectCodeLabel('name_mismatch', 'identity') === '姓名与身份证不一致'
    && util.rejectCodeLabel('id_expired') === '身份证已过期'
    && util.rejectCodeLabel('id_photo_unclear', 'second_doc') === '第二证件照片不清晰或不完整'
    && util.rejectCodeLabel('bogus', 'second_doc') === '-'
    && util.rejectCodeLabel('bogus', 'registration') === '-'
  emit('S3604_FE_REG_COPY_UNCHANGED', regUnchanged ? 1 : 0)
  assert.equal(regUnchanged, true, 'registration/identity 标签口径必须逐字不变')
})

test('validateRejectForm 按 kind 选择允许集合，载荷形状不变', () => {
  assert.equal(util.validateRejectForm({ rejectCode: 'id_photo_unclear', kind: 'second_doc' }).ok, true)
  assert.equal(util.validateRejectForm({ rejectCode: 'name_mismatch', kind: 'second_doc' }).ok, false)
  assert.equal(util.validateRejectForm({ rejectCode: 'name_mismatch', kind: 'second_doc' }).errors.reject_code, '驳回类型无效')
  assert.equal(util.validateRejectForm({ rejectCode: 'name_mismatch' }).ok, true)
  assert.equal(util.validateRejectForm({ rejectCode: 'name_mismatch', kind: 'registration' }).ok, true)
  assert.equal(util.validateRejectForm({ rejectCode: 'other', kind: 'second_doc' }).ok, false)
  assert.equal(util.validateRejectForm({ rejectCode: 'other', reason: '补充材料', kind: 'second_doc' }).ok, true)
  assert.deepEqual(util.buildRejectPayload({ rejectCode: 'id_photo_unclear', reason: '  ' }), {
    action: 'reject', reject_code: 'id_photo_unclear', reason: '',
  })
})

test('前后端码表/第二证件标签一致性（解析 Go 源码）', async () => {
  const backendSource = readFileSync(BACKEND_HANDLER, 'utf8')
  const backendWire = backendRejectCodes(backendSource).sort()
  const frontWire = Array.from(util.REJECT_CODE_VALUES).sort()
  const wireSame = backendWire.length === 5 && JSON.stringify(backendWire) === JSON.stringify(frontWire)

  const backendMap = backendSecondDocCopy(backendSource)
  const expectedKeys = ['id_expired', 'id_photo_unclear', 'name_mismatch', 'other', 'selfie_mismatch']
  const frontKeys = Object.keys(util.SECOND_DOC_REJECT_CODE_LABELS).sort()
  const labelsSame = wireSame
    && JSON.stringify(frontKeys) === JSON.stringify(expectedKeys)
    && JSON.stringify(Object.keys(backendMap).sort()) === JSON.stringify(expectedKeys)
    && expectedKeys.every((code) => util.SECOND_DOC_REJECT_CODE_LABELS[code] === backendMap[code][0])
  emit('S3604_FE_SD_LABELS_MATCH_BACKEND', labelsSame ? 1 : 0)
  assert.equal(wireSame, true, 'REJECT_CODE_VALUES 必须与 validRejectCode 逐字同集')
  assert.equal(labelsSame, true, 'SECOND_DOC_REJECT_CODE_LABELS 必须与后端 secondDocRejectCodeText 逐字一致')

  const subsetOK = util.SECOND_DOC_REJECT_CODE_VALUES.every((v) => frontWire.includes(v))
    && util.SECOND_DOC_REJECT_CODE_VALUES.includes('other')
  assert.equal(subsetOK, true, 'second_doc 选项值必须是 wire 集子集且保留 other')

  const noIdCardCopies = expectedKeys.every((code) => {
    const [label, guidance] = backendMap[code]
    return !String(label).includes('身份证') && !String(guidance).includes('身份证')
      && !String(label).includes('人脸') && !String(guidance).includes('人脸')
      && !String(label).includes('实名认证') && !String(guidance).includes('实名认证')
  }) && Object.values(util.SECOND_DOC_REJECT_CODE_LABELS).every((label) => !label.includes('身份证'))
  assert.equal(noIdCardCopies, true, '第二证件标签/指引不得含身份证/人脸/实名认证')

  // 注入负例 ①：rejectCodeOptionsForKind 退化为永远返回全局 5 项 → 同一判据必须判红。
  const source = readFileSync(UTIL_PATH, 'utf8')
  const anchor = "return kind === 'second_doc' ? SECOND_DOC_REJECT_CODE_OPTIONS : REJECT_CODE_OPTIONS"
  assert.ok(source.includes(anchor), '负例注入失败：未找到 rejectCodeOptionsForKind 分支')
  const mutatedSource = source.replace(anchor, 'return REJECT_CODE_OPTIONS')
  assert.notEqual(mutatedSource, source)
  const { module: mutated, cleanup } = await loadMutated(mutatedSource)
  try {
    const leaked = mutated.rejectCodeOptionsForKind('second_doc')
    const detected = leaked.length !== 2 || leaked.some((o) => String(o.label).includes('身份证'))
    emit('S3604_FE_NEG_KIND_TABLE_RED', detected ? 1 : 0)
    assert.equal(detected, true, '绕过 kind 选项过滤必须被同一判据捕获')
    assert.equal(util.rejectCodeOptionsForKind('second_doc').length, 2)
  } finally {
    cleanup()
  }

  // 注入负例 ②：后端 secondDocRejectCodeText 的 id_photo_unclear 标签退回身份证口径 → 一致性判据必须判红。
  const mutatedBackend = backendSource.replace(
    'return label + "照片不清晰或不完整", "请重新上传清晰、完整的" + label + "照片"',
    'return "身份证照片不清晰或不完整", "请重新上传清晰、完整的" + label + "照片"',
  )
  assert.notEqual(mutatedBackend, backendSource, '负例注入失败：未找到后端 id_photo_unclear 第二证件标签')
  const driftedMap = backendSecondDocCopy(mutatedBackend)
  const driftedDetected = expectedKeys.some((code) => util.SECOND_DOC_REJECT_CODE_LABELS[code] !== driftedMap[code][0])
  emit('S3604_FE_NEG_LABEL_PARITY_RED', driftedDetected ? 1 : 0)
  assert.equal(driftedDetected, true, '后端标签漂移必须被同一一致性判据捕获')
})
