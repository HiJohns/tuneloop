// #3172 D5: 零押金资格文案纯核心（无 Taro / 无平台依赖，可 node --test 加载）。
// #3171 词表：身份证正反面 + 第二证件；不再包含信用分 / 学生 / 教师措辞。
export const WAIVER_REASON_COPY = {
  id_card_photos_missing: '请先上传身份证正反面照片',
  face_not_verified: '需先完成实名认证',
  second_doc_missing: '请先上传第二证件照片',
  second_doc_not_verified: '第二证件照尚未审核通过',
  profile_not_ready: '请先完善个人资料',
  user_not_found: '请先完善个人资料',
  load_failed: '资格校验失败，请稍后重试',
}

export function waiverReasonText(reasons) {
  if (!Array.isArray(reasons) || reasons.length === 0) return '暂不符合免押金申请条件'
  return reasons.map(r => WAIVER_REASON_COPY[r] || r).join('；')
}

// #2021: 免押不合格且原因含「未实名」时，引导本人完成实名认证（不再只有「确定」）
export function isVerifyGateReason(reasons) {
  return Array.isArray(reasons) && reasons.includes('face_not_verified')
}
