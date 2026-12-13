// #3266：发货接线与同类路径扫描（源码结构断言 = R3，Decision Lock D7 的 static 豁免）。
//
// 本文件只证明「页面源码的接线形态」：
//   * 发货分支零 prompt；同页恰好保留两处序列号 prompt（Out of Scope 清单）；
//   * 取消不发请求；4xx/5xx 与 404/409 的文案回到对话框；只有 code=20000 才关闭+刷新。
// 运行时行为（渲染 / 输入 / 点击 / 请求计数）由 scripts/verify-3266.mjs 的真实 DOM 证据
// （R1/R2）承担，静态断言不得替代它们。
//
// token 由本文件计算并通过 VERIFY_TOKEN_FILE 交给 scripts/verify-3266.sh（唯一源是计划
// 的 `## Evidence Contract`）。每条判据都配一条真实可执行的注入负例，避免恒绿。
import test from 'node:test';
import assert from 'node:assert/strict';
import { appendFileSync, readFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '../..');
const PAGE = 'frontend-pc/src/pages/WarehouseManagement.jsx';
const PREFIX_REF = 'origin/main';
const SHIPPING_START = "record.status === 'paid'";
const SHIPPING_END = "record.status === 'shipped'";
const KEPT_PROMPTS = 2; // handleInspectReturn + 「确认收货」行（Issue Out of Scope）

const TOKEN_FILE = process.env.VERIFY_TOKEN_FILE || '';

function emit(name, value) {
  const line = `${name}=${value}`;
  console.log(line);
  if (TOKEN_FILE) appendFileSync(TOKEN_FILE, `${line}\n`);
}

const source = readFileSync(resolve(ROOT, PAGE), 'utf8');

function prefixSource() {
  return execFileSync('git', ['-C', ROOT, 'show', `${PREFIX_REF}:${PAGE}`], { encoding: 'utf8' });
}

function countPrompts(text) {
  return (text.match(/prompt\(/g) || []).length;
}

// 发货分支 = 「发货」按钮所在的列表行分支（从 status==='paid' 到下一个 status==='shipped'）。
function shippingRegion(text) {
  const start = text.indexOf(SHIPPING_START);
  const end = text.indexOf(SHIPPING_END);
  assert.ok(start >= 0, `发货分支起点标记缺失：${SHIPPING_START}`);
  assert.ok(end > start, `发货分支终点标记缺失：${SHIPPING_END}`);
  return text.slice(start, end);
}

// 接线判据（逐条独立，任一不成立都不能算接线正确）。
function wiringJudgement(text) {
  const region = shippingRegion(text);
  const checks = {
    promptShip: countPrompts(region),
    opensModal: /onClick=\{\(\) => openShipping\(record\)\}/.test(region),
    noSuccessWithoutCode: /if \(!resp \|\| resp\.code !== 20000\)/.test(text),
    respErrorToDialog:
      /if \(!resp \|\| resp\.code !== 20000\)[\s\S]{0,400}?setShipError\(resolveErrorMessage\(/.test(text),
    catchErrorToDialog: /catch \(error\) \{[\s\S]{0,400}?setShipError\(userFacingErrorMessage\(error/.test(text),
    genericOnly: !/message\.error\('操作失败'\)/.test(text.split('const handleConfirmDelivery')[0]),
    successClosesAndRefreshes:
      /message\.success\('发货成功'\);[\s\S]{0,200}?setShipModalVisible\(false\);[\s\S]{0,200}?fetchOrders\(\);/.test(text),
    cancelSendsNothing:
      /const closeShipping = \(\) => \{\s*setShipModalVisible\(false\);\s*setShipError\(''\);\s*\};/.test(text),
    modalWired:
      /<ShippingModal[\s\S]{0,500}?onSubmit=\{handleUpdateShipping\}[\s\S]{0,250}?onCancel=\{closeShipping\}/.test(text),
    submittingFlag: /setShippingSubmitting\(true\)/.test(text) && /setShippingSubmitting\(false\)/.test(text),
  };
  checks.wiringOk =
    checks.promptShip === 0 &&
    checks.opensModal &&
    checks.noSuccessWithoutCode &&
    checks.respErrorToDialog &&
    checks.catchErrorToDialog &&
    checks.genericOnly &&
    checks.successClosesAndRefreshes &&
    checks.cancelSendsNothing &&
    checks.modalWired &&
    checks.submittingFlag;
  return checks;
}

// 注入负例：把源码改成「已知错误形态」，同一判据必须判红（否则判据恒绿、证据无意义）。
function withShippingPromptReinserted(text) {
  const mutated = text.replace(
    /onClick=\{\(\) => openShipping\(record\)\}/,
    "onClick={() => { openShipping(record); prompt('请输入物流单号:'); }}",
  );
  assert.notEqual(mutated, text, '负例注入失败：未找到 openShipping(record) 调用点');
  return mutated;
}

function withGenericCaughtError(text) {
  const mutated = text.replace(
    /setShipError\(userFacingErrorMessage\(error, '发货失败，请重试'\)\);/,
    "message.error('操作失败');",
  );
  assert.notEqual(mutated, text, '负例注入失败：未找到 catch 内的 setShipError 回传');
  return mutated;
}

test('发货分支零 prompt，同页恰好保留两处序列号 prompt（Out of scope 清单）', () => {
  const regionPrompts = countPrompts(shippingRegion(source));
  const totalPrompts = countPrompts(source);
  emit('R3_PROMPT_SHIP', regionPrompts);
  emit('R3_PROMPT_TOTAL', totalPrompts);
  assert.equal(regionPrompts, 0, '发货分支仍在调用 prompt()');
  assert.equal(totalPrompts, KEPT_PROMPTS, `同页 prompt 总数应为 ${KEPT_PROMPTS}（保留的序列号收集）`);
});

test('前缀锚点：origin/main 上发货分支 3 次 prompt、无 ShippingModal（红样本可复现）', () => {
  const prefix = prefixSource();
  const prefixPrompts = countPrompts(shippingRegion(prefix));
  const prefixModal = (prefix.match(/ShippingModal/g) || []).length;
  emit('R3_PREFIX_PROMPT', prefixPrompts);
  emit('R3_PREFIX_MODAL', prefixModal);
  assert.equal(prefixPrompts, 3, 'origin/main 的发货分支应有 3 次 prompt（单号/快递公司/物流费）');
  assert.equal(prefixModal, 0, 'origin/main 不应存在 ShippingModal');
});

test('接线判据全绿：取消不发请求、错误文案回对话框、仅 code=20000 才关闭+刷新', () => {
  const judgement = wiringJudgement(source);
  emit('R3_WIRING_OK', judgement.wiringOk ? 1 : 0);
  assert.equal(judgement.promptShip, 0, '发货分支仍在调用 prompt()');
  const failing = Object.entries(judgement)
    .filter(([key, value]) => key !== 'promptShip' && key !== 'wiringOk' && value !== true)
    .map(([key, value]) => `${key}=${value}`);
  assert.deepEqual(failing, [], `接线判据未通过：${JSON.stringify(judgement)}`);
  assert.equal(judgement.wiringOk, true, `接线综合判定未通过：${JSON.stringify(judgement)}`);
});

test('负例 1：发货分支重新插入 prompt → 判据必须判红', () => {
  const judgement = wiringJudgement(withShippingPromptReinserted(source));
  const detected = judgement.promptShip === 1 && judgement.wiringOk === false;
  emit('R3_NEG_PROMPT', detected ? 1 : 0);
  assert.equal(detected, true, `负例未被判红：${JSON.stringify(judgement)}`);
});

test('负例 2：catch 只弹通用「操作失败」→ 判据必须判红', () => {
  const judgement = wiringJudgement(withGenericCaughtError(source));
  const detected = judgement.catchErrorToDialog === false && judgement.genericOnly === false && judgement.wiringOk === false;
  emit('R3_NEG_ERRPASS', detected ? 1 : 0);
  assert.equal(detected, true, `负例未被判红：${JSON.stringify(judgement)}`);
});
