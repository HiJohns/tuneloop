// #3108: 批量结算「勾选 → 结算」的唯一判定。
//
// 写入方只有购物车页（`pages/Cart.jsx`），读取方是 H5 `pages/Checkout.jsx` 与
// weapp `pages-weapp/Checkout.jsx` 的 `BatchCheckout`；两端共用本模块，禁止各自
// 复制判定（同形态先例：`utils/addressFlow.mjs` #2774）。
//
// 语义（Decision Lock D2/D3/D4）：
//   * 快照只是「勾选意图」——`selected_ids` + 全量购物车指纹 `cart_sig`；结算页必须
//     把选中的 id 回流到**当前购物车行**（价格/租期取现值），不得直接用快照内条目副本。
//   * 指纹存在且不匹配（勾选后购物车变过）→ 整体退回全量，绝不部分结算。
//   * 无快照（登录回跳 `post_auth_redirect=/checkout`、深链、历史链接）→ 全量。
//   * 旧格式快照（只有 items）与当前购物车无交集 → 全量（#3110，与指纹不匹配同口径）。
//
// 纯函数、零依赖、无平台分支、无 storage 访问、无 Date / 随机量。

export const CHECKOUT_SNAPSHOT_KEY = 'cart_checkout'

export const itemKey = (item) => (item && (item.instrument_id || item.id)) || ''

// 全量购物车指纹：键 + 租期。价格/押金的 enrich 不改指纹。
export const cartSignature = (items) => (Array.isArray(items) ? items : [])
  .map((item) => `${itemKey(item)}:${(item && (item.rent_qty || item.days)) || 30}`)
  .sort()
  .join('|')

export function buildCheckoutSnapshot(cartItems, selectedIds) {
  const cart = Array.isArray(cartItems) ? cartItems : []
  const wanted = new Set((selectedIds || []).map(String))
  const selected = cart.filter((item) => wanted.has(itemKey(item)))
  return { v: 1, items: selected, selected_ids: selected.map(itemKey), cart_sig: cartSignature(cart) }
}

export function resolveCheckoutItems(cartItems, snapshot) {
  const cart = Array.isArray(cartItems) ? cartItems : []
  if (!snapshot || typeof snapshot !== 'object') return cart
  const raw = Array.isArray(snapshot.selected_ids) && snapshot.selected_ids.length
    ? snapshot.selected_ids
    : (Array.isArray(snapshot.items) ? snapshot.items.map(itemKey) : [])
  const ids = raw.map(String).filter(Boolean)
  if (ids.length === 0) return cart
  if (snapshot.cart_sig && snapshot.cart_sig !== cartSignature(cart)) return cart
  const wanted = new Set(ids)
  const rows = cart.filter((item) => wanted.has(itemKey(item)))
  // #3110：旧格式快照（只有 items，无 selected_ids / cart_sig）无法校验时效；
  // 与当前购物车无交集即视为过期 —— 与 cart_sig 不匹配同口径，整体退回全量，
  // 绝不把可结算的购物车渲染成「购物车为空」。购物车本身为空时 rows 与 cart
  // 同为空，兜底不改变空态。
  return rows.length > 0 ? rows : cart
}
