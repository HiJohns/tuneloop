// #3183 R5：PC 租金设定页「保存结果逐条可见」纯逻辑 + 页面接线用例（node --test）。
//
// frontend-pc 无组件测试运行器（devDependencies 无 vitest/@testing-library）→
// 本单 Decision Lock D7 采用 `evidence_type: static` 的 Owner 豁免：
//   1. 反馈语义收敛到 utils/batchPricing.js（唯一实现），用纯函数真值表覆盖；
//   2. 页面接线用源码结构断言（两个保存 handler 都经 batchPricingFeedback，
//      且不再直接 message.success 冒充成功）。
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

import { batchPricingFeedback, failedIds } from '../src/utils/batchPricing.js'

const HERE = dirname(fileURLToPath(import.meta.url))
const PAGE = resolve(HERE, '../src/pages/admin/inventory/RentSetting.jsx')

// extractHandler(source, name) → handler 函数体的源码切片（供结构断言定位）。
function extractHandler(source, name) {
  const start = source.indexOf(`const ${name} = async () => {`)
  assert.notEqual(start, -1, `${name} must exist in RentSetting.jsx`)
  const end = source.indexOf('\n  }\n', start)
  assert.notEqual(end, -1, `${name} body must be closed`)
  return source.slice(start, end)
}

test('failed[] 非空 → warning，文案含失败条数与 reason 计数', () => {
  const res = {
    data: {
      updated: 1,
      failed: [
        { id: 'a', reason: 'invalid_overdue_daily_fee' },
        { id: 'b', reason: 'not_found_or_forbidden' },
      ],
    },
  }
  const feedback = batchPricingFeedback(res, 3)
  assert.equal(feedback.level, 'warning')
  assert.match(feedback.text, /失败 2 个/)
  assert.match(feedback.text, /invalid_overdue_daily_fee×1/)
  assert.match(feedback.text, /not_found_or_forbidden×1/)
})

test('无失败且条数匹配 → success（回归：不得因缺失 failed 字段降级）', () => {
  const feedback = batchPricingFeedback({ data: { updated: 2, failed: [] } }, 2)
  assert.equal(feedback.level, 'success')
})

test('failedIds 返回失败条目 id（供失败行保持可编辑）', () => {
  assert.deepEqual(
    failedIds({ data: { failed: [{ id: 'a' }, { id: 'b' }] } }),
    ['a', 'b'],
  )
  assert.deepEqual(failedIds({ data: { failed: [] } }), [])
  assert.deepEqual(failedIds({}), [])
})

test('两个保存 handler 均经 batchPricingFeedback，且不再直接 message.success', () => {
  const source = readFileSync(PAGE, 'utf8')

  // 全文件恰好两处反馈调用（handleSave / handleSaveBatch）。
  const feedbackCalls = source.match(/batchPricingFeedback\(/g) || []
  assert.equal(feedbackCalls.length, 2)

  for (const handler of ['handleSave', 'handleSaveBatch']) {
    const body = extractHandler(source, handler)
    assert.match(body, /batchPricingFeedback\(response/)
    assert.match(body, /message\[feedback\.level\]\(feedback\.text\)/)
    assert.equal(body.includes('message.success'), false, `${handler} must not claim success directly`)
  }
})

test('handleSave 用 failedIds 保留失败行可编辑', () => {
  const body = extractHandler(readFileSync(PAGE, 'utf8'), 'handleSave')
  assert.match(body, /failedIds\(response\)/)
})
