// #3790: single owner for MyLeases main tabs, sub filters, ?status= init mapping
// and client-side grouping shared by H5 (`pages/MyLeases.jsx`) and weapp
// (`pages-weapp/MyLeases.jsx`). Keeping one module prevents cross-platform drift.
export const LEASE_MAIN_TABS = [
  { key: 'active', label: '进行中' },
  { key: 'completed', label: '已完成' },
]

export const LEASE_SUB_FILTERS = {
  active: [
    { key: '', label: '全部' },
    { key: 'reserved', label: '未支付' },
    { key: 'paid', label: '待发货' },
    { key: 'shipped', label: '已发货' },
    { key: 'in_lease', label: '租赁中' },
    { key: 'expired', label: '已超期' },
    { key: 'returning', label: '归还中' },
  ],
  completed: [
    { key: '', label: '全部' },
    { key: 'completed', label: '已完成' },
    { key: 'cancelled', label: '已取消' },
    { key: 'returned', label: '已归还' },
    { key: 'transferred', label: '已过户' },
  ],
}

export const LEASE_COMPLETED_STATUSES = ['returned', 'completed', 'cancelled', 'transferred']

export const LEASE_MAIN_INCLUDE = {
  active: ['reserved', 'paid', 'pending_shipment', 'shipped', 'in_lease', 'expired', 'returning'],
  completed: ['returned', 'completed', 'cancelled', 'transferred'],
}

export function leaseInitFilter(status = '') {
  const normalized = typeof status === 'string' ? status.trim() : ''
  const mainTab = LEASE_COMPLETED_STATUSES.includes(normalized) ? 'completed' : 'active'
  return { mainTab, subFilter: normalized }
}

export function filterLeaseOrders(list = [], mainTab = 'active', subFilter = '') {
  if (!Array.isArray(list)) return []
  if (subFilter) return list
  const allow = LEASE_MAIN_INCLUDE[mainTab] || []
  return list.filter((o) => o && allow.includes(o.status))
}
