// #3567：库管工作台行内操作不再强制 prompt 序列号（纯函数 + 源码接线 + 变异负例）。
//
// 口径来源（Accepted Plan D1/D2/D3/D4/D6）：
//   * 行内「通过/拒绝」优先使用 record.instrument_sn（trim），仅在缺失/空白时 prompt 兜底；
//   * 「确认收货」不再 prompt，也不在 delivery 载荷中发送 instrument_sn；
//   * 验收弹窗只读展示订单号与乐器序列号（无可编辑 SN 控件）；
//   * 扫码验收路径显式 scanSn + closeScanOnSuccess=true 保持不变。
//
// 运行时真实 DOM（点击行内按钮 / 请求载荷 / prompt 计数）由 scripts/verify-3567.mjs（R1）承担；
// 本文件只做 `node --test` 层面的纯函数/源码接线与可假负例（static）。
import test from 'node:test';
import assert from 'node:assert/strict';
import { appendFileSync, readFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

import { resolveInspectInstrumentSn } from '../src/utils/warehouseAcceptance.js';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '../..');
const PAGE = 'frontend-pc/src/pages/WarehouseManagement.jsx';
const MODAL = 'frontend-pc/src/components/OrderAcceptanceModal.jsx';

const TOKEN_FILE = process.env.VERIFY_TOKEN_FILE || '';

function emit(name, value) {
  const line = `${name}=${value}`;
  console.log(line);
  if (TOKEN_FILE) appendFileSync(TOKEN_FILE, `${line}\n`);
}

const pageSource = readFileSync(resolve(ROOT, PAGE), 'utf8');
const modalSource = readFileSync(resolve(ROOT, MODAL), 'utf8');

function countPrompts(text) {
  return (text.match(/prompt\(/g) || []).length;
}

function region(text, startMarker, endMarker) {
  const start = text.indexOf(startMarker);
  const end = endMarker ? text.indexOf(endMarker, start + startMarker.length) : text.length;
  assert.ok(start >= 0, `缺失锚点: ${startMarker}`);
  if (endMarker) assert.ok(end > start, `缺失结束锚点: ${endMarker}`);
  return text.slice(start, end);
}

function deliveryRegion(text) {
  return region(text, 'const startDelivery =', 'const startInspect =');
}

function inspectRegion(text) {
  return region(text, 'const startInspect =', 'const submitAcceptance =');
}

function analysePage(text) {
  const delivery = deliveryRegion(text);
  const inspect = inspectRegion(text);
  const promptTotal = countPrompts(text);
  const deliveryPrompts = countPrompts(delivery);
  const inspectPrompts = countPrompts(inspect);
  const inlineCallsiteSn =
    /startInspect\(record,\s*'pass',\s*record\.instrument_sn\)/.test(text) &&
    /startInspect\(record,\s*'reject',\s*record\.instrument_sn\)/.test(text);
  const inspectFallbackSn =
    /resolveInspectInstrumentSn\(\{[\s\S]*?explicitSn:\s*instrumentSn[\s\S]*?recordSn:\s*record(?:\s*&&\s*record\.instrument_sn|\.instrument_sn)[\s\S]*?\}\)/.test(inspect);
  const scanUnchanged =
    /const scanSn = \(scanOrder\.instrument_sn \|\| ''\)\.trim\(\);/.test(text) &&
    /startInspect\(scanOrder,\s*'pass',\s*scanSn,\s*true\)/.test(text) &&
    /startInspect\(scanOrder,\s*'reject',\s*scanSn,\s*true\)/.test(text) &&
    (text.match(/disabled=\{!hasSn\}/g) || []).length >= 2;
  const modalWired =
    /<OrderAcceptanceModal[\s\S]{0,800}?instrumentSn=\{acceptance \? resolveInspectInstrumentSn\(\{[\s\S]{0,200}?explicitSn:\s*acceptance\.instrumentSn[\s\S]{0,200}?recordSn:\s*acceptance\.order && acceptance\.order\.instrument_sn[\s\S]{0,100}?\}\) : ''\}/.test(text);

  return {
    promptTotal,
    deliveryPrompts,
    inspectPrompts,
    deliveryNoPrompt: deliveryPrompts === 0 && !/instrumentSn\s*:/.test(delivery),
    promptOnlyInspect: promptTotal === 1 && inspectPrompts === 1 && deliveryPrompts === 0,
    inlineCallsiteSn,
    inspectFallbackSn,
    scanUnchanged,
    modalWired,
  };
}

function modalReadonly(modalText) {
  const hasSummary = /data-testid="acceptance-summary"/.test(modalText);
  const hasOrder = /data-testid="acceptance-order-no"/.test(modalText);
  const hasSn = /data-testid="acceptance-instrument-sn"/.test(modalText);
  const hasDescriptions = /import \{[^}]*Descriptions[^}]*\} from 'antd'/.test(modalText)
    && /<Descriptions\b/.test(modalText);
  const noSnInput = !/<Input[^>]*instrumentSn/.test(modalText)
    && !/value=\{instrumentSn\}/.test(modalText);
  const summaryStart = modalText.indexOf('data-testid="acceptance-summary"');
  const summaryRegion = summaryStart >= 0 ? modalText.slice(summaryStart, summaryStart + 1400) : '';
  const noInputInSummary = summaryStart >= 0 && !/<Input\b/.test(summaryRegion);
  return hasSummary && hasOrder && hasSn && hasDescriptions && noSnInput && noInputInSummary;
}

// 注入负例 1：确认收货恢复 prompt（回归 #3567 缺陷）。
function withDeliveryPromptAdded(text) {
  const anchor = '  const startDelivery = (record) => {\n    openAcceptance({';
  assert.ok(text.includes(anchor), '负例注入失败：startDelivery 锚点缺失');
  return text.replace(
    anchor,
    "  const startDelivery = (record) => {\n    const instrumentSn = prompt('请输入乐器序列号:');\n    if (!instrumentSn) return;\n    openAcceptance({",
  );
}

// 注入负例 2：行内「通过」调用点丢掉 record.instrument_sn 传参。
function withInlineCallsiteDropped(text) {
  const needle = "startInspect(record, 'pass', record.instrument_sn)";
  assert.ok(text.includes(needle), '负例注入失败：行内通过调用点缺失');
  return text.replace(needle, "startInspect(record, 'pass')");
}

// 注入负例 3：弹窗删掉只读 SN 节点。
function withModalSummaryDropped(text) {
  const needle = ' data-testid="acceptance-instrument-sn"';
  assert.ok(text.includes(needle), '负例注入失败：弹窗 SN 节点缺失');
  return text.replace(needle, '');
}

test('resolveInspectInstrumentSn：显式优先 / 行内回退 / 空安全', () => {
  const explicit = resolveInspectInstrumentSn({ explicitSn: '  SN-EXPLICIT  ', recordSn: 'SN-RECORD' });
  const record = resolveInspectInstrumentSn({ explicitSn: '   ', recordSn: '  SN-RECORD  ' });
  const emptyPairs = [
    resolveInspectInstrumentSn({ explicitSn: null, recordSn: undefined }),
    resolveInspectInstrumentSn({ explicitSn: '', recordSn: '   ' }),
    resolveInspectInstrumentSn(),
  ];
  const empty = emptyPairs.every((value) => value === '');
  emit('R2_RESOLVE_EXPLICIT', explicit === 'SN-EXPLICIT' ? 1 : 0);
  emit('R2_RESOLVE_RECORD', record === 'SN-RECORD' ? 1 : 0);
  emit('R2_RESOLVE_EMPTY', empty ? 1 : 0);
  assert.equal(explicit, 'SN-EXPLICIT');
  assert.equal(record, 'SN-RECORD');
  assert.equal(empty, true);
});

test('页面接线：delivery 0 prompt、全页仅 inspect 1 prompt、行内调用传 SN、扫码不变', () => {
  const a = analysePage(pageSource);
  emit('R2_DELIVERY_NO_PROMPT', a.deliveryNoPrompt ? 1 : 0);
  emit('R2_PROMPT_ONLY_INSPECT', a.promptOnlyInspect ? 1 : 0);
  emit('R2_INLINE_CALLSITE_SN', a.inlineCallsiteSn ? 1 : 0);
  emit('R2_INSPECT_FALLBACK_SN', a.inspectFallbackSn ? 1 : 0);
  emit('R2_SCAN_PATH_UNCHANGED', a.scanUnchanged ? 1 : 0);
  assert.equal(a.deliveryNoPrompt, true, JSON.stringify(a));
  assert.equal(a.promptOnlyInspect, true, JSON.stringify(a));
  assert.equal(a.inlineCallsiteSn, true, JSON.stringify(a));
  assert.equal(a.inspectFallbackSn, true, JSON.stringify(a));
  assert.equal(a.scanUnchanged, true, JSON.stringify(a));
});

test('弹窗只读摘要：订单号 + 乐器 SN，无 SN 输入控件，且父层传入 instrumentSn', () => {
  const ok = modalReadonly(modalSource) && analysePage(pageSource).modalWired;
  emit('R2_MODAL_READONLY', ok ? 1 : 0);
  assert.equal(modalReadonly(modalSource), true, 'OrderAcceptanceModal 缺只读摘要/新增可编辑 SN');
  assert.equal(analysePage(pageSource).modalWired, true, '父层未将 instrumentSn 传给 OrderAcceptanceModal');
  assert.equal(ok, true);
});

test('负例 1：delivery 恢复 prompt → 判据必须判红', () => {
  const mutated = withDeliveryPromptAdded(pageSource);
  const a = analysePage(mutated);
  const detected = a.deliveryNoPrompt === false && a.promptOnlyInspect === false;
  emit('R2_NEG_DELIVERY_PROMPT', detected ? 1 : 0);
  assert.equal(detected, true, JSON.stringify(a));
});

test('负例 2：行内调用丢掉 record.instrument_sn → 判据必须判红', () => {
  const mutated = withInlineCallsiteDropped(pageSource);
  const a = analysePage(mutated);
  const detected = a.inlineCallsiteSn === false;
  emit('R2_NEG_CALLSITE_DROP', detected ? 1 : 0);
  assert.equal(detected, true, JSON.stringify(a));
});

test('负例 3：弹窗删掉只读 SN 节点 → 判据必须判红', () => {
  const mutated = withModalSummaryDropped(modalSource);
  const detected = modalReadonly(mutated) === false;
  emit('R2_NEG_MODAL_SUMMARY_DROP', detected ? 1 : 0);
  assert.equal(detected, true);
});
