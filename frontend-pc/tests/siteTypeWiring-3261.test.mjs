// #3261 R2：页面接线守卫（源码结构断言 + 源码变异负例）。
//
// frontend-pc 没有组件测试运行器（package.json 无 vitest/jsdom/@testing-library），
// 因此本行按计划 D7 用静态接线断言锁死：详情/表单/提交都必须走 utils/siteType.js
// 单点，且页面内不得再直出枚举原值或用内联 payload。两条变异负例证明断言可判别。
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'

const here = dirname(fileURLToPath(import.meta.url))
const read = (rel) => readFileSync(join(here, rel), 'utf8')

const page = read('../src/pages/SiteManagement.jsx')
const transit = read('../src/pages/admin/transit/TransitCenter.jsx')

const emit = (name, value) => console.log(`${name}=${value}`)
const bit = (cond) => (cond ? 1 : 0)
const countOf = (haystack, needle) => haystack.split(needle).length - 1

const formItemBlock = (source, name) => {
  const start = source.indexOf(`name="${name}"`)
  if (start === -1) return ''
  const end = source.indexOf('</Form.Item>', start)
  return end === -1 ? '' : source.slice(start, end)
}

test('R2 详情 Tag + Descriptions 都走 siteTypeLabel', () => {
  const hits = countOf(page, 'siteTypeLabel(selectedSite.type)')
  emit('R2_DETAIL_USES_LABEL', bit(hits >= 2))
  assert.ok(hits >= 2, `Tag/Descriptions 两处必须调用 siteTypeLabel，实际 ${hits} 处`)
})

test('R2 表单选项由 buildTypeOptions 产生，且 Form.Item 内无中文 Option 字面量', () => {
  const typeBlock = formItemBlock(page, 'type')
  const fromUtil = typeBlock.includes('options={buildTypeOptions(')
  const noLiteralOption = !typeBlock.includes('<Option')
  emit('R2_FORM_OPTIONS_FROM_UTIL', bit(fromUtil && noLiteralOption))
  assert.equal(fromUtil, true, '类型下拉必须用 options={buildTypeOptions(...)}')
  assert.equal(noLiteralOption, true, '类型下拉不得再有 <Option> 中文字面量')
})

test('R2 编辑态类型只读', () => {
  const typeBlock = formItemBlock(page, 'type')
  const disabled = typeBlock.includes('disabled={formMode === \'edit\'}')
  emit('R2_EDIT_TYPE_DISABLED', bit(disabled))
  assert.equal(disabled, true)
})

test('R2 创建表单默认类型为 direct', () => {
  const ok = page.includes("initialValues={{ type: 'direct' }}")
  emit('R2_CREATE_DEFAULT_TYPE', bit(ok))
  assert.equal(ok, true)
})

test('R2 提交 payload 由 buildSitePayload 产生', () => {
  const submitStart = page.indexOf('const handleSubmit = async () => {')
  const submitEnd = page.indexOf('const renderEmptyState', submitStart)
  const body = submitStart === -1 || submitEnd === -1 ? '' : page.slice(submitStart, submitEnd)
  const ok = body.includes('buildSitePayload({')
  emit('R2_PAYLOAD_VIA_UTIL', bit(ok))
  assert.equal(ok, true)
})

test('R2 页面内不再直出 selectedSite.type、不再内联 type payload', () => {
  const rawHits = countOf(page, '{selectedSite.type}')
  const inlineHits = countOf(page, 'type: values.type')
  emit('R2_RAW_TYPE_RENDER_HITS', rawHits)
  emit('R2_INLINE_TYPE_PAYLOAD_HITS', inlineHits)
  assert.equal(rawHits, 0, '详情不得再直出 selectedSite.type 原值')
  assert.equal(inlineHits, 0, 'payload 不得再内联 type: values.type')
})

test('R2 中转中心列表复用同一标签函数', () => {
  const imported = /import\s*\{[^}]*siteTypeLabel[^}]*\}\s*from\s*'\.\.\/\.\.\/\.\.\/utils\/siteType'/.test(transit)
  const used = transit.includes('siteTypeLabel(v)')
  emit('R2_TRANSIT_CENTER_USES_LABEL', bit(imported && used))
  assert.equal(imported, true, 'TransitCenter 必须从 utils/siteType 引入 siteTypeLabel')
  assert.equal(used, true, 'TransitCenter 的 Tag 必须调用 siteTypeLabel(v)')
})

test('R2 负例：回填裸渲染 → 守卫判红', () => {
  const mutated = page.replace('{siteTypeLabel(selectedSite.type)}', '{selectedSite.type}')
  assert.notEqual(mutated, page, '变异必须真实改变源码')
  const hits = countOf(mutated, '{selectedSite.type}')
  emit('R2_NEG_RAW_RENDER_RED', bit(hits > 0))
  assert.ok(hits > 0)
})

test('R2 负例：回填内联 payload → 守卫判红', () => {
  const anchor = 'const values = await form.validateFields()'
  assert.ok(page.includes(anchor), 'handleSubmit 必须仍读取表单值')
  const mutated = page.replace(anchor, `${anchor}\n      const naiveSiteData = { name: values.name, type: values.type || '' }`)
  assert.notEqual(mutated, page, '变异必须真实改变源码')
  const hits = countOf(mutated, 'type: values.type')
  emit('R2_NEG_INLINE_PAYLOAD_RED', bit(hits > 0))
  assert.ok(hits > 0)
})
