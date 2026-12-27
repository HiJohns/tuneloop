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
