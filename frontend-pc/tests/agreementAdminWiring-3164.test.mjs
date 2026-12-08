// #3164 R5：PC 担保协议后台接线守卫（node --test，源码接线断言）。
//
// frontend-pc 无 jsdom / @testing-library / vitest（package.json 只有 dev/build/lint），
// 故 UI 行采用「源码接线断言 + 注入负例」（Decision Lock D6 UI static exemption，
// 沿用 #2998 D6 / #2674 D9 / #2703 D6 先例）。
//
// 断言的是用户可见契约的接线：
//   模板页：列表 / 上传(FormData) / 启用 / 停用 / 下载（fetchBlob）五个端点全部接线；
//   审核页：待审队列 + 通过/驳回 + **驳回原因必填** + 签字件与实例预览；
//   路由与菜单：两页各一条 ProtectedRoute，权限常量与菜单项共用同一 owner。
//
// 输出 `#3164 R5_*` token 供 scripts/verify-3164.sh r5 机器断言。
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'

const here = dirname(fileURLToPath(import.meta.url))
const src = (rel) => readFileSync(join(here, '..', rel), 'utf8')

const TEMPLATE_PAGE = 'src/pages/admin/agreement/AgreementTemplates.jsx'
const REVIEW_PAGE = 'src/pages/admin/agreement/AgreementReview.jsx'
const APP = 'src/App.jsx'
const PERMS = 'src/config/menuPermissions.js'
const API = 'src/services/api.js'

const bit = (v) => (v ? '1' : '0')

// 生产源码与注入片段共用同一判定函数 —— 保证负例真能判红。
const evaluateTemplate = (code) => ({
  list: /agreementApi\.listTemplates\(/.test(code),
  upload: /agreementApi\.uploadTemplate\(formData\)/.test(code) && /new FormData\(\)/.test(code),
  enable: /agreementApi\.enableTemplate\(/.test(code),
  disable: /agreementApi\.disableTemplate\(/.test(code),
  download: /agreementApi\.downloadTemplate\(/.test(code),
})

const evaluateReview = (code) => ({
  queue: /agreementApi\.listPending\(/.test(code),
  review: /agreementApi\.review\(/.test(code),
  // 驳回必须带原因：前端先做必填校验，再发 decision: 'reject' + reason。
  rejectRequired: /const reason = rejectReason\.trim\(\)[\s\S]{0,200}if \(!reason\)/.test(code) &&
    /decision: 'reject', reason/.test(code),
  preview: /agreementApi\.downloadSigned\(/.test(code),
  displayBackendMessage: /resp\.data\?\.message/.test(code),
})

// Rev 3（Bug 1/Bug 5）：两条**独立可证伪**断言。
//   1) signedViaApi —— 页面必须调 `agreementApi.downloadSigned(`，且 api.js 的
//      `downloadSigned` 必须走 `fetchBlob`（自带鉴权头）；
//   2) signedNoPublicUrl —— 页面与 api.js 对 `signed_file_url` 与 `/uploads/`
//      两个模式的命中数必须为 0（旧实现在此恒为 2 → 不可证伪，故必须拆开）。
const countPublicSignedRefs = (...codes) => codes
  .join('\n')
  .split('\n')
  .filter((line) => /signed_file_url/.test(line) || /\/uploads\//.test(line))
  .length

const evaluateSignedDownload = (pageCode, apiCode) => {
  const viaApi = /agreementApi\.downloadSigned\(/.test(pageCode) &&
    /downloadSigned:\s*\(orderId\)\s*=>\s*fetchBlob\(/.test(apiCode)
  return { viaApi, publicRefs: countPublicSignedRefs(pageCode, apiCode) }
}

const evaluateMenu = (app, perms) => ({
  permissionOwner:
    /const AGREEMENT_TEMPLATE_PERMISSION = \{ cusPermCodes: \['banner:manage'\] \}/.test(perms) &&
    /const AGREEMENT_REVIEW_PERMISSION = \{ cusPermCodes: \['order:update'\] \}/.test(perms),
  menuItems:
    /key: '\/system\/agreement-templates'[^\n]*permission: AGREEMENT_TEMPLATE_PERMISSION/.test(app) &&
    /key: '\/agreement\/reviews'[^\n]*permission: AGREEMENT_REVIEW_PERMISSION/.test(app),
  routes:
    /<Route path="\/system\/agreement-templates" element=\{<ProtectedRoute requiredPermission=\{AGREEMENT_TEMPLATE_PERMISSION\}>/.test(app) &&
    /<Route path="\/agreement\/reviews" element=\{<ProtectedRoute requiredPermission=\{AGREEMENT_REVIEW_PERMISSION\}>/.test(app),
  imports: /AGREEMENT_TEMPLATE_PERMISSION/.test(app) && /AGREEMENT_REVIEW_PERMISSION/.test(app),
})

test('R5 模板管理页：五个端点全部接线（列表/上传/启用/停用/下载）', () => {
  const got = evaluateTemplate(src(TEMPLATE_PAGE))
  console.log(`#3164 R5_TEMPLATE_LIST=${bit(got.list)}`)
  console.log(`#3164 R5_TEMPLATE_UPLOAD=${bit(got.upload)}`)
  console.log(`#3164 R5_TEMPLATE_ENABLE=${bit(got.enable)}`)
  console.log(`#3164 R5_TEMPLATE_DISABLE=${bit(got.disable)}`)
  console.log(`#3164 R5_TEMPLATE_DOWNLOAD=${bit(got.download)}`)
  assert.equal(got.list, true, '模板列表必须调用 agreementApi.listTemplates')
  assert.equal(got.upload, true, '模板上传必须用 FormData + agreementApi.uploadTemplate')
  assert.equal(got.enable, true, '模板页必须能启用版本')
  assert.equal(got.disable, true, '模板页必须能停用版本')
  assert.equal(got.download, true, '模板页必须能下载原模板')
})

test('R5 审核页：队列 + 通过/驳回（原因必填）+ 预览 + 后端文案透传', () => {
  const got = evaluateReview(src(REVIEW_PAGE))
  console.log(`#3164 R5_REVIEW_QUEUE=${bit(got.queue)}`)
  console.log(`#3164 R5_REVIEW_ACTIONS=${bit(got.review)}`)
  console.log(`#3164 R5_REJECT_REASON_REQUIRED=${bit(got.rejectRequired)}`)
  console.log(`#3164 R5_REVIEW_PREVIEW=${bit(got.preview)}`)
  console.log(`#3164 R5_REVIEW_MESSAGE=${bit(got.displayBackendMessage)}`)
  assert.equal(got.queue, true, '审核页必须拉取待审队列')
  assert.equal(got.review, true, '审核页必须调用审核端点')
  assert.equal(got.rejectRequired, true, '驳回必须强制填写原因')
  assert.equal(got.preview, true, '审核页必须能预览签字件/协议实例')
  assert.equal(got.displayBackendMessage, true, '审核结果文案必须消费后端 message')
})

test('R5 签字件预览必须走鉴权下载端点，且不得出现公开直链（Rev 3）', () => {
  const got = evaluateSignedDownload(src(REVIEW_PAGE), src(API))
  console.log(`#3164 R5_SIGNED_VIA_API=${bit(got.viaApi)}`)
  console.log(`#3164 R5_SIGNED_PUBLIC_URL=${got.publicRefs}`)
  assert.equal(got.viaApi, true, '审核页预览必须调 agreementApi.downloadSigned，且其实现使用 fetchBlob')
  assert.equal(got.publicRefs, 0, '页面与 api.js 不得出现 signed_file_url 或 /uploads/ 公开直链')
})

test('R5 路由与菜单权限：两页各一条路由，菜单与路由共用同一权限常量', () => {
  const got = evaluateMenu(src(APP), src(PERMS))
  console.log(`#3164 R5_MENU_PERM_WIRED=${bit(got.permissionOwner)}`)
  console.log(`#3164 R5_MENU_ITEMS=${bit(got.menuItems)}`)
  console.log(`#3164 R5_ROUTES=${bit(got.routes)}`)
  assert.equal(got.permissionOwner, true, 'menuPermissions.js 必须是权限键唯一 owner')
  assert.equal(got.menuItems, true, '两个菜单项必须引用权限常量')
  assert.equal(got.routes, true, '两条路由必须引用同一权限常量')
})

test('R5 注入负例：删掉驳回原因必填 / 删掉启用停用调用 / 预览回退成公开直链 必须判红', () => {
  const reviewNaive = src(REVIEW_PAGE)
    .replace(/    const reason = rejectReason\.trim\(\)\n    if \(!reason\) \{\n      message\.error\('驳回时必须填写驳回原因'\)\n      return\n    \}\n/, '')
    .replace('decision: \'reject\', reason', "decision: 'reject'")
  const templateNaive = src(TEMPLATE_PAGE)
    .replace(/agreementApi\.enableTemplate\(row\.id\)/, 'Promise.resolve({ code: 20000 })')
    .replace(/agreementApi\.disableTemplate\(row\.id\)/, 'Promise.resolve({ code: 20000 })')
  // Rev 3：把预览回退成 Bug 1 的旧实现（公开静态直链 + fetch）——必须判红。
  const signedNaive = src(REVIEW_PAGE).replace(
    /const blob = await agreementApi\.downloadSigned\(row\.order_id\)/,
    'const resp = await fetch(row.signed_file_url); const blob = await resp.blob()'
  )

  const reviewGot = evaluateReview(reviewNaive)
  const templateGot = evaluateTemplate(templateNaive)
  const signedGot = evaluateSignedDownload(signedNaive, src(API))
  const red = !reviewGot.rejectRequired && !templateGot.enable && !templateGot.disable &&
    !signedGot.viaApi && signedGot.publicRefs > 0
  console.log(`#3164 R5_NAIVE_RED=${bit(red)}`)
  assert.equal(reviewGot.rejectRequired, false, '删掉原因必填必须判红')
  assert.equal(templateGot.enable, false, '删掉启用调用必须判红')
  assert.equal(templateGot.disable, false, '删掉停用调用必须判红')
  assert.equal(signedGot.viaApi, false, '预览回退成公开直链必须判红')
  assert.ok(signedGot.publicRefs > 0, '回退实现必须命中公开直链模式')
})
