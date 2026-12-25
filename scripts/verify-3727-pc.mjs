#!/usr/bin/env node
// #3727 — PC 维修管理服务单详情 Modal 术语与地址渲染证据（esbuild + headless Chromium）。
// 用法：node scripts/verify-3727-pc.mjs
// 输出：T3727_PC_* token 行（stdout）+ 详情 JSON（stderr）；exit 0 仅当断言成立。
// Chromium 缺失 → CHROMIUM_NOT_FOUND（exit 2，判 FAIL 不得 SKIP）。
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PC = resolve(ROOT, 'frontend-pc');
const OUT_DIR = resolve(ROOT, 'tmp/verify-3727/pc');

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
  const scenario = window.__SCENARIO || 'with_address';
  const REPAIR_ID = 'pc-3727';
  const mapping = { 'instrument:read': 0, 'repair:read': 1, 'instrument:price_config': 2, 'instrument:maintain': 3 };
  setTestStorage({
    mapping,
    userInfo: { role: 'owner', businessRole: 'merchant_admin', roles: ['merchant_admin'] },
    sysPerm: 0,
    cusPerm: (1 << 1) | (1 << 2),
    businessRole: 'merchant_admin',
  });

  const serviceRow = {
    id: REPAIR_ID, repair_code: 'S3727', status: 'done_repair', description: '钢琴维修 3727',
    customer_name: '顾客甲', customer_phone: '13800000001', technician_name: '测试维修师',
    quote_total_cents: 25000, paid_cents: 25000, shortfall_cents: 0,
    created_at: '2026-12-24T01:00:00Z', updated_at: '2026-12-24T01:05:00Z',
  };
  const detail = {
    repair: {
      id: REPAIR_ID, repair_code: 'S3727', status: 'done_repair',
      description: '钢琴维修 3727',
      quote_repair_cents: 20000, quote_logistics_cents: 5000,
      return_address: scenario === 'with_address' ? '北京市朝阳区 1 号' : '',
    },
    customer: {
      name: '顾客甲', phone: '13800000001',
      address: scenario === 'with_address' ? '默认地址（不应显示）' : (scenario === 'fallback' ? '默认地址' : ''),
    },
    logistics_fees: [{ id: 'f1', leg: 1, amount_cents: 5000, filled_by: 'abcdef123456', created_at: '2026-12-24T02:00:00Z' }],
    timeline: [
      { id: 't1', record_type: 'leg_fee', comment: '第 1 段物流费 50.00 元', photos: '[]', created_at: '2026-12-24T02:00:00Z' },
    ],
    payments: { made_cents: 25000, pending_shortfall_cents: 0, refund_cents: 0 },
  };

  const repairAccess = {
    context: 'merchant',
    roles: ['merchant_admin'],
    tabs: ['service', 'warranty'],
    default_tab: 'service',
    work_scopes: ['all'],
    default_work_scope: 'all',
    service_scopes: ['all'],
    default_service_scope: 'all',
    can_claim: false,
  };
  await installFetch(async (url) => {
    if (url.includes('/site-members/me')) {
      return [200, { code: 20000, data: { repair_access: repairAccess } }];
    }
    if (url.includes('/api/merchant/repair-requests')) {
      return [200, { code: 20000, data: { list: [], total: 0 } }];
    }
    if (url.includes('/api/admin/repair-services')) {
      return [200, { code: 20000, data: { list: [serviceRow], total: 1 } }];
    }
    if (url.includes('/api/user/repair-services/' + REPAIR_ID)) {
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
  await wait(1200);
  const labels = tabLabels();
  if (labels.some((l) => l.includes('服务单')) && !rowByText('S3727')) {
    clickTab('服务单');
    await wait(1200);
  }
  const row = rowByText('S3727');
  if (row) {
    const link = Array.from(row.querySelectorAll('a')).find((a) => (a.textContent || '').trim() === '详情');
    if (link) link.click();
  }
  await wait(1200);
  const modalText = anyModalText();
  publish({
    scenario,
    labels,
    detailOpens: modalText.includes('维修服务详情') ? 1 : 0,
    modalText: modalText.slice(0, 2500),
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

function writePage(name, bundleFile, scenario) {
  const html = [
    '<!doctype html><html><body><div id="root"></div>',
    `<script>window.__SCENARIO=${JSON.stringify(scenario)};</script>`,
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

function bit(v) { return v ? 1 : 0; }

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
  const withAddr = runChromium(writePage('with_address', './bundle.js', 'with_address'));
  const fallback = runChromium(writePage('fallback_address', './bundle.js', 'fallback'));
  const unfilled = runChromium(writePage('unfilled_address', './bundle.js', 'unfilled'));

  const waText = withAddr.modalText || '';
  const fbText = fallback.modalText || '';
  const ufText = unfilled.modalText || '';
  const allTexts = [waText, fbText, ufText];
  const domRender = bit(withAddr.detailOpens === 1 && fallback.detailOpens === 1 && unfilled.detailOpens === 1);
  const labelRender = bit(
    waText.includes('物流费/上门费预估') && !waText.includes('物流费预估') &&
    fbText.includes('返程地址') && ufText.includes('返程地址'),
  );
  const addressRender = bit(
    waText.includes('返程地址') && waText.includes('北京市朝阳区 1 号') &&
    !waText.includes('默认地址（不应显示）'),
  );
  const addressFallback = bit(fbText.includes('返程地址') && fbText.includes('默认地址'));
  const addressUnfilled = bit(ufText.includes('返程地址') && ufText.includes('未填写'));
  const oldLabelAbsent = bit(allTexts.every((t) => !t.includes('上门/发回地址') && !t.includes('service_address')));
  const segmentLabelUnchanged = bit(
    waText.includes('分段物流费（实填）') && waText.includes('分段物流费登记') && waText.includes('第 1 段物流费 50.00 元'),
  );
  const noJsErrors = bit(
    (withAddr.errors || []).length === 0 && (fallback.errors || []).length === 0 && (unfilled.errors || []).length === 0,
  );

  const ok = domRender === 1 && labelRender === 1 && addressRender === 1 &&
    addressFallback === 1 && addressUnfilled === 1 && oldLabelAbsent === 1 &&
    segmentLabelUnchanged === 1 && noJsErrors === 1;
  emit({
    T3727_PC_DOM_RENDER: domRender,
    T3727_PC_LABEL_RENDER: labelRender,
    T3727_PC_RETURN_ADDRESS_RENDER: addressRender,
    T3727_PC_RETURN_ADDRESS_FALLBACK: addressFallback,
    T3727_PC_RETURN_ADDRESS_UNFILLED: addressUnfilled,
    T3727_PC_OLD_ADDRESS_LABEL_ABSENT: oldLabelAbsent,
    T3727_PC_SEGMENT_LABEL_UNCHANGED: segmentLabelUnchanged,
    T3727_PC_NO_JS_ERRORS: noJsErrors,
  });
  console.error(JSON.stringify({ withAddr, fallback, unfilled }, null, 2));
  process.exit(ok ? 0 : 1);
}

main().catch((err) => {
  console.error(err && err.stack ? err.stack : String(err));
  process.exit(2);
});
