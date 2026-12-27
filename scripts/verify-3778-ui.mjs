#!/usr/bin/env node
// #3778 — PC 人员管理列表「展示名」列真实 DOM 渲染证据。
// Usage: node scripts/verify-3778-ui.mjs
// Emits R2_PC_* tokens; exit 0 only when all pass.
// Chromium missing -> CHROMIUM_NOT_FOUND (exit 2, FAIL, never SKIP).
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js'
import { execFileSync } from 'node:child_process'
import { existsSync, mkdirSync, readdirSync, writeFileSync } from 'node:fs'
import { dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..')
const PC = resolve(ROOT, 'frontend-pc')
const OUT_DIR = resolve(ROOT, 'tmp/verify-3778')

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
  localStorage.setItem('user_business_role', 'merchant_admin');
}
try { window.history.replaceState = function () {}; } catch (e) {}
function fullText() {
  return (document.body && document.body.textContent) || '';
}
`;

const BODY = `
function memberRow(id, name, displayName) {
  return {
    user_id: id,
    username: 'user-' + id,
    name: name,
    display_name: displayName,
    phone: '13800000000',
    email: id + '@example.test',
    status: 'active',
    role: 'site_member',
    merchant_role: null,
    identities: ['site_member'],
    sites: [{ id: 'site-3778', name: '东城网点', roles: ['site_member'] }],
    is_direct: false,
    joined_at: '2026-12-01T00:00:00Z',
    has_iam: true,
    attribution_missing: false,
    position: '成员',
  };
}

async function main() {
  setTestStorage();
  await installFetch(async (url, method) => {
    if (url.includes('/users/me')) {
      return [200, { code: 20000, data: { business_role: 'merchant_admin', site_id: '', site_name: '' } }];
    }
    if (url.includes('/staff/members')) {
      return [200, {
        code: 20000,
        data: {
          total: 2,
          page: 1,
          page_size: 10,
          list: [
            memberRow('u-3778-a', '张三', '东城店张三'),
            memberRow('u-3778-b', '李四', ''),
          ],
        },
      }];
    }
    if (url.includes('/sites/tree')) return [200, { code: 20000, data: { list: [] } }];
    if (url.includes('/admin/invites/pending-count')) return [200, { code: 20000, data: { count: 0 } }];
    if (url.includes('/admin/member-transfer-requests/pending-count')) return [200, { code: 20000, data: { count: 0 } }];
    return [200, { code: 20000, data: { list: [], total: 0, count: 0 } }];
  });

  const root = createRoot(document.getElementById('root'));
  root.render(React.createElement(MemoryRouter, { initialEntries: ['/staff'] }, React.createElement(StaffManagement)));
  await waitFor(() => fullText().includes('东城店张三') && fullText().includes('李四'));
  await wait(200);

  const headerCells = Array.from(document.querySelectorAll('.ant-table-thead th'))
    .map((th) => (th.textContent || '').replace(/\\s+/g, ''));
  const displayIdx = headerCells.findIndex((h) => h.includes('展示名'));
  const nameIdx = headerCells.findIndex((h) => h.includes('姓名'));
  const columnVisible = displayIdx >= 0 && nameIdx >= 0;

  const rowCells = Array.from(document.querySelectorAll('.ant-table-tbody tr.ant-table-row'))
    .filter((tr) => tr.querySelectorAll('td').length > 0)
    .map((tr) => Array.from(tr.querySelectorAll('td')).map((td) => (td.textContent || '').trim()));
  const rowA = rowCells.find((cells) => cells.includes('东城店张三')) || null;
  const rowB = rowCells.find((cells) => cells.includes('李四')) || null;
  const displayValue = !!(rowA && displayIdx >= 0 && rowA[displayIdx] === '东城店张三');
  const personalName = !!(rowA && nameIdx >= 0 && rowA[nameIdx] === '张三' && rowA[displayIdx] === '东城店张三');
  const fallbackName = !!(rowB && displayIdx >= 0 && rowB[displayIdx] === '李四');
  const noJsErrors = ERRORS.length === 0;

  publish({
    columnVisible: columnVisible,
    displayValue: displayValue,
    personalName: personalName,
    fallbackName: fallbackName,
    noJsErrors: noJsErrors,
    headers: headerCells,
    rowA: rowA,
    rowB: rowB,
    errors: ERRORS,
  });
}
main();
`

function entrySource(imports, body) {
  return [
    "import React from 'react';",
    "import { createRoot } from 'react-dom/client';",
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
      '--virtual-time-budget=20000',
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
  mkdirSync(OUT_DIR, { recursive: true })
  const bundleFile = resolve(OUT_DIR, 'bundle.js')
  await bundle(entrySource([
    "import { MemoryRouter } from 'react-router-dom';",
    "import StaffManagement from './src/pages/StaffManagement.jsx';",
  ], BODY), bundleFile)
  const htmlFile = resolve(OUT_DIR, 'staff.html')
  writeFileSync(htmlFile, '<!doctype html><html><body><div id="root"></div><script src="./bundle.js"></script></body></html>')
  const result = runChromium(htmlFile)
  const emit = (key, value) => console.log(`${key}=${value}`)
  emit('R2_PC_DISPLAY_COLUMN_VISIBLE', result.columnVisible ? 1 : 0)
  emit('R2_PC_DISPLAY_VALUE_VISIBLE', result.displayValue ? 1 : 0)
  emit('R2_PC_PERSONAL_NAME_VISIBLE', result.personalName ? 1 : 0)
  emit('R2_PC_FALLBACK_NAME_VISIBLE', result.fallbackName ? 1 : 0)
  emit('R2_PC_NO_JS_ERRORS', result.noJsErrors ? 1 : 0)
  console.error(JSON.stringify(result, null, 2))
  const ok = result.columnVisible && result.displayValue && result.personalName &&
    result.fallbackName && result.noJsErrors
  process.exit(ok ? 0 : 1)
}

main().catch((err) => {
  console.error(err && err.stack ? err.stack : String(err))
  process.exit(1)
})
