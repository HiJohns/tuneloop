// #2774 / #2979：下单页与收货地址管理的「地址必填校验 + 保存失败分流」唯一出口。
//
// 背景：#2765 让后端 POST /user/addresses 对空/缺字段地址返回 400/40002
// （`参数不合法：<字段>不能为空`），但前端下单页的保存调用包在 try/catch 里只
// `console.error`，用户勾了「设置为我的收货地址」却既没保存也没提示；同时提交前
// 只校验收货人，空省/市也能提交，必然被后端拒绝。
//
// #2979 追加：重复地址（409 / 40900）不再「提示后继续下单」——后端会在
// `data.address_id` 里下发既有地址 id，前端必须先提示（await）、自动选中该地址、
// 并**中止本次提交**；否则弹窗还没关订单就建好了（现场 19:03:28 同秒建单）。
// 判定靠结构（`data.address_id`）而不是文案，避免下次改文案再坏。
//
// 本模块不做 IO、不依赖 React / 平台层 / i18n，因此 H5 与 weapp 两副本共用同一份
// 判定，且可直接用 `node --test` 覆盖。

// 必填集合与顺序 = 后端 #2765 `addressRequiredFields`
// （recipient_name → phone → province → city → detail）。
// `district` 有意排除：直辖市/特别行政区没有区级，要求它会把合法地址拦死。
export const ADDRESS_REQUIRED_FIELDS = [
  { key: 'recipient_name', label: '收货人' },
  { key: 'phone', label: '手机号' },
  { key: 'province', label: '省份' },
  { key: 'city', label: '城市' },
  { key: 'detail', label: '详细地址' },
]

// 保存失败但**不应阻断下单**时的用户提示兜底（网络异常等没有后端文案的场景）。
export const ADDRESS_SAVE_FALLBACK_MESSAGE = '收货地址保存失败，请稍后重试'

// 重复地址：提示 + 自动选中既有地址（#2979 期望 2）。
export const ADDRESS_DUPLICATE_MESSAGE = '该地址已存在，已为您选中'

// 后端漏给 id（结构不完整）时的兜底文案：仍然阻断本次提交，让用户手动选已有地址。
export const ADDRESS_IS_EXISTS_FALLBACK = '该地址已存在，请选择已有地址'

/**
 * 生成统一地址快照字符串（与租赁 orders.delivery_address 模板逐字一致）：
 * `${recipient_name} ${phone} ${province}${city}${district} ${detail}${postal_code ? ' ' + postal_code : ''}`
 * 缺失字段按空串处理，不抛错。
 */
export function formatAddressSnapshot(address) {
  const a = address || {}
  const str = (v) => (v === undefined || v === null ? '' : String(v))
  const recipient = str(a.recipient_name)
  const phone = str(a.phone)
  const region = `${str(a.province)}${str(a.city)}${str(a.district)}`
  const detail = str(a.detail)
  const postal = str(a.postal_code)
  return `${recipient} ${phone} ${region} ${detail}${postal ? ` ${postal}` : ''}`
}

const isBlank = (value) => value === undefined || value === null || String(value).trim() === ''
const hasCJK = (value) => /[\u4e00-\u9fff]/.test(String(value || ''))

/** 返回第一个缺失必填字段的 key；全部就绪返回 ''。 */
export function firstBlankAddressField(address) {
  const source = address || {}
  for (const field of ADDRESS_REQUIRED_FIELDS) {
    if (isBlank(source[field.key])) return field.key
  }
  return ''
}

/** 返回用户可读中文提示（`请填写<称呼>`）；地址合规返回 ''。 */
export function addressValidationMessage(address) {
  const key = firstBlankAddressField(address)
  if (!key) return ''
  const field = ADDRESS_REQUIRED_FIELDS.find(item => item.key === key)
  return `请填写${field ? field.label : key}`
}

/**
 * 保存收货地址并按错误码分流（#2774 D2 + #2979 D2）。
 *
 * | 形态 | blocked | duplicate | addressId | 调用方动作 |
 * |------|---------|-----------|-----------|------------|
 * | 成功 | false | false | '' | 继续下单（`created: true`） |
 * | `40002` 地址不合法 | true | false | '' | 提示后停下改表单 |
 * | `40900` + `data.address_id` | true | true | 既有 id | 提示 → 选中 → **中止本次提交** |
 * | `40900` 无 id（结构缺失） | true | false | '' | 提示后停下，让用户手动选 |
 * | 网络 / 5xx | false | false | '' | 提示后继续下单 |
 *
 * `createAddress` 由调用方注入（`addressesApi.create`），便于测试与复用。
 */
export async function saveCheckoutAddress({ address, createAddress }) {
  if (typeof createAddress !== 'function') {
    throw new TypeError('saveCheckoutAddress requires a createAddress function')
  }
  try {
    const resp = await createAddress(address)
    // 成功返回地址对象（优先 resp.data，兼容 resp.address / resp.id，回退输入地址）
    let responseAddress = null
    if (resp && typeof resp === 'object') {
      if (resp.data && typeof resp.data === 'object' && !Array.isArray(resp.data)) responseAddress = resp.data
      else if (resp.address && typeof resp.address === 'object' && !Array.isArray(resp.address)) responseAddress = resp.address
      else if (resp.id) responseAddress = { id: resp.id }
    }
    const createdAddress = responseAddress ? { ...address, ...responseAddress } : { ...address }
    return {
      blocked: false,
      duplicate: false,
      addressId: '',
      message: '',
      created: true,
      address: createdAddress,
    }
  } catch (err) {
    const code = err && err.code
    // 请求层已把后端 message 解析为中文；ASCII 技术串（如浏览器 TypeError 的
    // `Failed to fetch`）不得外溢给用户，一律回落中文兜底（#2504 / #2609 同口径）。
    const raw = (err && err.message) || ''
    if (code === 40002) {
      return {
        blocked: true,
        duplicate: false,
        addressId: '',
        message: hasCJK(raw) ? raw : ADDRESS_SAVE_FALLBACK_MESSAGE,
        created: false,
      }
    }
    if (code === 40900) {
      const data = (err && err.data) || {}
      // `address_id` 优先；兼容后端把整行放在 `data.address` 的形态。
      const addressId = data.address_id || (data.address && data.address.id) || ''
      if (addressId) {
        return {
          blocked: true,
          duplicate: true,
          addressId,
          message: ADDRESS_DUPLICATE_MESSAGE,
          created: false,
        }
      }
      // fail-closed：结构缺失时不允许拿「重复地址」继续建单。
      return {
        blocked: true,
        duplicate: false,
        addressId: '',
        message: hasCJK(raw) ? raw : ADDRESS_IS_EXISTS_FALLBACK,
        created: false,
      }
    }
    return {
      blocked: false,
      duplicate: false,
      addressId: '',
      message: hasCJK(raw) ? raw : ADDRESS_SAVE_FALLBACK_MESSAGE,
      created: false,
    }
  }
}
