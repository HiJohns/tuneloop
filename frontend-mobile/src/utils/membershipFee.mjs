// #3400: 会员费单位契约单一模块。
//
// 会员费在服务端是**元**（`system_settings.membership_fee` → `POST /api/auth/register`
// 的 `membership_fee`），而 H5 支付页所有 `amount` 参数与 `data.amount` 一律是**分**
// （`/pay/calculate` 契约 #1728/#1758）。单位不一致正是 #1758（100× 扣款）的同型风险，
// 因此「元 → 分」与「URL amount（分）→ 整数分」两类换算只允许在本模块实现：
// 调用点（`Register.jsx` / `Payment.jsx`）不得再内联 `* 100` / `Number(raw)`。
//
// 两个函数都是纯函数（无 DOM / 无 fetch），由 `node --test` 覆盖；
// 非法或缺失输入一律返回 0，由调用方决定终止态 —— **禁止发明价格**（旧实现 `|| 99`
// 会在服务端缺值时替用户编造 ¥99）。

/**
 * 会员费（元）→ 整数分。非法 / 缺失 / 非正数 → 0。
 * @param {number|string|null|undefined} raw
 * @returns {number} 分（整数）；0 表示金额不可用
 */
export function membershipFeeCentsFromYuan(raw) {
  if (raw === null || raw === undefined) return 0
  const yuan = typeof raw === 'number' ? raw : Number(String(raw).trim())
  if (!Number.isFinite(yuan) || yuan <= 0) return 0
  return Math.round(yuan * 100)
}

/**
 * URL `?amount=`（分）→ 整数分。必须匹配 `^[0-9]+$` 且 > 0，否则 0。
 * 拒绝小数（`99.5`）、负数（`-9900`）、空串、科学计数法等非整数形态。
 * @param {string|null|undefined} raw
 * @returns {number} 分（整数）；0 表示金额不可用
 */
export function membershipAmountCentsFromParam(raw) {
  if (raw === null || raw === undefined) return 0
  const text = String(raw).trim()
  if (!/^[0-9]+$/.test(text)) return 0
  const cents = Number(text)
  if (!Number.isSafeInteger(cents) || cents <= 0) return 0
  return cents
}
