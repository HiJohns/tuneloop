// #3319：创建请求失败后的「结果核对」判定（纯函数，无 React/antd 依赖，可被 node --test 直测）。
//
// 缺陷背景（#2705 运营回执第 6 项）：创建请求失败时页面直接断言「操作失败」，
// 但失败 ≠ 未创建——响应可能在传输中断丢失（浏览器抛 TypeError），或服务端 5xx
// 在落库之后发生。用户无处核对结果，重试又撞「商户名已存在」，且表单视图接管
// 列表区导致看不到商户列表。
//
// 口径（Accepted Plan §2.1 / D2 / D3）：
//   * 同名匹配 = trim + 大小写不敏感 + **完全**匹配（后端判重是 tenant_id+name 精确匹配）；
//   * 「结果未知」只在「核对失败 **且** 原失败为传输层/5xx」时成立，绝不扩大到明确 4xx；
//   * 提示优先级 created > unknown > 既有文案；页面只消费本模块，不自写优先级；
//   * 既有文案口径（`apiError.js` 的 `userFacingErrorMessage`）只消费不修改（#2563/#2600）。
import { userFacingErrorMessage } from '../services/apiError.js';

// Rev 2 / D13：中性文案——首次提交即 40002（商户本就存在）时命中的是历史商户，
// 断言「上次提交已生效」语义不准，因此不再声明是谁创建了它。
export const CREATED_NOTICE = '系统内已存在同名商户，请勿重复提交；点「查看该商户」确认';
export const UNKNOWN_NOTICE = '提交结果未知（请求中断），请刷新列表确认是否已创建，避免重复提交';

// GET /api/merchants 的默认页大小（api.md §1.5.2）；新行按 created_at DESC 落在第 1 页顶部。
export const MERCHANT_PAGE_SIZE = 20;

const FALLBACK_TEXT = '操作失败';

/**
 * 归一化商户名：非字符串一律空串；否则 trim + 小写。
 *
 * @param {unknown} value
 * @returns {string}
 */
export function normalizeMerchantName(value) {
  return typeof value === 'string' ? value.trim().toLowerCase() : '';
}

/**
 * 在列表快照中查找与提交名同名的商户。
 *
 * 损坏输入（`list` 非数组 / `submittedName` 非字符串 / 空名）返回 `null`，不抛错；
 * 列表内的非对象元素跳过。
 *
 * @param {unknown} list
 * @param {unknown} submittedName
 * @returns {object|null} 命中的行对象，未命中 `null`
 */
export function findCreatedMerchant(list, submittedName) {
  if (!Array.isArray(list)) return null;
  const target = normalizeMerchantName(submittedName);
  if (target === '') return null;

  for (const row of list) {
    if (!row || typeof row !== 'object' || Array.isArray(row)) continue;
    if (normalizeMerchantName(row.name) === target) return row;
  }
  return null;
}

/**
 * 原失败是否为「结果未知」形态（服务端可能已处理）。
 *
 * fail-closed：无法判定时按「结果未知」处理。
 *   - 非对象抛出值 / 浏览器 TypeError（断网、连接中断、响应丢失）→ true
 *   - ApiError 且 status >= 500 → true（可能已落库）
 *   - ApiError 且 400 <= status < 500 → false（服务端已明确拒绝）
 *   - status 非有限数字 → true
 *
 * @param {unknown} error
 * @returns {boolean}
 */
export function isAmbiguousCreateFailure(error) {
  if (!error || typeof error !== 'object') return true;
  if (error.name !== 'ApiError') return true;

  const status = error.status;
  if (typeof status !== 'number' || !Number.isFinite(status)) return true;
  if (status >= 500) return true;
  if (status >= 400 && status < 500) return false;
  return true;
}

/**
 * 失败提示的唯一判定出口（页面禁止自写优先级）。
 *
 * 1. `found` 为对象 → `created`（系统内已存在同名商户，需用户点「查看该商户」确认）；
 * 2. 否则先解析既有文案：`failureText` 非空则用它，否则 `userFacingErrorMessage(error, fallback)`；
 * 3. `reconcileFailed && ambiguous` → `unknown`（覆盖第 2 步文案）；
 * 4. 其余 → `failed`（保持既有文案口径）。
 *
 * @param {{found?: unknown, reconcileFailed?: boolean, ambiguous?: boolean,
 *   error?: unknown, fallback?: string, failureText?: string}} [input]
 * @returns {{status: 'created'|'unknown'|'failed', text: string, merchantId: string}}
 */
export function createFailureNotice({
  found,
  reconcileFailed,
  ambiguous,
  error,
  fallback,
  failureText,
} = {}) {
  if (found && typeof found === 'object' && !Array.isArray(found)) {
    return { status: 'created', text: CREATED_NOTICE, merchantId: String(found.id || '') };
  }

  const explicit = typeof failureText === 'string' ? failureText.trim() : '';
  const text = explicit !== ''
    ? explicit
    : userFacingErrorMessage(error, typeof fallback === 'string' && fallback !== '' ? fallback : FALLBACK_TEXT);

  if (reconcileFailed === true && ambiguous === true) {
    return { status: 'unknown', text: UNKNOWN_NOTICE, merchantId: '' };
  }
  return { status: 'failed', text, merchantId: '' };
}
