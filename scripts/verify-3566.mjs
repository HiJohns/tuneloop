#!/usr/bin/env node
// #3566 — PC 库管工作台归还验收术语统一（无损坏 / 有损坏）真实 DOM 证据。
//
// 为什么需要它：frontend-pc 无 jsdom/@testing-library/vitest，沿用 #3267/#3548 的
// esbuild + headless Chromium 方案：打包真实组件，用 fetch stub 提供固定订单/上传/验收响应，
// 渲染并驱动真实 DOM，测量值写入 $VERIFY_OUT 指定的 JSON（断言判定在 verify-3566.sh）。
//
// 用法（由 scripts/verify-3566.sh 调用）：
//   node scripts/verify-3566.mjs list-scan  → R1：列表行 + 扫码验收弹窗 returning 动作按钮
//   node scripts/verify-3566.mjs modal      → R2：OrderAcceptanceModal pass/reject 标题与主按钮
//   node scripts/verify-3566.mjs interact   → R3：无损坏/短款/有损坏 提交载荷与成功提示
//
// Chromium 缺失 → CHROMIUM_NOT_FOUND（exit 2，基础设施错误，不得当 PASS）。
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const MODE = process.argv[2];
if (MODE !== 'list-scan' && MODE !== 'modal' && MODE !== 'interact') {
  console.error('usage: node scripts/verify-3566.mjs <list-scan|modal|interact>');
  process.exit(2);
}

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PC = resolve(ROOT, 'frontend-pc');
const OUT_DIR = resolve(ROOT, 'tmp/verify-3566', MODE);
const VIRTUAL_TIME_BUDGET = 30000;

const ORDER = {
  id: 'o-3566-1',
  order_no: 'YL20261217-001',
  instrument_sn: 'SN123',
  instrument_name: '测试乐器',
  user_name: '测试客户',
  user_phone: '13800000000',
  status: 'returning',
  updated_at: '2026-12-17T01:00:00Z',
};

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

const COMMON_PRELUDE = `
const ERRORS = [];
window.addEventListener('error', (event) => ERRORS.push(String((event && event.message) || event)));
window.addEventListener('unhandledrejection', (event) => ERRORS.push(String((event && event.reason) || event)));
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
function norm(text) {
  return (text || '').replace(/\\s+/g, '');
}
function jsonResponse(payload, status) {
  return new Response(JSON.stringify(payload), {
    status: status || 200,
    headers: { 'Content-Type': 'application/json' },
  });
}
async function waitFor(fn, timeout) {
  const deadline = Date.now() + (timeout || 12000);
  while (Date.now() < deadline) {
    const value = fn();
    if (value) return value;
    await wait(100);
  }
  return null;
}
function visibleModals() {
  return Array.from(document.querySelectorAll('.ant-modal')).filter((m) => {
    const wrap = m.closest('.ant-modal-wrap');
    if (wrap && getComputedStyle(wrap).display === 'none') return false;
    return Boolean(m.querySelector('.ant-modal-title'));
  });
}
function modalByTitle(needle) {
  return visibleModals().find((m) => norm((m.querySelector('.ant-modal-title') || {}).textContent || '').includes(norm(needle))) || null;
}
function footerButton(modal, label) {
  return Array.from(modal.querySelectorAll('.ant-modal-footer button'))
    .find((b) => norm(b.textContent) === norm(label)) || null;
}
function setInputValue(el, value) {
  if (!el) throw new Error('missing input');
  const setter = Object.getOwnPropertyDescriptor(window.HTMLInputElement.prototype, 'value').set;
  setter.call(el, value);
  el.dispatchEvent(new Event('input', { bubbles: true }));
}
function injectPhoto(modal) {
  const input = modal.querySelector('[data-testid="acceptance-photo-input"]');
  if (!input) throw new Error('acceptance-photo-input missing');
  const file = new File([new Uint8Array([1, 2, 3])], 'receipt.jpg', { type: 'image/jpeg' });
  const data = new DataTransfer();
  data.items.add(file);
  input.files = data.files;
  input.dispatchEvent(new Event('change', { bubbles: true }));
}
function noticeTexts() {
  return Array.from(document.querySelectorAll('.ant-message-notice-content'))
    .map((n) => (n.textContent || '').replace(/\\s+/g, ' ').trim())
    .filter(Boolean);
}
async function waitForNewNotice(beforeSet, timeout) {
  const deadline = Date.now() + (timeout || 8000);
  while (Date.now() < deadline) {
    const fresh = noticeTexts().filter((t) => !beforeSet.has(t));
    if (fresh.length) return fresh[fresh.length - 1];
    await wait(100);
  }
  return '';
}
`;

const PAGE_PRELUDE = `
const ORDER = ${JSON.stringify(ORDER)};
const STATE = { shortfall: 0, puts: [] };
window.__STATE = STATE;
try { Object.defineProperty(navigator, 'mediaDevices', { value: undefined, configurable: true }); } catch (e) {}
window.fetch = async (url, options) => {
  const method = (options && options.method) || 'GET';
  const target = String(url || '');
  if (method === 'GET' && /\\/warehouse\\/orders(\\?|$)/.test(target)) {
    return jsonResponse({ code: 20000, data: { list: [ORDER], total: 1, page: 1, pageSize: 20 } });
  }
  if (method === 'POST' && /\\/upload(\\?|$)/.test(target)) {
    return jsonResponse({ code: 20000, data: { url: 'https://cdn/3566.webp' } });
  }
  if (method === 'PUT' && /\\/warehouse\\/orders\\/[^/]+\\/return-inspect(\\?|$)/.test(target)) {
    let body = null;
    try { body = JSON.parse((options && options.body) || 'null'); } catch (e) { body = null; }
    STATE.puts.push({ url: target, body });
    return jsonResponse({ code: 20000, data: { shortfall_amount: STATE.shortfall } });
  }
  return jsonResponse({ code: 20000, data: {} });
};
window.prompt = () => 'SN123';
`;

const MODAL_PRELUDE = `
const SUBMISSIONS = [];
const CANCELS = [];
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
function footerButtonIn(container, label) {
  return Array.from(container.querySelectorAll('.ant-modal-footer button'))
    .find((b) => norm(b.textContent) === norm(label)) || null;
}
`;

const LIST_SCAN_BODY = `
function rowButtons() {
  const rows = Array.from(document.querySelectorAll('.ant-table-tbody tr.ant-table-row'));
  const row = rows.find((r) => (r.textContent || '').includes(ORDER.order_no)) || rows[0];
  if (!row) return null;
  return Array.from(row.querySelectorAll('button')).map((b) => norm(b.textContent));
}
function oldLabelCriterion(labels) {
  const list = Array.isArray(labels) ? labels : [];
  const oldPass = list.filter((t) => norm(t) === '通过').length;
  const oldReject = list.filter((t) => norm(t) === '拒绝').length;
  return { oldPass, oldReject, red: oldPass > 0 || oldReject > 0 };
}
async function main() {
  const root = createRoot(document.getElementById('root'));
  root.render(React.createElement(WarehouseManagement, null));

  const buttons = await waitFor(() => {
    const found = rowButtons();
    return found && found.length > 0 ? found : null;
  }, 12000);
  if (!buttons) throw new Error('list row not rendered');
  const list = oldLabelCriterion(buttons);
  const listNoDamage = buttons.includes(norm('无损坏')) ? 1 : 0;
  const listDamage = buttons.includes(norm('有损坏')) ? 1 : 0;

  const scanTrigger = Array.from(document.querySelectorAll('button'))
    .find((b) => norm(b.textContent) === norm('扫码验收'));
  if (!scanTrigger) throw new Error('scan trigger missing');
  scanTrigger.click();
  const scanModal = await waitFor(() => modalByTitle('扫码验收'), 8000);
  if (!scanModal) throw new Error('scan modal missing');
  const scanInput = scanModal.querySelector('input[placeholder="输入订单号或乐器序列号"]');
  if (!scanInput) throw new Error('scan input missing');
  setInputValue(scanInput, ORDER.order_no);
  await wait(300);
  const queryBtn = Array.from(scanModal.querySelectorAll('button'))
    .find((b) => norm(b.textContent) === norm('查询并定位'));
  if (!queryBtn) throw new Error('scan query button missing');
  queryBtn.click();
  const scanHasResult = await waitFor(() => scanModal.querySelectorAll('button').length > 2
    && Array.from(scanModal.querySelectorAll('button')).some((b) => norm(b.textContent) === norm('无损坏')), 12000);
  const scanButtons = Array.from(scanModal.querySelectorAll('button')).map((b) => norm(b.textContent));
  const scan = oldLabelCriterion(scanButtons);
  const scanNoDamage = scanHasResult && scanButtons.includes(norm('无损坏')) ? 1 : 0;
  const scanDamage = scanHasResult && scanButtons.includes(norm('有损坏')) ? 1 : 0;

  const negOldFixture = oldLabelCriterion(['通过', '拒绝']);
  publish({
    measurements: {
      R1_RENDER_ERRORS: ERRORS.length,
      R1_LIST_NODAMAGE: listNoDamage,
      R1_LIST_DAMAGE: listDamage,
      R1_LIST_OLD_PASS: list.oldPass,
      R1_LIST_OLD_REJECT: list.oldReject,
      R1_SCAN_NODAMAGE: scanNoDamage,
      R1_SCAN_DAMAGE: scanDamage,
      R1_SCAN_OLD_PASS: scan.oldPass,
      R1_SCAN_OLD_REJECT: scan.oldReject,
      R1_NEG_OLD_LABEL: negOldFixture.red ? 1 : 0,
    },
    details: { listButtons: buttons, scanButtons, errors: ERRORS },
  });
}
main().catch((error) => {
  publish({
    measurements: {
      R1_RENDER_ERRORS: 1,
      R1_LIST_NODAMAGE: 0,
      R1_LIST_DAMAGE: 0,
      R1_LIST_OLD_PASS: 0,
      R1_LIST_OLD_REJECT: 0,
      R1_SCAN_NODAMAGE: 0,
      R1_SCAN_DAMAGE: 0,
      R1_SCAN_OLD_PASS: 0,
      R1_SCAN_OLD_REJECT: 0,
      R1_NEG_OLD_LABEL: 0,
    },
    details: { error: String((error && error.stack) || error), errors: ERRORS },
  });
});
`;

const MODAL_BODY = `
function modalSnapshot() {
  const modal = visibleModals()[0] || null;
  if (!modal) return null;
  const title = norm((modal.querySelector('.ant-modal-title') || {}).textContent || '');
  const buttons = Array.from(modal.querySelectorAll('.ant-modal-footer button')).map((b) => norm(b.textContent));
  return {
    title,
    buttons,
    text: modal.innerText || '',
    hasDamageField: Boolean(modal.querySelector('[data-testid="acceptance-damage-amount"]')),
  };
}
function passTitleCriterion(title) {
  return norm(title).includes(norm('归还验收（无损坏）'));
}
function rejectTitleCriterion(title) {
  return norm(title).includes(norm('归还验收（有损坏）'));
}
async function main() {
  const root = createRoot(document.getElementById('root'));
  root.render(acceptance({ mode: 'inspect', decision: 'pass', orderNo: ORDER_NO }));
  const passSnap = await waitFor(() => modalSnapshot(), 8000);
  if (!passSnap) throw new Error('pass modal missing');
  root.unmount();
  await wait(500);

  const rootB = createRoot(document.getElementById('root'));
  rootB.render(acceptance({ mode: 'inspect', decision: 'reject', orderNo: ORDER_NO }));
  const rejectSnap = await waitFor(() => modalSnapshot(), 8000);
  if (!rejectSnap) throw new Error('reject modal missing');

  const combinedText = passSnap.text + rejectSnap.text;
  const oldGenericFixture = '归还验收';
  publish({
    measurements: {
      R2_RENDER_ERRORS: ERRORS.length,
      R2_PASS_TITLE: passTitleCriterion(passSnap.title) && passSnap.title.includes(norm(ORDER_NO)) ? 1 : 0,
      R2_PASS_OKTEXT: passSnap.buttons.includes(norm('确认验收通过')) ? 1 : 0,
      R2_PASS_NO_DAMAGE_FIELD: passSnap.hasDamageField ? 0 : 1,
      R2_REJECT_TITLE: rejectTitleCriterion(rejectSnap.title) && rejectSnap.title.includes(norm(ORDER_NO)) ? 1 : 0,
      R2_REJECT_OKTEXT: rejectSnap.buttons.includes(norm('提交定损')) ? 1 : 0,
      R2_REJECT_DAMAGE_FIELD: rejectSnap.hasDamageField ? 1 : 0,
      R2_OLD_REJECT_LABEL: combinedText.includes('拒绝') ? 1 : 0,
      R2_NEG_GENERIC_TITLE: !passTitleCriterion(oldGenericFixture) && !rejectTitleCriterion(oldGenericFixture) ? 1 : 0,
    },
    details: { passSnap, rejectSnap, errors: ERRORS },
  });
}
main().catch((error) => {
  publish({
    measurements: {
      R2_RENDER_ERRORS: 1,
      R2_PASS_TITLE: 0,
      R2_PASS_OKTEXT: 0,
      R2_PASS_NO_DAMAGE_FIELD: 0,
      R2_REJECT_TITLE: 0,
      R2_REJECT_OKTEXT: 0,
      R2_REJECT_DAMAGE_FIELD: 0,
      R2_OLD_REJECT_LABEL: 1,
      R2_NEG_GENERIC_TITLE: 0,
    },
    details: { error: String((error && error.stack) || error), errors: ERRORS },
  });
});
`;

const INTERACT_BODY = `
async function scenario(triggerLabel, branchTitle, okLabel, damageAmount, shortfall) {
  const putsBefore = STATE.puts.length;
  const noticesBefore = new Set(noticeTexts());
  const rows = Array.from(document.querySelectorAll('.ant-table-tbody tr.ant-table-row'));
  const row = rows.find((r) => (r.textContent || '').includes(ORDER.order_no)) || rows[0];
  if (!row) throw new Error('list row missing');
  const trigger = Array.from(row.querySelectorAll('button'))
    .find((b) => norm(b.textContent) === norm(triggerLabel));
  if (!trigger) throw new Error('trigger missing: ' + triggerLabel);
  trigger.click();
  const modal = await waitFor(() => modalByTitle(branchTitle), 8000);
  if (!modal) throw new Error('modal missing: ' + branchTitle);
  injectPhoto(modal);
  await wait(300);
  if (damageAmount) {
    const amountInput = modal.querySelector('[data-testid="acceptance-damage-amount"]');
    setInputValue(amountInput, damageAmount);
    await wait(300);
  }
  STATE.shortfall = shortfall;
  const ok = footerButton(modal, okLabel);
  if (!ok) throw new Error('ok button missing: ' + okLabel);
  ok.click();
  const putArrived = await waitFor(() => STATE.puts.length > putsBefore, 12000);
  const put = STATE.puts[putsBefore] || null;
  const notice = await waitForNewNotice(noticesBefore, 8000);
  // 等弹窗关闭，避免上一单的状态影响下一次触发。
  await waitFor(() => !modalByTitle(branchTitle), 8000);
  await wait(500);
  return { putArrived: Boolean(putArrived), put, notice };
}
function successCriterion(text) {
  const value = String(text || '');
  return {
    noDamage: value.includes('验收通过，结算退款已自动发起'),
    shortfall: value.includes('已发起结算，待顾客补缴'),
    damage: value.includes('已提交定损，等待顾客确认'),
  };
}
async function main() {
  const root = createRoot(document.getElementById('root'));
  root.render(React.createElement(WarehouseManagement, null));
  const ready = await waitFor(() => {
    const rows = Array.from(document.querySelectorAll('.ant-table-tbody tr.ant-table-row'));
    return rows.length > 0 ? rows : null;
  }, 12000);
  if (!ready) throw new Error('list not rendered');

  const noDamage = await scenario('无损坏', '归还验收（无损坏）', '确认验收通过', '', 0);
  const shortfall = await scenario('无损坏', '归还验收（无损坏）', '确认验收通过', '', 1234);
  const damage = await scenario('有损坏', '归还验收（有损坏）', '提交定损', '500', 0);

  const noDamageBody = (noDamage.put && noDamage.put.body) || {};
  const damageBody = (damage.put && damage.put.body) || {};
  const oldCopyCriterion = successCriterion('验收通过');
  const oldCopyRed = !oldCopyCriterion.noDamage && !oldCopyCriterion.shortfall && !oldCopyCriterion.damage;

  publish({
    measurements: {
      R3_RENDER_ERRORS: ERRORS.length,
      R3_NODAMAGE_PAYLOAD_ZERO: noDamageBody.damage_amount === 0
        && Array.isArray(noDamageBody.photos) && noDamageBody.photos.length === 1 ? 1 : 0,
      R3_DAMAGE_PAYLOAD_AMOUNT: damageBody.damage_amount === 500
        && Array.isArray(damageBody.photos) && damageBody.photos.length === 1 ? 1 : 0,
      R3_NODAMAGE_SUCCESS_COPY: successCriterion(noDamage.notice).noDamage ? 1 : 0,
      R3_SHORTFALL_SUCCESS_COPY:
        shortfall.notice.includes('已发起结算，待顾客补缴 ¥12.34，补缴完成后订单自动完成') ? 1 : 0,
      R3_DAMAGE_SUCCESS_COPY: successCriterion(damage.notice).damage ? 1 : 0,
      R3_NEG_OLD_SUCCESS: oldCopyRed ? 1 : 0,
    },
    details: {
      noDamage,
      shortfall,
      damage,
      errors: ERRORS,
    },
  });
}
main().catch((error) => {
  publish({
    measurements: {
      R3_RENDER_ERRORS: 1,
      R3_NODAMAGE_PAYLOAD_ZERO: 0,
      R3_DAMAGE_PAYLOAD_AMOUNT: 0,
      R3_NODAMAGE_SUCCESS_COPY: 0,
      R3_SHORTFALL_SUCCESS_COPY: 0,
      R3_DAMAGE_SUCCESS_COPY: 0,
      R3_NEG_OLD_SUCCESS: 0,
    },
    details: { error: String((error && error.stack) || error), errors: ERRORS },
  });
});
`;

function entrySource() {
  if (MODE === 'modal') {
    return [
      "import React from 'react';",
      "import { createRoot } from 'react-dom/client';",
      "import OrderAcceptanceModal from './src/components/OrderAcceptanceModal';",
      `const ORDER_NO = ${JSON.stringify('YL20261217-001')};`,
      COMMON_PRELUDE,
      MODAL_PRELUDE,
      MODAL_BODY,
    ].join('\n');
  }
  return [
    "import React from 'react';",
    "import { createRoot } from 'react-dom/client';",
    "import WarehouseManagement from './src/pages/WarehouseManagement';",
    COMMON_PRELUDE,
    PAGE_PRELUDE,
    MODE === 'list-scan' ? LIST_SCAN_BODY : INTERACT_BODY,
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
    loader: { '.png': 'dataurl', '.svg': 'dataurl', '.jpg': 'dataurl' },
    define: {
      'process.env.NODE_ENV': '"production"',
      'import.meta.env': JSON.stringify({
        VITE_API_BASE_URL: '/api',
        MODE: 'production',
        DEV: false,
        PROD: true,
      }),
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

let result;
try {
  const bundleFile = resolve(OUT_DIR, 'bundle.js');
  await bundle(entrySource(), bundleFile);
  const page = writePage('index', './bundle.js');
  result = runChromium(page);
} catch (error) {
  console.error(`HARNESS_FAILED: ${error && error.message ? error.message : error}`);
  const out = process.env.VERIFY_OUT;
  if (out) {
    writeFileSync(out, JSON.stringify({ ok: false, measurements: {}, details: { error: String(error) } }));
  }
  process.exit(1);
}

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
