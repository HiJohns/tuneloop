// #3566：PC 库管工作台归还验收术语统一（无损坏 / 有损坏）静态回归守卫。
//
// 覆盖 Accepted Plan D1–D3：
//   * WarehouseManagement.jsx 的 returning 列表行与扫码验收弹窗动作按钮为
//     无损坏 / 有损坏，且不存在动作文案 通过 / 拒绝；
//   * OrderAcceptanceModal.jsx 的弹窗标题统一为 归还验收（#3820：无损坏/有损坏 在表单内
//     用 toggle 选择，不再有分支标题），主按钮为 确认验收通过 / 提交定损，文件内不得出现「拒绝」；
//   * 成功提示为无短款 / 有短款 / 有损坏三段口径，不再使用旧简写 `successText = '验收通过'`。
// 每条判据配一条真实可执行的注入负例（旧文案副本必须判红），避免恒绿。
// 运行时渲染/DOM 由 scripts/verify-3566.mjs（R1–R3）承担，本文件只作静态回归兜底。
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '../..');
const PAGE_PATH = 'frontend-pc/src/pages/WarehouseManagement.jsx';
const MODAL_PATH = 'frontend-pc/src/components/OrderAcceptanceModal.jsx';

const pageSource = readFileSync(resolve(ROOT, PAGE_PATH), 'utf8');
const modalSource = readFileSync(resolve(ROOT, MODAL_PATH), 'utf8');

function countOccurrences(text, needle) {
  return text.split(needle).length - 1;
}

function standaloneActionLabels(text) {
  const matches = text.match(/>\s*(通过|拒绝)\s*</g) || [];
  return matches.length;
}

function pageJudgement(text) {
  return {
    noDamage: countOccurrences(text, '无损坏'),
    damage: countOccurrences(text, '有损坏'),
    oldActionLabels: standaloneActionLabels(text),
    successNoShortfall: text.includes("successText = '验收通过，结算退款已自动发起'"),
    successShortfall: text.includes('已发起结算，待顾客补缴 ¥${formatCents(shortfall)}，补缴完成后订单自动完成'),
    successDamage: text.includes("successText = '已提交定损，等待顾客确认'"),
    legacyBareSuccess: /successText = '验收通过';/.test(text),
  };
}

function codeWithoutComments(text) {
  return text
    .replace(/\/\*[\s\S]*?\*\//g, '')
    .replace(/(^|[^:])\/\/.*$/gm, '$1');
}

function modalJudgement(text) {
  const code = codeWithoutComments(text);
  return {
    oldPassTitle: code.includes('归还验收（无损坏）'),
    oldRejectTitle: code.includes('归还验收（有损坏）'),
    unifiedTitle: code.includes("title: '归还验收'"),
    hasToggle: code.includes('acceptance-decision-toggle'),
    hasNoDamage: code.includes('无损坏'),
    hasDamage: code.includes('有损坏'),
    passOk: code.includes('确认验收通过'),
    rejectOk: code.includes('提交定损'),
    oldRejectWord: countOccurrences(code, '拒绝'),
  };
}

function pageOk(judgement) {
  return judgement.noDamage >= 2
    && judgement.damage >= 2
    && judgement.oldActionLabels === 0
    && judgement.successNoShortfall
    && judgement.successShortfall
    && judgement.successDamage
    && !judgement.legacyBareSuccess;
}

function modalOk(judgement) {
  return !judgement.oldPassTitle
    && !judgement.oldRejectTitle
    && judgement.unifiedTitle
    && judgement.hasToggle
    && judgement.hasNoDamage
    && judgement.hasDamage
    && judgement.passOk
    && judgement.rejectOk
    && judgement.oldRejectWord === 0;
}

test('列表行与扫码验收弹窗使用「无损坏」/「有损坏」且无动作文案通过/拒绝', () => {
  const judgement = pageJudgement(pageSource);
  assert.equal(pageOk(judgement), true, JSON.stringify(judgement));
  assert.ok(judgement.noDamage >= 2, '列表行与扫码弹窗都应出现 无损坏');
  assert.ok(judgement.damage >= 2, '列表行与扫码弹窗都应出现 有损坏');
  assert.equal(judgement.oldActionLabels, 0, '不得保留动作文案 通过/拒绝');
});

test('弹窗统一标题并含分支选择（#3820），主按钮为确认验收通过 / 提交定损，且无拒绝文案', () => {
  const judgement = modalJudgement(modalSource);
  assert.equal(modalOk(judgement), true, JSON.stringify(judgement));
  assert.equal(judgement.unifiedTitle, true);
  assert.equal(judgement.hasToggle, true);
  assert.equal(judgement.oldPassTitle, false);
  assert.equal(judgement.oldRejectTitle, false);
  assert.equal(judgement.oldRejectWord, 0, '弹窗组件内不得出现「拒绝」');
});

test('成功提示按无短款 / 有短款 / 有损坏统一口径，不再保留旧简写', () => {
  const judgement = pageJudgement(pageSource);
  assert.equal(judgement.successNoShortfall, true);
  assert.equal(judgement.successShortfall, true);
  assert.equal(judgement.successDamage, true);
  assert.equal(judgement.legacyBareSuccess, false);
});

test('负例 1：把 无损坏/有损坏 注入还原为 通过/拒绝 → 判据必须判红', () => {
  const mutated = pageSource
    .replaceAll('无损坏', '通过')
    .replaceAll('有损坏', '拒绝');
  assert.notEqual(mutated, pageSource, '负例注入失败：未找到 无损坏/有损坏');
  const judgement = pageJudgement(mutated);
  assert.equal(pageOk(judgement), false, JSON.stringify(judgement));
  assert.ok(judgement.oldActionLabels > 0, '旧动作文案必须被判据捕获');
});

test('负例 2：注入旧分支标题（归还验收（无损坏））→ 统一弹窗判据必须判红', () => {
  const mutated = modalSource.replace("title: '归还验收'", "title: '归还验收（无损坏）'");
  assert.notEqual(mutated, modalSource, '负例注入失败：未找到统一弹窗标题');
  const judgement = modalJudgement(mutated);
  assert.equal(modalOk(judgement), false, JSON.stringify(judgement));
  assert.equal(judgement.oldPassTitle, true);
});

test('负例 3：恢复旧成功文案 `验收通过` → 判据必须判红', () => {
  const mutated = pageSource.replace(
    "successText = '验收通过，结算退款已自动发起';",
    "successText = '验收通过';",
  );
  assert.notEqual(mutated, pageSource, '负例注入失败：未找到无短款成功文案');
  const judgement = pageJudgement(mutated);
  assert.equal(pageOk(judgement), false, JSON.stringify(judgement));
  assert.equal(judgement.legacyBareSuccess, true);
});
