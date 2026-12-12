// #3319 R1：创建失败「结果核对」纯函数用例（node --test）。
//
// 缺陷背景（#2705 运营回执第 6 项）：首次提交提示「操作失败」，实际商户已创建；
// 再提交撞「商户名已存在」，用户既无法确认结果，也没有恢复入口。
// 本用例钉住三件事：
//   * 同名匹配 = trim + 大小写不敏感 + 完全匹配，损坏输入不抛错；
//   * 「结果未知」只对传输层/5xx 成立（明确 4xx 不算）；
//   * 提示优先级 created > unknown > 既有文案。
//
// token 由本文件计算并通过 VERIFY_TOKEN_FILE 交给 scripts/verify-3319.sh
// （token 的唯一源是计划的 `## Evidence Contract`）。
import test from 'node:test';
import assert from 'node:assert/strict';
import { appendFileSync } from 'node:fs';

import {
  CREATED_NOTICE,
  UNKNOWN_NOTICE,
  MERCHANT_PAGE_SIZE,
  normalizeMerchantName,
  findCreatedMerchant,
  isAmbiguousCreateFailure,
  createFailureNotice,
} from '../src/utils/createOutcome.js';

const TOKEN_FILE = process.env.VERIFY_TOKEN_FILE || '';

function emit(name, value) {
  const line = `${name}=${value}`;
  console.log(line);
  if (TOKEN_FILE) appendFileSync(TOKEN_FILE, `${line}\n`);
}

const LIST = [
  { id: 'm-1', name: '北京店' },
  { id: 'm-2', name: 'ABC Store' },
];

// ---------------------------------------------------------------------------
// findCreatedMerchant
// ---------------------------------------------------------------------------
test('findCreatedMerchant: exact same-name row is returned with its id', () => {
  const found = findCreatedMerchant(LIST, '北京店');
  assert.ok(found, '同名商户必须命中');
  assert.equal(found.id, 'm-1');
  assert.equal(MERCHANT_PAGE_SIZE, 20);
});

test('findCreatedMerchant: trims surrounding whitespace on both sides (UNIT_TRIM_MATCH)', () => {
  const found = findCreatedMerchant(LIST, '  北京店  ');
  assert.ok(found, '提交名两侧空白必须被 trim 后命中');
  assert.equal(found.id, 'm-1');
  assert.equal(normalizeMerchantName('  ABC  '), 'abc');
  emit('UNIT_TRIM_MATCH', 1);
});

test('findCreatedMerchant: matches case-insensitively (UNIT_CASE_INSENSITIVE)', () => {
  const found = findCreatedMerchant(LIST, 'abc store');
  assert.ok(found, '大小写不敏感必须命中');
  assert.equal(found.id, 'm-2');
  emit('UNIT_CASE_INSENSITIVE', 1);
});

test('findCreatedMerchant: returns null when nothing matches (UNIT_NOT_FOUND)', () => {
  assert.equal(findCreatedMerchant(LIST, '上海店'), null, '未命中必须 null');
  assert.equal(findCreatedMerchant(LIST, '北京'), null, '不做前缀/子串匹配');
  assert.equal(findCreatedMerchant([], '北京店'), null, '空列表必须 null');
  emit('UNIT_NOT_FOUND', 1);
});

test('findCreatedMerchant: corrupted input never throws (UNIT_NULL_SAFE)', () => {
  assert.equal(findCreatedMerchant(null, '北京店'), null);
  assert.equal(findCreatedMerchant('not-an-array', '北京店'), null);
  assert.equal(findCreatedMerchant(undefined, undefined), null);
  assert.equal(findCreatedMerchant([null, {}, { name: 123 }], '北京店'), null);
  assert.equal(findCreatedMerchant(LIST, null), null, '非字符串提交名必须 null');
  assert.equal(findCreatedMerchant(LIST, '   '), null, '空白提交名必须 null');
  emit('UNIT_NULL_SAFE', 1);
});

// ---------------------------------------------------------------------------
// isAmbiguousCreateFailure
// ---------------------------------------------------------------------------
test('isAmbiguousCreateFailure: transport TypeError / non-object is ambiguous; 5xx ambiguous, 4xx not', () => {
  assert.equal(isAmbiguousCreateFailure(Object.assign(new Error('Failed to fetch'), { name: 'TypeError' })), true);
  assert.equal(isAmbiguousCreateFailure(new Error('boom')), true, 'name !== ApiError → 传输层/未知');
  assert.equal(isAmbiguousCreateFailure(null), true);
  assert.equal(isAmbiguousCreateFailure(undefined), true);
  assert.equal(isAmbiguousCreateFailure('string'), true);

  assert.equal(isAmbiguousCreateFailure({ name: 'ApiError', status: 500 }), true);
  assert.equal(isAmbiguousCreateFailure({ name: 'ApiError', status: 503 }), true);
  emit('UNIT_AMBIGUOUS_5XX', 1);

  assert.equal(isAmbiguousCreateFailure({ name: 'ApiError', status: 400 }), false, '明确 4xx 不得算结果未知');
  assert.equal(isAmbiguousCreateFailure({ name: 'ApiError', status: 403 }), false);
  assert.equal(isAmbiguousCreateFailure({ name: 'ApiError' }), true, '无 status → fail-closed');
  assert.equal(isAmbiguousCreateFailure({ name: 'ApiError', status: 'NaN' }), true);
});

// ---------------------------------------------------------------------------
// createFailureNotice
// ---------------------------------------------------------------------------
test('createFailureNotice: found → created notice with merchantId (UNIT_CREATED_NOTICE)', () => {
  const notice = createFailureNotice({
    found: { id: 'm-1', name: '北京店' },
    reconcileFailed: false,
    ambiguous: true,
    failureText: '操作失败',
  });
  assert.equal(notice.status, 'created');
  assert.equal(notice.text, CREATED_NOTICE, '文案必须逐字等于 CREATED_NOTICE');
  assert.equal(notice.merchantId, 'm-1');
  emit('UNIT_CREATED_NOTICE', 1);
});

test('createFailureNotice: reconcileFailed && ambiguous overrides text with UNKNOWN_NOTICE (UNIT_UNKNOWN_NOTICE)', () => {
  const notice = createFailureNotice({
    found: null,
    reconcileFailed: true,
    ambiguous: true,
    failureText: '操作失败',
  });
  assert.equal(notice.status, 'unknown');
  assert.equal(notice.text, UNKNOWN_NOTICE, '结果未知时必须覆盖「操作失败」文案');
  assert.equal(notice.merchantId, '');
  emit('UNIT_UNKNOWN_NOTICE', 1);
});

test('createFailureNotice: keeps existing text when result is known (UNIT_FALLBACK_TEXT)', () => {
  // 核对失败但原失败是明确 4xx → 仍是 failed，保留既有文案（不得扩成「结果未知」）
  const known4xx = createFailureNotice({
    found: null,
    reconcileFailed: true,
    ambiguous: false,
    failureText: '商户名已存在',
  });
  assert.equal(known4xx.status, 'failed');
  assert.equal(known4xx.text, '商户名已存在');

  // 核对成功但未命中 → failed，沿用调用点兜底
  const notFound = createFailureNotice({ found: null, reconcileFailed: false, ambiguous: true, fallback: '操作失败' });
  assert.equal(notFound.status, 'failed');
  assert.equal(notFound.text, '操作失败');

  // ApiError 文案透传（userFacingErrorMessage 唯一出口）
  const apiError = Object.assign(new Error('服务异常，请稍后重试'), { name: 'ApiError', status: 400 });
  assert.equal(createFailureNotice({ error: apiError, fallback: '操作失败' }).text, '服务异常，请稍后重试');

  // TypeError 是 ASCII 技术串 → 回落中文兜底
  const transport = Object.assign(new Error('Failed to fetch'), { name: 'TypeError' });
  assert.equal(createFailureNotice({ error: transport, fallback: '操作失败' }).text, '操作失败');

  // 无参 / 全 undefined → failed「操作失败」，不抛错
  const empty = createFailureNotice();
  assert.equal(empty.status, 'failed');
  assert.equal(empty.text, '操作失败');
  emit('UNIT_FALLBACK_TEXT', 1);
});
