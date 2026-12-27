#!/usr/bin/env node
// #3759 — PC order detail refund method display real DOM evidence.
// Usage: node scripts/verify-3759-ui.mjs
// Emits PC_* tokens; exit 0 only when all assertions pass.
// Chromium missing -> CHROMIUM_NOT_FOUND (exit 2, FAIL, never SKIP).
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js'
import { execFileSync } from 'node:child_process'
import { existsSync, mkdirSync, readdirSync, rmSync, writeFileSync } from 'node:fs'
import { dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..')
const PC = resolve(ROOT, 'frontend-pc')
const OUT_DIR = resolve(ROOT, 'tmp/verify-3759')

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
    const result = await handler(target, method);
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
function el(testid) {
  return document.querySelector('[data-testid="' + testid + '"]');
}
function textOf(testid) {
  const node = el(testid);
  return node ? (node.textContent || '') : '';
}
function fullText() {
  return (document.body && document.body.textContent) || '';
}
`;

const REFUND_METHOD_BODY = `
const RAW_METHODS = ['wechat_pay', 'cash_withdrawal', 'gift_points', 'prepaid', 'legacy_channel'];

function baseOrder(id, refundMethod) {
  return {
    id: id,
    order_no: 'ORD-' + id,
    status: 'completed',
    instrument_id: 'inst-3759',
    instrument_sn: 'SN-3759',
    lease_term: 1,
    start_date: '2026-12-01',
    end_date: '2027-01-01',
    fee_detail: {
      paid_block: {
        contract_rent: { amount: 1000, date: '2026-12-01', tiers: [{ tier: 1, rate: 100, days: 10, subtotal: 1000 }] },
        deposit: { amount: 0 },
        renewals: [],
        subtotal: 1000,
      },
      payable_block: {
        actual_rent: { amount: 100, days: 1, tiers: [{ tier: 1, rate: 100, days: 1, subtotal: 100 }] },
        discount_amount: 0,
        overdue_fee: { amount: 0, days: 0 },
        shipping_fee: { amount: 100 },
        damage_fee: { amount: 0 },
        subtotal: 200,
      },
      points_account: {
        used_points: 0, cap_points: 0, consumed_points: 0, refund_points: 0,
        used_cents: 0, consumed_cents: 0, refund_cents: 0,
      },
      cash_account: {
        cash_paid_collected_cents: 1000, cash_paid_net_cents: 1000,
        cash_refundable_cents: 0, cash_shortfall_cents: 0,
        net_cash_cents: 0, net_cash_direction: 'none',
        cash_refundable_gross_cents: 0, payable_shortfall_gross_cents: 0,
      },
      payable_account: {
        rent_list_cents: 100, coupon_discount_cents: 0, rent_after_coupon_cents: 100,
        overdue_fee_cents: 0, shipping_fee_cents: 100, damage_fee_cents: 0,
        disputed_amount_cents: 0, payable_total_cents: 200,
      },
    },
    settlement: {
      id: 's-3759',
      refund_method: refundMethod,
      refund_status: 'completed',
      payable_shortfall: 0,
      cash_refundable: 0,
      prepaid_refunded: 0,
      gift_points_refunded: 0,
      total_refund: 0,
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
    if (url.includes('/api/public/instruments/')) return [200, { code: 20000, data: { sn: 'SN-3759', name: 'Test' } }];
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
    await waitFor(() => !!el('settlement-section-status'));
    await wait(120);
    return root;
  }
  async function unmount(root) {
    root.unmount();
    rootEl.innerHTML = '';
    await wait(60);
  }

  const cases = [
    { key: 'WECHAT', method: 'wechat_pay', expected: '现金退款（微信）' },
    { key: 'CASH', method: 'cash_withdrawal', expected: '现金退款' },
    { key: 'GIFT', method: 'gift_points', expected: '乐币退还' },
    { key: 'EMPTY', method: '', expected: '' },
    { key: 'UNKNOWN', method: 'legacy_channel', expected: '退款' },
  ];
  const results = {};
  let rawAbsentAll = true;
  for (const c of cases) {
    const root = await mount(baseOrder('o-3759-' + c.key.toLowerCase(), c.method));
    const full = fullText();
    const statusText = textOf('settlement-section-status');
    const rawAbsent = RAW_METHODS.every((raw) => !full.includes(raw));
    rawAbsentAll = rawAbsentAll && rawAbsent;
    let ok = false;
    if (!c.method) {
      ok = el('refund-method') === null && !statusText.includes('退款方式') && rawAbsent;
    } else {
      const node = el('refund-method');
      const got = node ? (node.textContent || '').trim() : '';
      ok = got === c.expected && statusText.includes('退款方式') && rawAbsent;
    }
    results[c.key] = ok;
    await unmount(root);
  }
  publish({
    results: results,
    rawAbsent: rawAbsentAll,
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

function writePage(bundleFile) {
  const html = [
    '<!doctype html><html><body><div id="root"></div>',
    `<script src="./${bundleFile}"></script>`,
    '</body></html>',
  ].join('')
  const file = resolve(OUT_DIR, 'refund-method.html')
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
  rmSync(OUT_DIR, { recursive: true, force: true })
  mkdirSync(OUT_DIR, { recursive: true })
  const outBundle = resolve(OUT_DIR, 'refund-method.js')
  await bundle(entrySource([
    "import { MemoryRouter, Routes, Route } from 'react-router-dom'",
    "import OrderDetail from './src/pages/OrderDetail.jsx'",
  ], REFUND_METHOD_BODY), outBundle)
  const r = runChromium(writePage('refund-method.js'))
  const res = r.results || {}
  const noJsErrors = (r.errors || []).length === 0 ? 1 : 0
  const tokens = {
    PC_REFUND_METHOD_WECHAT: res.WECHAT ? 1 : 0,
    PC_REFUND_METHOD_CASH: res.CASH ? 1 : 0,
    PC_REFUND_METHOD_GIFT: res.GIFT ? 1 : 0,
    PC_REFUND_METHOD_EMPTY: res.EMPTY ? 1 : 0,
    PC_REFUND_METHOD_UNKNOWN: res.UNKNOWN ? 1 : 0,
    PC_RAW_METHOD_ABSENT: r.rawAbsent ? 1 : 0,
    PC_NO_JS_ERRORS: noJsErrors,
  }
  const ok = Object.values(tokens).every((v) => v === 1)
  tokens.PC_RENDER_EXIT = ok ? 0 : 1
  emit(tokens)
  console.error(JSON.stringify(r, null, 2))
  process.exit(ok ? 0 : 1)
}

main().catch((err) => {
  console.error(err && err.stack ? err.stack : String(err))
  process.exit(2)
})
