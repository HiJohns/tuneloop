// #3267：库管工作台「确认收货 / 归还验收」纯函数判定（`node --test`）。
//
// 覆盖 Accepted Plan D3 的判定表与 D7（拒绝必须携带 >0 金额）：
//   * 照片：0 张 → 拒绝；11 张 → 拒绝；空串/null URL 被 collectPhotoUrls 清掉；
//   * 拒绝：空 / 0 / 负数 / 非数字 → 拒绝；三位小数 → 拒绝；500 → 通过且载荷为 500；
//   * 载荷：字段名逐字对齐 api.md §6.15 / §6.16，且**不含** `condition`；
//   * 负例可假：故意传入非法金额时 buildReturnInspectBody 必须抛错（不得静默落 0）。
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

import {
  ACCEPTANCE_PHOTO_MAX,
  ACCEPTANCE_PHOTO_MIN,
  collectPhotoUrls,
  validateAcceptance,
  buildDeliveryBody,
  buildReturnInspectBody,
} from '../src/utils/warehouseAcceptance.js';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '../..');

test('照片：至少 1 张、最多 10 张，缺照片给出可展示的前置条件', () => {
  const none = validateAcceptance({ mode: 'delivery', decision: 'pass', photoCount: 0 });
  assert.equal(none.ok, false);
  assert.equal(none.errors.photos, '请先至少上传 1 张照片');
  assert.equal(none.disabledReason, '请先至少上传 1 张照片');
  assert.equal(ACCEPTANCE_PHOTO_MIN, 1);

  const one = validateAcceptance({ mode: 'delivery', decision: 'pass', photoCount: 1 });
  assert.equal(one.ok, true);
  assert.equal(one.disabledReason, '');

  const tooMany = validateAcceptance({
    mode: 'inspect',
    decision: 'pass',
    photoCount: ACCEPTANCE_PHOTO_MAX + 1,
  });
  assert.equal(tooMany.ok, false);
  assert.equal(tooMany.errors.photos, '最多上传 10 张照片');
});

test('collectPhotoUrls：去空白、去空值、保序去重', () => {
  assert.deepEqual(collectPhotoUrls(null), []);
  assert.deepEqual(collectPhotoUrls(undefined), []);
  assert.deepEqual(collectPhotoUrls('not-an-array'), []);
  assert.deepEqual(
    collectPhotoUrls(['  https://a/1.webp  ', '', null, undefined, 'https://a/2.webp', 'https://a/1.webp']),
    ['https://a/1.webp', 'https://a/2.webp'],
  );
});

test('归还验收-通过：不需要金额', () => {
  const result = validateAcceptance({
    mode: 'inspect',
    decision: 'pass',
    photoCount: 1,
    damageAmountYuan: '',
  });
  assert.equal(result.ok, true);
  assert.equal(result.damageAmountYuan, 0);
});

test('归还验收-拒绝：空 / 0 / 负数 / 非数字 一律拒绝（0 会被后端改写成 good）', () => {
  for (const value of ['', '   ', '0', '0.00', '-1', 'infinity', 'abc', null, undefined]) {
    const result = validateAcceptance({
      mode: 'inspect',
      decision: 'reject',
      photoCount: 1,
      damageAmountYuan: value,
    });
    assert.equal(result.ok, false, `金额 ${JSON.stringify(value)} 应被拒绝`);
    assert.equal(result.errors.damage_amount, '请填写赔偿金额');
  }
});

test('归还验收-拒绝：超过两位小数拒绝，两位小数内通过并原样交给上层', () => {
  const tooPrecise = validateAcceptance({
    mode: 'inspect',
    decision: 'reject',
    photoCount: 1,
    damageAmountYuan: '500.123',
  });
  assert.equal(tooPrecise.ok, false);
  assert.equal(tooPrecise.errors.damage_amount, '赔偿金额最多两位小数');

  const ok = validateAcceptance({
    mode: 'inspect',
    decision: 'reject',
    photoCount: 1,
    damageAmountYuan: '500',
  });
  assert.equal(ok.ok, true);
  assert.equal(ok.damageAmountYuan, 500);

  const twoDecimals = validateAcceptance({
    mode: 'inspect',
    decision: 'reject',
    photoCount: 1,
    damageAmountYuan: '99.99',
  });
  assert.equal(twoDecimals.ok, true);
  assert.equal(twoDecimals.damageAmountYuan, 99.99);
});

test('照片缺失优先于金额问题：拒绝分支先提示照片', () => {
  const result = validateAcceptance({
    mode: 'inspect',
    decision: 'reject',
    photoCount: 0,
    damageAmountYuan: '',
  });
  assert.equal(result.ok, false);
  assert.equal(result.disabledReason, '请先至少上传 1 张照片');
});

test('确认收货载荷：字段名逐字对齐 api.md §6.15（含 photos，无 instrument_sn）', () => {
  const body = buildDeliveryBody({
    deliveredAtIso: '2026-12-10T01:02:03.000Z',
    photoUrls: [' https://cdn/a.webp ', ''],
  });
  assert.deepEqual(body, {
    delivered_at: '2026-12-10T01:02:03.000Z',
    photos: ['https://cdn/a.webp'],
  });
  assert.equal('instrument_sn' in body, false);
  assert.equal('scan_time' in body, false);
});

test('归还验收载荷：字段名逐字对齐 api.md §6.16（不含 condition）', () => {
  const body = buildReturnInspectBody({
    instrumentSn: ' SN123 ',
    scanTimeIso: '2026-12-10T01:02:03.000Z',
    decision: 'reject',
    photoUrls: ['https://cdn/a.webp'],
    damageAmountYuan: '500',
    notes: ' 琴弦断裂 ',
  });
  assert.deepEqual(body, {
    instrument_sn: 'SN123',
    scan_time: '2026-12-10T01:02:03.000Z',
    photos: ['https://cdn/a.webp'],
    damage_amount: 500,
    notes: '琴弦断裂',
  });
  assert.equal('condition' in body, false);
});

test('归还验收载荷-通过：damage_amount 固定 0', () => {
  const body = buildReturnInspectBody({
    instrumentSn: 'SN123',
    scanTimeIso: '2026-12-10T01:02:03.000Z',
    decision: 'pass',
    photoUrls: ['https://cdn/a.webp'],
    damageAmountYuan: '600',
    notes: '',
  });
  assert.equal(body.damage_amount, 0);
});

test('负例：拒绝分支金额非法时 buildReturnInspectBody 抛错（不得静默落 0）', () => {
  assert.throws(
    () => buildReturnInspectBody({
      instrumentSn: 'SN123',
      scanTimeIso: '2026-12-10T01:02:03.000Z',
      decision: 'reject',
      photoUrls: ['https://cdn/a.webp'],
      damageAmountYuan: '0',
      notes: '',
    }),
    /请填写赔偿金额/,
  );
});

test('同类扫描：后端两处 photos 仍为必填（前端不得回退到「不传 photos」）', () => {
  const backend = readFileSync(resolve(ROOT, 'backend/handlers/warehouse.go'), 'utf8');
  const requiredPhotos = (backend.match(/Photos\s+\[\]string\s+`json:"photos" binding:"required"`/g) || []).length;
  assert.equal(requiredPhotos, 2, '后端 photos 必填口径变更时本单判定表需要同步');
});
