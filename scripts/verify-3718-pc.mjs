#!/usr/bin/env node
// #3718 — PC 维修管理服务单列表列头与详情 Modal 报价合计渲染证据（esbuild + headless Chromium）。
// 用法：node scripts/verify-3718-pc.mjs
// 输出：PC_* / NEGATIVE_BARE_TOTAL_LABEL token 行（stdout）；详情 JSON（stderr）；exit 0 仅当断言成立。
// Chromium 缺失 → CHROMIUM_NOT_FOUND（exit 2，判 FAIL 不得 SKIP）。
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PC = resolve(ROOT, 'frontend-pc');
const OUT_DIR = resolve(ROOT, 'tmp/verify-3718/pc');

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
function closeModal() {
  const btn = document.querySelector('.ant-modal-close');
  if (btn) btn.click();
}
async function waitFor(pred, timeoutMs) {
  const start = Date.now();
  while (Date.now() - start < timeoutMs) {
    if (pred()) return true;
    await wait(200);
  }
  return pred();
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
    {
      id: 'row-16337e', repair_code: '16337E', status: 'closed', description: '16337E 报价样本',
      customer_name: '顾客甲', customer_phone: '13800000001', technician_name: '测试维修师',
      quote_total_cents: 155000, paid_cents: 155000, cash_paid_cents: 0, coupon_discount_cents: 0,
      shortfall_cents: 0, created_at: '2026-12-24T01:00:00Z', updated_at: '2026-12-24T01:05:00Z',
    },
    {
      id: 'row-legacy', repair_code: '16337L', status: 'closed', description: '历史加价样本',
      customer_name: '顾客乙', customer_phone: '13800000002', technician_name: '测试维修师',
      quote_total_cents: 155000, paid_cents: 155000, cash_paid_cents: 0, coupon_discount_cents: 0,
      shortfall_cents: 0, created_at: '2026-12-24T01:00:00Z', updated_at: '2026-12-24T01:05:00Z',
    },
  ];
  const detail16337 = {
    repair: {
      id: 'row-16337e', repair_code: '16337E', status: 'closed', description: '16337E 报价样本',
      service_address: '北京市朝阳区 1 号',
      quote_repair_cents: 50000, quote_material_cents: 100000, quote_logistics_cents: 5000,
      adjust_labor_cents: 60000, adjust_material_cents: 110000, adjusted_quote_cents: 170000,
      quote_status: 'accepted', incurred_repair_cents: 0,
      created_at: '2026-12-24T01:00:00Z', closed_at: '2026-12-24T01:05:00Z',
    },
    logistics_fees: [],
    timeline: [],
    payments: { made_cents: 155000, cash_paid_cents: 155000, coupon_discount_cents: 0, pending_shortfall_cents: 0, refund_cents: 0, records: [] },
  };
  const detailLegacy = {
    repair: {
      id: 'row-legacy', repair_code: '16337L', status: 'closed', description: '历史加价样本',
      quote_repair_cents: 50000, quote_material_cents: 100000, quote_logistics_cents: 5000,
      adjusted_quote_cents: 60000, quote_status: 'accepted', incurred_repair_cents: 0,
      created_at: '2026-12-24T01:00:00Z', closed_at: '2026-12-24T01:05:00Z',
    },
    logistics_fees: [],
    timeline: [],
    payments: { made_cents: 155000, cash_paid_cents: 155000, coupon_discount_cents: 0, pending_shortfall_cents: 0, refund_cents: 0, records: [] },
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
    if (url.includes('/api/user/repair-services/row-16337e')) {
      return [200, { code: 20000, data: detail16337 }];
    }
    if (url.includes('/api/user/repair-services/row-legacy')) {
      return [200, { code: 20000, data: detailLegacy }];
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
  await waitFor(() => !!rowByText('16337E'), 5000);
  const labels = tabLabels();
  if (labels.some((l) => l.includes('服务单')) && !rowByText('16337E')) {
    clickTab('服务单');
    await waitFor(() => !!rowByText('16337E'), 5000);
  }
  const headers = tableHeaders();
  const rows = {};
  for (const code of ['16337E', '16337L']) {
    const row = rowByText(code);
    rows[code] = row ? (row.innerText || row.textContent || '') : '';
  }

  const row16337 = rowByText('16337E');
  if (row16337) {
    const link = Array.from(row16337.querySelectorAll('a')).find((a) => (a.textContent || '').trim() === '详情');
    if (link) link.click();
  }
  await waitFor(() => anyModalText().includes('维修服务详情'), 5000);
  await wait(800);
  const splitModalText = anyModalText();

  closeModal();
  await wait(1200);
  const rowLegacy = rowByText('16337L');
  if (rowLegacy) {
    const link = Array.from(rowLegacy.querySelectorAll('a')).find((a) => (a.textContent || '').trim() === '详情');
    if (link) link.click();
  }
  await waitFor(() => anyModalText().includes('历史加价样本'), 5000);
  await wait(800);
  const legacyModalText = anyModalText();

  publish({
    labels,
    headers,
    rows,
    splitModalText,
    legacyModalText,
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

function ordered(text, parts) {
  let pos = -1;
  for (const part of parts) {
    const idx = text.indexOf(part, pos + 1);
    if (idx < 0) return false;
    pos = idx;
  }
  return true;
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
  const headers = page.headers || [];
  const split = page.splitModalText || '';
  const legacy = page.legacyModalText || '';
  const row16337 = rows['16337E'] || '';

  const headerExact = headers.includes('报价合计（含物流费）');
  const bareHeaderAbsent = !headers.includes('报价合计');
  const listHeader = headerExact && bareHeaderAbsent;
  const listTotalVisible = row16337.includes('¥1550.00');

  const splitInitialOk = split.includes('上门/发回地址') &&
    split.includes('北京市朝阳区 1 号') &&
    split.includes('修理费') && split.includes('¥500.00') &&
    split.includes('物料费') && split.includes('¥1000.00') &&
    split.includes('物流费/上门费预估') && split.includes('¥50.00') &&
    split.includes('报价合计（不含物流费）') && split.includes('¥1500.00') &&
    split.includes('报价合计（含物流费）') && split.includes('¥1550.00') &&
    ordered(split, ['修理费', '物料费', '物流费/上门费预估', '报价合计（不含物流费）', '报价合计（含物流费）']);
  const splitAdjustOk = split.includes('加价后工时费') && split.includes('¥600.00') &&
    split.includes('加价后物料费') && split.includes('¥1100.00') &&
    split.includes('新总价（不含物流费）') && split.includes('¥1700.00') &&
    split.includes('加价后合计（含物流费）') && split.includes('¥1750.00') &&
    ordered(split, ['加价后工时费', '加价后物料费', '新总价（不含物流费）', '加价后合计（含物流费）']);
  const legacyOk = legacy.includes('加价后修理费') && legacy.includes('¥600.00') &&
    legacy.includes('新总价（不含物流费）') && legacy.includes('¥1600.00') &&
    legacy.includes('加价后合计（含物流费）') && legacy.includes('¥1650.00') &&
    legacy.includes('物料费') && legacy.includes('¥1000.00') &&
    !legacy.includes('加价后工时费') && !legacy.includes('加价后物料费');
  const negativeBare = split.includes('物流费/上门费预估') &&
    !split.includes('物流费预估') &&
    !split.includes('报价修理费') &&
    !headers.includes('报价合计') &&
    headerExact &&
    !legacy.includes('物流费预估');
  const fatal = (page.errors || []).length > 0 ? 1 : 0;

  const ok = listHeader && listTotalVisible && splitInitialOk && splitAdjustOk && legacyOk && negativeBare && fatal === 0;

  emit({
    PC_RENDER_EXIT: ok ? 0 : 1,
    PC_LIST_HEADER_QUOTE_TOTAL: listHeader ? 1 : 0,
    PC_LIST_QUOTE_TOTAL_VISIBLE: listTotalVisible ? 1 : 0,
    PC_DETAIL_INITIAL_BREAKDOWN: splitInitialOk ? 1 : 0,
    PC_DETAIL_SPLIT_ADJUST_TOTAL: splitAdjustOk ? 1 : 0,
    PC_DETAIL_LEGACY_ADJUST_TOTAL: legacyOk ? 1 : 0,
    NEGATIVE_BARE_TOTAL_LABEL: negativeBare ? 1 : 0,
    PC_RENDER_FATAL: fatal,
  });
  console.error(JSON.stringify({
    labels: page.labels,
    headers,
    rows,
    splitModalText: split.slice(0, 3000),
    legacyModalText: legacy.slice(0, 3000),
    errors: page.errors,
  }, null, 2));
  process.exit(ok ? 0 : 1);
}

main().catch((err) => {
  console.error(err && err.stack ? err.stack : String(err));
  process.exit(2);
});
