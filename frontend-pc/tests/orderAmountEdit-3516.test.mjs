// #3516 R4: PC 订单详情「修改金额」接线守卫（node --test，源码结构断言 + 运行时权限位 + 变异负例）。
//
// frontend-pc 无 jsdom/vitest（#3516 Decision Lock D-11 static exemption）；
// 断言源码接线：reserved + 权限位可见条件、Modal 3 字段、日志 detail 逐项渲染，
// 并直接执行 checkPermission 验证 bit 32 位运算（不能落在 bit 0）。
// 输出 `#3516 PC_*` token 供 scripts/verify-3516.sh r4 机器断言。
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'
import { checkPermission, ORDER_AMOUNT_EDIT_PERMISSION } from '../src/config/menuPermissions.js'

const here = dirname(fileURLToPath(import.meta.url))
const src = (rel) => readFileSync(join(here, '..', rel), 'utf8')
const PAGE = 'src/pages/OrderDetail.jsx'
const PERMS = 'src/config/menuPermissions.js'
const bit = (v) => (v ? '1' : '0')

const evaluate = (page, perms) => ({
  reservedOnly:
    /order\.status === 'reserved'\s*&&\s*canEditOrderAmount\(\)/.test(page) &&
    /canEditAmount\s*&&\s*\(\s*<Button[^>]*onClick=\{openEditModal\}[^>]*>修改金额<\/Button>/.test(page),
  permCode:
    /const ORDER_AMOUNT_EDIT_PERMISSION = \{ cusPermCodes: \['order:amount_edit'\] \}/.test(perms) &&
    /import \{[^}]*ORDER_AMOUNT_EDIT_PERMISSION[^}]*\} from '\.\.\/config\/menuPermissions'/.test(page) &&
    /checkPermission\(ORDER_AMOUNT_EDIT_PERMISSION,\s*sysPerm,\s*cusPerm,\s*cusPermMapping,\s*userInfo\)/.test(page),
  modalFields: new Set([...page.matchAll(/value=\{editForm\.(rent|deposit|shipping)\}/g)].map((m) => m[1])).size,
  logDetailRender:
    /detail\.items/.test(page) &&
    /item\.before_cents/.test(page) &&
    /item\.after_cents/.test(page) &&
    /renderLogDetail\(log\.detail\)/.test(page) &&
    /log\.event_label \|\| log\.event/.test(page) &&
    !/log\.event\s*===\s*'amount_edited'/.test(page),
})

const runtimePermissionOK = () => {
  const mapping = { 'order:amount_edit': 32 }
  return checkPermission(ORDER_AMOUNT_EDIT_PERMISSION, 0, 1, mapping, {}) === false &&
    checkPermission(ORDER_AMOUNT_EDIT_PERMISSION, 0, 4294967297, mapping, {}) === true &&
    checkPermission(ORDER_AMOUNT_EDIT_PERMISSION, 0, 4294967296, mapping, {}) === true &&
    checkPermission(ORDER_AMOUNT_EDIT_PERMISSION, 0, 2147483648, mapping, {}) === false
}

test('R4 PC 修改金额接线：reserved + 权限位可见，Modal 3 字段，日志逐项 detail 渲染', () => {
  const page = src(PAGE)
  const perms = src(PERMS)
  const got = evaluate(page, perms)
  const runtimePerm = runtimePermissionOK()

  console.log(`#3516 PC_RESERVED_ONLY=${bit(got.reservedOnly)}`)
  console.log(`#3516 PC_PERM_CODE=${bit(got.permCode && runtimePerm)}`)
  console.log(`#3516 PC_MODAL_FIELDS=${got.modalFields}`)
  console.log(`#3516 PC_LOG_DETAIL_RENDER=${bit(got.logDetailRender)}`)

  assert.equal(got.reservedOnly, true, '按钮必须仅在 order.status === reserved 且 canEditOrderAmount() 为真时渲染')
  assert.equal(got.permCode, true, '权限常量与 checkPermission 必须共用 ORDER_AMOUNT_EDIT_PERMISSION(order:amount_edit)')
  assert.equal(runtimePerm, true, 'checkPermission 必须按真实 bit 32 判定（bit0-only→false、bit0+bit32→true、bit32-only→true）')
  assert.equal(got.modalFields, 3, 'Modal 必须有租金/押金/物流费 3 个金额输入框')
  assert.equal(got.logDetailRender, true, '日志时间线必须渲染 detail.items 的 before/after，且只消费后端 event_label')
})

test('R4 注入负例：去掉 reserved 条件 / 去掉权限判定 / 删 detail 渲染 / 本地复制事件文案 → 检测器判红', () => {
  const page = src(PAGE)
  const perms = src(PERMS)

  const noReserved = page.replace(
    "order.status === 'reserved' && canEditOrderAmount()",
    'canEditOrderAmount()',
  )
  const noPerm = page.replace(
    'return checkPermission(ORDER_AMOUNT_EDIT_PERMISSION, sysPerm, cusPerm, cusPermMapping, userInfo)',
    'return true',
  )
  const noDetail = page
    .replace(/detail\.items/g, 'detail.entries')
    .replace(/\{renderLogDetail\(log\.detail\)\}/, '')
  const localLabel = page.replace(
    '{log.event_label || log.event}',
    "{log.event === 'amount_edited' ? '修改订单金额' : (log.event_label || log.event)}",
  )

  const redReserved = !evaluate(noReserved, perms).reservedOnly
  const redPerm = !evaluate(noPerm, perms).permCode
  const redDetail = !evaluate(noDetail, perms).logDetailRender
  const redLocalLabel = !evaluate(localLabel, perms).logDetailRender
  const red = redReserved && redPerm && redDetail && redLocalLabel

  console.log(`#3516 PC_NEGATIVE_RED=${bit(red)}`)
  assert.equal(redReserved, true, '去掉 reserved 条件必须判红')
  assert.equal(redPerm, true, '去掉权限判定必须判红')
  assert.equal(redDetail, true, '删 detail 渲染必须判红')
  assert.equal(redLocalLabel, true, 'PC 本地复制 amount_edited 文案（破坏 event_label 单一来源）必须判红')
  console.log('#3516 PC_OK=1')
})
