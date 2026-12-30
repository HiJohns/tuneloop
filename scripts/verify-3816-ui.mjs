#!/usr/bin/env node
// #3816 — PC 商户管理独立详情/创建/编辑视图真实 DOM 证据（esbuild + headless Chromium）。
// Usage: node scripts/verify-3816-ui.mjs <r1|r2>
//   r1: 列表第 2 页 → 点击商户 → 详情独立视图（无列表表格）→ 返回列表保留分页；
//       深链 /merchants/m2 经 GET /api/merchants/:id 加载；不存在 /merchants/missing 显示
//       「未找到该商户」且无旧提示；merchant_admin 详情默认「所有人」Tab、列表无「创建商户」；无 JS 错误。
//   r2: 列表第 2 页 → 创建商户独立视图（无列表表格）→ 取消返回保留分页；
//       详情 → 编辑基本信息独立视图（mode=edit 且无列表表格）→ 取消返回独立详情；无 JS 错误。
// Emits UI3816_* tokens; exit 0 only when all assertions pass.
// Chromium missing -> CHROMIUM_NOT_FOUND (exit 2, FAIL, never SKIP).
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PC = resolve(ROOT, 'frontend-pc');
const OUT_DIR = resolve(ROOT, 'tmp/verify-3816');
const SCENARIO = process.argv[2] || '';

if (SCENARIO !== 'r1' && SCENARIO !== 'r2') {
  console.error('usage: node scripts/verify-3816-ui.mjs <r1|r2>');
  process.exit(2);
}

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
function setTestStorage(role) {
  const payload = { exp: Math.floor(Date.now() / 1000) + 3600 };
  const token = 'x.' + encode64(JSON.stringify(payload)).replace(/=+$/, '') + '.y';
  localStorage.setItem('token', token);
  localStorage.setItem('token_expiry', String(Date.now() + 3600 * 1000));
  localStorage.setItem('permission_mapping', '{}');
  localStorage.setItem('user_info', '{}');
  localStorage.setItem('user_sys_perm', '0');
  localStorage.setItem('user_cus_perm', '0');
  if (role) localStorage.setItem('user_business_role', role);
  else localStorage.removeItem('user_business_role');
}
if (!window.matchMedia) {
  window.matchMedia = () => ({
    matches: false,
    addListener() {}, removeListener() {},
    addEventListener() {}, removeEventListener() {},
    dispatchEvent() { return false; },
  });
}
function fullText() {
  return (document.body && document.body.textContent) || '';
}
function buttonByText(scope, text) {
  return Array.from(scope.querySelectorAll('button'))
    .find((b) => (b.textContent || '').replace(/\\s+/g, '').includes(text)) || null;
}
function formItemByLabel(labelText) {
  return Array.from(document.querySelectorAll('.ant-form-item')).find((item) => {
    const label = item.querySelector('.ant-form-item-label');
    return !!label && (label.textContent || '').includes(labelText);
  }) || null;
}
function tabByText(text) {
  return Array.from(document.querySelectorAll('.ant-tabs-tab'))
    .find((el) => (el.textContent || '').includes(text)) || null;
}
function activeTabText() {
  const el = document.querySelector('.ant-tabs-tab-active');
  return el ? (el.textContent || '') : '';
}
let __root = null;
let __container = null;
async function mount(entries) {
  if (__root) { __root.unmount(); __root = null; await wait(80); }
  if (__container) { __container.remove(); __container = null; }
  const container = document.createElement('div');
  document.body.appendChild(container);
  __container = container;
  const root = createRoot(container);
  __root = root;
  root.render(
    React.createElement(React.StrictMode, null,
      React.createElement(MemoryRouter, { initialEntries: entries },
        React.createElement(React.Fragment, null,
          React.createElement(LocSpy, null),
          React.createElement(Routes, null,
            React.createElement(Route, { path: '/merchants', element: React.createElement(MerchantManagement) }),
            React.createElement(Route, { path: '/merchants/new', element: React.createElement(MerchantManagement) }),
            React.createElement(Route, { path: '/merchants/:id', element: React.createElement(MerchantManagement) })
          )
        )
      )
    )
  );
  return root;
}
function watchFlash(text) {
  let seen = false;
  const check = () => {
    if ((document.body && document.body.textContent || '').includes(text)) seen = true;
  };
  check();
  const observer = new MutationObserver(check);
  observer.observe(document.body, { childList: true, subtree: true, characterData: true });
  return () => { observer.disconnect(); check(); return seen; };
}
const MERCHANTS = {
  m1: {
    id: 'm1', name: '第2页商户', phone: '13800000001', address: '测试地址一',
    merchant_type: 'full', status: 'active', created_at: '2026-12-01 10:00:00',
    admin_uid: 'u-1', rebate_opt_in: true,
  },
  m2: {
    id: 'm2', name: '深链商户', phone: '13800000002', address: '测试地址二',
    merchant_type: 'controlled', status: 'active', created_at: '2026-12-02 10:00:00',
    admin_uid: 'u-2', rebate_opt_in: false,
  },
  m3: {
    id: 'm3', name: '第一页商户', phone: '13800000003', address: '测试地址三',
    merchant_type: 'full', status: 'active', created_at: '2026-12-03 10:00:00',
    admin_uid: 'u-3', rebate_opt_in: true,
  },
};
async function mockHandler(url, method) {
  if (method === 'GET' && /\\/api\\/merchants(\\?|$)/.test(url)) {
    const q = url.includes('?') ? new URLSearchParams(url.slice(url.indexOf('?') + 1)) : new URLSearchParams();
    const page = Number(q.get('page') || 1);
    if (page === 2) return [200, { code: 20000, data: { list: [MERCHANTS.m1], total: 21 } }];
    return [200, { code: 20000, data: { list: [MERCHANTS.m3], total: 2 } }];
  }
  const detailMatch = url.match(/\\/api\\/merchants\\/([^/?]+)(\\?|$)/);
  if (method === 'GET' && detailMatch) {
    // 真实网络下单条读取通常晚于列表响应返回：延迟以覆盖「列表先回 → 取消深链请求」竞态。
    await wait(180);
    const id = decodeURIComponent(detailMatch[1]);
    if (MERCHANTS[id]) return [200, { code: 20000, data: MERCHANTS[id] }];
    return [404, { code: 40400, message: 'Merchant not found' }];
  }
  if (method === 'GET' && /\\/api\\/admin\\/merchants\\/[^/]+\\/members/.test(url)) {
    return [200, { code: 20000, data: { list: [], total: 0, owner_uid: '', owner_anchor_present: false, viewer_uid: '', viewer_is_owner: false } }];
  }
  return [200, { code: 20000, data: { list: [], total: 0 } }];
}
`;

const MAIN_BODY = `
async function scenarioR1() {
  setTestStorage('');
  await installFetch(mockHandler);
  await mount(['/merchants?page=2&pageSize=20']);
  const listLoaded = await waitFor(() => fullText().includes('第2页商户') && !!document.querySelector('.ant-table'));
  const listTablePresent = !!document.querySelector('.ant-table');

  const rowBtn = buttonByText(document, '第2页商户');
  if (rowBtn) rowBtn.click();
  const detailReady = await waitFor(() => globalThis.__LOC === '/merchants/m1?page=2&pageSize=20' && fullText().includes('商户ID'));
  const detailUrl = globalThis.__LOC === '/merchants/m1?page=2&pageSize=20';
  const detailNoTable = !document.querySelector('.ant-table');
  const detailNameVisible = fullText().includes('第2页商户') && fullText().includes('商户ID');

  const backBtn = document.querySelector('[data-testid="merchant-back-to-list"]');
  if (backBtn) backBtn.click();
  const backReady = await waitFor(() => globalThis.__LOC === '/merchants?page=2&pageSize=20' && !!document.querySelector('.ant-table') && fullText().includes('第2页商户'));
  const activePage = document.querySelector('.ant-pagination-item-active');
  const backRestoresPage = backReady
    && globalThis.__LOC === '/merchants?page=2&pageSize=20'
    && !!activePage && (activePage.textContent || '').trim() === '2';

  const callsBeforeDeep = CALLS.length;
  const stopDeepFlashWatch = watchFlash('未找到该商户');
  await mount(['/merchants/m2']);
  const deepLoaded = await waitFor(() => fullText().includes('深链商户') && fullText().includes('商户ID'));
  const deepNotFoundFlash = stopDeepFlashWatch();
  const deepSpinning = !!document.querySelector('.ant-spin-spinning');
  const deepFetched = CALLS.slice(callsBeforeDeep).some((c) => c.method === 'GET' && /\\/api\\/merchants\\/m2(\\?|$)/.test(c.url));
  const deepReady = deepLoaded && deepFetched && !deepNotFoundFlash && !deepSpinning && !document.querySelector('.ant-table');

  await mount(['/merchants/missing']);
  const notFoundReady = await waitFor(() =>
    !!document.querySelector('[data-testid="merchant-detail-not-found"]') && fullText().includes('未找到该商户'));
  const notFoundNoTable = !document.querySelector('.ant-table');
  const notFoundBack = document.querySelector('[data-testid="merchant-back-to-list"]');
  if (notFoundBack) notFoundBack.click();
  const notFoundBackReady = await waitFor(() => globalThis.__LOC === '/merchants' && !!document.querySelector('.ant-table'));
  const notFoundState = notFoundReady
    && notFoundNoTable
    && !!notFoundBack
    && notFoundBackReady
    && !fullText().includes('请点击左侧商户查看详情');

  setTestStorage('merchant_admin');
  await mount(['/merchants/m1']);
  const maDetailReady = await waitFor(() => fullText().includes('第2页商户') && fullText().includes('商户ID'));
  const maMembersTab = await waitFor(() => activeTabText().includes('所有人'), 3000);
  const maBack = document.querySelector('[data-testid="merchant-back-to-list"]');
  if (maBack) maBack.click();
  const maListReady = await waitFor(() => globalThis.__LOC === '/merchants' && !!document.querySelector('.ant-table'));
  const maCreateHidden = maListReady
    && !Array.from(document.querySelectorAll('button')).some((b) => (b.textContent || '').trim().includes('创建商户'));

  publish({
    listTablePresent: !!listTablePresent,
    detailUrl: !!detailUrl,
    detailNoTable: !!detailNoTable && !!detailReady,
    detailNameVisible: !!detailNameVisible,
    backRestoresPage: !!backRestoresPage,
    deepLinkFetched: !!deepReady,
    notFoundState: !!notFoundState,
    maDetailMembersTab: !!maMembersTab,
    maCreateHidden: !!maCreateHidden,
    errors: ERRORS,
    calls: CALLS,
  });
}

async function scenarioR2() {
  setTestStorage('');
  await installFetch(mockHandler);
  await mount(['/merchants?page=2&pageSize=20']);
  const listLoaded = await waitFor(() => fullText().includes('第2页商户') && !!document.querySelector('.ant-table'));
  const createBtn = buttonByText(document, '创建商户');
  if (createBtn) createBtn.click();
  const createReady = await waitFor(() => globalThis.__LOC === '/merchants/new?page=2&pageSize=20' && !!formItemByLabel('商户名'));
  const createUrl = globalThis.__LOC === '/merchants/new?page=2&pageSize=20';
  const createNoTable = !document.querySelector('.ant-table');
  const createFormVisible = createReady && fullText().includes('创建商户') && !!formItemByLabel('商户名');

  const cancelBtn = buttonByText(document, '取消');
  if (cancelBtn) cancelBtn.click();
  const cancelReady = await waitFor(() => globalThis.__LOC === '/merchants?page=2&pageSize=20' && !!document.querySelector('.ant-table') && fullText().includes('第2页商户'));
  const createCancelRestoresPage = cancelReady && !formItemByLabel('商户名');

  const rowBtn = buttonByText(document, '第2页商户');
  if (rowBtn) rowBtn.click();
  const detailReady = await waitFor(() => globalThis.__LOC === '/merchants/m1?page=2&pageSize=20' && !!buttonByText(document, '编辑基本信息'));
  const editBtn = buttonByText(document, '编辑基本信息');
  if (editBtn) editBtn.click();
  const editReady = await waitFor(() => globalThis.__LOC === '/merchants/m1?mode=edit&page=2&pageSize=20' && fullText().includes('编辑商户：'));
  const editUrl = globalThis.__LOC === '/merchants/m1?mode=edit&page=2&pageSize=20' && fullText().includes('编辑商户：第2页商户');
  const editNoTable = !document.querySelector('.ant-table');
  const editFormVisible = editReady && fullText().includes('编辑商户：第2页商户') && !!formItemByLabel('商户名');

  const cancelEditBtn = buttonByText(document, '取消');
  if (cancelEditBtn) cancelEditBtn.click();
  const editCancelReady = await waitFor(() =>
    globalThis.__LOC === '/merchants/m1?page=2&pageSize=20'
    && fullText().includes('商户ID')
    && !fullText().includes('编辑商户：'));
  const editCancelToDetail = editCancelReady
    && !document.querySelector('.ant-table')
    && fullText().includes('第2页商户');

  publish({
    listLoaded: !!listLoaded,
    createUrl: !!createUrl,
    createNoTable: !!createNoTable,
    createFormVisible: !!createFormVisible,
    createCancelRestoresPage: !!createCancelRestoresPage,
    editUrl: !!editUrl,
    editNoTable: !!editNoTable,
    editFormVisible: !!editFormVisible,
    editCancelToDetail: !!editCancelToDetail,
    errors: ERRORS,
    calls: CALLS,
  });
}

const scenario = ${JSON.stringify(SCENARIO)};
const main = scenario === 'r1' ? scenarioR1 : scenarioR2;
main().then(() => {
  if (__root) { __root.unmount(); __root = null; }
}).catch((err) => {
  publish({ fatal: String((err && err.stack) || err), errors: ERRORS });
});
`;

function entrySource(imports, body) {
  return [
    "import React from 'react';",
    "import { createRoot } from 'react-dom/client';",
    ...imports,
    "import { useLocation } from 'react-router-dom';",
    "function LocSpy() { const loc = useLocation(); globalThis.__LOC = loc.pathname + loc.search; return null; }",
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
    '<!doctype html><html><head><base href="http://localhost/"></head><body>',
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
      '--virtual-time-budget=90000',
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
  const outFile = resolve(OUT_DIR, `merchant-${SCENARIO}.js`);
  await bundle(entrySource([
    "import { MemoryRouter, Routes, Route } from 'react-router-dom';",
    "import MerchantManagement from './src/pages/MerchantManagement.jsx';",
  ], MAIN_BODY), outFile);
  const r = runChromium(writePage(`merchant-${SCENARIO}`, `merchant-${SCENARIO}.js`));
  const noJsErrors = (r.errors || []).length === 0 ? 1 : 0;

  let results;
  if (SCENARIO === 'r1') {
    results = {
      UI3816_R1_LIST_TABLE_PRESENT: r.listTablePresent ? 1 : 0,
      UI3816_R1_DETAIL_URL: r.detailUrl ? 1 : 0,
      UI3816_R1_DETAIL_NO_LIST_TABLE: r.detailNoTable ? 1 : 0,
      UI3816_R1_DETAIL_NAME_VISIBLE: r.detailNameVisible ? 1 : 0,
      UI3816_R1_BACK_RESTORES_PAGE: r.backRestoresPage ? 1 : 0,
      UI3816_R1_DEEP_LINK_FETCHED: r.deepLinkFetched ? 1 : 0,
      UI3816_R1_NOT_FOUND_STATE: r.notFoundState ? 1 : 0,
      UI3816_R1_MA_DETAIL_MEMBERS_TAB: r.maDetailMembersTab ? 1 : 0,
      UI3816_R1_MA_CREATE_HIDDEN: r.maCreateHidden ? 1 : 0,
      UI3816_R1_NO_JS_ERRORS: noJsErrors,
    };
  } else {
    results = {
      UI3816_R2_CREATE_URL: r.createUrl ? 1 : 0,
      UI3816_R2_CREATE_NO_LIST_TABLE: r.createNoTable ? 1 : 0,
      UI3816_R2_CREATE_FORM_VISIBLE: r.createFormVisible ? 1 : 0,
      UI3816_R2_CREATE_CANCEL_RESTORES_PAGE: r.createCancelRestoresPage ? 1 : 0,
      UI3816_R2_EDIT_URL: r.editUrl ? 1 : 0,
      UI3816_R2_EDIT_NO_LIST_TABLE: r.editNoTable ? 1 : 0,
      UI3816_R2_EDIT_FORM_VISIBLE: r.editFormVisible ? 1 : 0,
      UI3816_R2_EDIT_CANCEL_TO_DETAIL: r.editCancelToDetail ? 1 : 0,
      UI3816_R2_NO_JS_ERRORS: noJsErrors,
    };
  }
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
