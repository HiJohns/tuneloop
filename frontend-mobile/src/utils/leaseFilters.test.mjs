// #3790 R1: pure contract for MyLeases filter options / ?status= mapping / grouping.
// Node 22 `node --test`; each contract token is emitted exactly once.
import test from 'node:test'
import assert from 'node:assert/strict'

import {
  LEASE_MAIN_TABS,
  LEASE_SUB_FILTERS,
  LEASE_MAIN_INCLUDE,
  leaseInitFilter,
  filterLeaseOrders,
} from './leaseFilters.mjs'

const bit = (v) => (v ? 1 : 0)

test('main tabs: exact order and labels', () => {
  assert.deepEqual(LEASE_MAIN_TABS, [
    { key: 'active', label: '进行中' },
    { key: 'completed', label: '已完成' },
  ])
  console.log(`FILTER_TABS_OK=${bit(true)}`)
})

test('active sub filters: exact order and labels', () => {
  assert.deepEqual(
    LEASE_SUB_FILTERS.active.map((f) => f.key),
    ['', 'reserved', 'paid', 'shipped', 'in_lease', 'expired', 'returning'],
  )
  assert.deepEqual(
    LEASE_SUB_FILTERS.active.map((f) => f.label),
    ['全部', '未支付', '待发货', '已发货', '租赁中', '已超期', '归还中'],
  )
  console.log(`FILTER_ACTIVE_OPTIONS_OK=${bit(true)}`)
})

test('completed sub filters: exact order and labels (含 全部/已归还/已过户)', () => {
  assert.deepEqual(
    LEASE_SUB_FILTERS.completed.map((f) => f.key),
    ['', 'completed', 'cancelled', 'returned', 'transferred'],
  )
  assert.deepEqual(
    LEASE_SUB_FILTERS.completed.map((f) => f.label),
    ['全部', '已完成', '已取消', '已归还', '已过户'],
  )
  console.log(`FILTER_COMPLETED_OPTIONS_OK=${bit(true)}`)
})

test('legacy weapp label 全部订单 is absent', () => {
  const labels = [
    ...LEASE_MAIN_TABS.map((t) => t.label),
    ...LEASE_SUB_FILTERS.active.map((f) => f.label),
    ...LEASE_SUB_FILTERS.completed.map((f) => f.label),
  ]
  assert.equal(labels.includes('全部订单'), false)
  console.log(`FILTER_LEGACY_LABEL_ABSENT=${bit(!labels.includes('全部订单'))}`)
})

test('leaseInitFilter maps legacy ?status= entries to the same main tab', () => {
  assert.deepEqual(leaseInitFilter(''), { mainTab: 'active', subFilter: '' })
  assert.deepEqual(leaseInitFilter('reserved'), { mainTab: 'active', subFilter: 'reserved' })
  assert.deepEqual(leaseInitFilter('in_lease'), { mainTab: 'active', subFilter: 'in_lease' })
  assert.deepEqual(leaseInitFilter('completed'), { mainTab: 'completed', subFilter: 'completed' })
  assert.deepEqual(leaseInitFilter('cancelled'), { mainTab: 'completed', subFilter: 'cancelled' })
  assert.deepEqual(leaseInitFilter('returned'), { mainTab: 'completed', subFilter: 'returned' })
  assert.deepEqual(leaseInitFilter('transferred'), { mainTab: 'completed', subFilter: 'transferred' })
  assert.deepEqual(leaseInitFilter('  in_lease  '), { mainTab: 'active', subFilter: 'in_lease' })
  const mapped = ['', 'reserved', 'in_lease', 'completed', 'cancelled', 'returned', 'transferred']
    .every((s) => {
      const r = leaseInitFilter(s)
      return r.subFilter === s.trim()
    })
  console.log(`FILTER_INIT_MAP_OK=${bit(mapped)}`)
})

test('filterLeaseOrders: empty sub filter groups by main tab; non-empty passes through', () => {
  const activeStatuses = ['reserved', 'paid', 'pending_shipment', 'shipped', 'in_lease', 'expired', 'returning']
  const completedStatuses = ['returned', 'completed', 'cancelled', 'transferred']
  const all = [...activeStatuses, ...completedStatuses].map((status) => ({ id: `ord-${status}`, status }))

  const active = filterLeaseOrders(all, 'active', '')
  assert.deepEqual(active.map((o) => o.status), activeStatuses)
  assert.deepEqual(LEASE_MAIN_INCLUDE.active, activeStatuses)

  const completed = filterLeaseOrders(all, 'completed', '')
  assert.deepEqual(completed.map((o) => o.status), completedStatuses)
  assert.deepEqual(LEASE_MAIN_INCLUDE.completed, completedStatuses)

  // Server already filtered by exact status -> no client-side second filter.
  assert.equal(filterLeaseOrders(all, 'active', 'in_lease'), all)
  assert.equal(filterLeaseOrders(all, 'completed', 'transferred'), all)

  // Defensive: non-array returns empty list.
  assert.deepEqual(filterLeaseOrders(null, 'active', ''), [])
  assert.deepEqual(filterLeaseOrders('oops', 'completed', ''), [])
  assert.deepEqual(filterLeaseOrders([null, { status: 'in_lease' }], 'active', '').length, 1)

  console.log(`FILTER_CLIENT_FILTER_OK=${bit(true)}`)
})
