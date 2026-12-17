// #3516 R4: PC 订单详情「修改金额」接线守卫（node --test，源码结构断言 + 变异负例）。
//
// frontend-pc 无 jsdom/vitest（#3516 Decision Lock D-11 static exemption）；
// 断言源码接线：reserved + 权限位可见条件、Modal 3 字段、日志 detail 逐项渲染。
// 输出 `#3516 PC_*` token 供 scripts/verify-3516.sh r4 机器断言。
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'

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
    /log\.event === 'amount_edited' \? '修改订单金额'/.test(page),
})

test('R4 PC 修改金额接线：reserved + 权限位可见，Modal 3 字段，日志逐项 detail 渲染', () => {
  const page = src(PAGE)
  const perms = src(PERMS)
  const got = evaluate(page, perms)

  console.log(`#3516 PC_RESERVED_ONLY=${bit(got.reservedOnly)}`)
  console.log(`#3516 PC_PERM_CODE=${bit(got.permCode)}`)
  console.log(`#3516 PC_MODAL_FIELDS=${got.modalFields}`)
  console.log(`#3516 PC_LOG_DETAIL_RENDER=${bit(got.logDetailRender)}`)

  assert.equal(got.reservedOnly, true, '按钮必须仅在 order.status === reserved 且 canEditOrderAmount() 为真时渲染')
  assert.equal(got.permCode, true, '权限常量与 checkPermission 必须共用 ORDER_AMOUNT_EDIT_PERMISSION(order:amount_edit)')
  assert.equal(got.modalFields, 3, 'Modal 必须有租金/押金/物流费 3 个金额输入框')
  assert.equal(got.logDetailRender, true, '日志时间线必须渲染 detail.items 的 before/after 与金额变更事件文案')
})

test('R4 注入负例：去掉 reserved 条件 / 去掉权限判定 / 删 detail 渲染 → 检测器判红', () => {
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

  const redReserved = !evaluate(noReserved, perms).reservedOnly
  const redPerm = !evaluate(noPerm, perms).permCode
  const redDetail = !evaluate(noDetail, perms).logDetailRender
  const red = redReserved && redPerm && redDetail

  console.log(`#3516 PC_NEGATIVE_RED=${bit(red)}`)
  assert.equal(redReserved, true, '去掉 reserved 条件必须判红')
  assert.equal(redPerm, true, '去掉权限判定必须判红')
  assert.equal(redDetail, true, '删 detail 渲染必须判红')
  console.log('#3516 PC_OK=1')
})
