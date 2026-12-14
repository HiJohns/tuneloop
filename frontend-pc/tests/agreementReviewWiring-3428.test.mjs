// #3428 R10：PC 担保协议审核页接线守卫（node --test，源码接线断言）。
//
// frontend-pc 无 jsdom / @testing-library / vitest，故 UI 行采用「源码接线断言 +
// 注入负例」（沿用 #3164 / #2998 先例）。断言的是用户可见契约的接线：
//   * 通过 → agreementApi.review(orderId, { decision: 'approve' })；
//   * 驳回：原因必填（trim 后为空不发请求）+ 带 reason 的 review 调用；
//   * 签字件预览必须走 agreementApi.downloadSigned（api.js 实现用 fetchBlob 鉴权），
//     且页面/api 不得出现 `/uploads/` 或 `signed_file_url` 公开直链；
//   * 菜单与路由共用 AGREEMENT_REVIEW_PERMISSION（order:update）。
//
// 输出 `#3428 R10_*` token 供 scripts/verify-3428.sh r10 机器断言。
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'

const here = dirname(fileURLToPath(import.meta.url))
const src = (rel) => readFileSync(join(here, '..', rel), 'utf8')

const REVIEW_PAGE = 'src/pages/admin/agreement/AgreementReview.jsx'
const APP = 'src/App.jsx'
const PERMS = 'src/config/menuPermissions.js'
const API = 'src/services/api.js'

const bit = (v) => (v ? '1' : '0')

// 生产源码与注入片段共用同一判定函数 —— 保证负例真能判红。
const evaluateReview = (code) => ({
  approve: /agreementApi\.review\(row\.order_id,\s*\{\s*decision:\s*'approve'\s*\}\)/.test(code),
  rejectRequired: /const reason = rejectReason\.trim\(\)[\s\S]{0,200}if \(!reason\)/.test(code) &&
    /decision:\s*'reject',\s*reason/.test(code),
  rejectCall: /agreementApi\.review\(rejecting\.order_id,\s*\{\s*decision:\s*'reject',\s*reason\s*\}\)/.test(code),
})

// 签字件预览：页面调 agreementApi.downloadSigned，api.js 实现走 fetchBlob（自带鉴权）。
const countPublicRefs = (pageCode, apiCode) => `${pageCode}\n${apiCode}`.split('\n')
  .filter((line) => /\/uploads\//.test(line) || /signed_file_url/.test(line) || /signed_file_url/.test(line))
  .length

const evaluateSignedPreview = (pageCode, apiCode) => ({
  viaAuthApi: /agreementApi\.downloadSigned\(row\.order_id\)/.test(pageCode) &&
    /downloadSigned:\s*\(orderId\)\s*=>\s*fetchBlob\(/.test(apiCode),
  publicRefs: countPublicRefs(pageCode, apiCode),
})

const evaluateMenu = (app, perms) => ({
  permissionOwner: /const AGREEMENT_REVIEW_PERMISSION = \{ cusPermCodes: \['order:update'\] \}/.test(perms),
  menuItem: /key: '\/agreement\/reviews'[^\n]*permission: AGREEMENT_REVIEW_PERMISSION/.test(app),
  route: /<Route path="\/agreement\/reviews" element=\{<ProtectedRoute requiredPermission=\{AGREEMENT_REVIEW_PERMISSION\}>/.test(app),
  shared: /import \{[^}]*AGREEMENT_REVIEW_PERMISSION[^}]*\} from '\.\/config\/menuPermissions'/.test(app),
})

test('R10 审核页：通过 / 驳回原因必填 / 驳回带 reason', () => {
  const got = evaluateReview(src(REVIEW_PAGE))
  console.log(`#3428 R10_APPROVE_CALL=${bit(got.approve)}`)
  console.log(`#3428 R10_REJECT_REASON_REQUIRED=${bit(got.rejectRequired)}`)
  console.log(`#3428 R10_REJECT_CALL=${bit(got.rejectCall)}`)
  assert.equal(got.approve, true, '通过必须调 agreementApi.review(...approve)')
  assert.equal(got.rejectRequired, true, '驳回原因必须前端必填校验')
  assert.equal(got.rejectCall, true, '驳回必须带 reason 调 review')
})

test('R10 签字件预览：走鉴权下载（fetchBlob）且无公开直链', () => {
  const got = evaluateSignedPreview(src(REVIEW_PAGE), src(API))
  console.log(`#3428 R10_SIGNED_PREVIEW_AUTH=${bit(got.viaAuthApi)}`)
  assert.equal(got.viaAuthApi, true, '预览必须走 agreementApi.downloadSigned → fetchBlob')
  assert.equal(got.publicRefs, 0, '页面与 api.js 不得出现 /uploads/ 或 signed_file_url 公开直链')
})

test('R10 菜单与路由权限：共用 AGREEMENT_REVIEW_PERMISSION(order:update)', () => {
  const got = evaluateMenu(src(APP), src(PERMS))
  console.log(`#3428 R10_MENU_PERMISSION=${bit(got.permissionOwner && got.menuItem && got.route && got.shared)}`)
  assert.equal(got.permissionOwner, true, 'menuPermissions.js 必须定义 AGREEMENT_REVIEW_PERMISSION(order:update)')
  assert.equal(got.menuItem, true, '菜单项必须引用 AGREEMENT_REVIEW_PERMISSION')
  assert.equal(got.route, true, '路由守卫必须引用同一个权限常量')
  assert.equal(got.shared, true, 'App.jsx 必须从 menuPermissions 导入该常量')
})

test('R10 注入负例：预览回退成公开路径拼接 / 删掉原因必填 → 检测器判红', () => {
  const page = src(REVIEW_PAGE)
  const api = src(API)

  const publicNaive = page.replace(
    /const blob = await agreementApi\.downloadSigned\(row\.order_id\)/,
    "const resp = await fetch('/uploads/media/signed/' + row.signed_file_url); const blob = await resp.blob()",
  )
  const rejectNaive = page
    .replace(/    const reason = rejectReason\.trim\(\)\n    if \(!reason\) \{\n      message\.error\('驳回时必须填写驳回原因'\)\n      return\n    \}\n/, '')
    .replace("decision: 'reject', reason", "decision: 'reject'")

  const signedGot = evaluateSignedPreview(publicNaive, api)
  const reviewGot = evaluateReview(rejectNaive)
  const red = !signedGot.viaAuthApi && signedGot.publicRefs > 0 && !reviewGot.rejectRequired && !reviewGot.rejectCall
  console.log(`#3428 R10_NEG_PUBLIC_PATH=${bit(red)}`)
  assert.equal(signedGot.viaAuthApi, false, '公开路径拼接必须判红（viaAuthApi=false）')
  assert.ok(signedGot.publicRefs > 0, '公开路径模式必须命中')
  assert.equal(reviewGot.rejectRequired, false, '删掉原因必填必须判红')
  console.log('#3428 R10_OK=1')
})
