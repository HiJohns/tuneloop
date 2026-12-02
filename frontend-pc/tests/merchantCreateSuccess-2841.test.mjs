// #2841 R2：商户创建页「提交」接线守卫（结构断言，node --test）。
//
// frontend-pc 无组件测试运行器（devDependencies 无 vitest/jsdom/@testing-library），
// 因此沿用 #2801 D6（Architect/Owner 豁免）范式：把可判定的接线条件写成纯函数
// 守卫，对**真实页面源码**与**合成的旧形态片段**同时求值——真实页面必须全绿，
// 旧形态必须全红（证明断言可证伪，不是恒真）。
//
// 输出 token（供 scripts/verify-2841.sh r2 断言）：
//   WIRING_SUCCESS_GUARD=1 WIRING_INFO_NOTICE=1 WIRING_CONFLICT_KEPT=1
//   WIRING_SINGLE_SOURCE=1 WIRING_NAIVE_OLD_FORM_RED=1
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'

const here = dirname(fileURLToPath(import.meta.url))
const PAGE = readFileSync(join(here, '../src/pages/MerchantManagement.jsx'), 'utf8')

const SUBMIT_ANCHOR = 'const handleSubmit = async (values) => {'
const OLD_JUDGE = 'resp.code !== 20000'

// handleSubmitSubmit：截取 handleSubmit 函数体（到下一个顶层 `};` 为止）。
function sliceHandleSubmit(src) {
  const start = src.indexOf(SUBMIT_ANCHOR)
  assert.notEqual(start, -1, '缺少 handleSubmit 锚点（函数被重命名 → 守卫必须判红）')
  const end = src.indexOf('\n  };', start)
  assert.notEqual(end, -1, 'handleSubmit 未闭合（缩进变化 → 守卫必须判红）')
  return src.slice(start, end)
}

// evaluateWiring：对任意源码求值同一组接线条件（真实页面与旧形态共用）。
export function evaluateWiring(src) {
  const submit = sliceHandleSubmit(src)
  const successGuard = submit.includes('isBusinessSuccess(resp)') && !submit.includes(OLD_JUDGE)

  const noticeAt = submit.indexOf('pendingActivationNotice(')
  const infoAt = noticeAt === -1 ? -1 : submit.indexOf('message.info(', noticeAt)
  const infoNotice = noticeAt !== -1 && infoAt !== -1 && infoAt - noticeAt <= 200

  const conflictAnchor = submit.indexOf('!isBusinessSuccess(resp)')
  const conflictKept = conflictAnchor !== -1 &&
    submit.slice(conflictAnchor).includes('setFormConflict(conflictText(')

  const singleSource = !src.includes('deferred_roles')

  return { successGuard, infoNotice, conflictKept, singleSource }
}

test('real page wiring: all guards green', () => {
  const wiring = evaluateWiring(PAGE)
  assert.equal(wiring.successGuard, true, 'handleSubmit 必须用 isBusinessSuccess(resp) 且不得残留 code !== 20000')
  assert.equal(wiring.infoNotice, true, '成功路径必须消费 pendingActivationNotice → message.info')
  assert.equal(wiring.conflictKept, true, '409 分支必须保留 setFormConflict(conflictText(')
  assert.equal(wiring.singleSource, true, '页面不得出现 deferred_roles 字面量（#2801 D2 单源）')

  console.log('WIRING_SUCCESS_GUARD=1')
  console.log('WIRING_INFO_NOTICE=1')
  console.log('WIRING_CONFLICT_KEPT=1')
  console.log('WIRING_SINGLE_SOURCE=1')
})

test('synthetic old form (code !== 20000, no info notice) is rejected by the same guards', () => {
  const oldForm = `
  const handleSubmit = async (values) => {
    const resp = await api.post('/merchants', values);
    if (resp && resp.code !== 20000) {
      setFormConflict(conflictText(resp, '操作失败，请调整后重试'))
      return;
    }
    message.success('商户创建成功');
    navigate('/merchants');
  };
`
  const wiring = evaluateWiring(oldForm)
  assert.equal(wiring.successGuard, false, '旧形态必须被判红（successGuard）')
  assert.equal(wiring.infoNotice, false, '旧形态必须被判红（infoNotice）')
  assert.equal(wiring.conflictKept, false, '旧形态必须被判红（conflictKept：不在 !isBusinessSuccess 分支内）')
  console.log('WIRING_NAIVE_OLD_FORM_RED=1')
})

test('page keeps the delete/settlement success predicates untouched (D5)', () => {
  const oldJudges = PAGE.split(OLD_JUDGE).length - 1
  assert.equal(oldJudges, 2, 'handleDelete / saveSettlement 的 code !== 20000 必须保留 2 处（D5）')
})
