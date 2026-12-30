#!/usr/bin/env node
// #3824 R4 — real Chromium DOM evidence for PC NotificationCenter
// (current-org default / all-messages switch / source labels / mark-all scope).
//
// Usage: node scripts/verify-3824-ui.mjs pc
// Chromium missing → CHROMIUM_NOT_FOUND (exit 2, FAIL — never SKIP).
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const MODE = process.argv[2];
if (MODE !== 'pc') {
  console.error('usage: node scripts/verify-3824-ui.mjs pc');
  process.exit(2);
}

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PC = resolve(ROOT, 'frontend-pc');
const OUT_DIR = resolve(ROOT, 'tmp/verify-3824/pc');
mkdirSync(OUT_DIR, { recursive: true });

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
if (typeof window.ResizeObserver === 'undefined') {
  window.ResizeObserver = class { observe() {} unobserve() {} disconnect() {} };
}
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
    const method = (options && options.method) || 'GET';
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
function buttonByText(root, text) {
  return Array.from(root.querySelectorAll('button')).find((b) => ((b.textContent || '').replace(/\\s+/g, '')).includes(text)) || null;
}
`;

const PC_BODY = `
function item(id, title, sourceName, status) {
  return {
    id: id,
    title: title,
    content: title + ' content',
    status: status || 'unread',
    type: 'order',
    action_type: 'info',
    source_name: sourceName,
    source_group: 'org',
    source_type: 'site',
    source_id: 'org-1',
    audience: 'staff',
    created_at: '2026-12-30T00:00:00Z',
  };
}
async function main() {
  await installFetch(async (url, method) => {
    if (url.includes('/notifications/unread-count')) {
      return [200, { code: 20000, data: { count: 2 } }];
    }
    if (url.includes('/notifications/mark-all-read') && method === 'POST') {
      return [200, { code: 20000, message: 'success' }];
    }
    if (url.includes('/notifications/') && url.includes('/read') && method === 'POST') {
      return [200, { code: 20000, message: 'success' }];
    }
    if (url.includes('/notifications')) {
      if (url.includes('scope=all')) {
        return [200, { code: 20000, data: { list: [
          item('c1', '顾客通知', '顾客'),
          item('s1', '网点通知', '卡丹萨西铁营'),
          item('l1', '历史通知', '历史通知'),
        ] } }];
      }
      return [200, { code: 20000, data: { list: [
        item('cur1', '当前组织通知', '卡丹萨西铁营'),
      ] } }];
    }
    return [200, { code: 20000, data: { list: [] } }];
  });

  const root = createRoot(document.getElementById('root'));
  root.render(React.createElement(MemoryRouter, null, React.createElement(NotificationCenter)));
  await wait(500);

  const bell = document.querySelector('button[aria-label="消息中心"]');
  if (!bell) throw new Error('bell button missing');
  bell.click();
  await wait(900);

  const allListCallsBeforeSwitch = CALLS.filter((c) => c.method === 'GET'
    && c.url.includes('/notifications') && !c.url.includes('/unread-count') && c.url.includes('scope=all')).length;
  const currentListCalls = CALLS.filter((c) => c.method === 'GET'
    && c.url.includes('/notifications') && !c.url.includes('/unread-count') && !c.url.includes('scope=all')).length;
  const currentDefault = (allListCallsBeforeSwitch === 0 && currentListCalls > 0) ? 1 : 0;
  const currentText = document.body.innerText || '';
  const currentRendered = currentText.includes('当前组织通知');

  // mark-all on current org view
  const markCurrentBtn = buttonByText(document.body, '全部已读');
  if (!markCurrentBtn) throw new Error('mark-all button missing on current view');
  markCurrentBtn.click();
  await wait(900);
  const markCurrentCalls = CALLS.filter((c) => c.method === 'POST'
    && c.url.includes('/notifications/mark-all-read') && c.url.includes('scope=current'));
  const markAllCurrent = markCurrentCalls.length > 0 ? 1 : 0;

  // switch to all messages
  const allTab = document.querySelector('[data-testid="pc-notifications-tab-all"]');
  if (!allTab) throw new Error('all tab missing');
  allTab.click();
  await wait(900);
  const allListCalls = CALLS.filter((c) => c.method === 'GET'
    && c.url.includes('/notifications') && !c.url.includes('/unread-count') && c.url.includes('scope=all'));
  const allText = document.body.innerText || '';
  const allSwitch = (allListCalls.length > 0 && allText.includes('顾客通知')) ? 1 : 0;
  const sourceLabel = (allText.includes('顾客') && allText.includes('卡丹萨西铁营') && allText.includes('历史通知')) ? 1 : 0;

  // mark-all on all view
  const markAllBtn = buttonByText(document.body, '全部已读');
  if (!markAllBtn) throw new Error('mark-all button missing on all view');
  markAllBtn.click();
  await wait(900);
  const markAllCalls = CALLS.filter((c) => c.method === 'POST'
    && c.url.includes('/notifications/mark-all-read') && c.url.includes('scope=all'));
  const markAllAll = markAllCalls.length > 0 ? 1 : 0;

  publish({
    R4_PC_CURRENT_DEFAULT: currentDefault,
    R4_PC_ALL_SWITCH: allSwitch,
    R4_PC_SOURCE_LABEL: sourceLabel,
    R4_PC_MARK_ALL_CURRENT: markAllCurrent,
    R4_PC_MARK_ALL_ALL: markAllAll,
    R4_PC_DOM_ERRORS: ERRORS.length,
    currentRendered: currentRendered ? 1 : 0,
    calls: CALLS.map((c) => (c.method + ' ' + c.url)),
    errors: ERRORS,
  });
}
main().catch((err) => {
  publish({ R4_PC_CURRENT_DEFAULT: 0, R4_PC_ALL_SWITCH: 0, R4_PC_SOURCE_LABEL: 0, R4_PC_MARK_ALL_CURRENT: 0, R4_PC_MARK_ALL_ALL: 0, R4_PC_DOM_ERRORS: 1, fatal: String(err && err.stack || err) });
});
`;

const entrySource = [
  "import React from 'react';",
  "import { createRoot } from 'react-dom/client';",
  "import { MemoryRouter } from 'react-router-dom';",
  "import NotificationCenter from './src/components/NotificationCenter.jsx';",
  PAGE_PRELUDE,
  PC_BODY,
].join('\n');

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

function runChromium(pageFile) {
  const dump = execFileSync(
    CHROME,
    [
      '--headless=new',
      '--no-sandbox',
      '--disable-gpu',
      '--disable-dev-shm-usage',
      '--virtual-time-budget=15000',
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

async function main() {
  const bundleFile = resolve(OUT_DIR, 'bundle.js');
  await bundle(entrySource, bundleFile);
  const html = [
    '<!doctype html><html><body><div id="root"></div>',
    '<script src="./bundle.js"></script>',
    '</body></html>',
  ].join('');
  const pageFile = resolve(OUT_DIR, 'page.html');
  writeFileSync(pageFile, html);
  const result = runChromium(pageFile);
  for (const key of [
    'R4_PC_CURRENT_DEFAULT',
    'R4_PC_ALL_SWITCH',
    'R4_PC_SOURCE_LABEL',
    'R4_PC_MARK_ALL_CURRENT',
    'R4_PC_MARK_ALL_ALL',
  ]) {
    process.stdout.write(`${key}=${result[key] ?? 0}\n`);
  }
  // DOM error count is expected to be 0 (contract token expected value 0).
  process.stdout.write(`R4_PC_DOM_ERRORS=${result.R4_PC_DOM_ERRORS ?? 1}\n`);
  if (result.fatal) {
    console.error(result.fatal);
    process.exit(1);
  }
  const ok = result.R4_PC_CURRENT_DEFAULT === 1 &&
    result.R4_PC_ALL_SWITCH === 1 &&
    result.R4_PC_SOURCE_LABEL === 1 &&
    result.R4_PC_MARK_ALL_CURRENT === 1 &&
    result.R4_PC_MARK_ALL_ALL === 1 &&
    result.R4_PC_DOM_ERRORS === 0;
  rmSync(OUT_DIR, { recursive: true, force: true });
  process.exit(ok ? 0 : 1);
}

main().catch((err) => {
  console.error(String(err && err.stack || err));
  process.exit(1);
});
