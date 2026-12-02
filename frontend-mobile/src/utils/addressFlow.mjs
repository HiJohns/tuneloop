// #2774：下单页与收货地址管理的「地址必填校验 + 保存失败分流」唯一出口。
//
// 背景：#2765 让后端 POST /user/addresses 对空/缺字段地址返回 400/40002
// （`参数不合法：<字段>不能为空`），但前端下单页的保存调用包在 try/catch 里只
// `console.error`，用户勾了「设置为我的收货地址」却既没保存也没提示；同时提交前
// 只校验收货人，空省/市也能提交，必然被后端拒绝。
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

const isBlank = (value) => value === undefined || value === null || String(value).trim() === ''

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
 * 保存收货地址并按错误码分流（#2774 D2）。
 *
 * - 成功：`{ blocked: false, message: '', created: true }`
 * - `40002`（地址不合法）：`blocked: true` —— 必须先改地址，中止本次下单
 * - 其它（`40900` 重复地址 / 网络错误 / 5xx）：`blocked: false` —— 提示后继续下单，
 *   否则「同一地址重复保存」会把下单永久卡死
 *
 * `createAddress` 由调用方注入（`addressesApi.create`），便于测试与复用。
 */
export async function saveCheckoutAddress({ address, createAddress }) {
  if (typeof createAddress !== 'function') {
    throw new TypeError('saveCheckoutAddress requires a createAddress function')
  }
  try {
    await createAddress(address)
    return { blocked: false, message: '', created: true }
  } catch (err) {
    const blocked = err && err.code === 40002
    // 请求层已把后端 message 解析为中文；ASCII 技术串（如浏览器 TypeError 的
    // `Failed to fetch`）不得外溢给用户，一律回落中文兜底（#2504 / #2609 同口径）。
    const raw = (err && err.message) || ''
    const message = /[\u4e00-\u9fff]/.test(raw) ? raw : ADDRESS_SAVE_FALLBACK_MESSAGE
    return { blocked, message, created: false }
  }
}
