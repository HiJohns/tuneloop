#!/usr/bin/env node
// #3717 — PC 维修管理服务单状态中文标签渲染证据（esbuild + headless Chromium）。
// 用法：node scripts/verify-3717-pc.mjs
// 输出：PC_DOM_* / PC_STATUS_* 行 + 详情 JSON（stderr）；exit 0 仅当断言成立。
// Chromium 缺失 → CHROMIUM_NOT_FOUND（exit 2，判 FAIL 不得 SKIP）。
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PC = resolve(ROOT, 'frontend-pc');
const OUT_DIR = resolve(ROOT, 'tmp/verify-3717/pc');

const STATUSES = [
  'pending_quote', 'pending_payment', 'paid', 'shipping', 'pending_repair',
  'repairing', 'adjust_pending', 'done_repair', 'closed', 'cancelled',
];
const EXPECTED_LABELS = {
  pending_quote: '待报价',
  pending_payment: '待付款',
  paid: '已支付·待寄出',
  shipping: '寄送中',
  pending_repair: '待维修',
  repairing: '维修中',
  adjust_pending: '加价待确认',
  done_repair: '待发回',
  closed: '已结算',
  cancelled: '已取消',
};
const OTHER_LABELS = Object.entries(EXPECTED_LABELS)
  .filter(([key]) => key !== 'cancelled')
  .map(([, label]) => label);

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
function tableText() {
  const body = document.querySelector('.ant-table-tbody');
  return body ? (body.innerText || body.textContent || '') : '';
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
function optionTexts() {
  return Array.from(document.querySelectorAll('.ant-select-item-option'))
    .map((el) => (el.innerText || el.textContent || '').trim())
    .filter(Boolean);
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

  const STATUSES = ${JSON.stringify(STATUSES)};
  const rows = STATUSES.map((status, idx) => ({
    id: 'pc-3717-' + status,
    repair_code: status === 'cancelled' ? '91C0AC' : ('S3717-' + String(idx + 1).padStart(2, '0')),
    status,
    description: '钢琴维修 ' + status,
    customer_name: '顾客' + (idx + 1),
    customer_phone: '1380000' + String(1000 + idx),
    technician_name: '维修师' + (idx + 1),
    quote_total_cents: 20000 + idx * 100,
    paid_cents: 0,
    shortfall_cents: 0,
    created_at: '2026-12-20T01:00:00Z',
    updated_at: '2026-12-20T01:05:00Z',
  }));
  const cancelledRow = rows.find((r) => r.status === 'cancelled');
  const detail = {
    repair: {
      id: cancelledRow.id,
      repair_code: cancelledRow.repair_code,
      status: 'cancelled',
      description: '顾客拒绝报价后取消',
      customer_name: cancelledRow.customer_name,
    },
    logistics_fees: [],
    timeline: [],
    payments: { made_cents: 0, pending_shortfall_cents: 0, refund_cents: 0 },
  };

  await installFetch(async (url) => {
    if (url.includes('/api/site-members/me')) {
      return [200, { code: 20000, data: { repair_access: {
        context: 'merchant',
        roles: ['merchant_admin'],
        tabs: ['service', 'warranty'],
        default_tab: 'service',
        work_scopes: ['all', 'mine', 'unassigned'],
        default_work_scope: 'all',
        service_scopes: ['all', 'mine'],
        default_service_scope: 'all',
        can_claim: false,
      } } }];
    }
    if (url.includes('/api/merchant/repair-requests')) {
      return [200, { code: 20000, data: { list: [], total: 0 } }];
    }
    if (url.includes('/api/admin/repair-services')) {
      return [200, { code: 20000, data: { list: rows, total: rows.length } }];
    }
    if (url.includes('/api/user/repair-services/')) {
      return [200, { code: 20000, data: detail }];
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
  await wait(1400);
  const labels = tabLabels();
  if (labels.some((l) => l.includes('服务单')) && !rowByText('91C0AC')) {
    clickTab('服务单');
    await wait(1200);
  }

  const table = tableText();
  const row = rowByText('91C0AC');
  const rowText = row ? (row.innerText || row.textContent || '') : '';

  const select = document.querySelector('.ant-select');
  if (select) {
    const selector = select.querySelector('.ant-select-selector');
    if (selector) {
      selector.dispatchEvent(new MouseEvent('mousedown', { bubbles: true, cancelable: true }));
      selector.click();
    }
  }
  await wait(700);
  const seenOptions = new Set(optionTexts());
  const holder = document.querySelector('.rc-virtual-list-holder');
  if (holder) {
    holder.scrollTop = holder.scrollHeight;
    await wait(400);
    optionTexts().forEach((t) => seenOptions.add(t));
    holder.scrollTop = 0;
    await wait(300);
    optionTexts().forEach((t) => seenOptions.add(t));
  }
  const filterOptions = [...seenOptions];
  if (select) {
    const selector = select.querySelector('.ant-select-selector');
    if (selector) selector.click();
    document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }));
  }
  await wait(400);

  if (row) {
    const link = Array.from(row.querySelectorAll('a')).find((a) => (a.textContent || '').trim() === '详情');
    if (link) link.click();
  }
  await wait(1200);
  const modalText = anyModalText();
  const detailOpens = modalText.includes('维修服务详情') ? 1 : 0;

  publish({
    labels,
    tableText: table.slice(0, 5000),
    rowFound: !!row,
    rowText: rowText.slice(0, 500),
    filterOptions,
    calls: CALLS.slice(-10),
    detailOpens,
    modalText: modalText.slice(0, 6000),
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
      '--virtual-time-budget=25000',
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
  const result = runChromium(writePage('status_labels', './bundle.js'));

  const tableText = result.tableText || '';
  const rowText = result.rowText || '';
  const options = result.filterOptions || [];
  const modalText = result.modalText || '';

  const cancelledVisible = result.rowFound && rowText.includes('已取消') ? 1 : 0;
  const rawInTable = STATUSES.filter((key) => tableText.includes(key));
  const noRawCancelled = result.rowFound && rawInTable.length === 0 ? 1 : 0;
  const pendingRepairVisible = tableText.includes('待维修') ? 1 : 0;
  const missingOtherLabels = OTHER_LABELS.filter((label) => !tableText.includes(label));
  const otherLabelsVisible = missingOtherLabels.length === 0 ? 1 : 0;

  const expectedOptionSet = new Set(Object.values(EXPECTED_LABELS));
  const optionSet = new Set(options);
  const filterHasCancelled = optionSet.has('已取消') && optionSet.has('待维修')
    && optionSet.size === expectedOptionSet.size
    && [...expectedOptionSet].every((label) => optionSet.has(label))
    && !options.some((opt) => STATUSES.includes(opt))
    ? 1 : 0;

  const modalHasCancelled = result.detailOpens === 1 && modalText.includes('已取消') ? 1 : 0;
  const modalRawFound = STATUSES.filter((key) => modalText.includes(key));
  const modalClean = result.detailOpens === 1 && modalRawFound.length === 0 ? 1 : 0;
  const fatal = (result.errors || []).length > 0 ? 1 : 0;
  const ok = cancelledVisible === 1 && noRawCancelled === 1 && pendingRepairVisible === 1
    && otherLabelsVisible === 1 && filterHasCancelled === 1 && modalHasCancelled === 1
    && modalClean === 1 && fatal === 0;

  emit({
    PC_DOM_CANCELLED_VISIBLE: cancelledVisible,
    PC_DOM_NO_RAW_CANCELLED: noRawCancelled,
    PC_DOM_FILTER_HAS_CANCELLED: filterHasCancelled,
    PC_DOM_PENDING_REPAIR_VISIBLE: pendingRepairVisible,
    PC_DOM_OTHER_LABELS_VISIBLE: otherLabelsVisible,
    PC_STATUS_RENDER_FATAL: fatal,
    PC_STATUS_DOM_RENDER_EXIT: ok ? 0 : 1,
  });
  console.error(JSON.stringify({
    labels: result.labels,
    rowFound: result.rowFound,
    rowText: (result.rowText || '').slice(0, 300),
    rawInTable,
    missingOtherLabels,
    filterOptions: options,
    filterHasCancelled,
    detailOpens: result.detailOpens,
    modalHasCancelled,
    modalRawFound,
    modalText: modalText.slice(0, 400),
    errors: result.errors,
  }, null, 2));
  process.exit(ok ? 0 : 1);
}

main().catch((err) => {
  console.error(err && err.stack ? err.stack : String(err));
  process.exit(2);
});
