// #2939 R1：`40311` 的 need-apply 判定与申请 payload 派生（node --test 运行时断言）。
//
// 缺陷形态：后端把 `40311` 挂在 HTTP 403 上 → 传输层 `resolveHttpFailure` 返回
// `kind: 'throw'`（#2563 契约）→ 组件里 `response.code === 40311` 的响应分支永不可达 →
// 被 catch 的 `message.error('操作失败')` 吞掉，「是否提出加入申请？」确认框永远不弹。
//
// 因此本测试同时钉死两件事：
//   1. 传输层对 403 的真实形态是 throw（不是 result）——这是缺陷存在的客观前提；
//   2. 新判定 `isNeedApplyError` 在 throw 形态上为真，而在 40301 / 40002 / 409-result /
//      断网 / null / 非 ApiError 对象上全部为假（禁止误弹确认框）。
//
// 输出 token 供 `scripts/verify-2939.sh`（或计划 §5 的 grep 断言）机器判定。
import test from 'node:test'
import assert from 'node:assert/strict'

import { resolveHttpFailure } from '../src/services/apiError.js'
import {
  NEED_APPLY_CODES,
  buildSiteApplyPayload,
  isNeedApplyError,
} from '../src/utils/siteMemberApply.js'

const bit = (v) => (v ? '1' : '0')

// 计划 §0 第 5/6/7 行的真实传输形态：403 抛错，400 抛错，409 返回对象。
const thrownFrom = (status, payload) => {
  const outcome = resolveHttpFailure(status, payload)
  assert.equal(outcome.kind, 'throw', `status ${status} 必须走 throw（#2563 契约）`)
  return outcome.value
}
const resultFrom = (status, payload) => {
  const outcome = resolveHttpFailure(status, payload)
  assert.equal(outcome.kind, 'result', `status ${status} 必须走 result`)
  return outcome.value
}

// 修前实现（只看响应对象）——用于红绿对照，不得直接被组件使用。
const naiveResponseBranch = (response) => response?.code === 40311 || response?.code === 40911

test('40311（HTTP 403 → throw）必须判为 need-apply', () => {
  const outcome = resolveHttpFailure(403, {
    code: 40311,
    message: '您没有权限邀请该用户，需商户管理员同意，是否提出申请？',
    data: { need_apply: true },
  })
  assert.equal(outcome.kind, 'throw')
  const error = outcome.value
  assert.equal(error.name, 'ApiError')
  assert.equal(error.code, 40311)
  assert.equal(error.status, 403)

  const judged = isNeedApplyError(error)
  assert.equal(judged, true)
  console.log(`NEEDAPPLY_40311_TRANSPORT_KIND=${outcome.kind}`)
  console.log(`NEEDAPPLY_40311_THROW_TRUE=${bit(judged === true)}`)

  // 红绿对照：修前实现只判响应对象，40311 以异常到达时该分支不可达 → 永远 false。
  const naive = naiveResponseBranch(undefined)
  assert.equal(naive, false)
  console.log(`NAIVE_IMPL_BLIND=${bit(naive === false && judged === true)}`)
})

test('其它错误形态一律不得判为 need-apply（禁止误弹确认框）', () => {
  const forbiddenCode40301 = thrownFrom(403, { code: 40301, message: '无权限' })
  const forbidden40002 = thrownFrom(400, { code: 40002, message: '参数不合法' })
  // 409 走 result 对象（40911 的既有响应分支在组件里仍然保留，本函数不接管）
  const result409 = resultFrom(409, { code: 40911, message: '需邀请' })
  const network = new TypeError('Failed to fetch')
  const plain = { code: 40311 } // 非 ApiError（没有 name）——不是传输层产物
  const wrongType = { name: 'ApiError', code: '40311' }

  const cases = [
    ['NEEDAPPLY_40301_FALSE', isNeedApplyError(forbiddenCode40301), false],
    ['NEEDAPPLY_40002_FALSE', isNeedApplyError(forbidden40002), false],
    ['NEEDAPPLY_409_RESULT_FALSE', isNeedApplyError(result409), false],
    ['NEEDAPPLY_NETWORK_FALSE', isNeedApplyError(network), false],
    ['NEEDAPPLY_NULL_FALSE', isNeedApplyError(null), false],
    ['NEEDAPPLY_PLAIN_OBJ_FALSE', isNeedApplyError(plain), false],
  ]
  for (const [token, actual, expected] of cases) {
    assert.equal(actual, expected, `${token} 期望 ${expected}，实际 ${actual}`)
    console.log(`${token}=${bit(actual === expected)}`)
  }
  // 字符串 code 不参与判定（后端数字码，避免 '40311' 之类脏值误触发）
  assert.equal(isNeedApplyError(wrongType), false)
  console.log(`NEEDAPPLY_NON_NUMERIC_CODE_FALSE=${bit(isNeedApplyError(wrongType) === false)}`)

  assert.deepEqual(NEED_APPLY_CODES, [40311, 40911])
  console.log(`NEEDAPPLY_CODES=${bit(NEED_APPLY_CODES[0] === 40311 && NEED_APPLY_CODES[1] === 40911)}`)
})

test('申请 payload：结构化口径（#3122）且 trim', () => {
  // existing：结构化字段（姓名/登录名/邮箱/手机号/角色）；username 不再是身份标识。
  const existingFull = buildSiteApplyPayload({
    formMode: 'existing',
    name: ' 张三 ',
    username: ' zhangsan ',
    phone: '  13800000000 ',
    email: ' a@b.com ',
    role: 'site_admin',
  })
  assert.equal(existingFull.name, '张三')
  assert.equal(existingFull.username, 'zhangsan')
  assert.equal(existingFull.phone, '13800000000')
  assert.equal(existingFull.email, 'a@b.com')
  assert.equal(existingFull.role, 'site_admin')
  console.log(`IDENT_EXISTING_PHONE=${bit(existingFull.phone === '13800000000')}`)

  // new：同一集合（formMode 仅兼容保留），不再有 identifier 回落规则。
  const newFull = buildSiteApplyPayload({
    formMode: 'new',
    name: '李四',
    username: ' lisi ',
    phone: ' 13900000000 ',
    email: ' new@b.com ',
    role: 'site_member',
  })
  assert.deepEqual(newFull, {
    name: '李四',
    username: 'lisi',
    email: 'new@b.com',
    phone: '13900000000',
    role: 'site_member',
  })
  console.log(`IDENT_NEW_EMAIL=${bit(newFull.email === 'new@b.com')}`)

  // 空可选字段省略；role 缺省 site_member；绝不产出 identifier。
  const minimal = buildSiteApplyPayload({ formMode: 'new', name: '王五', username: 'wangwu', phone: '13700000000' })
  assert.deepEqual(minimal, {
    name: '王五',
    username: 'wangwu',
    phone: '13700000000',
    role: 'site_member',
  })
  assert.equal(Object.prototype.hasOwnProperty.call(minimal, 'identifier'), false)
  console.log(`IDENT_NEW_IGNORES_USERNAME=${bit(Object.keys(minimal).length === 4)}`)

  // 既有 4 个调用点传 username 也不再被当成标识符（用户名有独立字段）。
  const emptyEverything = buildSiteApplyPayload({ formMode: 'existing', username: 'zhangsan' })
  assert.deepEqual(emptyEverything, { name: '', username: 'zhangsan', phone: '', role: 'site_member' })
  console.log(`IDENT_EXISTING_USERNAME=${bit(Object.keys(emptyEverything).length === 4)}`)

  const rolePassthrough = buildSiteApplyPayload({ formMode: 'new', name: '赵六', username: 'zhaoliu', phone: '13600000000', role: 'site_admin' })
  assert.equal(rolePassthrough.role, 'site_admin')
  console.log(`ROLE_PASSTHROUGH=${bit(rolePassthrough.role === 'site_admin')}`)
})
