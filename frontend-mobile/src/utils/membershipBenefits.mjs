// #3402: 会员费权益卡数值归一化（唯一口径）。
// 服务端 `GET /api/user/points/balance` 的响应是唯一数值源：
//   data.max_pay_ratio          当前等级抵扣比例（0~1，来自 gift_policies.pay_ratio）
//   data.membership_gift_points 会员注册赠点（数值，system_settings.membership_gift_points）
// 缺失/非法/越界一律返回 null（缺值不显示数值行，不发明默认值）。

const isFiniteNumber = (value) => typeof value === 'number' && Number.isFinite(value)

export function normalizeMembershipBenefits(payload) {
  const data = payload && typeof payload === 'object' && payload.code === 20000
    ? payload.data
    : null
  if (!data || typeof data !== 'object') {
    return { giftPoints: null, payRatio: null }
  }

  const rawGiftPoints = data.membership_gift_points
  const rawPayRatio = data.max_pay_ratio

  const giftPoints = isFiniteNumber(rawGiftPoints) && rawGiftPoints > 0
    ? rawGiftPoints
    : null
  const payRatio = isFiniteNumber(rawPayRatio) && rawPayRatio > 0 && rawPayRatio <= 1
    ? rawPayRatio
    : null

  return { giftPoints, payRatio }
}

export function formatGiftPoints(value) {
  if (!isFiniteNumber(value) || value <= 0) return ''
  return Number(value).toString()
}

export function formatPayRatioPercent(value) {
  if (!isFiniteNumber(value) || value <= 0 || value > 1) return ''
  return Math.round(value * 100)
}
