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
//
// 保留这些名字仅为兼容既有调用方；实现委托给 D5 的登录点版本。
export function currentIdentityKey(loginContext) {
  return currentLoginPointKey(loginContext)
}

// 列表项是否就是当前登录身份。
export function isCurrentIdentity(item, key) {
  return isCurrentLoginPoint(item, key)
}

// ---------------------------------------------------------------------------
// #3243 D3/D5：登录点模型 + 排序比较器 + 当前登录点标识
//
// 登录时选择的是**登录点**（一个组织关系 = 一个登录点，或「顾客」），不是身份。
// 服务端下发机器可读 `rank`（组织 0 / 顾客 1）与 `role_badges`；前端只按
// `rank → label → user_id` 排序（与 `docs/spec/api/api.md` 的契约同源），
// 不读 sites 表、不拼 label（label 由服务端单点组合）。
// ---------------------------------------------------------------------------

// 登录点档位：组织登录点 0，顾客 1。
// #3243 D3（Rev 3 收紧）：只有 `rank == null`（null/undefined）或非法值才按 type 回退；
// 禁止 `Number(null) === 0` 把顾客判成组织档。
export function loginPointRank(item) {
  if (!item) return 0
  const fallback = item.type === 'customer' ? 1 : 0
  if (item.rank == null) return fallback
  const rank = Number(item.rank)
  if (Number.isFinite(rank)) return rank
  return fallback
}

// D3 唯一全序谓词：rank 升序 → label 码点序 → user_id 升序（三级全序，幂等）。
export function compareLoginPoints(a, b) {
  const ra = loginPointRank(a)
  const rb = loginPointRank(b)
  if (ra !== rb) return ra < rb ? -1 : 1
  const la = String((a && a.label) || '')
  const lb = String((b && b.label) || '')
  if (la < lb) return -1
  if (la > lb) return 1
  const ua = String((a && a.user_id) || '')
  const ub = String((b && b.user_id) || '')
  if (ua < ub) return -1
  if (ua > ub) return 1
  return 0
}

// 返回排好序的副本（不修改入参），使用稳定排序保证同键项保持原有相对次序。
export function sortLoginPoints(items) {
  return (Array.isArray(items) ? items.slice() : []).sort(compareLoginPoints)
}

// 把服务端 `accounts[]`（每账户内嵌 `contexts[]`，legacy 账户无 contexts）平铺成
// 登录点列表。label 只取服务端值（contexts[].label / accounts[].label），前端不得自拼。
export function buildLoginPoints(accounts) {
  const points = []
  ;(Array.isArray(accounts) ? accounts : []).forEach((account) => {
    if (!account) return
    if (Array.isArray(account.contexts) && account.contexts.length > 0) {
      account.contexts.forEach((ct, i) => {
        points.push({
          key: `${account.user_id}-${ct.type}-${ct.org_id || i}`,
          functional_roles: ct.functional_roles || [],
          // #2849 R4：JWT/IAM 关系角色是权威职位（商户级技师 fn_roles 可为空）。
          role: ct.role || '',
          user_id: account.user_id,
          context: ct.type === 'customer' ? 'customer' : ct.org_id,
          type: ct.type,
          rank: ct.rank,
          role_badges: ct.role_badges || [],
          label: ct.label || ct.org_name || (ct.type === 'customer' ? '顾客' : (account.name || '员工账户')),
          account,
        })
      })
      return
    }
    points.push({
      key: `${account.user_id}-legacy`,
      role: account.role || '',
      functional_roles: [],
      user_id: account.user_id,
      context: account.is_customer ? 'customer' : (account.org_id || ''),
      type: account.is_customer ? 'customer' : 'org',
      rank: account.rank,
      role_badges: account.role_badges || [],
      label: account.is_customer ? '顾客' : (account.label || account.name || account.nickname || '员工账户'),
      account,
    })
  })
  return points
}

// D5：当前登录点标识。`login_context` 由登录成功时写入（`{type, context, user_id?}`），
// 登出清理；读取不到时返回空 key，页面不显示徽标（与今天行为一致）。
// #3601: when user_id is present the key is user-scoped so another account with the
// same type+context (e.g. customer:customer) never matches as "current".
export function currentLoginPointKey(loginContext) {
  if (!loginContext || typeof loginContext !== 'object') return ''
  let suffix = ''
  if (loginContext.type === 'customer') {
    suffix = 'customer:customer'
  } else {
    const context = loginContext.context || ''
    if (!context) return ''
    suffix = `org:${context}`
  }
  const userId = loginContext.user_id ? String(loginContext.user_id) : ''
  return userId ? `user:${userId}:${suffix}` : suffix
}

// #3792：从 JWT claims 推导当前登录点（本地 login_context 缺失/跨账号/损坏时的兜底）。
// `oid` 非空 → 组织登录点 `org:oid`；否则顾客登录点 `customer:customer`。
// 非法/空对象（既无 user_id/sub 也无 oid）返回 null。不修改既有纯函数语义。
export function loginContextFromClaims(claims) {
  if (!claims || typeof claims !== 'object' || Array.isArray(claims)) return null
  const rawUserId = claims.user_id || claims.sub
  const userId = rawUserId ? String(rawUserId) : ''
  const oid = String(claims.oid || '').trim()
  if (!oid && !userId) return null
  const base = oid
    ? { type: 'org', context: oid }
    : { type: 'customer', context: 'customer' }
  return userId ? { ...base, user_id: userId } : base
}

// 登录点是否就是当前登录点（`type` + `context`，顾客为 'customer'）。
// #3601: `user:<user_id>:` keys additionally require the row user_id to match;
// legacy keys without user_id keep the #3243 type+context behaviour (D9).
export function isCurrentLoginPoint(item, key) {
  if (!item || !key) return false
  if (key.startsWith('user:')) {
    const rest = key.slice('user:'.length)
    const sep = rest.indexOf(':')
    if (sep <= 0) return false
    const userId = rest.slice(0, sep)
    const innerKey = rest.slice(sep + 1)
    if (!item.user_id || String(item.user_id) !== userId) return false
    return isCurrentLoginPoint(item, innerKey)
  }
  if (item.type === 'customer') return key === 'customer:customer'
  if (!item.context) return false
  return key === `org:${item.context}`
}

// #3565：账密登录返回 needs_context_selection 后暂存于 session 的
// `pwd_login_pending`（一次性 exchange_token + 全量 contexts）。合法结构要求
// exchange_token 非空且 contexts 为非空数组；损坏/缺失返回 null（调用方丢弃）。
export function parsePwdLoginPending(raw) {
  let value = raw
  if (typeof raw === 'string') {
    try {
      value = JSON.parse(raw)
    } catch {
      return null
    }
  }
  if (!value || typeof value !== 'object') return null
  const exchangeToken = String(value.exchange_token || '').trim()
  const contexts = value.contexts
  if (!exchangeToken || !Array.isArray(contexts) || contexts.length === 0) return null
  return {
    exchange_token: exchangeToken,
    user_id: value.user_id || '',
    contexts,
  }
}

// #3805：个人中心「切换登录点」入口门槛（H5 与 weapp 唯一判定）——
// 仅当前账号登录点数量 > 1 时显示；非数组/单登录点/空返回 false（fail-closed）。
export function loginPointEntryVisible(contexts) {
  return Array.isArray(contexts) && contexts.length > 1
}

// 把 pending 上下文转为可排序登录点（复用 buildLoginPoints / sortLoginPoints）。
export function buildPendingLoginPoints(pending) {
  if (!pending || !Array.isArray(pending.contexts) || pending.contexts.length === 0) return []
  return sortLoginPoints(buildLoginPoints([{
    user_id: pending.user_id || '',
    contexts: pending.contexts,
  }]))
}
