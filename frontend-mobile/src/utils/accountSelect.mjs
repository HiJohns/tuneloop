// #2425：账号选择页的纯函数（token 过期/重试/预取新鲜度）。
export function isExchangeTokenExpired(code) {
  return Number(code) === 40110
}

export function isAccountPrefetchFresh(ts, now = Date.now(), ttlMs = 240000) {
  const t = Number(ts)
  return Number.isFinite(t) && t > 0 && now - t < ttlMs
}

export function decideAfterSelectFailure(code) {
  return isExchangeTokenExpired(code) ? 'refresh-and-retry' : 'clear-and-fail'
}

// #3243 D3：当前身份标识
//
// 身份选择页展示「当前身份」徽标的唯一判定（禁止页面自写比较逻辑）。
// `login_context` 由登录成功时写入（`{type:'customer'|'org', context}`），
// 登出清理；读取不到时返回空 key，页面不显示徽标（与今天行为一致）。
export function currentIdentityKey(loginContext) {
  if (!loginContext || typeof loginContext !== 'object') return ''
  if (loginContext.type === 'customer') return 'customer:customer'
  const context = loginContext.context || ''
  if (!context) return ''
  return `org:${context}`
}

// 列表项是否就是当前登录身份。item 取自 AccountSelect 的 contextItems
// （`type` + `context`，顾客为 'customer'）。
export function isCurrentIdentity(item, key) {
  if (!item || !key) return false
  if (item.type === 'customer') return key === 'customer:customer'
  if (!item.context) return false
  return key === `org:${item.context}`
}
