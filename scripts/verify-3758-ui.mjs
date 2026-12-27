#!/usr/bin/env node
// #3758 — PC order list/detail order_no business-number display real DOM evidence.
// Usage: node scripts/verify-3758-ui.mjs
// Emits DETAIL_* / LIST_* / PC_UI_NO_JS_ERRORS tokens; exit 0 only when all pass.
// Chromium missing -> CHROMIUM_NOT_FOUND (exit 2, FAIL, never SKIP).
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js'
import { execFileSync } from 'node:child_process'
import { existsSync, mkdirSync, readdirSync, writeFileSync } from 'node:fs'
import { dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..')
const PC = resolve(ROOT, 'frontend-pc')
const OUT_DIR = resolve(ROOT, 'tmp/verify-3758')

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
const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
async function waitFor(fn, timeout = 6000) {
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
// file:// pages reject history.replaceState with an absolute path; this is a
// test-page artifact, not product behavior under test.
try { window.history.replaceState = function () {}; } catch (e) {}
function fullText() {
  return (document.body && document.body.textContent) || '';
}
`;

const DETAIL_BODY = `
function baseOrder(id, orderNo) {
  return {
    id: id,
    order_no: orderNo,
    status: 'completed',
    instrument_id: 'inst-3758',
    instrument_sn: 'SN-3758',
    lease_term: 1,
    start_date: '2026-12-01',
    end_date: '2027-01-01',
    fee_detail: {
      paid_block: {
        contract_rent: { amount: 1000, date: '2026-12-01', tiers: [] },
        deposit: { amount: 0 },
        renewals: [],
        subtotal: 1000,
      },
      payable_block: {
        actual_rent: { amount: 100, days: 1, tiers: [] },
        discount_amount: 0,
        overdue_fee: { amount: 0, days: 0 },
        shipping_fee: { amount: 100 },
        damage_fee: { amount: 0 },
        subtotal: 200,
      },
      net_block: { direction: 'refund', amount: 800, items: [] },
    },
    settlement: {
      refund_method: 'wechat',
      refund_status: 'completed',
      payable_shortfall: 0,
      breakdown: { prepaid_points_used_cents: 0 },
    },
    payment_records: [],
    refund_records: [],
  };
}

async function main() {
  setTestStorage();
  let currentOrder = null;
  await installFetch(async (url, method) => {
    if (url.includes('/logs')) return [200, { code: 20000, data: { logs: [], total: 0 } }];
    if (url.includes('/api/public/instruments/')) return [200, { code: 20000, data: { sn: 'SN-3758', name: 'Test' } }];
    if (url.includes('/agreement')) return [200, { code: 20000, data: {} }];
    if (url.includes('/api/orders/') && method === 'GET' && currentOrder) {
      return [200, { code: 20000, data: currentOrder }];
    }
    return [200, { code: 20000, data: {} }];
  });
  const rootEl = document.getElementById('root');
  async function mount(order) {
    currentOrder = order;
    const root = createRoot(rootEl);
    root.render(
      React.createElement(MemoryRouter, { initialEntries: ['/orders/' + order.id] },
        React.createElement(Routes, null,
          React.createElement(Route, { path: '/orders/:id', element: React.createElement(OrderDetail) })
        )
      )
    );
    await waitFor(() => fullText().includes('订单号'));
    await wait(120);
    return root;
  }
  async function unmount(root) {
    root.unmount();
    rootEl.innerHTML = '';
    await wait(60);
  }

  const businessId = 'a28d5770-5e7b-46b3-981f-929d7c8486a2';
  const businessNo = 'YL20261223-005';

  let root = await mount(baseOrder(businessId, businessNo));
  const businessText = fullText();
  const businessOccurrences = (businessText.match(new RegExp(businessNo, 'g')) || []).length;
  const detailOrderNoVisible = businessText.includes('订单详情 ' + businessNo) && businessOccurrences >= 2;
  const detailBusinessUuidAbsent = !businessText.includes(businessId);
  await unmount(root);

  root = await mount(baseOrder(businessId, ''));
  const legacyText = fullText();
  const legacyOccurrences = (legacyText.match(new RegExp(businessId, 'g')) || []).length;
  const detailLegacyFallback = legacyText.includes('订单详情 ' + businessId) && legacyOccurrences >= 2;
  await unmount(root);

  publish({
    detailOrderNoVisible: !!detailOrderNoVisible,
    detailBusinessUuidAbsent: !!detailBusinessUuidAbsent,
    detailLegacyFallback: !!detailLegacyFallback,
    errors: ERRORS,
  });
}
main();
`;

const LIST_BODY = `
async function main() {
  setTestStorage();
  const businessId = 'a28d5770-5e7b-46b3-981f-929d7c8486a2';
  const legacyId = 'e50289f6-1111-4111-8111-111111111111';
  await installFetch(async (url) => {
    if (url.includes('/merchant/orders')) {
      return [200, { code: 20000, data: { list: [
        {
          id: businessId, order_no: 'YL20261222-004', status: 'completed',
          instrument_sn: 'SN-3758-A', user_name: '顾客A', created_at: '2026-12-22 10:00',
          delivered_at: '2026-12-22', end_date: '2027-01-22',
        },
        {
          id: legacyId, order_no: '', status: 'completed',
          instrument_sn: 'SN-3758-B', user_name: '顾客B', created_at: '2026-12-21 10:00',
          delivered_at: '2026-12-21', end_date: '2027-01-21',
        },
      ], total: 2 } }];
    }
    if (url.includes('/config')) return [200, { code: 20000, data: { debug_mode: false } }];
    return [200, { code: 20000, data: {} }];
  });
  const rootEl = document.getElementById('root');
  const root = createRoot(rootEl);
  root.render(
    React.createElement(MemoryRouter, { initialEntries: ['/orders'] },
      React.createElement(Routes, null,
        React.createElement(Route, { path: '/orders', element: React.createElement(OrderManagement) })
      )
    )
  );
  await waitFor(() => fullText().includes('YL20261222-004') || fullText().includes('e50289f6...'));
  await wait(150);
  const text = fullText();
  const listOrderNoVisible = text.includes('YL20261222-004');
  const listLegacyFallback = text.includes('e50289f6...');
  const listBusinessUuidAbsent = !text.includes('a28d5770');
  publish({
    listOrderNoVisible: !!listOrderNoVisible,
    listLegacyFallback: !!listLegacyFallback,
    listBusinessUuidAbsent: !!listBusinessUuidAbsent,
    errors: ERRORS,
  });
}
main();
`;

function entrySource(imports, body) {
  return [
    "import React from 'react'",
    "import { createRoot } from 'react-dom/client'",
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
  const html = [
    '<!doctype html><html><body><div id="root"></div>',
    `<script src="./${bundleFile}"></script>`,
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
    env.LD_LIBRARY_PATH = env.LD_LIBRARY_PATH ? `${localLibDir}:${env.LD_LIBRARY_PATH}` : localLibDir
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

function emit(map) {
  for (const [key, value] of Object.entries(map)) {
    console.log(`${key}=${value}`)
  }
}

async function main() {
  mkdirSync(OUT_DIR, { recursive: true })

  const detailFile = resolve(OUT_DIR, 'detail.js')
  await bundle(entrySource([
    "import { MemoryRouter, Routes, Route } from 'react-router-dom'",
    "import OrderDetail from './src/pages/OrderDetail.jsx'",
  ], DETAIL_BODY), detailFile)
  const detail = runChromium(writePage('detail', 'detail.js'))

  const listFile = resolve(OUT_DIR, 'list.js')
  await bundle(entrySource([
    "import { MemoryRouter, Routes, Route } from 'react-router-dom'",
    "import OrderManagement from './src/pages/OrderManagement.jsx'",
  ], LIST_BODY), listFile)
  const list = runChromium(writePage('list', 'list.js'))

  const noJsErrors = (detail.errors || []).length === 0 && (list.errors || []).length === 0
  emit({
    DETAIL_ORDER_NO_VISIBLE: detail.detailOrderNoVisible ? 1 : 0,
    DETAIL_BUSINESS_UUID_ABSENT: detail.detailBusinessUuidAbsent ? 1 : 0,
    DETAIL_LEGACY_FALLBACK: detail.detailLegacyFallback ? 1 : 0,
    LIST_ORDER_NO_VISIBLE: list.listOrderNoVisible ? 1 : 0,
    LIST_LEGACY_FALLBACK: list.listLegacyFallback ? 1 : 0,
    LIST_BUSINESS_UUID_ABSENT: list.listBusinessUuidAbsent ? 1 : 0,
    PC_UI_NO_JS_ERRORS: noJsErrors ? 1 : 0,
  })
  console.error(JSON.stringify({ detail, list }, null, 2))
  const ok = detail.detailOrderNoVisible && detail.detailBusinessUuidAbsent && detail.detailLegacyFallback &&
    list.listOrderNoVisible && list.listLegacyFallback && list.listBusinessUuidAbsent && noJsErrors
  process.exit(ok ? 0 : 1)
}

main().catch((err) => {
  console.error(err && err.stack ? err.stack : String(err))
  process.exit(1)
})
