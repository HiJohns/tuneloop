// #3820：赔偿金额即时净化（sanitizeDamageAmountInput）+ 既有判定/载荷回归（`node --test`）。
//
// 覆盖 Accepted Plan §1.2/§1.3：
//   * 净化表：汉字/字母/负号/空格被剥离，最多两位小数，首个小点保留，前导 . 归一；
//   * 净化后空/0 仍被 validateAcceptance 拒绝并给出「请填写赔偿金额」；
//   * 合法金额通过且 buildReturnInspectBody 产出 damage_amount；
//   * 无损坏分支忽略金额产出 0；绕过净化直接给非法值时 buildReturnInspectBody 抛错。
import test from 'node:test';
import assert from 'node:assert/strict';

import {
  buildReturnInspectBody,
  sanitizeDamageAmountInput,
  validateAcceptance,
} from '../src/utils/warehouseAcceptance.js';

test('sanitizeDamageAmountInput：汉字/字母/负号等非数字被即时剥离', () => {
  assert.equal(sanitizeDamageAmountInput('五百元'), '');
  assert.equal(sanitizeDamageAmountInput('abc汉字'), '');
  assert.equal(sanitizeDamageAmountInput('12a.34'), '12.34');
  assert.equal(sanitizeDamageAmountInput('-5'), '5');
  assert.equal(sanitizeDamageAmountInput('¥ 99.9 元'), '99.9');
  assert.equal(sanitizeDamageAmountInput(null), '');
  assert.equal(sanitizeDamageAmountInput(undefined), '');
  assert.equal(sanitizeDamageAmountInput(''), '');
});

test('sanitizeDamageAmountInput：前导点归一、多小数点只保留第一个、最多两位小数', () => {
  assert.equal(sanitizeDamageAmountInput('12.345'), '12.34');
  assert.equal(sanitizeDamageAmountInput('1.2.3'), '1.23');
  assert.equal(sanitizeDamageAmountInput('.5'), '0.5');
  assert.equal(sanitizeDamageAmountInput('500'), '500');
  assert.equal(sanitizeDamageAmountInput('0.1'), '0.1');
});

test('净化后的空/0 仍被 validateAcceptance 拒绝并提示请填写赔偿金额', () => {
  for (const raw of ['五百元', '', '0', '0.00']) {
    const sanitized = sanitizeDamageAmountInput(raw);
    const result = validateAcceptance({
      mode: 'inspect',
      decision: 'reject',
      photoCount: 1,
      damageAmountYuan: sanitized,
    });
    assert.equal(result.ok, false, `净化值 ${JSON.stringify(sanitized)} 应被拒绝`);
    assert.equal(result.errors.damage_amount, '请填写赔偿金额');
  }
});

test('合法金额通过 validateAcceptance 且载荷产出 damage_amount', () => {
  for (const [raw, expected] of [['500', 500], ['99.99', 99.99]]) {
    const sanitized = sanitizeDamageAmountInput(raw);
    const judgement = validateAcceptance({
      mode: 'inspect',
      decision: 'reject',
      photoCount: 1,
      damageAmountYuan: sanitized,
    });
    assert.equal(judgement.ok, true, raw);
    const body = buildReturnInspectBody({
      instrumentSn: 'SN123',
      scanTimeIso: '2026-12-30T01:02:03.000Z',
      decision: 'reject',
      photoUrls: ['https://cdn/a.webp'],
      damageAmountYuan: sanitized,
      notes: '',
    });
    assert.equal(body.damage_amount, expected, raw);
  }
});

test('无损坏分支忽略金额，载荷 damage_amount 固定 0', () => {
  const body = buildReturnInspectBody({
    instrumentSn: 'SN123',
    scanTimeIso: '2026-12-30T01:02:03.000Z',
    decision: 'pass',
    photoUrls: ['https://cdn/a.webp'],
    damageAmountYuan: '500',
    notes: '',
  });
  assert.equal(body.damage_amount, 0);
});

test('负例：绕过净化直接给非法值时 buildReturnInspectBody 抛错，不静默落 0', () => {
  for (const raw of ['五百元', 'abc', '0', '-5']) {
    assert.throws(
      () => buildReturnInspectBody({
        instrumentSn: 'SN123',
        scanTimeIso: '2026-12-30T01:02:03.000Z',
        decision: 'reject',
        photoUrls: ['https://cdn/a.webp'],
        damageAmountYuan: raw,
        notes: '',
      }),
      /请填写赔偿金额/,
      `非法金额 ${JSON.stringify(raw)} 必须抛错`,
    );
  }
});
