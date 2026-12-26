// #3515 R2: PC order detail wiring assertions (source structure + mutation negatives).
// frontend-pc has no jsdom/vitest stack; UI row uses static source assertions
// (Architect exemption D-6, same precedent as #3428).
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'

const here = dirname(fileURLToPath(import.meta.url))
const src = (rel) => readFileSync(join(here, '..', rel), 'utf8')

const APP = 'src/App.jsx'
const DETAIL = 'src/pages/OrderDetail.jsx'
const LIST = 'src/pages/OrderManagement.jsx'
const STATUS = 'src/utils/orderStatus.js'

const bit = (v) => (v ? '1' : '0')

const evaluateRoute = (app) => (
  /import OrderDetail from '\.\/pages\/OrderDetail'/.test(app) &&
  /<Route path="\/orders\/:id" element=\{<ProtectedRoute requiredPermission=\{\{ cusPermCodes: \['order:read'\] \}\}><OrderDetail \/><\/ProtectedRoute>\} \/>/.test(app)
)

const countStatusKeys = (statusCode) => {
  const block = statusCode.match(/export const PC_ORDER_STATUS_MAP = \{([\s\S]*?)\n\}/)
  if (!block) return 0
  return (block[1].match(/^\s+[a-z_]+:\s*\{/gm) || []).length
}

// #3746 flip: fee_detail display moved from net_block to account readers.
const evaluateFeeBlocks = (detail) => {
  const blocks = ['paid_block', 'payable_block']
  const direct = blocks.filter((b) => new RegExp(`fee_detail\\.${b}`).test(detail)).length
  const accounts = /readPaidComposition\(/.test(detail) &&
    /readSplitAccounts\(/.test(detail) &&
    !/fee_detail\.net_block/.test(detail)
  return direct + (accounts ? 1 : 0)
}

const evaluateLogFetch = (detail) => (
  /\/orders\/\$\{orderId\}\/logs/.test(detail) &&
  /const pageSize = 100/.test(detail) &&
  /collected\.length >= total/.test(detail)
)

const evaluateLogDetail = (detail) => (
  /renderLogDetail\(log\.detail\)/.test(detail) &&
  /detail\.items/.test(detail) &&
  /reason_text/.test(detail) &&
  /total_before_cents/.test(detail)
)

const evaluateEventLabelSource = (detail, list, status) => {
  const all = `${detail}\n${list}\n${status}`
  return /log\.event_label \|\| log\.event/.test(detail) && !/EVENT_LABELS/.test(all)
}

const evaluateListEntry = (list) => (
  /navigate\(`\/orders\/\$\{id\}`\)/.test(list) &&
  /onRow=\{/.test(list) &&
  /replaceState/.test(list) &&
  /new URLSearchParams\(window\.location\.search\)\.get\('sn'\)/.test(list) &&
  /new URLSearchParams\(window\.location\.search\)\.get\('page'\)/.test(list)
)

const evaluateAgreementCard = (detail) => (
  /\/orders\/\$\{id\}\/agreement/.test(detail) &&
  /agreement\.required/.test(detail) &&
  /agreement\.status === 'rejected'/.test(detail) &&
  /reject_reason/.test(detail) &&
  !/agreement\/review/.test(detail) &&
  !/agreement\/signed/.test(detail)
)

const evaluateInstrumentInfo = (detail) => (
  /\/public\/instruments\/\$\{order\.instrument_id\}/.test(detail) &&
  /order\.instrument_sn/.test(detail) &&
  /category_name/.test(detail)
)

// #3746 flip: allow only the #3516 sanctioned amount-edit PUT.
const evaluateReadOnly = (detail) => {
  const stripped = detail.replace("api.put('/orders/' + order.id + '/amounts', body)", '')
  return !/api\.(post|put|delete)\s*\(/.test(stripped) &&
    !/method:\s*['"](POST|PUT|DELETE|PATCH)['"]/.test(stripped)
}

const evaluateNoAmountRecompute = (detail) => {
  if (/\breduce\s*\(/.test(detail)) return false
  if (/\bdailyRate\b/.test(detail)) return false
  const amountLine = /(fee_detail|paid_block|payable_block|net_block|formatCents|overdue_fee|payable_shortfall|discounted_due|actual_rent|points_account|cash_account|payable_account)/
  const arithOp = /[A-Za-z0-9_)\]]\s*[*\/]\s*[A-Za-z0-9_(]|[A-Za-z0-9_)\]]\s*\+\s*[A-Za-z0-9_(]|[A-Za-z0-9_)\]]\s*-\s*[A-Za-z0-9_(]/
  const lines = detail.split('\n')
  for (const rawLine of lines) {
    // Strip JSX tags, comments and string literals before looking for arithmetic.
    const line = rawLine
      .replace(/<[^>]*>/g, '')
      .replace(/\/\/.*$/, '')
      .replace(/'[^']*'/g, "''")
      .replace(/"[^"]*"/g, '""')
    if (amountLine.test(line) && arithOp.test(line)) return false
  }
  return true
}

test('R2 PC order detail wiring tokens', () => {
  const app = src(APP)
  const detail = src(DETAIL)
  const list = src(LIST)
  const status = src(STATUS)

  const route = evaluateRoute(app)
  const statusCount = countStatusKeys(status)
  const nextStepCount = (status.match(/export const PC_ORDER_NEXT_STEP_MAP = \{([\s\S]*?)\n\}/)?.[1]
    .match(/^\s+[a-z_]+:/gm) || []).length
  const feeBlocks = evaluateFeeBlocks(detail)
  const logFetch = evaluateLogFetch(detail)
  const logDetail = evaluateLogDetail(detail)
  const eventLabel = evaluateEventLabelSource(detail, list, status)
  const listEntry = evaluateListEntry(list)
  const agreementCard = evaluateAgreementCard(detail)
  const instrumentInfo = evaluateInstrumentInfo(detail)
  const readOnly = evaluateReadOnly(detail)
  const noRecompute = evaluateNoAmountRecompute(detail)

  const tokens = {
    PC_ROUTE_ORDER_DETAIL: bit(route),
    PC_STATUS_COUNT: statusCount,
    PC_FEE_BLOCKS: feeBlocks,
    PC_LOG_FETCH: bit(logFetch),
    PC_LOG_DETAIL_RENDER: bit(logDetail),
    PC_EVENT_LABEL_SOURCE: bit(eventLabel),
    PC_LIST_ENTRY: bit(listEntry),
    PC_AGREEMENT_CARD: bit(agreementCard),
    PC_INSTRUMENT_INFO: bit(instrumentInfo),
    PC_READONLY: bit(readOnly),
    PC_NO_AMOUNT_RECOMPUTE: bit(noRecompute),
  }
  for (const [k, v] of Object.entries(tokens)) console.log(`#3515 ${k}=${v}`)

  assert.equal(route, true, 'App.jsx must register /orders/:id with order:read')
  assert.equal(statusCount, 15, 'PC status map must cover all 15 statuses')
  assert.equal(nextStepCount, 15, 'PC next-step map must cover all 15 statuses')
  assert.equal(feeBlocks, 3, 'OrderDetail must render fee_detail 3 blocks')
  assert.equal(logFetch, true, 'OrderDetail must fetch all logs via /logs pageSize=100')
  assert.equal(logDetail, true, 'OrderDetail must render structured log.detail')
  assert.equal(eventLabel, true, 'PC must consume event_label and not define EVENT_LABELS')
  assert.equal(listEntry, true, 'OrderManagement must link to /orders/:id and sync query')
  assert.equal(agreementCard, true, 'OrderDetail must render read-only agreement card')
  assert.equal(instrumentInfo, true, 'OrderDetail must fetch public instrument with fallbacks')
  assert.equal(readOnly, true, 'OrderDetail must be read-only (no mutation API)')
  assert.equal(noRecompute, true, 'OrderDetail must not perform amount arithmetic')
})

test('R2 mutation negatives (8 injected defects must turn detectors red)', () => {
  const app = src(APP)
  const detail = src(DETAIL)
  const list = src(LIST)
  const status = src(STATUS)

  // 1. remove route line
  const noRoute = app.replace(/\n\s*<Route path="\/orders\/:id"[\s\S]*?\/> \{\/\* #3515 PC 订单详情 \*\/\}/, '')
  const redRoute = !evaluateRoute(noRoute)

  // 2. remove one status key
  const noStatus = status.replace(/  paid: \{ color: 'blue', text: '待发货' \},\n/, '')
  const redStatus = countStatusKeys(noStatus) === 14

  // 3. inject amount recompute (*2)
  const badMath = detail.replace(
    '¥{formatCents(order.fee_detail.paid_block && order.fee_detail.paid_block.subtotal)}',
    '¥{formatCents(Number(order.fee_detail.paid_block && order.fee_detail.paid_block.subtotal) * 2)}',
  )
  const redMath = badMath !== detail && !evaluateNoAmountRecompute(badMath)

  // 4. drop structured detail render
  const noDetail = detail.replace('{renderLogDetail(log.detail)}', '')
  const redDetail = noDetail !== detail && !evaluateLogDetail(noDetail)

  // 5. inject local EVENT_LABELS
  const localLabels = `${detail}\nconst EVENT_LABELS = { created: '下单' }\n`
  const redEvent = !evaluateEventLabelSource(localLabels, src(LIST), status)

  // 6. inject a PUT mutation call
  const writeCall = `${detail}\napi.put('/orders/x', {})\n`
  const redReadOnly = !evaluateReadOnly(writeCall)

  // 7. drop sn URL backfill
  const noSnRestore = list.replace(
    /const \[snSearch, setSnSearch\] = useState\(\(\) => new URLSearchParams\(window\.location\.search\)\.get\('sn'\) \|\| ''\)/,
    "const [snSearch, setSnSearch] = useState('')",
  )
  const redSnRestore = noSnRestore !== list && !evaluateListEntry(noSnRestore)

  // 8. drop page URL backfill
  const noPageRestore = list.replace(
    /const \[page, setPage\] = useState\(\(\) => \{[\s\S]*?\}\)\n/,
    'const [page, setPage] = useState(1)\n',
  )
  const redPageRestore = noPageRestore !== list && !evaluateListEntry(noPageRestore)

  const allRed = redRoute && redStatus && redMath && redDetail && redEvent && redReadOnly && redSnRestore && redPageRestore
  console.log(`#3515 PC_MUTATION_RED=${bit(allRed)}`)
  assert.equal(redRoute, true, 'route deletion must be red')
  assert.equal(redStatus, true, 'status deletion must be red')
  assert.equal(redMath, true, 'amount recompute must be red')
  assert.equal(redDetail, true, 'detail render deletion must be red')
  assert.equal(redEvent, true, 'local EVENT_LABELS injection must be red')
  assert.equal(redReadOnly, true, 'PUT write call injection must be red')
  assert.equal(redSnRestore, true, 'sn URL restore deletion must be red')
  assert.equal(redPageRestore, true, 'page URL restore deletion must be red')
  assert.equal(allRed, true, 'all 8 mutations must be detected')
})
