// #2774 R1 / #2979 R2：地址必填校验与保存失败分流的运行时用例（node --test）。
//
// 共享模块 src/utils/addressFlow.mjs 是 H5 / weapp 两副本与 AddressManager 的
// **唯一判定出口**，因此这里覆盖的是「同一份逻辑」：
//   - 必填集合与顺序 = 后端 #2765 addressRequiredFields（district 可选）
//   - 保存失败按错误码分流：40002 阻断；40900 重复地址 → 阻断 + 自动选中的前置条件；
//     网络等 → 提示后继续（#2774 D2 不变，仅重复地址收紧，#2979 D2）
import test from 'node:test'
import assert from 'node:assert/strict'

import {
  ADDRESS_DUPLICATE_MESSAGE,
  ADDRESS_IS_EXISTS_FALLBACK,
  ADDRESS_REQUIRED_FIELDS,
  ADDRESS_SAVE_FALLBACK_MESSAGE,
  addressValidationMessage,
  firstBlankAddressField,
  formatAddressSnapshot,
  saveCheckoutAddress,
} from './addressFlow.mjs'

const bit = (v) => (v ? '1' : '0')

// 直辖市夹具：省/市有值、district 为空也必须判定为合规（D1）
const completeAddress = () => ({
  recipient_name: '张三',
  phone: '13800000000',
  province: '北京市',
  city: '北京市',
  district: '',
  detail: '某路1号',
})

test('必填集合与顺序对齐后端 addressRequiredFields', () => {
  assert.deepEqual(
    ADDRESS_REQUIRED_FIELDS.map((f) => f.key),
    ['recipient_name', 'phone', 'province', 'city', 'detail'],
  )

  const expectations = {
    recipient_name: 'recipient_name',
    phone: 'phone',
    province: 'province',
    city: 'city',
    detail: 'detail',
  }
  const observed = {}
  for (const [key, expected] of Object.entries(expectations)) {
    const address = completeAddress()
    address[key] = ''
    observed[key] = firstBlankAddressField(address)
    assert.equal(observed[key], expected, `${key} 必须被判定为缺失`)
    assert.equal(addressValidationMessage(address).startsWith('请填写'), true)
  }

  console.log(`VALID_MISSING_RECIPIENT=${observed.recipient_name}`)
  console.log(`VALID_MISSING_PHONE=${observed.phone}`)
  console.log(`VALID_MISSING_PROVINCE=${observed.province}`)
  console.log(`VALID_MISSING_CITY=${observed.city}`)
  console.log(`VALID_MISSING_DETAIL=${observed.detail}`)
})

test('空白串按缺失处理（trim 语义）', () => {
  const address = completeAddress()
  address.province = '   '
  address.city = '\t'
  const first = firstBlankAddressField(address)
  assert.equal(first, 'province', '先报第一个空白字段')
  assert.equal(addressValidationMessage(address), '请填写省份')
  console.log(`VALID_TRIM_WHITESPACE=${bit(first === 'province')}`)
})

test('district 可选：直辖市（district 空）判定合规', () => {
  const address = completeAddress()
  assert.equal(address.district, '')
  assert.equal(firstBlankAddressField(address), '')
  assert.equal(addressValidationMessage(address), '')
  console.log(`VALID_DISTRICT_OPTIONAL=${bit(firstBlankAddressField(address) === '')}`)
})

test('完整地址返回空提示', () => {
  const address = completeAddress()
  address.district = '朝阳区'
  assert.equal(addressValidationMessage(address), '')
  console.log(`VALID_COMPLETE=${bit(addressValidationMessage(address) === '')}`)
})

test('保存成功：不阻断、无提示', async () => {
  let called = 0
  const result = await saveCheckoutAddress({
    address: completeAddress(),
    createAddress: async () => { called += 1; return { code: 20000 } },
  })
  assert.equal(called, 1)
  assert.equal(result.blocked, false)
  assert.equal(result.duplicate, false)
  assert.equal(result.created, true)
  assert.equal(result.message, '')
  console.log(`SAVE_OK=${bit(result.created === true && result.blocked === false && result.message === '')}`)
})

test('40002：阻断下单并透传后端中文文案', async () => {
  const error = Object.assign(new Error('参数不合法：省份不能为空'), { code: 40002 })
  const result = await saveCheckoutAddress({
    address: completeAddress(),
    createAddress: async () => { throw error },
  })
  assert.equal(result.blocked, true)
  assert.equal(result.created, false)
  assert.equal(result.duplicate, false)
  assert.equal(result.message, '参数不合法：省份不能为空')
  console.log(`SAVE_40002_BLOCK=${bit(result.blocked === true)}`)
})

// #2979 翻转：旧语义「40900 → blocked:false，提示后继续下单」必须不再出现。
test('40900 重复地址（带 data.address_id）：阻断 + 给出可选中 id', async () => {
  const error = Object.assign(new Error('该收货地址已存在'), {
    code: 40900,
    data: { address_id: 'addr-1', address: { id: 'addr-1', is_default: false } },
  })
  const result = await saveCheckoutAddress({
    address: completeAddress(),
    createAddress: async () => { throw error },
  })
  assert.equal(result.blocked, true, '重复地址必须阻断本次提交')
  assert.equal(result.duplicate, true)
  assert.equal(result.created, false)
  assert.equal(result.addressId, 'addr-1')
  assert.equal(result.message, ADDRESS_DUPLICATE_MESSAGE)
  // 「不建单」的前置条件 = 调用方看到 blocked 后必须 return（H5/weapp 两副本各 2 处）
  console.log(`SAVE_409_SELECT=${bit(result.blocked === true && result.duplicate === true && result.addressId === 'addr-1' && result.message === '该地址已存在，已为您选中')}`)
  console.log(`SAVE_409_NO_ORDER=${bit(result.blocked === true)}`)
})

test('40900 重复地址（兼容 data.address.id 形态）：仍可取到 id', async () => {
  const error = Object.assign(new Error('该收货地址已存在'), {
    code: 40900,
    data: { address: { id: 'addr-2' } },
  })
  const result = await saveCheckoutAddress({
    address: completeAddress(),
    createAddress: async () => { throw error },
  })
  assert.equal(result.blocked, true)
  assert.equal(result.duplicate, true)
  assert.equal(result.addressId, 'addr-2')
  console.log(`SAVE_409_ADDRESS_OBJ=${bit(result.addressId === 'addr-2')}`)
})

test('40900 重复地址但缺 id：fail-closed 阻断，不得继续建单', async () => {
  // 后端中文文案可用 → 直接用；结构缺失时 ADDRESS_IS_EXISTS_FALLBACK 只是兜底。
  const error = Object.assign(new Error('该收货地址已存在'), { code: 40900 })
  const result = await saveCheckoutAddress({
    address: completeAddress(),
    createAddress: async () => { throw error },
  })
  assert.equal(result.blocked, true, '缺 id 时也必须阻断')
  assert.equal(result.duplicate, false)
  assert.equal(result.addressId, '')
  assert.equal(result.message, '该收货地址已存在')
  console.log(`SAVE_409_NOID_BLOCK=${bit(result.blocked === true && result.duplicate === false)}`)
})

test('40900 重复地址但缺 id 且无中文文案：回落 select-existing 兜底', async () => {
  const error = Object.assign(new Error('address already exists'), { code: 40900 })
  const result = await saveCheckoutAddress({
    address: completeAddress(),
    createAddress: async () => { throw error },
  })
  assert.equal(result.blocked, true)
  assert.equal(result.message, ADDRESS_IS_EXISTS_FALLBACK)
  console.log(`SAVE_409_NOID_FALLBACK=${bit(result.message === ADDRESS_IS_EXISTS_FALLBACK)}`)
})

test('网络错误：不阻断，走中文兜底文案', async () => {
  const result = await saveCheckoutAddress({
    address: completeAddress(),
    createAddress: async () => { throw new TypeError('Failed to fetch') },
  })
  assert.equal(result.blocked, false)
  assert.equal(result.duplicate, false)
  assert.equal(result.message, ADDRESS_SAVE_FALLBACK_MESSAGE)
  console.log(`SAVE_NETWORK_CONTINUE=${bit(result.blocked === false)}`)
  console.log(`SAVE_FALLBACK_MESSAGE=${bit(result.message === ADDRESS_SAVE_FALLBACK_MESSAGE)}`)
})


test('formatAddressSnapshot 与租赁 delivery_address 模板逐字一致（含空格/邮编）', () => {
  const snapshot = formatAddressSnapshot({
    recipient_name: '张三', phone: '13800000000', province: '北京市', city: '东城区',
    district: '', detail: '某路1号', postal_code: '100000',
  })
  assert.equal(snapshot, '张三 13800000000 北京市东城区 某路1号 100000')
  const noPostal = formatAddressSnapshot({
    recipient_name: '张三', phone: '13800000000', province: '河北省', city: '石家庄市',
    district: '长安区', detail: '幸福路 1 号',
  })
  assert.equal(noPostal, '张三 13800000000 河北省石家庄市长安区 幸福路 1 号')
  const missing = formatAddressSnapshot({})
  assert.equal(missing, '   ')
  assert.equal(formatAddressSnapshot(null), '   ')
  console.log(`T3727_ADDRESS_FLOW_HELPER=${bit(snapshot === '张三 13800000000 北京市东城区 某路1号 100000' && noPostal === '张三 13800000000 河北省石家庄市长安区 幸福路 1 号')}`)
  console.log(`T3727_HELPER_SNAPSHOT=${bit(snapshot === '张三 13800000000 北京市东城区 某路1号 100000' && noPostal === '张三 13800000000 河北省石家庄市长安区 幸福路 1 号')}`)
})

test('saveCheckoutAddress 成功返回 address 对象（优先 resp.data，兼容 address/id/回退输入）', async () => {
  const input = completeAddress()
  const fromData = await saveCheckoutAddress({
    address: input,
    createAddress: async () => ({ code: 20000, data: { id: 'addr-new', is_default: true } }),
  })
  assert.equal(fromData.created, true)
  assert.equal(fromData.address.id, 'addr-new')
  assert.equal(fromData.address.recipient_name, '张三')
  assert.equal(fromData.address.is_default, true)

  const fromAddress = await saveCheckoutAddress({
    address: input,
    createAddress: async () => ({ code: 20000, address: { id: 'addr-2' } }),
  })
  assert.equal(fromAddress.address.id, 'addr-2')

  const fromId = await saveCheckoutAddress({
    address: input,
    createAddress: async () => ({ code: 20000, id: 'addr-3' }),
  })
  assert.equal(fromId.address.id, 'addr-3')

  const fallback = await saveCheckoutAddress({
    address: input,
    createAddress: async () => ({ code: 20000 }),
  })
  assert.equal(fallback.address.recipient_name, '张三')
  assert.equal(fallback.created, true)
  console.log(`T3727_ADDRESS_FLOW_HELPER=${bit(fromData.address.id === 'addr-new' && fallback.address.recipient_name === '张三')}`)
  console.log(`T3727_HELPER_SAVE_ADDRESS=${bit(fromData.address.id === 'addr-new' && fallback.address.recipient_name === '张三')}`)
})
