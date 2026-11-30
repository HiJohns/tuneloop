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
  return {
    code,
    message: resolveErrorMessage({ code, message }, '认证失败'),
    hint: '',
  }
}
