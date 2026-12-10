#!/usr/bin/env node
// #3266 — 发货表单的真实 DOM 证据（R1 渲染 / R2 交互）。
//
// 为什么需要它：`frontend-pc` 没有 jsdom / @testing-library / vitest（package.json 只有
// dev/build/preview/lint），所以「对话框真的渲染出 3 个字段」「空提交真的 0 请求」这类
// 用户面断言不能靠源码 grep。这里沿用本仓既定的运行时做法（scripts/verify-2404.mjs）：
// 用 esbuild 打包**真实组件**（含 antd），在 headless Chromium 中渲染并驱动，
// 结果以 base64 快照回传给调用方。
//
// 用法（由 scripts/verify-3266.sh 调用）：
//   node scripts/verify-3266.mjs render    → 夹具 A（无错误）/ B（后端核身文案）渲染快照
//   node scripts/verify-3266.mjs interact   → 空提交 / 有效提交 / 取消 的调用计数与载荷
//
// 输出：写入 $VERIFY_OUT 指定的 JSON（测量值），退出码 0 = 测量完成且断言成立。
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const MODE = process.argv[2];
if (MODE !== 'render' && MODE !== 'interact') {
  console.error('usage: node scripts/verify-3266.mjs <render|interact>');
  process.exit(2);
}

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PC = resolve(ROOT, 'frontend-pc');
const OUT_DIR = resolve(ROOT, 'tmp/verify-3266', MODE);
const PLANT_COMPONENT = 'frontend-pc/src/components/__plant_3266_modal.jsx';
const PLANT_ABS = resolve(ROOT, PLANT_COMPONENT);
const ORDER_NO = 'YL20261207-002';
const ID_VERIFY_MESSAGE = '用户未完成实名核身，请联系平台运营完成审核';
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

// 页面内的公共前缀：错误收集、提交/取消计数桩、base64 结果发布。
const PAGE_PRELUDE = `
const ORDER = { id: 'o1', order_no: ${JSON.stringify(ORDER_NO)} };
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
function ship(props) {
  return React.createElement(ShippingModal, Object.assign({
    open: true,
    order: ORDER,
    submitting: false,
    errorMessage: '',
    onSubmit: (payload) => SUBMISSIONS.push(payload === undefined ? null : payload),
    onCancel: () => CANCELS.push(Date.now()),
  }, props));
}
`;

const RENDER_BODY = `
async function main() {
  const fixture = window.__FIXTURE || 'a';
  const root = createRoot(document.getElementById('root'));
  root.render(ship({ errorMessage: fixture === 'b' ? ${JSON.stringify(ID_VERIFY_MESSAGE)} : '' }));
  await wait(800);
  const html = document.body.innerHTML;
  publish({ fixture: fixture, html: html, errors: ERRORS });
}
main();
`;

const INTERACT_BODY = `
async function main() {
  const root = createRoot(document.getElementById('root'));
  root.render(ship({}));
  await wait(800);

  const buttons = Array.from(document.querySelectorAll('.ant-modal-footer button'));
  const normalize = (text) => (text || '').replace(/\\s+/g, '');
  const okBtn = buttons.find((b) => normalize(b.textContent) === '提交发货');
  const cancelBtn = buttons.find((b) => normalize(b.textContent) === '取消');
  if (!okBtn || !cancelBtn) {
    publish({ error: 'footer-buttons-missing', buttons: buttons.map((b) => (b.textContent || '').trim()), errors: ERRORS });
    return;
  }
  const explainErrors = () => document.querySelectorAll('.ant-form-item-explain-error').length;

  // 1) 空提交：必须就地失败、0 请求
  okBtn.click();
  await wait(500);
  const emptyCalls = SUBMISSIONS.length;
  const emptyErrors = explainErrors();

  // 2) 有效输入（含首尾空白、物流费留空）→ 恰好 1 次提交，载荷去空白且费用为 0
  const setValue = (selector, value) => {
    const el = document.querySelector(selector);
    if (!el) throw new Error('missing input: ' + selector);
    const setter = Object.getOwnPropertyDescriptor(window.HTMLInputElement.prototype, 'value').set;
    setter.call(el, value);
    el.dispatchEvent(new Event('input', { bubbles: true }));
  };
  setValue('#tracking_number', '  341253123341234  ');
  setValue('#company', ' 顺丰 ');
  setValue('#shipping_fee', '');
  await wait(300);

  okBtn.click();
  await wait(500);
  const validCalls = SUBMISSIONS.length;
  const lastPayload = SUBMISSIONS[SUBMISSIONS.length - 1] || null;
  const errorsAfterValid = explainErrors();

  // 3) 取消：不得产生请求
  const beforeCancel = SUBMISSIONS.length;
  cancelBtn.click();
  await wait(400);
  const cancelDelta = SUBMISSIONS.length - beforeCancel;

  publish({
    emptyCalls: emptyCalls,
    emptyErrors: emptyErrors,
    validCalls: validCalls,
    lastPayload: lastPayload,
    errorsAfterValid: errorsAfterValid,
    cancelDelta: cancelDelta,
    cancels: CANCELS.length,
    errors: ERRORS,
  });
}
main();
`;

function entrySource(componentImport, body) {
  return [
    "import React from 'react';",
    "import { createRoot } from 'react-dom/client';",
    `import ShippingModal from ${JSON.stringify(componentImport)};`,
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

function writePage(name, bundleFile, fixture) {
  const html = [
    '<!doctype html><html><body><div id="root"></div>',
    `<script>window.__FIXTURE=${JSON.stringify(fixture)};</script>`,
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
  const parts = String(haystack).split(needle);
  return parts.length - 1;
}

function countInputs(html) {
  return (String(html).match(/<input\b/g) || []).length;
}

async function runRender() {
  const bundleFile = resolve(OUT_DIR, 'bundle-main.js');
  await bundle(entrySource('./src/components/ShippingModal', RENDER_BODY), bundleFile);

  const pageA = writePage('fixture-a', './bundle-main.js', 'a');
  const pageB = writePage('fixture-b', './bundle-main.js', 'b');
  const a = runChromium(pageA);
  const b = runChromium(pageB);

  // R1 负例（真实执行）：删掉错误 Alert 节点（植入副本）后，同一断言必须判红——
  // 即夹具 B 的核身文案不再出现在 DOM 中。
  const original = readFileSync(resolve(PC, 'src/components/ShippingModal.jsx'), 'utf8');
  const alertBlock = /[ \t]*\{errorMessage \? \(\n[\s\S]*?data-testid="shipping-error"[\s\S]*?\) : null\}\n/;
  if (!alertBlock.test(original)) {
    throw new Error('PLANT_ANCHOR_MISSING: Alert 节点定位失败，无法构造 R1 负例');
  }
  writeFileSync(PLANT_ABS, original.replace(alertBlock, ''));
  const plantBundle = resolve(OUT_DIR, 'bundle-plant-r1.js');
  await bundle(entrySource('../frontend-pc/src/components/__plant_3266_modal', RENDER_BODY), plantBundle);
  const plantPage = writePage('fixture-plant', './bundle-plant-r1.js', 'b');
  const plant = runChromium(plantPage);
  const plantHtml = plant.html || '';
  const plantDetected = !plantHtml.includes(ID_VERIFY_MESSAGE) && !plantHtml.includes('data-testid="shipping-error"');

  const htmlA = a.html || '';
  const htmlB = b.html || '';
  if (process.env.VERIFY_DEBUG) {
    writeFileSync(resolve(OUT_DIR, 'snapshot-a.html'), htmlA);
    writeFileSync(resolve(OUT_DIR, 'snapshot-b.html'), htmlB);
  }
  const titleRe = /<div class="ant-modal-title"[^>]*>([^<]*)<\/div>/;
  const titleMatchA = htmlA.match(titleRe);
  const titleMatchB = htmlB.match(titleRe);
  const titleText = titleMatchA ? titleMatchA[1].trim() : '';

  const alertMatch = htmlB.match(/<div data-testid="shipping-error"[^>]*>([\s\S]*?)<\/div>\s*<form/);
  const alertText = alertMatch ? alertMatch[1].replace(/<[^>]+>/g, '').trim() : '';

  const labels = ['物流单号', '快递公司', '物流费'];
  const labelsPresent = labels.filter((label) => htmlA.includes(label)).length;

  return {
    chromeExit: 0,
    measurements: {
      R1_TITLE: titleText.includes('发货') && titleText.includes(ORDER_NO) && Boolean(titleMatchB) ? 1 : 0,
      R1_FIELDS: countInputs(htmlA),
      R1_LABELS: labelsPresent,
      R1_SUBMIT: occurrence(htmlA, '提交发货'),
      R1_CANCEL: (htmlA.match(/取\s*消/g) || []).length,
      R1_FEE_HINT: htmlA.includes('无运费可留空') ? 1 : 0,
      R1_ERROR_ALERT: alertText === ID_VERIFY_MESSAGE ? 1 : 0,
      R1_GENERIC_FALLBACK: occurrence(htmlA + htmlB, '操作失败') === 0 ? 0 : 1,
      R1_PLANT_ALERT: plantDetected ? 1 : 0,
    },
    details: {
      titleText,
      alertText,
      renderErrorsA: a.errors || [],
      renderErrorsB: b.errors || [],
      snapshotABytes: htmlA.length,
      plantAlertVisible: plantHtml.includes(ID_VERIFY_MESSAGE),
    },
  };
}

async function runInteract() {
  const mainBundle = resolve(OUT_DIR, 'bundle-interact.js');
  await bundle(entrySource('./src/components/ShippingModal', INTERACT_BODY), mainBundle);
  const mainPage = writePage('interact-main', './bundle-interact.js', 'a');
  const main = runChromium(mainPage);

  // 负例：删掉 onOk 里的校验门（植入副本），同一判据必须判红（空提交变成 1 次请求）。
  const original = readFileSync(resolve(PC, 'src/components/ShippingModal.jsx'), 'utf8');
  const gate = [
    '    if (!result.ok) {',
    '      applyFieldErrors(result.errors);',
    '      return;',
    '    }',
    '',
  ].join('\n');
  if (!original.includes(gate)) {
    throw new Error('PLANT_ANCHOR_MISSING: 校验门定位失败，无法构造负例');
  }
  writeFileSync(PLANT_ABS, original.replace(gate, ''));
  const plantBundle = resolve(OUT_DIR, 'bundle-plant.js');
  await bundle(
    entrySource('../frontend-pc/src/components/__plant_3266_modal', INTERACT_BODY),
    plantBundle,
  );
  const plantPage = writePage('interact-plant', './bundle-plant.js', 'a');
  const plant = runChromium(plantPage);

  const payload = main.lastPayload || {};
  const shippedAt = typeof payload.shipped_at === 'string' ? Date.parse(payload.shipped_at) : NaN;
  const plantedDetected = plant.emptyCalls === 1 && plant.emptyErrors === 0;

  return {
    chromeExit: 0,
    measurements: {
      R2_RENDER_ERRORS: (main.errors || []).length,
      R2_EMPTY_ERRORS: main.emptyErrors,
      R2_EMPTY_CALLS: main.emptyCalls,
      R2_VALID_CALLS: main.validCalls,
      R2_TRIM: payload.tracking_number === '341253123341234' && payload.company === '顺丰' ? 1 : 0,
      R2_FEE_ZERO: payload.shipping_fee === 0 ? 1 : 0,
      R2_SHIPPED_AT: Number.isFinite(shippedAt) ? 1 : 0,
      R2_CANCEL_CALLS: main.cancelDelta,
      R2_PLANT_GATE: plantedDetected ? 1 : 0,
    },
    details: {
      payload,
      emptyErrors: main.emptyErrors,
      emptyCalls: main.emptyCalls,
      cancels: main.cancels,
      plant: { emptyCalls: plant.emptyCalls, emptyErrors: plant.emptyErrors },
      mainErrors: main.errors || [],
      plantErrors: plant.errors || [],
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
