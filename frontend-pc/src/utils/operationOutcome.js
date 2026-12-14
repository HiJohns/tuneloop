// #3330：删除 / 分账保存失败后的「结果核对」判定（纯函数，无 React/antd 依赖，可被 node --test 直测）。
//
// 缺陷背景（#3319 的 same-class path）：同页 `handleDelete`（DELETE /api/merchants/:id）与
// `saveSettlement`（PUT /api/admin/merchant/:id/settlement）失败分支只断言「失败」——
// 但失败 ≠ 未执行：响应可能在传输中断丢失（浏览器 TypeError），或服务端 5xx 在落库之后
// 发生。用户重试会得到 40400「商户不存在」或重复保存，且没有任何恢复入口。
//
// 口径（Accepted Plan §2.2 / D2–D5 / D7）：
//   * 「已执行 / 未执行 / 结果未知」的唯一判定出口是 `createOperationNotice`，页面不得自写优先级；
//   * 删除「已执行」= `GET /api/merchants/:id` 返回成功码且 `data.status === 'inactive'`（软删，F3/F4）
//     **或** 返回 `40400`（行已不存在 = 删除意图已达成）；
//   * 分账「已执行」= 重新读取 `GET /api/admin/merchant/:id/settlement` 且与提交值一致（F6/F7）；
//   * 「结果未知」谓词复用 `createOutcome.js` 的 `isAmbiguousCreateFailure`（#3319 D3），不复制实现；
//   * 提示文案由 4 个 `*_NOTICE` 常量单一来源提供，页面不得内联中文字面量。
import { isAmbiguousCreateFailure } from './createOutcome.js';
import { isBusinessSuccess } from './responseCodes.js';

export const DELETE_APPLIED_NOTICE = '该商户已删除（上次操作已生效），列表已刷新';
export const DELETE_UNKNOWN_NOTICE = '删除结果未知（请求中断），请刷新列表核对是否已删除，避免重复操作';
export const SETTLEMENT_APPLIED_NOTICE = '分账配置已保存（上次保存已生效），已重新读取服务端配置';
export const SETTLEMENT_UNKNOWN_NOTICE = '分账保存结果未知（请求中断），请重新读取分账配置核对';

// 分账比例是 `float64`（JSON 往返），比较必须有容差（F7 / D7）。
export const RATIO_EPSILON = 1e-6;

const APPLIED_FALLBACK_TEXT = '操作已生效';
const UNKNOWN_FALLBACK_TEXT = '操作结果未知，请核对服务端状态';
const FAILED_FALLBACK_TEXT = '操作失败';
const NOT_FOUND_CODE = 40400;

function isPlainObject(value) {
  return Boolean(value) && typeof value === 'object' && !Array.isArray(value);
}

/**
 * 删除失败后 `GET /api/merchants/:id` 返回值的判定。
 *
 * 返回 `{ state: 'applied'|'not_applied'|'unknown', probeFailed }`；
 * `probeFailed: true` 表示「无法判定」（fail-closed 到结果未知）。
 * 抛出的异常由调用方 `catch`（页面）转成 `{ state: 'unknown', probeFailed: true }`。
 *
 * @param {unknown} response
 * @returns {{state: 'applied'|'not_applied'|'unknown', probeFailed: boolean}}
 */
export function classifyDeleteProbe(response) {
  if (isBusinessSuccess(response)) {
    // 软删：行仍在，`status` 置为 `inactive`（F3/F4）——不能只看 HTTP 404。
    if (isPlainObject(response.data) && response.data.status === 'inactive') {
      return { state: 'applied', probeFailed: false };
    }
    return { state: 'not_applied', probeFailed: false };
  }
  // 传输层把 404 映射成返回对象（apiError.js，F5）：行已不存在 = 删除意图已达成。
  if (isPlainObject(response) && Number(response.code) === NOT_FOUND_CODE) {
    return { state: 'applied', probeFailed: false };
  }
  return { state: 'unknown', probeFailed: true };
}

/**
 * 服务端已存的分账配置是否等于本次提交值。
 *
 * 只比较 `submitted` 中**已给出**（非 `undefined` / 非 `null`）的字段；一个字段都没给出 →
 * `false`（保守，避免空提交恒真）。`stored` 非对象 → `false`（无配置 ≠ 已保存）。
 *
 * @param {unknown} submitted 本次提交的字段
 * @param {unknown} stored 重新读取到的服务端配置
 * @returns {boolean}
 */
export function settlementConfigMatches(submitted, stored) {
  if (!isPlainObject(stored) || !isPlainObject(submitted)) return false;

  let compared = 0;

  if (submitted.receiver_type !== undefined && submitted.receiver_type !== null) {
    if (String(stored.receiver_type) !== String(submitted.receiver_type)) return false;
    compared += 1;
  }
  if (submitted.receiver_account !== undefined && submitted.receiver_account !== null) {
    if (String(stored.receiver_account) !== String(submitted.receiver_account)) return false;
    compared += 1;
  }
  if (typeof submitted.profit_share_ratio === 'number' && Number.isFinite(submitted.profit_share_ratio)) {
    const storedRatio = Number(stored.profit_share_ratio);
    if (!Number.isFinite(storedRatio)) return false;
    if (Math.abs(storedRatio - submitted.profit_share_ratio) > RATIO_EPSILON) return false;
    compared += 1;
  }
  if (typeof submitted.is_enabled === 'boolean') {
    if (Boolean(stored.is_enabled) !== submitted.is_enabled) return false;
    compared += 1;
  }

  return compared > 0;
}

/**
 * 分账保存失败后 `GET /api/admin/merchant/:id/settlement` 返回值的判定。
 *
 * 返回形态与 `classifyDeleteProbe` 一致；比对口径见 `settlementConfigMatches`。
 *
 * @param {unknown} response
 * @param {unknown} submitted
 * @returns {{state: 'applied'|'not_applied'|'unknown', probeFailed: boolean}}
 */
export function classifySettlementProbe(response, submitted) {
  if (isBusinessSuccess(response)) {
    if (settlementConfigMatches(submitted, response.data)) {
      return { state: 'applied', probeFailed: false };
    }
    return { state: 'not_applied', probeFailed: false };
  }
  return { state: 'unknown', probeFailed: true };
}

/**
 * 失败提示的唯一判定出口（页面禁止自写优先级）。
 *
 * 1. `state === 'applied'` → `applied`，文案取 `appliedText`（空则回落中性文案）；
 * 2. `state === 'unknown'` **且** `ambiguous === true` → `unknown`，文案取 `unknownText`
 *    （覆盖既有失败文案：结果未知时不得只断言「失败」，沿用 #3319 D3）；
 * 3. 其余 → `failed`，保留既有文案口径（`failureText`，空则 `'操作失败'`）。
 *
 * 容错：无参 / 全 `undefined` → 第 3 步 → `{ status: 'failed', text: '操作失败' }`，不抛错。
 *
 * @param {{state?: 'applied'|'not_applied'|'unknown', ambiguous?: boolean,
 *   failureText?: string, appliedText?: string, unknownText?: string}} [input]
 * @returns {{status: 'applied'|'unknown'|'failed', text: string}}
 */
export function createOperationNotice({
  state,
  ambiguous,
  failureText,
  appliedText,
  unknownText,
} = {}) {
  if (state === 'applied') {
    const applied = typeof appliedText === 'string' && appliedText.trim() !== ''
      ? appliedText
      : APPLIED_FALLBACK_TEXT;
    return { status: 'applied', text: applied };
  }

  if (state === 'unknown' && ambiguous === true) {
    const unknown = typeof unknownText === 'string' && unknownText.trim() !== ''
      ? unknownText
      : UNKNOWN_FALLBACK_TEXT;
    return { status: 'unknown', text: unknown };
  }

  const explicit = typeof failureText === 'string' ? failureText.trim() : '';
  return { status: 'failed', text: explicit !== '' ? explicit : FAILED_FALLBACK_TEXT };
}

// 同一谓词，语义别名：删除/分账的「结果未知」判定与创建路径完全同源（D4 / F8）。
export { isAmbiguousCreateFailure as isAmbiguousOperationFailure };
