#!/usr/bin/env node
// #3677 — PC 维修管理服务单列表「已付」与详情支付汇总渲染证据（esbuild + headless Chromium）。
// 用法：node scripts/verify-3677-pc.mjs
// 输出：PC_* token 行（stdout）+ 详情 JSON（stderr）；exit 0 仅当断言成立。
// Chromium 缺失 → CHROMIUM_NOT_FOUND（exit 2，判 FAIL 不得 SKIP）。
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PC = resolve(ROOT, 'frontend-pc');
const OUT_DIR = resolve(ROOT, 'tmp/verify-3677/pc');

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
    let parsedBody = null;
    if (options && typeof options.body === 'string') {
      try { parsedBody = JSON.parse(options.body); } catch { parsedBody = options.body; }
    }
    CALLS.push({ url: target, method: method, body: parsedBody });
    const result = await handler(target, method, parsedBody);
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
function tableHeaders() {
  return Array.from(document.querySelectorAll('.ant-table-thead th'))
    .map((el) => (el.innerText || el.textContent || '').trim());
}
function modalTexts() {
  return Array.from(document.querySelectorAll('.ant-modal-wrap'))
    .filter((el) => el.style.display !== 'none' && (el.innerText || '').trim().length > 0)
    .map((el) => el.innerText || '');
}
function anyModalText() {
  return modalTexts().join('\\n');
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
    { id: 'row-a', repair_code: 'S377A', status: 'closed', description: '全额优惠', customer_name: '顾客甲', customer_phone: '13800000001', technician_name: '测试维修师', quote_total_cents: 155000, paid_cents: 155000, cash_paid_cents: 0, coupon_discount_cents: 155000, shortfall_cents: 0, created_at: '2026-12-19T01:00:00Z', updated_at: '2026-12-19T01:05:00Z' },
    { id: 'row-b', repair_code: 'S377B', status: 'closed', description: '部分优惠', customer_name: '顾客乙', customer_phone: '13800000002', technician_name: '测试维修师', quote_total_cents: 20000, paid_cents: 20000, cash_paid_cents: 19200, coupon_discount_cents: 800, shortfall_cents: 0, created_at: '2026-12-19T01:00:00Z', updated_at: '2026-12-19T01:05:00Z' },
    { id: 'row-c', repair_code: 'S377C', status: 'closed', description: '补缴已支付', customer_name: '顾客丙', customer_phone: '13800000003', technician_name: '测试维修师', quote_total_cents: 5001, paid_cents: 5001, cash_paid_cents: 4999, coupon_discount_cents: 2, shortfall_cents: 0, created_at: '2026-12-19T01:00:00Z', updated_at: '2026-12-19T01:05:00Z' },
    { id: 'row-d', repair_code: 'S377D', status: 'closed', description: '待补缴', customer_name: '顾客丁', customer_phone: '13800000004', technician_name: '测试维修师', quote_total_cents: 155000, paid_cents: 155000, cash_paid_cents: 0, coupon_discount_cents: 155000, shortfall_cents: 30000, created_at: '2026-12-19T01:00:00Z', updated_at: '2026-12-19T01:05:00Z' },
    { id: 'row-l', repair_code: 'S377L', status: 'closed', description: 'legacy 无优惠', customer_name: '顾客戊', customer_phone: '13800000005', technician_name: '测试维修师', quote_total_cents: 25000, paid_cents: 25000, shortfall_cents: 0, created_at: '2026-12-19T01:00:00Z', updated_at: '2026-12-19T01:05:00Z' },
  ];
  const detailD = {
    repair: { id: 'row-d', repair_code: 'S377D', status: 'closed', description: '待补缴' },
    logistics_fees: [],
    timeline: [],
    payments: {
      made_cents: 155000,
      cash_paid_cents: 0,
      coupon_discount_cents: 155000,
      pending_shortfall_cents: 30000,
      refund_cents: 0,
      records: [
        { id: 'p1', kind: 'payment', status: 'paid', amount_cents: 0, coupon_discount_cents: 155000, method: 'waived' },
        { id: 'p2', kind: 'payment', status: 'pending', amount_cents: 30000, coupon_discount_cents: 0, method: 'shortfall' },
      ],
    },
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
    if (url.includes('/api/user/repair-services/row-d')) {
      return [200, { code: 20000, data: detailD }];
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
  if (labels.some((l) => l.includes('服务单')) && !rowByText('S377A')) {
    clickTab('服务单');
    await wait(1500);
  }
  const rows = {};
  for (const code of ['S377A', 'S377B', 'S377C', 'S377D', 'S377L']) {
    const row = rowByText(code);
    rows[code] = row ? (row.innerText || row.textContent || '') : '';
  }
  const headers = tableHeaders();
  let detailOpens = 0;
  let modalText = '';
  const rowD = rowByText('S377D');
  if (rowD) {
    const link = Array.from(rowD.querySelectorAll('a')).find((a) => (a.textContent || '').trim() === '详情');
    if (link) link.click();
  }
  await wait(1500);
  modalText = anyModalText();
  detailOpens = modalText.includes('维修服务详情') ? 1 : 0;
  publish({ labels, headers, rows, detailOpens, modalText: modalText.slice(0, 2000), errors: ERRORS });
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
  const page = runChromium(writePage('service_list', './bundle.js'));
  const rows = page.rows || {};
  const textA = rows.S377A || '';
  const textB = rows.S377B || '';
  const textC = rows.S377C || '';
  const textD = rows.S377D || '';
  const textL = rows.S377L || '';
  const modal = page.modalText || '';

  const waivedTotal = textA.includes('¥1550.00');
  const waivedCoupon = textA.includes('优惠抵扣 ¥1550.00') && !textA.includes('已付 ¥0.00');
  const partial = textB.includes('¥200.00') && textB.includes('优惠抵扣 ¥8.00');
  const supplement = textC.includes('¥50.01') && textC.includes('优惠抵扣 ¥0.02');
  const pendingShortfall = textD.includes('¥300.00') && (page.headers || []).some((h) => h.includes('待补缴'));
  const detailSummary = page.detailOpens === 1 &&
    modal.includes('已付 ¥1550.00') &&
    modal.includes('实付现金 ¥0.00') &&
    modal.includes('优惠抵扣 ¥1550.00') &&
    modal.includes('待补缴 ¥300.00');
  const legacyOk = textL.includes('¥250.00') && !textL.includes('优惠抵扣');
  const fatal = (page.errors || []).length > 0 ? 1 : 0;
  const ok = waivedTotal && waivedCoupon && partial && supplement && pendingShortfall &&
    detailSummary && legacyOk && fatal === 0;

  emit({
    PC_RENDER_EXIT: ok ? 0 : 1,
    PC_LIST_WAIVED_TOTAL_VISIBLE: waivedTotal ? 1 : 0,
    PC_LIST_WAIVED_COUPON_VISIBLE: waivedCoupon ? 1 : 0,
    PC_LIST_PARTIAL_VISIBLE: partial ? 1 : 0,
    PC_LIST_SUPPLEMENT_VISIBLE: supplement ? 1 : 0,
    PC_LIST_PENDING_SHORTFALL_VISIBLE: pendingShortfall ? 1 : 0,
    PC_DETAIL_SUMMARY_VISIBLE: detailSummary ? 1 : 0,
    PC_LEGACY_ROW_OK: legacyOk ? 1 : 0,
    PC_RENDER_FATAL: fatal,
  });
  console.error(JSON.stringify({ labels: page.labels, headers: page.headers, rows, detailOpens: page.detailOpens, modalText: modal, errors: page.errors }, null, 2));
  process.exit(ok ? 0 : 1);
}

main().catch((err) => {
  console.error(err && err.stack ? err.stack : String(err));
  process.exit(2);
});
