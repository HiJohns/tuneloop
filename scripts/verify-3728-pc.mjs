#!/usr/bin/env node
// #3728 — PC 维修管理服务单详情 Modal「返程地址 + 顾客手机号」渲染证据（esbuild + headless Chromium）。
// 用法：node scripts/verify-3728-pc.mjs
// 输出：PC_* token 行（stdout）+ 详情 JSON（stderr）；exit 0 仅当断言成立。
// Chromium 缺失 → CHROMIUM_NOT_FOUND（exit 2，判 FAIL 不得 SKIP）。
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PC = resolve(ROOT, 'frontend-pc');
const OUT_DIR = resolve(ROOT, 'tmp/verify-3728/pc');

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
    CALLS.push({ url: target, method: method });
    const result = await handler(target, method);
    return makeResponse(result[0], result[1]);
  };
}
function setTestStorage(cfg) {
  const payload = { exp: Math.floor(Date.now() / 1000) + 3600 };
  const token = 'x.' + encode64(JSON.stringify(payload)).replace(/=+$/, '') + '.y';
  localStorage.setItem('token', token);
  localStorage.setItem('token_expiry', String(Date.now() + 3600 * 1000));
  localStorage.setItem('permission_mapping', JSON.stringify(cfg.mapping || {}));
  localStorage.setItem('user_info', JSON.stringify(cfg.userInfo || {}));
  localStorage.setItem('user_sys_perm', String(cfg.sysPerm || 0));
  localStorage.setItem('user_cus_perm', String(cfg.cusPerm || 0));
  if (cfg.businessRole) localStorage.setItem('user_business_role', cfg.businessRole);
}
function tabLabels() {
  return Array.from(document.querySelectorAll('.ant-tabs-tab')).map((el) => (el.textContent || '').trim());
}
function clickTab(label) {
  const tab = Array.from(document.querySelectorAll('.ant-tabs-tab')).find((el) => (el.textContent || '').includes(label));
  if (tab) tab.click();
}
function rowByText(text) {
  return Array.from(document.querySelectorAll('.ant-table-tbody tr.ant-table-row'))
    .find((r) => (r.textContent || '').includes(text)) || null;
}
function modalTexts() {
  return Array.from(document.querySelectorAll('.ant-modal-wrap'))
    .filter((el) => el.style.display !== 'none' && (el.innerText || '').trim().length > 0)
    .map((el) => el.innerText || '');
}
function anyModalText() {
  return modalTexts().join('\\n');
}
async function openDetailForCode(code) {
  const row = rowByText(code);
  if (!row) return false;
  const link = Array.from(row.querySelectorAll('a')).find((a) => (a.textContent || '').trim() === '详情');
  if (!link) return false;
  link.click();
  await wait(1500);
  return true;
}
`;

const BODY = `
async function main() {
  const mapping = { 'instrument:read': 0, 'repair:read': 1, 'instrument:price_config': 2, 'instrument:maintain': 3 };
  setTestStorage({
    mapping,
    userInfo: { role: 'owner', businessRole: 'merchant_admin', roles: ['merchant_admin'] },
    sysPerm: 0,
    cusPerm: (1 << 1) | (1 << 2),
    businessRole: 'merchant_admin',
  });

  const serviceRows = [
    { id: 'row-a', repair_code: 'S3728A', status: 'pending_quote', description: '联系信息 A', customer_name: '顾客甲', customer_phone: '13900003728', technician_name: '测试维修师', quote_total_cents: 20000, paid_cents: 0, cash_paid_cents: 0, coupon_discount_cents: 0, shortfall_cents: 0, created_at: '2026-12-26T01:00:00Z', updated_at: '2026-12-26T01:05:00Z' },
    { id: 'row-b', repair_code: 'S3728B', status: 'pending_quote', description: '联系信息 B', customer_name: '顾客乙', customer_phone: '', technician_name: '测试维修师', quote_total_cents: 20000, paid_cents: 0, cash_paid_cents: 0, coupon_discount_cents: 0, shortfall_cents: 0, created_at: '2026-12-26T01:00:00Z', updated_at: '2026-12-26T01:05:00Z' },
  ];
  const detailA = {
    repair: { id: 'row-a', repair_code: 'S3728A', status: 'pending_quote', description: '联系信息 A', return_address: '上海市徐汇区返程地址 3728' },
    customer: { name: '顾客甲', phone: '13900003728', address: '上海市黄浦区历史地址' },
    logistics_fees: [],
    timeline: [],
  };
  const detailB = {
    repair: { id: 'row-b', repair_code: 'S3728B', status: 'pending_quote', description: '联系信息 B', return_address: '' },
    customer: { name: '顾客乙', phone: '', address: '上海市黄浦区历史地址' },
    logistics_fees: [],
    timeline: [],
  };

  await installFetch(async (url) => {
    if (url.includes('/api/site-members/me')) {
      return [200, { code: 20000, data: { repair_access: {
        context: 'merchant', roles: ['merchant_admin'],
        tabs: ['service', 'warranty'], default_tab: 'service',
        work_scopes: ['all', 'unassigned'], default_work_scope: 'all',
        service_scopes: ['all'], default_service_scope: 'all', can_claim: false,
      } } }];
    }
    if (url.includes('/api/merchant/repair-requests')) {
      return [200, { code: 20000, data: { list: [], total: 0 } }];
    }
    if (url.includes('/api/admin/repair-services')) {
      return [200, { code: 20000, data: { list: serviceRows, total: serviceRows.length, page: 1, page_size: 25 } }];
    }
    if (url.includes('/api/user/repair-services/row-a')) {
      return [200, { code: 20000, data: detailA }];
    }
    if (url.includes('/api/user/repair-services/row-b')) {
      return [200, { code: 20000, data: detailB }];
    }
    return [200, { code: 20000, data: {} }];
  });

  const root = createRoot(document.getElementById('root'));
  root.render(
    React.createElement(
      MemoryRouter,
      { initialEntries: ['/repair/requests?tab=service'] },
      React.createElement(MerchantRepairList),
    ),
  );
  await wait(1500);
  const labels = tabLabels();
  if (labels.some((l) => l.includes('服务单')) && !rowByText('S3728A')) {
    clickTab('服务单');
    await wait(1500);
  }

  const openedA = await openDetailForCode('S3728A');
  const modalA = anyModalText();
  const closeBtn = document.querySelector('.ant-modal-close');
  if (closeBtn) closeBtn.click();
  await wait(900);

  const openedB = await openDetailForCode('S3728B');
  const modalB = anyModalText();

  publish({
    labels,
    openedA,
    openedB,
    modalA: modalA.slice(0, 4000),
    modalB: modalB.slice(0, 4000),
    errors: ERRORS,
  });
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
      '--virtual-time-budget=30000',
      '--dump-dom',
      `file://${pageFile}`,
    ],
    { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 },
  );
  const match = dump.match(/<pre id="result">([^<]*)<\/pre>/);
  if (!match) {
    throw new Error(`RESULT_NODE_MISSING: ${dump.slice(0, 600).replace(/\s+/g, ' ')}`);
  }
  return JSON.parse(Buffer.from(match[1], 'base64').toString('utf8'));
}

function emit(map) {
  for (const [key, value] of Object.entries(map)) {
    console.log(`${key}=${value}`);
  }
}

async function main() {
  rmSync(OUT_DIR, { recursive: true, force: true });
  mkdirSync(OUT_DIR, { recursive: true });
  const bundleFile = resolve(OUT_DIR, 'bundle.js');
  await bundle(entrySource([
    "import { MemoryRouter } from 'react-router-dom';",
    "import MerchantRepairList from './src/pages/admin/repair/MerchantRepairList.jsx';",
  ], BODY), bundleFile);
  const page = runChromium(writePage('service_detail_contact', './bundle.js'));
  const modalA = page.modalA || '';
  const modalB = page.modalB || '';
  const oldAbsent = !modalA.includes('service_address') && !modalA.includes('上门/发回地址') &&
    !modalB.includes('service_address') && !modalB.includes('上门/发回地址');

  const addressOk = page.openedA === true && page.openedB === true &&
    modalA.includes('返程地址') && modalA.includes('上海市徐汇区返程地址 3728') &&
    modalB.includes('返程地址') && modalB.includes('上海市黄浦区历史地址');
  const phoneOk = page.openedA === true && page.openedB === true &&
    modalA.includes('顾客手机号') && modalA.includes('13900003728') &&
    modalB.includes('顾客手机号') && modalB.includes('未提供');
  const fatal = (page.errors || []).length > 0 ? 1 : 0;
  const ok = addressOk && phoneOk && oldAbsent && fatal === 0;

  emit({
    PC_DETAIL_ADDRESS: addressOk ? 1 : 0,
    PC_DETAIL_PHONE: phoneOk ? 1 : 0,
    PC_RENDER_FATAL: fatal,
    PC_CONTACT_RENDER_EXIT: ok ? 0 : 1,
  });
  console.error(JSON.stringify({
    labels: page.labels,
    openedA: page.openedA,
    openedB: page.openedB,
    modalA,
    modalB,
    errors: page.errors,
  }, null, 2));
  process.exit(ok ? 0 : 1);
}

main().catch((err) => {
  console.error(err && err.stack ? err.stack : String(err));
  process.exit(2);
});
