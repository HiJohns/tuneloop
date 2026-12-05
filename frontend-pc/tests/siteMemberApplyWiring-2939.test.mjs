// #2939 R2：`SiteMemberManagement.handleSubmit` 的 catch 接线守卫（源码结构断言）。
//
// 组件无 React 测试运行器（frontend-pc 无 test script / 无 @testing-library），
// 因此「点击 → 确认框」的真实渲染不在本单证据内（D6 Owner 豁免，预生产回评覆盖）。
// 本测试钉死的是接线本身：
//   1. 组件 import 了判定与 payload 派生（唯一出口，页面层不自行判 error.name）；
//   2. catch 内的顺序：先 isNeedApplyError 守卫，后 promptApply，最后 userFacingErrorMessage；
//   3. catch 内不得把异常接收者的 .message 直出（#2609 / #2700 同口径）；
//   4. 既有 `response.code === 40311 || response.code === 40911` 分支保留（40911 result 路径）。
//
// 输出 token 供计划 §5 的 R2 断言使用。
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'

import * as util from '../src/utils/siteMemberApply.js'

const here = dirname(fileURLToPath(import.meta.url))
const SRC = readFileSync(join(here, '../src/components/SiteMemberManagement.jsx'), 'utf8')

const bit = (v) => (v ? '1' : '0')
// 与 scripts/scan-catch-guard-2609.sh 的 RAW_RE 同口径，但限定在 catch 片段内
// （避免把响应体分支 res.message || '...' 误判为缺陷）。
const RAW_RE = /(^|[^A-Za-z0-9_.])(e|err|error|ex|exc)\?*\.message/

const catchBlockOf = (src, anchor) => {
  const start = src.indexOf(anchor)
  assert.notEqual(start, -1, `缺少定位锚点：${anchor}`)
  const catchStart = src.indexOf('} catch (', start)
  assert.notEqual(catchStart, -1, `锚点之后必须有自己的 catch 分支：${anchor}`)
  const catchEnd = src.indexOf('\n  };', catchStart)
  assert.notEqual(catchEnd, -1, 'catch 之后必须回到组件体（`  };`）')
  return src.slice(catchStart, catchEnd)
}

const CATCH = catchBlockOf(SRC, 'const handleSubmit = async () => {')

test('import 可解析：判定与 payload 派生来自 utils/siteMemberApply', () => {
  const utilImport = "import { isNeedApplyError, buildSiteApplyPayload } from '../utils/siteMemberApply';"
  const errImport = "import { userFacingErrorMessage } from '../services/apiError';"
  assert.equal(SRC.includes(utilImport), true, '必须 import 两个纯函数（唯一出口）')
  assert.equal(SRC.includes(errImport), true, 'catch 兜底必须走 userFacingErrorMessage')
  assert.equal(typeof util.isNeedApplyError, 'function')
  assert.equal(typeof util.buildSiteApplyPayload, 'function')
  console.log('WIRING_IMPORT_RESOLVES=1')
})

test('catch 先守卫 isNeedApplyError，再 promptApply，最后透出文案', () => {
  const guardAt = CATCH.indexOf('isNeedApplyError(error)')
  const applyAt = CATCH.indexOf('promptApply(buildSiteApplyPayload({')
  const surfaceAt = CATCH.indexOf("userFacingErrorMessage(error, '操作失败')")

  assert.notEqual(guardAt, -1, 'catch 必须判定 isNeedApplyError(error)')
  assert.notEqual(applyAt, -1, 'catch 的 40311 分支必须调用 promptApply(buildSiteApplyPayload(...))')
  assert.notEqual(surfaceAt, -1, "其它错误必须走 userFacingErrorMessage(error, '操作失败')")
  assert.ok(guardAt < applyAt, '守卫必须在 promptApply 之前（否则无法决定是否弹框）')
  assert.ok(applyAt < surfaceAt, 'guard 分支必须先于兜底文案（互斥分支顺序）')

  // #3122：结构化 payload 必须带 `name`，否则后端 40002「请填写成员姓名」。
  const callOpen = CATCH.indexOf('promptApply(buildSiteApplyPayload({', applyAt)
  const callClose = CATCH.indexOf('}))', callOpen)
  assert.notEqual(callClose, -1, 'promptApply(buildSiteApplyPayload({ ... })) 调用必须闭合')
  const callArgs = CATCH.slice(callOpen, callClose)
  assert.equal(callArgs.includes('name'), true, 'catch 分支的 payload 必须传 name（#3122）')

  console.log('WIRING_CATCH_GUARD=1')
  console.log('WIRING_CATCH_PROMPTAPPLY=1')
  console.log('WIRING_CATCH_SURFACE_MESSAGE=1')
  console.log(`WIRING_GUARD_BEFORE_FALLBACK=${bit(guardAt < applyAt && applyAt < surfaceAt)}`)
  console.log(`WIRING_PROMPTAPPLY_HAS_NAME=${bit(callArgs.includes('name'))}`)
})

test('catch 内不得直出异常接收者的 .message', () => {
  const raw = RAW_RE.test(CATCH)
  assert.equal(raw, false, 'catch 内出现 error.message 直出（断网会弹 ASCII 技术串）')
  console.log(`WIRING_CATCH_RAW_MESSAGE=${bit(raw)}`)
})

test('既有 40911 响应分支保留（不删、不翻转）', () => {
  const branch = 'response.code === 40311 || response.code === 40911'
  const count = SRC.split(branch).length - 1
  assert.equal(count, 2, `既有响应分支应保留 2 处（existing/new），实际 ${count}`)
  console.log(`WIRING_RESPONSE_BRANCH_KEPT=${bit(count === 2)}`)
})
