// #3758: PC order management/detail business order number display wiring.
// frontend-pc has no jsdom/vitest stack; R2 real DOM rendering covers UI behavior,
// while this test locks source wiring (order_no priority + UUID fallback) and
// proves the assertions catch mutated source.
import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { dirname, join } from 'node:path'

const here = dirname(fileURLToPath(import.meta.url))
const src = (rel) => readFileSync(join(here, '..', rel), 'utf8')
const out = (line) => console.log(line)

const LIST = 'src/pages/OrderManagement.jsx'
const DETAIL = 'src/pages/OrderDetail.jsx'

const evaluateList = (list) => (
  /r\.order_no \|\| \(id \? id\.slice\(0, 8\) \+ '\.\.\.' : '-'\)/.test(list) &&
  /navigate\(`\/orders\/\$\{id\}`\)/.test(list)
)

const evaluateDetail = (detail) => (
  /title=\{`订单详情 \$\{order\.order_no \|\| order\.id \|\| id\}`\}/.test(detail) &&
  /<Descriptions\.Item label="订单号">\{order\.order_no \|\| order\.id \|\| id\}<\/Descriptions\.Item>/.test(detail)
)

test('R3 PC order number fallback wiring tokens', () => {
  const list = src(LIST)
  const detail = src(DETAIL)

  const listOk = evaluateList(list)
  assert.equal(listOk, true, 'OrderManagement must prefer r.order_no and fall back to id.slice(0, 8) + ...')
  out('LIST_ORDER_NO_FALLBACK_OK=1')

  const detailOk = evaluateDetail(detail)
  assert.equal(detailOk, true, 'OrderDetail title and 订单号 field must prefer order.order_no with UUID fallback')
  out('DETAIL_ORDER_NO_FALLBACK_OK=1')

  // Mutation negatives: removing order_no priority must make the assertions red.
  const mutatedList = list.replace('r.order_no || ', '')
  assert.equal(evaluateList(mutatedList), false, 'list mutation dropping r.order_no must be caught')

  const mutatedTitle = detail.replace('title={`订单详情 ${order.order_no || order.id || id}`}', 'title={`订单详情 ${order.id || id}`}')
  assert.equal(evaluateDetail(mutatedTitle), false, 'detail title mutation dropping order.order_no must be caught')

  const mutatedField = detail.replace(
    '<Descriptions.Item label="订单号">{order.order_no || order.id || id}</Descriptions.Item>',
    '<Descriptions.Item label="订单号">{order.id || id}</Descriptions.Item>',
  )
  assert.equal(evaluateDetail(mutatedField), false, 'detail 订单号 field mutation dropping order.order_no must be caught')
  out('NEGATIVE_MUTATION_CAUGHT=1')

  out('PC_WIRING_TEST_EXIT=0')
})
