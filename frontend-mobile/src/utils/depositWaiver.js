// Deposit-free (#1867) shared helpers — eligibility fetch and reason copy.
// #3162: the recommendation-letter helpers (template download / photo upload)
// were retired together with the letter requirement.
import Taro from '@tarojs/taro'
import { apiFetch } from '../services/api'
import { dialog, env } from '../platform'

// GET /user/deposit-waiver/eligibility → { eligible, reasons[], ... }.
// Network/parse failures degrade to ineligible with a load_failed reason
// so the checkout never offers a waiver it cannot verify.
export async function fetchWaiverEligibility(baseUrl) {
  try {
    const res = await apiFetch(`${baseUrl}/user/deposit-waiver/eligibility`)
    const r = await res.json()
    if (r.code === 20000 && r.data) return r.data
    return { eligible: false, reasons: ['load_failed'] }
  } catch {
    return { eligible: false, reasons: ['load_failed'] }
  }
}

const REASON_COPY = {
  face_not_verified: '需先完成实名认证',
  second_doc_not_verified: '第二证件照尚未认证完成',
  credit_below_threshold: '信用分未达到免押门槛',
  profile_not_ready: '请先完善个人资料',
  user_not_found: '请先完善个人资料',
  load_failed: '资格校验失败，请稍后重试',
}

export function waiverReasonText(reasons) {
  if (!Array.isArray(reasons) || reasons.length === 0) return '暂不符合免押金申请条件'
  return reasons.map(r => REASON_COPY[r] || r).join('；')
}

// #2021: 免押不合格且原因含「未实名」时，引导本人完成实名认证（不再只有「确定」）
export function isVerifyGateReason(reasons) {
  return Array.isArray(reasons) && reasons.includes('face_not_verified')
}

export function goCompleteVerify(navigate) {
  if (env.isMiniProgram) {
    Taro.navigateTo({ url: '/pages-weapp/profile/edit/index' })
  } else if (navigate) {
    navigate('/profile/edit')
  }
}

// 统一不合格提示：未实名 → 确认后跳实名；其余 → 普通提示
export async function showWaiverIneligible(reasons, navigate) {
  const text = waiverReasonText(reasons)
  if (isVerifyGateReason(reasons)) {
    const go = await dialog.confirm(`${text}，是否前往完成实名认证？`)
    if (go) goCompleteVerify(navigate)
    return
  }
  dialog.alert(text)
}
