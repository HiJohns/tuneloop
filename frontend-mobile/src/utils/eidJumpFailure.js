// #3065: EID 自动核身跳转失败的唯一分类与用户文案出口。
// 背景：mp_ecard_sdk 的 navigateToEid 失败时把 `wx.navigateToMiniProgram` 的原始 fail
// 对象交回页面（`fail(e){ … wx.handleEidCancel(e) }`）。页面曾把它们统一提示为
// 「已取消核身」，导致「微信平台拦截」被伪装成用户主动取消。本模块为唯一判定出口：
// 分类顺序固定（空 → failed；平台标记 → blocked；含 cancel → cancel；其余 → failed）。
export const EID_JUMP_CANCEL = 'cancel'
export const EID_JUMP_BLOCKED = 'blocked'
export const EID_JUMP_FAILED = 'failed'

const BLOCKED_MARKERS = ['违规', 'not allowed', 'not permitted', '封禁', '限制使用']

/** 从 fail 对象/字符串中提取原始 errMsg（不抛错，非字符串一律返回空串）。 */
export function eidJumpFailReason(fail) {
  if (fail == null) return ''
  const raw = typeof fail === 'string' ? fail : (fail.errMsg ?? fail.errmsg ?? fail.message ?? '')
  return typeof raw === 'string' ? raw.trim() : ''
}

/** 把跳转 fail 对象分类为 cancel / blocked / failed（顺序固定，见 Decision Lock D2）。 */
export function classifyEidJumpFailure(fail) {
  const msg = eidJumpFailReason(fail)
  if (!msg) return EID_JUMP_FAILED
  const lower = msg.toLowerCase()
  if (BLOCKED_MARKERS.some((m) => lower.includes(m.toLowerCase()))) return EID_JUMP_BLOCKED
  if (lower.includes('cancel')) return EID_JUMP_CANCEL
  return EID_JUMP_FAILED
}

// 用户可见文案：中文源串即 i18n key（src/i18n/index.js 恒等回退），调用方 t() 包裹。
// D5：不得拼接 errMsg 原文 / appid / 内部错误码（原始串只进 console.log）。
export const EID_JUMP_TOAST = {
  cancel: '已取消核身',
  blocked: '微信提示该功能暂不可用，可改用人工通道完成实名认证',
  failed: '核身跳转失败，可重试或改用人工通道',
}
