#!/usr/bin/env node
// #3623 — 真实 DOM 渲染证据（网点成员管理申请转出 / 商户管理员转出申请审批）。
// 用法：node scripts/verify-3623-ui.mjs <site_admin|merchant_admin>
// 输出：`UI3623_...=<0|1>` 行 + 详情 JSON（stderr 便于 runner 记录日志）；exit 0 仅当所有断言成立。
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const MODE = process.argv[2];
if (MODE !== 'site_admin' && MODE !== 'merchant_admin') {
  console.error('usage: node scripts/verify-3623-ui.mjs <site_admin|merchant_admin>');
  process.exit(2);
}

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PC = resolve(ROOT, 'frontend-pc');
const OUT_DIR = resolve(ROOT, `tmp/verify-3623/${MODE}`);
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
function buttonByText(root, text) {
  return Array.from(root.querySelectorAll('button')).find((b) => ((b.textContent || '').replace(/\\s+/g, '')).includes(text)) || null;
}
function rowByText(text) {
  return Array.from(document.querySelectorAll('.ant-table-tbody tr.ant-table-row'))
    .find((r) => (r.textContent || '').includes(text)) || null;
}
function setTextArea(el, value) {
  const setter = Object.getOwnPropertyDescriptor(window.HTMLTextAreaElement.prototype, 'value').set;
  setter.call(el, value);
  el.dispatchEvent(new Event('input', { bubbles: true }));
  el.dispatchEvent(new Event('change', { bubbles: true }));
}
`;

// ===========================================================================
const SITE_ADMIN_BODY = `
async function main() {
  const scenario = window.__SCENARIO || 'site_admin';
  let u1Transfer = '';
  if (scenario === 'site_admin') {
    await installFetch(async (url, method) => {
      if (url.includes('/admin/roles')) {
        return [200, { code: 20000, data: { list: [
          { code: 'site_admin', name: '网点管理员' },
          { code: 'site_member', name: '网点员工' },
        ] } }];
      }
      if (url.includes('/sites/s-3623/members/u1/transfer-requests') && method === 'POST') {
        u1Transfer = 'pending';
        return [201, { code: 20100, data: { request_id: 'tr-new', status: 'pending', site_id: 's-3623', user_id: 'u1' } }];
      }
      if (url.includes('/sites/s-3623/members') && method === 'GET') {
        return [200, { code: 20000, data: { total: 3, list: [
          { user_id: 'u1', user_name: '普通成员', user_email: 'u1@example.test', role: 'site_member', roles: ['site_member'], created_at: '2026-12-14T00:00:00Z', transfer_status: u1Transfer },
          { user_id: 'u2', user_name: '待审批成员', user_email: 'u2@example.test', role: 'site_member', roles: ['site_member'], created_at: '2026-12-14T00:00:00Z', transfer_status: 'pending', transfer_request_id: 'tr-pending', transfer_requested_at: '2026-12-15T00:00:00Z' },
          { user_id: 'u3', user_name: '被拒成员', user_email: 'u3@example.test', role: 'site_member', roles: ['site_member'], created_at: '2026-12-14T00:00:00Z', transfer_status: 'rejected', transfer_reject_reason: '岗位调整', transfer_request_id: 'tr-rej', transfer_requested_at: '2026-12-13T00:00:00Z' },
        ] } }];
      }
      return [200, { code: 20000, data: { list: [], total: 0 } }];
    });
  } else {
    await installFetch(async (url, method) => {
      if (url.includes('/admin/roles')) {
        return [200, { code: 20000, data: { list: [
          { code: 'site_admin', name: '网点管理员' },
          { code: 'site_member', name: '网点员工' },
        ] } }];
      }
      if (url.includes('/admin/transit-sites/s-3623/members') && method === 'GET') {
        return [200, { code: 20000, data: { total: 1, list: [
          { user_id: 'u1', user_name: '中转成员', user_email: 't1@example.test', role: 'site_member', roles: ['site_member'], created_at: '2026-12-14T00:00:00Z' },
        ] } }];
      }
      return [200, { code: 20000, data: { list: [], total: 0 } }];
    });
  }

  const root = createRoot(document.getElementById('root'));
  const props = scenario === 'site_admin'
    ? { siteId: 's-3623', showAddButton: false }
    : { siteId: 's-3623', membersBase: '/admin/transit-sites', showAddButton: false };
  root.render(React.createElement(SiteMemberManagement, props));
  await wait(1200);

  const countBtns = (text) => Array.from(document.querySelectorAll('button'))
    .filter((b) => ((b.textContent || '').replace(/\\s+/g, '')).includes(text)).length;
  const initialText = document.body.innerText || '';

  if (scenario === 'transit') {
    const removeBtns = countBtns('移除');
    const transferBtns = countBtns('申请转出');
    publish({
      scenario: scenario,
      transitRemoveBtns: removeBtns,
      transitTransferBtns: transferBtns,
      errors: ERRORS,
    });
    return;
  }

  const initialTransferBtns = countBtns('申请转出');
  const initialRemoveBtns = countBtns('移除');
  const normalRow = rowByText('普通成员');
  let clickedCreate = 0;
  if (normalRow) {
    const btn = buttonByText(normalRow, '申请转出');
    if (btn) {
      btn.click();
      await wait(500);
      const confirmBtn = buttonByText(document, '确认转出');
      if (confirmBtn) {
        confirmBtn.click();
        clickedCreate = 1;
        await wait(1200);
      }
    }
  }
  const afterText = document.body.innerText || '';
  const afterNormalRow = rowByText('普通成员');
  const afterNormalText = (afterNormalRow && afterNormalRow.innerText) || '';
  const rejectedRow = rowByText('被拒成员');
  const rejectedText = (rejectedRow && rejectedRow.innerText) || '';
  const createCalls = CALLS.filter((c) => c.method === 'POST' && c.url.includes('/members/u1/transfer-requests')).length;
  const deleteCalls = CALLS.filter((c) => c.method === 'DELETE' && c.url.includes('/members/')).length;

  publish({
    scenario: scenario,
    initialTransferBtns: initialTransferBtns,
    initialRemoveBtns: initialRemoveBtns,
    clickedCreate: clickedCreate,
    createCalls: createCalls,
    deleteCalls: deleteCalls,
    afterText: afterText.slice(0, 3000),
    afterNormalText: afterNormalText,
    rejectedText: rejectedText,
    errors: ERRORS,
  });
}
main();
`;

// ===========================================================================
const MERCHANT_BODY = `
async function main() {
  let inviteListCalls = 0;
  const multiDetail = {
    code: 20000,
    data: {
      id: 'tr-multi', status: 'pending', site_id: 's1', site_name: 'S1店',
      user_id: 'u-multi', user_name: '多身份员工', user_phone: '13800000001', user_email: 'multi@example.test',
      requested_by_name: '网点管理员A', requested_at: '2026-12-15T00:00:00Z',
      identities: [
        { kind: 'site_member', site_id: 's1', site_name: 'S1店', role: 'site_member', roles: ['site_member'], label: '网点员工' },
        { kind: 'merchant_member', org_id: 'mo', role: 'merchant_staff', roles: ['merchant_staff'], label: '商户直属员工' },
        { kind: 'technician', org_id: 'mo', role: 'repair_technician', roles: ['repair_technician'], label: '维修师傅' },
      ],
      identity_count: 3,
      predicted_action: 'site_only',
      predicted_outcome_text: '审批通过后仅解除「S1店」身份，保留其余 2 个身份与权限',
      stale: false,
    },
  };
  const singleDetail = {
    code: 20000,
    data: {
      id: 'tr-single', status: 'pending', site_id: 's1', site_name: 'S1店',
      user_id: 'u-single', user_name: '单身份员工', user_phone: '13800000002', user_email: 'single@example.test',
      requested_by_name: '网点管理员A', requested_at: '2026-12-14T00:00:00Z',
      identities: [
        { kind: 'site_member', site_id: 's1', site_name: 'S1店', role: 'site_member', roles: ['site_member'], label: '网点员工' },
      ],
      identity_count: 1,
      predicted_action: 'merchant_dismiss',
      predicted_outcome_text: '审批通过后将执行商户级开除：解除商户及该商户下全部网点关系，保留账号为顾客',
      stale: false,
    },
  };
  await installFetch(async (url, method) => {
    if (url.includes('/admin/invites/pending-count')) return [200, { code: 20000, data: { count: 1 } }];
    if (url.includes('/admin/invites') && method === 'GET') {
      inviteListCalls += 1;
      return [200, { code: 20000, data: { total: 1, invites: [{
        id: 'inv-3623', invitee_name: '待审批成员', invitee_identifier: '13800003623',
        kind: 'site_member', role: 'site_member', site_name: 'S1店', status: 'pending_approval',
        created_at: '2026-12-14T00:00:00Z',
      }] } }];
    }
    if (url.includes('/admin/member-transfer-requests/tr-multi/approve') && method === 'POST') {
      return [200, { code: 20000, data: { request_id: 'tr-multi', status: 'approved', decision_scope: 'site_only', identity_result: 'multi' } }];
    }
    if (url.includes('/admin/member-transfer-requests/tr-single/reject') && method === 'POST') {
      return [200, { code: 20000, data: { status: 'rejected' } }];
    }
    if (url.includes('/admin/member-transfer-requests/tr-multi') && method === 'GET') {
      return [200, multiDetail];
    }
    if (url.includes('/admin/member-transfer-requests/tr-single') && method === 'GET') {
      return [200, singleDetail];
    }
    if (url.includes('/admin/member-transfer-requests') && method === 'GET') {
      return [200, { code: 20000, data: { total: 2, page: 1, page_size: 20, list: [
        { id: 'tr-multi', site_id: 's1', site_name: 'S1店', user_id: 'u-multi', user_name: '多身份员工', user_phone: '13800000001', user_email: 'multi@example.test', requested_by_name: '网点管理员A', requested_at: '2026-12-15T00:00:00Z', status: 'pending' },
        { id: 'tr-single', site_id: 's1', site_name: 'S1店', user_id: 'u-single', user_name: '单身份员工', user_phone: '13800000002', user_email: 'single@example.test', requested_by_name: '网点管理员A', requested_at: '2026-12-14T00:00:00Z', status: 'pending' },
      ] } }];
    }
    return [200, { code: 20000, data: { list: [], total: 0 } }];
  });

  const root = createRoot(document.getElementById('root'));
  root.render(React.createElement(MemoryRouter, null, React.createElement(InviteManagement)));
  await wait(1200);

  const initialText = document.body.innerText || '';
  const initialCalls = CALLS.map((c) => c.url);
  const hasInviteDefaultPending = initialCalls.some((u) => u.includes('/admin/invites') && u.includes('status=pending_approval')) ? 1 : 0;
  const hasTitle = initialText.includes('申请/邀请管理') ? 1 : 0;
  const tabLabels = Array.from(document.querySelectorAll('.ant-tabs-tab')).map((el) => (el.textContent || '').trim());
  const hasTabs = tabLabels.includes('加入申请') && tabLabels.includes('转出申请') ? 1 : 0;

  const transferTab = Array.from(document.querySelectorAll('.ant-tabs-tab'))
    .find((el) => (el.textContent || '').includes('转出申请'));
  if (transferTab) transferTab.click();
  await wait(1200);
  const listText = document.body.innerText || '';
  const transferListOk = listText.includes('S1店') && listText.includes('多身份员工') && listText.includes('单身份员工') ? 1 : 0;

  // Multi detail
  const multiRow = rowByText('多身份员工');
  let detailIdentitiesOk = 0;
  let predictedMultiOk = 0;
  let predictedSingleOk = 0;
  let approveCalls = 0;
  let rejectCallsWithReason = 0;
  if (multiRow) {
    const reviewBtn = buttonByText(multiRow, '审批');
    if (reviewBtn) {
      reviewBtn.click();
      await wait(1200);
      const modalText = (document.querySelector('.ant-modal-body')?.innerText) || '';
      detailIdentitiesOk = (modalText.includes('网点员工') && modalText.includes('商户直属员工') && modalText.includes('维修师傅')) ? 1 : 0;
      predictedMultiOk = (modalText.includes('审批通过后仅解除') && modalText.includes('保留其余 2 个身份与权限')) ? 1 : 0;
      const approveBtn = buttonByText(document, '同意转出');
      if (approveBtn) {
        approveBtn.click();
        await wait(700);
        const confirmBtn = buttonByText(document, '确认同意转出');
        if (confirmBtn) {
          confirmBtn.click();
          await wait(1200);
        }
      }
    }
  }
  approveCalls = CALLS.filter((c) => c.method === 'POST' && c.url.includes('/admin/member-transfer-requests/tr-multi/approve')).length;

  // Single detail + reject
  const singleRow = rowByText('单身份员工');
  if (singleRow) {
    const reviewBtn = buttonByText(singleRow, '审批');
    if (reviewBtn) {
      reviewBtn.click();
      await wait(1200);
      const detailModal = Array.from(document.querySelectorAll('.ant-modal-wrap'))
        .find((el) => el.style.display !== 'none' && (el.textContent || '').includes('转出申请详情'));
      const modalText = detailModal ? (detailModal.innerText || '') : '';
      predictedSingleOk = modalText.includes('商户级开除') && modalText.includes('保留账号为顾客') ? 1 : 0;
      const detailFooter = detailModal ? detailModal.querySelector('.ant-modal-footer') : null;
      const rejectBtn = detailFooter ? buttonByText(detailFooter, '拒绝') : null;
      if (rejectBtn) {
        rejectBtn.click();
        await wait(700);
        const rejectModal = Array.from(document.querySelectorAll('.ant-modal-wrap'))
          .find((el) => el.style.display !== 'none' && (el.textContent || '').includes('拒绝转出申请'));
        const textarea = rejectModal ? rejectModal.querySelector('textarea') : null;
        if (textarea) {
          setTextArea(textarea, '材料不齐全');
          await wait(200);
        }
        const confirmReject = buttonByText(document, '确认拒绝');
        if (confirmReject) {
          confirmReject.click();
          await wait(1200);
        }
      }
    }
  }
  const rejectCalls = CALLS.filter((c) => c.method === 'POST' && c.url.includes('/admin/member-transfer-requests/tr-single/reject'));
  rejectCallsWithReason = rejectCalls.filter((c) => c.body && c.body.reason === '材料不齐全').length;
  const deleteCalls = CALLS.filter((c) => c.method === 'DELETE' && c.url.includes('/members/')).length;

  publish({
    scenario: 'merchant_admin',
    hasTitle: hasTitle,
    hasTabs: hasTabs,
    hasInviteDefaultPending: hasInviteDefaultPending,
    inviteListCalls: inviteListCalls,
    transferListOk: transferListOk,
    detailIdentitiesOk: detailIdentitiesOk,
    predictedMultiOk: predictedMultiOk,
    predictedSingleOk: predictedSingleOk,
    approveCalls: approveCalls,
    rejectCallsWithReason: rejectCallsWithReason,
    deleteCalls: deleteCalls,
    calls: CALLS.map((c) => c.method + ' ' + c.url).slice(0, 40),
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

function writePage(name, bundleFile, scenario, role) {
  const html = [
    '<!doctype html><html><body><div id="root"></div>',
    `<script>window.__SCENARIO=${JSON.stringify(scenario)};localStorage.setItem('user_business_role', ${JSON.stringify(role)});</script>`,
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
      '--virtual-time-budget=20000',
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

  if (MODE === 'site_admin') {
    await bundle(entrySource([
      "import SiteMemberManagement from './src/components/SiteMemberManagement.jsx';",
    ], SITE_ADMIN_BODY), bundleFile);
    const site = runChromium(writePage('site_admin', './bundle.js', 'site_admin', 'site_admin'));
    const transit = runChromium(writePage('transit', './bundle.js', 'transit', 'system_admin'));
    const transferBtn = (site.initialTransferBtns || 0) > 0 ? 1 : 0;
    const noDirectDelete = (site.initialRemoveBtns === 0 && site.deleteCalls === 0) ? 1 : 0;
    const pendingTag = (site.clickedCreate === 1 && (site.afterNormalText || '').includes('转出审批中')
      && !(site.afterNormalText || '').includes('申请转出')) ? 1 : 0;
    const rejectedTag = (site.rejectedText || '').includes('转出被拒绝')
      && (site.rejectedText || '').includes('岗位调整') ? 1 : 0;
    const transitKeepsRemove = ((transit.transitRemoveBtns || 0) > 0 && transit.transitTransferBtns === 0) ? 1 : 0;
    const noErrors = (site.errors || []).length === 0 && (transit.errors || []).length === 0;
    const createOk = site.createCalls === 1;
    const ok = transferBtn && noDirectDelete && pendingTag && rejectedTag && transitKeepsRemove && noErrors && createOk;
    emit({
      UI3623_SITE_ADMIN_TRANSFER_BTN: transferBtn,
      UI3623_SITE_ADMIN_NO_DIRECT_DELETE: noDirectDelete,
      UI3623_SITE_ADMIN_PENDING_TAG: pendingTag,
      UI3623_SITE_ADMIN_REJECTED_TAG: rejectedTag,
      UI3623_TRANSIT_KEEPS_REMOVE: transitKeepsRemove,
    });
    console.error(JSON.stringify({ site, transit }, null, 2));
    process.exit(ok ? 0 : 1);
  }

  await bundle(entrySource([
    "import { MemoryRouter } from 'react-router-dom';",
    "import InviteManagement from './src/pages/InviteManagement.jsx';",
  ], MERCHANT_BODY), bundleFile);
  const merchant = runChromium(writePage('merchant_admin', './bundle.js', 'merchant_admin', 'merchant_admin'));
  const transferTab = merchant.hasTabs ? 1 : 0;
  const detailIdentities = merchant.detailIdentitiesOk || 0;
  const predictedMulti = merchant.predictedMultiOk || 0;
  const predictedSingle = merchant.predictedSingleOk || 0;
  const approveCall = (merchant.approveCalls === 1 && merchant.deleteCalls === 0) ? 1 : 0;
  const rejectCall = merchant.rejectCallsWithReason === 1 ? 1 : 0;
  const inviteDefaultPending = (merchant.hasInviteDefaultPending && merchant.hasTitle && merchant.transferListOk) ? 1 : 0;
  const noErrors = (merchant.errors || []).length === 0;
  const ok = transferTab && detailIdentities && predictedMulti && predictedSingle
    && approveCall && rejectCall && inviteDefaultPending && noErrors;
  emit({
    UI3623_TRANSFER_TAB: transferTab,
    UI3623_TRANSFER_DETAIL_IDENTITIES: detailIdentities,
    UI3623_TRANSFER_PREDICTED_MULTI: predictedMulti,
    UI3623_TRANSFER_PREDICTED_SINGLE: predictedSingle,
    UI3623_TRANSFER_APPROVE_CALL: approveCall,
    UI3623_TRANSFER_REJECT_CALL: rejectCall,
    UI3623_INVITE_DEFAULT_PENDING: inviteDefaultPending,
  });
  console.error(JSON.stringify({ merchant }, null, 2));
  process.exit(ok ? 0 : 1);
}

main().catch((err) => {
  console.error(err && err.stack ? err.stack : String(err));
  process.exit(1);
});
