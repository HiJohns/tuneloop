#!/usr/bin/env node
// #3839 — PC 首次登录改密页真实 DOM 证据（esbuild + headless Chromium）。
// Usage: node scripts/verify-3839-ui.mjs <first-login|normal>
//   first-login: MemoryRouter /user/change-password?first_login=1，1440x900 视口；
//     断言 PC 桌面双栏布局/品牌栏/Alert/密码框/提交后 POST + 跳转 `/`/无溢出/无 JS 错误；
//     同一判定函数拒绝旧 480 窄卡片（负例）。
//   normal: MemoryRouter ['/profile','/user/change-password']；断言 480 卡片、
//     无首次登录 Alert/品牌栏、按钮文案「修改密码」、点击「取消」回到 /profile。
// Emits UI3839_* tokens; exit 0 only when all assertions pass.
// Chromium missing -> CHROMIUM_NOT_FOUND (exit 2, FAIL, never SKIP).
import { build } from '../frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PC = resolve(ROOT, 'frontend-pc');
const OUT_DIR = resolve(ROOT, 'tmp/verify-3839');
const MODE = process.argv[2] || 'first-login';

if (MODE !== 'first-login' && MODE !== 'normal') {
  console.error(`usage: node scripts/verify-3839-ui.mjs <first-login|normal>`);
  process.exit(2);
}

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
async function waitFor(fn, timeout = 8000) {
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
    CALLS.push({ url: target, method: method, body: parsedBody });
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
function isVisible(el) {
  if (!el) return false;
  const rect = el.getBoundingClientRect();
  const style = window.getComputedStyle(el);
  return rect.width > 0 && rect.height > 0
    && style.display !== 'none'
    && style.visibility !== 'hidden'
    && style.opacity !== '0';
}
function buttonByText(scope, text) {
  return Array.from(scope.querySelectorAll('button'))
    .find((b) => (b.textContent || '').replace(/\\s+/g, '').includes(text)) || null;
}
function textVisibleIn(scope, text) {
  return !!scope && (scope.innerText || '').includes(text);
}
function bodyHasText(text) {
  return ((document.body && document.body.innerText) || '').includes(text);
}
// 桌面双栏壳判定（生产 DOM 与旧 480 负例共用同一函数）。
function evaluateDesktopShell(layout) {
  const rootOk = layout.viewportWidth > 0
    && layout.rootWidth >= layout.viewportWidth - 2
    && layout.rootMaxWidth !== '480px'
    && layout.rootMaxWidth !== '480';
  const shellOk = layout.shellWidth >= 900 && layout.shellWidth <= 1120;
  return { rootOk, shellOk, ok: rootOk && shellOk };
}
function evaluateBrandColumn(brand) {
  return brand.visible === true
    && brand.width >= 320
    && brand.left < brand.formLeft
    && brand.background === 'rgb(0, 33, 64)';
}
`;

const FIRST_LOGIN_BODY = `
async function main() {
  setTestStorage();
  await installFetch(async (url, method) => {
    if (method === 'POST' && url.includes('/user/change-password')) {
      return [200, { code: 20000, data: {} }];
    }
    return [200, { code: 20000, data: {} }];
  });

  const rootEl = document.getElementById('root');
  const root = createRoot(rootEl);
  root.render(
    React.createElement(MemoryRouter, { initialEntries: ['/user/change-password?first_login=1'] },
      React.createElement(React.Fragment, null,
        React.createElement(LocationProbe, null),
        React.createElement(Routes, null,
          React.createElement(Route, { path: '/user/change-password', element: React.createElement(ChangePassword) }),
          React.createElement(Route, { path: '/', element: React.createElement('div', { 'data-testid': 'home-page' }, 'HOME') })
        )
      )
    )
  );

  await waitFor(() => !!document.querySelector('[data-testid="first-login-layout"]'), 8000);
  await wait(150);

  const rootNode = document.querySelector('[data-testid="first-login-layout"]');
  const shellNode = document.querySelector('[data-testid="first-login-shell"]');
  const brandNode = document.querySelector('[data-testid="first-login-brand"]');
  const formPanel = document.querySelector('[data-testid="first-login-form-panel"]');

  const rootRect = rootNode ? rootNode.getBoundingClientRect() : { width: 0, height: 0 };
  const shellRect = shellNode ? shellNode.getBoundingClientRect() : { width: 0, height: 0 };
  const brandRect = brandNode ? brandNode.getBoundingClientRect() : { width: 0, height: 0, left: 0, right: 0 };
  const formRect = formPanel ? formPanel.getBoundingClientRect() : { width: 0, height: 0, left: 0 };
  const rootStyle = rootNode ? window.getComputedStyle(rootNode) : null;
  const brandStyle = brandNode ? window.getComputedStyle(brandNode) : null;

  const viewportWidth = window.innerWidth;
  const rootMaxWidth = rootStyle ? rootStyle.maxWidth : 'missing';
  const brandBackground = brandStyle ? brandStyle.backgroundColor : 'missing';
  const layoutInput = {
    viewportWidth,
    rootWidth: rootRect.width,
    rootMaxWidth,
    shellWidth: shellRect.width,
  };
  const shellEval = evaluateDesktopShell(layoutInput);
  const brandVisible = isVisible(brandNode) && isVisible(formPanel);
  const brandEval = evaluateBrandColumn({
    visible: brandVisible,
    width: brandRect.width,
    left: brandRect.left,
    formLeft: formRect.left,
    background: brandBackground,
  });

  const legacyEval = evaluateDesktopShell({
    viewportWidth: 1440,
    rootWidth: 480,
    rootMaxWidth: '480px',
    shellWidth: 480,
  });

  // Alert + two password inputs + submit button visible.
  const alertTextVisible = textVisibleIn(formPanel, '首次登录需修改密码');
  const warningAlert = Array.from((formPanel || document).querySelectorAll('.ant-alert-warning'))
    .some((el) => (el.textContent || '').includes('首次登录需修改密码') && isVisible(el));
  const pwInputs = Array.from((formPanel || document).querySelectorAll('input[type="password"]'));
  const pwVisible = pwInputs.length >= 2 && pwInputs.slice(0, 2).every((el) => isVisible(el));
  const submitBtn = formPanel ? buttonByText(formPanel, '确认修改') : null;
  const submitVisible = !!submitBtn && isVisible(submitBtn);
  const cancelAbsent = !formPanel || !buttonByText(formPanel, '取消');
  const formVisible = alertTextVisible && warningAlert && pwVisible && submitVisible && cancelAbsent;

  // Fill valid password and submit.
  if (pwInputs.length >= 2) {
    setInputEl(pwInputs[0], 'Passw0rdA');
    setInputEl(pwInputs[1], 'Passw0rdA');
  }
  await wait(120);
  if (submitBtn) submitBtn.click();

  const postSeen = await waitFor(() => CALLS.some((c) =>
    c.method === 'POST' && c.url.includes('/user/change-password')), 8000);
  const postCall = CALLS.filter((c) =>
    c.method === 'POST' && c.url.includes('/user/change-password')).pop();
  const homeReached = await waitFor(() => {
    const probe = document.querySelector('[data-testid="location-path"]');
    return !!probe && (probe.textContent || '') === '/';
  }, 8000);
  const probeNow = document.querySelector('[data-testid="location-path"]');
  const currentPath = probeNow ? (probeNow.textContent || '') : '';
  const submitRedirect = postSeen && !!postCall
    && !!postCall.body && postCall.body.new_password === 'Passw0rdA'
    && Object.keys(postCall.body).length === 1
    && homeReached && currentPath === '/';

  const overflowFree = document.documentElement.scrollWidth <= window.innerWidth + 1;

  publish({
    viewportWidth,
    layoutInput,
    shellEval,
    brand: {
      visible: brandVisible,
      width: brandRect.width,
      left: brandRect.left,
      formLeft: formRect.left,
      background: brandBackground,
    },
    brandEval,
    legacyRejected: !legacyEval.ok,
    formVisible,
    submitRedirect,
    overflowFree,
    errors: ERRORS,
    calls: CALLS,
    currentPath,
  });
  root.unmount();
}
main();
`;

const NORMAL_BODY = `
async function main() {
  setTestStorage();
  await installFetch(async () => [200, { code: 20000, data: {} }]);

  const rootEl = document.getElementById('root');
  const root = createRoot(rootEl);
  root.render(
    React.createElement(MemoryRouter, { initialEntries: ['/profile', '/user/change-password'], initialIndex: 1 },
      React.createElement(React.Fragment, null,
        React.createElement(LocationProbe, null),
        React.createElement(Routes, null,
          React.createElement(Route, { path: '/profile', element: React.createElement('div', { 'data-testid': 'profile-page' }, 'PROFILE') }),
          React.createElement(Route, { path: '/user/change-password', element: React.createElement(ChangePassword) })
        )
      )
    )
  );

  await waitFor(() => !!document.querySelector('[data-testid="change-password-inline-layout"]'), 8000);
  await wait(150);

  const inlineNode = document.querySelector('[data-testid="change-password-inline-layout"]');
  const inlineStyle = inlineNode ? window.getComputedStyle(inlineNode) : null;
  const maxWidth = inlineStyle ? inlineStyle.maxWidth : 'missing';
  const padding = inlineStyle ? inlineStyle.padding : 'missing';
  const background = inlineStyle ? inlineStyle.backgroundColor : 'missing';
  const cardMax480 = maxWidth === '480px' && padding === '24px' && background === 'rgba(0, 0, 0, 0)';

  const firstLoginAlertAbsent = !bodyHasText('首次登录需修改密码');
  const brandAbsent = !document.querySelector('[data-testid="first-login-brand"]')
    && !document.querySelector('[data-testid="first-login-layout"]');
  const noFirstLogin = firstLoginAlertAbsent && brandAbsent;

  const submitBtn = buttonByText(inlineNode || document, '修改密码');
  const submitCopy = !!submitBtn && isVisible(submitBtn) && (submitBtn.textContent || '').includes('修改密码');
  const cancelBtn = buttonByText(inlineNode || document, '取消');
  const cancelVisible = !!cancelBtn && isVisible(cancelBtn);
  if (cancelBtn) cancelBtn.click();
  const backToProfile = await waitFor(() => {
    const probe = document.querySelector('[data-testid="location-path"]');
    return !!probe && (probe.textContent || '') === '/profile';
  }, 6000);
  const probeNow = document.querySelector('[data-testid="location-path"]');
  const currentPath = probeNow ? (probeNow.textContent || '') : '';
  const cancelBack = cancelVisible && backToProfile && currentPath === '/profile';

  publish({
    maxWidth,
    padding,
    background,
    cardMax480,
    noFirstLogin,
    submitCopy,
    cancelBack,
    errors: ERRORS,
    currentPath,
  });
  root.unmount();
}
main();
`;

function entrySource(imports, body) {
  return [
    "import React from 'react';",
    "import { createRoot } from 'react-dom/client';",
    ...imports,
    "function LocationProbe() {",
    "  const loc = useLocation();",
    "  return React.createElement('div', { 'data-testid': 'location-path', style: { display: 'none' } }, loc.pathname + loc.search);",
    "}",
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
    '<!doctype html><html><head><meta charset="utf-8">',
    '<base href="http://localhost/">',
    '<style>html,body{margin:0;padding:0;}*,::before,::after{box-sizing:border-box;}</style>',
    '</head><body><div id="root"></div>',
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
      '--window-size=1440,900',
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
  const imports = ["import { MemoryRouter, Routes, Route, useLocation } from 'react-router-dom';",
    "import ChangePassword from './src/pages/ChangePassword.jsx';"];
  const body = MODE === 'first-login' ? FIRST_LOGIN_BODY : NORMAL_BODY;
  const outBundle = resolve(OUT_DIR, `${MODE}.js`);
  await bundle(entrySource(imports, body), outBundle);
  const result = runChromium(writePage(MODE, `${MODE}.js`));
  const noJsErrors = Array.isArray(result.errors) && result.errors.length === 0;

  if (MODE === 'first-login') {
    const tokens = {
      UI3839_FIRST_LOGIN_DESKTOP_SHELL: result.shellEval && result.shellEval.ok && result.overflowFree ? 1 : 0,
      UI3839_FIRST_LOGIN_BRAND_LEFT: result.brandEval && result.brandEval ? 1 : 0,
      UI3839_FIRST_LOGIN_FORM_VISIBLE: result.formVisible ? 1 : 0,
      UI3839_FIRST_LOGIN_SUBMIT_REDIRECT: result.submitRedirect ? 1 : 0,
      UI3839_FIRST_LOGIN_NO_OVERFLOW: result.overflowFree ? 1 : 0,
      UI3839_FIRST_LOGIN_NO_JS_ERRORS: noJsErrors ? 1 : 0,
      UI3839_NEGATIVE_LEGACY_MOBILE_CARD_REJECTED: result.legacyRejected ? 1 : 0,
    };
    emit(tokens);
    const failed = Object.entries(tokens).filter(([, v]) => v !== 1).map(([k]) => k);
    if (failed.length > 0) {
      console.error(`UI_ASSERT_FAILED:${failed.join(',')}`);
      console.error(JSON.stringify(result, null, 2));
      process.exit(1);
    }
    process.exit(0);
  }

  const tokens = {
    UI3839_NORMAL_MODE_CARD_MAX480: result.cardMax480 ? 1 : 0,
    UI3839_NORMAL_MODE_NO_FIRST_LOGIN_ALERT: result.noFirstLogin ? 1 : 0,
    UI3839_NORMAL_MODE_CANCEL_BACK: result.cancelBack ? 1 : 0,
    UI3839_NORMAL_MODE_SUBMIT_COPY: result.submitCopy ? 1 : 0,
    UI3839_NORMAL_MODE_NO_JS_ERRORS: noJsErrors ? 1 : 0,
  };
  emit(tokens);
  const failed = Object.entries(tokens).filter(([, v]) => v !== 1).map(([k]) => k);
  if (failed.length > 0) {
    console.error(`UI_ASSERT_FAILED:${failed.join(',')}`);
    console.error(JSON.stringify(result, null, 2));
    process.exit(1);
  }
  process.exit(0);
}

main().catch((err) => {
  console.error(`UI_SCRIPT_ERROR:${err && err.stack ? err.stack : err}`);
  process.exit(2);
});
