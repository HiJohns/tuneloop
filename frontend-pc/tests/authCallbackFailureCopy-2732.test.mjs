// #2732：PC 登录失败页「全中文 + 文案单一出口」守卫。
//
// 覆盖两层：
//   1) 纯函数层：`CALLBACK_FAILURE_COPY` / `describeOAuthErrorParam` / `MISSING_CODE_MESSAGE`
//      的三类失败原因与损坏输入都必须给出中文可见文案；
//   2) 接线层：从 `App.jsx` 截取失败视图片段（`if (errorMsg) {` … `if (loading) {`），
//      断言三处 chrome 文案来自 copy owner、片段内无内联文案/英文词、无开发者提示，
//      并保留既有 `[CALLBACK DEBUG]` 的 console 诊断。
//
// 红绿：把**修前**片段（`Authentication Error` / `Check browser console (F12) …` / `Retry Login`）
// 喂给同一套英文检测 → 必须命中（`PRE_FIX_RED=1`），证明守卫不是恒真。
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import {
  CALLBACK_FAILURE_COPY,
  MISSING_CODE_MESSAGE,
  OAUTH_ERROR_FALLBACK,
  describeCallbackFailure,
  describeOAuthErrorParam,
} from '../src/services/authCallbackFailure.js'
import { userFacingErrorMessage } from '../src/services/apiError.js'

// 英文词判定：连续 4+ 个 ASCII 字母。用户可见文案里出现即视为英文句子外溢。
const ENGLISH_WORD = /[A-Za-z]{4,}/

const APP_PATH = fileURLToPath(new URL('../src/App.jsx', import.meta.url))

// 修前失败视图的三处英文 chrome（内联常量，证明断言可证伪；不作为产品代码）。
const PRE_FIX_FRAGMENT = `
  if (errorMsg) {
    return (
      <div>
        <h2 style={{ color: 'red' }}>Authentication Error</h2>
        <p>{errorMsg}</p>
        <p style={{ color: '#666' }}>Check browser console (F12) for debug details</p>
        <button onClick={() => window.location.href = getOAuthUrl()}>
          Retry Login
        </button>
      </div>
    )
  }
`

function englishWords(text) {
  const matches = String(text).match(/[A-Za-z]{4,}/g)
  return matches || []
}

// JSX 可见文本节点 = `>` 与 `<` 之间、不含 `{`/`}` 的连续文本（属性与表达式绑定不算文案）。
function visibleTextNodes(source) {
  const nodes = []
  const re = />([^<>{}]+)</g
  let match = re.exec(source)
  while (match) {
    const text = match[1].trim()
    if (text) nodes.push(text)
    match = re.exec(source)
  }
  return nodes
}

// 失败视图片段（唯一生效路由 `/callback` 的失败分支）。
function failureViewFragment(source) {
  const start = source.indexOf('if (errorMsg) {')
  assert.notEqual(start, -1, 'App.jsx 必须保留 `if (errorMsg) {` 失败分支')
  const end = source.indexOf('if (loading) {', start)
  assert.notEqual(end, -1, 'App.jsx 失败分支必须后接 `if (loading) {`')
  return source.slice(start, end)
}

const appSource = readFileSync(APP_PATH, 'utf8')
const fragment = failureViewFragment(appSource)

function assertChineseVisibleCopy(label, value) {
  assert.equal(typeof value, 'string', `${label} 必须是字符串`)
  assert.ok(value.trim().length > 0, `${label} 不得为空`)
  const hits = englishWords(value)
  assert.deepEqual(hits, [], `${label} 不得含英文词（实际命中 ${hits.join(',')}）`)
}

test('copy owner 的页面 chrome 四字段均为中文', () => {
  assertChineseVisibleCopy('CALLBACK_FAILURE_COPY.title', CALLBACK_FAILURE_COPY.title)
  assertChineseVisibleCopy('CALLBACK_FAILURE_COPY.retryLabel', CALLBACK_FAILURE_COPY.retryLabel)
  assertChineseVisibleCopy('CALLBACK_FAILURE_COPY.guidance', CALLBACK_FAILURE_COPY.guidance)
  assertChineseVisibleCopy('CALLBACK_FAILURE_COPY.fallbackMessage', CALLBACK_FAILURE_COPY.fallbackMessage)
  assert.equal(CALLBACK_FAILURE_COPY.title, '登录失败')
  assert.equal(CALLBACK_FAILURE_COPY.retryLabel, '重新登录')
  console.log(`TITLE_CHINESE=${CALLBACK_FAILURE_COPY.title === '登录失败' ? 1 : 0}`)
  console.log(`RETRY_CHINESE=${CALLBACK_FAILURE_COPY.retryLabel === '重新登录' ? 1 : 0}`)
  console.log(`GUIDANCE_CHINESE=${CALLBACK_FAILURE_COPY.guidance.includes('请稍后重试') ? 1 : 0}`)
})

test('全部页面可见文案（chrome + query 错误 + 缺码）零英文词', () => {
  const copies = [
    CALLBACK_FAILURE_COPY.title,
    CALLBACK_FAILURE_COPY.retryLabel,
    CALLBACK_FAILURE_COPY.guidance,
    CALLBACK_FAILURE_COPY.fallbackMessage,
    MISSING_CODE_MESSAGE,
    OAUTH_ERROR_FALLBACK,
    describeOAuthErrorParam('access_denied').message,
    describeOAuthErrorParam('invalid_request').message,
    describeOAuthErrorParam('invalid_scope').message,
    describeOAuthErrorParam('unauthorized_client').message,
    describeOAuthErrorParam('server_error').message,
    describeOAuthErrorParam('temporarily_unavailable').message,
    describeOAuthErrorParam('weird_code').message,
  ]
  const hits = copies.flatMap((text) => englishWords(text))
  assert.deepEqual(hits, [], `页面文案不得含英文词（实际命中 ${hits.join(',')}）`)
  console.log('NO_ENGLISH_CHROME=1')
})

test('CASE 1：50202 组织上下文缺失 → 中文 message + 中文 hint', () => {
  const withMessage = describeCallbackFailure(502, { code: 50202, message: '登录上下文缺失（未选择组织），请重新登录' })
  assertChineseVisibleCopy('50202.message', withMessage.message)
  assertChineseVisibleCopy('50202.hint', withMessage.hint)

  const withoutMessage = describeCallbackFailure(502, { code: 50202 })
  assertChineseVisibleCopy('50202(no message).message', withoutMessage.message)
  assertChineseVisibleCopy('50202(no message).hint', withoutMessage.hint)

  // 后端 message 透传契约（#2708 D2）保持不变：英文 payload 也原样展示，但 hint 必须是中文可执行提示。
  const englishPayload = describeCallbackFailure(502, { code: 50202, message: 'login context missing' })
  assert.equal(englishPayload.message, 'login context missing')
  assertChineseVisibleCopy('50202(english payload).hint', englishPayload.hint)
  console.log('CASE_ORG_CONTEXT_MISSING=1')
})

test('CASE 2：token exchange 失败（50015）→ 后端中文 message 透传', () => {
  const res = describeCallbackFailure(500, { code: 50015, message: '身份服务配置异常，请联系平台管理员处理' })
  assert.equal(res.message, '身份服务配置异常，请联系平台管理员处理')
  assert.deepEqual(englishWords(res.message), [])
  console.log('CASE_TOKEN_EXCHANGE=1')
})

test('CASE 3：网络失败 → 落 copy owner 的 fallbackMessage', () => {
  const message = userFacingErrorMessage(new TypeError('Failed to fetch'), CALLBACK_FAILURE_COPY.fallbackMessage)
  assert.equal(message, CALLBACK_FAILURE_COPY.fallbackMessage)
  assert.deepEqual(englishWords(message), [])
  console.log('CASE_NETWORK_FALLBACK=1')
})

test('CASE 4：?error=<code> 映射为中文，ASCII 码不进页面文案', () => {
  const accessDenied = describeOAuthErrorParam('access_denied')
  assert.equal(accessDenied.code, 'access_denied')
  assert.ok(!accessDenied.message.includes('access_denied'))
  assert.deepEqual(englishWords(accessDenied.message), [])

  for (const code of ['invalid_request', 'invalid_scope', 'unauthorized_client', 'server_error', 'temporarily_unavailable', 'weird_code', '', '   ', null, undefined, 42]) {
    const res = describeOAuthErrorParam(code)
    assertChineseVisibleCopy(`describeOAuthErrorParam(${JSON.stringify(code)}).message`, res.message)
    assert.ok(!res.message.includes('weird_code'))
  }
  assert.equal(describeOAuthErrorParam('weird_code').message, OAUTH_ERROR_FALLBACK)
  console.log('CASE_QUERY_ERROR_MAPPED=1')
})

test('CASE 5：缺少授权码 → 中文可执行提示', () => {
  assertChineseVisibleCopy('MISSING_CODE_MESSAGE', MISSING_CODE_MESSAGE)
  console.log('CASE_MISSING_CODE=1')
})

test('损坏输入（null / HTML 串 / 数组 / 空 message / 非数字 code）不抛异常且仍是中文', () => {
  const payloads = [null, '<html>502 Bad Gateway</html>', [], { code: null, message: '' }, { code: 'not-a-code', message: '' }]
  for (const payload of payloads) {
    const res = describeCallbackFailure(502, payload)
    assertChineseVisibleCopy(`damaged(${JSON.stringify(payload)}).message`, res.message)
    assert.equal(typeof res.hint, 'string')
  }
})

test('接线：失败视图三处 chrome 文案来自 copy owner', () => {
  assert.ok(fragment.includes('{CALLBACK_FAILURE_COPY.title}'), '标题必须取自 CALLBACK_FAILURE_COPY.title')
  assert.ok(fragment.includes('{CALLBACK_FAILURE_COPY.retryLabel}'), '按钮必须取自 CALLBACK_FAILURE_COPY.retryLabel')
  assert.ok(fragment.includes('{CALLBACK_FAILURE_COPY.guidance}'), '常驻说明必须取自 CALLBACK_FAILURE_COPY.guidance')
  console.log('APP_WIRING_FROM_COPY=1')
})

test('接线：失败视图片段无内联文案、无英文词、无开发者提示', () => {
  const nodes = visibleTextNodes(fragment)
  const hits = nodes.flatMap((text) => englishWords(text))
  assert.deepEqual(nodes, [], `失败视图不得内联任何字面文案（实际：${nodes.join(' | ')}）`)
  assert.deepEqual(hits, [], `失败视图不得含英文词（实际命中 ${hits.join(',')}）`)
  assert.ok(!fragment.includes('Check browser console'), '失败视图不得出现「查看控制台」提示')
  assert.ok(!fragment.includes('F12'), '失败视图不得出现 F12 提示')
  assert.ok(!fragment.includes('Authentication Error'))
  assert.ok(!fragment.includes('Retry Login'))
  console.log('APP_BLOCK_NO_ENGLISH=1')
  console.log('APP_NO_CONSOLE_HINT=1')
})

test('接线：既有 [CALLBACK DEBUG] console 诊断仍保留', () => {
  assert.ok(appSource.includes('[CALLBACK DEBUG]'), 'console 诊断不得随 F12 提示一并删除')
  assert.ok(/console\.error\([^)]*\[CALLBACK DEBUG\] exchange rejected/.test(appSource))
  assert.ok(/console\.error\([^)]*\[CALLBACK DEBUG\] exchange FAILED/.test(appSource))
  assert.ok(appSource.includes('describeOAuthErrorParam(error)'))
  console.log('APP_KEEPS_CONSOLE_DIAG=1')
})

test('红绿：修前片段在同一英文检测下必须判红（守卫非恒真）', () => {
  const preFixNodes = visibleTextNodes(PRE_FIX_FRAGMENT)
  const preFixHits = preFixNodes.flatMap((text) => englishWords(text))
  assert.ok(preFixNodes.length > 0, '修前片段必须能提取出可见文本节点')
  assert.ok(preFixHits.length >= 3, `修前片段必须命中英文词（实际 ${preFixHits.join(',')}）`)
  assert.ok(preFixHits.includes('Authentication'), '修前片段必须命中 Authentication')
  assert.ok(preFixHits.includes('console'), '修前片段必须命中 console')
  assert.ok(preFixHits.includes('Retry'), '修前片段必须命中 Retry')
  assert.ok(visibleTextNodes(fragment).length === 0, '修后片段必须与修前形成对比（零内联文案）')
  console.log('PRE_FIX_RED=1')
})
