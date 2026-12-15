// #3427 R9：PC 担保协议模板管理页接线守卫（node --test，源码接线断言 + 注入负例）。
//
// frontend-pc 无 vitest/testing-library；按仓内惯例断言用户可见契约接线：
//   * 上传走 FormData（file / scope_value / title）+ api.uploadFile；
//   * 启用返回 409/40900 → 二次确认后 enable(row.id, { replace: 1 })；
//   * 下载走 agreementAdminApi.download → fetchBlob（带 Authorization），无 /uploads 拼接；
//   * 菜单与路由共用 AGREEMENT_TEMPLATE_PERMISSION（banner:manage）。
//
// 输出 `#3427 R9_*` token 供 scripts/verify-3427.sh r9 机器断言。
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'

const here = dirname(fileURLToPath(import.meta.url))
const src = (rel) => readFileSync(join(here, '..', rel), 'utf8')

const PAGE = 'src/pages/admin/agreement/AgreementTemplates.jsx'
const APP = 'src/App.jsx'
const PERMS = 'src/config/menuPermissions.js'
const API = 'src/services/api.js'

const bit = (v) => (v ? '1' : '0')

const evaluateUpload = (page, api) => ({
  formData: /const formData = new FormData\(\)/.test(page) &&
    /formData\.append\('file', file\)/.test(page) &&
    /formData\.append\('scope_value', values\.scope_value\)/.test(page) &&
    /formData\.append\('title', values\.title \|\| ''\)/.test(page),
  viaUploadFile: /agreementAdminApi\.upload\(formData\)/.test(page) &&
    /upload:\s*\(formData\)\s*=>\s*api\.uploadFile\('\/admin\/agreement-templates', formData\)/.test(api),
})

const evaluateConflict = (page, api) => ({
  conflictBranch: /resp\.status === 409 \|\| resp\.code === 40900/.test(page),
  replaceCall: /\benable\(conflictRow,\s*\{\s*replace:\s*1\s*\}\)/.test(page),
  replaceBody: /api\.post\(`\/admin\/agreement-templates\/\$\{id\}\/enable`, \{ replace \}\)/.test(api),
})

const countPublicRefs = (pageCode, apiCode) => `${pageCode}\n${apiCode}`.split('\n')
  .filter((line) => /\/uploads\//.test(line) || /storage_key/.test(line))
  .length

const evaluateBlobAuth = (page, api) => ({
  viaDownloadApi: /agreementAdminApi\.download\(row\.id\)/.test(page) &&
    /download:\s*\(id\)\s*=>\s*fetchBlob\(`\/admin\/agreement-templates\/\$\{id\}\/file`\)/.test(api),
  fetchBlobAuth: /async function fetchBlob\(endpoint[\s\S]{0,600}headers\['Authorization'\] = `Bearer \$\{token\}`/.test(api),
  publicRefs: countPublicRefs(page, api),
})

// #3427 Rev 4 / Bug 2：下载非 2xx 必须读取响应体 JSON message 并以 ApiError 交给页面展示。
const evaluateDownloadErrorMessage = (page, api) => ({
  readsJsonBody: /if \(!resp\.ok\) \{[\s\S]{0,500}resp\.json\(\)/.test(api) &&
    /resolveHttpFailure\(resp\.status,\s*payload\)/.test(api),
  namedApiError: /error\.name = 'ApiError'/.test(api),
  visibleOnPage: /catch \(e\) \{\s*message\.error\(userFacingErrorMessage\(e, '模板下载失败'\)\)/.test(page),
})

const evaluateMenu = (app, perms) => ({
  permissionOwner: /const AGREEMENT_TEMPLATE_PERMISSION = \{ cusPermCodes: \['banner:manage'\] \}/.test(perms),
  exported: /AGREEMENT_TEMPLATE_PERMISSION,/.test(perms),
  menuItem: /key: '\/system\/agreement-templates'[^\n]*permission: AGREEMENT_TEMPLATE_PERMISSION/.test(app),
  route: /<Route path="\/system\/agreement-templates" element=\{<ProtectedRoute requiredPermission=\{AGREEMENT_TEMPLATE_PERMISSION\}><AgreementTemplates \/>/.test(app),
  shared: /import \{[^}]*AGREEMENT_TEMPLATE_PERMISSION[^}]*\} from '\.\/config\/menuPermissions'/.test(app),
})

test('R9 上传：FormData 三字段 + api.uploadFile', () => {
  const got = evaluateUpload(src(PAGE), src(API))
  console.log(`#3427 R9_UPLOAD_FORMDATA=${bit(got.formData && got.viaUploadFile)}`)
  assert.equal(got.formData, true, '上传必须构造 FormData 并 append file/scope_value/title')
  assert.equal(got.viaUploadFile, true, '上传必须走 agreementAdminApi.upload → api.uploadFile')
})

test('R9 冲突替换：409 后二次确认并 { replace: 1 } 重发', () => {
  const got = evaluateConflict(src(PAGE), src(API))
  console.log(`#3427 R9_CONFLICT_REPLACE=${bit(got.conflictBranch && got.replaceCall && got.replaceBody)}`)
  assert.equal(got.conflictBranch, true, '页面必须识别 409/40900 冲突')
  assert.equal(got.replaceCall, true, '替换确认必须调用 enable(conflictRow, { replace: 1 })')
  assert.equal(got.replaceBody, true, 'api.enable 必须向 enable 端点发送 { replace }')
})

test('R9 鉴权下载：fetchBlob 带 Authorization，无 /uploads 公开路径', () => {
  const got = evaluateBlobAuth(src(PAGE), src(API))
  console.log(`#3427 R9_BLOB_AUTH=${bit(got.viaDownloadApi && got.fetchBlobAuth && got.publicRefs === 0)}`)
  assert.equal(got.viaDownloadApi, true, '下载必须走 agreementAdminApi.download → fetchBlob')
  assert.equal(got.fetchBlobAuth, true, 'fetchBlob 必须带 Authorization Bearer')
  assert.equal(got.publicRefs, 0, '页面与 api.js 不得出现 /uploads/ 或 storage_key 引用')
})

test('R9 下载失败：非 2xx 读取后端 message 且页面展示（不吞成固定文案）', () => {
  const got = evaluateDownloadErrorMessage(src(PAGE), src(API))
  console.log(`#3427 R9_DOWNLOAD_ERROR_MESSAGE=${bit(got.readsJsonBody && got.namedApiError && got.visibleOnPage)}`)
  assert.equal(got.readsJsonBody, true, 'fetchBlob 非 2xx 必须读取响应体 JSON message')
  assert.equal(got.namedApiError, true, '下载失败必须抛 ApiError（userFacingErrorMessage 才透传后端 message）')
  assert.equal(got.visibleOnPage, true, '页面下载 catch 必须展示 userFacingErrorMessage 而非固定 fallback')
})

test('R9 注入负例：下载失败吞 message → 判红', () => {
  const apiNaive = src(API).replace(
    /if \(!resp\.ok\) \{[\s\S]*?throw error\s*\}/,
    "if (!resp.ok) throw new Error('导出失败')",
  )
  const got = evaluateDownloadErrorMessage(src(PAGE), apiNaive)
  const red = !got.readsJsonBody && !got.namedApiError
  console.log(`#3427 R9_NEG_DOWNLOAD_MESSAGE=${bit(red)}`)
  assert.equal(got.readsJsonBody, false, '吞 message 的实现必须判红（readsJsonBody=false）')
  assert.equal(got.namedApiError, false, '吞 message 的实现不得产生 ApiError')
})

test('R9 菜单与路由权限：共用 AGREEMENT_TEMPLATE_PERMISSION(banner:manage)', () => {
  const got = evaluateMenu(src(APP), src(PERMS))
  console.log(`#3427 R9_MENU_PERMISSION=${bit(got.permissionOwner && got.exported && got.menuItem && got.route && got.shared)}`)
  assert.equal(got.permissionOwner, true, 'menuPermissions.js 必须定义 AGREEMENT_TEMPLATE_PERMISSION(banner:manage)')
  assert.equal(got.exported, true, 'AGREEMENT_TEMPLATE_PERMISSION 必须导出')
  assert.equal(got.menuItem, true, '菜单项必须引用 AGREEMENT_TEMPLATE_PERMISSION')
  assert.equal(got.route, true, '路由守卫必须引用同一权限常量')
  assert.equal(got.shared, true, 'App.jsx 必须从 menuPermissions 导入该常量')
})

test('R9 注入负例：下载改拼公开路径 → 判红', () => {
  const page = src(PAGE)
  const api = src(API)
  const publicNaive = page.replace(
    /const blob = await agreementAdminApi\.download\(row\.id\)/,
    "const resp = await fetch('/uploads/agreements_template/' + row.storage_key); const blob = await resp.blob()",
  )
  const got = evaluateBlobAuth(publicNaive, api)
  const red = !got.viaDownloadApi && got.publicRefs > 0
  console.log(`#3427 R9_NEG_PUBLIC_PATH=${bit(red)}`)
  assert.equal(got.viaDownloadApi, false, '公开路径拼接必须判红（viaDownloadApi=false）')
  assert.ok(got.publicRefs > 0, '公开路径/存储路径模式必须命中')
})
