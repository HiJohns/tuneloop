// #3261 R1：网点类型纯函数真值表（Node 运行时，无 DOM）。
//
// 断言对象是 frontend-pc/src/utils/siteType.js 的 4 个导出；token 行由本文件打印，
// 由 scripts/verify-3261.sh r1 收集进 docs/evidence/3261/R1-site-type-util.txt。
import test from 'node:test'
import assert from 'node:assert/strict'

import {
  SITE_TYPE_LABELS,
  FRANCHISE_CLOSED_LABEL,
  siteTypeLabel,
  buildTypeOptions,
  resolveCreateSiteType,
  buildSitePayload,
} from '../src/utils/siteType.js'

const emit = (name, value) => console.log(`${name}=${value}`)
const bit = (cond) => (cond ? 1 : 0)

test('R1 标签映射：已知枚举逐字中文', () => {
  const labels = ['direct', 'franchise', 'transit'].map((v) => siteTypeLabel(v))
  const ok = labels.join('|') === '直营店|加盟店|中转网点'
  emit('R1_LABEL_MAP', bit(ok))
  assert.deepEqual(labels, ['直营店', '加盟店', '中转网点'])
  assert.deepEqual(SITE_TYPE_LABELS, { direct: '直营店', franchise: '加盟店', transit: '中转网点' })
})

test('R1 标签映射：空值 → "-"', () => {
  const values = ['', null, undefined, '   '].map((v) => siteTypeLabel(v))
  const ok = values.every((v) => v === '-')
  emit('R1_LABEL_EMPTY', bit(ok))
  assert.deepEqual(values, ['-', '-', '-', '-'])
})

test('R1 标签映射：未知/遗留值原样返回（不抛错、不落空）', () => {
  const partner = siteTypeLabel('partner')
  const legacy = siteTypeLabel('直营店')
  const ok = partner === 'partner' && legacy === '直营店'
  emit('R1_LABEL_UNKNOWN_RAW', bit(ok))
  assert.equal(partner, 'partner')
  assert.equal(legacy, '直营店')
})

test('R1 创建态选项：恰好 direct + franchise，且无合作店', () => {
  const options = buildTypeOptions({ mode: 'create' })
  const values = options.map((o) => o.value)
  const setOk = values.length === 2 && values[0] === 'direct' && values[1] === 'franchise'
  emit('R1_OPTION_CREATE_SET', bit(setOk))
  assert.deepEqual(values, ['direct', 'franchise'])

  const franchise = options.find((o) => o.value === 'franchise')
  const disabledOk = franchise.disabled === true && franchise.label === FRANCHISE_CLOSED_LABEL
  emit('R1_OPTION_FRANCHISE_DISABLED', bit(disabledOk))
  assert.equal(franchise.disabled, true)
  assert.equal(franchise.label, '加盟店（暂未开放）')

  const noCoop = !options.some((o) => o.value === 'partner')
    && !options.some((o) => String(o.label).includes('合作店'))
  emit('R1_OPTION_NO_COOP', bit(noCoop))
  assert.equal(noCoop, true)
})

test('R1 编辑态选项：存量 franchise 显示纯「加盟店」，transit 追加只读项', () => {
  const franchiseOptions = buildTypeOptions({ mode: 'edit', currentValue: 'franchise' })
  const franchise = franchiseOptions.find((o) => o.value === 'franchise')
  const franchiseOk = franchise.label === '加盟店' && franchise.disabled === true

  const transitOptions = buildTypeOptions({ mode: 'edit', currentValue: 'transit' })
  const transit = transitOptions.find((o) => o.value === 'transit')
  const transitOk = Boolean(transit) && transit.label === '中转网点' && transit.disabled === true

  const legacyOptions = buildTypeOptions({ mode: 'edit', currentValue: '直营店' })
  const legacy = legacyOptions.find((o) => o.value === '直营店')
  const legacyOk = Boolean(legacy) && legacy.label === '直营店' && legacy.disabled === true

  const ok = franchiseOk && transitOk && legacyOk
  emit('R1_OPTION_EDIT_CURRENT', bit(ok))
  assert.equal(franchiseOk, true)
  assert.equal(transitOk, true)
  assert.equal(legacyOk, true)
})

test('R1 创建态归一化：任何输入都落 direct', () => {
  const inputs = ['', undefined, null, 'franchise', 'partner', '直营店', 'direct']
  const normalized = inputs.map((v) => resolveCreateSiteType(v))
  const ok = normalized.every((v) => v === 'direct')
  emit('R1_CREATE_TYPE_DEFAULT', bit(ok))
  assert.deepEqual(normalized, inputs.map(() => 'direct'))
})

test('R1 编辑 payload 不含 type 键；创建 payload 恒 direct', () => {
  const values = {
    name: 'A 网点',
    address: '街 1 号',
    phone: '10000000000',
    postal_code: '100000',
    transit_site_id: '',
    merchant_id: 'm-1',
  }

  const editPayload = buildSitePayload({ values, mode: 'edit', editingSite: { id: 's1', parent_id: 'p1', type: 'franchise' } })
  const editOk = Object.prototype.hasOwnProperty.call(editPayload, 'type') === false
  emit('R1_EDIT_PAYLOAD_NO_TYPE', bit(editOk))
  assert.equal('type' in editPayload, false)
  assert.equal(editPayload.parent_id, 'p1')

  const createPayload = buildSitePayload({ values: { ...values, type: 'franchise' }, mode: 'create', editingSite: { parent_id: null } })
  assert.equal(createPayload.type, 'direct')

  // 其余字段保持现状（只为锁定「未顺手改」）。
  assert.equal(createPayload.name, 'A 网点')
  assert.equal(createPayload.address, '街 1 号')
  assert.equal(createPayload.phone, '10000000000')
  assert.equal(createPayload.postal_code, '100000')
  assert.equal(createPayload.merchant_id, 'm-1')
  assert.equal(createPayload.transit_site_id, '')
  assert.equal(createPayload.parent_id, null)
})

test('R1 负例：朴素实现在同一输入上给出不同结果（断言非恒真）', () => {
  const editValues = { name: 'A', type: 'franchise' }
  // 朴素实现 1：编辑也把 type 原值写回（旧 SiteManagement.jsx 行为）。
  const naiveEditPayload = { name: editValues.name, type: editValues.type || '' }
  const naiveEditHasType = Object.prototype.hasOwnProperty.call(naiveEditPayload, 'type')
  emit('R1_NEG_NAIVE_EDIT_PAYLOAD', bit(naiveEditHasType === true))
  assert.equal(naiveEditHasType, true)

  // 朴素实现 2：创建沿用表单原值 / 空串（旧 `type: values.type || ''`）。
  const naiveCreateType = (v) => v || ''
  const naiveDiffers = ['', 'franchise', 'partner'].every((v) => naiveCreateType(v) !== resolveCreateSiteType(v))
  emit('R1_NEG_NAIVE_CREATE_TYPE', bit(naiveDiffers))
  assert.equal(naiveDiffers, true)
})
