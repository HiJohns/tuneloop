// #3781 R3：PC 分账配置页面接线守卫（源码结构断言 + 注入负例，node --test）。
// 真实页面必须：使用 InputNumber（min/max/step/%/placeholder/testid）+ rules/validator
// 单一来源 + 启用开关标签/说明常量引用；页面不得内联重复文案；#2841/#3330 成功判定
// `resp.code !== 20000` 计数保持 2。对真实源码与合成缺陷片段同时求值，证明可证伪。
import test from 'node:test';
import assert from 'node:assert/strict';
import { appendFileSync, readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const TOKEN_FILE = process.env.VERIFY_TOKEN_FILE || '';

function emit(name, value) {
  const line = `${name}=${value}`;
  console.log(line);
  if (TOKEN_FILE) appendFileSync(TOKEN_FILE, `${line}\n`);
}

const here = dirname(fileURLToPath(import.meta.url));
const PAGE = readFileSync(join(here, '../src/pages/MerchantManagement.jsx'), 'utf8');
const FORM_UTIL = readFileSync(join(here, '../src/utils/settlementForm.js'), 'utf8');

const RANGE_LITERAL = '分账比例必须为 0–100 的数字';
const HINT_LITERAL = '仅启用后参与分账；关闭保留配置但暂不生效';

function ratioFormBlock(src) {
  const start = src.indexOf('name="profit_share_ratio"');
  if (start === -1) return '';
  const end = src.indexOf('</Form.Item>', start);
  return end === -1 ? '' : src.slice(start, end);
}

function switchFormBlock(src) {
  const start = src.indexOf('name="is_enabled"');
  if (start === -1) return '';
  const end = src.indexOf('</Form.Item>', start);
  return end === -1 ? '' : src.slice(start, end);
}

export function evaluateWiring(src) {
  const ratio = ratioFormBlock(src);
  const sw = switchFormBlock(src);
  const importsForm = /from\s+['"]\.\.\/utils\/settlementForm['"]/.test(src);
  const usesInputNumber = ratio.includes('<InputNumber')
    && ratio.includes('min={SETTLEMENT_RATIO_MIN}')
    && ratio.includes('max={SETTLEMENT_RATIO_MAX}')
    && ratio.includes('step={1}')
    && ratio.includes('addonAfter="%"')
    && ratio.includes('placeholder="0–100"')
    && ratio.includes('data-testid="settlement-ratio-input"');
  const usesValidator = ratio.includes('settlementRatioValidatorRule()')
    && ratio.includes('SETTLEMENT_RATIO_REQUIRED_MESSAGE');
  const hintWired = sw.includes('label="启用分账配置"')
    && sw.includes('{SETTLEMENT_ENABLED_HINT}')
    && sw.includes('data-testid="settlement-enabled-hint"');
  const hintSingleSource = importsForm
    && !src.includes(RANGE_LITERAL)
    && !src.includes(HINT_LITERAL)
    && FORM_UTIL.includes(RANGE_LITERAL)
    && FORM_UTIL.includes(HINT_LITERAL);
  const oldJudgeCount = src.split('resp.code !== 20000').length - 1;
  const successJudgePreserved = oldJudgeCount === 2;
  return {
    usesInputNumber,
    usesValidator,
    hintWired,
    hintSingleSource,
    successJudgePreserved,
  };
}

test('real page wires InputNumber + validator + switch hint from single source', () => {
  const ev = evaluateWiring(PAGE);
  emit('R3_PAGE_USES_INPUT_NUMBER', ev.usesInputNumber ? 1 : 0);
  emit('R3_PAGE_USES_VALIDATOR', ev.usesValidator ? 1 : 0);
  emit('R3_PAGE_HINT_WIRED', ev.hintWired ? 1 : 0);
  emit('R3_HINT_SINGLE_SOURCE', ev.hintSingleSource ? 1 : 0);
  assert.equal(ev.usesInputNumber, true, 'ratio control must be InputNumber with min/max/step/%/placeholder/testid');
  assert.equal(ev.usesValidator, true, 'ratio Form.Item must wire required + settlementRatioValidatorRule()');
  assert.equal(ev.hintWired, true, 'is_enabled Switch must use 启用分账配置 label + SETTLEMENT_ENABLED_HINT extra');
  assert.equal(ev.hintSingleSource, true, 'messages must live only in settlementForm.js, not duplicated in page');
  assert.equal(ev.successJudgePreserved, true, '#2841/#3330 resp.code !== 20000 count must remain 2');
  assert.equal(ev.usesValidator, true);
});

test('injected negative: plain Input without validator / duplicated hint literal must be rejected', () => {
  const missingInputNumber = PAGE.replace('<InputNumber', '<Input');
  const ev1 = evaluateWiring(missingInputNumber);
  assert.equal(ev1.usesInputNumber, false);

  const missingValidator = PAGE.replace('settlementRatioValidatorRule()', '');
  const ev2 = evaluateWiring(missingValidator);
  assert.equal(ev2.usesValidator, false);

  const duplicatedHint = PAGE.replace('{SETTLEMENT_ENABLED_HINT}', `"${HINT_LITERAL}"`);
  const ev3 = evaluateWiring(duplicatedHint);
  assert.equal(ev3.hintWired, false);
  assert.equal(ev3.hintSingleSource, false);
});

test('helper module defines the single-source constants/validator', () => {
  assert.match(FORM_UTIL, /export const SETTLEMENT_RATIO_RANGE_MESSAGE = '分账比例必须为 0–100 的数字'/);
  assert.match(FORM_UTIL, /export const SETTLEMENT_ENABLED_HINT = '仅启用后参与分账；关闭保留配置但暂不生效'/);
  assert.match(FORM_UTIL, /export function settlementRatioError/);
  assert.match(FORM_UTIL, /export function settlementRatioValidatorRule/);
});
