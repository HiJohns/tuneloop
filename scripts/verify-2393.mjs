#!/usr/bin/env node
// #2393 — 成员详情承载维修师档案 + 独立入口下线的真实 DOM 证据（R3 / R4）。
//
// 做法沿用本仓既定运行时证据（scripts/verify-2391.mjs）：
//   esbuild 打包真实组件（含 antd + 真实 services/api.js + 真实 ReactQuill），
//   在 headless Chromium 中渲染并通过真实 DOM 点击/输入触发交互，
//   把测量值以 base64 回传给调用方。
//
// window.fetch 被替换为路由表，但 services/api.js 的 request() 仍真实执行
// （URL 拼接、JSON 序列化、FormData 判断与 body 传递），因此 PUT/POST/FormData 断言
// 来自真实调用链。
//
// 用法（由 scripts/verify-2393.sh 调用）：
//   node scripts/verify-2393.mjs r3   # 成员详情抽屉（merchant_admin / site_admin）
//   node scripts/verify-2393.mjs r4   # App 路由 + 菜单（/staff 与 /technician-profiles）
// 输出：`DOM_*=<int>` token 行（stdout），退出码 0 = 测量完成且断言成立。

import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js'
import { execFile, execFileSync } from 'node:child_process'
import { promisify } from 'node:util'
import http from 'node:http'
import { existsSync, mkdirSync, readFileSync, readdirSync, writeFileSync } from 'node:fs'
import { dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const execFileAsync = promisify(execFile)
const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..')
const PC = resolve(ROOT, 'frontend-pc')
const MODE = process.argv[2] || 'r3'
const OUT_DIR = resolve(ROOT, `tmp/verify-2393/${MODE}`)
const VIRTUAL_TIME_BUDGET = 30000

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

function emit(name, value) {
  process.stdout.write(`${name}=${value}\n`)
}

async function bundle(source, outfile) {
  await build({
    stdin: { contents: source, resolveDir: PC, loader: 'jsx' },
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
        VITE_APP_VERSION: '1.0.2393',
      }),
    },
    logLevel: 'silent',
  })
}

function runChromiumSync(pageFile) {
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
  return parseDump(dump)
}

async function runChromiumUrl(url) {
  const { stdout } = await execFileAsync(
    CHROME,
    [
      '--headless=new',
      '--no-sandbox',
      '--disable-gpu',
      '--disable-dev-shm-usage',
      '--no-proxy-server',
      `--virtual-time-budget=${VIRTUAL_TIME_BUDGET}`,
      '--dump-dom',
      url,
    ],
    { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 },
  )
  return parseDump(stdout)
}

function parseDump(dump) {
  const match = dump.match(/<pre id="result">([^<]*)<\/pre>/)
  if (!match) {
    throw new Error(`RESULT_NODE_MISSING: ${dump.slice(0, 400).replace(/\s+/g, ' ')}`)
  }
  return JSON.parse(Buffer.from(match[1], 'base64').toString('utf8'))
}

// ---------------------------------------------------------------------------
// R3：成员详情抽屉（真实 DOM + 真实 services/api.js）
// ---------------------------------------------------------------------------
const R3_PRELUDE = `
const ROLE = window.__ROLE || 'merchant_admin';
const ERRORS = [];
window.addEventListener('error', (event) => ERRORS.push(String((event && event.message) || event)));
window.addEventListener('unhandledrejection', (event) => ERRORS.push(String((event && event.reason) || event)));

localStorage.setItem('user_business_role', ROLE);
localStorage.setItem('user_info', JSON.stringify({ role: ROLE === 'merchant_admin' ? 'ADMIN' : 'STAFF', businessRole: ROLE }));
localStorage.setItem('user_sys_perm', '0');
localStorage.setItem('user_cus_perm', '0');
localStorage.setItem('permission_mapping', '{}');
localStorage.setItem('token', 'fixture-token');

const REQS = [];
const PROFILES = [
  { id: 'p1', user_id: 'tech_prof', name: '张师傅', photo: '', photo_thumb: '', bio: '<p>钢琴维修 12 年</p>', experience: '[{"craft":"钢琴","years":12}]', status: 'active', updated_at: '2026-12-01T00:00:00Z' },
  { id: 'p2', user_id: 'linghuqi', name: 'linghuqi', photo: '', photo_thumb: '', bio: '<p>linghuqi 历史档案简介</p>', experience: '[{"craft":"小提琴","years":8}]', status: 'active', updated_at: '2026-12-02T00:00:00Z' },
  { id: 'p3', user_id: 'inactive1', name: '停用师傅', photo: '', photo_thumb: '', bio: '<p>停用档案简介</p>', experience: '[]', status: 'active', updated_at: '2026-12-03T00:00:00Z' },
];

function memberRow(id, name, identities, status) {
  return {
    user_id: id,
    username: id,
    name: name,
    display_name: name,
    phone: '13800000' + id.slice(-3),
    email: id + '@example.com',
    status: status || 'active',
    role: identities[0],
    merchant_role: identities[0],
    identities: identities,
    sites: [{ id: 'site-1', name: '东城网点', roles: ['site_member'] }],
    is_direct: true,
    joined_at: '2026-11-01T00:00:00Z',
    has_iam: true,
    attribution_missing: false,
    position: '维修师傅',
  };
}
const ROWS = [
  memberRow('tech_prof', '张师傅', ['repair_technician']),
  memberRow('linghuqi', 'linghuqi', ['merchant_staff']),
  memberRow('tech_empty', '李技师', ['repair_technician']),
  memberRow('inactive1', '停用师傅', ['repair_technician'], 'inactive'),
  memberRow('staff_plain', '普通员工', ['merchant_staff']),
];

function jsonBody(payload, status) {
  return new Response(JSON.stringify(payload), { status: status || 200, headers: { 'Content-Type': 'application/json' } });
}

window.fetch = async function (url, options) {
  const opts = options || {};
  const target = String(url);
  const method = String(opts.method || 'GET').toUpperCase();
  let pathname = target;
  let search = '';
  try {
    const u = new URL(target, 'http://localhost');
    pathname = u.pathname;
    search = u.search;
  } catch (e) { /* keep raw */ }
  const body = opts.body;
  const req = { method, path: pathname, search, isFormData: typeof FormData !== 'undefined' && body instanceof FormData };
  if (typeof body === 'string') {
    try { req.body = JSON.parse(body); } catch (e) { req.body = body; }
  } else if (body && !req.isFormData) {
    req.body = String(body);
  }
  REQS.push(req);

  if (pathname === '/api/users/me') {
    return jsonBody({ code: 20000, message: 'success', data: { business_role: ROLE, site_id: '', site_name: '' } });
  }
  if (pathname === '/api/sites/tree') {
    return jsonBody({ code: 20000, message: 'success', data: { list: [] } });
  }
  if (pathname === '/api/admin/invites/pending-count') {
    return jsonBody({ code: 20000, message: 'success', data: { count: 0 } });
  }
  if (pathname === '/api/staff/members') {
    return jsonBody({ code: 20000, message: 'success', data: { list: ROWS, total: ROWS.length, page: 1, page_size: 10 } });
  }
  if (pathname === '/api/technician-profiles' && method === 'GET') {
    let uid = '';
    try { uid = new URL(target, 'http://localhost').searchParams.get('user_id') || ''; } catch (e) { /* ignore */ }
    const list = uid ? PROFILES.filter((p) => p.user_id === uid) : PROFILES.slice();
    return jsonBody({ code: 20000, message: 'success', data: { list: list, total: list.length, page: 1, page_size: 20 } });
  }
  if (pathname === '/api/technician-profiles' && method === 'POST') {
    return jsonBody({ code: 20000, message: 'success', data: { id: 'pnew' } });
  }
  const photoMatch = /^\\/api\\/technician-profiles\\/([^/]+)\\/photo$/.exec(pathname);
  if (photoMatch && method === 'POST') {
    return jsonBody({ code: 20000, message: 'success', data: { photo: 'uploaded.webp' } });
  }
  const idMatch = /^\\/api\\/technician-profiles\\/([^/]+)$/.exec(pathname);
  if (idMatch && method === 'PUT') {
    return jsonBody({ code: 20000, message: 'success', data: {} });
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
function rows() {
  return Array.from(document.querySelectorAll('.ant-table-tbody tr.ant-table-row'));
}
function openDrawer() {
  return document.querySelector('.ant-drawer-open .ant-drawer-content') || document.querySelector('.ant-drawer-open');
}
function drawerText() {
  const d = openDrawer();
  return d ? String(d.textContent || '') : '';
}
function sectionTitles() {
  const d = openDrawer();
  if (!d) return [];
  return Array.from(d.querySelectorAll('.member-detail-section-title')).map((el) => String(el.textContent || '').trim());
}
function findButton(text) {
  const d = openDrawer();
  if (!d) return null;
  return Array.from(d.querySelectorAll('button')).find((b) => String(b.textContent || '').replace(/\\s+/g, '').indexOf(text) >= 0) || null;
}
function clickButton(text) {
  const btn = findButton(text);
  if (!btn) return false;
  btn.dispatchEvent(new MouseEvent('click', { bubbles: true }));
  return true;
}
async function openRow(index) {
  const list = rows();
  if (!list[index]) return false;
  list[index].dispatchEvent(new MouseEvent('click', { bubbles: true }));
  await wait(700);
  return !!openDrawer();
}
async function closeDrawer() {
  const btn = document.querySelector('.ant-drawer-open .ant-drawer-close');
  if (btn) btn.dispatchEvent(new MouseEvent('click', { bubbles: true }));
  await wait(500);
}
function requestsOf(method, path) {
  return REQS.filter((r) => r.method === method && r.path === path);
}
`;

const R3_BODY = `
async function main() {
  const root = createRoot(document.getElementById('root'));
  root.render(
    React.createElement(MemoryRouter, { initialEntries: ['/staff?scope=direct'] },
      React.createElement(StaffManagement))
  );
  await wait(1500);

  const out = { role: ROLE, errors: ERRORS, requests: REQS };

  // 1) 有档案成员：行点击打开抽屉 → 四块 + 档案段标题
  out.rowClickOpen = await openRow(0);
  out.sections = sectionTitles().length;
  out.profileLabel = sectionTitles().indexOf('维修师档案（仅与维修师相关）') >= 0;
  const text0 = drawerText();
  out.hasEditButton = !!findButton('编辑档案');

  // 2) 编辑已有档案：选照片 + 保存 → PUT 档案 + FormData 上传照片
  const clickedEdit = clickButton('编辑档案');
  await wait(400);
  let photoSelected = false;
  const drawer = openDrawer();
  const fileInput = drawer ? drawer.querySelector('input[type="file"]') : null;
  if (fileInput) {
    const dt = new DataTransfer();
    dt.items.add(new File(['fake-image-bytes'], 'photo.png', { type: 'image/png' }));
    try { fileInput.files = dt.files; } catch (e) {
      Object.defineProperty(fileInput, 'files', { value: dt.files, configurable: true });
    }
    fileInput.dispatchEvent(new Event('change', { bubbles: true }));
    photoSelected = true;
    await wait(300);
  }
  const clickedSave = clickButton('保存档案');
  await wait(1000);
  out.editFlow = { clickedEdit, photoSelected, clickedSave };
  out.putRequests = requestsOf('PUT', '/api/technician-profiles/p1');
  out.photoRequests = requestsOf('POST', '/api/technician-profiles/p1/photo');
  await closeDrawer();

  // 3) 历史档案 linghuqi：按 user_id 展示，且不触发创建
  out.legacyOpened = await openRow(1);
  const legacyText = drawerText();
  out.legacyDisplayed = legacyText.indexOf('linghuqi 历史档案简介') >= 0;
  out.legacyHasCreateButton = !!findButton('补录档案');
  out.createReqsAfterLegacy = requestsOf('POST', '/api/technician-profiles').length;
  await closeDrawer();

  // 4) 无档案技师：提供「补录档案」；提交 POST 带 user_id
  out.emptyOpened = await openRow(2);
  out.emptyText = drawerText();
  out.emptyHasCreateButton = !!findButton('补录档案');
  const clickedCreate = clickButton('补录档案');
  await wait(400);
  const clickedCreateSave = clickButton('保存档案');
  await wait(1000);
  out.createFlow = { clickedCreate, clickedCreateSave };
  out.createPostReqs = requestsOf('POST', '/api/technician-profiles');
  await closeDrawer();

  // 5) 停用成员：只读（无编辑按钮，有仅可查看说明）
  out.inactiveOpened = await openRow(3);
  out.inactiveText = drawerText();
  out.inactiveHasEditButton = !!findButton('编辑档案');
  await closeDrawer();

  // 6) 非技师无档案：段落仍在，但不提供补录
  out.plainOpened = await openRow(4);
  out.plainHasProfileLabel = sectionTitles().indexOf('维修师档案（仅与维修师相关）') >= 0;
  out.plainHasCreateButton = !!findButton('补录档案');
  out.plainText = drawerText();

  publish(out);
}
main().catch((err) => {
  const pre = document.createElement('pre');
  pre.id = 'result';
  pre.textContent = btoa(JSON.stringify({ fatal: String((err && err.message) || err), errors: ERRORS }));
  document.body.appendChild(pre);
});
`;

async function runR3() {
  const outfile = resolve(OUT_DIR, 'bundle-r3.js')
  const source = [
    "import React from 'react';",
    "import { createRoot } from 'react-dom/client';",
    "import { MemoryRouter } from 'react-router-dom';",
    "import StaffManagement from './src/pages/StaffManagement';",
    R3_PRELUDE,
    R3_BODY,
  ].join('\n')
  await bundle(source, outfile)

  function pageFor(role) {
    const html = [
      '<!doctype html><html><body><div id="root"></div>',
      `<script>window.__ROLE=${JSON.stringify(role)};</script>`,
      `<script src="${outfile.split('/').pop()}"></script>`,
      '</body></html>',
    ].join('')
    const file = resolve(OUT_DIR, `r3-${role}.html`)
    writeFileSync(file, html)
    return file
  }

  const merchant = runChromiumSync(pageFor('merchant_admin'))
  const site = runChromiumSync(pageFor('site_admin'))

  if (process.env.VERIFY_DEBUG) {
    writeFileSync(resolve(OUT_DIR, 'measure-merchant.json'), JSON.stringify(merchant, null, 2))
    writeFileSync(resolve(OUT_DIR, 'measure-site.json'), JSON.stringify(site, null, 2))
  }

  const errors = [].concat(merchant.errors || [], site.errors || [])
  const createReqs = merchant.createPostReqs || []
  const createWithUserId = createReqs.some((r) => r.body && r.body.user_id === 'tech_empty')
  const legacyNoCreate = (merchant.createReqsAfterLegacy || 0) === 0 && !merchant.legacyHasCreateButton

  const sectionTitle = '维修师档案（仅与维修师相关）'
  const siteReqs = site.requests || []
  const siteNoProfileReqs = siteReqs.filter((r) => r.path && r.path.indexOf('/technician-profiles') === 0).length === 0

  const measurements = {
    DOM_ERRORS: errors.length,
    DOM_ROW_CLICK_OPEN: merchant.rowClickOpen ? 1 : 0,
    DOM_SECTIONS: merchant.sections || 0,
    DOM_PROFILE_SECTION_ALWAYS: (merchant.plainOpened && merchant.plainHasProfileLabel) ? 1 : 0,
    DOM_PROFILE_LABEL: merchant.profileLabel && (sectionTitle === '维修师档案（仅与维修师相关）') ? 1 : 0,
    DOM_LEGACY_DISPLAYED: merchant.legacyOpened && merchant.legacyDisplayed ? 1 : 0,
    DOM_LEGACY_NO_CREATE: legacyNoCreate ? 1 : 0,
    DOM_EDIT_SAVES_PUT: (merchant.putRequests || []).length > 0 ? 1 : 0,
    DOM_PHOTO_USES_FORM_DATA: (merchant.photoRequests || []).some((r) => r.isFormData === true) ? 1 : 0,
    DOM_CREATE_EMPTY_PROFILE_ENTRY: merchant.emptyHasCreateButton ? 1 : 0,
    DOM_CREATE_POST_USER_ID: createWithUserId ? 1 : 0,
    DOM_INACTIVE_READONLY: (merchant.inactiveOpened && !merchant.inactiveHasEditButton && String(merchant.inactiveText || '').indexOf('仅可查看') >= 0) ? 1 : 0,
    DOM_SITE_ADMIN_READONLY: (site.rowClickOpen && !site.hasEditButton && !site.legacyHasCreateButton && String(site.plainText || '').indexOf('无权查看') >= 0 && siteNoProfileReqs) ? 1 : 0,
  }

  process.stdout.write(`# r3 merchant requests=${(merchant.requests || []).length} site requests=${siteReqs.length} errors=${errors.slice(0, 3).join(' | ')}\n`)
  Object.entries(measurements).forEach(([name, value]) => emit(name, value))

  const expected = {
    DOM_ERRORS: 0,
    DOM_ROW_CLICK_OPEN: 1,
    DOM_SECTIONS: 4,
    DOM_PROFILE_SECTION_ALWAYS: 1,
    DOM_PROFILE_LABEL: 1,
    DOM_LEGACY_DISPLAYED: 1,
    DOM_LEGACY_NO_CREATE: 1,
    DOM_EDIT_SAVES_PUT: 1,
    DOM_PHOTO_USES_FORM_DATA: 1,
    DOM_CREATE_EMPTY_PROFILE_ENTRY: 1,
    DOM_CREATE_POST_USER_ID: 1,
    DOM_INACTIVE_READONLY: 1,
    DOM_SITE_ADMIN_READONLY: 1,
  }
  const bad = Object.entries(expected).filter(([name, want]) => measurements[name] !== want)
  if (bad.length > 0) {
    process.stderr.write(`DOM_ASSERT_FAILED: ${bad.map(([n, w]) => `${n} expected=${w} actual=${measurements[n]}`).join('; ')}\n`)
    process.exit(1)
  }
}

// ---------------------------------------------------------------------------
// R4：App 菜单与 /technician-profiles 路由（真实 App + 真实 BrowserRouter）
// ---------------------------------------------------------------------------
const R4_PRELUDE = `
const ERRORS = [];
window.addEventListener('error', (event) => ERRORS.push(String((event && event.message) || event)));
window.addEventListener('unhandledrejection', (event) => ERRORS.push(String((event && event.reason) || event)));

function b64url(obj) {
  const json = JSON.stringify(obj);
  const b64 = encode64(json).split('+').join('-').split('/').join('_').split('=').join('');
  return b64;
}
const exp = Math.floor(Date.now() / 1000) + 3600;
const mapping = { 'instrument:create': 0, 'instrument:read': 1, 'member:invite': 30 };
const sysPerm = (1 << 15);
const cusPerm = (1 << 0) | (1 << 1) | (1 << 30);
const token = b64url({ alg: 'HS256', typ: 'JWT' }) + '.' + b64url({
  sub: 'u-admin', name: '管理员', email: 'admin@example.com', role: 'ADMIN', exp: exp,
  sys_perm: sysPerm, cus_perm: cusPerm, perm_version: 1, fn_roles: [],
}) + '.sig';
localStorage.setItem('token', token);
localStorage.setItem('token_expiry', String((exp * 1000)));
localStorage.setItem('user_business_role', 'merchant_admin');
localStorage.setItem('user_sys_perm', String(sysPerm));
localStorage.setItem('user_cus_perm', String(cusPerm));
localStorage.setItem('permission_mapping', JSON.stringify(mapping));
localStorage.setItem('user_info', JSON.stringify({
  name: '管理员', email: 'admin@example.com', role: 'ADMIN', roles: [], businessRole: 'merchant_admin',
  sysPerm: sysPerm, cusPerm: cusPerm, sys_perm: sysPerm, cus_perm: cusPerm, isOwner: false,
}));

function jsonBody(payload) {
  return new Response(JSON.stringify(payload), { status: 200, headers: { 'Content-Type': 'application/json' } });
}
window.fetch = async function (url) {
  const target = String(url);
  let pathname = target;
  try { pathname = new URL(target, 'http://localhost').pathname; } catch (e) { /* keep raw */ }
  if (pathname === '/api/config') {
    return jsonBody({ code: 20000, message: 'success', data: { version: '1.0.2393' } });
  }
  if (pathname === '/api/config/permissions') {
    return jsonBody({ code: 20000, message: 'success', data: { cus_perm_mapping: mapping } });
  }
  if (pathname === '/api/users/me') {
    return jsonBody({ code: 20000, message: 'success', data: {
      business_role: 'merchant_admin', force_password_change: false, tenant_name: '测试商户', site_name: '',
    } });
  }
  if (pathname === '/api/staff/members') {
    const list = [{
      user_id: 'u1', username: 'u1', name: '张三', display_name: '张三', phone: '13800000001', email: 'z@example.com',
      status: 'active', role: 'repair_technician', merchant_role: 'repair_technician', identities: ['repair_technician'],
      sites: [], is_direct: true, has_iam: true, attribution_missing: false, position: '维修师傅',
    }];
    return jsonBody({ code: 20000, message: 'success', data: { list: list, total: 1, page: 1, page_size: 10 } });
  }
  if (pathname === '/api/sites/tree') {
    return jsonBody({ code: 20000, message: 'success', data: { list: [] } });
  }
  if (pathname.indexOf('/notifications') >= 0) {
    return jsonBody({ code: 20000, message: 'success', data: { count: 0, list: [] } });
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
`;

const R4_BODY = `
async function main() {
  const root = createRoot(document.getElementById('root'));
  root.render(React.createElement(App));
  await wait(3000);
  const bodyText = String(document.body.innerText || '');
  const menu = document.querySelector('.ant-menu');
  const menuText = menu ? String(menu.textContent || '') : '';
  publish({
    pathname: window.location.pathname,
    menuText: menuText,
    bodyText: bodyText.slice(0, 4000),
    hasStaffTable: !!document.querySelector('.ant-table'),
    errors: ERRORS,
  });
}
main().catch((err) => {
  const pre = document.createElement('pre');
  pre.id = 'result';
  pre.textContent = btoa(JSON.stringify({ fatal: String((err && err.message) || err), errors: ERRORS }));
  document.body.appendChild(pre);
});
`;

async function runR4() {
  const outfile = resolve(OUT_DIR, 'bundle-r4.js')
  const source = [
    "import React from 'react';",
    "import { createRoot } from 'react-dom/client';",
    "import App from './src/App';",
    R4_PRELUDE,
    R4_BODY,
  ].join('\n')
  await bundle(source, outfile)
  const bundleCode = readFileSync(outfile, 'utf8')

  const safeBundle = bundleCode.replace(/<\/script/g, '<\\/script')
  const html = `<!doctype html><html><body><div id="root"></div><script>${safeBundle}</script></body></html>`
  const server = http.createServer((req, res) => {
    const pathname = new URL(req.url, 'http://127.0.0.1').pathname
    if (pathname === '/bundle-r4.js') {
      res.writeHead(200, { 'Content-Type': 'application/javascript' })
      res.end(bundleCode)
      return
    }
    res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' })
    res.end(html)
  })
  await new Promise((resolveListen) => server.listen(0, '127.0.0.1', resolveListen))
  const port = server.address().port
  try {
    const staff = await runChromiumUrl(`http://127.0.0.1:${port}/staff`)
    const tech = await runChromiumUrl(`http://127.0.0.1:${port}/technician-profiles`)
    if (process.env.VERIFY_DEBUG) {
      writeFileSync(resolve(OUT_DIR, 'measure-staff.json'), JSON.stringify(staff, null, 2))
      writeFileSync(resolve(OUT_DIR, 'measure-tech.json'), JSON.stringify(tech, null, 2))
    }
    const errors = [].concat(staff.errors || [], tech.errors || [])
    const staffBody = String(staff.bodyText || '')
    const staffMenu = String(staff.menuText || '')
    const techBody = String(tech.bodyText || '')
    const measurements = {
      DOM_ERRORS: errors.length,
      DOM_MENU_NO_TECH_PROFILES: staffMenu.indexOf('维修师档案') < 0 && staffMenu.length > 0 ? 1 : 0,
      DOM_ROUTE_TECH_PROFILES_404: (techBody.indexOf('新增维修师') < 0 && techBody.indexOf('维修师档案') < 0) ? 1 : 0,
      DOM_STAFF_ROUTE_OK: (staffBody.indexOf('人员管理') >= 0 && staff.hasStaffTable === true) ? 1 : 0,
    }
    process.stdout.write(`# r4 staff path=${staff.pathname} menu_len=${staffMenu.length} tech path=${tech.pathname} errors=${errors.slice(0, 3).join(' | ')}\n`)
    Object.entries(measurements).forEach(([name, value]) => emit(name, value))
    const expected = {
      DOM_ERRORS: 0,
      DOM_MENU_NO_TECH_PROFILES: 1,
      DOM_ROUTE_TECH_PROFILES_404: 1,
      DOM_STAFF_ROUTE_OK: 1,
    }
    const bad = Object.entries(expected).filter(([name, want]) => measurements[name] !== want)
    if (bad.length > 0) {
      process.stderr.write(`DOM_ASSERT_FAILED: ${bad.map(([n, w]) => `${n} expected=${w} actual=${measurements[n]}`).join('; ')}\n`)
      process.exitCode = 1
    }
  } finally {
    server.close()
  }
}

async function main() {
  if (MODE === 'r3') await runR3()
  else if (MODE === 'r4') await runR4()
  else {
    console.error(`usage: node scripts/verify-2393.mjs <r3|r4>`)
    process.exit(2)
  }
}

main().catch((err) => {
  process.stderr.write(`DOM_HARNESS_ERROR: ${err && err.message ? err.message : err}\n`)
  process.exit(2)
})
