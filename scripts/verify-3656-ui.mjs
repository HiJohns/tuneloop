#!/usr/bin/env node
// #3656 Rev2 — 真实 DOM 渲染证据（PC 维修工单/服务单权限分流 + 消息中心维修通知跳转）。
// 用法：node scripts/verify-3656-ui.mjs <roles|notif>
// 输出：`UI3656_...=<0|1>` 行 + 详情 JSON（stderr）；exit 0 仅当所有断言成立。
// Chromium 缺失 → CHROMIUM_NOT_FOUND（exit 2，判 FAIL 不得 SKIP）。
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const MODE = process.argv[2];
if (MODE !== 'tech' && MODE !== 'roles' && MODE !== 'notif') {
  console.error('usage: node scripts/verify-3656-ui.mjs <roles|notif>');
  process.exit(2);
}

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PC = resolve(ROOT, 'frontend-pc');
const OUT_DIR = resolve(ROOT, `tmp/verify-3656/${MODE}`);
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
function activeTabLabel() {
  const el = document.querySelector('.ant-tabs-tab-active');
  return el ? (el.textContent || '').trim() : '';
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

// ===========================================================================
const ROLES_BODY = `
async function main() {
  const scenario = window.__SCENARIO || 'owner';
  const REPAIR_ID = '6016c22e-97e5-4e29-86ef-0ab32c84ac0e';
  const mapping = { 'instrument:read': 0, 'repair:read': 1, 'instrument:price_config': 2, 'instrument:maintain': 3 };
  let userInfo = { role: 'owner', businessRole: 'merchant_admin', roles: ['merchant_admin'] };
  let cusPerm = (1 << 1) | (1 << 2);
  let businessRole = 'merchant_admin';
  let entry = '/repair/requests';
  if (scenario === 'owner_error') {
    userInfo = { role: 'owner', businessRole: 'merchant_admin', roles: ['merchant_admin'] };
  } else if (scenario === 'tech' || scenario === 'tech_query') {
    userInfo = { role: 'staff', businessRole: 'site_member', roles: ['repair_technician'] };
    cusPerm = 1 << 0;
    businessRole = 'site_member';
    if (scenario === 'tech_query') entry = '/repair/requests?tab=service&order_id=' + REPAIR_ID;
  } else if (scenario === 'site_member') {
    userInfo = { role: 'staff', businessRole: 'site_member', roles: ['site_member'] };
    cusPerm = 1 << 0;
    businessRole = 'site_member';
  } else if (scenario === 'site_admin' || scenario === 'merchant_staff') {
    const role = scenario === 'site_admin' ? 'site_admin' : 'merchant_staff';
    userInfo = { role: scenario === 'site_admin' ? 'admin' : 'staff', businessRole: role, roles: [role] };
    cusPerm = 1 << 0;
    businessRole = role;
  } else if (scenario === 'combined163') {
    userInfo = { role: 'staff', businessRole: 'site_admin', roles: ['site_member', 'repair_technician', 'site_admin'] };
    cusPerm = 1 << 0;
    businessRole = 'site_admin';
  } else if (scenario === 'customer') {
    userInfo = { role: 'USER', businessRole: 'customer', roles: [] };
    cusPerm = 0;
    businessRole = 'customer';
  }
  setTestStorage({ mapping, userInfo, sysPerm: 0, cusPerm, businessRole });

  const warrantyRow = {
    id: 'w1', created_at: '2026-12-19T01:00:00Z', sn: 'W001', status: 'pending_ship',
    site_id: 's1', site_name: '网点A', quote_amount: 12000, user_instrument_id: 'u1',
  };
  const serviceRow = {
    id: REPAIR_ID, repair_code: 'S001', status: 'pending_quote', description: '维修服务 4A4100',
    customer_name: '顾客甲', customer_phone: '13800000001', technician_name: '测试维修师',
    quote_total_cents: 9500, paid_cents: 0, shortfall_cents: 0,
    created_at: '2026-12-19T01:00:00Z', updated_at: '2026-12-19T01:05:00Z',
  };
  const detail = {
    repair: { id: REPAIR_ID, repair_code: 'S001', status: 'pending_quote', description: '维修服务 4A4100' },
    logistics_fees: [],
    timeline: [],
    payments: { made_cents: 0, pending_shortfall_cents: 0, refund_cents: 0 },
  };
  await installFetch(async (url, method) => {
    if (url.includes('/api/merchant/repair-requests')) {
      if (scenario === 'owner_error') {
        return [403, { code: 40300, message: 'insufficient permissions' }];
      }
      return [200, { code: 20000, data: { list: [warrantyRow], total: 1 } }];
    }
    if (url.includes('/api/admin/repair-services')) {
      return [200, { code: 20000, data: { list: [serviceRow], total: 1 } }];
    }
    if (url.includes('/api/user/repair-services/')) {
      return [200, { code: 20000, data: detail }];
    }
    if (url.includes('/api/repair-services')) {
      return [403, { code: 40305, message: '当前账号无权执行此操作' }];
    }
    return [200, { code: 20000, data: {} }];
  });

  const root = createRoot(document.getElementById('root'));
  root.render(
    React.createElement(
      MemoryRouter,
      { initialEntries: [entry] },
      React.createElement(MerchantRepairList),
    ),
  );
  await wait(1400);

  const labels = tabLabels();
  const active = activeTabLabel();
  let body = document.body.innerText || '';
  const merchantCalls = CALLS.filter((c) => c.url.includes('/api/merchant/repair-requests')).map((c) => c.url);
  const adminCalls = CALLS.filter((c) => c.url.includes('/api/admin/repair-services')).map((c) => c.url);
  let serviceLoads = 0;
  let techWorkRow = 0;
  let detailOpens = 0;
  let queryModalOpens = 0;

  if (scenario === 'owner' || scenario === 'site_member' || scenario === 'site_admin'
      || scenario === 'merchant_staff' || scenario === 'combined163') {
    if (labels.some((l) => l.includes('服务单'))) {
      clickTab('服务单');
      await wait(1400);
      const after = document.body.innerText || '';
      const adminAfter = CALLS.filter((c) => c.url.includes('/api/admin/repair-services')).length;
      if (adminAfter > 0 && after.includes('S001')) serviceLoads = 1;
    }
  }

  if (scenario === 'tech') {
    const serviceVisible = body.includes('S001') ? 1 : 0;
    const detailLink = Array.from(document.querySelectorAll('a')).find((a) => (a.textContent || '').trim() === '详情');
    if (detailLink) {
      detailLink.click();
      await wait(1200);
    }
    const modalText = anyModalText();
    detailOpens = (modalText.includes('S001') && modalText.includes('4A4100')) ? 1 : 0;
    clickTab('维修工单');
    await wait(1400);
    const workBody = document.body.innerText || '';
    const merchantAfter = CALLS.filter((c) => c.url.includes('/api/merchant/repair-requests')).length;
    techWorkRow = (merchantAfter > 0 && workBody.includes('W001')) ? 1 : 0;
    publish({
      scenario,
      labels,
      active,
      serviceVisible,
      serviceCalls: adminCalls,
      adminCallsCount: adminCalls.length,
      merchantCalls,
      techWorkRow,
      detailOpens,
      errors: ERRORS,
    });
    return;
  }

  if (scenario === 'tech_query') {
    const modalText = anyModalText();
    queryModalOpens = (modalText.includes('S001') && modalText.includes('4A4100')) ? 1 : 0;
    publish({
      scenario,
      labels,
      active,
      queryModalOpens,
      serviceCalls: adminCalls,
      errors: ERRORS,
    });
    return;
  }

  publish({
    scenario,
    labels,
    active,
    bodyText: body.slice(0, 1600),
    merchantCalls,
    adminCalls,
    warrantyVisible: body.includes('W001'),
    serviceLoads,
    errors: ERRORS,
  });
}
main();
`;

// ===========================================================================
const NOTIF_BODY = `
async function main() {
  const scenario = window.__SCENARIO || 'notif_repair';
  const REPAIR_ID = '6016c22e-97e5-4e29-86ef-0ab32c84ac0e';
  const mapping = { 'instrument:read': 0, 'repair:read': 1, 'instrument:price_config': 2, 'instrument:maintain': 3 };
  setTestStorage({
    mapping,
    userInfo: { roles: ['repair_technician'], businessRole: 'site_member', role: 'staff' },
    sysPerm: 0,
    cusPerm: 1 << 0,
    businessRole: 'site_member',
  });

  let item;
  if (scenario === 'notif_missing') {
    item = { id: 'n1', title: '有新维修单待报价', content: '顾客提交了维修服务单（4A4100），请及时报价。', ref_id: '', ref_type: 'repair_service', action_type: 'repair_svc_quote', status: 'unread' };
  } else if (scenario === 'notif_invite') {
    item = { id: 'n1', title: '邀请管理有新申请', content: '请审批', ref_id: '', ref_type: 'invite', action_type: 'invite_manage', status: 'unread' };
  } else {
    item = { id: 'n1', title: '有新维修单待报价', content: '顾客提交了维修服务单（4A4100），请及时报价。', ref_id: REPAIR_ID, ref_type: 'repair_service', action_type: 'repair_svc_quote', status: 'unread' };
  }
  await installFetch(async (url, method) => {
    if (url.includes('/api/notifications/unread-count')) {
      return [200, { code: 20000, data: { count: 1 } }];
    }
    if (url.includes('/api/notifications/n1/read') && method === 'POST') {
      return [200, { code: 20000, data: {} }];
    }
    if (url.includes('/api/notifications') && method === 'GET') {
      return [200, { code: 20000, data: { list: [item], total: 1 } }];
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
  await wait(600);
  const locBefore = (document.getElementById('loc') || {}).textContent || '';
  const bell = document.querySelector('button[aria-label="消息中心"]');
  if (bell) bell.click();
  await wait(1000);
  const listItem = Array.from(document.querySelectorAll('.ant-popover li, .ant-popover .ant-list-item'))
    .find((el) => (el.textContent || '').includes(item.title));
  if (listItem) listItem.click();
  await wait(1200);
  const locAfter = (document.getElementById('loc') || {}).textContent || '';
  const readPosts = CALLS.filter((c) => c.method === 'POST' && c.url.includes('/api/notifications/n1/read')).length;

  publish({
    scenario,
    locBefore,
    locAfter,
    readPosts,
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

function emit(map) {
  for (const [key, value] of Object.entries(map)) {
    console.log(`${key}=${value}`);
  }
}

async function main() {
  rmSync(OUT_DIR, { recursive: true, force: true });
  mkdirSync(OUT_DIR, { recursive: true });
  const bundleFile = resolve(OUT_DIR, 'bundle.js');

  if (MODE === 'roles' || MODE === 'tech') {
    await bundle(entrySource([
      "import { MemoryRouter } from 'react-router-dom';",
      "import MerchantRepairList from './src/pages/admin/repair/MerchantRepairList.jsx';",
    ], ROLES_BODY), bundleFile);
    const scenarios = ['owner', 'owner_error', 'site_member', 'site_admin', 'merchant_staff', 'combined163', 'customer', 'tech', 'tech_query'];
    const r = {};
    for (const s of scenarios) {
      r[s] = runChromium(writePage(s, './bundle.js', s));
    }
    const labelsOf = (x) => x.labels || [];
    const bothTabs = (x) => labelsOf(x).some((l) => l.includes('维修工单')) && labelsOf(x).some((l) => l.includes('服务单'));
    const ownerBoth = bothTabs(r.owner) ? 1 : 0;
    const ownerDefaultWarranty = ((r.owner.active || '').includes('维修工单') && r.owner.warrantyVisible && r.owner.merchantCalls.length > 0) ? 1 : 0;
    const warrantyRowVisible = r.owner.warrantyVisible ? 1 : 0;
    const serviceLoads = r.owner.serviceLoads ? 1 : 0;
    const errBody = r.owner_error.bodyText || '';
    const warrantyErrorVisible = (!errBody.includes('暂无数据') && errBody.includes('权限')) ? 1 : 0;
    const techBoth = bothTabs(r.tech) ? 1 : 0;
    const techDefaultService = (r.tech.active || '').includes('服务单') ? 1 : 0;
    const techWorkRow = r.tech.techWorkRow ? 1 : 0;
    const techServiceRow = r.tech.serviceVisible ? 1 : 0;
    const techNoRange = (r.tech.serviceCalls || []).some((u) => !u.includes('start=') && !u.includes('end=')) ? 1 : 0;
    const siteMemberBoth = bothTabs(r.site_member) ? 1 : 0;
    const staffBoth = (bothTabs(r.site_admin) && bothTabs(r.merchant_staff) && bothTabs(r.combined163)) ? 1 : 0;
    const custLabels = labelsOf(r.customer);
    const custBody = r.customer.bodyText || '';
    const customerNoTabs = (custLabels.length === 0
      && custBody.includes('当前账号暂无维修列表查看权限')
      && r.customer.merchantCalls.length === 0
      && r.customer.adminCalls.length === 0) ? 1 : 0;
    const detailOpens = r.tech.detailOpens ? 1 : 0;
    const queryOrderOpens = r.tech_query.queryModalOpens ? 1 : 0;
    const allErrors = Object.values(r).every((x) => (x.errors || []).length === 0);
    const noErrors = allErrors ? 1 : 0;
    const ok = ownerBoth && ownerDefaultWarranty && warrantyRowVisible && serviceLoads && warrantyErrorVisible
      && techBoth && techDefaultService && techWorkRow && techServiceRow && techNoRange
      && siteMemberBoth && staffBoth && customerNoTabs && detailOpens && queryOrderOpens && noErrors;
    emit({
      UI3656_OWNER_BOTH_TABS: ownerBoth,
      UI3656_OWNER_DEFAULT_WARRANTY: ownerDefaultWarranty,
      UI3656_WARRANTY_ROW_VISIBLE: warrantyRowVisible,
      UI3656_SERVICE_LOADS: serviceLoads,
      UI3656_WARRANTY_ERROR_VISIBLE: warrantyErrorVisible,
      UI3656_TECH_BOTH_TABS: techBoth,
      UI3656_TECH_DEFAULT_SERVICE: techDefaultService,
      UI3656_TECH_WORK_ROW_VISIBLE: techWorkRow,
      UI3656_TECH_SERVICE_ROW_VISIBLE: techServiceRow,
      UI3656_SITE_MEMBER_BOTH_TABS: siteMemberBoth,
      UI3656_STAFF_BOTH_TABS: staffBoth,
      UI3656_CUSTOMER_NO_TABS: customerNoTabs,
      UI3656_DETAIL_OPENS: detailOpens,
      UI3656_QUERY_ORDER_OPENS: queryOrderOpens,
      UI3656_NO_JS_ERRORS: noErrors,
    });
    console.error(JSON.stringify(r, null, 2));
    process.exit(ok ? 0 : 1);
  }

  await bundle(entrySource([
    "import { MemoryRouter, useLocation } from 'react-router-dom';",
    "import NotificationCenter from './src/components/NotificationCenter.jsx';",
  ], NOTIF_BODY), bundleFile);
  const repair = runChromium(writePage('notif_repair', './bundle.js', 'notif_repair'));
  const missing = runChromium(writePage('notif_missing', './bundle.js', 'notif_missing'));
  const invite = runChromium(writePage('notif_invite', './bundle.js', 'notif_invite'));
  const REPAIR_ID = '6016c22e-97e5-4e29-86ef-0ab32c84ac0e';
  const navigated = repair.locAfter !== repair.locBefore;
  const pathOk = (repair.locAfter || '').startsWith('/repair/requests');
  const queryOk = pathOk && (repair.locAfter || '').includes('tab=service') && (repair.locAfter || '').includes(`order_id=${REPAIR_ID}`);
  const readOk = repair.readPosts >= 1;
  const missingOk = (missing.locAfter || '') === '/repair/requests?tab=service';
  const inviteOk = (invite.locAfter || '') === '/staff/invites';
  const noErrors = [repair, missing, invite].every((x) => (x.errors || []).length === 0);
  const ok = queryOk && readOk && missingOk && inviteOk && noErrors && navigated;
  emit({
    UI3656_NOTIF_NAVIGATE: pathOk && navigated ? 1 : 0,
    UI3656_NOTIF_ORDER_QUERY: queryOk ? 1 : 0,
    UI3656_NOTIF_READ_POST: readOk ? 1 : 0,
    UI3656_NOTIF_MISSING_ID_BASE: missingOk ? 1 : 0,
    UI3656_NOTIF_INVITE_STILL: inviteOk ? 1 : 0,
  });
  console.error(JSON.stringify({ repair, missing, invite }, null, 2));
  process.exit(ok ? 0 : 1);
}

main().catch((err) => {
  console.error(err && err.stack ? err.stack : String(err));
  process.exit(2);
});
