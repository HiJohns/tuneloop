// #2674 R8 接线守卫：中转网点「创建/编辑」提交的失败分支必须落到可见错误提示，
// 且成功只在 code === 20000 时发生。
//
// 背景（缺陷面）：编辑分支此前是 `await api.put(...)` 后无条件 `message.success('已更新')`
// ——传输层对 409 是「返回对象（不抛）」（#2563 契约），所以 IAM 名冲突 / 40002 守卫
// 都会被显示成「已更新」，用户以为改名成功，而 IAM 组织名并未变更（名称真值分裂）。
//
// 本守卫锁死代码侧接线（frontend-pc 无 jsdom/@testing-library，D9 UI static exemption）：
//   1) 两条路径都判定 `r.code`；
//   2) 成功提示只在 20000 分支可达；
//   3) catch 分支走 `userFacingErrorMessage`（异常文案唯一出口，禁止直出 e.message）。
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'

const here = dirname(fileURLToPath(import.meta.url))
const page = readFileSync(join(here, '../src/pages/admin/transit/TransitCenter.jsx'), 'utf8')
const apiError = readFileSync(join(here, '../src/services/apiError.js'), 'utf8')

const bit = (v) => (v ? '1' : '0')

// 取 handleSiteSubmit 函数体：文件里还有 handleRouteCreate / handleDeactivate 等
// 同样带 `r.code` 判定的函数，不能整文件 grep 蒙混过关。
function submitBody() {
  const start = page.indexOf('const handleSiteSubmit = async () => {')
  assert.notEqual(start, -1, 'TransitCenter 必须有 handleSiteSubmit')
  const end = page.indexOf('\n  }', start)
  assert.notEqual(end, -1, 'handleSiteSubmit 必须有闭合')
  return page.slice(start, end)
}

test('创建与编辑两条路径都判定响应码（不得无条件显示成功）', () => {
  const body = submitBody()
  const callsPut = body.includes('api.put(`/admin/transit-sites/${editingSite.id}`')
  const callsPost = body.includes("api.post('/admin/transit-sites'")
  const checksCode = body.includes('r.code !== 20000')
  assert.equal(callsPut, true, '编辑分支必须调用 api.put 中转网点端点')
  assert.equal(callsPost, true, '创建分支必须调用 api.post 中转网点端点')
  assert.equal(checksCode, true, '两条路径必须共用 `r.code !== 20000` 判定')
  console.log(`EDIT_CHECKS_CODE=${bit(callsPut && checksCode)}`)
  console.log(`CREATE_CHECKS_CODE=${bit(callsPost && checksCode)}`)
})

test('catch 分支用 userFacingErrorMessage（异常文案唯一出口）', () => {
  const body = submitBody()
  const usesFacing = body.includes('userFacingErrorMessage(e,')
  const noRawMessage = !/message\.error\(\s*e\.message/.test(body)
  assert.equal(usesFacing, true, 'catch 必须用 userFacingErrorMessage 兜底')
  assert.equal(noRawMessage, true, 'catch 禁止直出 e.message')
  console.log(`CATCH_USES_USER_FACING=${bit(usesFacing && noRawMessage)}`)
})

test('成功提示与关弹窗/fetchAll 只在 20000 之后可达', () => {
  const body = submitBody()
  const gate = body.indexOf('if (r.code !== 20000) {')
  const earlyReturn = body.indexOf('return', gate)
  const successCall = body.indexOf('message.success(')
  const closeModal = body.indexOf('setSiteModalOpen(false)')
  const refresh = body.indexOf('fetchAll()')
  const ordered = gate > -1 && earlyReturn > gate && successCall > earlyReturn &&
    closeModal > earlyReturn && refresh > earlyReturn
  assert.equal(ordered, true, '非 20000 必须先 return，成功提示/关弹窗/fetchAll 在其后')
  // 失败分支不得关闭弹窗（用户需要就地重试）
  const failBlock = body.slice(gate, earlyReturn)
  const closesOnFailure = failBlock.includes('setSiteModalOpen(false)')
  assert.equal(closesOnFailure, false, '失败分支不得关闭弹窗')
  console.log(`SUCCESS_ONLY_ON_20000=${bit(ordered && !closesOnFailure)}`)
})

test('409 在传输层是「返回对象」——因此编辑分支必须能读到 code', () => {
  const returnsObject409 = /status === 409[\s\S]{0,200}kind: 'result'/.test(apiError)
  assert.equal(returnsObject409, true, 'apiError 必须仍把 409 作为返回对象（#2563 契约）')
})
