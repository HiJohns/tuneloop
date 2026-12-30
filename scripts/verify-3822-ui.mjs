#!/usr/bin/env node
// #3822 — PC 订单详情「修改金额」真实 DOM 证据（headless Chromium）。
// Usage: node scripts/verify-3822-ui.mjs
// 渲染真实 OrderDetail.jsx（MemoryRouter /orders/o-3822）：
//   1) 3 个金额控件为 InputNumber（role=spinbutton、aria-valuemin=0、step=0.01）；
//   2) 打开弹窗预填 100.00 / 20.00 / 5.00，并展示「修改前 → 修改后」；
//   3) abc / -5 即时中文错误，abc 状态下提交被阻断（无 PUT）；
//   4) 80.999 失焦后受 precision=2 约束；设 80 后预览 100→80、应付 105.00；
//   5) 提交仅携带变化字段 monthly_rent_cents:8000，成功后关闭并刷新，重开预填 80.00；
//   6) 仅填原因不改金额被阻止；清空租金+押金改 30 只发 deposit_cents:3000；
//   7) 无 JS 错误。
// Emits PC_* tokens; exit 0 only when all assertions pass.
// Chromium missing -> CHROMIUM_NOT_FOUND (exit 2, FAIL, never SKIP).
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js'
import { execFileSync } from 'node:child_process'
import { existsSync, mkdirSync, readdirSync, rmSync, writeFileSync } from 'node:fs'
import { dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..')
const PC = resolve(ROOT, 'frontend-pc')
const OUT_DIR = resolve(ROOT, 'tmp/verify-3822')

function findChrome() {
  const base = resolve(process.env.HOME || '/root', '.cache/ms-playwright')
  if (!existsSync(base)) return null
  const dirs = readdirSync(base)
  const ordered = [
    ...dirs.filter((d) => d.startsWith('chromium_headless_shell-')),
    ...dirs.filter((d) => d.startsWith('chromium-')),
  ]
  for (const dir of ordered) {
    for (const rel of [
      'chrome-headless-shell-linux64/chrome-headless-shell',
      'chrome-linux/chrome',
      'chrome-linux64/chrome',
    ]) {
      const candidate = resolve(base, dir, rel)
      if (existsSync(candidate)) return candidate
    }
  }
  return null
}

const CHROME = findChrome()
if (!CHROME) {
  console.error('CHROMIUM_NOT_FOUND')
  process.exit(2)
}

const PAGE_PRELUDE = `
const ERRORS = [];
window.addEventListener('error', (event) => ERRORS.push(String((event && event.message) || event)));
window.addEventListener('unhandledrejection', (event) => ERRORS.push(String((event && event.reason) || event)));
const CALLS = [];
const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
async function waitFor(fn, timeout = 8000) {
  const start = Date.now();
  while (Date.now() - start < timeout) {
    try { if (fn()) return true; } catch {}
    await wait(50);
  }
  try { return !!fn(); } catch { return false; }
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
function makeResponse(status, body) {
  return {
    ok: status >= 200 && status < 300,
    status: status,
    headers: { get: () => null },
    json: async () => body,
    text: async () => JSON.stringify(body),
    clone() { return makeResponse(status, body); },
  };
}
async function installFetch(handler) {
  window.fetch = async (url, options) => {
    const method = ((options && options.method) || 'GET').toUpperCase();
    const target = String(url);
    let parsedBody = null;
    if (options && typeof options.body === 'string') {
      try { parsedBody = JSON.parse(options.body); } catch { parsedBody = options.body; }
    }
    CALLS.push({ url: target, method: method, body: parsedBody });
    const result = await handler(target, method, parsedBody);
    return makeResponse(result[0], result[1]);
  };
}
function setTestStorage() {
  const payload = { exp: Math.floor(Date.now() / 1000) + 3600 };
  const token = 'x.' + encode64(JSON.stringify(payload)).replace(/=+$/, '') + '.y';
  localStorage.setItem('token', token);
  localStorage.setItem('token_expiry', String(Date.now() + 3600 * 1000));
  localStorage.setItem('permission_mapping', JSON.stringify({ 'order:amount_edit': 32 }));
  localStorage.setItem('user_info', '{}');
  localStorage.setItem('user_sys_perm', '0');
  localStorage.setItem('user_cus_perm', '4294967296');
}
try { window.history.replaceState = function () {}; } catch (e) {}
function fullText() {
  return (document.body && document.body.textContent) || '';
}
function norm(text) {
  return String(text || '').replace(/\\s+/g, ' ').trim();
}
function textOf(testid) {
  const node = document.querySelector('[data-testid="' + testid + '"]');
  return node ? norm(node.textContent) : '';
}
function buttonByText(scope, text) {
  return Array.from(scope.querySelectorAll('button'))
    .find((b) => (b.textContent || '').trim().includes(text)) || null;
}
function amountInput(testid) {
  const el = document.querySelector('[data-testid="' + testid + '"]');
  if (!el) return null;
  if (el.tagName === 'INPUT') return el;
  return el.querySelector('input');
}
function setInputValue(input, value) {
  if (!input) return false;
  input.focus();
  const proto = input.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
  const setter = Object.getOwnPropertyDescriptor(proto, 'value').set;
  setter.call(input, String(value));
  input.dispatchEvent(new Event('input', { bubbles: true }));
  input.dispatchEvent(new Event('change', { bubbles: true }));
  return true;
}
function lastPut() {
  const puts = CALLS.filter((c) => c.method === 'PUT' && c.url.includes('/orders/o-3822/amounts'));
  return puts.length ? puts[puts.length - 1].body : null;
}
function putCount() {
  return CALLS.filter((c) => c.method === 'PUT' && c.url.includes('/orders/o-3822/amounts')).length;
}
function orderGetCount() {
  return CALLS.filter((c) => c.method === 'GET' && /\\/api\\/orders\\/o-3822(\\?|$)/.test(c.url)).length;
}
`;

const MAIN_BODY = `
async function main() {
  setTestStorage();
  let order = {
    id: 'o-3822',
    order_no: 'ORD-3822',
    status: 'reserved',
    instrument_id: 'inst-3822',
    instrument_sn: 'SN-3822',
    lease_term: 1,
    start_date: '2026-12-01',
    end_date: '2027-01-01',
    created_at: '2026-12-01 10:00:00',
    monthly_rent: 10000,
    deposit: 2000,
    shipping_fee: 500,
    pricing_breakdown: { total_amount: 10000 },
    fee_detail: {
      paid_block: {
        contract_rent: { amount: 10000, date: '2026-12-01', tiers: [] },
        deposit: { amount: 2000 },
        renewals: [],
        subtotal: 10000,
      },
      payable_block: {
        actual_rent: { amount: 10000, tiers: [] },
        discount_amount: 0,
        overdue_fee: { amount: 0, days: 0 },
        shipping_fee: { amount: 500 },
        subtotal: 10500,
      },
    },
    settlement: { refund_status: '', refund_method: '' },
  };
  await installFetch(async (url, method, body) => {
    if (method === 'GET' && /\\/api\\/orders\\/o-3822(\\?|$)/.test(url)) {
      return [200, { code: 20000, data: JSON.parse(JSON.stringify(order)) }];
    }
    if (method === 'GET' && url.includes('/api/orders/o-3822/logs')) {
      return [200, { code: 20000, data: { logs: [], total: 0 } }];
    }
    if (method === 'GET' && url.includes('/api/orders/o-3822/agreement')) {
      return [200, { code: 20000, data: { required: false } }];
    }
    if (method === 'GET' && url.includes('/api/public/instruments/inst-3822')) {
      return [200, { code: 20000, data: {} }];
    }
    if (method === 'PUT' && url.includes('/api/orders/o-3822/amounts')) {
      if (body && body.monthly_rent_cents !== undefined) {
        order.pricing_breakdown = { total_amount: body.monthly_rent_cents };
        order.monthly_rent = body.monthly_rent_cents;
      }
      if (body && body.deposit_cents !== undefined) order.deposit = body.deposit_cents;
      if (body && body.shipping_fee_cents !== undefined) order.shipping_fee = body.shipping_fee_cents;
      return [200, { code: 20000, data: {} }];
    }
    return [200, { code: 20000, data: {} }];
  });

  const rootEl = document.getElementById('root');
  const root = createRoot(rootEl);
  root.render(
    React.createElement(MemoryRouter, { initialEntries: ['/orders/o-3822'] },
      React.createElement(Routes, null,
        React.createElement(Route, { path: '/orders/:id', element: React.createElement(OrderDetail) })
      )
    )
  );

  const pageReady = await waitFor(() => !!buttonByText(document, '修改金额'), 8000);
  const editBtn = buttonByText(document, '修改金额');
  if (editBtn) editBtn.click();
  const modalReady = await waitFor(() => !!amountInput('amount-edit-rent'), 5000);
  const rentInput = amountInput('amount-edit-rent');
  const depositInput = amountInput('amount-edit-deposit');
  const shippingInput = amountInput('amount-edit-shipping');
  const inputs = [rentInput, depositInput, shippingInput];
  const numberInputsPresent = inputs.every((input) => {
    if (!input) return false;
    const wrapper = input.closest('.ant-input-number');
    return !!wrapper &&
      input.getAttribute('role') === 'spinbutton' &&
      input.getAttribute('aria-valuemin') === '0' &&
      input.getAttribute('step') === '0.01';
  });

  const prefilled = await waitFor(() => {
    const r = amountInput('amount-edit-rent');
    const d = amountInput('amount-edit-deposit');
    const s = amountInput('amount-edit-shipping');
    return !!r && r.value === '100.00' && !!d && d.value === '20.00' && !!s && s.value === '5.00';
  }, 5000);
  await wait(80);
  const previewsInitial =
    textOf('amount-edit-rent-preview').includes('修改前 ¥100.00 → 修改后 ¥100.00') &&
    textOf('amount-edit-deposit-preview').includes('修改前 ¥20.00 → 修改后 ¥20.00') &&
    textOf('amount-edit-shipping-preview').includes('修改前 ¥5.00 → 修改后 ¥5.00');
  const prefillValues = !!(modalReady && prefilled && previewsInitial);

  const reasonArea = document.querySelector('.ant-modal textarea');
  setInputValue(reasonArea, '协商租金调整');

  // abc → immediate Chinese error, submit blocked (no PUT).
  const rentNow = amountInput('amount-edit-rent');
  setInputValue(rentNow, 'abc');
  const errorShown = await waitFor(() => {
    const err = document.querySelector('[data-testid="amount-edit-rent-error"]');
    return !!err && norm(err.textContent).includes('请输入不小于 0 的金额（最多两位小数）');
  }, 3000);
  const rejectsNonNumeric = !!errorShown;
  const putsBeforeInvalid = putCount();
  const submitBtn = buttonByText(document, '提交修改');
  if (submitBtn) submitBtn.click();
  await wait(400);
  const invalidSubmitBlocked = putCount() === putsBeforeInvalid;

  // -5 → immediate error visible.
  setInputValue(amountInput('amount-edit-rent'), '-5');
  const negativeErrorShown = await waitFor(() => {
    const err = document.querySelector('[data-testid="amount-edit-rent-error"]');
    return !!err && norm(err.textContent).includes('请输入不小于 0 的金额（最多两位小数）');
  }, 3000);
  const rejectsNegative = !!negativeErrorShown;

  // 80.999 + blur → precision=2; then 80.
  setInputValue(amountInput('amount-edit-rent'), '80.999');
  await wait(80);
  const rentFocused = amountInput('amount-edit-rent');
  if (rentFocused) rentFocused.blur();
  await wait(250);
  const rentAfterBlur = amountInput('amount-edit-rent');
  const rentAfterBlurValue = rentAfterBlur ? rentAfterBlur.value : '';
  const rentPreviewAfterBlur = textOf('amount-edit-rent-preview');
  const twoDecimals = /^\\d+(\\.\\d{1,2})?$/.test(rentAfterBlurValue) &&
    /修改后 ¥\\d+\\.\\d{2}$/.test(rentPreviewAfterBlur);

  setInputValue(amountInput('amount-edit-rent'), '80');
  await wait(150);
  const previewChanged =
    textOf('amount-edit-rent-preview') === '修改前 ¥100.00 → 修改后 ¥80.00' &&
    textOf('amount-edit-total-preview') === '¥105.00';

  // Submit → only changed field monthly_rent_cents:8000; success closes + refreshes.
  const orderGetsBefore = orderGetCount();
  const putsBeforeSave = putCount();
  const saveBtn = buttonByText(document, '提交修改');
  if (saveBtn) saveBtn.click();
  const savedPutSeen = await waitFor(() => putCount() > putsBeforeSave, 5000);
  await wait(300);
  const body = lastPut();
  const changedOnly = !!body &&
    body.monthly_rent_cents === 8000 &&
    body.deposit_cents === undefined &&
    body.shipping_fee_cents === undefined &&
    typeof body.reason_text === 'string' && body.reason_text.length > 0 &&
    typeof body.request_id === 'string' && body.request_id.length > 0;
  const modalClosed = await waitFor(() => !amountInput('amount-edit-rent'), 5000);
  const refreshed = await waitFor(() => orderGetCount() > orderGetsBefore, 5000);
  const saveSuccessRefresh = !!(savedPutSeen && modalClosed && refreshed);

  // Reopen → prefill refreshed to 80.00 / 20.00 / 5.00.
  const editBtn2 = buttonByText(document, '修改金额');
  if (editBtn2) editBtn2.click();
  const prefilledRefreshed = await waitFor(() => {
    const r = amountInput('amount-edit-rent');
    const d = amountInput('amount-edit-deposit');
    const s = amountInput('amount-edit-shipping');
    return !!r && r.value === '80.00' && !!d && d.value === '20.00' && !!s && s.value === '5.00';
  }, 5000);

  // Only reason, unchanged amounts → blocked with existing message.
  setInputValue(document.querySelector('.ant-modal textarea'), '不改金额');
  const putsBeforeUnchanged = putCount();
  const unchangedBtn = buttonByText(document, '提交修改');
  if (unchangedBtn) unchangedBtn.click();
  await wait(400);
  const unchangedNoModify = putCount() === putsBeforeUnchanged &&
    fullText().includes('请至少填写一项要修改的金额');

  // Clear rent + deposit 30 → only deposit_cents:3000.
  setInputValue(amountInput('amount-edit-rent'), '');
  await wait(80);
  setInputValue(amountInput('amount-edit-deposit'), '30');
  await wait(80);
  setInputValue(document.querySelector('.ant-modal textarea'), '调整押金');
  const putsBeforeClear = putCount();
  const clearBtn = buttonByText(document, '提交修改');
  if (clearBtn) clearBtn.click();
  await waitFor(() => putCount() > putsBeforeClear, 5000);
  await wait(250);
  const clearBody = lastPut();
  const clearKeepsUnmodified = !!clearBody &&
    clearBody.deposit_cents === 3000 &&
    clearBody.monthly_rent_cents === undefined &&
    clearBody.shipping_fee_cents === undefined;

  const noJsErrors = (ERRORS || []).length === 0;

  publish({
    pageReady: !!pageReady,
    modalReady: !!modalReady,
    numberInputsPresent: !!numberInputsPresent,
    prefillValues: !!prefillValues,
    prefillRaw: {
      rent: rentInput ? rentInput.value : null,
      deposit: depositInput ? depositInput.value : null,
      shipping: shippingInput ? shippingInput.value : null,
      rentPreview: textOf('amount-edit-rent-preview'),
    },
    rejectsNonNumeric: !!rejectsNonNumeric,
    invalidSubmitBlocked: !!invalidSubmitBlocked,
    rejectsNegative: !!rejectsNegative,
    twoDecimals: !!twoDecimals,
    twoDecimalsRaw: { value: rentAfterBlurValue, preview: rentPreviewAfterBlur },
    previewChanged: !!previewChanged,
    changedOnly: !!changedOnly,
    saveSuccessRefresh: !!saveSuccessRefresh,
    prefilledRefreshed: !!prefilledRefreshed,
    unchangedNoModify: !!unchangedNoModify,
    clearKeepsUnmodified: !!clearKeepsUnmodified,
    errors: ERRORS,
    calls: CALLS,
  });
  root.unmount();
}
main();
`

function entrySource(imports, body) {
  return [
    "import React from 'react';",
    "import { createRoot } from 'react-dom/client';",
    ...imports,
    PAGE_PRELUDE,
    body,
  ].join('\n')
}

async function bundle(entry, outfile) {
  await build({
    stdin: { contents: entry, resolveDir: PC, loader: 'jsx' },
    bundle: true,
    outfile,
    platform: 'browser',
    format: 'iife',
    jsx: 'automatic',
    loader: { '.css': 'text' },
    define: {
      'process.env.NODE_ENV': '"production"',
      'import.meta.env': JSON.stringify({ VITE_API_BASE_URL: '/api', MODE: 'production', DEV: false, PROD: true }),
    },
    logLevel: 'silent',
  })
}

function writePage(name, bundleFile) {
  const scriptUrl = `file://${resolve(OUT_DIR, bundleFile)}`
  const html = [
    '<!doctype html><html><head><meta charset="utf-8"><base href="http://localhost/"></head><body><div id="root"></div>',
    `<script src="${scriptUrl}"></script>`,
    '</body></html>',
  ].join('')
  const file = resolve(OUT_DIR, `${name}.html`)
  writeFileSync(file, html)
  return file
}

function chromiumEnv() {
  const env = { ...process.env }
  const localLibDir = '/tmp/opencode/chromium-libs/usr/lib/x86_64-linux-gnu'
  if (existsSync(localLibDir)) {
    env.LD_LIBRARY_PATH = env.LD_LIBRARY_PATH
      ? `${localLibDir}:${env.LD_LIBRARY_PATH}`
      : localLibDir
  }
  return env
}

function runChromium(pageFile) {
  const dump = execFileSync(
    CHROME,
    [
      '--headless=new',
      '--no-sandbox',
      '--disable-gpu',
      '--disable-dev-shm-usage',
      '--virtual-time-budget=30000',
      '--dump-dom',
      `file://${pageFile}`,
    ],
    { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024, env: chromiumEnv() },
  )
  const match = dump.match(/<pre id="result">([^<]*)<\/pre>/)
  if (!match) {
    throw new Error(`RESULT_NODE_MISSING: ${dump.slice(0, 600).replace(/\s+/g, ' ')}`)
  }
  return JSON.parse(Buffer.from(match[1], 'base64').toString('utf8'))
}

async function main() {
  rmSync(OUT_DIR, { recursive: true, force: true })
  mkdirSync(OUT_DIR, { recursive: true })
  const outFile = resolve(OUT_DIR, 'order-amount.js')
  await bundle(entrySource([
    "import { MemoryRouter, Routes, Route } from 'react-router-dom';",
    "import OrderDetail from './src/pages/OrderDetail.jsx';",
  ], MAIN_BODY), outFile)
  const r = runChromium(writePage('order-amount', 'order-amount.js'))

  const noJsErrors = (r.errors || []).length === 0 ? 1 : 0
  const results = {
    PC_AMOUNT_INPUTS_NUMERIC: r.numberInputsPresent ? 1 : 0,
    PC_PREFILL_VALUES: r.prefillValues ? 1 : 0,
    PC_REJECTS_NON_NUMERIC: r.rejectsNonNumeric ? 1 : 0,
    PC_REJECTS_NEGATIVE: r.rejectsNegative ? 1 : 0,
    PC_INVALID_SUBMIT_BLOCKED: r.invalidSubmitBlocked ? 1 : 0,
    PC_TWO_DECIMALS: r.twoDecimals ? 1 : 0,
    PC_PREVIEW_AND_PAYABLE: r.previewChanged ? 1 : 0,
    PC_CHANGED_ONLY_PAYLOAD: r.changedOnly ? 1 : 0,
    PC_SAVE_SUCCESS_REFRESH: r.saveSuccessRefresh ? 1 : 0,
    PC_PREFILL_REFRESHED: r.prefilledRefreshed ? 1 : 0,
    PC_UNCHANGED_NO_MODIFY: r.unchangedNoModify ? 1 : 0,
    PC_CLEAR_KEEPS_UNMODIFIED: r.clearKeepsUnmodified ? 1 : 0,
    PC_NO_JS_ERRORS: noJsErrors,
  }
  const allPass = Object.values(results).every((v) => v === 1)
  results.PC_UI_EXIT = allPass ? 0 : 1
  for (const [key, value] of Object.entries(results)) {
    console.log(`${key}=${value}`)
  }
  console.error(JSON.stringify(r, null, 2))
  process.exit(allPass ? 0 : 1)
}

main().catch((err) => {
  console.error(err && err.stack ? err.stack : String(err))
  process.exit(2)
})
