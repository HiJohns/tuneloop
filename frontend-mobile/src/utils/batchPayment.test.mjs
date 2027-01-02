import test from 'node:test'
import assert from 'node:assert/strict'

import {
  parseOrderIds,
  resolveBatchOrderRow,
  resolveBatchPayAction,
  summarizeBatchOrders,
} from './batchPayment.mjs'
import { resolveOrdersPostOrderRoute } from './creditFlow.mjs'

// #3833 R1: 批量支付汇总页纯逻辑（4 件混合押金/混合评测态/合计/缺参负例）。
test('#3833 parseOrderIds：去空、去重、保持顺序，缺参/脏值负例', () => {
  assert.deepEqual(parseOrderIds('o1,o2,o3,o4'), ['o1', 'o2', 'o3', 'o4'])
  assert.deepEqual(parseOrderIds(' o1 , o1 ,, o2 '), ['o1', 'o2'])
  assert.deepEqual(parseOrderIds(['o1', '', 'o2', 'o1']), ['o1', 'o2'])
  assert.deepEqual(parseOrderIds(''), [])
  assert.deepEqual(parseOrderIds(undefined), [])
  assert.deepEqual(parseOrderIds(null), [])
})

test('#3833 4 单混合押金与混合评测态：合计 2196000 分，2 支付 + 2 评测', () => {
  const out = (line) => process.stdout.write(`${line}\n`)
  const details = [
    { id: 'o1', order_no: 'YL-002', instrument_name: 'CV-08', status: 'reserved', payable_amount: 3000, requires_assessment: false, credit_state: '' },
    { id: 'o2', order_no: 'YL-003', instrument_name: 'CV-L65', status: 'reserved', payable_amount: 627000, requires_assessment: true, credit_state: 'pending' },
    { id: 'o3', order_no: 'YL-004', instrument_name: 'CV-L17', status: 'reserved', payable_amount: 939000, requires_assessment: true, credit_state: 'approved' },
    { id: 'o4', order_no: 'YL-005', instrument_name: 'CV-L92', status: 'reserved', payable_amount: 627000, requires_assessment: true, credit_state: '' },
  ]
  const rows = details.map((detail) => resolveBatchOrderRow({ id: detail.id, detail, assessmentEnabled: true }))
  const summary = summarizeBatchOrders(rows)

  assert.equal(rows.length, 4)
  assert.equal(rows[0].action, 'pay')
  assert.equal(rows[1].action, 'assess')
  assert.equal(rows[2].action, 'pay')
  assert.equal(rows[3].action, 'assess')
  assert.equal(summary.totalCents, 2196000)
  assert.equal(summary.pendingCents, 2196000)
  assert.equal(summary.payCount, 2)
  assert.equal(summary.assessCount, 2)
  assert.equal(summary.allSettled, false)

  out(`BATCH_TOTAL_CENTS=${summary.totalCents}`)
  out(`BATCH_PAY_ACTION_COUNT=${summary.payCount}`)
  out(`BATCH_ASSESS_ACTION_COUNT=${summary.assessCount}`)

  // 已支付/已取消/加载失败行无支付动作；能力位关闭时 reserved 直接去支付。
  const paid = resolveBatchOrderRow({ id: 'p1', detail: { status: 'paid', payable_amount: 1000 }, assessmentEnabled: true })
  assert.equal(paid.action, 'none')
  assert.equal(paid.statusKind, 'paid')
  const cancelled = resolveBatchOrderRow({ id: 'c1', detail: { status: 'cancelled', payable_amount: 0 }, assessmentEnabled: true })
  assert.equal(cancelled.action, 'none')
  assert.equal(cancelled.statusKind, 'cancelled')
  const errored = resolveBatchOrderRow({ id: 'e1', error: 'network', assessmentEnabled: true })
  assert.equal(errored.action, 'none')
  assert.equal(errored.statusKind, 'error')
  const disabled = resolveBatchOrderRow({
    id: 'o2',
    detail: { status: 'reserved', payable_amount: 627000, requires_assessment: true, credit_state: 'pending' },
    assessmentEnabled: false,
  })
  assert.equal(disabled.action, 'pay')

  const settled = summarizeBatchOrders([
    paid,
    resolveBatchOrderRow({ id: 'p2', detail: { status: 'paid', payable_amount: 2000 }, assessmentEnabled: true }),
  ])
  assert.equal(settled.allSettled, true)
  assert.equal(settled.paidCount, 2)
})

// #3880 R1: 一键合并支付判定纯逻辑（4 件混合押金 + 阻塞/负例 + 旧路由回归）。
test('#3880 resolveBatchPayAction：4 单全 pay → combine，金额=待支付合计 2196000 分', () => {
  const out = (line) => process.stdout.write(`${line}\n`)
  const details = [
    { id: 'o1', order_no: 'YL-002', instrument_name: 'CV-08', status: 'reserved', payable_amount: 3000, requires_assessment: false, credit_state: '' },
    { id: 'o2', order_no: 'YL-003', instrument_name: 'CV-L65', status: 'reserved', payable_amount: 627000, requires_assessment: false, credit_state: '' },
    { id: 'o3', order_no: 'YL-004', instrument_name: 'CV-L17', status: 'reserved', payable_amount: 939000, requires_assessment: false, credit_state: '' },
    { id: 'o4', order_no: 'YL-005', instrument_name: 'CV-L92', status: 'reserved', payable_amount: 627000, requires_assessment: false, credit_state: '' },
  ]
  const rows = details.map((detail) => resolveBatchOrderRow({ id: detail.id, detail, assessmentEnabled: true }))
  const summary = summarizeBatchOrders(rows)
  const action = resolveBatchPayAction(rows)

  assert.equal(action.kind, 'combine')
  assert.deepEqual(action.orderIds, ['o1', 'o2', 'o3', 'o4'])
  assert.equal(action.count, 4)
  assert.equal(action.amountCents, 2196000)
  assert.equal(action.amountCents, summary.pendingCents)
  assert.equal(action.message, '')

  out(`BATCH_COMBINE_KIND_OK=${action.kind === 'combine' ? 1 : 0}`)
  out(`BATCH_COMBINE_IDS=${action.orderIds.length}`)
  out(`BATCH_COMBINE_AMOUNT_CENTS=${action.amountCents}`)
})

test('#3880 resolveBatchPayAction：混合评测/11 单/单笔/error 行阻塞', () => {
  const out = (line) => process.stdout.write(`${line}\n`)
  const detail = (id, amount, extra = {}) => ({
    id, order_no: `YL-${id}`, instrument_name: id, status: 'reserved',
    payable_amount: amount, requires_assessment: false, credit_state: '', ...extra,
  })
  const rowsFrom = (details, assessmentEnabled = true) => details.map((d) => resolveBatchOrderRow({ id: d.id, detail: d, assessmentEnabled }))

  const mixed = rowsFrom([
    detail('o1', 3000),
    detail('o2', 627000, { requires_assessment: true, credit_state: 'pending' }),
    detail('o3', 939000, { requires_assessment: true, credit_state: 'approved' }),
    detail('o4', 627000, { requires_assessment: true, credit_state: '' }),
  ])
  const blockedAssess = resolveBatchPayAction(mixed)
  assert.equal(blockedAssess.kind, 'blocked_assess')
  assert.equal(blockedAssess.orderIds.length, 0)
  assert.match(blockedAssess.message, /请先完成 2 单信用评测/)

  const eleven = resolveBatchPayAction(rowsFrom(Array.from({ length: 11 }, (_, i) => detail(`p${i}`, 1000))))
  assert.equal(eleven.kind, 'too_many')
  assert.match(eleven.message, /单次合并支付最多支持 10 笔订单，请逐单支付/)

  const single = resolveBatchPayAction(rowsFrom([detail('s1', 3000)]))
  assert.equal(single.kind, 'single')
  assert.equal(single.count, 1)

  const errorRows = [
    ...rowsFrom([detail('e1', 3000)]),
    resolveBatchOrderRow({ id: 'e2', error: 'network', assessmentEnabled: true }),
  ]
  const errorBlock = resolveBatchPayAction(errorRows)
  assert.equal(errorBlock.kind, 'blocked_error')
  assert.equal(resolveBatchPayAction([]).kind, 'none')

  out(`BATCH_COMBINE_BLOCKED_ASSESS=${blockedAssess.kind === 'blocked_assess' && /请先完成 2 单信用评测/.test(blockedAssess.message) ? 1 : 0}`)
  out(`BATCH_COMBINE_TOO_MANY=${eleven.kind === 'too_many' ? 1 : 0}`)
  out(`BATCH_COMBINE_SINGLE=${single.kind === 'single' ? 1 : 0}`)
  out(`BATCH_COMBINE_ERROR_BLOCK=${errorBlock.kind === 'blocked_error' ? 1 : 0}`)

  // 旧 #3833 路由判定不回归。
  const legacy = resolveOrdersPostOrderRoute({
    orders: [
      { order_id: 'o1', requires_assessment: false },
      { order_id: 'o2', requires_assessment: false },
    ],
  })
  const routeUnchanged = legacy.kind === 'batch' && legacy.path === '/batch-payment?order_ids=o1,o2'
  assert.equal(routeUnchanged, true)
  out(`BATCH_COMBINE_ROUTE_UNCHANGED=${routeUnchanged ? 1 : 0}`)
})
