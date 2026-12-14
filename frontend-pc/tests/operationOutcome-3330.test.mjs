// #3330 R1：删除 / 分账保存失败「结果核对」纯函数用例（node --test）。
//
// 缺陷背景：同页 `handleDelete`（DELETE /api/merchants/:id）与 `saveSettlement`
// （PUT /api/admin/merchant/:id/settlement）的失败分支只断言「失败」，不核对服务端
// 实际结果——请求可能已到达服务端而响应丢失（浏览器 TypeError）或 5xx 在落库后发生。
// 本用例钉住三件事：
//   * 删除核对四态：`status='inactive'`（软删已生效）/ 仍 active / 40400（行已不存在）/
//     损坏输入（fail-closed 到 unknown，不抛错）；
//   * 分账比对：逐字字段 + 比例容差（1e-6）+ 空提交保守 false + `data:null`；
//   * 提示优先级 applied > unknown > 既有文案。
//
// token 由本文件计算并通过 VERIFY_TOKEN_FILE 交给 scripts/verify-3330.sh
// （token 的唯一源是计划的 `## Evidence Contract`）。
import test from 'node:test';
import assert from 'node:assert/strict';
import { appendFileSync } from 'node:fs';

import {
  DELETE_APPLIED_NOTICE,
  DELETE_UNKNOWN_NOTICE,
  SETTLEMENT_APPLIED_NOTICE,
  SETTLEMENT_UNKNOWN_NOTICE,
  RATIO_EPSILON,
  classifyDeleteProbe,
  settlementConfigMatches,
  classifySettlementProbe,
  createOperationNotice,
  isAmbiguousOperationFailure,
} from '../src/utils/operationOutcome.js';

const TOKEN_FILE = process.env.VERIFY_TOKEN_FILE || '';

function emit(name, value) {
  const line = `${name}=${value}`;
  console.log(line);
  if (TOKEN_FILE) appendFileSync(TOKEN_FILE, `${line}\n`);
}

const SUBMITTED = {
  receiver_type: 'merchant',
  receiver_account: '1900000109',
  profit_share_ratio: 30,
  is_enabled: true,
};

const STORED = {
  id: 'cfg-1',
  tenant_id: 't-1',
  receiver_type: 'merchant',
  receiver_account: '1900000109',
  profit_share_ratio: 30,
  is_enabled: true,
};

// ---------------------------------------------------------------------------
// classifyDeleteProbe
// ---------------------------------------------------------------------------
test('classifyDeleteProbe: 20000 + status=inactive → applied (soft-delete took effect)', () => {
  const probe = classifyDeleteProbe({ code: 20000, data: { id: 'm-1', status: 'inactive' } });
  assert.deepEqual(probe, { state: 'applied', probeFailed: false });
  // 20100 也是成功码（isBusinessSuccess 全集合），不得判成 not_applied
  assert.deepEqual(
    classifyDeleteProbe({ code: 20100, data: { id: 'm-1', status: 'inactive' } }),
    { state: 'applied', probeFailed: false },
  );
  emit('UNIT_DELETE_APPLIED', 1);
});

test('classifyDeleteProbe: 20000 + status=active → not_applied', () => {
  assert.deepEqual(
    classifyDeleteProbe({ code: 20000, data: { id: 'm-1', status: 'active' } }),
    { state: 'not_applied', probeFailed: false },
  );
  // data 非对象（null / 数组 / 字符串）一律 not_applied：成功码但无 inactive 证据
  assert.deepEqual(classifyDeleteProbe({ code: 20000, data: null }), { state: 'not_applied', probeFailed: false });
  assert.deepEqual(classifyDeleteProbe({ code: 20000, data: ['inactive'] }), { state: 'not_applied', probeFailed: false });
  emit('UNIT_DELETE_NOT_APPLIED', 1);
});

test('classifyDeleteProbe: 40400 (row gone, transport 404 mapping) → applied', () => {
  assert.deepEqual(
    classifyDeleteProbe({ code: 40400, message: '未找到相关数据', data: null, status: 404 }),
    { state: 'applied', probeFailed: false },
  );
  // 宽松数值相等：字符串 code 同样命中
  assert.deepEqual(classifyDeleteProbe({ code: '40400' }), { state: 'applied', probeFailed: false });
  emit('UNIT_DELETE_404', 1);
});

test('classifyDeleteProbe: corrupted / unknown shapes never throw → unknown (fail-closed)', () => {
  for (const input of [null, undefined, 'not-an-object', 42, [], {}, { code: 40002 }, { data: { status: 'inactive' } }]) {
    assert.deepEqual(
      classifyDeleteProbe(input),
      { state: 'unknown', probeFailed: true },
      `损坏输入必须 fail-closed 到 unknown: ${JSON.stringify(input)}`,
    );
  }
  emit('UNIT_DELETE_CORRUPT', 1);
});

// ---------------------------------------------------------------------------
// settlementConfigMatches / classifySettlementProbe
// ---------------------------------------------------------------------------
test('settlementConfigMatches: identical stored config matches (server-derived fields ignored)', () => {
  assert.equal(settlementConfigMatches(SUBMITTED, STORED), true);
  // id / tenant_id / 时间戳是服务端派生，不参与比较
  assert.equal(
    settlementConfigMatches(SUBMITTED, { ...STORED, id: 'other', tenant_id: 't-9', updated_at: 'x' }),
    true,
  );
  emit('UNIT_SETTLEMENT_MATCH', 1);
});

test('settlementConfigMatches: differing account / type / enabled do not match', () => {
  assert.equal(settlementConfigMatches(SUBMITTED, { ...STORED, receiver_account: '1900000111' }), false);
  assert.equal(settlementConfigMatches(SUBMITTED, { ...STORED, receiver_type: 'personal_openid' }), false);
  assert.equal(settlementConfigMatches(SUBMITTED, { ...STORED, is_enabled: false }), false);
  assert.equal(settlementConfigMatches(SUBMITTED, { ...STORED, profit_share_ratio: 31 }), false);
  emit('UNIT_SETTLEMENT_MISMATCH', 1);
});

test('settlementConfigMatches: ratio compared with RATIO_EPSILON tolerance', () => {
  assert.equal(RATIO_EPSILON, 1e-6);
  // 浮点 JSON 往返误差（1e-9）必须命中
  assert.equal(settlementConfigMatches({ profit_share_ratio: 30 }, { profit_share_ratio: 30.000000001 }), true);
  // 超出容差必须不命中
  assert.equal(settlementConfigMatches({ profit_share_ratio: 30 }, { profit_share_ratio: 30.001 }), false);
  // 服务端无比例值 → 不命中（fail-closed）
  assert.equal(settlementConfigMatches({ profit_share_ratio: 30 }, { profit_share_ratio: null }), false);
  emit('UNIT_SETTLEMENT_RATIO_TOL', 1);
});

test('settlementConfigMatches / classifySettlementProbe: empty submit and data:null are conservative', () => {
  // 一个字段都没给出 → false（避免空提交恒真）
  assert.equal(settlementConfigMatches({}, STORED), false);
  assert.equal(settlementConfigMatches(undefined, STORED), false);
  // stored 非对象（无配置）→ false
  assert.equal(settlementConfigMatches(SUBMITTED, null), false);
  assert.equal(settlementConfigMatches(SUBMITTED, []), false);

  // 「已执行」= 重新读取成功且与提交值一致
  assert.deepEqual(classifySettlementProbe({ code: 20000, data: STORED }, SUBMITTED), {
    state: 'applied',
    probeFailed: false,
  });
  assert.deepEqual(classifySettlementProbe({ code: 20000, data: null }, SUBMITTED), {
    state: 'not_applied',
    probeFailed: false,
  });
  assert.deepEqual(classifySettlementProbe({ code: 40400, data: null }, SUBMITTED), {
    state: 'unknown',
    probeFailed: true,
  });
  emit('UNIT_SETTLEMENT_EMPTY', 1);
});

// ---------------------------------------------------------------------------
// createOperationNotice
// ---------------------------------------------------------------------------
test('createOperationNotice: applied → appliedText verbatim (DELETE / SETTLEMENT)', () => {
  const del = createOperationNotice({
    state: 'applied',
    ambiguous: true,
    failureText: '删除商户失败',
    appliedText: DELETE_APPLIED_NOTICE,
    unknownText: DELETE_UNKNOWN_NOTICE,
  });
  assert.equal(del.status, 'applied', 'applied 优先级最高（覆盖 unknown）');
  assert.equal(del.text, DELETE_APPLIED_NOTICE, '文案必须逐字等于 DELETE_APPLIED_NOTICE');

  const settle = createOperationNotice({
    state: 'applied',
    ambiguous: false,
    failureText: '保存失败',
    appliedText: SETTLEMENT_APPLIED_NOTICE,
    unknownText: SETTLEMENT_UNKNOWN_NOTICE,
  });
  assert.equal(settle.status, 'applied');
  assert.equal(settle.text, SETTLEMENT_APPLIED_NOTICE);
  emit('UNIT_NOTICE_APPLIED', 1);
});

test('createOperationNotice: unknown + ambiguous overrides the failure text', () => {
  const del = createOperationNotice({
    state: 'unknown',
    ambiguous: true,
    failureText: '删除商户失败',
    appliedText: DELETE_APPLIED_NOTICE,
    unknownText: DELETE_UNKNOWN_NOTICE,
  });
  assert.equal(del.status, 'unknown');
  assert.equal(del.text, DELETE_UNKNOWN_NOTICE, '结果未知时必须覆盖「删除商户失败」');

  const settle = createOperationNotice({
    state: 'unknown',
    ambiguous: true,
    failureText: '保存失败',
    appliedText: SETTLEMENT_APPLIED_NOTICE,
    unknownText: SETTLEMENT_UNKNOWN_NOTICE,
  });
  assert.equal(settle.status, 'unknown');
  assert.equal(settle.text, SETTLEMENT_UNKNOWN_NOTICE);
  emit('UNIT_NOTICE_UNKNOWN', 1);
});

test('createOperationNotice: unknown but not ambiguous keeps the existing failure text', () => {
  // 核对失败但原失败是明确 4xx → failed，保留既有文案（不得扩成「结果未知」，D4）
  const known4xx = createOperationNotice({
    state: 'unknown',
    ambiguous: false,
    failureText: '删除商户失败',
    unknownText: DELETE_UNKNOWN_NOTICE,
  });
  assert.equal(known4xx.status, 'failed');
  assert.equal(known4xx.text, '删除商户失败');

  // not_applied（核对确认未执行）→ 既有文案
  const notApplied = createOperationNotice({
    state: 'not_applied',
    ambiguous: true,
    failureText: '还有网点或未完成订单',
    unknownText: DELETE_UNKNOWN_NOTICE,
  });
  assert.equal(notApplied.status, 'failed');
  assert.equal(notApplied.text, '还有网点或未完成订单');
  emit('UNIT_NOTICE_FAILED_KEEPS', 1);
});

test('createOperationNotice: no args never throws; 同一谓词别名可用', () => {
  const empty = createOperationNotice();
  assert.equal(empty.status, 'failed');
  assert.equal(empty.text, '操作失败');

  // 空白文案回落兜底，且不把 undefined 当成文案
  assert.equal(createOperationNotice({ failureText: '   ' }).text, '操作失败');
  // appliedText 缺省时的中性兜底（页面不内联中文，常量由调用方提供）
  assert.equal(createOperationNotice({ state: 'applied' }).text, '操作已生效');

  // 「结果未知」谓词与创建路径同源（import 复用，不复制实现）
  assert.equal(typeof isAmbiguousOperationFailure, 'function');
  assert.equal(isAmbiguousOperationFailure(Object.assign(new Error('Failed to fetch'), { name: 'TypeError' })), true);
  assert.equal(isAmbiguousOperationFailure({ name: 'ApiError', status: 503 }), true);
  assert.equal(isAmbiguousOperationFailure({ name: 'ApiError', status: 400 }), false);
  emit('UNIT_NOTICE_NO_ARGS', 1);
});
