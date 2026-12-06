// #3087 D3：移动端「我的」tab 角标 = 个人中心页可见数字徽标之和。
//
// 来源（Owner D3）：`我的` tab 数字应与个人中心页实际渲染的数字徽标一致
// （未读消息 + 待处理邀请 + 待报价 + 待支付/服务中），不是单一的未读数，
// 也不是员工恒 0。H5（`pages/Profile.jsx`）与 weapp（`pages-weapp/Profile.jsx`）
// 共用本函数——禁止各写一份求和（#2083 同类分叉事故）。
//
// 页面徽标口径：
//   - 系统通知「N条未读」                      → unreadCount
//   - 「加入商户」行数量角标（合并后条目数）    → pendingInviteCount
//   - 金刚区「待报价」角标（仅维修师傅可见）    → pendingQuoteCount（仅 isStaff && isTech）
//   - 金刚区「待支付」+「服务中」角标（顾客）  → orderCounts.reserved + orderCounts.in_lease
//
// 非法入参（undefined / NaN / 负数 / 非数字）一律归零，返回值恒为非负整数。

/** 把任意入参归一为非负整数（非数字、NaN、Infinity、负数 → 0）。 */
export function toNonNegativeInt(value) {
  const n = Number(value)
  if (!Number.isFinite(n) || n < 0) return 0
  return Math.floor(n)
}

/**
 * @param {object} [state] 个人中心页当前渲染的徽标数据
 * @param {boolean} [state.isStaff] 是否员工上下文
 * @param {boolean} [state.isTech] 是否维修师傅（决定「待报价」是否可见）
 * @param {number} [state.unreadCount] 未读消息数
 * @param {number} [state.pendingInviteCount] 待处理邀请的**合并条目数**
 * @param {number} [state.pendingQuoteCount] 待报价工单数（仅师傅分支计入）
 * @param {{reserved?:number,in_lease?:number}} [state.orderCounts] 顾客订单计数
 * @returns {number} 非负整数角标
 */
export function profileBadgeTotal({
  isStaff,
  isTech,
  unreadCount,
  pendingInviteCount,
  pendingQuoteCount,
  orderCounts,
} = {}) {
  const counts = orderCounts || {}
  let total = toNonNegativeInt(unreadCount) + toNonNegativeInt(pendingInviteCount)
  if (isStaff) {
    if (isTech) total += toNonNegativeInt(pendingQuoteCount)
  } else {
    total += toNonNegativeInt(counts.reserved) + toNonNegativeInt(counts.in_lease)
  }
  return total
}
