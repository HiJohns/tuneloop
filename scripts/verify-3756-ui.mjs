#!/usr/bin/env node
// #3756 R3 — PC OrderDetail error-state rendering (500/404/legacy 200) real DOM.
// Usage: node scripts/verify-3756-ui.mjs
// Emits PC_* tokens; exit 0 only when all assertions pass.
// Chromium missing -> CHROMIUM_NOT_FOUND (exit 2, FAIL, never SKIP).
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js'
import { execFileSync } from 'node:child_process'
import { existsSync, mkdirSync, readdirSync, rmSync, writeFileSync } from 'node:fs'
import { dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..')
const PC = resolve(ROOT, 'frontend-pc')
const OUT_DIR = resolve(ROOT, 'tmp/verify-3756')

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

const PAGE_BODY = `
const ERRORS = [];
window.addEventListener('error', (event) => ERRORS.push(String((event && event.message) || event)));
window.addEventListener('unhandledrejection', (event) => ERRORS.push(String((event && event.reason) || event)));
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
const fullText = () => (document.body && document.body.textContent) || '';
const legacyOrder = () => ({
  id: 'order-3756',
  order_no: 'YL20261215-001',
  status: 'completed',
  instrument_id: 'inst-3756',
  lease_term: 10,
  start_date: '2026-12-01',
  end_date: '2026-12-10',
  delivered_at: '2026-12-15T10:00:00Z',
  returned_at: '2026-12-15T12:00:00Z',
  deposit: 200,
  settlement: {
    id: 's-3756',
    actual_rent_days: 1,
    actual_rent_amount: 100,
    refund_method: 'wechat_pay',
    refund_status: 'completed',
    payable_shortfall: 0,
    breakdown: { prepaid_points_used_cents: 0 },
  },
  fee_detail: {
    paid_block: {
      contract_rent: { amount: 1000, date: '2026-12-01', tiers: [{ tier: 1, rate: 100, days: 10, subtotal: 1000 }] },
      deposit: { amount: 200 },
      renewals: [],
      subtotal: 1200,
    },
    payable_block: {
      actual_rent: { amount: 100, days: 1, tiers: [{ tier: 1, rate: 100, days: 1, subtotal: 100 }] },
      discount_amount: 0,
      overdue_fee: { amount: 0, days: 0 },
      shipping_fee: { amount: 0 },
      damage_fee: { amount: 0 },
      subtotal: 100,
    },
    net_block: { direction: 'refund', amount: 200, items: [] },
  },
  payment_records: [],
  refund_records: [],
});

async function main() {
  setTestStorage();
  let currentScenario = '500';
  let orderCalls = 0;
  window.fetch = async (url, options) => {
    const method = ((options && options.method) || 'GET').toUpperCase();
    const target = String(url);
    if (target.endsWith('/api/orders/order-3756') && method === 'GET') {
      orderCalls += 1;
      if (currentScenario === '500') {
        return makeResponse(500, { code: 50000, message: '结算计算失败，请稍后重试' });
      }
      if (currentScenario === '404') {
        return makeResponse(404, { code: 40400, message: '订单不存在' });
      }
      return makeResponse(200, { code: 20000, data: legacyOrder(), message: 'success' });
    }
    if (target.includes('/api/orders/order-3756/logs')) {
      return makeResponse(200, { code: 20000, data: { logs: [], total: 0 }, message: 'success' });
    }
    if (target.includes('/api/orders/order-3756/agreement')) {
      return makeResponse(200, { code: 20000, data: {}, message: 'success' });
    }
    if (target.includes('/api/public/instruments/')) {
      return makeResponse(200, { code: 20000, data: { sn: 'SN-3756', name: 'Test' }, message: 'success' });
    }
    return makeResponse(200, { code: 20000, data: { list: [] }, message: 'success' });
  };
  const rootEl = document.getElementById('root');
  async function mount(scenario, waitText) {
    currentScenario = scenario;
    const root = createRoot(rootEl);
    root.render(
      React.createElement(MemoryRouter, { initialEntries: ['/orders/order-3756'] },
        React.createElement(Routes, null,
          React.createElement(Route, { path: '/orders/:id', element: React.createElement(OrderDetail) })
        )
      )
    );
    await waitFor(() => fullText().includes(waitText));
    await wait(80);
    return root;
  }
  async function unmount(root) {
    root.unmount();
    rootEl.innerHTML = '';
    await wait(50);
  }
  function retryButton() {
    return Array.from(document.querySelectorAll('button')).find((b) => (b.textContent || '').replace(/\\s+/g, '') === '重试');
  }

  // 1) HTTP 500 -> retryable error text + 重试 button, not 订单不存在或无权查看.
  let root = await mount('500', '结算计算失败，请稍后重试');
  const text500 = fullText();
  const err500Visible = text500.includes('结算计算失败，请稍后重试');
  const notNotFound500 = !text500.includes('订单不存在或无权查看');
  const retryBtn = retryButton();
  let retryWorks = false;
  if (retryBtn) {
    const before = orderCalls;
    retryBtn.click();
    await waitFor(() => orderCalls > before);
    retryWorks = orderCalls > before;
  }
  await unmount(root);

  // 2) HTTP 404 -> 订单不存在或无权查看.
  root = await mount('404', '订单不存在或无权查看');
  const notFound404 = fullText().includes('订单不存在或无权查看');
  await unmount(root);

  // 3) HTTP 200 legacy fee_detail without accounts -> normal render, no error state.
  root = await mount('200', '实付部分');
  const legacyText = fullText();
  const legacyOk = legacyText.includes('实付部分')
    && !legacyText.includes('订单不存在或无权查看')
    && !legacyText.includes('订单加载失败，请稍后重试');
  await unmount(root);

  const retryVisible = !!retryBtn && retryWorks;
  publish({
    PC_500_ERROR_VISIBLE: err500Visible ? 1 : 0,
    PC_500_NOT_NOT_FOUND: notNotFound500 ? 1 : 0,
    PC_500_RETRY_VISIBLE: retryVisible ? 1 : 0,
    PC_404_NOT_FOUND: notFound404 ? 1 : 0,
    PC_LEGACY_NO_ACCOUNTS_OK: legacyOk ? 1 : 0,
    PC_UI_NO_JS_ERRORS: ERRORS.length === 0 ? 1 : 0,
    errors: ERRORS,
  });
}
main();
`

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

async function main() {
  rmSync(OUT_DIR, { recursive: true, force: true })
  mkdirSync(OUT_DIR, { recursive: true })
  const bundleFile = resolve(OUT_DIR, 'order-detail-error.js')
  const entry = [
    "import React from 'react'",
    "import { createRoot } from 'react-dom/client'",
    "import { MemoryRouter, Routes, Route } from 'react-router-dom'",
    "import OrderDetail from './src/pages/OrderDetail.jsx'",
    PAGE_BODY,
  ].join('\n')
  await bundle(entry, bundleFile)
  const pageFile = resolve(OUT_DIR, 'order-detail-error.html')
  writeFileSync(pageFile, [
    '<!doctype html><html><body><div id="root"></div>',
    '<script src="./order-detail-error.js"></script>',
    '</body></html>',
  ].join(''))

  const r = runChromium(pageFile)
  const noJsErrors = (r.errors || []).length === 0 ? 1 : 0
  const tokens = {
    PC_500_ERROR_VISIBLE: r.PC_500_ERROR_VISIBLE,
    PC_500_NOT_NOT_FOUND: r.PC_500_NOT_NOT_FOUND,
    PC_500_RETRY_VISIBLE: r.PC_500_RETRY_VISIBLE,
    PC_404_NOT_FOUND: r.PC_404_NOT_FOUND,
    PC_LEGACY_NO_ACCOUNTS_OK: r.PC_LEGACY_NO_ACCOUNTS_OK,
    PC_UI_NO_JS_ERRORS: noJsErrors,
  }
  for (const [key, value] of Object.entries(tokens)) {
    console.log(`${key}=${value}`)
  }
  console.error(JSON.stringify({ ...r, errors: r.errors || [] }, null, 2))
  const ok = Object.values(tokens).every((v) => v === 1)
  process.exit(ok ? 0 : 1)
}

main().catch((err) => {
  console.error(err && err.stack ? err.stack : String(err))
  process.exit(2)
})
