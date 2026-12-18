// #3603：PC 审核队列合并列「认证对象」取值真值表（node --test，无 DOM）。
//
// second_doc 行按用户所选类型显示中文（未知历史值回退原串），历史空类型显示固定
// 兼容文案「第二证件（未指定类型）」（不空白/不显示 `-`/不误显「身份证」）；
// 弹窗/历史使用的 secondDocTypeLabel 空值口径「未指定（历史数据）」保持不变。
import test from 'node:test'
import assert from 'node:assert/strict'
import { pathToFileURL } from 'node:url'
import { dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '../..')
const UTIL_PATH = resolve(ROOT, 'frontend-pc/src/utils/faceReviewCheck.js')
const util = await import(pathToFileURL(UTIL_PATH).href)

test('secondDocTargetLabel 四类型映射为中文标签', () => {
  assert.equal(util.secondDocTargetLabel('student'), '学生证')
  assert.equal(util.secondDocTargetLabel('teacher'), '教职工证')
  assert.equal(util.secondDocTargetLabel('work'), '工作证')
  assert.equal(util.secondDocTargetLabel('other'), '其他')
})

test('secondDocTargetLabel 历史空值显示固定兼容文案且不误显身份证', () => {
  const expected = '第二证件（未指定类型）'
  assert.equal(util.SECOND_DOC_UNSET_TARGET_LABEL, expected)
  for (const value of [undefined, null, '', '   ']) {
    const label = util.secondDocTargetLabel(value)
    assert.equal(label, expected, `value=${JSON.stringify(value)}`)
    assert.equal(label.trim() !== '', true)
    assert.notEqual(label, '-')
    assert.equal(label.includes('身份证'), false)
  }
})

test('secondDocTargetLabel 未知历史非空值回退原串（不丢值）', () => {
  assert.equal(util.secondDocTargetLabel('legacy-value'), 'legacy-value')
  assert.equal(util.secondDocTargetLabel(' student '), '学生证')
})

test('secondDocTypeLabel 弹窗/历史空值口径保持「未指定（历史数据）」', () => {
  assert.equal(util.secondDocTypeLabel(''), '未指定（历史数据）')
  assert.equal(util.secondDocTypeLabel(null), '未指定（历史数据）')
  assert.equal(util.secondDocTypeLabel('student'), '学生证')
})
