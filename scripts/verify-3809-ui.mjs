#!/usr/bin/env node
// #3809 — PC 成员添加弹窗重复账号提交门禁真实 DOM 证据（esbuild + headless Chromium）。
// 场景：
//   A 商户弹窗跨租户（same_tenant:false）：重复命中→红字+确认禁用+0 new_users→强点被拦截→
//     切绑定现有用户→出现邀请身份（直属员工/维修师傅）→选维修师傅提交邀请 kind 一致；
//   B 商户弹窗同租户（same_tenant:true）：重复命中阻断→切绑定后直接绑定 user_ids、0 邀请/0 new_users；
//   C 网点弹窗同类路径：重复命中红字+确认禁用+强点 0 new_users；
// 全程 0 JS 错误；任一断言失败 exit 1；Chromium 缺失 exit 2（FAIL，绝不 SKIP）。
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PC = resolve(ROOT, 'frontend-pc');
const OUT_DIR = resolve(ROOT, 'tmp/verify-3809');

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
async function waitFor(fn, timeout = 6000) {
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
    let parsedBody = null;
    if (options && typeof options.body === 'string') {
      try { parsedBody = JSON.parse(options.body); } catch { parsedBody = options.body; }
    }
    const entry = { url: target, method: method, body: parsedBody };
    CALLS.push(entry);
    const result = await handler(target, method, parsedBody);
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
}
if (!window.matchMedia) {
  window.matchMedia = () => ({
    matches: false,
    addListener() {}, removeListener() {},
    addEventListener() {}, removeEventListener() {},
    dispatchEvent() { return false; },
  });
}
function setInputEl(el, value) {
  const setter = Object.getOwnPropertyDescriptor(window.HTMLInputElement.prototype, 'value').set;
  setter.call(el, value);
  el.dispatchEvent(new Event('input', { bubbles: true }));
  el.dispatchEvent(new Event('change', { bubbles: true }));
}
function bodyText() {
  return (document.body && document.body.innerText) || '';
}
function messageHas(text) {
  return Array.from(document.querySelectorAll('.ant-message *'))
    .some((el) => (el.textContent || '').includes(text));
}
function buttonIn(scope, text) {
  return Array.from(scope.querySelectorAll('button'))
    .find((b) => (b.textContent || '').replace(/\\s+/g, '').includes(text)) || null;
}
function activeModalBody() {
  const bodies = Array.from(document.querySelectorAll('.ant-modal-body'));
  return bodies.length ? bodies[bodies.length - 1] : null;
}
function forceBypassClick(btn) {
  const wasDisabled = btn.disabled === true;
  btn.disabled = false;
  btn.removeAttribute('disabled');
  btn.click();
  // antd Button 的 handleClick 会按闭包 mergedDisabled 提前 return；再直接调用组件层
  // onClick prop（当前渲染的真实 handleSubmit），证明「即使绕过按钮禁用，handler 守卫仍拒绝提交」。
  // React 的 DOM 节点可能同时挂着 current/alternate fiber：按原 disabled 状态匹配当前树。
  const propsKey = Object.keys(btn).find((k) => k.startsWith('__reactProps$'));
  const domOnClick = propsKey ? btn[propsKey].onClick : null;
  const fiberKey = Object.keys(btn).find((k) => k.startsWith('__reactFiber$'));
  const startFiber = fiberKey ? btn[fiberKey] : null;
  const chains = [];
  if (startFiber) {
    chains.push(startFiber);
    if (startFiber.alternate) chains.push(startFiber.alternate);
  }
  let invoked = false;
  for (const chain of chains) {
    let fiber = chain;
    while (fiber) {
      const props = fiber.memoizedProps;
      if (props && typeof props.onClick === 'function' && props.onClick !== domOnClick
        && props.disabled === wasDisabled) {
        try {
          const r = props.onClick({ preventDefault() {}, stopPropagation() {} });
          if (r && typeof r.catch === 'function') r.catch((e) => ERRORS.push('bypass:' + e));
        } catch (e) { ERRORS.push('bypass-sync:' + e); }
        invoked = true;
        break;
      }
      fiber = fiber.return;
    }
    if (invoked) break;
  }
  return invoked;
}
function isMemberPost(call) {
  return call.method === 'POST' && call.url.includes('/members');
}
function isNewUsersPost(call) {
  return isMemberPost(call) && call.body && Array.isArray(call.body.new_users) && call.body.new_users.length > 0;
}
function isInvitePost(call) {
  return call.method === 'POST' && call.url.includes('/invites');
}
`;

const SCENARIOS_BODY = `
const stubState = {
  sameTenant: false,
  userId: 'u-ext',
};

async function main() {
  setTestStorage();
  await installFetch(async (url, method, body) => {
    if (url.includes('/users/check')) {
      return [200, {
        code: 20000,
        data: {
          exists: true,
          user: {
            id: stubState.userId,
            name: '外部账号',
            username_masked: 'ext***',
            email_masked: 'ext***@example.com',
            phone_masked: '138****0000',
            same_tenant: stubState.sameTenant,
          },
        },
      }];
    }
    if (method === 'GET' && url.includes('/members')) {
      return [200, {
        code: 20000,
        data: { list: [], total: 0, owner_uid: '', owner_anchor_present: false, viewer_uid: 'u-viewer', viewer_is_owner: false },
      }];
    }
    if (method === 'POST' && url.includes('/invites')) {
      return [200, { code: 20100, data: { invite_id: 'inv-3809' } }];
    }
    if (method === 'POST' && url.includes('/members')) {
      return [200, { code: 20000, data: { directly_added: [{ user_id: 'u-added' }], role_errors: [], bind_errors: [] } }];
    }
    if (url.includes('/roles')) {
      return [200, { code: 20000, data: { list: [] } }];
    }
    return [200, { code: 20000, data: {} }];
  });

  // ---------- Scenario A: merchant cross-tenant ----------
  stubState.sameTenant = false;
  stubState.userId = 'u-ext';
  const callsA0 = CALLS.length;
  const elA = document.createElement('div');
  elA.id = 'root-a';
  document.body.appendChild(elA);
  const rootA = createRoot(elA);
  rootA.render(React.createElement(MerchantMemberManagement, {
    merchantId: 'm-3809',
    businessRole: 'platform_admin',
    onRefresh: () => {},
  }));
  const addBtnA = await waitFor(() => buttonIn(elA, '添加管理员'), 6000);
  const addButtonA = addBtnA ? buttonIn(elA, '添加管理员') : null;
  if (addButtonA) addButtonA.click();
  const modalReadyA = await waitFor(() => {
    const modal = activeModalBody();
    return !!modal && modal.querySelectorAll('input.ant-input').length >= 4;
  }, 6000);
  const modalA = activeModalBody();
  let duplicateWarningShownA = false;
  let confirmDisabledA = false;
  let noNewUsersPostOnDuplicateA = false;
  let forcedClickBlockedA = false;
  let switchExistingViewA = false;
  let crossTenantInviteKindControlA = false;
  let crossTenantInviteSentA = false;
  let inviteKindMatchesSelectionA = false;

  if (modalReadyA && modalA) {
    const textInputs = Array.from(modalA.querySelectorAll('input.ant-input'));
    const [usernameEl, nameEl, emailEl, phoneEl] = textInputs;
    setInputEl(usernameEl, 'linwx1978');
    setInputEl(nameEl, '林');
    setInputEl(emailEl, 'linwx1978@163.com');
    setInputEl(phoneEl, '13800000000');
    emailEl.focus();
    emailEl.blur();
    emailEl.dispatchEvent(new FocusEvent('focusout', { bubbles: true }));
    await wait(250);

    duplicateWarningShownA = await waitFor(() => {
      const m = activeModalBody();
      return !!m && (m.innerText || '').includes('该用户已注册');
    }, 6000);

    const confirmA = buttonIn(modalA, '确认添加');
    confirmDisabledA = !!confirmA && confirmA.disabled === true;

    await wait(200);
    const callsAfterDuplicate = CALLS.slice(callsA0);
    noNewUsersPostOnDuplicateA = !callsAfterDuplicate.some(isNewUsersPost);

    if (confirmA) {
      forceBypassClick(confirmA);
    }
    const warningAfterForced = await waitFor(
      () => messageHas('该账号已注册，无法按新建用户提交，请改为绑定现有用户')
        || bodyText().includes('无法按新建用户提交'), 3000);
    await wait(200);
    const callsAfterForced = CALLS.slice(callsA0);
    forcedClickBlockedA = warningAfterForced
      && !callsAfterForced.some(isNewUsersPost)
      && !callsAfterForced.some(isMemberPost);

    const switchBtn = buttonIn(modalA, '改为绑定现有用户');
    if (switchBtn) switchBtn.click();
    switchExistingViewA = await waitFor(() => {
      const m = activeModalBody();
      return !!m && (m.innerText || '').includes('绑定现有用户') && !!m.querySelector('.ant-select');
    }, 5000);

    const modalExistingA = activeModalBody();
    if (modalExistingA) {
      const selectEl = modalExistingA.querySelector('.ant-select');
      let optionTexts = [];
      let picked = false;
      if (selectEl) {
        const selector = selectEl.querySelector('.ant-select-selector');
        if (selector) {
          selector.dispatchEvent(new MouseEvent('mousedown', { bubbles: true, cancelable: true }));
          selector.click();
        }
        await waitFor(() => document.querySelectorAll('.ant-select-item-option').length >= 2, 3000);
        optionTexts = Array.from(document.querySelectorAll('.ant-select-item-option'))
          .map((el) => (el.textContent || '').trim());
        const option = Array.from(document.querySelectorAll('.ant-select-item-option'))
          .find((el) => (el.textContent || '').includes('维修师傅'));
        if (option) {
          option.click();
          await wait(150);
          picked = true;
        }
      }
      crossTenantInviteKindControlA = (modalExistingA.innerText || '').includes('邀请身份')
        && optionTexts.some((t) => t.includes('直属员工'))
        && optionTexts.some((t) => t.includes('维修师傅'))
        && picked;
      const confirmExistingA = buttonIn(modalExistingA, '确认添加');
      if (confirmExistingA) confirmExistingA.click();
      crossTenantInviteSentA = await waitFor(
        () => CALLS.slice(callsA0).some(isInvitePost), 5000);
      const inviteCallA = CALLS.slice(callsA0).filter(isInvitePost).pop();
      inviteKindMatchesSelectionA = !!inviteCallA
        && inviteCallA.url.includes('/api/admin/merchants/m-3809/invites')
        && !!inviteCallA.body
        && inviteCallA.body.kind === 'repair_technician'
        && inviteCallA.body.identifier === 'linwx1978';
    }
  }
  const callsA = CALLS.slice(callsA0).filter((c) => c.method === 'POST');
  rootA.unmount();
  elA.remove();
  await wait(150);

  // ---------- Scenario B: merchant same-tenant ----------
  stubState.sameTenant = true;
  stubState.userId = 'u-same';
  const callsB0 = CALLS.length;
  const elB = document.createElement('div');
  elB.id = 'root-b';
  document.body.appendChild(elB);
  const rootB = createRoot(elB);
  rootB.render(React.createElement(MerchantMemberManagement, {
    merchantId: 'm-3809',
    businessRole: 'platform_admin',
    onRefresh: () => {},
  }));
  await waitFor(() => buttonIn(elB, '添加管理员'), 6000);
  const addButtonB = buttonIn(elB, '添加管理员');
  if (addButtonB) addButtonB.click();
  const modalReadyB = await waitFor(() => {
    const modal = activeModalBody();
    return !!modal && modal.querySelectorAll('input.ant-input').length >= 4;
  }, 6000);
  const modalB = activeModalBody();
  let sameTenantDirectBindB = false;
  if (modalReadyB && modalB) {
    const [usernameEl, nameEl, emailEl, phoneEl] = Array.from(modalB.querySelectorAll('input.ant-input'));
    setInputEl(usernameEl, 'sameuser');
    setInputEl(nameEl, '同租户');
    setInputEl(emailEl, 'same@example.com');
    setInputEl(phoneEl, '13900003809');
    emailEl.focus();
    emailEl.blur();
    emailEl.dispatchEvent(new FocusEvent('focusout', { bubbles: true }));
    await waitFor(() => {
      const m = activeModalBody();
      return !!m && (m.innerText || '').includes('该用户已注册');
    }, 6000);
    const confirmB = buttonIn(modalB, '确认添加');
    const disabledB = !!confirmB && confirmB.disabled === true;
    const noNewUsersB = !CALLS.slice(callsB0).some(isNewUsersPost);
    const switchB = buttonIn(modalB, '改为绑定现有用户');
    if (switchB) switchB.click();
    await waitFor(() => {
      const m = activeModalBody();
      return !!m && (m.innerText || '').includes('绑定现有用户');
    }, 5000);
    const modalExistingB = activeModalBody();
    if (modalExistingB) {
      const confirmExistingB = buttonIn(modalExistingB, '确认添加');
      if (confirmExistingB) confirmExistingB.click();
    }
    const bound = await waitFor(() => CALLS.slice(callsB0).some((c) => isMemberPost(c) && c.body && Array.isArray(c.body.user_ids)), 5000);
    const memberCallB = CALLS.slice(callsB0).filter((c) => isMemberPost(c) && c.body && Array.isArray(c.body.user_ids)).pop();
    const noInviteB = !CALLS.slice(callsB0).some(isInvitePost);
    const noNewUsersFinalB = !CALLS.slice(callsB0).some(isNewUsersPost);
    sameTenantDirectBindB = bound && disabledB && noNewUsersB && noInviteB && noNewUsersFinalB
      && !!memberCallB
      && memberCallB.url.includes('/api/admin/merchants/m-3809/members')
      && memberCallB.body.user_ids.length === 1
      && memberCallB.body.user_ids[0].user_id === 'u-same'
      && memberCallB.body.user_ids[0].role === 'merchant_admin';
  }
  const callsB = CALLS.slice(callsB0).filter((c) => c.method === 'POST');
  rootB.unmount();
  elB.remove();
  await wait(150);

  // ---------- Scenario C: site modal ----------
  stubState.sameTenant = false;
  stubState.userId = 'u-site-ext';
  const callsC0 = CALLS.length;
  const elC = document.createElement('div');
  elC.id = 'root-c';
  document.body.appendChild(elC);
  const rootC = createRoot(elC);
  rootC.render(React.createElement(SiteMemberApplyModal, {
    open: true,
    siteId: 's-3809',
    siteName: '测试网点',
    roles: [
      { code: 'site_admin', name: '网点管理员' },
      { code: 'site_member', name: '网点员工' },
    ],
    onClose: () => {},
    onAdded: () => {},
  }));
  const modalReadyC = await waitFor(() => {
    const modal = activeModalBody();
    return !!modal && !!document.querySelector('[data-testid="add-username"]');
  }, 6000);
  let siteModalDuplicateBlockedC = false;
  if (modalReadyC) {
    const usernameC = document.querySelector('[data-testid="add-username"]');
    const nameC = document.querySelector('[data-testid="add-name"]');
    const emailC = document.querySelector('[data-testid="add-email"]');
    const phoneC = document.querySelector('[data-testid="add-phone"]');
    setInputEl(usernameC, 'siteuser');
    setInputEl(nameC, '网点用户');
    setInputEl(emailC, 'site3809@example.com');
    setInputEl(phoneC, '13700003809');
    emailC.focus();
    emailC.blur();
    emailC.dispatchEvent(new FocusEvent('focusout', { bubbles: true }));
    const warningShownC = await waitFor(() => {
      const m = activeModalBody();
      return !!m && (m.innerText || '').includes('该用户已注册');
    }, 6000);
    const modalC = activeModalBody();
    const confirmC = modalC ? buttonIn(modalC, '确认添加') : null;
    const disabledC = !!confirmC && confirmC.disabled === true;
    const noNewUsersC = !CALLS.slice(callsC0).some(isNewUsersPost);
    let forcedBlockedC = false;
    if (confirmC) {
      forceBypassClick(confirmC);
    }
    const warningForcedC = await waitFor(
      () => messageHas('该账号已注册，无法按新建用户提交，请改为绑定现有用户')
        || bodyText().includes('无法按新建用户提交'), 3000);
    await wait(200);
    forcedBlockedC = warningForcedC
      && !CALLS.slice(callsC0).some(isNewUsersPost)
      && !CALLS.slice(callsC0).some(isMemberPost);
    siteModalDuplicateBlockedC = warningShownC && disabledC && noNewUsersC && forcedBlockedC;
  }
  const callsC = CALLS.slice(callsC0).filter((c) => c.method === 'POST');
  rootC.unmount();
  elC.remove();

  publish({
    duplicateWarningShownA,
    confirmDisabledA,
    noNewUsersPostOnDuplicateA,
    forcedClickBlockedA,
    switchExistingViewA,
    crossTenantInviteKindControlA,
    crossTenantInviteSentA,
    inviteKindMatchesSelectionA,
    sameTenantDirectBindB,
    siteModalDuplicateBlockedC,
    errors: ERRORS,
    callsA,
    callsB,
    callsC,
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

function writePage(name, bundleFile) {
  const scriptUrl = `file://${resolve(OUT_DIR, bundleFile)}`;
  const html = [
    '<!doctype html><html><head><base href="http://localhost/"></head><body><div id="root"></div>',
    `<script src="${scriptUrl}"></script>`,
    '</body></html>',
  ].join('');
  const file = resolve(OUT_DIR, `${name}.html`);
  writeFileSync(file, html);
  return file;
}

function chromiumEnv() {
  const env = { ...process.env };
  const localLibDir = '/tmp/opencode/chromium-libs/usr/lib/x86_64-linux-gnu';
  if (existsSync(localLibDir)) {
    env.LD_LIBRARY_PATH = env.LD_LIBRARY_PATH
      ? `${localLibDir}:${env.LD_LIBRARY_PATH}`
      : localLibDir;
  }
  return env;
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
    { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024, env: chromiumEnv() },
  );
  const match = dump.match(/<pre id="result">([^<]*)<\/pre>/);
  if (!match) {
    throw new Error(`RESULT_NODE_MISSING: ${dump.slice(0, 800).replace(/\s+/g, ' ')}`);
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
  const outBundle = resolve(OUT_DIR, 'member-duplicate.js');
  await bundle(entrySource([
    "import MerchantMemberManagement from './src/components/MerchantMemberManagement.jsx';",
    "import SiteMemberApplyModal from './src/components/SiteMemberApplyModal.jsx';",
  ], SCENARIOS_BODY), outBundle);
  const result = runChromium(writePage('member-duplicate', 'member-duplicate.js'));
  const noJsErrors = Array.isArray(result.errors) && result.errors.length === 0;
  const tokens = {
    UI_DUPLICATE_WARNING_SHOWN: result.duplicateWarningShownA ? 1 : 0,
    UI_CONFIRM_DISABLED_ON_DUPLICATE: result.confirmDisabledA ? 1 : 0,
    UI_NO_NEW_USERS_POST_ON_DUPLICATE: result.noNewUsersPostOnDuplicateA ? 1 : 0,
    UI_FORCED_CLICK_BLOCKED: result.forcedClickBlockedA ? 1 : 0,
    UI_SWITCH_EXISTING_VIEW: result.switchExistingViewA ? 1 : 0,
    UI_CROSS_TENANT_INVITE_KIND_CONTROL: result.crossTenantInviteKindControlA ? 1 : 0,
    UI_CROSS_TENANT_INVITE_SENT: result.crossTenantInviteSentA ? 1 : 0,
    UI_INVITE_KIND_MATCHES_SELECTION: result.inviteKindMatchesSelectionA ? 1 : 0,
    UI_SAME_TENANT_DIRECT_BIND: result.sameTenantDirectBindB ? 1 : 0,
    UI_SITE_MODAL_DUPLICATE_BLOCKED: result.siteModalDuplicateBlockedC ? 1 : 0,
    UI_NO_JS_ERRORS: noJsErrors ? 1 : 0,
  };
  emit(tokens);
  const failed = Object.entries(tokens).filter(([, v]) => v !== 1).map(([k]) => k);
  if (failed.length > 0) {
    console.error(`UI_ASSERT_FAILED:${failed.join(',')}`);
    console.error(JSON.stringify(result, null, 2));
    process.exit(1);
  }
  if (!noJsErrors) {
    console.error(JSON.stringify(result.errors));
    process.exit(1);
  }
  process.exit(0);
}

main().catch((err) => {
  console.error(`UI_SCRIPT_ERROR:${err && err.stack ? err.stack : err}`);
  process.exit(1);
});
