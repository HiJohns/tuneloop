// #3515: PC order status single owner (all 15 backend statuses).
// Shared by OrderManagement (list/filter) and OrderDetail (header badge + next-step hint).
export const PC_ORDER_STATUS_MAP = {
  reserved: { color: 'orange', text: '未支付' },
  paid: { color: 'blue', text: '待发货' },
  pending_shipment: { color: 'blue', text: '待发货' },
  in_transit: { color: 'cyan', text: '运输中' },
  shipped: { color: 'green', text: '已发货' },
  in_lease: { color: 'green', text: '租赁中' },
  returning: { color: 'yellow', text: '归还中' },
  returned: { color: 'default', text: '已归还' },
  completed: { color: 'default', text: '已完成' },
  cancelled: { color: 'red', text: '已取消' },
  deposit_refunding: { color: 'orange', text: '押金退款中' },
  damage_appealing: { color: 'red', text: '定损申诉' },
  pending_damage_response: { color: 'orange', text: '待回应定损' },
  expired: { color: 'red', text: '超期' },
  transferred: { color: 'purple', text: '已过户' },
}

export const PC_ORDER_NEXT_STEP_MAP = {
  reserved: '等待用户支付',
  paid: '待发货',
  pending_shipment: '待发货',
  in_transit: '运输中',
  shipped: '已发货，等待签收',
  in_lease: '租赁中',
  returning: '归还中，待收货验收',
  returned: '已归还，待结算',
  completed: '已完成',
  cancelled: '已取消',
  deposit_refunding: '押金退款中',
  damage_appealing: '定损申诉中',
  pending_damage_response: '待回应定损',
  expired: '已超期',
  transferred: '已过户',
}
