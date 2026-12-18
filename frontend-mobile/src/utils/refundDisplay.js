// #3584: single source of refund-channel labels for H5 and weapp order detail.
// Unknown or empty methods fall back to generic '退款' and must never be
// rendered as WeChat/cash.
export const REFUND_METHOD_LABELS = {
  wechat_pay: '现金退款（微信）',
  cash_withdrawal: '现金退款',
  prepaid: '预付点',
  gift_points: '乐币退还',
}

export function formatRefundMethodLabel(method) {
  if (!method) return '退款'
  return REFUND_METHOD_LABELS[method] || '退款'
}
