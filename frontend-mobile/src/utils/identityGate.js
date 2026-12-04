// #3005: 40310（下单/支付前的实名门槛）调用点的唯一导航/文案决策。
//
// 背景：`services/api.js` 在 #3004 之后不再把所有 40310 变成全局 redirect，调用点必须
// 自己决定「先去补证件照还是先做核身」「暂存是否真的成功」「会员费支付完去哪」。
// 抽成纯函数，两端共用同一套真值表（H5 `pages/*` 与 weapp `pages-weapp/*`）。
//
// 后端来源：`backend/handlers/identity_gate.go` 返回 `data.reasons ∈ {no_id_photo, not_verified}`
//   - no_id_photo → 缺证件照，先去「编辑资料」补照片；
//   - not_verified → 证件照齐但未做人脸核身 → 去核身页；
//   - 未知/缺失 → 保守选择补照片（不得默认跳核身页，避免让只需人脸的用户白跑）。

export const IDENTITY_PATHS = { idPhoto: '/profile/edit', faceVerify: '/face-verify' }

export function identityGateTarget(reasons) {
  const list = Array.isArray(reasons) ? reasons : []
  if (list.includes('no_id_photo')) return IDENTITY_PATHS.idPhoto
  if (list.includes('not_verified')) return IDENTITY_PATHS.faceVerify
  return IDENTITY_PATHS.idPhoto
}

// 文案必须与暂存事实一致：`cached=false` 时不得声称「已为您暂存」（#3005 D1）。
export function identityGateMessage(backendMessage, cached) {
  const base = backendMessage || '请先完成实名认证'
  return cached ? `${base}，订单已为您暂存，可稍后继续` : `${base}，暂存失败，请稍后重试`
}

// 会员费支付成功后的落点：不再强制进核身页（#3005 D4）。
export function postMembershipLanding(isMiniProgram) {
  return isMiniProgram ? '/pages-weapp/home/index' : '/'
}
