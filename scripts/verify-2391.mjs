#!/usr/bin/env node
// #2391 — 人员管理 IA 壳（Tab / ?scope= / 平台管理员只读）的真实 DOM 证据（R4）。
//
// 为什么需要它：`frontend-pc` 没有 vitest/jsdom/@testing-library，所以「两 Tab 真的渲染」
// 「默认选中直属」「切 Tab 后请求 scope=all」「平台管理员 0 个创建按钮」这些用户面断言
// 不能靠源码 grep。沿用本仓既定的运行时做法（scripts/verify-3266.mjs）：
// 用 esbuild 打包**真实页面组件**（含 antd + 真实 services/api.js），在 headless Chromium
// 中渲染三种角色、点击 Tab，再把测量值以 base64 回传给调用方。
//
// 关键点：`window.fetch` 被替换成路由表，但 `services/api.js` 的 `request()` 仍会真实执行
// （拼 URL、序列化 params、解析响应），因此「请求里的 scope」是真实序列化结果，而非桩值。
//
// 用法（由 scripts/verify-2391.sh r4 调用）：node scripts/verify-2391.mjs
// 输出：`DOM_*=<int>` token 行（stdout），退出码 0 = 测量完成且断言成立。

import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js'
import { execFileSync } from 'node:child_process'
import { existsSync, mkdirSync, readdirSync, writeFileSync } from 'node:fs'
import { dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..')
const PC = resolve(ROOT, 'frontend-pc')
const OUT_DIR = resolve(ROOT, 'tmp/verify-2391/dom')
const VIRTUAL_TIME_BUDGET = 20000

mkdirSync(OUT_DIR, { recursive: true })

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

// 页面内公共前缀：错误收集、fetch 路由表、DOM 测量工具。
const PAGE_PRELUDE = `
const ROLE = window.__ROLE || 'merchant_admin';
const ERRORS = [];
window.addEventListener('error', (event) => ERRORS.push(String((event && event.message) || event)));
window.addEventListener('unhandledrejection', (event) => ERRORS.push(String((event && event.reason) || event)));

localStorage.setItem('user_business_role', ROLE);
localStorage.setItem('user_info', JSON.stringify({ role: ROLE === 'merchant_admin' ? 'ADMIN' : (ROLE === 'site_admin' ? 'STAFF' : 'NAMESPACE_ADMIN') }));
localStorage.setItem('user_sys_perm', '0');
localStorage.setItem('user_cus_perm', '0');
localStorage.setItem('permission_mapping', '{}');
localStorage.setItem('token', 'fixture-token');

const REQS = [];
function row(id, name, identities) {
  return {
    user_id: id,
    username: id,
    name: name,
    phone: '1380000000' + id.slice(-1),
    email: id + '@example.com',
    status: 'active',
    role: identities[0],
    merchant_role: identities[0],
    identities: identities,
    sites: [{ id: 'site-1', name: '东城网点', roles: ['site_member'] }],
    is_direct: true,
    joined_at: '2026-11-01T00:00:00Z',
    has_iam: true,
    attribution_missing: false,
    position: '店长',
  };
}
const ROWS_DIRECT = [row('u1', '张三', ['merchant_staff']), row('u2', '李四', ['merchant_admin'])];
const ROWS_ALL = ROWS_DIRECT.concat([row('u3', '王五', ['site_member'])]);

function jsonBody(payload) {
  return new Response(JSON.stringify(payload), { status: 200, headers: { 'Content-Type': 'application/json' } });
}

window.fetch = async function (url) {
  const target = String(url);
  REQS.push(target);
  let path = target;
  try { path = new URL(target, 'http://localhost').pathname + new URL(target, 'http://localhost').search; } catch (e) { /* keep raw */ }
  if (path.indexOf('/api/users/me') === 0) {
    return jsonBody({ code: 20000, message: 'success', data: {
      business_role: ROLE,
      site_id: ROLE === 'site_admin' ? 'site-1' : '',
      site_name: ROLE === 'site_admin' ? '东城网点' : '',
    } });
  }
  if (path.indexOf('/api/sites/tree') === 0) {
    return jsonBody({ code: 20000, message: 'success', data: { list: [] } });
  }
  if (path.indexOf('/api/admin/invites/pending-count') === 0) {
    return jsonBody({ code: 20000, message: 'success', data: { count: 0 } });
  }
  if (path.indexOf('/api/staff/members') === 0) {
    const scope = /[?&]scope=([^&]*)/.exec(path);
    const value = scope ? scope[1] : 'direct';
    const list = value === 'all' ? ROWS_ALL : ROWS_DIRECT;
    return jsonBody({ code: 20000, message: 'success', data: { list: list, total: list.length, page: 1, page_size: 10 } });
  }
  return jsonBody({ code: 20000, message: 'success', data: {} });
};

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
function staffReqs() {
  return REQS.filter((u) => u.indexOf('/api/staff/members') >= 0);
}
function scopeOf(url) {
  const m = /[?&]scope=([^&]*)/.exec(String(url));
  return m ? m[1] : '';
}
function tabs() {
  return Array.from(document.querySelectorAll('.ant-tabs-tab'));
}
function activeTabText() {
  const el = document.querySelector('.ant-tabs-tab-active');
  return el ? String(el.textContent || '').replace(/\\s+/g, '') : '';
}
function rows() {
  return Array.from(document.querySelectorAll('.ant-table-tbody tr.ant-table-row'));
}
function createButtons() {
  const targets = ['创建员工', '批量导入', '创建维修师'];
  return Array.from(document.querySelectorAll('button')).filter((b) => {
    const text = String(b.textContent || '').replace(/\\s+/g, '');
    return targets.indexOf(text) >= 0;
  }).length;
}
function labelButtons(label) {
  return Array.from(document.querySelectorAll('button')).filter((b) => {
    const text = String(b.textContent || '').replace(/\\s+/g, '');
    return text.indexOf(label) >= 0;
  }).length;
}
function clickTab(label) {
  const el = tabs().find((t) => String(t.textContent || '').replace(/\\s+/g, '') === label);
  if (!el) return false;
  const btn = el.querySelector('.ant-tabs-tab-btn') || el;
  btn.dispatchEvent(new MouseEvent('click', { bubbles: true }));
  return true;
}
`;

const RUN_BODY = `
function LocationProbe() {
  const loc = useLocation();
  window.__URL_SEARCH = loc.search;
  return null;
}
async function main() {
  const root = createRoot(document.getElementById('root'));
  root.render(
    React.createElement(MemoryRouter, { initialEntries: ['/staff?scope=direct'] },
      React.createElement(React.Fragment, null,
        React.createElement(LocationProbe),
        React.createElement(StaffManagement)))
  );
  await wait(1200);

  const requestCount = staffReqs().length;
  const firstScope = requestCount > 0 ? scopeOf(staffReqs()[0]) : '';
  const tabCount = tabs().length;
  const activeText = activeTabText();
  const rowsDirect = rows().length;
  const merchantButtons = createButtons();
  const inviteEntryButtons = labelButtons('申请/邀请管理');
  const directEntryButtons = labelButtons('直属成员管理');

  let switched = 0;
  let rowsAll = 0;
  let urlAfter = '';
  if (tabCount > 0) {
    const ok = clickTab('全体成员');
    await wait(900);
    const scopes = staffReqs().map(scopeOf);
    switched = scopes.indexOf('all') >= 0 ? 1 : 0;
    rowsAll = rows().length;
    urlAfter = window.__URL_SEARCH || '';
  }

  publish({
    role: ROLE,
    requestCount: requestCount,
    firstScope: firstScope,
    tabCount: tabCount,
    activeText: activeText,
    rowsDirect: rowsDirect,
    rowsAll: rowsAll,
    switched: switched,
    merchantButtons: merchantButtons,
    inviteEntryButtons: inviteEntryButtons,
    directEntryButtons: directEntryButtons,
    createButtons: createButtons(),
    urlAfter: urlAfter,
    scopes: staffReqs().map(scopeOf),
    errors: ERRORS,
  });
}
main();
`

function entrySource() {
  return [
    "import React from 'react';",
    "import { createRoot } from 'react-dom/client';",
    "import { MemoryRouter, useLocation } from 'react-router-dom';",
    "import StaffManagement from './src/pages/StaffManagement';",
    PAGE_PRELUDE,
    RUN_BODY,
  ].join('\n')
}

async function bundle(outfile) {
  await build({
    stdin: { contents: entrySource(), resolveDir: PC, loader: 'jsx' },
    bundle: true,
    outfile,
    platform: 'browser',
    format: 'iife',
    jsx: 'automatic',
    loader: { '.css': 'empty' },
    define: {
      'process.env.NODE_ENV': '"production"',
      'import.meta.env': JSON.stringify({
        VITE_API_BASE_URL: '/api',
        VITE_BEACONIAM_EXTERNAL_URL: '',
        VITE_APP_VERSION: '1.0.2391',
      }),
    },
    logLevel: 'silent',
  })
}

function writePage(name, bundleFile, role) {
  const html = [
    '<!doctype html><html><body><div id="root"></div>',
    `<script>window.__ROLE=${JSON.stringify(role)};</script>`,
    `<script src="${bundleFile}"></script>`,
    '</body></html>',
  ].join('')
  const file = resolve(OUT_DIR, `${name}.html`)
  writeFileSync(file, html)
  return file
}

function runChromium(pageFile) {
  const dump = execFileSync(
    CHROME,
    [
      '--headless=new',
      '--no-sandbox',
      '--disable-gpu',
      '--disable-dev-shm-usage',
      `--virtual-time-budget=${VIRTUAL_TIME_BUDGET}`,
      '--dump-dom',
      `file://${pageFile}`,
    ],
    { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 },
  )
  const match = dump.match(/<pre id="result">([^<]*)<\/pre>/)
  if (!match) {
    throw new Error(`RESULT_NODE_MISSING: ${dump.slice(0, 400).replace(/\s+/g, ' ')}`)
  }
  return JSON.parse(Buffer.from(match[1], 'base64').toString('utf8'))
}

function emit(name, value) {
  process.stdout.write(`${name}=${value}\n`)
}

async function main() {
  const bundleFile = resolve(OUT_DIR, 'bundle-staff.js')
  await bundle(bundleFile)

  const merchant = runChromium(writePage('merchant', './bundle-staff.js', 'merchant_admin'))
  const platform = runChromium(writePage('platform', './bundle-staff.js', 'system_admin'))
  const site = runChromium(writePage('site', './bundle-staff.js', 'site_admin'))

  if (process.env.VERIFY_DEBUG) {
    for (const [name, data] of [['merchant', merchant], ['platform', platform], ['site', site]]) {
      writeFileSync(resolve(OUT_DIR, `measure-${name}.json`), JSON.stringify(data, null, 2))
    }
  }

  const errors = [].concat(merchant.errors || [], platform.errors || [], site.errors || [])
  const merchantTabs = merchant.tabCount || 0
  const platformTabs = platform.tabCount || 0
  const siteTabs = site.tabCount || 0

  const measurements = {
    DOM_ERRORS: errors.length,
    DOM_TABS_MERCHANT: merchantTabs,
    DOM_ACTIVE_TAB_DEFAULT: (merchant.activeText || '') === '直属成员' ? 1 : 0,
    DOM_REQ_SCOPE_DIRECT: (merchant.firstScope || '') === 'direct' ? 1 : 0,
    DOM_SWITCH_SCOPE_ALL: merchant.switched ? 1 : 0,
    DOM_ROWS_DIRECT: merchant.rowsDirect || 0,
    DOM_ROWS_ALL: merchant.rowsAll || 0,
    DOM_PLATFORM_TABS: platformTabs,
    DOM_PLATFORM_CREATE_BUTTONS: platform.createButtons || 0,
    DOM_MERCHANT_CREATE_BUTTONS: merchant.createButtons || 0,
    DOM_PLATFORM_INVITE_ENTRIES: (platform.inviteEntryButtons || 0) + (platform.directEntryButtons || 0),
    DOM_MERCHANT_INVITE_ENTRIES: (merchant.inviteEntryButtons || 0) + (merchant.directEntryButtons || 0),
    DOM_SITE_TABS: siteTabs,
    DOM_SITE_SCOPE_ALL: (site.firstScope || '') === 'all' ? 1 : 0,
  }

  process.stdout.write(`# role=merchant tab_url_after_click=${merchant.urlAfter || ''} scopes=${(merchant.scopes || []).join(',')}\n`)
  process.stdout.write(`# role=platform tabs=${platformTabs} create_buttons=${platform.createButtons || 0} invite_entries=${(platform.inviteEntryButtons || 0) + (platform.directEntryButtons || 0)} scopes=${(platform.scopes || []).join(',')}\n`)
  process.stdout.write(`# role=site tabs=${siteTabs} scopes=${(site.scopes || []).join(',')}\n`)
  if (errors.length > 0) {
    process.stdout.write(`# errors=${errors.slice(0, 5).join(' | ')}\n`)
  }
  Object.entries(measurements).forEach(([name, value]) => emit(name, value))

  const expected = {
    DOM_ERRORS: 0,
    DOM_TABS_MERCHANT: 2,
    DOM_ACTIVE_TAB_DEFAULT: 1,
    DOM_REQ_SCOPE_DIRECT: 1,
    DOM_SWITCH_SCOPE_ALL: 1,
    DOM_ROWS_DIRECT: 2,
    DOM_ROWS_ALL: 3,
    DOM_PLATFORM_TABS: 2,
    DOM_PLATFORM_CREATE_BUTTONS: 0,
    DOM_MERCHANT_CREATE_BUTTONS: 2,
    DOM_PLATFORM_INVITE_ENTRIES: 0,
    DOM_MERCHANT_INVITE_ENTRIES: 2,
    DOM_SITE_TABS: 0,
    DOM_SITE_SCOPE_ALL: 1,
  }
  const bad = Object.entries(expected).filter(([name, want]) => measurements[name] !== want)
  if (bad.length > 0) {
    process.stderr.write(`DOM_ASSERT_FAILED: ${bad.map(([n, w]) => `${n} expected=${w} actual=${measurements[n]}`).join('; ')}\n`)
    process.exit(1)
  }
}

main().catch((err) => {
  process.stderr.write(`DOM_HARNESS_ERROR: ${err && err.message ? err.message : err}\n`)
  process.exit(2)
})
