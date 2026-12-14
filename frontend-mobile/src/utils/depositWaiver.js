// Deposit-free (#1867) shared helpers — eligibility fetch and reason copy.
// #3162: the recommendation-letter helpers (template download / photo upload)
// were retired together with the letter requirement.
import Taro from '@tarojs/taro'
import { apiFetch } from '../services/api'
import { dialog, env } from '../platform'
import { waiverReasonText, isVerifyGateReason } from './waiverReasonCopy.mjs'

export { waiverReasonText, isVerifyGateReason } from './waiverReasonCopy.mjs'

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
