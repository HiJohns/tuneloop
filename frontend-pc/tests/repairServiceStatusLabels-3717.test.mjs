// #3717：PC / 移动端维修服务单状态标签映射覆盖审计（node --test，无 DOM）。
// 从 backend/models 常量 + repair_service.go/repair_claim.go 引用推导后端服务单状态集合（10 项），
// 断言 PC 标签/颜色与移动端三处映射全覆盖，并输出合同 token（scripts/verify-3717.sh r1）。
import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const here = path.dirname(fileURLToPath(import.meta.url))
const repoRoot = path.join(here, '..', '..')

const read = (...parts) => fs.readFileSync(path.join(repoRoot, ...parts), 'utf8')

const pcSource = read('frontend-pc', 'src', 'pages', 'admin', 'repair', 'MerchantRepairList.jsx')
const mobileMyRepairsSource = read('frontend-mobile', 'src', 'pages', 'MyRepairs.jsx')
const mobileTechSource = read('frontend-mobile', 'src', 'components', 'TechRepairSections.jsx')
const mobileDetailSource = read('frontend-mobile', 'src', 'pages', 'RepairServiceDetail.jsx')
const modelsSource = read('backend', 'models', 'models.go')
const handlerSources = [
  read('backend', 'handlers', 'repair_service.go'),
  read('backend', 'handlers', 'repair_claim.go'),
]

const emit = (token, value) => process.stdout.write(`${token}=${value}\n`)
const bit = (v) => (v ? '1' : '0')

const EXPECTED_BACKEND_STATUSES = [
  'adjust_pending', 'cancelled', 'closed', 'done_repair', 'paid',
  'pending_payment', 'pending_quote', 'pending_repair', 'repairing', 'shipping',
]

const PC_EXISTING_LABELS = {
  pending_quote: '待报价',
  pending_payment: '待付款',
  paid: '已支付·待寄出',
  shipping: '寄送中',
  repairing: '维修中',
  adjust_pending: '加价待确认',
  done_repair: '待发回',
  closed: '已结算',
}

function parseBackendStatuses() {
  const constants = new Map()
  const constRe = /RepairReqStatus\w+\s*=\s*"([^"]+)"/g
  let m
  while ((m = constRe.exec(modelsSource))) {
    const nameMatch = m[0].match(/^(RepairReqStatus\w+)/)
    if (nameMatch) constants.set(nameMatch[1], m[1])
  }
  assert.ok(constants.size > 0, 'no RepairReqStatus constants found in models.go')
  const referenced = new Set()
  for (const content of handlerSources) {
    const refRe = /models\.(RepairReqStatus\w+)/g
    while ((m = refRe.exec(content))) {
      assert.ok(constants.has(m[1]), `unknown RepairReqStatus constant: ${m[1]}`)
      referenced.add(constants.get(m[1]))
    }
  }
  return referenced
}

function parseObject(source, name) {
  const marker = `const ${name} = {`
  const start = source.indexOf(marker)
  assert.notEqual(start, -1, `mapping ${name} not found`)
  const bodyStart = source.indexOf('{', start)
  let depth = 0
  let end = -1
  for (let i = bodyStart; i < source.length; i++) {
    if (source[i] === '{') depth++
    else if (source[i] === '}') {
      depth--
      if (depth === 0) { end = i; break }
    }
  }
  assert.notEqual(end, -1, `mapping ${name} not closed`)
  const body = source.slice(bodyStart + 1, end).replace(/\/\/[^\n]*/g, '')
  const map = new Map()
  const re = /([a-zA-Z_][a-zA-Z0-9_]*)\s*:\s*(['"])([^'"]*)\2/g
  let m
  while ((m = re.exec(body))) map.set(m[1], m[3])
  assert.ok(map.size > 0, `mapping ${name} is empty`)
  return map
}

function missingStatuses(map, statuses) {
  return [...statuses].filter((status) => !map.has(status))
}

const backendStatuses = parseBackendStatuses()
const sortedBackend = [...backendStatuses].sort()
assert.deepEqual(sortedBackend, EXPECTED_BACKEND_STATUSES, 'backend service status set drifted from expected 10')

const pcLabels = parseObject(pcSource, 'svcStatusLabels')
const pcColors = parseObject(pcSource, 'svcStatusColors')
const myRepairsLabels = parseObject(mobileMyRepairsSource, 'svcStatusLabels')
const techLabels = parseObject(mobileTechSource, 'svcStatusLabels')
const detailLabels = parseObject(mobileDetailSource, 'svcStatusLabels')

const coverage = {
  PC: missingStatuses(pcLabels, backendStatuses).length === 0
    && missingStatuses(pcColors, backendStatuses).length === 0,
  MOBILE_MYREPAIRS: missingStatuses(myRepairsLabels, backendStatuses).length === 0,
  MOBILE_TECH: missingStatuses(techLabels, backendStatuses).length === 0,
  MOBILE_DETAIL: missingStatuses(detailLabels, backendStatuses).length === 0,
}

const labelMaps = {
  PC: pcLabels,
  MOBILE_MYREPAIRS: myRepairsLabels,
  MOBILE_TECH: techLabels,
  MOBILE_DETAIL: detailLabels,
}

const cancelledLabelsOk = Object.values(labelMaps).every((map) => map.get('cancelled') === '已取消')
const pendingRepairLabelsOk = [pcLabels, myRepairsLabels, detailLabels]
  .every((map) => map.get('pending_repair') === '待维修')

const allLabelsValid = Object.values(labelMaps).every((map) =>
  [...map.values()].every((label) => typeof label === 'string' && label.trim().length > 0 && /[\u4e00-\u9fff]/.test(label)))
&& Object.entries(labelMaps).every(([name, map]) =>
  [...map.entries()].every(([key, label]) => label !== key))

const pcExistingLabelsUnchanged = Object.entries(PC_EXISTING_LABELS)
  .every(([key, label]) => pcLabels.get(key) === label)

const negativeCopy = new Map(pcLabels)
negativeCopy.delete('cancelled')
const negativePendingCopy = new Map(pcLabels)
negativePendingCopy.delete('pending_repair')
const negativeColorCopy = new Map(pcColors)
negativeColorCopy.delete('cancelled')
const negativeDetected = missingStatuses(negativeCopy, backendStatuses).includes('cancelled')
  && missingStatuses(negativePendingCopy, backendStatuses).includes('pending_repair')
  && missingStatuses(negativeColorCopy, backendStatuses).includes('cancelled')

test('backend service status set is exactly the 10 expected statuses', () => {
  assert.deepEqual(sortedBackend, EXPECTED_BACKEND_STATUSES)
})

test('PC status labels and colors cover all backend service statuses', () => {
  emit('BACKEND_STATUSES_COVERED_PC', bit(coverage.PC))
  assert.deepEqual(missingStatuses(pcLabels, backendStatuses), [])
  assert.deepEqual(missingStatuses(pcColors, backendStatuses), [])
  assert.equal(coverage.PC, true)
})

test('mobile status label maps cover all backend service statuses', () => {
  emit('BACKEND_STATUSES_COVERED_MOBILE_MYREPAIRS', bit(coverage.MOBILE_MYREPAIRS))
  emit('BACKEND_STATUSES_COVERED_MOBILE_TECH', bit(coverage.MOBILE_TECH))
  emit('BACKEND_STATUSES_COVERED_MOBILE_DETAIL', bit(coverage.MOBILE_DETAIL))
  assert.equal(coverage.MOBILE_MYREPAIRS, true)
  assert.equal(coverage.MOBILE_TECH, true)
  assert.equal(coverage.MOBILE_DETAIL, true)
  assert.deepEqual(missingStatuses(myRepairsLabels, backendStatuses), [])
  assert.deepEqual(missingStatuses(techLabels, backendStatuses), [])
  assert.deepEqual(missingStatuses(detailLabels, backendStatuses), [])
})

test('cancelled and pending_repair labels are Chinese and distinct from keys', () => {
  emit('REQUIRED_CANCELLED_LABELS', bit(cancelledLabelsOk))
  emit('REQUIRED_PENDING_REPAIR_LABELS', bit(pendingRepairLabelsOk))
  assert.equal(cancelledLabelsOk, true)
  assert.equal(pendingRepairLabelsOk, true)
  assert.equal(allLabelsValid, true)
})

test('existing PC status labels stay unchanged', () => {
  assert.equal(pcExistingLabelsUnchanged, true)
})

test('negative: missing cancelled/pending_repair or color is detected', () => {
  emit('NEGATIVE_MISSING_STATUS_DETECTED', bit(negativeDetected))
  assert.equal(negativeDetected, true)
})

test('audit completes', () => {
  emit('PC_STATUS_LABEL_AUDIT_EXIT', 0)
})
