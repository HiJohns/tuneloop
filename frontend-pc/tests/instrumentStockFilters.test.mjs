// #2577: 库存监控筛选纯函数单测（`node --test`；frontend-pc 无组件测试运行器）。
//
// 覆盖 Decision Lock 的每条裁定（D1/D3/D4/D5/D6）：
//   - URL 读取：`status` 优先 + `stock_status` 兼容读；
//   - 列表参数：sn / category_id / stock_status，显式 lost 不叠加 exclude_status；
//   - 筛选变化：回第 1 页 + 清空行选择；
//   - 词表与选项：非管理级剔除 lost/archived/sold，URL 带入的当前值保留。
import test from 'node:test'
import assert from 'node:assert/strict'

import {
  HIDDEN_STOCK_STATUSES,
  STOCK_EXPORT_FIELDS,
  PRICE_EXPORT_FIELDS,
  trimFieldsForRole,
  applyFilterPatch,
  buildStockExportParams,
  buildStockFilterQuery,
  buildStockListParams,
  readStockFilters,
  stockStatusLabel,
  stockStatusOptions,
} from '../src/utils/instrumentStockFilters.js'

const params = (query) => new URLSearchParams(query)

test('readStockFilters 空 URL → 全空筛选', () => {
  assert.deepEqual(readStockFilters(params('')), { sn: '', categoryId: '', status: '' })
  assert.deepEqual(readStockFilters(null), { sn: '', categoryId: '', status: '' })
})

test('readStockFilters 读取 sn / category_id / status', () => {
  const filters = readStockFilters(params('sn=CVZ-104&category_id=c1&status=available'))
  assert.equal(filters.sn, 'CVZ-104')
  assert.equal(filters.categoryId, 'c1')
  assert.equal(filters.status, 'available')
})

test('readStockFilters 兼容读 stock_status（乐器列表写入的别名）', () => {
  assert.equal(readStockFilters(params('stock_status=rented')).status, 'rented')
})

test('readStockFilters status 优先于 stock_status', () => {
  assert.equal(readStockFilters(params('status=available&stock_status=lost')).status, 'available')
})

test('buildStockListParams 透传分页与识别码', () => {
  const built = buildStockListParams({
    filters: { sn: 'CVZ-104', categoryId: '', status: '' },
    page: 2,
    pageSize: 20,
    isManagerLike: true,
  })
  assert.equal(built.page, 2)
  assert.equal(built.pageSize, 20)
  assert.equal(built.sn, 'CVZ-104')
  assert.equal(built.category_id, undefined)
  assert.equal(built.stock_status, undefined)
  assert.equal(built.exclude_status, undefined)
})

test('buildStockListParams 分类筛选走 category_id（服务端后代展开）', () => {
  const built = buildStockListParams({
    filters: { sn: '', categoryId: 'c1', status: '' },
    page: 1,
    pageSize: 20,
    isManagerLike: true,
  })
  assert.equal(built.category_id, 'c1')
})

test('buildStockListParams 状态筛选用 stock_status', () => {
  const built = buildStockListParams({
    filters: { status: 'available' },
    page: 1,
    pageSize: 20,
    isManagerLike: true,
  })
  assert.equal(built.stock_status, 'available')
})

test('buildStockListParams 非管理级追加 exclude_status', () => {
  const built = buildStockListParams({
    filters: { status: 'available' },
    page: 1,
    pageSize: 20,
    isManagerLike: false,
  })
  assert.equal(built.exclude_status, HIDDEN_STOCK_STATUSES.join(','))
})

test('buildStockListParams 非管理级显式 lost 时不叠加 exclude_status（D5）', () => {
  const built = buildStockListParams({
    filters: { status: 'lost' },
    page: 1,
    pageSize: 20,
    isManagerLike: false,
  })
  assert.equal(built.stock_status, 'lost')
  assert.equal(built.exclude_status, undefined)
})

test('buildStockListParams 管理级不追加 exclude_status', () => {
  const built = buildStockListParams({
    filters: { status: 'lost' },
    page: 1,
    pageSize: 20,
    isManagerLike: true,
  })
  assert.equal(built.exclude_status, undefined)
})

test('buildStockFilterQuery 写回参数名用 status 并剔除空值', () => {
  assert.deepEqual(buildStockFilterQuery({ sn: '', categoryId: '', status: 'available' }), {
    status: 'available',
  })
  assert.deepEqual(
    buildStockFilterQuery({ sn: 'CVZ-104', categoryId: 'c1', status: '' }),
    { sn: 'CVZ-104', category_id: 'c1' }
  )
  assert.deepEqual(buildStockFilterQuery({}), {})
})

test('applyFilterPatch 合并 patch 并回第 1 页、清空行选择', () => {
  const next = applyFilterPatch(
    { filters: { sn: 'old', categoryId: '', status: 'available' }, page: 3, selectedRowKeys: ['a', 'b'] },
    { sn: 'CVZ-105' }
  )
  assert.equal(next.filters.sn, 'CVZ-105')
  assert.equal(next.filters.status, 'available')
  assert.equal(next.page, 1)
  assert.deepEqual(next.selectedRowKeys, [])
})

test('applyFilterPatch 允许显式清空某一项筛选', () => {
  const next = applyFilterPatch(
    { filters: { sn: 'old', categoryId: 'c1', status: 'available' }, page: 2, selectedRowKeys: ['a'] },
    { categoryId: '' }
  )
  assert.equal(next.filters.categoryId, '')
  assert.equal(next.filters.sn, 'old')
  assert.equal(next.page, 1)
})

test('stockStatusLabel 词表（D4）与未知值原样', () => {
  assert.equal(stockStatusLabel('available'), '待租')
  assert.equal(stockStatusLabel('rented'), '在租')
  assert.equal(stockStatusLabel('maintenance'), '维修中')
  assert.equal(stockStatusLabel('reserved'), '已预订')
  assert.equal(stockStatusLabel('shipping'), '配送中')
  assert.equal(stockStatusLabel('lost'), '已丢失')
  assert.equal(stockStatusLabel('archived'), '已下架')
  assert.equal(stockStatusLabel('sold'), '已售出')
  assert.equal(stockStatusLabel('unknown-state'), 'unknown-state')
  assert.equal(stockStatusLabel(''), '')
})

const ALL_STATUSES = [
  { value: 'available' },
  { value: 'rented' },
  { value: 'maintenance' },
  { value: 'reserved' },
  { value: 'shipping' },
  { value: 'lost' },
  { value: 'archived' },
  { value: 'sold' },
]

test('stockStatusOptions 非管理级剔除 lost/archived/sold（8 → 5）', () => {
  const options = stockStatusOptions({ statuses: ALL_STATUSES, isManagerLike: false })
  assert.equal(options.length, 5)
  assert.deepEqual(
    options.map((option) => option.value),
    ['available', 'rented', 'maintenance', 'reserved', 'shipping']
  )
  assert.equal(options[0].label, '待租')
})

test('stockStatusOptions 管理级保留全部并去重', () => {
  const options = stockStatusOptions({
    statuses: [{ value: 'available' }, { value: 'lost' }, 'available', { value: 'sold' }],
    isManagerLike: true,
  })
  assert.deepEqual(options.map((option) => option.value), ['available', 'lost', 'sold'])
})

test('stockStatusOptions 保留 URL 带入但不在选项集合中的当前值', () => {
  const options = stockStatusOptions({
    statuses: [{ value: 'available' }],
    isManagerLike: true,
    current: 'lost',
  })
  assert.deepEqual(options.map((option) => option.value), ['available', 'lost'])
})

test('stockStatusOptions 当前值已存在时不重复追加', () => {
  const options = stockStatusOptions({
    statuses: [{ value: 'available' }],
    isManagerLike: true,
    current: 'available',
  })
  assert.deepEqual(options.map((option) => option.value), ['available'])
})

test('stockStatusOptions 空输入不抛错', () => {
  assert.deepEqual(stockStatusOptions(), [])
  assert.deepEqual(stockStatusOptions({ statuses: null }), [])
})

// ---------------------------------------------------------------------------
// #2578：导出参数与列表同口径（识别码 / 后代分类 / 状态 / 非管理级排除 / 字段清单）
// ---------------------------------------------------------------------------

test('buildStockExportParams 空筛选：仅字段清单 + 非管理级排除', () => {
  const exported = buildStockExportParams({ filters: { sn: '', categoryId: '', status: '' }, isManagerLike: false })
  console.log(`EXPORT_EXCLUDE_NONMGR=${exported.exclude_status}`)
  console.log(`EXPORT_FIELDS=${exported.fields}`)
  assert.equal(exported.sn, undefined)
  assert.equal(exported.category_id, undefined)
  assert.equal(exported.status, undefined)
  assert.equal(exported.exclude_status, 'lost,archived,sold')
  // #2579 Rev.5 D9/D18：常量 = 全集 7 列；员工（无 instrument:delete）裁剪掉三个价格列
  assert.equal(exported.fields, 'sn,category_name,level,status')
  assert.equal(STOCK_EXPORT_FIELDS, 'sn,category_name,level,daily_rate,deposit,overdue_daily_fee,status')
})

test('buildStockExportParams 透传 sn / category_id / status（与列表同参数名）', () => {
  const exported = buildStockExportParams({
    filters: { sn: 'CVZ-104', categoryId: 'c1', status: 'available' },
    isManagerLike: false,
  })
  console.log(`EXPORT_SN=${exported.sn}`)
  console.log(`EXPORT_CATEGORY=${exported.category_id}`)
  console.log(`EXPORT_STATUS=${exported.status}`)
  assert.equal(exported.sn, 'CVZ-104')
  assert.equal(exported.category_id, 'c1')
  assert.equal(exported.status, 'available')
  assert.equal(exported.exclude_status, 'lost,archived,sold')
})

test('buildStockExportParams 显式 lost 不叠加 exclude_status（D5 同规则）', () => {
  const nonMgr = buildStockExportParams({ filters: { status: 'lost' }, isManagerLike: false })
  const mgr = buildStockExportParams({ filters: { status: 'lost' }, isManagerLike: true })
  console.log(`EXPORT_EXCLUDE_WITH_STATUS=${nonMgr.exclude_status === undefined ? '' : nonMgr.exclude_status}`)
  console.log(`EXPORT_EXPLICIT_LOST=${nonMgr.status}`)
  assert.equal(nonMgr.status, 'lost')
  assert.equal(nonMgr.exclude_status, undefined)
  assert.equal(mgr.exclude_status, undefined)
  assert.equal(HIDDEN_STOCK_STATUSES.includes('lost'), true)
})

test('buildStockExportParams 管理级不追加排除（visible 集与列表一致）', () => {
  const exported = buildStockExportParams({ filters: { sn: 'X' }, isManagerLike: true })
  console.log(`EXPORT_EXCLUDE_MGR=${exported.exclude_status === undefined ? '' : exported.exclude_status}`)
  assert.equal(exported.exclude_status, undefined)
  assert.equal(exported.sn, 'X')
})

test('buildStockExportParams 空输入不抛错（缺省 = 无价格权限 → 裁剪）', () => {
  // D9：canSeePrice 缺省/未传 = 无权限；isManagerLike 缺省亦然。
  assert.equal(buildStockExportParams().fields, 'sn,category_name,level,status')
  assert.equal(buildStockExportParams({}).fields, 'sn,category_name,level,status')
  assert.equal(buildStockExportParams(null).fields, 'sn,category_name,level,status')
})

test('trimFieldsForRole 按价格可见性裁剪（#2579 D9）', () => {
  const staff = trimFieldsForRole(STOCK_EXPORT_FIELDS, false)
  const admin = trimFieldsForRole(STOCK_EXPORT_FIELDS, true)
  const dflt = trimFieldsForRole(STOCK_EXPORT_FIELDS)
  const stockCount = STOCK_EXPORT_FIELDS.split(',').length
  const staffCount = staff.split(',').length
  const adminCount = admin.split(',').length
  console.log(`STOCK_EXPORT_FIELDS_COUNT=${stockCount}`)
  console.log(`STAFF_FIELDS_COUNT=${staffCount}`)
  console.log(`ADMIN_FIELDS_COUNT=${adminCount}`)
  console.log(`PRICE_FIELDS=${PRICE_EXPORT_FIELDS.join(',')}`)
  assert.equal(stockCount, 7)
  assert.equal(staffCount, 4)
  assert.equal(adminCount, 7)
  assert.equal(staff, 'sn,category_name,level,status')
  assert.equal(dflt, staff, 'canSeePrice 缺省必须等同无权限')
  PRICE_EXPORT_FIELDS.forEach((f) => assert.equal(staff.includes(f), false, `${f} 不得出现在员工导出列`))
})
