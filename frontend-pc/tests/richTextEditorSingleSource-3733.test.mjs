// #3733 R4 — static single-source guard for PC rich text editors (node --test).
import test from 'node:test'
import assert from 'node:assert/strict'
import { existsSync, readFileSync, readdirSync, statSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join, relative, resolve } from 'node:path'

const here = dirname(fileURLToPath(import.meta.url))
const PC_ROOT = resolve(here, '..')
const SRC_ROOT = join(PC_ROOT, 'src')

const SHARED_COMPONENT = 'components/RichTextEditor.jsx'
const SHARED_UTIL = 'utils/richTextEditor.js'
const HANDBOOK_PAGE = 'pages/System/MembershipHandbookPage.jsx'
const CONTENT_PAGE = 'pages/admin/ContentEdit.jsx'
const SIMPLE_EDITORS = ['pages/StaffManagement.jsx', 'components/TechnicianProfileFields.jsx']

const bit = (v) => (v ? '1' : '0')

function readSrc(rel) {
  return readFileSync(join(PC_ROOT, 'src', rel), 'utf8')
}

// Strip comments without touching string literals (a comment mentioning
// uploadFile is documentation, not an implementation copy).
function stripComments(code) {
  let out = ''
  let i = 0
  let state = 'code'
  let quote = ''
  while (i < code.length) {
    const ch = code[i]
    const next = code[i + 1]
    if (state === 'code') {
      if (ch === '/' && next === '/') { state = 'line'; i += 2; continue }
      if (ch === '/' && next === '*') { state = 'block'; i += 2; continue }
      if (ch === "'" || ch === '"' || ch === '`') { state = 'str'; quote = ch; out += ch; i += 1; continue }
      out += ch
      i += 1
      continue
    }
    if (state === 'line') {
      if (ch === '\n') { state = 'code'; out += ch }
      i += 1
      continue
    }
    if (state === 'block') {
      if (ch === '*' && next === '/') { state = 'code'; i += 2; continue }
      if (ch === '\n') out += ch
      i += 1
      continue
    }
    if (state === 'str') {
      out += ch
      if (ch === '\\') { out += code[i + 1] || ''; i += 2; continue }
      if (ch === quote) { state = 'code'; quote = '' }
      i += 1
    }
  }
  return out
}

function listSrcFiles(dir) {
  const files = []
  for (const name of readdirSync(dir)) {
    const full = join(dir, name)
    if (statSync(full).isDirectory()) files.push(...listSrcFiles(full))
    else if (/\.(js|jsx)$/.test(name)) files.push(full)
  }
  return files
}

const hasInlineModules = (code) => /\bmodules\s*=\s*\{\s*\{/.test(code)
  || /toolbar\s*:\s*\{\s*container\s*:\s*\[/.test(code)
const hasHandlers = (code) => /\bhandlers\s*:\s*\{[\s\S]{0,160}\bimage\b/.test(code)
  || /\bhandlers\s*:/.test(code)
const hasDuplicateHandler = (code) => /\bimageHandler\b/.test(code) || /\bcreateImageHandler\b/.test(code)
const hasUploadInsert = (code) => /\.insertEmbed\s*\(/.test(code) || /\buploadFile\s*\(/.test(code)
const importsReactQuill = (code) => /from\s+['"]react-quill['"]/.test(code)

function evaluatePage(code) {
  const stripped = stripComments(code)
  const usesShared = /import\s+RichTextEditor\s+from\s+['"][^'"]*components\/RichTextEditor['"]/.test(stripped)
    && !importsReactQuill(stripped)
  const duplicate = hasDuplicateHandler(stripped)
  const inlineModules = hasInlineModules(stripped) || /\bmodules\s*=/.test(stripped)
  const handlers = hasHandlers(stripped)
  const uploadInsert = hasUploadInsert(stripped)
  return {
    usesShared,
    duplicate,
    inlineModules,
    handlers,
    uploadInsert,
    violation: !usesShared || duplicate || inlineModules || handlers || uploadInsert,
  }
}

test('R4 shared component exists and exports helpers', () => {
  const compPath = join(PC_ROOT, 'src', SHARED_COMPONENT)
  const utilPath = join(PC_ROOT, 'src', SHARED_UTIL)
  const exists = existsSync(compPath) && existsSync(utilPath)
  const util = stripComments(readFileSync(utilPath, 'utf8'))
  const comp = stripComments(readFileSync(compPath, 'utf8'))
  const exportsOk = /export\s+const\s+RICH_TEXT_TOOLBAR_CONTAINER/.test(util)
    && /export\s+function\s+insertImageAtCursor/.test(util)
    && /export\s+function\s+createImageHandler/.test(util)
    && /export\s+function\s+createRichTextModules/.test(util)
    && /export\s+default\s+RichTextEditor/.test(comp)
    && /createRichTextModules/.test(comp)
  const ok = exists && exportsOk
  console.log(`T3733_SHARED_COMPONENT_EXISTS=${bit(ok)}`)
  assert.equal(ok, true, 'shared RichTextEditor.jsx + utils/richTextEditor.js must exist with exports')
})

test('R4 both pages reuse the shared component', () => {
  const handbook = evaluatePage(readSrc(HANDBOOK_PAGE))
  const content = evaluatePage(readSrc(CONTENT_PAGE))
  const ok = handbook.usesShared && content.usesShared
  console.log(`T3733_PAGES_USE_SHARED_COMPONENT=${bit(ok)}`)
  assert.equal(ok, true, 'both pages must import RichTextEditor and not react-quill')
})

test('R4 pages have no duplicate handler / inline modules / upload insert', () => {
  const handbook = evaluatePage(readSrc(HANDBOOK_PAGE))
  const content = evaluatePage(readSrc(CONTENT_PAGE))
  const noDup = !handbook.duplicate && !content.duplicate
  const noInline = !handbook.inlineModules && !content.inlineModules
    && !handbook.handlers && !content.handlers
    && !handbook.uploadInsert && !content.uploadInsert
  console.log(`T3733_PAGES_NO_DUPLICATE_HANDLER=${bit(noDup)}`)
  console.log(`T3733_PAGES_NO_INLINE_MODULES=${bit(noInline)}`)
  assert.equal(noDup, true, 'pages must not define image handlers')
  assert.equal(noInline, true, 'pages must not inline modules/toolbar or upload insertion')
})

test('R4 no third copy in frontend-pc/src and simple editors audited', () => {
  const files = listSrcFiles(SRC_ROOT)
  const rel = (f) => relative(SRC_ROOT, f).replaceAll('\\', '/')
  let noThirdCopy = true
  const offenders = []
  for (const file of files) {
    const r = rel(file)
    if (r === SHARED_UTIL || r === SHARED_COMPONENT) continue
    const code = stripComments(readFileSync(file, 'utf8'))
    const hasInsert = /\.insertEmbed\s*\(/.test(code)
    const hasFactory = /\bcreateImageHandler\b/.test(code)
    const hasCopyHandler = /\bimageHandler\b/.test(code)
    const hasInlineToolbar = hasInlineModules(code) || hasHandlers(code)
    if (hasInsert || hasFactory || hasCopyHandler || hasInlineToolbar) {
      noThirdCopy = false
      offenders.push(r)
    }
  }
  const simpleAudited = SIMPLE_EDITORS.every((r) => {
    const code = stripComments(readSrc(r))
    return !/modules/.test(code)
      && !/toolbar/.test(code)
      && !/handlers/.test(code)
      && !/\bimageHandler\b/.test(code)
      && !/\buploadFile\b/.test(code)
      && !/\.insertEmbed\s*\(/.test(code)
  })
  const allReactQuill = files.filter((f) => importsReactQuill(stripComments(readFileSync(f, 'utf8')))).map(rel).sort()
  const reactQuillOk = allReactQuill.every((r) => r === SHARED_COMPONENT || SIMPLE_EDITORS.includes(r))
  const ok = noThirdCopy && simpleAudited && reactQuillOk
  console.log(`T3733_NO_THIRD_COPY=${bit(noThirdCopy && reactQuillOk)}`)
  console.log(`T3733_SIMPLE_EDITORS_AUDITED=${bit(simpleAudited)}`)
  assert.equal(ok, true, `unexpected copies: ${offenders.join(',')} reactQuill=${allReactQuill.join(',')}`)
})

test('R4 negative injection: copied handler / inline modules are detected', () => {
  const handbookCopy = readSrc(HANDBOOK_PAGE)
    + "\nconst imageHandler = async () => {}\n"
    + "<RichTextEditor modules={{ toolbar: { handlers: { image: imageHandler } } }} />\n"
  const handbookEval = evaluatePage(handbookCopy)

  const contentCopy = readSrc(CONTENT_PAGE)
    + "\nconst upload = () => api.uploadFile('/upload', new FormData())\n"
    + "quill.insertEmbed(0, 'image', '/uploads/x.png')\n"
  const contentEval = evaluatePage(contentCopy)

  const copyDetected = handbookEval.duplicate && handbookEval.inlineModules && handbookEval.violation
  const inlineDetected = contentEval.uploadInsert && contentEval.violation
  console.log(`T3733_NEGATIVE_COPY_DETECTED=${bit(copyDetected)}`)
  console.log(`T3733_NEGATIVE_INLINE_MODULES_DETECTED=${bit(inlineDetected)}`)
  assert.equal(copyDetected, true, 'injected imageHandler/inline modules must be detected')
  assert.equal(inlineDetected, true, 'injected upload/insertEmbed must be detected')
})
