#!/usr/bin/env node
// #3781 — PC 商户分账配置表单真实 DOM 证据（headless Chromium）。
// Usage: node scripts/verify-3781-ui.mjs
// 渲染真实 MerchantManagement.jsx（MemoryRouter /merchants → 详情 → 分账配置 Tab）：
//   1) 比例为数字输入（role=spinbutton）+ `%` 后缀；
//   2) 输入 150 提交 → 含 0–100 中文校验且不发出 PUT；
//   3) 输入 30 + 保存 → PUT profit_share_ratio===30（先填必填接收方字段）；
//   4) 开关旁说明逐字可见；
//   5) 关闭开关保存 → PUT is_enabled=false；切 Tab 重新 GET → 开关仍关、比例 30；
//   6) 无 JS 错误。
// Emits UI3781_* tokens; exit 0 only when all assertions pass.
// Chromium missing -> CHROMIUM_NOT_FOUND (exit 2, FAIL, never SKIP).
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PC = resolve(ROOT, 'frontend-pc');
const OUT_DIR = resolve(ROOT, 'tmp/verify-3781');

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
  localStorage.setItem('permission_mapping', '{}');
  localStorage.setItem('user_info', '{}');
  localStorage.setItem('user_sys_perm', '0');
  localStorage.setItem('user_cus_perm', '0');
}
try { window.history.replaceState = function () {}; } catch (e) {}
function fullText() {
  return (document.body && document.body.textContent) || '';
}
function formItemByLabel(labelText) {
  return Array.from(document.querySelectorAll('.ant-form-item')).find((item) => {
    const label = item.querySelector('.ant-form-item-label');
    return !!label && (label.textContent || '').includes(labelText);
  }) || null;
}
function setInputValue(input, value) {
  if (!input) return false;
  input.focus();
  const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
  setter.call(input, String(value));
  input.dispatchEvent(new Event('input', { bubbles: true }));
  input.dispatchEvent(new Event('change', { bubbles: true }));
  return true;
}
function tabByText(text) {
  return Array.from(document.querySelectorAll('.ant-tabs-tab'))
    .find((el) => (el.textContent || '').includes(text)) || null;
}
function buttonByText(scope, text) {
  return Array.from(scope.querySelectorAll('button'))
    .find((b) => (b.textContent || '').includes(text)) || null;
}
async function chooseSelectOption(item, optionText) {
  if (!item) return false;
  const selector = item.querySelector('.ant-select-selector');
  if (!selector) return false;
  selector.click();
  const ok = await waitFor(() =>
    Array.from(document.querySelectorAll('.ant-select-item-option'))
      .some((el) => (el.textContent || '').includes(optionText)), 3000);
  if (!ok) return false;
  const option = Array.from(document.querySelectorAll('.ant-select-item-option'))
    .find((el) => (el.textContent || '').includes(optionText));
  option.click();
  await wait(80);
  return true;
}
`;

const MAIN_BODY = `
async function main() {
  setTestStorage();
  let stored = {
    id: 'cfg-1',
    tenant_id: 't-1',
    receiver_type: 'merchant',
    receiver_account: '1900003781',
    profit_share_ratio: 0,
    is_enabled: true,
  };
  const merchant = {
    id: 'm-1',
    name: '3781商户',
    phone: '13800003781',
    address: '测试地址',
    merchant_type: 'full',
    status: 'active',
    created_at: '2026-12-27 10:00:00',
    admin_uid: 'u-1',
    rebate_opt_in: true,
  };
  await installFetch(async (url, method, body) => {
    if (url.includes('/api/merchants') && method === 'GET') {
      return [200, { code: 20000, data: { list: [merchant], total: 1 } }];
    }
    if (url.includes('/api/admin/merchant/m-1/settlement') && method === 'GET') {
      return [200, { code: 20000, data: stored ? { ...stored } : null }];
    }
    if (url.includes('/api/admin/merchant/m-1/settlement') && method === 'PUT') {
      stored = {
        id: 'cfg-1',
        tenant_id: 't-1',
        receiver_type: body.receiver_type,
        receiver_account: body.receiver_account,
        profit_share_ratio: body.profit_share_ratio,
        is_enabled: body.is_enabled,
      };
      return [200, { code: 20000, data: { ...stored } }];
    }
    return [200, { code: 20000, data: {} }];
  });

  const rootEl = document.getElementById('root');
  const root = createRoot(rootEl);
  root.render(
    React.createElement(MemoryRouter, { initialEntries: ['/merchants'] },
      React.createElement(Routes, null,
        React.createElement(Route, { path: '/merchants', element: React.createElement(MerchantManagement) }),
        React.createElement(Route, { path: '/merchants/:id', element: React.createElement(MerchantManagement) })
      )
    )
  );

  const listLoaded = await waitFor(() => fullText().includes('3781商户'));
  const nameBtn = buttonByText(rootEl, '3781商户');
  if (nameBtn) nameBtn.click();
  const detailLoaded = await waitFor(() => !!tabByText('分账配置'), 5000);
  const settleTab = tabByText('分账配置');
  if (settleTab) settleTab.click();

  const ratioReady = await waitFor(() => {
    const item = formItemByLabel('分账比例');
    return !!item && !!item.querySelector('input');
  }, 5000);
  const ratioItem = formItemByLabel('分账比例');
  let ratioInput = ratioItem ? ratioItem.querySelector('input') : null;
  const numberInputPresent = ratioItem ? (
    !!ratioItem.querySelector('.ant-input-number') &&
    !!ratioInput &&
    (ratioInput.getAttribute('role') === 'spinbutton' || ratioInput.getAttribute('type') === 'number')
  ) : false;
  const percentSuffix = ratioItem ? (
    (ratioItem.textContent || '').includes('%') &&
    Array.from(ratioItem.querySelectorAll('*'))
      .some((el) => (el.textContent || '').trim() === '%' && el.children.length === 0)
  ) : false;

  // Wait for the GET-backed initial values (receiver fields + ratio) to land.
  const initialLoaded = await waitFor(() => {
    const item = formItemByLabel('分账比例');
    const input = item ? item.querySelector('input') : null;
    return !!input && String(input.value) === '0';
  }, 5000);
  await wait(80);
  if (ratioInput) ratioInput = formItemByLabel('分账比例').querySelector('input');

  const putsBeforeInvalid = CALLS.filter((c) => c.method === 'PUT' && c.url.includes('/settlement')).length;

  // 1) Invalid 150 → validation error with 0–100, no PUT.
  setInputValue(ratioInput, '150');
  await wait(60);
  const saveBtn = buttonByText(rootEl, '保存分账配置');
  if (saveBtn) saveBtn.click();
  await wait(500);
  const ratioAfterInvalid = formItemByLabel('分账比例');
  const errorText = ratioAfterInvalid
    ? Array.from(ratioAfterInvalid.querySelectorAll('.ant-form-item-explain-error'))
      .map((el) => el.textContent || '').join(' ')
    : '';
  const invalidOverShowsError = errorText.includes('0–100');
  const putsAfterInvalid = CALLS.filter((c) => c.method === 'PUT' && c.url.includes('/settlement')).length;
  const invalidSubmitBlocked = putsAfterInvalid === putsBeforeInvalid;

  // 2) Valid 30 + save → PUT profit_share_ratio === 30.
  setInputValue(ratioInput, '30');
  await wait(80);
  const saveBtn2 = buttonByText(rootEl, '保存分账配置');
  if (saveBtn2) saveBtn2.click();
  const validPutSeen = await waitFor(() =>
    CALLS.some((c) => c.method === 'PUT' && c.url.includes('/settlement')
      && c.body && c.body.profit_share_ratio === 30), 5000);
  await wait(150);

  // 3) Switch hint exact text.
  const hintEl = document.querySelector('[data-testid="settlement-enabled-hint"]');
  const switchHintText = !!hintEl
    && (hintEl.textContent || '').trim() === '仅启用后参与分账；关闭保留配置但暂不生效';

  // 4) Turn switch off + save → PUT is_enabled === false.
  const switchEl = document.querySelector('.ant-switch');
  const switchInitialOn = !!switchEl && switchEl.getAttribute('aria-checked') === 'true';
  if (switchEl) switchEl.click();
  await wait(120);
  const switchOffUi = !!switchEl && switchEl.getAttribute('aria-checked') === 'false';
  const putsBeforeOff = CALLS.filter((c) => c.method === 'PUT' && c.url.includes('/settlement')).length;
  const saveBtn3 = buttonByText(rootEl, '保存分账配置');
  if (saveBtn3) saveBtn3.click();
  const offPutSeen = await waitFor(() => {
    const puts = CALLS.filter((c) => c.method === 'PUT' && c.url.includes('/settlement'));
    return puts.length > putsBeforeOff
      && puts.some((c) => c.method === 'PUT' && c.url.includes('/settlement')
        && c.body && c.body.is_enabled === false);
  }, 5000);
  await wait(150);

  // 5) Switch tabs away and back → re-GET; switch still off, ratio 30.
  const infoTab = tabByText('编辑信息');
  if (infoTab) infoTab.click();
  await wait(200);
  const getsBeforeReload = CALLS.filter((c) => c.method === 'GET' && c.url.includes('/settlement')).length;
  const settleTab2 = tabByText('分账配置');
  if (settleTab2) settleTab2.click();
  await waitFor(() =>
    CALLS.filter((c) => c.method === 'GET' && c.url.includes('/settlement')).length > getsBeforeReload, 5000);
  await wait(250);
  const switchAfterReload = document.querySelector('.ant-switch');
  const ratioAfterReload = formItemByLabel('分账比例');
  const ratioReloadedInput = ratioAfterReload ? ratioAfterReload.querySelector('input') : null;
  const switchOffReloaded = !!switchAfterReload
    && switchAfterReload.getAttribute('aria-checked') === 'false'
    && !!ratioReloadedInput
    && String(ratioReloadedInput.value) === '30';

  publish({
    listLoaded: !!listLoaded,
    detailLoaded: !!detailLoaded,
    ratioReady: !!ratioReady,
    initialLoaded: !!initialLoaded,
    numberInputPresent: !!numberInputPresent,
    percentSuffix: !!percentSuffix,
    ratioAfterInvalidFound: !!ratioAfterInvalid,
    errorText: errorText,
    invalidOverShowsError: !!invalidOverShowsError,
    invalidSubmitBlocked: !!invalidSubmitBlocked,
    validPutSeen: !!validPutSeen,
    switchHintText: !!switchHintText,
    switchInitialOn: !!switchInitialOn,
    switchOffUi: !!switchOffUi,
    offPutSeen: !!offPutSeen,
    switchOffReloaded: !!switchOffReloaded,
    errors: ERRORS,
    calls: CALLS,
  });
  root.unmount();
}
main();
`;

function entrySource(imports, body) {
  return [
    "import React from 'react';",
    "import { createRoot } from 'react-dom/client';",
    ...imports,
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
    loader: { '.css': 'text' },
    define: {
      'process.env.NODE_ENV': '"production"',
      'import.meta.env': JSON.stringify({ VITE_API_BASE_URL: '/api', MODE: 'production', DEV: false, PROD: true }),
    },
    logLevel: 'silent',
  });
}

function writePage(name, bundleFile) {
  const scriptUrl = `file://${resolve(OUT_DIR, bundleFile)}`;
  const html = [
    '<!doctype html><html><head><base href="http://localhost/"></head><body><div id="root"></div>',
    `<script src="${scriptUrl}"></script>`,
    '</body></html>',
  ].join('');
  const file = resolve(OUT_DIR, `${name}.html`);
  writeFileSync(file, html);
  return file;
}

function chromiumEnv() {
  const env = { ...process.env };
  const localLibDir = '/tmp/opencode/chromium-libs/usr/lib/x86_64-linux-gnu';
  if (existsSync(localLibDir)) {
    env.LD_LIBRARY_PATH = env.LD_LIBRARY_PATH
      ? `${localLibDir}:${env.LD_LIBRARY_PATH}`
      : localLibDir;
  }
  return env;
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
  );
  const match = dump.match(/<pre id="result">([^<]*)<\/pre>/);
  if (!match) {
    throw new Error(`RESULT_NODE_MISSING: ${dump.slice(0, 600).replace(/\s+/g, ' ')}`);
  }
  return JSON.parse(Buffer.from(match[1], 'base64').toString('utf8'));
}

async function main() {
  rmSync(OUT_DIR, { recursive: true, force: true });
  mkdirSync(OUT_DIR, { recursive: true });
  const outFile = resolve(OUT_DIR, 'settlement.js');
  await bundle(entrySource([
    "import { MemoryRouter, Routes, Route } from 'react-router-dom';",
    "import MerchantManagement from './src/pages/MerchantManagement.jsx';",
  ], MAIN_BODY), outFile);
  const r = runChromium(writePage('settlement', 'settlement.js'));

  const noJsErrors = (r.errors || []).length === 0 ? 1 : 0;
  const results = {
    UI3781_NUMBER_INPUT_PRESENT: r.numberInputPresent ? 1 : 0,
    UI3781_INPUT_PERCENT_SUFFIX: r.percentSuffix ? 1 : 0,
    UI3781_INVALID_OVER_SHOWS_ERROR: r.invalidOverShowsError ? 1 : 0,
    UI3781_INVALID_SUBMIT_BLOCKED: r.invalidSubmitBlocked ? 1 : 0,
    UI3781_VALID_RATIO_SAVED: r.validPutSeen ? 1 : 0,
    UI3781_SWITCH_HINT_TEXT: r.switchHintText ? 1 : 0,
    UI3781_SWITCH_OFF_SAVED: (r.switchOffUi && r.offPutSeen) ? 1 : 0,
    UI3781_SWITCH_OFF_RELOADED: r.switchOffReloaded ? 1 : 0,
    UI3781_NO_JS_ERRORS: noJsErrors,
  };
  for (const [key, value] of Object.entries(results)) {
    console.log(`${key}=${value}`);
  }
  console.error(JSON.stringify(r, null, 2));
  const ok = Object.values(results).every((v) => v === 1);
  process.exit(ok ? 0 : 1);
}

main().catch((err) => {
  console.error(err && err.stack ? err.stack : String(err));
  process.exit(2);
});
