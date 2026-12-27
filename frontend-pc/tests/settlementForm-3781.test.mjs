// #3781 R3：PC 分账配置表单纯函数/文案单一来源守卫（node --test）。
// 覆盖 0–100 边界（含端点）、空值/非数字/非有限/越界拒绝与 validator 行为；
// 含可证伪负例（旧的「无范围校验」会放行越界值 → 必须判红）。
import test from 'node:test';
import assert from 'node:assert/strict';
import { appendFileSync } from 'node:fs';

import {
  SETTLEMENT_RATIO_MIN,
  SETTLEMENT_RATIO_MAX,
  SETTLEMENT_RATIO_RANGE_MESSAGE,
  SETTLEMENT_RATIO_REQUIRED_MESSAGE,
  SETTLEMENT_ENABLED_HINT,
  settlementRatioError,
  settlementRatioValidatorRule,
} from '../src/utils/settlementForm.js';

const TOKEN_FILE = process.env.VERIFY_TOKEN_FILE || '';

function emit(name, value) {
  const line = `${name}=${value}`;
  console.log(line);
  if (TOKEN_FILE) appendFileSync(TOKEN_FILE, `${line}\n`);
}

test('constants: single source ratio range and exact Chinese messages', () => {
  assert.equal(SETTLEMENT_RATIO_MIN, 0);
  assert.equal(SETTLEMENT_RATIO_MAX, 100);
  assert.equal(SETTLEMENT_RATIO_RANGE_MESSAGE, '分账比例必须为 0–100 的数字');
  assert.equal(SETTLEMENT_RATIO_REQUIRED_MESSAGE, '请输入分账比例');
  assert.equal(SETTLEMENT_ENABLED_HINT, '仅启用后参与分账；关闭保留配置但暂不生效');
});

test('settlementRatioError accepts inclusive endpoints 0 and 100', () => {
  assert.equal(settlementRatioError(0), null);
  assert.equal(settlementRatioError(100), null);
  assert.equal(settlementRatioError(30), null);
  emit('R3_RATIO_ZERO_VALID', settlementRatioError(0) === null ? 1 : 0);
  emit('R3_RATIO_HUNDRED_VALID', settlementRatioError(100) === null ? 1 : 0);
});

test('settlementRatioError rejects empty, non-number, non-finite and out-of-range', () => {
  for (const empty of [null, undefined, '']) {
    assert.equal(settlementRatioError(empty), SETTLEMENT_RATIO_REQUIRED_MESSAGE);
  }
  for (const bad of ['30', 'abc', {}, [], true]) {
    assert.equal(settlementRatioError(bad), SETTLEMENT_RATIO_RANGE_MESSAGE);
  }
  for (const nonFinite of [NaN, Infinity, -Infinity]) {
    assert.equal(settlementRatioError(nonFinite), SETTLEMENT_RATIO_RANGE_MESSAGE);
  }
  assert.equal(settlementRatioError(-0.01), SETTLEMENT_RATIO_RANGE_MESSAGE);
  assert.equal(settlementRatioError(-1), SETTLEMENT_RATIO_RANGE_MESSAGE);
  assert.equal(settlementRatioError(100.01), SETTLEMENT_RATIO_RANGE_MESSAGE);
  assert.equal(settlementRatioError(150), SETTLEMENT_RATIO_RANGE_MESSAGE);

  emit('R3_RATIO_NEGATIVE_INVALID', settlementRatioError(-0.01) === SETTLEMENT_RATIO_RANGE_MESSAGE ? 1 : 0);
  emit('R3_RATIO_OVER_INVALID', settlementRatioError(100.01) === SETTLEMENT_RATIO_RANGE_MESSAGE ? 1 : 0);
  emit('R3_RATIO_NON_NUMBER_INVALID', settlementRatioError('abc') === SETTLEMENT_RATIO_RANGE_MESSAGE ? 1 : 0);
});

test('negative baseline: naive validator without range check would accept 150 (must be red)', () => {
  const naiveAccepts = (value) => value !== null && value !== undefined && value !== '';
  assert.equal(naiveAccepts(150), true, 'naive baseline accepts 150 — proving the range guard is necessary');
  assert.notEqual(settlementRatioError(150), null, 'guarded validator must reject what naive accepted');
  assert.equal(naiveAccepts(-1), true);
  assert.notEqual(settlementRatioError(-1), null);
});

test('settlementRatioValidatorRule resolves valid values and rejects invalid with message', async () => {
  const rule = settlementRatioValidatorRule();
  assert.equal(typeof rule.validator, 'function');
  await assert.doesNotReject(() => rule.validator({}, 0));
  await assert.doesNotReject(() => rule.validator({}, 100));
  await assert.doesNotReject(() => rule.validator({}, 30));
  await assert.rejects(() => rule.validator({}, 150), /分账比例必须为 0–100 的数字/);
  await assert.rejects(() => rule.validator({}, -1), /分账比例必须为 0–100 的数字/);
  await assert.rejects(() => rule.validator({}, null), /请输入分账比例/);
});
