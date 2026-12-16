// #3547：实名审核驳回原因真值表（node --test，无 DOM）。
//
// 标准 4 类（name_mismatch / id_photo_unclear / selfie_mismatch / id_expired）
// reason 选填（空串/空白均 ok）；仅 other（见审核备注）reason 必填。
// 两条可执行注入负例证明判据不是恒绿；真实 DOM 交互证据由 scripts/verify-3547.mjs 承担（R2）。
import test from 'node:test'
import assert from 'node:assert/strict'
import { appendFileSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '../..')
const UTIL_PATH = resolve(ROOT, 'frontend-pc/src/utils/faceReviewCheck.js')
const TOKEN_FILE = process.env.VERIFY_TOKEN_FILE || ''

const util = await import(pathToFileURL(UTIL_PATH).href)

function emit(name, value) {
  const line = `${name}=${value}`
  console.log(line)
  if (TOKEN_FILE) appendFileSync(TOKEN_FILE, `${line}\n`)
}

const STANDARD_CODES = ['name_mismatch', 'id_photo_unclear', 'selfie_mismatch', 'id_expired']
const REASON_GATE = "if (rejectCode === 'other' && !trimmed(reason)) errors.reason = '请填写驳回原因'"

async function loadMutated(source) {
  const dir = mkdtempSync(join(tmpdir(), 'fr3547-'))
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

test('标准 4 类 reason 选填：缺失/空串/空白均 allowed', () => {
  let allOk = true
  for (const code of STANDARD_CODES) {
    for (const reason of [undefined, '', '   ']) {
      const gate = util.validateRejectForm({ rejectCode: code, reason })
      if (gate.ok !== true) allOk = false
      assert.equal(gate.ok, true, `${code} reason=${JSON.stringify(reason)} 应放行`)
      assert.equal(gate.errors.reason, undefined)
    }
  }
  emit('R3_STD_EMPTY_OK', allOk ? 1 : 0)
  assert.equal(allOk, true)
})

test('仅 other 必填 reason：空/空白拒绝并提示，填写后通过', () => {
  const empty = util.validateRejectForm({ rejectCode: 'other' })
  const blank = util.validateRejectForm({ rejectCode: 'other', reason: '   ' })
  const filled = util.validateRejectForm({ rejectCode: 'other', reason: '  请补充材料  ' })
  const required = empty.ok === false && empty.errors.reason === '请填写驳回原因'
    && blank.ok === false && blank.errors.reason === '请填写驳回原因'
    && filled.ok === true
  emit('R3_OTHER_REQUIRED', required ? 1 : 0)
  assert.equal(empty.ok, false)
  assert.equal(empty.errors.reason, '请填写驳回原因')
  assert.equal(blank.ok, false)
  assert.equal(filled.ok, true)
  assert.equal(required, true)
})

test('缺码/非法码仍拒绝；载荷形状与 trim 保持', () => {
  assert.equal(util.validateRejectForm({}).ok, false)
  assert.equal(util.validateRejectForm({}).errors.reject_code, '请选择驳回类型')
  assert.equal(util.validateRejectForm({ rejectCode: 'bogus' }).ok, false)
  assert.equal(util.validateRejectForm({ rejectCode: 'bogus' }).errors.reject_code, '驳回类型无效')

  assert.deepEqual(util.buildRejectPayload({ rejectCode: 'name_mismatch' }), {
    action: 'reject', reject_code: 'name_mismatch', reason: '',
  })
  assert.deepEqual(util.buildRejectPayload({ rejectCode: 'id_expired', reason: '   ' }), {
    action: 'reject', reject_code: 'id_expired', reason: '',
  })
  assert.deepEqual(util.buildRejectPayload({ rejectCode: 'other', reason: '  请补充材料  ' }), {
    action: 'reject', reject_code: 'other', reason: '请补充材料',
  })
})

test('注入负例：改回「标准码也必须 reason」→ 判据必须变红', async () => {
  const source = readFileSync(UTIL_PATH, 'utf8')
  assert.ok(source.includes(REASON_GATE), '负例注入失败：未找到 other 原因门')
  const mutatedSource = source.replace(
    REASON_GATE,
    "if (!trimmed(reason)) errors.reason = '请填写驳回原因'",
  )
  assert.notEqual(mutatedSource, source, '负例注入失败：替换未生效')
  const { module: mutated, cleanup } = await loadMutated(mutatedSource)
  try {
    const leaked = mutated.validateRejectForm({ rejectCode: 'name_mismatch' })
    const detected = leaked.ok === false
    emit('R3_NEG_STD_REQUIRED_RED', detected ? 1 : 0)
    assert.equal(detected, true, '标准码被强要求 reason 时必须被同一判据捕获')
    assert.equal(util.validateRejectForm({ rejectCode: 'name_mismatch' }).ok, true)
  } finally {
    cleanup()
  }
})

test('注入负例：放开「other 也允许空 reason」→ 判据必须变红', async () => {
  const source = readFileSync(UTIL_PATH, 'utf8')
  assert.ok(source.includes(REASON_GATE), '负例注入失败：未找到 other 原因门')
  const mutatedSource = source.replace(
    REASON_GATE,
    "if (false && rejectCode === 'other' && !trimmed(reason)) errors.reason = '请填写驳回原因'",
  )
  assert.notEqual(mutatedSource, source, '负例注入失败：替换未生效')
  const { module: mutated, cleanup } = await loadMutated(mutatedSource)
  try {
    const leaked = mutated.validateRejectForm({ rejectCode: 'other' })
    const detected = leaked.ok === true
    emit('R3_NEG_OTHER_OPTIONAL_RED', detected ? 1 : 0)
    assert.equal(detected, true, 'other 空 reason 被放行时必须被同一判据捕获')
    assert.equal(util.validateRejectForm({ rejectCode: 'other' }).ok, false)
  } finally {
    cleanup()
  }
})
