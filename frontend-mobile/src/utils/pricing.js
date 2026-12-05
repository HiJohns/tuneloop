// #1842: 首页卡片价格展示——阶梯最低日均价。
// /public/instruments（首页列表 API）返回 pricing JSON 字符串：
// {"tiers":[{days_max, daily_rate},...], "deposit":...}，其中 daily_rate 单位为【元】
// （实证：首档 9 元 == daily_rate_cents 900 分）。本函数取最低档日均价，返回【元】；
// pricing 缺失/解析失败返回 null，调用方回退 daily_rate_cents 基准日租显示。
export function getMinTierDailyRateYuan(instrument) {
  const raw = instrument && (instrument.pricing || '')
  if (!raw) return null
  let parsed
  try { parsed = typeof raw === 'string' ? JSON.parse(raw) : raw } catch (e) { return null }
  const tiers = parsed && Array.isArray(parsed.tiers) ? parsed.tiers : null
  if (!tiers || tiers.length === 0) return null
  const rates = tiers
    .map(t => Number(t && t.daily_rate))
    .filter(n => Number.isFinite(n) && n > 0)
  if (rates.length === 0) return null
  return Math.min(...rates)
}

// #3056（D1）：排序价与卡片展示价是同一个值 —— 十进制 half-up 保留 2 位，
// 与 PG `ROUND(numeric, 2)` 同口径。
//
// 不能用 `Number(raw.toFixed(2))`：`toFixed` 作用在 IEEE-754 双精度上，
// `1.005` / `2.675` 的最接近双精度值落在 `1.00499…` / `2.67499…`，会被舍成
// `1.00` / `2.67`，与服务端十进制结果分叉（#2355 红线：显示价 ≠ 排序价）。
// 因此这里对「最短往返十进制表示」（`String(value)`）做逐位进位，而不是先乘 100。
export function roundYuanHalfUpTwo(value) {
  const num = Number(value)
  if (!Number.isFinite(num)) return null
  const negative = num < 0
  const abs = Math.abs(num)
  const text = String(abs)
  if (text.includes('e') || text.includes('E')) {
    // 价格域不会出现指数形态（D7）；保守回退到双精度缩放。
    const fallback = Math.round(abs * 100) / 100
    return negative ? -fallback : fallback
  }
  const [intPart, fracRaw = ''] = text.split('.')
  const frac = `${fracRaw}000`
  const scaledInt = Number(intPart)
  if (!Number.isFinite(scaledInt)) {
    const fallback = Math.round(abs * 100) / 100
    return negative ? -fallback : fallback
  }
  let scaled = scaledInt * 100 + Number(frac.slice(0, 2))
  if (frac[2] >= '5') scaled += 1
  const result = scaled / 100
  return negative ? -result : result
}
