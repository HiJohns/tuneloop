// #3266：发货表单校验/载荷的定向用例（node --test，纯函数，无 DOM）。
// 先红后绿基线：空串/空白/负数/三位小数/超长 在修复前都会被 `Number('')=0` 或
// 无校验的 prompt 链静默放过，这里把它们钉成可判定的断言。
import test from 'node:test';
import assert from 'node:assert/strict';
import { normalizeShippingForm, SHIPPING_FIELD_MAX_LEN } from '../src/utils/shippingForm.js';

const SHIPPED_AT = '2026-12-10T02:24:20.000Z';

test('空表单：单号与快递公司各一条就地错误，且不产生 payload', () => {
  const result = normalizeShippingForm({ tracking_number: '', company: '', shipping_fee: '' }, SHIPPED_AT);
  assert.equal(result.ok, false);
  assert.equal(result.errors.tracking_number, '请输入物流单号');
  assert.equal(result.errors.company, '请输入快递公司');
  assert.equal(result.payload, undefined);
  assert.equal(Object.keys(result.errors).length, 2);
});

test('纯空白等同空值（trim 后判空）', () => {
  const result = normalizeShippingForm({ tracking_number: '   ', company: '\t\n', shipping_fee: '   ' }, SHIPPED_AT);
  assert.equal(result.ok, false);
  assert.equal(result.errors.tracking_number, '请输入物流单号');
  assert.equal(result.errors.company, '请输入快递公司');
});

test('合法输入：去空白 + 物流费留空 = 0', () => {
  const result = normalizeShippingForm(
    { tracking_number: '  341253123341234  ', company: ' 顺丰 ', shipping_fee: '' },
    SHIPPED_AT,
  );
  assert.equal(result.ok, true);
  assert.deepEqual(result.payload, {
    tracking_number: '341253123341234',
    company: '顺丰',
    shipping_fee: 0,
    shipped_at: SHIPPED_AT,
  });
});

test('物流费两位小数内可表示的值原样透传（元，不换算）', () => {
  const result = normalizeShippingForm(
    { tracking_number: 'SF123', company: '顺丰', shipping_fee: '12.35' },
    SHIPPED_AT,
  );
  assert.equal(result.ok, true);
  assert.equal(result.payload.shipping_fee, 12.35);
});

test('物流费非法值（负数 / 非数字）就地拒绝', () => {
  for (const fee of ['-1', 'abc', '1e', 'Infinity']) {
    const result = normalizeShippingForm({ tracking_number: 'SF123', company: '顺丰', shipping_fee: fee }, SHIPPED_AT);
    assert.equal(result.ok, false, `fee=${fee} 应被拒绝`);
    assert.equal(result.errors.shipping_fee, '物流费必须是 0 或正数', `fee=${fee}`);
  }
});

test('物流费超过两位小数就地拒绝', () => {
  const result = normalizeShippingForm({ tracking_number: 'SF123', company: '顺丰', shipping_fee: '1.234' }, SHIPPED_AT);
  assert.equal(result.ok, false);
  assert.equal(result.errors.shipping_fee, '物流费最多两位小数');
});

test('字段长度对齐 orders.varchar(100)：恰好 100 通过，101 拒绝', () => {
  const ok = normalizeShippingForm(
    { tracking_number: 'a'.repeat(SHIPPING_FIELD_MAX_LEN), company: 'b'.repeat(SHIPPING_FIELD_MAX_LEN), shipping_fee: '' },
    SHIPPED_AT,
  );
  assert.equal(ok.ok, true);

  const tooLong = normalizeShippingForm(
    { tracking_number: 'a'.repeat(SHIPPING_FIELD_MAX_LEN + 1), company: 'b'.repeat(SHIPPING_FIELD_MAX_LEN + 1), shipping_fee: '' },
    SHIPPED_AT,
  );
  assert.equal(tooLong.ok, false);
  assert.equal(tooLong.errors.tracking_number, '物流单号不能超过 100 个字符');
  assert.equal(tooLong.errors.company, '快递公司不能超过 100 个字符');
});

test('损坏入参（null / 字符串）安全降级为「全部必填」，不抛异常', () => {
  for (const values of [null, undefined, 'oops', 42]) {
    const result = normalizeShippingForm(values, SHIPPED_AT);
    assert.equal(result.ok, false);
    assert.equal(result.errors.tracking_number, '请输入物流单号');
    assert.equal(result.errors.company, '请输入快递公司');
  }
});
