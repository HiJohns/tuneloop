// #3519：PC 用户详情身份证信息纯函数 + 接线静态断言（R6，UI static exemption）。
//
// 运行时渲染/点击由 scripts/verify-3519.mjs 的真实 DOM 证据（R3/R4）承担。
// 6 个用例：完整判定、已核身完整、已核身缺项、未核身已采集、未核身待采集、
// 接线 + 两条注入负例。
import test from 'node:test'
import assert from 'node:assert/strict'
import { appendFileSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '../..')
const UTIL_PATH = resolve(ROOT, 'frontend-pc/src/utils/idCardInfo.js')
const PAGE_PATH = resolve(ROOT, 'frontend-pc/src/pages/System/UserManagement.jsx')
const TOKEN_FILE = process.env.VERIFY_TOKEN_FILE || ''

const util = await import(pathToFileURL(UTIL_PATH).href)
const utilSource = readFileSync(UTIL_PATH, 'utf8')
const pageSource = readFileSync(PAGE_PATH, 'utf8')

function emit(name, value) {
  const line = `${name}=${value}`
  console.log(line)
  if (TOKEN_FILE) appendFileSync(TOKEN_FILE, `${line}\n`)
}

async function loadMutated(source) {
  const dir = mkdtempSync(join(tmpdir(), 'idcard3519-'))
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

const COMPLETE = {
  face_verified: true,
  real_name: '王五',
  id_card_no: '110101199003031234',
  id_card_expire: '2036-03-03',
  id_card_authority: '北京市公安局',
  id_card_address: '北京市朝阳区XX路3号',
}

const PARTIAL = {
  face_verified: true,
  real_name: '王五',
  id_card_no: '110101199003031234',
  id_card_expire: '',
  id_card_authority: '',
  id_card_address: '',
}

test('isIdCardComplete：5 项 trim 后全非空才完整（负例：半采录绝不完整）', async () => {
  assert.equal(util.isIdCardComplete(COMPLETE), true)
  assert.equal(util.isIdCardComplete({ ...COMPLETE, real_name: ' 王五 ' }), true)
  assert.equal(util.isIdCardComplete(null), false)
  assert.equal(util.isIdCardComplete({}), false)
  assert.equal(util.isIdCardComplete(PARTIAL), false)
  for (const field of util.ID_CARD_FIELDS) {
    assert.equal(util.isIdCardComplete({ ...COMPLETE, [field]: '' }), false, `${field} empty`)
    assert.equal(util.isIdCardComplete({ ...COMPLETE, [field]: '   ' }), false, `${field} blank`)
  }
  assert.equal(util.isIdCardComplete({ ...COMPLETE, id_card_address: '   ' }), false)

  // 注入负例：把 isIdCardComplete 改成恒 true → 半采录也被判完整，必须被捕获。
  const mutatedSource = utilSource.replace(
    "  return ID_CARD_FIELDS.every((field) => valueOf(user, field) !== '')",
    '  return true',
  )
  assert.notEqual(mutatedSource, utilSource, '负例注入失败：未找到完整性谓词')
  const { module: mutated, cleanup } = await loadMutated(mutatedSource)
  try {
    const detected = mutated.isIdCardComplete(PARTIAL) === true
    emit('R6_NEG_PARTIAL_NOT_COMPLETE', detected ? 1 : 0)
    assert.equal(detected, true, '恒 true 谓词必须被负例捕获')
  } finally {
    cleanup()
  }
})

test('resolveIdCardEditState：已核身且 5 项完整 → 只读、无保存', () => {
  assert.deepEqual(util.resolveIdCardEditState(COMPLETE), {
    complete: true,
    readOnly: true,
    lockIdentity: true,
    canSave: false,
    showIncompleteTag: false,
  })
})

test('resolveIdCardEditState：已核身缺 3 项 → 可编辑、身份锁定、待补全（负例：误判只读被捕获）', async () => {
  assert.deepEqual(util.resolveIdCardEditState(PARTIAL), {
    complete: false,
    readOnly: false,
    lockIdentity: true,
    canSave: true,
    showIncompleteTag: true,
  })

  // 注入负例：把已核身缺项分支改成 readOnly=true（旧 disabled=verified 行为）→ 必须被捕获。
  const marker = '      complete: false,\n      readOnly: false,\n      lockIdentity: true,'
  assert.ok(utilSource.includes(marker), '负例注入失败：未找到已核身缺项分支')
  const mutatedSource = utilSource.replace(marker, '      complete: false,\n      readOnly: true,\n      lockIdentity: true,')
  const { module: mutated, cleanup } = await loadMutated(mutatedSource)
  try {
    const detected = mutated.resolveIdCardEditState(PARTIAL).readOnly === true
    emit('R6_NEG_VERIFIED_INCOMPLETE_NOT_READONLY', detected ? 1 : 0)
    assert.equal(detected, true, '已核身缺项误判只读必须被负例捕获')
  } finally {
    cleanup()
  }
})

test('resolveIdCardEditState：未核身已采集（有 real_name）→ 整表单可编辑', () => {
  assert.deepEqual(util.resolveIdCardEditState({ ...PARTIAL, face_verified: false }), {
    complete: false,
    readOnly: false,
    lockIdentity: false,
    canSave: true,
    showIncompleteTag: false,
  })
  assert.deepEqual(util.resolveIdCardEditState({ face_verified: false, real_name: '王五' }), {
    complete: false,
    readOnly: false,
    lockIdentity: false,
    canSave: true,
    showIncompleteTag: false,
  })
})

test('resolveIdCardEditState：未核身待采集/无照片 → 维持既有可编辑分支', () => {
  assert.deepEqual(util.resolveIdCardEditState({ face_verified: false }), {
    complete: false,
    readOnly: false,
    lockIdentity: false,
    canSave: true,
    showIncompleteTag: false,
  })
  assert.deepEqual(util.resolveIdCardEditState({ face_verified: false, id_photo_front: '/x.jpg' }), {
    complete: false,
    readOnly: false,
    lockIdentity: false,
    canSave: true,
    showIncompleteTag: false,
  })
})

test('页面接线：UserManagement 使用 idCardInfo 唯一判定 + 身份锁定 + 待补全标签 + 保存 testid', () => {
  const wired =
    /from '\.\.\/\.\.\/utils\/idCardInfo'/.test(pageSource) &&
    /resolveIdCardEditState\(detail\)/.test(pageSource) &&
    /disabled=\{idCardEditState\.readOnly\}/.test(pageSource) &&
    /disabled=\{idCardEditState\.lockIdentity\}/.test(pageSource) &&
    /idCardEditState\.showIncompleteTag/.test(pageSource) &&
    /idCardEditState\.canSave/.test(pageSource) &&
    /data-testid="id-card-save"/.test(pageSource)
  emit('R6_SOURCE_HELPER_WIRED', wired ? 1 : 0)
  assert.equal(wired, true, 'UserManagement 必须接入 idCardInfo 裁决（readOnly/lockIdentity/待补全/保存）')
  assert.ok(!/disabled=\{idCardStatusTag === 'verified'\}/.test(pageSource),
    '不得保留旧的 disabled={verified} 一刀切只读逻辑')
})
