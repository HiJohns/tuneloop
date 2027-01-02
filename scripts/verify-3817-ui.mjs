#!/usr/bin/env node
// #3817 — PC settlement personal receiver QR authorization real DOM evidence.
// Usage: node scripts/verify-3817-ui.mjs
// Renders real MerchantManagement.jsx + settlementForm.js in headless Chromium:
//   1) personal type shows QR panel, no manual openid input;
//   2) pending→expired prompt + refresh; pending→cancelled prompt; poll failure prompt;
//   3) pending→authorized shows name + mask (no raw openid), PUT carries receiver_auth_id only;
//   4) existing saved personal config re-loads and PUT carries keep_existing_receiver;
//   5) merchant type keeps receiver_account input and PUT payload;
//   6) no JS errors.
// Emits UI3817_* tokens; exit 0 only when all assertions pass.
// Chromium missing -> CHROMIUM_NOT_FOUND (exit 2, never SKIP).
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PC = resolve(ROOT, 'frontend-pc');
const OUT_DIR = resolve(ROOT, 'tmp/verify-3817');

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
async function waitFor(fn, timeout = 12000) {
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
function testId(id) {
  return document.querySelector('[data-testid="' + id + '"]');
}
async function chooseSelectOption(item, optionText) {
  if (!item) return false;
  const selector = item.querySelector('.ant-select-selector');
  if (!selector) return false;
  selector.dispatchEvent(new MouseEvent('mousedown', { bubbles: true, cancelable: true }));
  selector.click();
  const ok = await waitFor(() =>
    Array.from(document.querySelectorAll('.ant-select-item-option'))
      .some((el) => (el.textContent || '').includes(optionText)), 6000);
  if (!ok) return false;
  const option = Array.from(document.querySelectorAll('.ant-select-item-option'))
    .find((el) => (el.textContent || '').includes(optionText));
  option.click();
  await wait(300);
  return true;
}
`;

const MAIN_BODY = `
async function main() {
  setTestStorage();
  const RAW_OPENID = 'wx-openid-raw-authorize';
  let stored = {
    id: 'cfg-1',
    tenant_id: 't-1',
    receiver_type: 'merchant',
    receiver_account: '1900003817',
    profit_share_ratio: 10,
    is_enabled: true,
  };
  let authCreates = 0;
  let pollMode = 'expire';
  const pollCounts = {};
  const merchant = {
    id: 'm-1',
    name: '3817商户',
    phone: '13800003817',
    address: '测试地址',
    merchant_type: 'full',
    status: 'active',
    created_at: '2026-12-29 10:00:00',
    admin_uid: 'u-1',
    rebate_opt_in: true,
  };
  await installFetch(async (url, method, body) => {
    if (url.includes('/api/merchants') && method === 'GET') {
      return [200, { code: 20000, data: { list: [merchant], total: 1 } }];
    }
    if (url.match(/\\/api\\/admin\\/merchant\\/m-1\\/settlement$/) && method === 'GET') {
      return [200, { code: 20000, data: stored ? { ...stored } : null }];
    }
    if (url.match(/\\/api\\/admin\\/merchant\\/m-1\\/settlement$/) && method === 'PUT') {
      stored = {
        ...(stored || {}),
        id: 'cfg-1',
        tenant_id: 't-1',
        receiver_type: body.receiver_type,
        receiver_account: body.receiver_type === 'personal_openid' ? '' : body.receiver_account,
        profit_share_ratio: body.profit_share_ratio,
        is_enabled: body.is_enabled,
      };
      return [200, { code: 20000, data: { ...stored } }];
    }
    if (url.match(/\\/api\\/admin\\/merchant\\/m-1\\/settlement\\/receiver-auth$/) && method === 'POST') {
      authCreates += 1;
      const id = 'auth-' + authCreates;
      pollCounts[id] = 0;
      return [200, {
        code: 20000,
        data: {
          auth_id: id,
          status: 'pending',
          wxacode_base64: 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAAB',
          expires_at: '2026-12-30T00:05:00Z',
          receiver_name: '',
          receiver_account_masked: '',
        },
      }];
    }
    const pollMatch = url.match(/\\/api\\/admin\\/merchant\\/m-1\\/settlement\\/receiver-auth\\/(auth-\\d+)$/);
    if (pollMatch && method === 'GET') {
      const id = pollMatch[1];
      pollCounts[id] = (pollCounts[id] || 0) + 1;
      if (pollMode === 'pollfail') {
        return [500, { code: 50000, message: 'poll failed' }];
      }
      if (pollMode === 'expire') {
        if (pollCounts[id] >= 2) {
          return [200, { code: 20000, data: { auth_id: id, status: 'expired', receiver_name: '', receiver_account_masked: '' } }];
        }
        return [200, { code: 20000, data: { auth_id: id, status: 'pending', receiver_name: '', receiver_account_masked: '' } }];
      }
      if (pollMode === 'cancel') {
        if (pollCounts[id] >= 2) {
          return [200, { code: 20000, data: { auth_id: id, status: 'cancelled', receiver_name: '', receiver_account_masked: '' } }];
        }
        return [200, { code: 20000, data: { auth_id: id, status: 'pending', receiver_name: '', receiver_account_masked: '' } }];
      }
      if (pollMode === 'authorize') {
        if (pollCounts[id] >= 2) {
          return [200, { code: 20000, data: {
            auth_id: id,
            status: 'authorized',
            receiver_name: '授权人甲',
            receiver_account_masked: 'wx-a****6789',
          } }];
        }
        return [200, { code: 20000, data: { auth_id: id, status: 'pending', receiver_name: '', receiver_account_masked: '' } }];
      }
      return [200, { code: 20000, data: { auth_id: id, status: 'pending', receiver_name: '', receiver_account_masked: '' } }];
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

  await waitFor(() => fullText().includes('3817商户'), 8000);
  const nameBtn = buttonByText(rootEl, '3817商户');
  if (nameBtn) nameBtn.click();
  await waitFor(() => !!tabByText('分账配置'), 8000);
  const settleTab = tabByText('分账配置');
  if (settleTab) settleTab.click();
  await waitFor(() => {
    const item = formItemByLabel('分账比例');
    const input = item ? item.querySelector('input') : null;
    return !!input && String(input.value) === '10';
  }, 8000);

  // 1) Select personal type → auto POST create + QR visible, no manual openid input.
  const typeItem = formItemByLabel('接收方类型');
  await chooseSelectOption(typeItem, '个人微信（扫码授权）');
  const qrVisible = await waitFor(() => {
    const img = testId('settlement-receiver-qr');
    return !!img && String(img.getAttribute('src') || '').startsWith('data:image/png;base64,');
  }, 8000);
  const accountItemGone = !formItemByLabel('接收方账号');
  const noLegacyPlaceholder = !Array.from(document.querySelectorAll('input'))
    .some((input) => String(input.getAttribute('placeholder') || '').toLowerCase().includes('openid'));
  const noManualOpenidInput = accountItemGone && noLegacyPlaceholder;

  // 2) pending→expired prompt + refresh button.
  const expiredPrompt = await waitFor(() => fullText().includes('二维码已过期，请点击「刷新二维码」重新获取'), 12000);
  const refreshBtn = testId('settlement-receiver-auth-refresh');
  if (refreshBtn) refreshBtn.click();
  await waitFor(() => CALLS.filter((c) => c.method === 'POST' && c.url.includes('/settlement/receiver-auth')).length >= 2, 8000);

  // 3) pending→cancelled prompt.
  pollMode = 'cancel';
  const cancelledPrompt = await waitFor(() => fullText().includes('授权已取消，请点击「刷新二维码」重新扫码'), 12000);
  const refreshBtn2 = testId('settlement-receiver-auth-refresh');
  if (refreshBtn2) refreshBtn2.click();
  await waitFor(() => CALLS.filter((c) => c.method === 'POST' && c.url.includes('/settlement/receiver-auth')).length >= 3, 8000);

  // 4) poll failure prompt.
  pollMode = 'pollfail';
  const pollFailedPrompt = await waitFor(() => fullText().includes('授权状态查询失败，请点击「刷新二维码」重试'), 12000);
  const refreshBtn3 = testId('settlement-receiver-auth-refresh');
  if (refreshBtn3) refreshBtn3.click();
  await waitFor(() => CALLS.filter((c) => c.method === 'POST' && c.url.includes('/settlement/receiver-auth')).length >= 4, 8000);

  // 5) pending→authorized shows name + mask, no raw openid; save PUT has auth id only.
  pollMode = 'authorize';
  const authorizedDisplay = await waitFor(() => {
    const nameEl = testId('settlement-receiver-name');
    const maskEl = testId('settlement-receiver-masked');
    return !!nameEl && (nameEl.textContent || '').includes('授权人甲')
      && !!maskEl && (maskEl.textContent || '').includes('wx-a****6789')
      && fullText().includes('已授权');
  }, 14000);
  const authorizedMaskedNoRaw = authorizedDisplay && !fullText().includes(RAW_OPENID);
  const ratioItem = formItemByLabel('分账比例');
  const ratioInput = ratioItem ? ratioItem.querySelector('input') : null;
  setInputValue(ratioInput, '25');
  await wait(120);
  const putsBefore = CALLS.filter((c) => c.method === 'PUT' && c.url.includes('/settlement')).length;
  const saveBtn = buttonByText(rootEl, '保存分账配置');
  if (saveBtn) saveBtn.click();
  const authPutSeen = await waitFor(() =>
    CALLS.filter((c) => c.method === 'PUT' && c.url.includes('/settlement')).length > putsBefore, 8000);
  const authPut = CALLS.filter((c) => c.method === 'PUT' && c.url.includes('/settlement')).slice(-1)[0];
  const putAuthIdOnly = !!authPutSeen && !!authPut && authPut.body
    && authPut.body.receiver_type === 'personal_openid'
    && typeof authPut.body.receiver_auth_id === 'string' && authPut.body.receiver_auth_id.startsWith('auth-')
    && !Object.prototype.hasOwnProperty.call(authPut.body, 'receiver_account')
    && authPut.body.profit_share_ratio === 25;

  // 6) Existing saved personal config reloads with keep_existing_receiver payload.
  stored = {
    id: 'cfg-1',
    tenant_id: 't-1',
    receiver_type: 'personal_openid',
    receiver_account: '',
    receiver_name: '已存收款人',
    receiver_account_masked: 'wx-e****9999',
    profit_share_ratio: 18,
    is_enabled: true,
  };
  const infoTab = tabByText('编辑信息');
  if (infoTab) infoTab.click();
  await wait(300);
  const settleTab2 = tabByText('分账配置');
  if (settleTab2) settleTab2.click();
  const savedDisplayed = await waitFor(() => fullText().includes('已存收款人') && fullText().includes('wx-e****9999'), 8000);
  const putsBeforeKeep = CALLS.filter((c) => c.method === 'PUT' && c.url.includes('/settlement')).length;
  const saveBtn2 = buttonByText(rootEl, '保存分账配置');
  if (saveBtn2) saveBtn2.click();
  const keepPutSeen = await waitFor(() =>
    CALLS.filter((c) => c.method === 'PUT' && c.url.includes('/settlement')).length > putsBeforeKeep, 8000);
  const keepPut = CALLS.filter((c) => c.method === 'PUT' && c.url.includes('/settlement')).slice(-1)[0];
  const keepExistingPayload = savedDisplayed && !!keepPutSeen && !!keepPut && keepPut.body
    && keepPut.body.receiver_type === 'personal_openid'
    && keepPut.body.keep_existing_receiver === true
    && !Object.prototype.hasOwnProperty.call(keepPut.body, 'receiver_account')
    && keepPut.body.profit_share_ratio === 18;

  // 7) Switch back to merchant type: receiver_account input works and PUT includes it.
  const typeItem2 = formItemByLabel('接收方类型');
  await chooseSelectOption(typeItem2, '商户号');
  const merchantInputReady = await waitFor(() => {
    const item = formItemByLabel('接收方账号');
    return !!item && !!item.querySelector('input')
      && String(item.querySelector('input').getAttribute('placeholder') || '').includes('请输入商户号');
  }, 8000);
  const accountItem2 = formItemByLabel('接收方账号');
  const accountInput = accountItem2 ? accountItem2.querySelector('input') : null;
  setInputValue(accountInput, '1900009999');
  await wait(120);
  const putsBeforeMerchant = CALLS.filter((c) => c.method === 'PUT' && c.url.includes('/settlement')).length;
  const saveBtn3 = buttonByText(rootEl, '保存分账配置');
  if (saveBtn3) saveBtn3.click();
  const merchantPutSeen = await waitFor(() =>
    CALLS.filter((c) => c.method === 'PUT' && c.url.includes('/settlement')).length > putsBeforeMerchant, 8000);
  const merchantPut = CALLS.filter((c) => c.method === 'PUT' && c.url.includes('/settlement')).slice(-1)[0];
  const merchantInputStillWorks = merchantInputReady && !!merchantPutSeen && !!merchantPut && merchantPut.body
    && merchantPut.body.receiver_type === 'merchant'
    && merchantPut.body.receiver_account === '1900009999';

  publish({
    qrVisible: !!qrVisible,
    noManualOpenidInput: !!noManualOpenidInput,
    expiredPrompt: !!expiredPrompt,
    cancelledPrompt: !!cancelledPrompt,
    pollFailedPrompt: !!pollFailedPrompt,
    authorizedDisplay: !!authorizedDisplay,
    authorizedMaskedNoRaw: !!authorizedMaskedNoRaw,
    putAuthIdOnly: !!putAuthIdOnly,
    keepExistingPayload: !!keepExistingPayload,
    merchantInputStillWorks: !!merchantInputStillWorks,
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
      '--virtual-time-budget=120000',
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
    UI3817_NO_MANUAL_OPENID_INPUT: r.noManualOpenidInput ? 1 : 0,
    UI3817_QR_VISIBLE: r.qrVisible ? 1 : 0,
    UI3817_EXPIRED_PROMPT: r.expiredPrompt ? 1 : 0,
    UI3817_CANCELLED_PROMPT: r.cancelledPrompt ? 1 : 0,
    UI3817_POLL_FAILED_PROMPT: r.pollFailedPrompt ? 1 : 0,
    UI3817_AUTHORIZED_DISPLAY: r.authorizedDisplay ? 1 : 0,
    UI3817_AUTHORIZED_MASKED_NO_RAW: r.authorizedMaskedNoRaw ? 1 : 0,
    UI3817_PUT_AUTH_ID_ONLY: r.putAuthIdOnly ? 1 : 0,
    UI3817_KEEP_EXISTING_PAYLOAD: r.keepExistingPayload ? 1 : 0,
    UI3817_MERCHANT_INPUT_STILL_WORKS: r.merchantInputStillWorks ? 1 : 0,
    UI3817_NO_JS_ERRORS: noJsErrors,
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
