#!/usr/bin/env node
// #3686 — PC 人员管理 pending-count 角色门控真实 DOM 证据。
//
// frontend-pc 无 jsdom / vitest；沿用 verify-3492-ui.mjs 的 esbuild + headless Chromium：
// 打包真实 StaffManagement.jsx（MemoryRouter 挂载），按角色 stub fetch 并记录所有请求 URL，
// 断言非商户管理员不请求两个 member:invite 端点、商户管理员各请求一次且徽标合计为 5，
// 缓存缺失的商户管理员在 /users/me 返回后触发请求，无门控 naive 负例可被检测器检出。
//
// Chromium 缺失 → CHROMIUM_NOT_FOUND（exit 2，判 FAIL 不得 SKIP）。
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PC = resolve(ROOT, 'frontend-pc');
const OUT_DIR = resolve(ROOT, 'tmp/verify-3686');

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
    const method = (options && options.method) || 'GET';
    const target = String(url);
    CALLS.push({ url: target, method: method });
    const result = await handler(target, method);
    return makeResponse(result[0], result[1]);
  };
}
function pendingCounts() {
  const invites = CALLS.filter((c) => c.url.includes('/admin/invites/pending-count')).length;
  const transfer = CALLS.filter((c) => c.url.includes('/admin/member-transfer-requests/pending-count')).length;
  return { invites: invites, transfer: transfer };
}
function buttonCount(text) {
  return Array.from(document.querySelectorAll('button'))
    .filter((b) => ((b.textContent || '').replace(/\\s+/g, '')).includes(text)).length;
}
function badgeTotal() {
  const texts = Array.from(document.querySelectorAll('.ant-badge-count'))
    .map((el) => ((el.textContent || '').trim()));
  for (const t of texts) {
    const m = t.match(/\\d+/);
    if (m) return Number(m[0]);
  }
  return -1;
}
`;

const STAFF_BODY = `
function badgeRoleFor(scenario) {
  if (scenario === 'merchant_admin' || scenario === 'merchant_admin_uncached') return 'merchant_admin';
  if (scenario === 'site_admin' || scenario === 'naive_unguarded') return 'site_admin';
  if (scenario === 'site_member') return 'site_member';
  if (scenario === 'system_admin') return 'system_admin';
  return 'site_admin';
}

async function main() {
  const scenario = window.__SCENARIO || 'site_admin';
  const role = badgeRoleFor(scenario);
  await installFetch(async (url, method) => {
    if (url.includes('/api/users/me')) {
      if (role === 'site_admin' || role === 'site_member') {
        return [200, { code: 20000, data: { business_role: role, site_id: 'site-3686', site_name: '海淀店' } }];
      }
      return [200, { code: 20000, data: { business_role: role, site_id: '', site_name: '' } }];
    }
    if (url.includes('/api/staff/members')) {
      return [200, { code: 20000, data: { list: [], total: 0 } }];
    }
    if (url.includes('/api/sites/tree')) {
      return [200, { code: 20000, data: { list: [] } }];
    }
    if (url.includes('/admin/invites/pending-count')) {
      if (role === 'merchant_admin') return [200, { code: 20000, data: { count: 2 } }];
      return [403, { code: 40305, message: '当前账号无权执行此操作' }];
    }
    if (url.includes('/admin/member-transfer-requests/pending-count')) {
      if (role === 'merchant_admin') return [200, { code: 20000, data: { count: 3 } }];
      return [403, { code: 40305, message: '当前账号无权执行此操作' }];
    }
    return [200, { code: 20000, data: { list: [], total: 0 } }];
  });

  const root = document.getElementById('root');
  const container = createRoot(root);
  if (scenario === 'naive_unguarded') {
    // 旧无门控形态负例：证明同一调用计数器可检出 site_admin 的无条件请求。
    function NaivePendingCounts() {
      React.useEffect(() => {
        fetch('/api/admin/invites/pending-count');
        fetch('/api/admin/member-transfer-requests/pending-count');
      }, []);
      return React.createElement('div', null, 'naive');
    }
    container.render(React.createElement(NaivePendingCounts));
    await wait(600);
    const counts = pendingCounts();
    publish({
      scenario: scenario,
      invitesCalls: counts.invites,
      transferCalls: counts.transfer,
      totalCalls: counts.invites + counts.transfer,
      errors: ERRORS,
    });
    return;
  }

  container.render(
    React.createElement(MemoryRouter, null, React.createElement(StaffManagement))
  );
  await wait(1400);

  const counts = pendingCounts();
  publish({
    scenario: scenario,
    invitesCalls: counts.invites,
    transferCalls: counts.transfer,
    totalCalls: counts.invites + counts.transfer,
    entryVisible: buttonCount('申请/邀请管理'),
    badgeTotal: badgeTotal(),
    calls: CALLS.map((c) => c.url),
    errors: ERRORS,
  });
}
main();
`;

function entrySource(body) {
  return [
    "import React from 'react';",
    "import { createRoot } from 'react-dom/client';",
    "import { MemoryRouter } from 'react-router-dom';",
    "import StaffManagement from './src/pages/StaffManagement.jsx';",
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

function writePage(name, scenario, cachedRole) {
  const storage = cachedRole
    ? `localStorage.setItem('user_business_role', ${JSON.stringify(cachedRole)});`
    : `localStorage.removeItem('user_business_role');`;
  const html = [
    '<!doctype html><html><body><div id="root"></div>',
    `<script>window.__SCENARIO=${JSON.stringify(scenario)};${storage}</script>`,
    '<script src="./bundle.js"></script>',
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

function tokenLines(tokens) {
  return Object.entries(tokens).map(([k, v]) => `${k}=${v}`).join('\n');
}

async function main() {
  rmSync(OUT_DIR, { recursive: true, force: true });
  mkdirSync(OUT_DIR, { recursive: true });
  const bundleFile = resolve(OUT_DIR, 'bundle.js');
  await bundle(entrySource(STAFF_BODY), bundleFile);

  const results = {};
  const scenarios = [
    ['site_admin', 'site_admin', 'site_admin'],
    ['site_member', 'site_member', 'site_member'],
    ['system_admin', 'system_admin', 'system_admin'],
    ['merchant_admin', 'merchant_admin', 'merchant_admin'],
    ['merchant_admin_uncached', 'merchant_admin_uncached', null],
    ['naive_unguarded', 'naive_unguarded', 'site_admin'],
  ];
  for (const [name, scenario, cachedRole] of scenarios) {
    results[name] = runChromium(writePage(name, scenario, cachedRole));
  }

  const siteAdmin = results.site_admin;
  const siteMember = results.site_member;
  const systemAdmin = results.system_admin;
  const merchant = results.merchant_admin;
  const merchantUncached = results.merchant_admin_uncached;
  const naive = results.naive_unguarded;

  const tokens = {
    UI_SITE_ADMIN_INVITES_CALLS: siteAdmin.invitesCalls,
    UI_SITE_ADMIN_TRANSFER_CALLS: siteAdmin.transferCalls,
    UI_SITE_ADMIN_ENTRY_VISIBLE: siteAdmin.entryVisible > 0 ? 1 : 0,
    UI_SITE_ADMIN_RUNTIME_ERRORS: (siteAdmin.errors || []).length,
    UI_SITE_MEMBER_PENDING_CALLS: siteMember.invitesCalls + siteMember.transferCalls,
    UI_SYSTEM_ADMIN_PENDING_CALLS: systemAdmin.invitesCalls + systemAdmin.transferCalls,
    UI_MERCHANT_INVITES_CALLS: merchant.invitesCalls,
    UI_MERCHANT_TRANSFER_CALLS: merchant.transferCalls,
    UI_MERCHANT_ENTRY_VISIBLE: merchant.entryVisible > 0 ? 1 : 0,
    UI_MERCHANT_BADGE_TOTAL: merchant.badgeTotal,
    UI_MERCHANT_UNCACHED_INVITES_CALLS: merchantUncached.invitesCalls,
    UI_MERCHANT_UNCACHED_TRANSFER_CALLS: merchantUncached.transferCalls,
    NEGATIVE_UNGUARDED_PENDING_CALLS: naive.totalCalls,
  };

  const expected = {
    UI_SITE_ADMIN_INVITES_CALLS: 0,
    UI_SITE_ADMIN_TRANSFER_CALLS: 0,
    UI_SITE_ADMIN_ENTRY_VISIBLE: 0,
    UI_SITE_ADMIN_RUNTIME_ERRORS: 0,
    UI_SITE_MEMBER_PENDING_CALLS: 0,
    UI_SYSTEM_ADMIN_PENDING_CALLS: 0,
    UI_MERCHANT_INVITES_CALLS: 1,
    UI_MERCHANT_TRANSFER_CALLS: 1,
    UI_MERCHANT_ENTRY_VISIBLE: 1,
    UI_MERCHANT_BADGE_TOTAL: 5,
    UI_MERCHANT_UNCACHED_INVITES_CALLS: 1,
    UI_MERCHANT_UNCACHED_TRANSFER_CALLS: 1,
    NEGATIVE_UNGUARDED_PENDING_CALLS: 2,
  };

  let failed = 0;
  for (const key of Object.keys(expected)) {
    if (tokens[key] !== expected[key]) {
      console.error(`MISMATCH:${key} actual=${tokens[key]} expected=${expected[key]}`);
      failed = 1;
    }
  }
  tokens.PC_PENDING_RENDER_EXIT = failed ? 1 : 0;
  console.log(tokenLines(tokens));
  if (failed) process.exit(1);
}

main().catch((err) => {
  console.error(`PC_PENDING_RENDER_FAILED: ${err && err.stack ? err.stack : err}`);
  process.exit(1);
});
