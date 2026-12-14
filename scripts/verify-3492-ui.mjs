#!/usr/bin/env node
// #3492 — 真实 DOM 证据（R3 统一添加弹窗渲染/交互；R4 /staff 角色路径 + 邀请管理落页）。
//
// 为什么需要它：frontend-pc 没有 jsdom / @testing-library / vitest（package.json 只有
// dev/build/preview/lint），所以「标题只有一个」「点击添加真的 POST 一次」「40311 显示
// 确认框且成功后显示审批角色/入口」这类用户面断言不能靠源码 grep。沿用本仓做法
//（scripts/verify-3298.mjs / 3162-pc.mjs）：esbuild 打包真实组件 + headless Chromium。
//
// 用法（由 scripts/verify-3492.sh 调用）：
//   node scripts/verify-3492-ui.mjs modal    → R3（直接添加立即生效 / 40311→申请成功审批提示）
//   node scripts/verify-3492-ui.mjs entries  → R4（site_admin / merchant_admin / InviteManagement）
//
// Chromium 缺失 → CHROMIUM_NOT_FOUND（exit 2，判 FAIL 不得 SKIP）。
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const MODE = process.argv[2];
if (MODE !== 'modal' && MODE !== 'entries') {
  console.error('usage: node scripts/verify-3492-ui.mjs <modal|entries>');
  process.exit(2);
}

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PC = resolve(ROOT, 'frontend-pc');
const OUT_DIR = resolve(ROOT, `tmp/verify-3492/${MODE}`);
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
function setInput(testId, value) {
  const el = document.querySelector('[data-testid="' + testId + '"]');
  if (!el) throw new Error('missing input: ' + testId);
  const setter = Object.getOwnPropertyDescriptor(window.HTMLInputElement.prototype, 'value').set;
  setter.call(el, value);
  el.dispatchEvent(new Event('input', { bubbles: true }));
}
`;

// ===========================================================================
// R3 modal：direct（直接添加 20000）/ apply（403 40311 → 提出申请 20100）
// ===========================================================================
const MODAL_BODY = `
async function main() {
  const scenario = window.__SCENARIO || 'direct';
  await installFetch(async (url, method) => {
    if (url.includes('/users/check')) return [200, { code: 20000, data: { exists: false } }];
    if (url.includes('/sites/site-3492/members/apply') && method === 'POST') {
      return [200, { code: 20100, data: { invite_id: 'inv-3492', status: 'pending_approval' } }];
    }
    if (url.includes('/sites/site-3492/members') && method === 'POST') {
      if (scenario === 'apply') return [403, { code: 40311, message: '需要提交加入申请' }];
      if (scenario === 'initial_password') {
        return [200, {
          code: 20000,
          data: {
            directly_added: [{ user_id: 'u-3492' }],
            role_errors: [],
            bind_errors: [],
            initial_passwords: [{ identifier: 'newstaff3492', password: 'InitPass#3492' }],
          },
        }];
      }
      return [200, { code: 20000, data: { directly_added: [{ user_id: 'u-3492' }], role_errors: [], bind_errors: [] } }];
    }
    return [200, { code: 20000, data: { list: [], total: 0 } }];
  });

  const root = createRoot(document.getElementById('root'));
  root.render(React.createElement(SiteMemberApplyModal, {
    open: true,
    siteId: 'site-3492',
    siteName: '海淀店',
    roles: [
      { code: 'site_admin', name: '网点管理员' },
      { code: 'site_member', name: '网点员工' },
    ],
    onClose: () => {},
    onAdded: () => {},
  }));
  await wait(1000);

  const modalBody = document.querySelector('.ant-modal-body') || document.body;
  const titleEl = document.querySelector('.ant-modal-title');
  const titleText = ((titleEl && titleEl.textContent) || '').trim();
  const bodyText = modalBody.innerText || '';
  const labels = Array.from(document.querySelectorAll('[data-field-label]')).map((el) => (el.textContent || '').trim());
  const fieldLabels = labels.filter((t) => ['用户名', '姓名', '邮箱（选填）', '手机', '角色'].some((w) => t.includes(w))).length;

  setInput('add-username', 'newstaff3492');
  setInput('add-name', '张三');
  setInput('add-email', 'new3492@example.test');
  setInput('add-phone', '13800003492');
  await wait(350);

  const confirmBtn = buttonByText(modalBody, '确认添加');
  if (!confirmBtn) throw new Error('confirm button missing');
  confirmBtn.click();
  await wait(900);

  const needApplyText = document.body.innerText || '';
  const needApplyPrompt = needApplyText.includes('需要商户管理员同意') ? 1 : 0;

  if (scenario === 'apply') {
    const applyBtn = buttonByText(document.body, '提出申请');
    if (!applyBtn) throw new Error('apply confirm button missing');
    applyBtn.click();
    await wait(1000);
  }

  const fullText = document.body.innerText || '';
  const titles = Array.from(document.querySelectorAll('.ant-modal-title, .ant-modal-confirm-title'))
    .map((el) => (el.textContent || '').trim());
  const postMembers = CALLS.filter((c) => c.method === 'POST'
    && c.url.includes('/sites/site-3492/members') && !c.url.includes('/members/apply')).length;
  const postApply = CALLS.filter((c) => c.method === 'POST'
    && c.url.includes('/sites/site-3492/members/apply')).length;

  publish({
    scenario: scenario,
    titleText: titleText,
    titles: titles,
    bodyText: bodyText.slice(0, 1200),
    fullText: fullText.slice(0, 4000),
    fieldLabels: fieldLabels,
    labelCount: labels.length,
    postMembers: postMembers,
    postApply: postApply,
    needApplyPrompt: needApplyPrompt,
    errors: ERRORS,
  });
}
main();
`;

// ===========================================================================
// R4 entries：site_admin / merchant_admin / InviteManagement
// ===========================================================================
const ENTRIES_BODY = `
async function main() {
  const scenario = window.__SCENARIO || 'site_admin';
  await installFetch(async (url, method) => {
    if (url.includes('/users/me')) {
      if (scenario === 'merchant_admin') {
        return [200, { code: 20000, data: { business_role: 'merchant_admin', site_id: '', site_name: '' } }];
      }
      return [200, { code: 20000, data: { business_role: 'site_admin', site_id: 'site-3492', site_name: '海淀店' } }];
    }
    if (url.includes('/admin/personnel')) return [200, { code: 20000, data: { list: [], total: 0 } }];
    if (url.includes('/sites/tree')) return [200, { code: 20000, data: { list: [] } }];
    if (url.includes('/admin/invites/pending-count')) return [200, { code: 20000, data: { count: 2 } }];
    if (url.includes('/admin/invites')) {
      return [200, {
        code: 20000,
        data: {
          total: 1,
          invites: [{
            id: 'inv-3492',
            invitee_name: '待审批成员',
            invitee_identifier: '13800003492',
            kind: 'site_member',
            role: 'site_member',
            site_name: '海淀店',
            status: 'pending_approval',
            created_at: '2026-12-14T00:00:00Z',
          }],
        },
      }];
    }
    if (url.includes('/members')) {
      return [200, {
        code: 20000,
        data: {
          total: 1,
          list: [{ user_id: 'u-1', user_name: '李四', user_email: 'lisi@example.test', role: 'site_member', created_at: '2026-12-14T00:00:00Z' }],
        },
      }];
    }
    return [200, { code: 20000, data: { list: [], total: 0 } }];
  });

  const root = createRoot(document.getElementById('root'));
  const isInvitePage = scenario === 'invite_page';
  const element = isInvitePage
    ? React.createElement(InviteManagement)
    : React.createElement(StaffManagement);
  root.render(React.createElement(MemoryRouter, null, element));
  await wait(1200);

  const btnCount = (text) => Array.from(document.querySelectorAll('button'))
    .filter((b) => ((b.textContent || '').replace(/\\s+/g, '')).includes(text)).length;

  if (isInvitePage) {
    const text = document.body.innerText || '';
    const title = text.includes('申请/邀请管理') ? 1 : 0;
    const selectText = Array.from(document.querySelectorAll('.ant-select-selection-item'))
      .map((el) => (el.textContent || '').trim()).join('|');
    const requestedPending = CALLS.some((c) => c.url.includes('/admin/invites') && c.url.includes('status=pending_approval')) ? 1 : 0;
    const rows = Array.from(document.querySelectorAll('.ant-table-tbody tr.ant-table-row'));
    const pendingRows = rows.filter((r) => (r.textContent || '').includes('待审批成员')).length;
    publish({
      scenario: scenario,
      pageTitle: title,
      selectText: selectText,
      requestedPending: requestedPending,
      pendingRows: pendingRows,
      calls: CALLS.map((c) => c.url),
      errors: ERRORS,
    });
    return;
  }

  if (scenario === 'merchant_admin') {
    publish({
      scenario: scenario,
      inviteEntry: btnCount('申请/邀请管理'),
      directEntry: btnCount('直属成员管理'),
      siteAddButtons: btnCount('添加成员'),
      buttons: Array.from(document.querySelectorAll('button')).map((b) => (b.textContent || '').trim()).filter(Boolean).slice(0, 30),
      errors: ERRORS,
    });
    return;
  }

  // site_admin
  const addButtons = btnCount('添加成员');
  const oldApply = btnCount('申请加入');
  const createButtons = btnCount('创建员工');
  const manageButtons = btnCount('网点成员管理');
  const manageBtn = buttonByText(document, '网点成员管理');
  if (manageBtn) manageBtn.click();
  await wait(900);
  const modalBodies = Array.from(document.querySelectorAll('.ant-modal-body'));
  const innerAdd = modalBodies.reduce((sum, body) => sum + Array.from(body.querySelectorAll('button'))
    .filter((b) => ((b.textContent || '').replace(/\\s+/g, '')).includes('添加成员')).length, 0);
  const closeBtn = document.querySelector('.ant-modal-close');
  if (closeBtn) closeBtn.click();
  await wait(600);
  const addBtn = Array.from(document.querySelectorAll('button'))
    .find((b) => ((b.textContent || '').trim()) === '添加成员');
  if (addBtn) addBtn.click();
  await wait(900);
  const openTitle = Array.from(document.querySelectorAll('.ant-modal-title'))
    .map((el) => (el.textContent || '').trim());
  const openText = document.body.innerText || '';
  const addModalOpen = openTitle.some((t) => t.includes('添加成员'))
    && openText.includes('人员管理 → 申请/邀请管理') ? 1 : 0;

  publish({
    scenario: scenario,
    addButtons: addButtons,
    oldApply: oldApply,
    createButtons: createButtons,
    manageButtons: manageButtons,
    innerAdd: innerAdd,
    addModalOpen: addModalOpen,
    openTitles: openTitle,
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
    `<script>window.__SCENARIO=${JSON.stringify(scenario)};localStorage.setItem('user_business_role', ${JSON.stringify(scenario === 'merchant_admin' ? 'merchant_admin' : scenario === 'site_admin' ? 'site_admin' : 'merchant_admin')});</script>`,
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
      `--virtual-time-budget=${MODE === 'entries' ? 15000 : 10000}`,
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

async function runModal() {
  const bundleFile = resolve(OUT_DIR, 'bundle.js');
  await bundle(entrySource([
    "import SiteMemberApplyModal from './src/components/SiteMemberApplyModal.jsx';",
  ], MODAL_BODY), bundleFile);

  const direct = runChromium(writePage('direct', './bundle.js', 'direct'));
  const apply = runChromium(writePage('apply', './bundle.js', 'apply'));
  const initial = runChromium(writePage('initial_password', './bundle.js', 'initial_password'));

  const directTitle = Array.isArray(direct.titles) ? direct.titles.join(' | ') : '';
  const applyTitle = Array.isArray(apply.titles) ? apply.titles.join(' | ') : '';
  const initialTitle = Array.isArray(initial.titles) ? initial.titles.join(' | ') : '';
  return {
    measurements: {
      UI_INITIAL_PASSWORD_TITLE: initialTitle.includes('已创建 · 初始密码仅显示一次') ? 1 : 0,
      UI_INITIAL_PASSWORD_VALUE: (initial.fullText.includes('newstaff3492') && initial.fullText.includes('InitPass#3492')) ? 1 : 0,
      UI_INITIAL_PASSWORD_NO_ERRORS: (initial.errors && initial.errors.length === 0) ? 1 : 0,
      UI_MODAL_TITLE_ADD: direct.titleText.includes('添加成员') ? 1 : 0,
      UI_MODAL_TITLE_APPLY: /申请加入/.test(direct.titleText) ? 1 : 0,
      UI_SEMANTICS_DIRECT_IMMEDIATE: direct.bodyText.includes('立即生效') ? 1 : 0,
      UI_SEMANTICS_APPLY_APPROVAL: (direct.bodyText.includes('商户管理员') && direct.bodyText.includes('审批')) ? 1 : 0,
      UI_SEMANTICS_APPROVER_ROLE: direct.bodyText.includes('商户管理员') ? 1 : 0,
      UI_SEMANTICS_ENTRY_LABEL: direct.bodyText.includes('人员管理 → 申请/邀请管理') ? 1 : 0,
      UI_MODAL_FIELD_LABELS: direct.fieldLabels || 0,
      UI_DIRECT_ADD_POST_COUNT: direct.postMembers || 0,
      UI_DIRECT_ADD_SUCCESS_TITLE: directTitle.includes('成员已添加，立即生效') ? 1 : 0,
      UI_DIRECT_ADD_IMMEDIATE_TEXT: direct.fullText.includes('无需审批，成员已绑定到本网点') ? 1 : 0,
      UI_NEED_APPLY_PROMPT: apply.needApplyPrompt ? 1 : 0,
      UI_APPLY_POST_COUNT: apply.postApply || 0,
      UI_APPLY_SUCCESS_TITLE: applyTitle.includes('申请已提交，等待商户管理员审批') ? 1 : 0,
      UI_APPLY_SUCCESS_APPROVER: apply.fullText.includes('商户管理员') && apply.fullText.includes('审批人') ? 1 : 0,
      UI_APPLY_SUCCESS_ENTRY: apply.fullText.includes('人员管理 → 申请/邀请管理') ? 1 : 0,
      UI_40311_NO_DIRECT_SUCCESS: apply.fullText.includes('成员已添加，立即生效') ? 0 : 1,
    },
    details: {
      direct: {
        title: direct.titleText,
        titles: direct.titles,
        labels: direct.labelCount,
        fieldLabels: direct.fieldLabels,
        postMembers: direct.postMembers,
        errors: direct.errors,
      },
      apply: {
        titles: apply.titles,
        postMembers: apply.postMembers,
        postApply: apply.postApply,
        needApplyPrompt: apply.needApplyPrompt,
        errors: apply.errors,
      },
      initialPassword: {
        titles: initial.titles,
        fullText: initial.fullText.slice(0, 1200),
        postMembers: initial.postMembers,
        errors: initial.errors,
      },
    },
  };
}

async function runEntries() {
  const bundleFile = resolve(OUT_DIR, 'bundle.js');
  await bundle(entrySource([
    "import { MemoryRouter } from 'react-router-dom';",
    "import StaffManagement from './src/pages/StaffManagement.jsx';",
    "import InviteManagement from './src/pages/InviteManagement.jsx';",
  ], ENTRIES_BODY), bundleFile);

  const site = runChromium(writePage('site_admin', './bundle.js', 'site_admin'));
  const merchant = runChromium(writePage('merchant_admin', './bundle.js', 'merchant_admin'));
  const invite = runChromium(writePage('invite_page', './bundle.js', 'invite_page'));

  return {
    measurements: {
      UI_SITE_ADMIN_ADD_BUTTONS: site.addButtons || 0,
      UI_SITE_ADMIN_OLD_APPLY_BUTTONS: site.oldApply || 0,
      UI_SITE_ADMIN_CREATE_BUTTONS: site.createButtons || 0,
      UI_SITE_ADMIN_MANAGE_BUTTONS: site.manageButtons || 0,
      UI_SITE_ADMIN_MEMBER_MODAL_INNER_ADD: site.innerAdd || 0,
      UI_SITE_ADMIN_ADD_MODAL_OPEN: site.addModalOpen ? 1 : 0,
      UI_MERCHANT_INVITE_ENTRY: merchant.inviteEntry || 0,
      UI_MERCHANT_DIRECT_ENTRY: merchant.directEntry || 0,
      UI_MERCHANT_SITE_ADD_BUTTONS: merchant.siteAddButtons || 0,
      UI_INVITE_PAGE_TITLE: invite.pageTitle ? 1 : 0,
      UI_INVITE_DEFAULT_PENDING: (invite.requestedPending && String(invite.selectText || '').includes('待审批')) ? 1 : 0,
      UI_INVITE_PENDING_ROWS: invite.pendingRows || 0,
    },
    details: {
      site: {
        addButtons: site.addButtons,
        oldApply: site.oldApply,
        createButtons: site.createButtons,
        manageButtons: site.manageButtons,
        innerAdd: site.innerAdd,
        addModalOpen: site.addModalOpen,
        openTitles: site.openTitles,
        errors: site.errors,
      },
      merchant: {
        inviteEntry: merchant.inviteEntry,
        directEntry: merchant.directEntry,
        siteAddButtons: merchant.siteAddButtons,
        buttons: merchant.buttons,
        errors: merchant.errors,
      },
      invite: {
        pageTitle: invite.pageTitle,
        selectText: invite.selectText,
        requestedPending: invite.requestedPending,
        pendingRows: invite.pendingRows,
        calls: invite.calls,
        errors: invite.errors,
      },
    },
  };
}

const EXPECTED = MODE === 'modal'
  ? {
      UI_MODAL_TITLE_ADD: 1,
      UI_MODAL_TITLE_APPLY: 0,
      UI_SEMANTICS_DIRECT_IMMEDIATE: 1,
      UI_SEMANTICS_APPLY_APPROVAL: 1,
      UI_SEMANTICS_APPROVER_ROLE: 1,
      UI_SEMANTICS_ENTRY_LABEL: 1,
      UI_MODAL_FIELD_LABELS: 5,
      UI_DIRECT_ADD_POST_COUNT: 1,
      UI_DIRECT_ADD_SUCCESS_TITLE: 1,
      UI_DIRECT_ADD_IMMEDIATE_TEXT: 1,
      UI_NEED_APPLY_PROMPT: 1,
      UI_APPLY_POST_COUNT: 1,
      UI_APPLY_SUCCESS_TITLE: 1,
      UI_APPLY_SUCCESS_APPROVER: 1,
      UI_APPLY_SUCCESS_ENTRY: 1,
      UI_40311_NO_DIRECT_SUCCESS: 1,
      UI_INITIAL_PASSWORD_TITLE: 1,
      UI_INITIAL_PASSWORD_VALUE: 1,
      UI_INITIAL_PASSWORD_NO_ERRORS: 1,
    }
  : {
      UI_SITE_ADMIN_ADD_BUTTONS: 1,
      UI_SITE_ADMIN_OLD_APPLY_BUTTONS: 0,
      UI_SITE_ADMIN_CREATE_BUTTONS: 0,
      UI_SITE_ADMIN_MANAGE_BUTTONS: 1,
      UI_SITE_ADMIN_MEMBER_MODAL_INNER_ADD: 0,
      UI_SITE_ADMIN_ADD_MODAL_OPEN: 1,
      UI_MERCHANT_INVITE_ENTRY: 1,
      UI_MERCHANT_DIRECT_ENTRY: 1,
      UI_MERCHANT_SITE_ADD_BUTTONS: 0,
      UI_INVITE_PAGE_TITLE: 1,
      UI_INVITE_DEFAULT_PENDING: 1,
      UI_INVITE_PENDING_ROWS: 1,
    };

let result;
try {
  result = MODE === 'modal' ? await runModal() : await runEntries();
} catch (error) {
  console.error(`HARNESS_FAILED: ${error && error.message ? error.message : error}`);
  process.exit(1);
}

let failed = 0;
for (const [key, expected] of Object.entries(EXPECTED)) {
  const actual = result.measurements[key];
  console.log(`${key}=${actual}`);
  if (actual !== expected) {
    console.error(`MISMATCH ${key} expected=${expected} actual=${actual}`);
    failed = 1;
  }
}
console.log(`DETAILS=${JSON.stringify(result.details)}`);
process.exit(failed);
