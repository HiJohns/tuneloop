#!/usr/bin/env node
// #3567 — 库管工作台行内操作序列号（PC 真实页面 DOM 证据 R1）。
//
// 为什么需要它：`frontend-pc` 没有 jsdom / vitest，因此行内按钮点击是否触发 prompt、
// 弹窗是否只读展示订单号/SN、PUT 载荷是否携带正确 instrument_sn 必须在真实浏览器中
// 渲染真实 `WarehouseManagement` 页面并驱动（沿用 scripts/verify-3267.mjs 的
// esbuild + headless Chromium + fetch/prompt stub 模式）。
//
// 用法（由 scripts/verify-3567.sh 调用）：
//   node scripts/verify-3567.mjs dom    → 夹具 d1/r1/r2/r3 全流程测量
//   node scripts/verify-3567.mjs plant  → 植入副本（delivery 恢复 prompt）负例测量
//
// 输出：写入 $VERIFY_OUT 指定的 JSON（measurements），退出码 0 = 测量完成
// （断言判定在 runner 里）。Chromium 缺失 exit 2（基础设施错误）。
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const MODE = process.argv[2];
if (MODE !== 'dom' && MODE !== 'plant') {
  console.error('usage: node scripts/verify-3567.mjs <dom|plant>');
  process.exit(2);
}

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PC = resolve(ROOT, 'frontend-pc');
const OUT_DIR = resolve(ROOT, 'tmp/verify-3567', MODE);
const PLANT_PAGE = 'frontend-pc/src/pages/__plant_3567_warehouse.jsx';
const PLANT_ABS = resolve(ROOT, PLANT_PAGE);
const VIRTUAL_TIME_BUDGET = 30000;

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

const ORDERS = [
  {
    id: 'd1', order_no: 'YL-SHIP-1', instrument_name: '钢琴', instrument_sn: '  SN-SHIP-1  ',
    user_name: '张三', user_phone: '13800000001', status: 'shipped',
    tracking_number: 'SF1001', courier_company: '顺丰', created_at: '2026-12-17T00:00:00Z',
  },
  {
    id: 'r1', order_no: 'YL-RET-1', instrument_name: '吉他', instrument_sn: '  SN-RET-1  ',
    user_name: '李四', user_phone: '13800000002', status: 'returning',
    tracking_number: '', courier_company: '', created_at: '2026-12-16T00:00:00Z',
  },
  {
    id: 'r2', order_no: 'YL-RET-2', instrument_name: '小提琴', instrument_sn: '',
    user_name: '王五', user_phone: '13800000003', status: 'returning',
    tracking_number: '', courier_company: '', created_at: '2026-12-15T00:00:00Z',
  },
  {
    id: 'r3', order_no: 'YL-RET-3', instrument_name: '长笛', instrument_sn: '   ',
    user_name: '赵六', user_phone: '13800000004', status: 'returning',
    tracking_number: '', courier_company: '', created_at: '2026-12-14T00:00:00Z',
  },
];

const PAGE_PRELUDE = `
const ERRORS = [];
window.addEventListener('error', (event) => ERRORS.push(String((event && event.message) || event)));
window.addEventListener('unhandledrejection', (event) => ERRORS.push(String((event && event.reason) || event)));
const ORDERS = ${JSON.stringify(ORDERS)};
const PROMPT_CALLS = [];
let PROMPT_REPLY = '';
const REQUEST_LOG = [];
let UPLOAD_COUNT = 0;

const jsonResponse = (payload) => ({
  ok: true,
  status: 200,
  headers: { get: () => null },
  json: async () => payload,
  clone() { return jsonResponse(payload); },
});

window.fetch = async (input, init = {}) => {
  const url = typeof input === 'string' ? input : (input && input.url) || '';
  const method = (init.method || 'GET').toUpperCase();
  let parsedBody = null;
  if (typeof init.body === 'string') {
    try { parsedBody = JSON.parse(init.body); } catch (error) { parsedBody = null; }
  }
  const isUpload = url.indexOf('/upload') >= 0;
  REQUEST_LOG.push({ method, url, body: isUpload ? { formData: true } : parsedBody });
  if (url.indexOf('/warehouse/orders') >= 0 && method === 'GET') {
    return jsonResponse({ code: 20000, data: { list: ORDERS, total: ORDERS.length } });
  }
  if (isUpload && method === 'POST') {
    UPLOAD_COUNT += 1;
    return jsonResponse({
      code: 20000,
      data: { url: 'https://cdn.test/upload-' + UPLOAD_COUNT + '.jpg', file_key: 'key-' + UPLOAD_COUNT },
    });
  }
  if (url.indexOf('/warehouse/orders/') >= 0 && method === 'PUT') {
    return jsonResponse({ code: 20000, data: {} });
  }
  return jsonResponse({ code: 20000, data: {} });
};

window.prompt = (message) => {
  PROMPT_CALLS.push(String(message));
  return PROMPT_REPLY;
};

const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const norm = (text) => (text || '').replace(/\\s+/g, '');

async function waitFor(predicate, attempts = 40) {
  for (let i = 0; i < attempts; i += 1) {
    try { if (predicate()) return true; } catch (error) { /* retry */ }
    await wait(100);
  }
  return false;
}

function rowFor(orderNo) {
  const rows = Array.from(document.querySelectorAll('tr'));
  return rows.find((row) => (row.textContent || '').indexOf(orderNo) >= 0) || null;
}

function clickRowButton(orderNo, text) {
  const row = rowFor(orderNo);
  if (!row) throw new Error('ROW_MISSING:' + orderNo);
  const target = norm(text);
  const button = Array.from(row.querySelectorAll('button'))
    .find((item) => norm(item.textContent) === target);
  if (!button) throw new Error('ROW_BUTTON_MISSING:' + orderNo + ':' + text);
  button.click();
  return true;
}

function isElementVisible(el) {
  if (!el) return false;
  const style = getComputedStyle(el);
  if (style.display === 'none' || style.visibility === 'hidden') return false;
  return el.getClientRects().length > 0;
}

function summaryInfo() {
  const summary = document.querySelector('[data-testid="acceptance-summary"]');
  if (!summary) return { exists: false, visible: false, orderNo: '', sn: '', inputCount: -1 };
  const wrap = summary.closest('.ant-modal-wrap');
  const orderEl = document.querySelector('[data-testid="acceptance-order-no"]');
  const snEl = document.querySelector('[data-testid="acceptance-instrument-sn"]');
  return {
    exists: true,
    visible: isElementVisible(wrap) && isElementVisible(summary),
    orderNo: orderEl ? (orderEl.textContent || '').trim() : '',
    sn: snEl ? (snEl.textContent || '').trim() : '',
    inputCount: summary.querySelectorAll('input,textarea,select').length,
  };
}

function footerButton(text) {
  const target = norm(text);
  return Array.from(document.querySelectorAll('.ant-modal-footer button'))
    .filter(isElementVisible)
    .find((item) => norm(item.textContent) === target) || null;
}

function injectPhoto() {
  const inputs = Array.from(document.querySelectorAll('[data-testid="acceptance-photo-input"]'));
  const input = inputs.find(isElementVisible) || inputs[0];
  if (!input) return false;
  const file = new File([new Uint8Array([1, 2, 3])], 'receipt.jpg', { type: 'image/jpeg' });
  const data = new DataTransfer();
  data.items.add(file);
  input.files = data.files;
  input.dispatchEvent(new Event('change', { bubbles: true }));
  return true;
}

function setInputValue(selector, value) {
  const el = document.querySelector(selector);
  if (!el) return false;
  const setter = Object.getOwnPropertyDescriptor(window.HTMLInputElement.prototype, 'value').set;
  setter.call(el, value);
  el.dispatchEvent(new Event('input', { bubbles: true }));
  return true;
}

function putCount() {
  return REQUEST_LOG.filter((entry) => entry.method === 'PUT'
    && entry.url.indexOf('/warehouse/orders/') >= 0).length;
}

function lastPut(orderId, kind) {
  const suffix = '/warehouse/orders/' + orderId + '/' + kind;
  const matches = REQUEST_LOG.filter((entry) => entry.method === 'PUT'
    && entry.url.indexOf(suffix) >= 0);
  return matches[matches.length - 1] || null;
}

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
`;

const DOM_BODY = `
async function main() {
  const root = createRoot(document.getElementById('root'));
  root.render(React.createElement(WarehouseManagement));
  const rowsReady = await waitFor(
    () => !!rowFor('YL-SHIP-1') && !!rowFor('YL-RET-1') && !!rowFor('YL-RET-2') && !!rowFor('YL-RET-3'),
  );
  if (!rowsReady) {
    publish({ measurements: { R1_RENDER_ERRORS: ERRORS.length + 1 }, details: { error: 'rows-not-rendered', errors: ERRORS } });
    return;
  }

  const measurements = {};
  const details = {};

  // ① d1：确认收货 —— 不 prompt，只读摘要显示订单号/SN，摘要无输入框；PUT delivery 仅 delivered_at + photos。
  const beforeDeliveryPrompts = PROMPT_CALLS.length;
  clickRowButton('YL-SHIP-1', '确认收货');
  const deliveryModalOpen = await waitFor(() => summaryInfo().visible);
  const deliverySummary = summaryInfo();
  const deliveryPromptsAfterOpen = PROMPT_CALLS.length - beforeDeliveryPrompts;
  injectPhoto();
  await wait(300);
  const deliveryOk = footerButton('确认收货');
  if (deliveryOk) deliveryOk.click();
  await wait(900);
  const deliveryPut = lastPut('d1', 'delivery');
  const deliveryBody = deliveryPut ? deliveryPut.body || {} : {};
  const deliveryKeys = Object.keys(deliveryBody).sort().join(',');
  const deliveryPayloadOk = !!deliveryPut
    && deliveryKeys === 'delivered_at,photos'
    && !Object.prototype.hasOwnProperty.call(deliveryBody, 'instrument_sn')
    && !Object.prototype.hasOwnProperty.call(deliveryBody, 'scan_time')
    && Array.isArray(deliveryBody.photos)
    && deliveryBody.photos.length === 1
    && typeof deliveryBody.delivered_at === 'string'
    && deliveryBody.delivered_at.length > 0;
  measurements.R1_DELIVERY_NO_PROMPT = deliveryPromptsAfterOpen === 0
    && PROMPT_CALLS.length === beforeDeliveryPrompts ? 1 : 0;
  measurements.R1_DELIVERY_SUMMARY_ORDER = deliveryModalOpen
    && deliverySummary.orderNo === 'YL-SHIP-1' ? 1 : 0;
  measurements.R1_DELIVERY_SUMMARY_SN = deliveryModalOpen
    && deliverySummary.sn === 'SN-SHIP-1' ? 1 : 0;
  measurements.R1_DELIVERY_READONLY = deliveryModalOpen
    && deliverySummary.inputCount === 0 ? 1 : 0;
  measurements.R1_DELIVERY_PAYLOAD_OK = deliveryPayloadOk ? 1 : 0;
  details.delivery = {
    modalOpen: deliveryModalOpen, summary: deliverySummary, prompts: deliveryPromptsAfterOpen,
    put: deliveryPut, keys: deliveryKeys,
  };

  // ② r1 通过 —— 行内 SN（去空格）自动使用、不 prompt；PUT 带 instrument_sn=SN-RET-1, damage_amount=0。
  const beforePassPrompts = PROMPT_CALLS.length;
  clickRowButton('YL-RET-1', '通过');
  const passModalOpen = await waitFor(() => summaryInfo().visible);
  const passSummary = summaryInfo();
  const passPromptsDelta = PROMPT_CALLS.length - beforePassPrompts;
  injectPhoto();
  await wait(300);
  const passOk = footerButton('确认验收通过');
  if (passOk) passOk.click();
  await wait(900);
  const passPut = lastPut('r1', 'return-inspect');
  const passBody = passPut ? passPut.body || {} : {};
  measurements.R1_INSPECT_PASS_NO_PROMPT = passPromptsDelta === 0 ? 1 : 0;
  measurements.R1_INSPECT_PASS_SN_USED = passModalOpen
    && passSummary.orderNo === 'YL-RET-1'
    && passSummary.sn === 'SN-RET-1'
    && passBody.instrument_sn === 'SN-RET-1'
    && passBody.damage_amount === 0 ? 1 : 0;
  details.pass = { modalOpen: passModalOpen, summary: passSummary, prompts: passPromptsDelta, put: passPut };

  // ③ r1 拒绝 —— 行内 SN 自动使用、不 prompt；填 500 后 PUT damage_amount=500。
  const beforeRejectPrompts = PROMPT_CALLS.length;
  clickRowButton('YL-RET-1', '拒绝');
  const rejectModalOpen = await waitFor(() => summaryInfo().visible);
  const rejectSummary = summaryInfo();
  const rejectPromptsDelta = PROMPT_CALLS.length - beforeRejectPrompts;
  injectPhoto();
  await wait(300);
  setInputValue('[data-testid="acceptance-damage-amount"]', '500');
  await wait(300);
  const rejectOk = footerButton('提交定损');
  if (rejectOk) rejectOk.click();
  await wait(900);
  const rejectPut = lastPut('r1', 'return-inspect');
  const rejectBody = rejectPut ? rejectPut.body || {} : {};
  measurements.R1_INSPECT_REJECT_SN_USED = rejectModalOpen
    && rejectPromptsDelta === 0
    && rejectSummary.orderNo === 'YL-RET-1'
    && rejectSummary.sn === 'SN-RET-1'
    && rejectBody.instrument_sn === 'SN-RET-1'
    && rejectBody.damage_amount === 500 ? 1 : 0;
  details.reject = {
    modalOpen: rejectModalOpen, summary: rejectSummary, prompts: rejectPromptsDelta, put: rejectPut,
  };

  // ④ r2 缺失 SN —— prompt 恰 1 次（返回带空格 MANUAL-SN-2），摘要/载荷用 trim 后的值。
  const beforeMissingPrompts = PROMPT_CALLS.length;
  PROMPT_REPLY = '  MANUAL-SN-2  ';
  clickRowButton('YL-RET-2', '通过');
  const missingModalOpen = await waitFor(() => summaryInfo().visible);
  const missingSummary = summaryInfo();
  const missingPromptDelta = PROMPT_CALLS.length - beforeMissingPrompts;
  const missingPromptMessage = PROMPT_CALLS[PROMPT_CALLS.length - 1] || '';
  injectPhoto();
  await wait(300);
  const missingOk = footerButton('确认验收通过');
  if (missingOk) missingOk.click();
  await wait(900);
  const missingPut = lastPut('r2', 'return-inspect');
  const missingBody = missingPut ? missingPut.body || {} : {};
  measurements.R1_MISSING_SN_PROMPT_FALLBACK = missingPromptDelta === 1
    && missingPromptMessage === '请输入乐器序列号:'
    && missingModalOpen
    && missingSummary.orderNo === 'YL-RET-2'
    && missingSummary.sn === 'MANUAL-SN-2'
    && missingBody.instrument_sn === 'MANUAL-SN-2' ? 1 : 0;
  details.missingSn = {
    modalOpen: missingModalOpen, summary: missingSummary, promptDelta: missingPromptDelta,
    promptMessage: missingPromptMessage, put: missingPut,
  };

  // ⑤ r3 空白 SN 且 prompt 取消 —— prompt 恰 1 次，不打开弹窗、不产生新 PUT。
  const beforeCancelPrompts = PROMPT_CALLS.length;
  const beforeCancelPuts = putCount();
  PROMPT_REPLY = null;
  clickRowButton('YL-RET-3', '拒绝');
  await wait(800);
  const cancelPromptDelta = PROMPT_CALLS.length - beforeCancelPrompts;
  const cancelPutsDelta = putCount() - beforeCancelPuts;
  const cancelSummary = summaryInfo();
  measurements.R1_MISSING_SN_PROMPT_CANCEL = cancelPromptDelta === 1
    && cancelPutsDelta === 0
    && cancelSummary.orderNo !== 'YL-RET-3' ? 1 : 0;
  details.cancel = {
    promptDelta: cancelPromptDelta,
    putsDelta: cancelPutsDelta,
    summaryVisible: cancelSummary.visible,
    summaryOrderNo: cancelSummary.orderNo,
  };

  measurements.R1_RENDER_ERRORS = ERRORS.length;
  details.errors = ERRORS;
  details.requestLog = REQUEST_LOG;
  publish({ measurements, details });
}
main().catch((error) => {
  publish({
    measurements: { R1_RENDER_ERRORS: ERRORS.length + 1 },
    details: { error: String(error && error.stack ? error.stack : error), errors: ERRORS },
  });
});
`;

const PLANT_BODY = `
async function main() {
  const root = createRoot(document.getElementById('root'));
  root.render(React.createElement(WarehouseManagement));
  const rowsReady = await waitFor(() => !!rowFor('YL-SHIP-1'));
  if (!rowsReady) {
    publish({ measurements: { R1_NEG_DELIVERY_PROMPT_DETECTED: 0 }, details: { error: 'rows-not-rendered' } });
    return;
  }
  PROMPT_REPLY = 'PLANT-SN';
  clickRowButton('YL-SHIP-1', '确认收货');
  await wait(700);
  publish({
    measurements: { R1_NEG_DELIVERY_PROMPT_DETECTED: PROMPT_CALLS.length >= 1 ? 1 : 0 },
    details: { promptCalls: PROMPT_CALLS, errors: ERRORS },
  });
}
main().catch((error) => {
  publish({
    measurements: { R1_NEG_DELIVERY_PROMPT_DETECTED: 0 },
    details: { error: String(error && error.stack ? error.stack : error), errors: ERRORS },
  });
});
`;

function entrySource(componentImport, body) {
  return [
    "import React from 'react';",
    "import { createRoot } from 'react-dom/client';",
    `import WarehouseManagement from ${JSON.stringify(componentImport)};`,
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
    define: {
      'process.env.NODE_ENV': '"production"',
      'import.meta.env.VITE_API_BASE_URL': '"/api"',
      'import.meta.env.VITE_BEACONIAM_EXTERNAL_URL': '""',
      'import.meta.env.VITE_APP_VERSION': '"test"',
    },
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
    throw new Error(`RESULT_NODE_MISSING: ${dump.slice(0, 400).replace(/\s+/g, ' ')}`);
  }
  return JSON.parse(Buffer.from(match[1], 'base64').toString('utf8'));
}

// 植入副本：仅把 prompt 加回 startDelivery（模拟 #3567 缺陷回归）。
function plantWithDeliveryPrompt(original) {
  const anchor = '  const startDelivery = (record) => {\n    openAcceptance({';
  if (!original.includes(anchor)) {
    throw new Error('PLANT_ANCHOR_MISSING: startDelivery 锚点缺失，无法构造负例');
  }
  return original.replace(
    anchor,
    "  const startDelivery = (record) => {\n    const instrumentSn = prompt('请输入乐器序列号:');\n    if (!instrumentSn) return;\n    openAcceptance({",
  );
}

function cleanup() {
  if (existsSync(PLANT_ABS)) rmSync(PLANT_ABS, { force: true });
}

let result;
try {
  if (MODE === 'dom') {
    const bundleFile = resolve(OUT_DIR, 'bundle-dom.js');
    await bundle(entrySource('./src/pages/WarehouseManagement', DOM_BODY), bundleFile);
    const main = runChromium(writePage('dom', './bundle-dom.js'));
    result = {
      measurements: main.measurements || {},
      details: main.details || {},
    };
  } else {
    const original = readFileSync(resolve(PC, 'src/pages/WarehouseManagement.jsx'), 'utf8');
    writeFileSync(PLANT_ABS, plantWithDeliveryPrompt(original));
    const bundleFile = resolve(OUT_DIR, 'bundle-plant.js');
    await bundle(entrySource('./src/pages/__plant_3567_warehouse', PLANT_BODY), bundleFile);
    const plant = runChromium(writePage('plant', './bundle-plant.js'));
    result = {
      measurements: plant.measurements || {},
      details: plant.details || {},
    };
  }
} catch (error) {
  cleanup();
  console.error(`HARNESS_FAILED: ${error && error.message ? error.message : error}`);
  const out = process.env.VERIFY_OUT;
  if (out) {
    writeFileSync(out, JSON.stringify({ ok: false, measurements: {}, details: { error: String(error) } }));
  }
  process.exit(1);
}
cleanup();

const out = process.env.VERIFY_OUT;
if (out) {
  writeFileSync(out, JSON.stringify({
    ok: true,
    mode: MODE,
    measurements: result.measurements,
    details: result.details,
  }));
}
console.log(`HARNESS_OK mode=${MODE}`);
for (const [key, value] of Object.entries(result.measurements)) {
  console.log(`${key}=${value}`);
}
console.log(`DETAILS=${JSON.stringify(result.details)}`);
