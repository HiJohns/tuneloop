// #2708：PC OAuth 回调失败的**唯一**用户可见描述出口。
//
// 缺陷背景：回调 `/auth/callback` 非 2xx 时，`App.jsx` 原来把响应体读成文本再抛通用
// `Error('Token exchange failed: ...')`，catch 走 `userFacingErrorMessage(error, '认证失败')`
// → `apiError.js` 只透传 `name === 'ApiError'`，于是**任何**失败都显示「认证失败」，
// 后端 50202（多组织未选组织）的 message 与处置指引从未到过用户眼前。
//
// 本模块只做「把失败体翻译成 { code, message, hint }」，不做任何存储/跳转，
// 便于 `node --test` 纯函数覆盖（`frontend-pc/tests/authCallbackFailure.test.mjs`）。
import { resolveErrorMessage } from './errorMessages.js'

// #2732：失败页**页面 chrome**（标题 / 重试按钮 / 常驻说明 / 网络错误兜底）的唯一出口。
// 缺陷背景：`App.jsx` 曾内联 `Authentication Error` / `Check browser console (F12) ...` /
// `Retry Login` 三处英文，而同屏的中文 hint 来自本模块 → 一屏两套语言。页面现在只消费本常量，
// 不得内联任何用户可见文案（断言见 `frontend-pc/tests/authCallbackFailureCopy-2732.test.mjs`）。
export const CALLBACK_FAILURE_COPY = {
  title: '登录失败',
  retryLabel: '重新登录',
  guidance: '请稍后重试；若仍失败，请联系平台管理员',
  fallbackMessage: '登录失败，请重新登录',
}

// `?error=<code>` 回跳（OAuth 授权端点直接拒绝）的兜底说明：未知码一律落此文案，ASCII 码不进页面。
export const OAUTH_ERROR_FALLBACK = '登录未完成，请重新登录'

// 授权端点回跳的标准错误码 → 固定中文说明（键是协议码，只在 console.debug 里出现）。
const OAUTH_ERROR_MESSAGES = {
  access_denied: '登录已取消（未完成授权），请重新登录',
  invalid_request: '登录请求无效，请重新登录',
  invalid_scope: '登录授权范围无效，请联系平台管理员',
  unauthorized_client: '登录客户端未获授权，请联系平台管理员',
  server_error: '身份服务暂时不可用，请稍后重试',
  temporarily_unavailable: '身份服务暂时不可用，请稍后重试',
}

// `?error` 与 `code` 皆缺：回调没有可交换的授权码。
export const MISSING_CODE_MESSAGE = '未收到登录授权码，请重新登录'

// 把 `?error=<code>` 归一为 `{ code, message, hint }`：
// 非字符串 / 空串 / 未知码一律落 OAUTH_ERROR_FALLBACK，且**永不**把入参拼进可见文案。
export function describeOAuthErrorParam(errorCode) {
  const raw = typeof errorCode === 'string' ? errorCode.trim() : ''
  const message = raw && Object.prototype.hasOwnProperty.call(OAUTH_ERROR_MESSAGES, raw)
    ? OAUTH_ERROR_MESSAGES[raw]
    : ''
  return {
    code: raw || null,
    message: message || OAUTH_ERROR_FALLBACK,
    hint: '',
  }
}

// 后端 50202：登录上下文缺失（多组织账号未选择组织）。
export const ORG_CONTEXT_MISSING_CODE = 50202

// 可执行提示：告诉用户下一步做什么（而不是只显示「认证失败」）。
export const ORG_CONTEXT_MISSING_HINT = '当前账号有多个可登录组织，需在身份中心选择组织后重新登录'

// 后端 message 缺失时的兜底（与 ERROR_CODE_MAP[50202] 同文案）。
const ORG_CONTEXT_MISSING_FALLBACK = '登录上下文缺失（未选择组织），请重新登录'

// 安全地把响应体归一为对象：非对象（null / HTML 串 / 数组）一律降级为 null，
// 不抛二次异常（损坏体不能让用户看到 JS 崩溃）。
function normalizePayload(payload) {
  if (!payload || typeof payload !== 'object' || Array.isArray(payload)) return null
  return payload
}

function normalizeCode(payload) {
  if (!payload) return null
  const raw = payload.code
  if (raw === null || raw === undefined || raw === '') return null
  const numeric = Number(raw)
  return Number.isFinite(numeric) ? numeric : null
}

export function describeCallbackFailure(status, payload) {
  const safe = normalizePayload(payload)
  const code = normalizeCode(safe)
  const message = safe && typeof safe.message === 'string' ? safe.message : ''

  if (code === ORG_CONTEXT_MISSING_CODE) {
    // 50202：必须给出「多个可登录组织」的可执行指引，且优先展示后端原文。
    return {
      code,
      message: message.trim() || ORG_CONTEXT_MISSING_FALLBACK,
      hint: ORG_CONTEXT_MISSING_HINT,
    }
  }

  // 其余情形交给统一解析器：中文 message 透传、ASCII 技术串/内部诊断落中文兜底。
  // #2732 D2：该兜底文案保持不变（本单只新增页面 chrome 文案与 query 错误/缺码描述）。
  return {
    code,
    message: resolveErrorMessage({ code, message }, '认证失败'),
    hint: '',
  }
}
