#!/usr/bin/env node
// #3267 — 库管工作台「确认收货 / 归还验收」的真实 DOM 证据（R1 渲染 / R2 交互）。
//
// 为什么需要它：`frontend-pc` 没有 jsdom / @testing-library / vitest（package.json 只有
// dev/build/preview/lint），所以「弹窗真的渲染出照片控件」「无照片真的 0 请求」
// 「拒绝分支真的把 500 元交给上层」这类用户面断言不能靠源码 grep。这里沿用本仓既定做法
// （scripts/verify-3266.mjs）：用 esbuild 打包**真实组件**（含 antd），在 headless Chromium
// 中渲染并驱动，测量值以 base64 快照回传给调用方。
//
// 用法（由 scripts/verify-3267.sh 调用）：
//   node scripts/verify-3267.mjs render    → 夹具 A（确认收货）/ B（验收拒绝）/ C（后端错误文案）
//   node scripts/verify-3267.mjs interact  → 无照片 / 选 1 张 / 拒绝缺金额 / 金额 500 / 取消
//
// 输出：写入 $VERIFY_OUT 指定的 JSON（测量值），退出码 0 = 测量完成（断言判定在 runner 里）。
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const MODE = process.argv[2];
if (MODE !== 'render' && MODE !== 'interact') {
  console.error('usage: node scripts/verify-3267.mjs <render|interact>');
  process.exit(2);
}

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PC = resolve(ROOT, 'frontend-pc');
const OUT_DIR = resolve(ROOT, 'tmp/verify-3267', MODE);
const PLANT_COMPONENT = 'frontend-pc/src/components/__plant_3267_modal.jsx';
const PLANT_ABS = resolve(ROOT, PLANT_COMPONENT);
const ORDER_DELIVERY = 'YL20261208-001';
const ORDER_INSPECT = 'YL20261208-002';
const ORDER_ERROR = 'YL20261208-003';
const BACKEND_MESSAGE = '参数不合法：照片不能为空';
const VIRTUAL_TIME_BUDGET = 20000;

mkdirSync(OUT_DIR, { recursive: true });

function findChrome() {
  const base = resolve(process.env.HOME || '/root', '.cache/ms-playwright');
  if (!existsSync(base)) return null;
  const dirs = readdirSync(base);
  const ordered = [
    ...dirs.filter((d) => d.startsWith('chromium_headless_shell-')),
    ...dirs.filter((d) => d.startsWith('chromium-')),
  ];
  for (const dir of ordered) {
    for (const rel of [
      'chrome-headless-shell-linux64/chrome-headless-shell',
      'chrome-linux/chrome',
      'chrome-linux64/chrome',
    ]) {
      const candidate = resolve(base, dir, rel);
      if (existsSync(candidate)) return candidate;
    }
  }
  return null;
}

const CHROME = findChrome();
if (!CHROME) {
  console.error('CHROMIUM_NOT_FOUND');
  process.exit(2);
}

// 页面内的公共前缀：错误收集、提交/取消计数桩、文件注入、base64 结果发布。
const PAGE_PRELUDE = `
const ERRORS = [];
window.addEventListener('error', (event) => ERRORS.push(String((event && event.message) || event)));
window.addEventListener('unhandledrejection', (event) => ERRORS.push(String((event && event.reason) || event)));
const SUBMISSIONS = [];
const CANCELS = [];
const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
function encode64(text) {
  const bytes = new TextEncoder().encode(text);
  let binary = '';
  const chunk = 0x8000;
  for (let i = 0; i < bytes.length; i += chunk) {
    binary += String.fromCharCode.apply(null, bytes.subarray(i, i + chunk));
  }
  return btoa(binary);
}
function publish(payload) {
  const pre = document.createElement('pre');
  pre.id = 'result';
  pre.textContent = encode64(JSON.stringify(payload));
  document.body.appendChild(pre);
}
function acceptance(props) {
  return React.createElement(OrderAcceptanceModal, Object.assign({
    open: true,
    submitting: false,
    errorMessage: '',
    onSubmit: (files, amount, notes) => SUBMISSIONS.push({
      files: files ? files.length : 0,
      amount: amount === undefined ? null : amount,
      notes: notes === undefined ? null : notes,
    }),
    onCancel: () => CANCELS.push(Date.now()),
  }, props));
}
function footerButtons() {
  const buttons = Array.from(document.querySelectorAll('.ant-modal-footer button'));
  const normalize = (text) => (text || '').replace(/\\s+/g, '');
  return { buttons, normalize };
}
function okButton(okText) {
  const { buttons, normalize } = footerButtons();
  return buttons.find((b) => normalize(b.textContent) === normalize(okText)) || null;
}
function cancelButton() {
  const { buttons, normalize } = footerButtons();
  return buttons.find((b) => normalize(b.textContent) === '取消') || null;
}
function injectFile(input) {
  const file = new File([new Uint8Array([1, 2, 3])], 'receipt.jpg', { type: 'image/jpeg' });
  const data = new DataTransfer();
  data.items.add(file);
  input.files = data.files;
  input.dispatchEvent(new Event('change', { bubbles: true }));
}
function setInputValue(selector, value) {
  const el = document.querySelector(selector);
  if (!el) throw new Error('missing input: ' + selector);
  const setter = Object.getOwnPropertyDescriptor(window.HTMLInputElement.prototype, 'value').set;
  setter.call(el, value);
  el.dispatchEvent(new Event('input', { bubbles: true }));
}
function alertText(html) {
  const index = String(html).indexOf('data-testid="acceptance-error"');
  if (index < 0) return '';
  const region = String(html).slice(index, index + 3000);
  const match = region.match(/ant-alert-message[^>]*>([\\s\\S]*?)<\\/div>/);
  return match ? match[1].replace(/<[^>]+>/g, '').trim() : '';
}
`;

const RENDER_BODY = `
async function main() {
  const root = createRoot(document.getElementById('root'));
  const snapshot = {};
  root.render(acceptance({
    mode: 'delivery', decision: 'pass', orderNo: ${JSON.stringify(ORDER_DELIVERY)},
  }));
  await wait(800);
  snapshot.a = document.body.innerHTML;
  root.unmount();
  await wait(300);

  const rootB = createRoot(document.getElementById('root'));
  rootB.render(acceptance({
    mode: 'inspect', decision: 'reject', orderNo: ${JSON.stringify(ORDER_INSPECT)},
  }));
  await wait(800);
  snapshot.b = document.body.innerHTML;
  rootB.unmount();
  await wait(300);

  const rootC = createRoot(document.getElementById('root'));
  rootC.render(acceptance({
    mode: 'inspect', decision: 'pass', orderNo: ${JSON.stringify(ORDER_ERROR)},
    errorMessage: ${JSON.stringify(BACKEND_MESSAGE)},
  }));
  await wait(800);
  snapshot.c = document.body.innerHTML;
  publish({
    htmlA: snapshot.a,
    htmlB: snapshot.b,
    htmlC: snapshot.c,
    errors: ERRORS,
  });
}
main();
`;

const INTERACT_BODY = `
async function main() {
  const result = {
    renderErrors: ERRORS,
    noPhoto: {},
    withPhoto: {},
    reject: {},
    cancel: {},
  };

  // 场景 1/2：确认收货（delivery）—— 无照片拒发、选 1 张后提交、取消不提交。
  const root = createRoot(document.getElementById('root'));
  root.render(acceptance({ mode: 'delivery', decision: 'pass', orderNo: ${JSON.stringify(ORDER_DELIVERY)} }));
  await wait(800);

  const ok = okButton('确认收货');
  const cancel = cancelButton();
  if (!ok || !cancel) {
    publish({ error: 'footer-buttons-missing', result, errors: ERRORS });
    return;
  }

  ok.click();
  await wait(400);
  result.noPhoto.calls = SUBMISSIONS.length;
  result.noPhoto.disabled = okButton('确认收货') ? okButton('确认收货').disabled === true : null;

  const input = document.querySelector('[data-testid="acceptance-photo-input"]');
  if (!input) {
    publish({ error: 'photo-input-missing', result, errors: ERRORS });
    return;
  }
  injectFile(input);
  await wait(400);
  const okAfterPick = okButton('确认收货');
  okAfterPick.click();
  await wait(400);
  result.withPhoto.calls = SUBMISSIONS.length;
  const first = SUBMISSIONS[SUBMISSIONS.length - 1] || {};
  result.withPhoto.files = first.files === undefined ? null : first.files;
  result.withPhoto.amount = first.amount === undefined ? null : first.amount;

  const beforeCancel = SUBMISSIONS.length;
  cancelButton().click();
  await wait(400);
  result.cancel.calls = SUBMISSIONS.length - beforeCancel;
  result.cancel.count = CANCELS.length;

  root.unmount();
  await wait(400);

  // 场景 3：归还验收-拒绝（inspect/reject）—— 有照片但缺金额仍不允许提交；填 500 后提交。
  const rootB = createRoot(document.getElementById('root'));
  rootB.render(acceptance({ mode: 'inspect', decision: 'reject', orderNo: ${JSON.stringify(ORDER_INSPECT)} }));
  await wait(800);

  const inputB = document.querySelector('[data-testid="acceptance-photo-input"]');
  if (!inputB) {
    publish({ error: 'photo-input-missing-reject', result, errors: ERRORS });
    return;
  }
  injectFile(inputB);
  await wait(400);

  const okBefore = SUBMISSIONS.length;
  const rejectOk = okButton('提交定损');
  result.reject.noAmountDisabled = rejectOk ? rejectOk.disabled === true : null;
  if (rejectOk) rejectOk.click();
  await wait(400);
  result.reject.callsWithoutAmount = SUBMISSIONS.length - okBefore;

  setInputValue('[data-testid="acceptance-damage-amount"]', '500');
  await wait(300);
  const rejectOkAfter = okButton('提交定损');
  if (!rejectOkAfter) {
    publish({ error: 'reject-ok-missing', result, errors: ERRORS });
    return;
  }
  rejectOkAfter.click();
  await wait(400);
  result.reject.callsTotal = SUBMISSIONS.length;
  const last = SUBMISSIONS[SUBMISSIONS.length - 1] || {};
  result.reject.amount = last.amount === undefined ? null : last.amount;

  publish({ result, errors: ERRORS, submissions: SUBMISSIONS });
}
main();
`;

function entrySource(componentImport, body) {
  return [
    "import React from 'react';",
    "import { createRoot } from 'react-dom/client';",
    `import OrderAcceptanceModal from ${JSON.stringify(componentImport)};`,
    PAGE_PRELUDE,
    body,
  ].join('\n');
}

async function bundle(entry, outfile) {
  await build({
    stdin: { contents: entry, resolveDir: PC, loader: 'jsx' },
    bundle: true,
    outfile,
    platform: 'browser',
    format: 'iife',
    jsx: 'automatic',
    define: { 'process.env.NODE_ENV': '"production"' },
    logLevel: 'silent',
  });
}

function writePage(name, bundleFile) {
  const html = [
    '<!doctype html><html><body><div id="root"></div>',
    `<script src="${bundleFile}"></script>`,
    '</body></html>',
  ].join('');
  const file = resolve(OUT_DIR, `${name}.html`);
  writeFileSync(file, html);
  return file;
}

function runChromium(pageFile) {
  const dump = execFileSync(
    CHROME,
    [
      '--headless=new',
      '--no-sandbox',
      '--disable-gpu',
      '--disable-dev-shm-usage',
      `--virtual-time-budget=${VIRTUAL_TIME_BUDGET}`,
      '--dump-dom',
      `file://${pageFile}`,
    ],
    { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 },
  );
  const match = dump.match(/<pre id="result">([^<]*)<\/pre>/);
  if (!match) {
    // 页面可能在挂载阶段抛错：把 dump 头部留给调用方诊断，但不得写进 artifact。
    throw new Error(`RESULT_NODE_MISSING: ${dump.slice(0, 400).replace(/\s+/g, ' ')}`);
  }
  return JSON.parse(Buffer.from(match[1], 'base64').toString('utf8'));
}

function occurrence(haystack, needle) {
  return String(haystack).split(needle).length - 1;
}

function titleOf(html) {
  const match = String(html).match(/<div class="ant-modal-title"[^>]*>([^<]*)<\/div>/);
  return match ? match[1].trim() : '';
}

function alertTextOf(html) {
  const text = String(html);
  const index = text.indexOf('data-testid="acceptance-error"');
  if (index < 0) return '';
  const region = text.slice(index, index + 3000);
  const match = region.match(/ant-alert-message[^>]*>([\s\S]*?)<\/div>/);
  return match ? match[1].replace(/<[^>]+>/g, '').trim() : '';
}

// 负例副本：删掉错误 Alert 节点（R1）。
function plantWithoutAlert(original) {
  const block = /[ \t]*\{errorMessage \? \(\n[\s\S]*?data-testid="acceptance-error"[\s\S]*?\) : null\}\n/;
  if (!block.test(original)) {
    throw new Error('PLANT_ANCHOR_MISSING: Alert 节点定位失败，无法构造 R1 负例');
  }
  return original.replace(block, '');
}

// 负例副本：同时删掉提交门与禁用门（R2）——只删门不禁用时点击不会触发 onClick。
function plantWithoutGate(original) {
  const gate = '    if (!judgement.ok) return;\n';
  const disabled = '      okButtonProps={{ disabled: !judgement.ok }}\n';
  if (!original.includes(gate) || !original.includes(disabled)) {
    throw new Error('PLANT_ANCHOR_MISSING: 校验门/禁用门定位失败，无法构造 R2 负例');
  }
  return original.replace(gate, '').replace(disabled, '');
}

async function runRender() {
  const bundleFile = resolve(OUT_DIR, 'bundle-main.js');
  await bundle(entrySource('./src/components/OrderAcceptanceModal', RENDER_BODY), bundleFile);

  const page = writePage('render', './bundle-main.js');
  const main = runChromium(page);
  const htmlA = main.htmlA || '';
  const htmlB = main.htmlB || '';
  const htmlC = main.htmlC || '';

  const titleA = titleOf(htmlA);
  const titleB = titleOf(htmlB);
  const titleOk = titleA.includes('确认收货') && titleA.includes(ORDER_DELIVERY)
    && titleB.includes('归还验收') && titleB.includes(ORDER_INSPECT);

  const original = readFileSync(resolve(PC, 'src/components/OrderAcceptanceModal.jsx'), 'utf8');
  writeFileSync(PLANT_ABS, plantWithoutAlert(original));
  const plantBundle = resolve(OUT_DIR, 'bundle-plant-r1.js');
  await bundle(
    entrySource('../frontend-pc/src/components/__plant_3267_modal', RENDER_BODY),
    plantBundle,
  );
  const plant = runChromium(writePage('render-plant', './bundle-plant-r1.js'));
  const plantHtmlC = plant.htmlC || '';
  const plantDetected = alertTextOf(plantHtmlC) !== BACKEND_MESSAGE
    && !plantHtmlC.includes('data-testid="acceptance-error"');

  const combined = htmlA + htmlB + htmlC;
  const alertText = alertTextOf(htmlC);
  const primaryButton = (htmlA.match(/<button[^>]*ant-btn-primary[^>]*>/) || [''])[0];
  const okDisabledCount = /disabled/.test(primaryButton) ? 1 : 0;

  if (process.env.VERIFY_DEBUG) {
    writeFileSync(resolve(OUT_DIR, 'snapshot-a.html'), htmlA);
    writeFileSync(resolve(OUT_DIR, 'snapshot-b.html'), htmlB);
    writeFileSync(resolve(OUT_DIR, 'snapshot-c.html'), htmlC);
  }

  return {
    measurements: {
      R1_TITLE: titleOk ? 1 : 0,
      R1_PHOTO_INPUT: occurrence(htmlA, 'data-testid="acceptance-photo-input"'),
      R1_PHOTO_HINT: htmlA.includes('必填，至少 1 张') ? 1 : 0,
      R1_SUBMIT_DISABLED: okDisabledCount >= 1 ? 1 : 0,
      R1_DISABLED_REASON: htmlA.includes('请先至少上传 1 张照片') ? 1 : 0,
      R1_ERROR_ALERT: alertText === BACKEND_MESSAGE ? 1 : 0,
      R1_GENERIC_FALLBACK: (combined.includes('确认失败') || combined.includes('操作失败')) ? 1 : 0,
      R1_PLANT_ALERT: plantDetected ? 1 : 0,
    },
    details: {
      titleA,
      titleB,
      alertText,
      renderErrors: main.errors || [],
      snapshotBytes: { a: htmlA.length, b: htmlB.length, c: htmlC.length },
    },
  };
}

async function runInteract() {
  const mainBundle = resolve(OUT_DIR, 'bundle-interact.js');
  await bundle(entrySource('./src/components/OrderAcceptanceModal', INTERACT_BODY), mainBundle);
  const main = runChromium(writePage('interact', './bundle-interact.js'));
  if (main.error) throw new Error(`HARNESS_ABORT: ${main.error}`);

  const result = main.result || {};

  // 负例：删掉提交门与禁用门（植入副本）→ 无照片点击必然变成 1 次提交。
  const original = readFileSync(resolve(PC, 'src/components/OrderAcceptanceModal.jsx'), 'utf8');
  writeFileSync(PLANT_ABS, plantWithoutGate(original));
  const plantBundle = resolve(OUT_DIR, 'bundle-plant.js');
  await bundle(
    entrySource('../frontend-pc/src/components/__plant_3267_modal', INTERACT_BODY),
    plantBundle,
  );
  const plant = runChromium(writePage('interact-plant', './bundle-plant.js'));
  const plantNoPhotoCalls = plant && plant.result && plant.result.noPhoto
    ? plant.result.noPhoto.calls
    : null;
  const plantedDetected = plantNoPhotoCalls === 1;

  return {
    measurements: {
      R2_RENDER_ERRORS: (main.errors || []).length,
      R2_NOPHOTO_CALLS: result.noPhoto ? result.noPhoto.calls : null,
      R2_NOPHOTO_DISABLED: result.noPhoto && result.noPhoto.disabled === true ? 1 : 0,
      R2_WITH_PHOTO_CALLS: result.withPhoto ? result.withPhoto.calls : null,
      R2_WITH_PHOTO_FILES: result.withPhoto && result.withPhoto.files === 1 ? 1 : 0,
      R2_DELIVERY_AMOUNT: result.withPhoto && typeof result.withPhoto.amount === 'number' ? result.withPhoto.amount : null,
      R2_REJECT_NOAMT_DISABLED: result.reject && result.reject.noAmountDisabled === true ? 1 : 0,
      R2_REJECT_WITH_AMOUNT_CALLS: result.reject ? result.reject.callsTotal : null,
      R2_REJECT_AMOUNT: result.reject && typeof result.reject.amount === 'number' ? result.reject.amount : null,
      R2_CANCEL_CALLS: result.cancel ? result.cancel.calls : null,
      R2_PLANT_GATE: plantedDetected ? 1 : 0,
    },
    details: {
      result,
      plantNoPhotoCalls,
      mainErrors: main.errors || [],
      plantErrors: (plant && plant.errors) || [],
    },
  };
}

function cleanup() {
  if (existsSync(PLANT_ABS)) rmSync(PLANT_ABS, { force: true });
}

let result;
try {
  result = MODE === 'render' ? await runRender() : await runInteract();
} catch (error) {
  cleanup();
  console.error(`HARNESS_FAILED: ${error && error.message ? error.message : error}`);
  const out = process.env.VERIFY_OUT;
  if (out) writeFileSync(out, JSON.stringify({ ok: false, measurements: {}, details: { error: String(error) } }));
  process.exit(1);
}
cleanup();

const out = process.env.VERIFY_OUT;
if (out) {
  writeFileSync(out, JSON.stringify({ ok: true, mode: MODE, measurements: result.measurements, details: result.details }));
}
console.log(`HARNESS_OK mode=${MODE}`);
for (const [key, value] of Object.entries(result.measurements)) {
  console.log(`${key}=${value}`);
}
console.log(`DETAILS=${JSON.stringify(result.details)}`);
