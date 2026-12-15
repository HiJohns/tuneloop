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

// #3161: second certificate verified state (three-valued): true / false / null
// (unknown, e.g. eligibility request failed). load_failed stays unknown rather
// than "not qualified" so a transient failure never blocks a checkout.
export function secondDocVerifiedOf(waiver) {
  if (!waiver || typeof waiver !== 'object') return null
  if (Array.isArray(waiver.reasons) && waiver.reasons.includes('load_failed')) return null
  if (typeof waiver.id_photo_other_verified === 'boolean') return waiver.id_photo_other_verified
  return null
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
