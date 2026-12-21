// #3680：PC / 移动端维修服务时间线标签映射覆盖审计（node --test，无 DOM）。
// 扫描后端 appendRepairServiceTimeline* 实际写入的 record_type，断言两端映射全覆盖；
// 输出合同 token（scripts/verify-3680.sh r1）：
//   PC_LABEL_AUDIT_EXIT=0 BACKEND_TYPES_COVERED_PC=1 BACKEND_TYPES_COVERED_MOBILE=1
//   REQUIRED_FIVE_LABELS_PC=1 NEGATIVE_MISSING_LABEL_DETECTED=1
import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const here = path.dirname(fileURLToPath(import.meta.url))
const repoRoot = path.join(here, '..', '..')
const pcSource = fs.readFileSync(
  path.join(repoRoot, 'frontend-pc', 'src', 'pages', 'admin', 'repair', 'MerchantRepairList.jsx'),
  'utf8',
)
const mobileSource = fs.readFileSync(
  path.join(repoRoot, 'frontend-mobile', 'src', 'pages', 'RepairServiceDetail.jsx'),
  'utf8',
)
const backendFiles = [
  path.join(repoRoot, 'backend', 'handlers', 'repair_service.go'),
  path.join(repoRoot, 'backend', 'handlers', 'wechatpay_callback.go'),
].map((file) => fs.readFileSync(file, 'utf8'))

const emit = (token, value) => process.stdout.write(`${token}=${value}\n`)
const bit = (v) => (v ? '1' : '0')

function parseLabelObject(source, name) {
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

function extractBackendTypes(files) {
  const types = new Set()
  for (const content of files) {
    const callRe = /appendRepairServiceTimeline(?:WithPhotos)?\s*\(/g
    let m
    while ((m = callRe.exec(content))) {
      let i = m.index + m[0].length
      let depth = 1
      let inString = null
      let argStart = i
      const args = []
      for (; i < content.length && depth > 0; i++) {
        const ch = content[i]
        if (inString) {
          if (ch === '\\') { i++; continue }
          if (ch === inString) inString = null
          continue
        }
        if (ch === '"' || ch === "'" || ch === '`') { inString = ch; continue }
        if (ch === '(' || ch === '{' || ch === '[') depth++
        else if (ch === ')' || ch === '}' || ch === ']') {
          depth--
          if (depth === 0) {
            args.push(content.slice(argStart, i))
            break
          }
        } else if (ch === ',' && depth === 1) {
          args.push(content.slice(argStart, i))
          argStart = i + 1
        }
      }
      if (args.length >= 4) {
        const lit = args[3].trim().match(/^"([a-z_]+)"$/)
        if (lit) types.add(lit[1])
      }
    }
    const assignRe = /timelineType\s*:?=\s*"([a-z_]+)"/g
    while ((m = assignRe.exec(content))) types.add(m[1])
  }
  return types
}

function missingRecordTypes(map, types) {
  return [...types].filter((t) => !map.has(t))
}

const pcLabels = parseLabelObject(pcSource, 'svcTimelineLabels')
const mobileLabels = parseLabelObject(mobileSource, 'timelineLabels')
const backendTypes = extractBackendTypes(backendFiles)

const EXPECTED_BACKEND_TYPES = [
  'created', 'technician_selected', 'reassigned', 'quoted', 'quote_accepted',
  'quote_declined', 'paid', 'shipped', 'received_by_staff', 'received_by_tech',
  'repair_started', 'leg_fee', 'adjust_requested', 'adjust_accepted',
  'adjust_declined', 'adjust_paid', 'repair_completed', 'shortfall_paid',
  'settled', 'reviewed',
]

const REQUIRED_FIVE_PC = {
  received_by_tech: '维修师收货',
  received_by_staff: '网点代收货',
  repair_started: '开始维修',
  quote_declined: '拒绝报价',
  payment_timeout: '支付超时关闭',
}

const missingPc = missingRecordTypes(pcLabels, backendTypes)
const missingMobile = missingRecordTypes(mobileLabels, backendTypes)
const coveredPc = backendTypes.size >= 20 && missingPc.length === 0
const coveredMobile = backendTypes.size >= 20 && missingMobile.length === 0
const requiredFiveOk = Object.entries(REQUIRED_FIVE_PC)
  .every(([key, label]) => pcLabels.get(key) === label)
const chineseRe = /[\u4e00-\u9fff]/
const labelsLocalized = (map) => [...map.entries()]
  .every(([key, label]) => typeof label === 'string' && label.trim().length > 0 &&
    chineseRe.test(label) && label !== key)
const localOk = labelsLocalized(pcLabels) && labelsLocalized(mobileLabels)

const negativeMap = new Map(pcLabels)
negativeMap.delete('received_by_tech')
const negativeMissing = missingRecordTypes(negativeMap, backendTypes)
const negativeDetected = negativeMissing.includes('received_by_tech')

test('#3680 后端类型集合精确为 20 项且 PC/移动端映射全覆盖', () => {
  emit('BACKEND_TYPES_COVERED_PC', bit(coveredPc))
  emit('BACKEND_TYPES_COVERED_MOBILE', bit(coveredMobile))
  assert.equal(backendTypes.size, EXPECTED_BACKEND_TYPES.length)
  for (const t of EXPECTED_BACKEND_TYPES) assert.ok(backendTypes.has(t), `backend missing ${t}`)
  assert.deepEqual(missingPc, [])
  assert.deepEqual(missingMobile, [])
  assert.ok(coveredPc)
  assert.ok(coveredMobile)
})

test('#3680 PC 必含 5 项 issue 文案且两端映射值均为中文非空', () => {
  emit('REQUIRED_FIVE_LABELS_PC', bit(requiredFiveOk))
  assert.ok(requiredFiveOk)
  assert.ok(localOk)
})

test('#3680 可证伪负例：PC 映射副本缺 received_by_tech 必被审计检出', () => {
  emit('NEGATIVE_MISSING_LABEL_DETECTED', bit(negativeDetected))
  assert.ok(negativeDetected)
  assert.ok(negativeMissing.length > 0)
})

test('#3680 审计总结果', () => {
  const auditOk = coveredPc && coveredMobile && requiredFiveOk && localOk && negativeDetected &&
    backendTypes.size === EXPECTED_BACKEND_TYPES.length
  emit('PC_LABEL_AUDIT_EXIT', auditOk ? '0' : '1')
  assert.ok(auditOk)
})
