#!/usr/bin/env node
// #3656 Rev3 — 真实 DOM 渲染证据（PC 维修管理角色矩阵 + 消息中心维修通知跳转）。
// 用法：node scripts/verify-3656-ui.mjs <roles|notif>
// 输出：`UI3656_...=<0|1>` 行 + 详情 JSON（stderr）；exit 0 仅当所有断言成立。
// Chromium 缺失 → CHROMIUM_NOT_FOUND（exit 2，判 FAIL 不得 SKIP）。
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const MODE = process.argv[2];
if (MODE !== 'roles' && MODE !== 'notif') {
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
function activePane() {
  return document.querySelector('.ant-tabs-tabpane-active') || document;
}
function scopeLabels() {
  return Array.from(activePane().querySelectorAll('.ant-radio-group .ant-radio-button-wrapper'))
    .map((el) => (el.textContent || '').trim());
}
function checkedScopeLabels() {
  return Array.from(activePane().querySelectorAll('.ant-radio-button-wrapper-checked'))
    .map((el) => (el.textContent || '').trim());
}
function clickScope(label) {
  const el = Array.from(activePane().querySelectorAll('.ant-radio-group .ant-radio-button-wrapper'))
    .find((node) => (node.textContent || '').trim() === label);
  if (el) el.click();
}
function placeholderTexts() {
  return Array.from(activePane().querySelectorAll('.ant-select-selection-placeholder'))
    .map((el) => (el.textContent || '').trim());
}
async function trySelectRange() {
  const input = activePane().querySelector('.ant-picker-range input') || document.querySelector('.ant-picker-range input');
  if (!input) return { tagShown: false, removedOk: false };
  input.dispatchEvent(new MouseEvent('mousedown', { bubbles: true }));
  input.click();
  input.focus();
  await wait(600);
  const visibleDropdown = () => {
    const all = Array.from(document.querySelectorAll('.ant-picker-dropdown'));
    return all.find((el) => !el.classList.contains('ant-picker-dropdown-hidden')
      && getComputedStyle(el).display !== 'none') || all[0] || null;
  };
  const dd = visibleDropdown();
  const preset = dd ? Array.from(dd.querySelectorAll('button, a, li, div'))
    .find((el) => (el.textContent || '').trim() === '最近7天') : null;
  if (preset) {
    preset.click();
    await wait(900);
  }
  const ddAfterPreset = visibleDropdown();
  const d19 = preset ? null : (dd ? dd.querySelector('td[title="2026-12-19"]') : null);
  const d20 = dd ? dd.querySelector('td[title="2026-12-20"]') : null;
  window.__RANGE_DEBUG = {
    presetClicked: !!preset,
    dropdownCount: document.querySelectorAll('.ant-picker-dropdown').length,
    dropdownClasses: Array.from(document.querySelectorAll('.ant-picker-dropdown')).map((el) => el.className),
    panelCount: dd ? dd.querySelectorAll('.ant-picker-panel').length : 0,
    hasDropdown: !!dd || !!ddAfterPreset,
    tdTitles: dd ? Array.from(dd.querySelectorAll('td[title]')).slice(0, 8).map((el) => el.getAttribute('title')) : [],
    has19: !!d19, has20: !!d20,
    buttons: dd ? Array.from(dd.querySelectorAll('button')).map((b) => (b.textContent || '').trim()) : [],
  };
  if (d19 && d20) {
    d19.dispatchEvent(new MouseEvent('mousedown', { bubbles: true }));
    d19.click();
    await wait(500);
    window.__RANGE_DEBUG.inputsAfterFirst = Array.from(document.querySelectorAll('.ant-picker-range input')).map((i) => i.value);
    const inputsNow = Array.from(document.querySelectorAll('.ant-picker-range input'));
    if (inputsNow[1]) {
      inputsNow[1].dispatchEvent(new MouseEvent('mousedown', { bubbles: true }));
      inputsNow[1].click();
      inputsNow[1].focus();
      await wait(300);
    }
    const dd2 = visibleDropdown();
    const d20Fresh = dd2 ? dd2.querySelector('td[title="2026-12-20"]') : null;
    if (d20Fresh) {
      d20Fresh.dispatchEvent(new MouseEvent('mousedown', { bubbles: true }));
      d20Fresh.click();
    }
    await wait(500);
    window.__RANGE_DEBUG.inputsAfterCells = Array.from(document.querySelectorAll('.ant-picker-range input')).map((i) => i.value);
  } else {
    const cells = Array.from(document.querySelectorAll('.ant-picker-dropdown .ant-picker-cell-in-view'));
    if (cells.length >= 2) {
      cells[0].click();
      await wait(300);
      const cells2 = Array.from(document.querySelectorAll('.ant-picker-dropdown .ant-picker-cell-in-view'));
      cells2[cells2.length - 1].click();
      await wait(400);
    }
  }
  const okBtn = Array.from(document.querySelectorAll('.ant-picker-dropdown button'))
    .find((b) => /^(ok|确\s*定|确定)$/i.test((b.textContent || '').trim()));
  if (okBtn) okBtn.click();
  await wait(900);
  let tag = document.querySelector('[data-testid="repair-time-range-tag"]');
  if (!tag) {
    const inputs = Array.from(document.querySelectorAll('.ant-picker-range input'));
    if (inputs.length >= 2) {
      const setter = Object.getOwnPropertyDescriptor(window.HTMLInputElement.prototype, 'value').set;
      setter.call(inputs[0], '2026-12-19 00:00');
      inputs[0].dispatchEvent(new Event('input', { bubbles: true }));
      inputs[0].dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true }));
      await wait(300);
      setter.call(inputs[1], '2026-12-20 00:00');
      inputs[1].dispatchEvent(new Event('input', { bubbles: true }));
      inputs[1].dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true }));
      await wait(700);
      tag = document.querySelector('[data-testid="repair-time-range-tag"]');
    }
  }
  if (!tag) {
    window.__RANGE_DEBUG = Object.assign(window.__RANGE_DEBUG || {}, {
      tagFound: false,
      inputsAfter: Array.from(document.querySelectorAll('.ant-picker-range input')).map((i) => i.value),
      dropdownStill: !!document.querySelector('.ant-picker-dropdown'),
      buttonsAfter: Array.from(document.querySelectorAll('.ant-picker-dropdown button')).map((b) => (b.textContent || '').trim()),
    });
    return { tagShown: false, removedOk: false };
  }
  const tagText = (tag.textContent || '').trim();
  const beforeCount = CALLS.filter((c) => c.url.includes('/api/admin/repair-services')).length;
  const close = tag.querySelector('.ant-tag-close-icon') || tag.querySelector('.anticon-close');
  if (close) close.click();
  await wait(800);
  const tagStill = !!document.querySelector('[data-testid="repair-time-range-tag"]');
  const adminCalls = CALLS.filter((c) => c.url.includes('/api/admin/repair-services'));
  const lastAdmin = adminCalls[adminCalls.length - 1];
  const removedOk = !tagStill && adminCalls.length > beforeCount && lastAdmin
    && !lastAdmin.url.includes('start=') && !lastAdmin.url.includes('end=');
  window.__RANGE_DEBUG.inputs = Array.from(document.querySelectorAll('.ant-picker-range input')).map((i) => i.value);
  window.__RANGE_DEBUG.tagFound = true;
  return { tagShown: true, tagText, removedOk: !!removedOk };
}
`;

// ===========================================================================
const ROLES_BODY = `
async function main() {
  const scenario = window.__SCENARIO || 'merchant';
  const REPAIR_ID = '6016c22e-97e5-4e29-86ef-0ab32c84ac0e';
  const mapping = { 'instrument:read': 0, 'repair:read': 1, 'instrument:price_config': 2, 'instrument:maintain': 3 };
  const emptyAccess = {
    context: 'none', roles: [], tabs: [], default_tab: '',
    work_scopes: [], default_work_scope: '', service_scopes: [], default_service_scope: '', can_claim: false,
  };
  const merchantAccess = {
    context: 'merchant', roles: ['merchant_staff'], tabs: ['service', 'warranty'], default_tab: 'service',
    work_scopes: ['all', 'unassigned'], default_work_scope: 'all',
    service_scopes: ['all'], default_service_scope: 'all', can_claim: false,
  };
  const techAccess = {
    context: 'merchant', roles: ['repair_technician'], tabs: ['service', 'warranty'], default_tab: 'service',
    work_scopes: ['mine', 'unassigned'], default_work_scope: 'mine',
    service_scopes: ['mine'], default_service_scope: 'mine', can_claim: true,
  };
  const combinedAccess = {
    context: 'merchant', roles: ['merchant_admin', 'repair_technician'], tabs: ['service', 'warranty'], default_tab: 'service',
    work_scopes: ['all', 'mine', 'unassigned'], default_work_scope: 'all',
    service_scopes: ['all', 'mine'], default_service_scope: 'all', can_claim: true,
  };
  const siteAccess = {
    context: 'site', roles: ['site_member'], tabs: ['warranty'], default_tab: 'warranty',
    work_scopes: ['all', 'mine'], default_work_scope: 'all',
    service_scopes: [], default_service_scope: '', can_claim: false,
  };
  const configs = {
    merchant: { access: merchantAccess, roles: ['merchant_staff'], businessRole: 'merchant_staff', userRole: 'staff', entry: '/repair/requests' },
    merchant_error: { access: merchantAccess, roles: ['merchant_staff'], businessRole: 'merchant_staff', userRole: 'staff', entry: '/repair/requests' },
    tech: { access: techAccess, roles: ['repair_technician'], businessRole: 'site_member', userRole: 'staff', entry: '/repair/requests' },
    tech_query: { access: techAccess, roles: ['repair_technician'], businessRole: 'site_member', userRole: 'staff', entry: '/repair/requests?tab=service&order_id=' + REPAIR_ID },
    combined: { access: combinedAccess, roles: ['merchant_admin', 'repair_technician'], businessRole: 'merchant_admin', userRole: 'staff', entry: '/repair/requests' },
    site: { access: siteAccess, roles: ['site_member'], businessRole: 'site_member', userRole: 'staff', entry: '/repair/requests' },
    customer: { access: emptyAccess, roles: [], businessRole: 'customer', userRole: 'USER', entry: '/repair/requests' },
    platform: { access: emptyAccess, roles: ['namespace_admin'], businessRole: 'system_admin', userRole: 'NAMESPACE_ADMIN', entry: '/repair/requests' },
  };
  const cfg = configs[scenario] || configs.merchant;
  setTestStorage({ mapping, userInfo: { role: cfg.userRole, businessRole: cfg.businessRole, roles: cfg.roles }, sysPerm: 0, cusPerm: 0, businessRole: cfg.businessRole });

  const warrantyRows = [
    { id: 'W001', created_at: '2026-12-19T01:00:00Z', sn: 'W001', status: 'pending_ship', site_id: 's1', site_name: '网点A', quote_amount: 12000, user_instrument_id: 'u1', worker_id: 'tech-other' },
    { id: 'W-CLAIM', created_at: '2026-12-19T02:00:00Z', sn: 'W-CLAIM', status: 'pending_assessment', site_id: 's1', site_name: '网点A', quote_amount: 0, user_instrument_id: 'u2', worker_id: null },
    { id: 'W-TAKEN', created_at: '2026-12-19T03:00:00Z', sn: 'W-TAKEN', status: 'pending_assessment', site_id: 's1', site_name: '网点A', quote_amount: 0, user_instrument_id: 'u3', worker_id: null },
  ];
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
    if (url.includes('/api/site-members/me')) {
      return [200, { code: 20000, data: { roles: cfg.roles, sites: [], repair_access: cfg.access } }];
    }
    if (url.includes('/api/merchant/repair-requests')) {
      if (scenario === 'merchant_error') {
        return [403, { code: 40300, message: '当前账号无权查看该范围的维修工单' }];
      }
      return [200, { code: 20000, data: { list: warrantyRows, total: 60 } }];
    }
    if (url.includes('/api/admin/repair-services')) {
      return [200, { code: 20000, data: { list: [serviceRow], total: 60 } }];
    }
    if (url.includes('/api/user/repair-services/')) {
      return [200, { code: 20000, data: detail }];
    }
    if (url.includes('/claim') && method === 'POST') {
      if (url.includes('W-TAKEN')) {
        return [409, { code: 40900, message: '工单已被其他维修师认领' }];
      }
      return [200, { code: 20000, data: { id: 'W-CLAIM', worker_id: 'tech-1', status: 'pending_assessment' } }];
    }
    return [200, { code: 20000, data: { list: [], total: 0 } }];
  });

  const root = createRoot(document.getElementById('root'));
  root.render(
    React.createElement(
      MemoryRouter,
      { initialEntries: [cfg.entry] },
      React.createElement(MerchantRepairList),
    ),
  );
  await wait(1500);

  const result = {
    scenario,
    labels: tabLabels(),
    active: activeTabLabel(),
    bodyText: (document.body.innerText || '').slice(0, 3000),
    errors: ERRORS,
  };
  const adminCalls = () => CALLS.filter((c) => c.url.includes('/api/admin/repair-services'));
  const merchantCalls = () => CALLS.filter((c) => c.url.includes('/api/merchant/repair-requests'));
  result.adminCalls = adminCalls().map((c) => c.url);
  result.merchantCalls = merchantCalls().map((c) => c.url);

  if (scenario === 'merchant') {
    result.defaultService = result.active.includes('服务单') && (document.body.innerText || '').includes('S001')
      && result.adminCalls.some((u) => u.includes('scope=all') && u.includes('page_size=25'));
    result.placeholders = placeholderTexts();
    const sizeSelect = activePane().querySelector('.ant-pagination-options .ant-select-selector')
      || document.querySelector('.ant-pagination-options .ant-select-selector');
    let sizeOptions = [];
    if (sizeSelect) {
      sizeSelect.dispatchEvent(new MouseEvent('mousedown', { bubbles: true }));
      sizeSelect.click();
      await wait(500);
      sizeOptions = Array.from(document.querySelectorAll('.ant-select-item-option-content'))
        .map((el) => (el.textContent || '').trim());
    }
    result.sizeOptions = sizeOptions;
    result.paginationHtml = (document.querySelector('.ant-pagination') || {}).outerHTML || '';
    const rangeRes = await trySelectRange();
    result.rangeTagShown = rangeRes.tagShown;
    result.rangeTagText = rangeRes.tagText || '';
    result.rangeRemovedOk = rangeRes.removedOk;
    result.rangeDebug = window.__RANGE_DEBUG || null;
    result.rangeBody = (document.body.innerText || '').slice(-1200);
    clickTab('维修工单');
    await wait(1300);
    result.workButtons = scopeLabels();
    result.workBody = (document.body.innerText || '').slice(0, 2000);
    clickScope('未分配');
    await wait(1000);
    result.checkedAfter = checkedScopeLabels();
    const lastMerchant = merchantCalls().slice(-1)[0];
    result.lastMerchantUrl = lastMerchant ? lastMerchant.url : '';
    result.scopeSingle = result.checkedAfter.length === 1 && result.checkedAfter[0] === '未分配'
      && result.lastMerchantUrl.includes('scope=unassigned');
  } else if (scenario === 'merchant_error') {
    clickTab('维修工单');
    await wait(1300);
    const alertEls = Array.from(document.querySelectorAll('.ant-alert-error')).map((el) => (el.innerText || '').trim());
    result.alertTexts = alertEls;
    result.bodyText = (document.body.innerText || '').slice(0, 2000);
    result.scopeForbiddenAlert = alertEls.some((t) => t.includes('当前账号无权查看该范围的维修工单'))
      && !(document.body.innerText || '').includes('暂无数据');
  } else if (scenario === 'tech') {
    result.defaultServiceMine = result.active.includes('服务单')
      && checkedScopeLabels().includes('我的')
      && result.adminCalls.some((u) => u.includes('scope=mine'))
      && (document.body.innerText || '').includes('S001');
    result.serviceButtons = scopeLabels();
    clickTab('维修工单');
    await wait(1300);
    result.workButtons = scopeLabels();
    const claimBtnA = rowByText('W-CLAIM') ? rowByText('W-CLAIM').querySelector('button') : null;
    if (claimBtnA) claimBtnA.click();
    await wait(700);
    const claimSuccessText = document.body.innerText || '';
    const claimBtnB = rowByText('W-TAKEN') ? rowByText('W-TAKEN').querySelector('button') : null;
    if (claimBtnB) claimBtnB.click();
    await wait(700);
    const claimErrorText = document.body.innerText || '';
    const claimCalls = CALLS.filter((c) => c.method === 'POST' && c.url.includes('/claim'));
    result.claimCalls = claimCalls.map((c) => c.url);
    result.claimSuccess = claimCalls.some((c) => c.url.includes('W-CLAIM'))
      && claimSuccessText.includes('认领成功');
    result.claimError = claimCalls.some((c) => c.url.includes('W-TAKEN'))
      && (claimErrorText.includes('工单已被其他维修师认领') || claimErrorText.includes('当前状态不允许') || claimErrorText.includes('数据冲突'));
  } else if (scenario === 'combined') {
    result.defaultService = result.active.includes('服务单') && result.adminCalls.some((u) => u.includes('scope=all'));
    result.serviceButtons = scopeLabels();
    clickTab('维修工单');
    await wait(1200);
    result.workButtons = scopeLabels();
  } else if (scenario === 'site') {
    result.siteOnlyWork = result.labels.length > 0 && !result.labels.some((l) => l.includes('服务单')) && result.labels.some((l) => l.includes('维修工单'));
    result.siteWorkButtons = scopeLabels();
    result.siteWorkRow = (document.body.innerText || '').includes('W001');
    result.siteNoServiceCall = result.adminCalls.length === 0;
  } else if (scenario === 'tech_query') {
    const modalText = anyModalText();
    result.deeplinkOpens = result.active.includes('服务单') && modalText.includes('维修编码')
      && modalText.includes('S001') && modalText.includes('4A4100');
  } else if (scenario === 'customer' || scenario === 'platform') {
    result.noAccess = result.labels.length === 0
      && (document.body.innerText || '').includes('当前账号暂无维修列表查看权限')
      && result.adminCalls.length === 0 && result.merchantCalls.length === 0;
  }

  publish(result);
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

const arrEq = (a, b) => Array.isArray(a) && Array.isArray(b) && a.length === b.length && a.every((v, i) => v === b[i]);

async function main() {
  rmSync(OUT_DIR, { recursive: true, force: true });
  mkdirSync(OUT_DIR, { recursive: true });
  const bundleFile = resolve(OUT_DIR, 'bundle.js');

  if (MODE === 'roles') {
    await bundle(entrySource([
      "import { MemoryRouter } from 'react-router-dom';",
      "import MerchantRepairList from './src/pages/admin/repair/MerchantRepairList.jsx';",
    ], ROLES_BODY), bundleFile);
    const scenarios = ['merchant', 'merchant_error', 'tech', 'tech_query', 'combined', 'site', 'customer', 'platform'];
    const r = {};
    for (const s of scenarios) {
      r[s] = runChromium(writePage(s, './bundle.js', s));
    }
    const merchantDefaultService = r.merchant.defaultService ? 1 : 0;
    const merchantWorkButtons = arrEq(r.merchant.workButtons, ['全部', '未分配']) ? 1 : 0;
    const techDefaultServiceMine = r.tech.defaultServiceMine ? 1 : 0;
    const techWorkButtons = arrEq(r.tech.workButtons, ['我的', '未分配']) ? 1 : 0;
    const combinedButtons = arrEq(r.combined.serviceButtons, ['全部', '我的'])
      && arrEq(r.combined.workButtons, ['全部', '我的', '未分配']) ? 1 : 0;
    const siteOnlyWork = r.site.siteOnlyWork && r.site.siteWorkRow ? 1 : 0;
    const siteWorkButtons = arrEq(r.site.siteWorkButtons, ['全部', '我的']) ? 1 : 0;
    const serviceNoUnassigned = !r.tech.serviceButtons.includes('未分配')
      && !r.combined.serviceButtons.includes('未分配')
      && !(r.merchant.serviceButtons || []).includes('未分配') ? 1 : 0;
    const scopeSingleSelect = r.merchant.scopeSingle ? 1 : 0;
    const sizeOpts = r.merchant.sizeOptions || [];
    const has25 = sizeOpts.some((t) => /(^|\D)25(\D|$)/.test(t));
    const has50 = sizeOpts.some((t) => /(^|\D)50(\D|$)/.test(t));
    const pageSize2550 = has25 && has50
      && r.merchant.adminCalls.some((u) => u.includes('page_size=25'))
      && r.tech.adminCalls.some((u) => u.includes('page_size=25')) ? 1 : 0;
    const timeRangeTagRemovable = r.merchant.rangeTagShown && r.merchant.rangeRemovedOk ? 1 : 0;
    const statusPlaceholder = (r.merchant.placeholders || []).some((t) => t === '全部状态') ? 1 : 0;
    const noDuplicateTitle = ['merchant', 'tech', 'combined', 'site'].every((k) =>
      !(r[k].bodyText || '').includes('维修管理') && !(r[k].bodyText || '').includes('维修工单列表')) ? 1 : 0;
    const claimButtonFlow = r.tech.claimSuccess && r.tech.claimError ? 1 : 0;
    const scopeForbiddenAlert = r.merchant_error.scopeForbiddenAlert ? 1 : 0;
    const customerNoAccess = r.customer.noAccess ? 1 : 0;
    const platformDenied = r.platform.noAccess ? 1 : 0;
    const deeplinkOpens = r.tech_query.deeplinkOpens ? 1 : 0;
    const allErrors = Object.values(r).every((x) => (x.errors || []).length === 0);
    const noJsErrors = allErrors ? 1 : 0;
    const ok = merchantDefaultService && merchantWorkButtons && techDefaultServiceMine && techWorkButtons
      && combinedButtons && siteOnlyWork && siteWorkButtons && serviceNoUnassigned && scopeSingleSelect
      && pageSize2550 && timeRangeTagRemovable && statusPlaceholder && noDuplicateTitle
      && claimButtonFlow && scopeForbiddenAlert && customerNoAccess && platformDenied
      && deeplinkOpens && noJsErrors;
    emit({
      UI3656_MERCHANT_DEFAULT_SERVICE: merchantDefaultService,
      UI3656_MERCHANT_WORK_BUTTONS: merchantWorkButtons,
      UI3656_TECH_DEFAULT_SERVICE_MINE: techDefaultServiceMine,
      UI3656_TECH_WORK_BUTTONS: techWorkButtons,
      UI3656_COMBINED_BUTTONS: combinedButtons,
      UI3656_SITE_ONLY_WORK: siteOnlyWork,
      UI3656_SITE_WORK_BUTTONS: siteWorkButtons,
      UI3656_SERVICE_NO_UNASSIGNED: serviceNoUnassigned,
      UI3656_SCOPE_SINGLE_SELECT: scopeSingleSelect,
      UI3656_PAGE_SIZE_25_50: pageSize2550,
      UI3656_TIME_RANGE_TAG_REMOVABLE: timeRangeTagRemovable,
      UI3656_STATUS_PLACEHOLDER: statusPlaceholder,
      UI3656_PAGE_NO_DUPLICATE_TITLE: noDuplicateTitle,
      UI3656_CLAIM_BUTTON_FLOW: claimButtonFlow,
      UI3656_SCOPE_FORBIDDEN_ALERT: scopeForbiddenAlert,
      UI3656_CUSTOMER_NO_ACCESS: customerNoAccess,
      UI3656_PLATFORM_ADMIN_DENIED: platformDenied,
      UI3656_DEEPLINK_OPENS_DETAIL: deeplinkOpens,
      UI3656_NO_JS_ERRORS: noJsErrors,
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
