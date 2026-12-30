// #3820：PC 归还验收统一弹窗 + 数字金额输入 + decision 回传的源码接线守卫（static）。
//
// 运行时 DOM 行为（统一弹窗、toggle 切换、InputNumber 即时约束/错误/禁用、载荷）由
// scripts/verify-3820.mjs（R1/R2 Chromium 真实 DOM）承担；本文件只做源码结构断言与
// 可执行变异负例，避免恒绿。token 通过 VERIFY_TOKEN_FILE 交给 scripts/verify-3820.sh。
import test from 'node:test';
import assert from 'node:assert/strict';
import { appendFileSync, readFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '../..');
const MODAL_PATH = 'frontend-pc/src/components/OrderAcceptanceModal.jsx';
const PAGE_PATH = 'frontend-pc/src/pages/WarehouseManagement.jsx';
const TOKEN_FILE = process.env.VERIFY_TOKEN_FILE || '';

function emit(name, value) {
  const line = `${name}=${value}`;
  console.log(line);
  if (TOKEN_FILE) appendFileSync(TOKEN_FILE, `${line}\n`);
}

const modalSource = readFileSync(resolve(ROOT, MODAL_PATH), 'utf8');
const pageSource = readFileSync(resolve(ROOT, PAGE_PATH), 'utf8');

function codeWithoutComments(text) {
  return text
    .replace(/\/\*[\s\S]*?\*\//g, '')
    .replace(/(^|[^:])\/\/.*$/gm, '$1');
}

function modalJudgement(text) {
  const code = codeWithoutComments(text);
  const damageBlockStart = code.indexOf('acceptance-damage-amount');
  const damageBlock = damageBlockStart >= 0 ? code.slice(Math.max(0, damageBlockStart - 900), damageBlockStart + 900) : '';
  return {
    oldPassTitle: code.includes('归还验收（无损坏）'),
    oldRejectTitle: code.includes('归还验收（有损坏）'),
    unifiedTitle: code.includes("title: '归还验收'"),
    hasToggle: code.includes('acceptance-decision-toggle'),
    hasNoDamageOption: code.includes('无损坏'),
    hasDamageOption: code.includes('有损坏'),
    inputNumber: code.includes('<InputNumber') && /data-testid="acceptance-damage-amount"/.test(damageBlock),
    plainTextAmountInput: /<Input(?=[\s\n])/.test(code),
    decisionArg: /onSubmit\(files,\s*judgement\.damageAmountYuan,\s*notes\.trim\(\),\s*effectiveDecision\)/.test(code),
  };
}

function pageJudgement(text) {
  const code = codeWithoutComments(text);
  return {
    singleModal: (code.match(/<OrderAcceptanceModal\b/g) || []).length === 1,
    selectedDecisionArg: /submitAcceptance\s*=\s*async\s*\(files,\s*damageAmountYuan,\s*notes,\s*selectedDecision\)/.test(code),
    effectiveDecision: code.includes('const effectiveDecision') && /decision:\s*effectiveDecision/.test(code),
  };
}

function modalOk(j) {
  return !j.oldPassTitle
    && !j.oldRejectTitle
    && j.unifiedTitle
    && j.hasToggle
    && j.hasNoDamageOption
    && j.hasDamageOption
    && j.inputNumber
    && !j.plainTextAmountInput
    && j.decisionArg;
}

function pageOk(j) {
  return j.singleModal && j.selectedDecisionArg && j.effectiveDecision;
}

function withOldBranchTitle(text) {
  const mutated = text.replace("title: '归还验收'", "title: '归还验收（无损坏）'");
  assert.notEqual(mutated, text, '负例注入失败：未找到统一标题');
  return mutated;
}

function withPlainInput(text) {
  const mutated = text.replace('<InputNumber', '<Input');
  assert.notEqual(mutated, text, '负例注入失败：未找到 InputNumber');
  return mutated;
}

function withToggleRemoved(text) {
  const mutated = text.replaceAll('acceptance-decision-toggle', 'acceptance-decision-removed');
  assert.notEqual(mutated, text, '负例注入失败：未找到 toggle testid');
  return mutated;
}

function withDecisionArgDropped(text) {
  const needle = 'onSubmit(files, judgement.damageAmountYuan, notes.trim(), effectiveDecision)';
  assert.ok(text.includes(needle), '负例注入失败：未找到 decision 回传');
  return text.replace(needle, 'onSubmit(files, judgement.damageAmountYuan, notes.trim())');
}

test('统一弹窗：标题统一、无旧分支标题、存在 toggle 与无损坏/有损坏选项', () => {
  const j = modalJudgement(modalSource);
  assert.equal(j.unifiedTitle, true, JSON.stringify(j));
  assert.equal(j.oldPassTitle, false);
  assert.equal(j.oldRejectTitle, false);
  assert.equal(j.hasToggle, true);
  assert.equal(j.hasNoDamageOption, true);
  assert.equal(j.hasDamageOption, true);
  assert.equal(modalOk(j), true, JSON.stringify(j));
});

test('赔偿金额使用 InputNumber 而非普通文本 Input；handleOk 回传第 4 参数 decision', () => {
  const j = modalJudgement(modalSource);
  assert.equal(j.inputNumber, true, JSON.stringify(j));
  assert.equal(j.plainTextAmountInput, false, JSON.stringify(j));
  assert.equal(j.decisionArg, true, JSON.stringify(j));
});

test('父层只有一个 OrderAcceptanceModal 实例，submitAcceptance 使用 selectedDecision 构造载荷', () => {
  const j = pageJudgement(pageSource);
  assert.equal(pageOk(j), true, JSON.stringify(j));
});

test('负例 1：恢复旧分支标题 → 判据判红', () => {
  const mutated = withOldBranchTitle(modalSource);
  const detected = !modalOk(modalJudgement(mutated));
  emit('R3_NEG_UNIFIED_TITLE', detected ? 1 : 0);
  assert.equal(detected, true);
});

test('负例 2：InputNumber 换回普通文本 Input → 判据判红', () => {
  const mutated = withPlainInput(modalSource);
  const detected = !modalOk(modalJudgement(mutated));
  emit('R3_NEG_INPUT_NUMBER', detected ? 1 : 0);
  assert.equal(detected, true);
});

test('负例 3：去掉 acceptance-decision-toggle → 判据判红', () => {
  const mutated = withToggleRemoved(modalSource);
  const detected = !modalOk(modalJudgement(mutated));
  emit('R3_NEG_TOGGLE', detected ? 1 : 0);
  assert.equal(detected, true);
});

test('负例 4：去掉 decision 回传参数 → 判据判红', () => {
  const mutated = withDecisionArgDropped(modalSource);
  const detected = !modalOk(modalJudgement(mutated));
  emit('R3_NEG_DECISION_ARG', detected ? 1 : 0);
  assert.equal(detected, true);
});
