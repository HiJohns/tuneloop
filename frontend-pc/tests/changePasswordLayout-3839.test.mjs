// #3839 R3：PC 首次登录改密桌面双栏布局接线守卫 + UI 规格文档同步 + 注入负例。
//
// frontend-pc 无 jsdom / @testing-library / vitest（沿用 #2998/#3783 UI static
// exemption / Owner 豁免）；用户可见行为由 R1/R2 真实 headless Chromium DOM
// 证据承担。本文件只断言生产源码结构、文档条款与负例判红能力。
//
// 输出 token 供 scripts/verify-3839.sh r3 机器断言。
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'

const here = dirname(fileURLToPath(import.meta.url))
const ROOT = join(here, '..', '..')
const bit = (v) => (v ? '1' : '0')

const PAGE_PATH = 'frontend-pc/src/pages/ChangePassword.jsx'
const UI_DOC_PATH = 'docs/spec/ui/ui.md'

const page = readFileSync(join(ROOT, PAGE_PATH), 'utf8')
const uiDoc = readFileSync(join(ROOT, UI_DOC_PATH), 'utf8')

const extractNumberConst = (src, name) => {
  const m = src.match(new RegExp(`const ${name} = ([0-9]+)`))
  return m ? Number(m[1]) : null
}

const extractStringConst = (src, name) => {
  const m = src.match(new RegExp(`const ${name} = '([^']*)'`))
  return m ? m[1] : ''
}

// 生产源码与注入负例共用同一判定函数（负例必须能被同一函数判红）。
const evaluateWiring = (src) => {
  const shellMax = extractNumberConst(src, 'FIRST_LOGIN_SHELL_MAX_WIDTH')
  const brandColor = extractStringConst(src, 'FIRST_LOGIN_BRAND_COLOR')
  const markers = ['first-login-layout', 'first-login-shell', 'first-login-brand', 'first-login-form-panel']
    .every((id) => src.includes(`data-testid="${id}"`))
  const rootIdx = src.indexOf('data-testid="first-login-layout"')
  const shellIdx = src.indexOf('data-testid="first-login-shell"')
  const firstRootBlock = rootIdx !== -1
    ? src.slice(rootIdx, shellIdx > rootIdx ? shellIdx : rootIdx + 800)
    : ''
  const rootNoMobileMaxWidth = firstRootBlock.length > 0
    && !/maxWidth\s*:\s*480\b/.test(firstRootBlock)
  const apiPath = src.includes("api.post('/user/change-password'")
  const redirectHome = src.includes('if (isFirstLogin)') && src.includes("navigate('/')")

  const normalIdx = src.indexOf('data-testid="change-password-inline-layout"')
  const normalBlock = normalIdx !== -1 ? src.slice(normalIdx) : ''
  const normalMax480 = /maxWidth\s*:\s*480\b/.test(normalBlock)
  const normalPadding24 = /padding\s*:\s*24\b/.test(normalBlock)
  const normalCancel = src.includes('取消') && src.includes('onClick={() => navigate(-1)}')
  const submitCopy = src.includes("isFirstLogin ? '确认修改' : '修改密码'")
  const normalNoFirstLoginShell = !normalBlock.includes('first-login-brand')

  return {
    shellMax,
    brandColor,
    markers,
    rootNoMobileMaxWidth,
    apiPath,
    redirectHome,
    wiringOk: shellMax !== null && shellMax >= 900 && brandColor === '#002140'
      && markers && rootNoMobileMaxWidth && apiPath && redirectHome,
    normalMax480,
    normalPadding24,
    normalCancel,
    submitCopy,
    normalNoFirstLoginShell,
    normalOk: normalMax480 && normalPadding24 && normalCancel && submitCopy && normalNoFirstLoginShell,
  }
}

const extractPasswordSection = (doc) => {
  const start = doc.indexOf('#### 修改密码页面')
  if (start === -1) return ''
  const rest = doc.slice(start + 1)
  const next = rest.search(/\n#{2,4} /)
  return next === -1 ? doc.slice(start) : doc.slice(start, start + 1 + next)
}

const evaluateDocs = (doc) => {
  const section = extractPasswordSection(doc)
  const has3839 = section.includes('#3839')
  const hasDesktopWidth = section.includes('maxWidth:1080')
  const hasBrandColor = section.includes('#002140')
  const hasTwoColumn = section.includes('双栏')
  const normalKeep480 = section.includes('普通模式')
    && /普通模式[\s\S]*maxWidth:480/.test(section)
    && section.includes('取消')
  const docsOk = section.length > 0 && has3839 && hasDesktopWidth
    && hasBrandColor && hasTwoColumn && normalKeep480
  return { sectionLength: section.length, has3839, hasDesktopWidth, hasBrandColor, hasTwoColumn, normalKeep480, docsOk }
}

test('R3 源码接线：首次登录桌面双栏常量/标记/无 480 根 + API/跳转保留 + 普通模式保留', () => {
  const got = evaluateWiring(page)
  console.log(`T3839_WIRING_GUARDS=${bit(got.wiringOk)}`)
  console.log(`T3839_NORMAL_MODE_PRESERVED=${bit(got.normalOk)}`)
  assert.equal(got.shellMax, 1080, 'FIRST_LOGIN_SHELL_MAX_WIDTH must be 1080')
  assert.equal(got.brandColor, '#002140', 'FIRST_LOGIN_BRAND_COLOR must match PC brand color')
  assert.equal(got.markers, true, 'first-login desktop markers must exist')
  assert.equal(got.rootNoMobileMaxWidth, true, 'first-login root must not use maxWidth 480')
  assert.equal(got.apiPath, true, 'API path /user/change-password must remain')
  assert.equal(got.redirectHome, true, 'isFirstLogin must still navigate to /')
  assert.equal(got.wiringOk, true, 'first-login desktop wiring guards must pass')
  assert.equal(got.normalOk, true, 'normal mode 480 card / cancel / submit copy must be preserved')
})

test('R3 文档同步：docs/spec/ui/ui.md 修改密码页面含 #3839 PC 双栏桌面布局与普通模式 480 边界', () => {
  const got = evaluateDocs(uiDoc)
  console.log(`T3839_DOCS_SYNCED=${bit(got.docsOk)}`)
  assert.equal(got.has3839, true, '修改密码页面 must reference #3839')
  assert.equal(got.hasDesktopWidth, true, '修改密码页面 must define maxWidth:1080 desktop shell')
  assert.equal(got.hasBrandColor, true, '修改密码页面 must define #002140 brand column')
  assert.equal(got.hasTwoColumn, true, '修改密码页面 must describe 双栏 layout')
  assert.equal(got.normalKeep480, true, '修改密码页面 must keep normal mode 480 card + cancel')
  assert.equal(got.docsOk, true, 'UI spec docs sync guard must pass')
})

test('R3 注入负例 1：FIRST_LOGIN_SHELL_MAX_WIDTH 改为 480（旧 H5 窄卡片回归）必须判红', () => {
  const mutated = page.replace(
    'const FIRST_LOGIN_SHELL_MAX_WIDTH = 1080',
    'const FIRST_LOGIN_SHELL_MAX_WIDTH = 480',
  )
  assert.notEqual(mutated, page, 'mutation must change the source')
  const got = evaluateWiring(mutated)
  console.log(`T3839_NEGATIVE_OLD_MOBILE_ROOT_RED=${bit(!got.wiringOk)}`)
  assert.equal(got.wiringOk, false, '480 shell width must fail wiring guard')
})

test('R3 注入负例 2：品牌色改非 #002140 必须判红', () => {
  const mutated = page.replace(
    "const FIRST_LOGIN_BRAND_COLOR = '#002140'",
    "const FIRST_LOGIN_BRAND_COLOR = '#1677ff'",
  )
  assert.notEqual(mutated, page, 'mutation must change the source')
  const got = evaluateWiring(mutated)
  console.log(`T3839_NEGATIVE_BRAND_COLOR_RED=${bit(!got.wiringOk)}`)
  assert.equal(got.wiringOk, false, 'non-brand color must fail wiring guard')
})

test('R3 注入负例 3：文档删除 #3839 条款必须判红', () => {
  const mutated = uiDoc.replace(/#3839/g, '')
  assert.notEqual(mutated, uiDoc, 'mutation must change the doc')
  const got = evaluateDocs(mutated)
  console.log(`T3839_NEGATIVE_DOC_STALE_RED=${bit(!got.docsOk)}`)
  assert.equal(got.docsOk, false, 'doc missing #3839 must fail docs guard')
})

test('R3 注入负例 4：删除普通模式 maxWidth 480 / 取消按钮必须判红', () => {
  const noMax = page.replace(/maxWidth:\s*480,\n\s*/m, '')
  assert.notEqual(noMax, page, 'mutation must remove maxWidth 480')
  assert.equal(evaluateWiring(noMax).normalOk, false, 'missing normal 480 maxWidth must fail')

  const noCancel = page.replace(/<Button style=\{\{ marginTop: 12 \}\} block onClick=\{\(\) => navigate\(-1\)\}>\s*取消\s*<\/Button>/, '')
  assert.notEqual(noCancel, page, 'mutation must remove cancel button')
  assert.equal(evaluateWiring(noCancel).normalOk, false, 'missing cancel button must fail')
})
