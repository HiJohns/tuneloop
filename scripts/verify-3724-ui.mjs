#!/usr/bin/env node
// #3724 — PC 消息中心转出通知点击 + 邀请管理 `?tab=transfer` 真实 DOM 渲染证据。
// 用法：node scripts/verify-3724-ui.mjs
// 输出：`UI3724_*=0|1` 行 + 详情 JSON（stderr）；exit 0 仅当全部断言成立。
// Chromium 缺失 → CHROMIUM_NOT_FOUND（exit 2，判 FAIL 不得 SKIP）。
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PC = resolve(ROOT, 'frontend-pc');
const OUT_DIR = resolve(ROOT, 'tmp/verify-3724');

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
function activeTabLabel() {
  const el = document.querySelector('.ant-tabs-tab-active');
  return el ? (el.textContent || '').trim() : '';
}
function popoverItems() {
  return Array.from(document.querySelectorAll('.ant-popover .ant-list-item'));
}
function popoverByText(text) {
  return popoverItems().find((el) => (el.textContent || '').includes(text)) || null;
}
`;

const NOTIF_BODY = `
async function main() {
  const scenario = window.__SCENARIO || 'notif_app';
  const mapping = {
    'instrument:read': 0, 'member:invite': 3, 'user_view': 4, 'site:manage': 5,
  };
  const isInfo = scenario === 'notif_info';
  const cfg = isInfo
    ? { mapping, userInfo: { roles: ['site_admin'], businessRole: 'site_admin', role: 'staff' }, sysPerm: 0, cusPerm: 0, businessRole: 'site_admin' }
    : { mapping, userInfo: { roles: ['merchant_admin'], businessRole: 'merchant_admin', role: 'staff' }, sysPerm: 0, cusPerm: (1 << 3) | (1 << 4) | (1 << 5), businessRole: 'merchant_admin' };
  setTestStorage(cfg);

  let items = [];
  if (scenario === 'notif_app') {
    items = [{
      id: 'n-app', title: '新的成员转出申请',
      content: '网点「卡丹萨西铁营」申请将 张利 从本网点转出，等待审批',
      type: 'member_transfer_application', action_type: 'invite_manage',
      ref_type: 'site_member_transfer_request', ref_id: 'req-app-1', status: 'unread',
    }];
  } else if (scenario === 'notif_info') {
    items = [
      {
        id: 'n-req', title: '转出申请已提交',
        content: '网点「卡丹萨西铁营」已提交成员 张利 的转出申请，等待商户管理员审批',
        type: 'member_transfer_requested', action_type: 'invite_manage',
        ref_type: 'site_member_transfer_request', ref_id: 'req-info-1', status: 'unread',
      },
      {
        id: 'n-appr', title: '转出申请已通过：张利 · 卡丹萨西铁营',
        content: '商户管理员已同意「卡丹萨西铁营」成员 张利 的转出申请：已执行商户级开除，账号保留为顾客',
        type: 'member_transfer_approved', action_type: 'invite_manage',
        ref_type: 'site_member_transfer_request', ref_id: 'req-info-2', status: 'unread',
      },
      {
        id: 'n-rej', title: '转出申请被拒绝：张利 · 卡丹萨西铁营',
        content: '商户管理员已拒绝「卡丹萨西铁营」成员 张利 的转出申请：业务调整',
        type: 'member_transfer_rejected', action_type: 'invite_manage',
        ref_type: 'site_member_transfer_request', ref_id: 'req-info-3', status: 'unread',
      },
    ];
  } else {
    items = [{
      id: 'n-inv', title: '邀请管理有新申请',
      content: '请审批加入申请',
      type: 'invite_application', action_type: 'invite_manage',
      ref_type: 'invite', ref_id: 'req-inv-1', status: 'unread',
    }];
  }

  await installFetch(async (url, method) => {
    if (url.includes('/api/notifications/unread-count')) {
      return [200, { code: 20000, data: { count: items.length } }];
    }
    if (url.includes('/api/notifications') && method === 'GET') {
      return [200, { code: 20000, data: { list: items, total: items.length } }];
    }
    if (url.includes('/api/notifications/') && url.includes('/read') && method === 'POST') {
      return [200, { code: 20000, data: {} }];
    }
    return [200, { code: 20000, data: {} }];
  });

  function Probe() {
    const loc = useLocation();
    return React.createElement('div', { id: 'loc' }, loc.pathname + loc.search);
  }
  const root = createRoot(document.getElementById('root'));
  root.render(
    React.createElement(
      MemoryRouter,
      { initialEntries: ['/'] },
      React.createElement(
        React.Fragment,
        null,
        React.createElement(NotificationCenter),
        React.createElement(Probe),
      ),
    ),
  );
  await wait(700);
  const bell = document.querySelector('button[aria-label="消息中心"]');
  if (bell) bell.click();
  await wait(1100);

  const result = {
    scenario,
    popoverCount: popoverItems().length,
    itemTexts: popoverItems().map((el) => (el.textContent || '').trim()),
    errors: ERRORS,
  };

  if (scenario === 'notif_info') {
    const titles = ['转出申请已提交', '转出申请已通过：张利 · 卡丹萨西铁营', '转出申请被拒绝：张利 · 卡丹萨西铁营'];
    result.noGoHandle = titles.every((t) => {
      const el = popoverByText(t);
      return !!el && !(el.textContent || '').includes('去处理');
    });
    let stayed = true;
    for (const t of titles) {
      const el = popoverByText(t);
      if (!el) { stayed = false; continue; }
      el.click();
      await wait(900);
      const loc = (document.getElementById('loc') || {}).textContent || '';
      if (loc !== '/') stayed = false;
    }
    result.stayedHome = stayed;
    result.locAfter = (document.getElementById('loc') || {}).textContent || '';
  } else {
    const targetTitle = scenario === 'notif_app' ? '新的成员转出申请' : '邀请管理有新申请';
    const el = popoverByText(targetTitle);
    result.hasGoHandle = !!el && (el.textContent || '').includes('去处理');
    if (el) {
      el.click();
      await wait(1200);
    }
    result.locAfter = (document.getElementById('loc') || {}).textContent || '';
    const id = scenario === 'notif_app' ? 'n-app' : 'n-inv';
    result.readPosts = CALLS.filter((c) => c.method === 'POST' && c.url.includes('/api/notifications/' + id + '/read')).length;
  }
  result.errors = ERRORS;
  publish(result);
}
main();
`;

const TAB_BODY = `
async function main() {
  const scenario = window.__SCENARIO || 'tab_transfer';
  const entryMap = {
    tab_transfer: '/staff/invites?tab=transfer',
    tab_default: '/staff/invites',
    tab_invalid: '/staff/invites?tab=bogus',
    tab_click: '/staff/invites',
  };
  const entry = entryMap[scenario] || '/staff/invites';
  const mapping = { 'member:invite': 3 };
  setTestStorage({
    mapping,
    userInfo: { roles: ['merchant_admin'], businessRole: 'merchant_admin', role: 'staff' },
    sysPerm: 0, cusPerm: (1 << 3), businessRole: 'merchant_admin',
  });

  await installFetch(async (url, method) => {
    if (url.includes('/api/admin/invites')) {
      return [200, { code: 20000, data: { list: [], total: 0 } }];
    }
    if (url.includes('/api/admin/member-transfer-requests')) {
      return [200, { code: 20000, data: { list: [], total: 0 } }];
    }
    if (url.includes('/api/admin/my-merchant')) {
      return [200, { code: 20000, data: {} }];
    }
    return [200, { code: 20000, data: { list: [], total: 0 } }];
  });

  function Probe() {
    const loc = useLocation();
    return React.createElement('div', { id: 'loc' }, loc.pathname + loc.search);
  }
  const root = createRoot(document.getElementById('root'));
  root.render(
    React.createElement(
      MemoryRouter,
      { initialEntries: [entry] },
      React.createElement(
        React.Fragment,
        null,
        React.createElement(InviteManagement),
        React.createElement(Probe),
      ),
    ),
  );
  await wait(1400);
  const result = {
    scenario,
    active: activeTabLabel(),
    loc: (document.getElementById('loc') || {}).textContent || '',
    transferCalls: CALLS.filter((c) => c.url.includes('/api/admin/member-transfer-requests')).map((c) => c.url),
    inviteCalls: CALLS.filter((c) => c.url.includes('/api/admin/invites')).map((c) => c.url),
    errors: ERRORS,
  };
  if (scenario === 'tab_click') {
    const tab = Array.from(document.querySelectorAll('.ant-tabs-tab'))
      .find((el) => (el.textContent || '').includes('转出申请'));
    if (tab) tab.click();
    await wait(1200);
    result.activeAfterClick = activeTabLabel();
    result.locAfterClick = (document.getElementById('loc') || {}).textContent || '';
  }
  result.errors = ERRORS;
  publish(result);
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
    `<script src="./${bundleFile}"></script>`,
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

  const notifBundle = resolve(OUT_DIR, 'notif.js');
  await bundle(entrySource([
    "import { MemoryRouter, useLocation } from 'react-router-dom';",
    "import NotificationCenter from './src/components/NotificationCenter.jsx';",
  ], NOTIF_BODY), notifBundle);
  const app = runChromium(writePage('notif_app', 'notif.js', 'notif_app'));
  const info = runChromium(writePage('notif_info', 'notif.js', 'notif_info'));
  const inv = runChromium(writePage('notif_invite', 'notif.js', 'notif_invite'));

  const tabBundle = resolve(OUT_DIR, 'tab.js');
  await bundle(entrySource([
    "import { MemoryRouter, useLocation } from 'react-router-dom';",
    "import InviteManagement from './src/pages/InviteManagement.jsx';",
  ], TAB_BODY), tabBundle);
  const tabTransfer = runChromium(writePage('tab_transfer', 'tab.js', 'tab_transfer'));
  const tabDefault = runChromium(writePage('tab_default', 'tab.js', 'tab_default'));
  const tabInvalid = runChromium(writePage('tab_invalid', 'tab.js', 'tab_invalid'));
  const tabClick = runChromium(writePage('tab_click', 'tab.js', 'tab_click'));

  const appGoHandle = app.hasGoHandle ? 1 : 0;
  const appRoute = app.locAfter === '/staff/invites?tab=transfer' && (app.readPosts || 0) >= 1 ? 1 : 0;
  const infoNoGo = info.noGoHandle ? 1 : 0;
  const infoNoNav = info.stayedHome && info.locAfter === '/' ? 1 : 0;
  const inviteStill = inv.hasGoHandle && inv.locAfter === '/staff/invites' && (inv.readPosts || 0) >= 1 ? 1 : 0;
  const tabDeeplink = tabTransfer.active === '转出申请'
    && (tabTransfer.transferCalls || []).some((u) => u.includes('status=pending')) ? 1 : 0;
  const tabDefaultOk = tabDefault.active === '加入申请'
    && (tabDefault.inviteCalls || []).some((u) => u.includes('status=pending_approval')) ? 1 : 0;
  const tabInvalidOk = tabInvalid.active === '加入申请'
    && (tabInvalid.inviteCalls || []).some((u) => u.includes('status=pending_approval')) ? 1 : 0;
  const tabClickOk = tabClick.activeAfterClick === '转出申请'
    && tabClick.locAfterClick === '/staff/invites?tab=transfer' ? 1 : 0;
  const all = [app, info, inv, tabTransfer, tabDefault, tabInvalid, tabClick];
  const noJsErrors = all.every((x) => (x.errors || []).length === 0) ? 1 : 0;

  emit({
    UI3724_NOTIF_APP_GO_HANDLE: appGoHandle,
    UI3724_NOTIF_APP_ROUTE_TRANSFER: appRoute,
    UI3724_NOTIF_INFO_NO_GO_HANDLE: infoNoGo,
    UI3724_NOTIF_INFO_NO_NAV: infoNoNav,
    UI3724_NOTIF_INVITE_ROUTE_STILL: inviteStill,
    UI3724_TAB_DEEPLINK_TRANSFER: tabDeeplink,
    UI3724_TAB_DEFAULT_INVITES: tabDefaultOk,
    UI3724_TAB_INVALID_FALLBACK: tabInvalidOk,
    UI3724_TAB_CLICK_SYNC_URL: tabClickOk,
    UI3724_NO_JS_ERRORS: noJsErrors,
  });
  console.error(JSON.stringify({ app, info, inv, tabTransfer, tabDefault, tabInvalid, tabClick }, null, 2));

  const ok = appGoHandle && appRoute && infoNoGo && infoNoNav && inviteStill
    && tabDeeplink && tabDefaultOk && tabInvalidOk && tabClickOk && noJsErrors;
  process.exit(ok ? 0 : 1);
}

main().catch((err) => {
  console.error(err && err.stack ? err.stack : String(err));
  process.exit(2);
});
