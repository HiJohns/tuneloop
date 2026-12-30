// #3781：PC 商户分账配置表单的单一校验/文案来源。
//
// 页面（MerchantManagement.jsx）只消费本模块的常量与判定，不得在页面重复
// 比例范围/错误文案，避免前端校验与后端（UpsertSettlementConfig，0–100 有限数）
// 两套口径漂移。纯函数模块，无 React/antd 依赖，可被 node --test 直接导入。
export const SETTLEMENT_RATIO_MIN = 0
export const SETTLEMENT_RATIO_MAX = 100
export const SETTLEMENT_RATIO_RANGE_MESSAGE = '分账比例必须为 0–100 的数字'
export const SETTLEMENT_RATIO_REQUIRED_MESSAGE = '请输入分账比例'
export const SETTLEMENT_ENABLED_HINT = '仅启用后参与分账；关闭保留配置但暂不生效'

// #3817：个人接收方扫码授权类型与固定中文状态/错误文案单一来源。
export const SETTLEMENT_RECEIVER_TYPE_MERCHANT = 'merchant'
export const SETTLEMENT_RECEIVER_TYPE_PERSONAL = 'personal_openid'
export const SETTLEMENT_RECEIVER_OPTION_LABELS = {
  merchant: '商户号',
  personal_openid: '个人微信（扫码授权）',
}
export const SETTLEMENT_RECEIVER_AUTH_PENDING_HINT = '请使用微信扫一扫，在打开的小程序中确认授权'
export const SETTLEMENT_RECEIVER_AUTH_REQUIRED_MESSAGE = '请先完成微信扫码授权'
export const SETTLEMENT_RECEIVER_AUTH_EXPIRED_MESSAGE = '二维码已过期，请点击「刷新二维码」重新获取'
export const SETTLEMENT_RECEIVER_AUTH_CANCELLED_MESSAGE = '授权已取消，请点击「刷新二维码」重新扫码'
export const SETTLEMENT_RECEIVER_AUTH_POLL_FAILED_MESSAGE = '授权状态查询失败，请点击「刷新二维码」重试'
export const SETTLEMENT_RECEIVER_AUTH_CREATE_FAILED_MESSAGE = '生成授权二维码失败，请稍后重试'

/**
 * 分账接收方扫码授权状态 → 固定中文提示。
 *
 * @param {unknown} status
 * @returns {string}
 */
export function settlementReceiverAuthStatusMessage(status) {
  switch (status) {
    case 'pending':
      return SETTLEMENT_RECEIVER_AUTH_PENDING_HINT
    case 'authorized':
      return '已授权'
    case 'expired':
      return SETTLEMENT_RECEIVER_AUTH_EXPIRED_MESSAGE
    case 'cancelled':
      return SETTLEMENT_RECEIVER_AUTH_CANCELLED_MESSAGE
    case 'poll_failed':
      return SETTLEMENT_RECEIVER_AUTH_POLL_FAILED_MESSAGE
    case 'create_failed':
      return SETTLEMENT_RECEIVER_AUTH_CREATE_FAILED_MESSAGE
    default:
      return SETTLEMENT_RECEIVER_AUTH_POLL_FAILED_MESSAGE
  }
}

/**
 * 个人接收方提交前置校验：必须持有扫码授权凭证或保留既有已授权接收方。
 *
 * @param {{receiverType?: unknown, receiverAuthId?: unknown, keepExistingReceiver?: unknown}} values
 * @returns {string|null}
 */
export function personalReceiverAuthError({ receiverType, receiverAuthId, keepExistingReceiver } = {}) {
  if (receiverType !== SETTLEMENT_RECEIVER_TYPE_PERSONAL) return null
  const authId = typeof receiverAuthId === 'string' ? receiverAuthId.trim() : ''
  if (authId !== '' || keepExistingReceiver === true) return null
  return SETTLEMENT_RECEIVER_AUTH_REQUIRED_MESSAGE
}

/**
 * 分账配置保存载荷构造（唯一出口）。
 * 个人接收方绝不发送 receiver_account；商户类型保留 receiver_account。
 *
 * @param {{receiver_type?: unknown, receiver_account?: unknown, receiver_auth_id?: unknown,
 *   keep_existing_receiver?: unknown, profit_share_ratio?: unknown, is_enabled?: unknown}} values
 * @returns {Record<string, unknown>}
 */
export function buildSettlementPayload(values = {}) {
  const receiverType = values.receiver_type
  const payload = {
    receiver_type: receiverType,
    profit_share_ratio: values.profit_share_ratio,
    is_enabled: values.is_enabled,
  }
  if (receiverType === SETTLEMENT_RECEIVER_TYPE_PERSONAL) {
    const authId = typeof values.receiver_auth_id === 'string' ? values.receiver_auth_id.trim() : ''
    if (authId !== '') {
      payload.receiver_auth_id = authId
    } else if (values.keep_existing_receiver === true) {
      payload.keep_existing_receiver = true
    }
    return payload
  }
  payload.receiver_account = String(values.receiver_account || '').trim()
  return payload
}

/**
 * 返回分账比例的中文校验错误；合法（有限数字且 0 <= value <= 100）返回 null。
 *
 * @param {unknown} value
 * @returns {string|null}
 */
export function settlementRatioError(value) {
  if (value === null || value === undefined || value === '') {
    return SETTLEMENT_RATIO_REQUIRED_MESSAGE
  }
  if (typeof value !== 'number' || !Number.isFinite(value)) {
    return SETTLEMENT_RATIO_RANGE_MESSAGE
  }
  if (value < SETTLEMENT_RATIO_MIN || value > SETTLEMENT_RATIO_MAX) {
    return SETTLEMENT_RATIO_RANGE_MESSAGE
  }
  return null
}

/**
 * antd Form.Item 兼容的自定义 validator：唯一判定委托 settlementRatioError。
 *
 * @returns {{validator: (rule: unknown, value: unknown) => Promise<void>}}
 */
export function settlementRatioValidatorRule() {
  return {
    validator: (_, value) => {
      const error = settlementRatioError(value)
      if (error) return Promise.reject(new Error(error))
      return Promise.resolve()
    },
  }
}
